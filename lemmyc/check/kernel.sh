#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

# 1. Verify zero user-defined `form` declarations in lemmyc/evidence.lemmy and lemmyc/kernel.lemmy
if grep -En '^[[:space:]]*form[[:space:]]' lemmyc/evidence.lemmy lemmyc/kernel.lemmy lemmyc/lemmyk_main.lemmy; then
  echo "FAIL: user-defined form declaration found in lemmyc kernel/evidence files" >&2
  exit 1
fi

# 2. Build standalone lemmyk test executable via lemmy0d + ISO C99
cc -std=c99 -O1 -pedantic -Wall -Wextra -Werror bootstrap/lemmy0d.c -o "$tmp/lemmy0d"
"$tmp/lemmy0d" -o "$tmp/lemmyk_gen.c" -h "$tmp/lemmyk_gen.h" \
  lemmyc/evidence.lemmy lemmyc/kernel.lemmy

cat > "$tmp/lemmyk_cli.c" <<'EOF'
#define LEMMY0D_RT_IMPL
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "lemmyk_gen.h"

static LemVal host_read_file_fn(LemVal *env, size_t argc, const LemVal *argv) {
  FILE *fp;
  unsigned char *buf;
  size_t cap = 4096u, len = 0u, got;
  LemVal *items;
  size_t i;
  LemVal res;
  (void)env;
  if (argc != 1u || argv[0].tag != LEM_STR) return lem_mk_none();
  fp = fopen(argv[0].v.str.data, "rb");
  if (!fp) return lem_mk_none();
  buf = (unsigned char *)malloc(cap);
  if (!buf) { fclose(fp); return lem_mk_none(); }
  for (;;) {
    if (len == cap) {
      unsigned char *nb;
      cap *= 2u;
      nb = (unsigned char *)realloc(buf, cap);
      if (!nb) { free(buf); fclose(fp); return lem_mk_none(); }
      buf = nb;
    }
    got = fread(buf + len, 1u, cap - len, fp);
    len += got;
    if (got == 0u) break;
  }
  if (ferror(fp)) { free(buf); fclose(fp); return lem_mk_none(); }
  fclose(fp);
  items = len ? (LemVal *)malloc(len * sizeof(LemVal)) : NULL;
  for (i = 0u; i < len; i++) items[i] = lem_mk_u64((uint64_t)buf[i]);
  res = lem_mk_some(lem_mk_list(len, items));
  free(items);
  free(buf);
  return res;
}

int main(int argc, char **argv) {
  LemVal *arg_vals = NULL;
  LemVal args_list, reader_clos, out, code_v, out_s, err_s;
  int i;
  if (argc > 1) {
    arg_vals = (LemVal *)malloc((size_t)(argc - 1) * sizeof(LemVal));
    for (i = 1; i < argc; i++) arg_vals[i - 1] = lem_mk_str(argv[i]);
  }
  args_list = lem_mk_list((size_t)(argc > 1 ? argc - 1 : 0), arg_vals);
  free(arg_vals);
  reader_clos = lem_mk_clos(host_read_file_fn, 0u, NULL);
  out = lem_fn_lemmyk_dispatch(args_list, reader_clos);
  code_v = lem_rec_get(out, lem_intern_sym("exit_code"));
  out_s = lem_rec_get(out, lem_intern_sym("stdout_text"));
  err_s = lem_rec_get(out, lem_intern_sym("stderr_text"));
  if (out_s.v.str.len > 0) fwrite(out_s.v.str.data, 1u, out_s.v.str.len, stdout);
  if (err_s.v.str.len > 0) fwrite(err_s.v.str.data, 1u, err_s.v.str.len, stderr);
  return (int)lem_big_to_i64(code_v.v.big);
}
EOF

cc -std=c99 -O1 -pedantic -Wall -Wextra -Werror -I. -I"$tmp" \
  "$tmp/lemmyk_gen.c" "$tmp/lemmyk_cli.c" -o "$tmp/lemmyk"

LEMMYK="${LEMMYK_BIN:-$tmp/lemmyk}"

# 3. Generate comprehensive positive + adversarial negative LMEV v1 artifacts and verify!
python3 - "$LEMMYK" "$tmp" <<'PYEOF'
import hashlib, os, struct, subprocess, sys

LEMMYK = sys.argv[1]
TMP = sys.argv[2]

def sha256(b: bytes) -> bytes:
    return hashlib.sha256(b).digest()

def u8(x): return struct.pack("<B", x)
def u32(x): return struct.pack("<I", x)
def u64(x): return struct.pack("<Q", x)
def bstr(s: str) -> bytes:
    b = s.encode("utf-8")
    return u32(len(b)) + b

def nat_le(n: int) -> bytes:
    if n == 0:
        return b""
    out = bytearray()
    while n > 0:
        out.append(n & 0xff)
        n >>= 8
    return bytes(out)

# Level AST
def LZero(): return ("Zero",)
def LSucc(a): return ("Succ", a)
def LMax(a, b): return ("Max", a, b)
def LIMax(a, b): return ("IMax", a, b)
def LParam(p): return ("Param", p)

def lvl_nonzero(l):
    t = l[0]
    if t == "Succ": return True
    if t == "Max": return lvl_nonzero(l[1]) or lvl_nonzero(l[2])
    if t == "IMax": return lvl_nonzero(l[2])
    return False

def lvl_norm_max(a, b):
    if a == ("Zero",): return b
    if b == ("Zero",): return a
    if a == b: return a
    if a[0] == "Succ" and b[0] == "Succ":
        return ("Succ", lvl_norm_max(a[1], b[1]))
    return ("Max", a, b)

def lvl_norm_imax(a, b):
    if b == ("Zero",): return ("Zero",)
    if lvl_nonzero(b): return lvl_norm_max(a, b)
    if b[0] == "Max":
        return lvl_norm_max(lvl_norm_imax(a, b[1]), lvl_norm_imax(a, b[2]))
    if b[0] == "IMax":
        return lvl_norm_max(lvl_norm_imax(a, b[2]), lvl_norm_imax(b[1], b[2]))
    if a == ("Zero",): return b
    if a == b: return a
    return ("IMax", a, b)

def lvl_norm(l):
    t = l[0]
    if t == "Zero": return l
    if t == "Succ": return ("Succ", lvl_norm(l[1]))
    if t == "Max": return lvl_norm_max(lvl_norm(l[1]), lvl_norm(l[2]))
    if t == "IMax": return lvl_norm_imax(lvl_norm(l[1]), lvl_norm(l[2]))
    return l

def hash_lvl_normed(lparams, l):
    t = l[0]
    if t == "Zero": return sha256(b"LML0")
    if t == "Succ": return sha256(b"LML1" + hash_lvl_normed(lparams, l[1]))
    if t == "Max": return sha256(b"LML2" + hash_lvl_normed(lparams, l[1]) + hash_lvl_normed(lparams, l[2]))
    if t == "IMax": return sha256(b"LML3" + hash_lvl_normed(lparams, l[1]) + hash_lvl_normed(lparams, l[2]))
    if t == "Param":
        p = l[1]
        if p in lparams:
            return sha256(b"LML4" + u32(lparams.index(p)))
        return sha256(b"LML5" + bstr(p))
    raise ValueError(l)

def hash_lvl(lparams, l):
    return hash_lvl_normed(lparams, lvl_norm(l))

# Expr AST
def BVar(i): return ("BVar", i)
def FVar(i): return ("FVar", i)
def Sort(l): return ("Sort", l)
def Const(n, ls=()): return ("Const", n, tuple(ls))
def App(f, a): return ("App", f, a)
def Apps(f, *args):
    r = f
    for a in args: r = App(r, a)
    return r
def Lam(n, ty, body, bi=0): return ("Lam", n, bi, ty, body)
def ForallE(n, ty, body, bi=0): return ("ForallE", n, bi, ty, body)
def Arrow(a, b): return ForallE("_", a, b, 0)
def LetE(n, ty, val, body): return ("LetE", n, ty, val, body)
def LitNat(n): return ("LitNat", n)
def LitStr(s): return ("LitStr", s)
def Proj(tn, idx, s): return ("Proj", tn, idx, s)

def hash_expr(lparams, e):
    t = e[0]
    if t == "BVar": return sha256(b"LME0" + u32(e[1]))
    if t == "FVar": return sha256(b"LME1" + u32(e[1]))
    if t == "Sort": return sha256(b"LME2" + hash_lvl(lparams, e[1]))
    if t == "Const":
        return sha256(b"LME3" + bstr(e[1]) + u32(len(e[2])) + b"".join(hash_lvl(lparams, l) for l in e[2]))
    if t == "App": return sha256(b"LME4" + hash_expr(lparams, e[1]) + hash_expr(lparams, e[2]))
    if t == "Lam": return sha256(b"LME5" + hash_expr(lparams, e[3]) + hash_expr(lparams, e[4]))
    if t == "ForallE": return sha256(b"LME6" + hash_expr(lparams, e[3]) + hash_expr(lparams, e[4]))
    if t == "LetE": return sha256(b"LME7" + hash_expr(lparams, e[2]) + hash_expr(lparams, e[3]) + hash_expr(lparams, e[4]))
    if t == "LitNat":
        nb = nat_le(e[1])
        return sha256(b"LME8" + u32(len(nb)) + nb)
    if t == "LitStr": return sha256(b"LME9" + bstr(e[1]))
    if t == "Proj": return sha256(b"LMEA" + bstr(e[1]) + u32(e[2]) + hash_expr(lparams, e[3]))
    raise ValueError(e)

def compute_stmt_hash(lparams, stmt):
    return sha256(b"LMSTMTv1" + u32(len(lparams)) + hash_expr(lparams, stmt))

class Builder:
    def __init__(self):
        self.strings, self.smap = [], {}
        self.levels, self.lmap = [], {}
        self.exprs, self.emap = [], {}

    def s(self, x):
        if x not in self.smap:
            self.smap[x] = len(self.strings)
            self.strings.append(x)
        return self.smap[x]

    def l(self, x):
        t = x[0]
        if t == "Zero": key = (0,)
        elif t == "Succ": key = (1, self.l(x[1]))
        elif t == "Max": key = (2, self.l(x[1]), self.l(x[2]))
        elif t == "IMax": key = (3, self.l(x[1]), self.l(x[2]))
        elif t == "Param": key = (4, self.s(x[1]))
        else: raise ValueError(x)
        if key not in self.lmap:
            self.lmap[key] = len(self.levels)
            self.levels.append(key)
        return self.lmap[key]

    def e(self, x):
        t = x[0]
        if t == "BVar": key = (0, x[1])
        elif t == "FVar": key = (1, x[1])
        elif t == "Sort": key = (2, self.l(x[1]))
        elif t == "Const": key = (3, self.s(x[1]), tuple(self.l(li) for li in x[2]))
        elif t == "App": key = (4, self.e(x[1]), self.e(x[2]))
        elif t == "Lam": key = (5, self.s(x[1]), x[2], self.e(x[3]), self.e(x[4]))
        elif t == "ForallE": key = (6, self.s(x[1]), x[2], self.e(x[3]), self.e(x[4]))
        elif t == "LetE": key = (7, self.s(x[1]), self.e(x[2]), self.e(x[3]), self.e(x[4]))
        elif t == "LitNat": key = (8, nat_le(x[1]))
        elif t == "LitStr": key = (9, self.s(x[1]))
        elif t == "Proj": key = (10, self.s(x[1]), x[2], self.e(x[3]))
        else: raise ValueError(x)
        if key not in self.emap:
            self.emap[key] = len(self.exprs)
            self.exprs.append(key)
        return self.emap[key]

def encode_cic(decls, target_name, stmt_expr, override_stmt_hash=None):
    b = Builder()
    enc_decls = []
    target_lp = []
    for d in decls:
        kind = d[0]
        name, lparams, ty = d[1], d[2], d[3]
        if name == target_name:
            target_lp = list(lparams)
        ns = b.s(name)
        lps = [b.s(p) for p in lparams]
        tid = b.e(ty)
        if kind == "Axiom":
            enc_decls.append((0, ns, lps, tid, d[4]))
        elif kind == "Def":
            enc_decls.append((1, ns, lps, tid, b.e(d[4]), d[5], d[6]))
        elif kind == "Thm":
            enc_decls.append((2, ns, lps, tid, b.e(d[4])))
        elif kind == "Induct":
            enc_decls.append((3, ns, lps, tid, d[4], d[5], [b.s(c) for c in d[6]], d[7], d[8]))
        elif kind == "Ctor":
            enc_decls.append((4, ns, lps, tid, b.s(d[4]), d[5], d[6], d[7]))
        elif kind == "Rec":
            rules = [(b.s(rn), rnf, b.e(rrhs)) for (rn, rnf, rrhs) in d[10]]
            enc_decls.append((5, ns, lps, tid, b.s(d[4]), d[5], d[6], d[7], d[8], d[9], d[11], rules))
        elif kind == "Quot":
            enc_decls.append((6, ns, lps, tid, d[4]))
        else:
            raise ValueError(d)
    tstr = b.s(target_name)
    sid = b.e(stmt_expr)
    sh = override_stmt_hash if override_stmt_hash is not None else compute_stmt_hash(target_lp, stmt_expr)

    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(len(b.strings))
    for s in b.strings: out += bstr(s)
    out += u32(len(b.levels))
    for lv in b.levels:
        out += u8(lv[0])
        for v in lv[1:]: out += u32(v)
    out += u32(len(b.exprs))
    for ex in b.exprs:
        tag = ex[0]
        out += u8(tag)
        if tag in (0, 1, 2, 9): out += u32(ex[1])
        elif tag == 3:
            out += u32(ex[1]) + u32(len(ex[2]))
            for lv in ex[2]: out += u32(lv)
        elif tag == 4: out += u32(ex[1]) + u32(ex[2])
        elif tag in (5, 6): out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
        elif tag == 7: out += u32(ex[1]) + u32(ex[2]) + u32(ex[3]) + u32(ex[4])
        elif tag == 8: out += u32(len(ex[1])) + ex[1]
        elif tag == 10: out += u32(ex[1]) + u32(ex[2]) + u32(ex[3])
    out += u32(len(enc_decls))
    for ed in enc_decls:
        tag, ns, lps, tid = ed[0], ed[1], ed[2], ed[3]
        out += u8(tag) + u32(ns) + u32(len(lps)) + b"".join(u32(p) for p in lps) + u32(tid)
        if tag == 0: out += u8(ed[4])
        elif tag == 1: out += u32(ed[4]) + u8(ed[5]) + u32(ed[6])
        elif tag == 2: out += u32(ed[4])
        elif tag == 3:
            out += u32(ed[4]) + u32(ed[5]) + u32(len(ed[6])) + b"".join(u32(c) for c in ed[6]) + u8(ed[7]) + u8(ed[8])
        elif tag == 4: out += u32(ed[4]) + u32(ed[5]) + u32(ed[6]) + u32(ed[7])
        elif tag == 5:
            out += u32(ed[4]) + u32(ed[5]) + u32(ed[6]) + u32(ed[7]) + u32(ed[8]) + u8(ed[9]) + u8(ed[10]) + u32(len(ed[11]))
            for (rc, rnf, rrhs) in ed[11]:
                out += u32(rc) + u32(rnf) + u32(rrhs)
        elif tag == 6: out += u8(ed[4])
    out += u32(tstr) + u32(sid) + sh
    return bytes(out), sh

def encode_fuzz(sh, gh, seed, samples, draws):
    return b"LMEV\x01\x02\x00\x00" + sh + gh + u64(seed) + u64(samples) + u64(draws)

# Standard Lean-4 inductive declarations
PROP = Sort(LZero())
TYPE0 = Sort(LSucc(LZero()))
LU = LParam("u")
LV = LParam("v")
SORT_U = Sort(LU)
SORT_V = Sort(LV)

EQ_DECLS = [
    ("Induct", "Eq", ["u"],
     ForallE("a", SORT_U, ForallE("x", BVar(0), ForallE("y", BVar(1), PROP))),
     2, 1, ["Eq.refl"], 0, 0),
    ("Ctor", "Eq.refl", ["u"],
     ForallE("a", SORT_U, ForallE("x", BVar(0), Apps(Const("Eq", [LU]), BVar(1), BVar(0), BVar(0)))),
     "Eq", 0, 2, 0),
    ("Rec", "Eq.rec", ["v", "u"],
     ForallE("a", SORT_U,
       ForallE("x", BVar(0),
         ForallE("motive", ForallE("y", BVar(1), ForallE("h", Apps(Const("Eq", [LU]), BVar(2), BVar(1), BVar(0)), SORT_V)),
           ForallE("base", Apps(BVar(0), BVar(1), Apps(Const("Eq.refl", [LU]), BVar(2), BVar(1))),
             ForallE("y", BVar(3),
               ForallE("t", Apps(Const("Eq", [LU]), BVar(4), BVar(3), BVar(0)),
                 Apps(BVar(3), BVar(1), BVar(0)))))))),
     "Eq", 2, 1, 1, 1, 1,
     [("Eq.refl", 0,
       Lam("a", SORT_U,
         Lam("x", BVar(0),
           Lam("motive", ForallE("y", BVar(1), ForallE("h", Apps(Const("Eq", [LU]), BVar(2), BVar(1), BVar(0)), SORT_V)),
             Lam("base", Apps(BVar(0), BVar(1), Apps(Const("Eq.refl", [LU]), BVar(2), BVar(1))),
               BVar(0))))))],
     0),
]

NAT_DECLS = [
    ("Induct", "Nat", [], TYPE0, 0, 0, ["Nat.zero", "Nat.succ"], 1, 0),
    ("Ctor", "Nat.zero", [], Const("Nat"), "Nat", 0, 0, 0),
    ("Ctor", "Nat.succ", [], ForallE("n", Const("Nat"), Const("Nat")), "Nat", 1, 0, 1),
    ("Rec", "Nat.rec", ["u"],
     ForallE("motive", ForallE("n", Const("Nat"), SORT_U),
       ForallE("z", App(BVar(0), Const("Nat.zero")),
         ForallE("s", ForallE("n", Const("Nat"), ForallE("ih", App(BVar(2), BVar(0)), App(BVar(3), App(Const("Nat.succ"), BVar(1))))),
           ForallE("t", Const("Nat"), App(BVar(3), BVar(0)))))),
     "Nat", 0, 0, 1, 2, 0,
     [("Nat.zero", 0,
       Lam("motive", ForallE("n", Const("Nat"), SORT_U),
         Lam("z", App(BVar(0), Const("Nat.zero")),
           Lam("s", ForallE("n", Const("Nat"), ForallE("ih", App(BVar(2), BVar(0)), App(BVar(3), App(Const("Nat.succ"), BVar(1))))),
             BVar(1))))),
      ("Nat.succ", 1,
       Lam("motive", ForallE("n", Const("Nat"), SORT_U),
         Lam("z", App(BVar(0), Const("Nat.zero")),
           Lam("s", ForallE("n", Const("Nat"), ForallE("ih", App(BVar(2), BVar(0)), App(BVar(3), App(Const("Nat.succ"), BVar(1))))),
             Lam("n", Const("Nat"),
               Apps(BVar(1), BVar(0), Apps(Const("Nat.rec", [LU]), BVar(3), BVar(2), BVar(1), BVar(0))))))))],
     0),
]

PROD_DECLS = [
    ("Induct", "Prod", ["u", "v"],
     ForallE("a", SORT_U, ForallE("b", SORT_V, Sort(LMax(LSucc(LZero()), LMax(LU, LV))))),
     2, 0, ["Prod.mk"], 0, 0),
    ("Ctor", "Prod.mk", ["u", "v"],
     ForallE("a", SORT_U, ForallE("b", SORT_V,
       ForallE("fst", BVar(1), ForallE("snd", BVar(1),
         Apps(Const("Prod", [LU, LV]), BVar(3), BVar(2)))))),
     "Prod", 0, 2, 2),
]

IFF_DECLS = [
    ("Induct", "Iff", [], ForallE("a", PROP, ForallE("b", PROP, PROP)), 2, 0, ["Iff.intro"], 0, 0),
    ("Ctor", "Iff.intro", [],
     ForallE("a", PROP, ForallE("b", PROP,
       ForallE("mp", ForallE("_", BVar(1), BVar(1)),
         ForallE("mpr", ForallE("_", BVar(1), BVar(3)),
           Apps(Const("Iff"), BVar(3), BVar(2)))))),
     "Iff", 0, 2, 2),
]

NONEMPTY_DECLS = [
    ("Induct", "Nonempty", ["u"], ForallE("a", SORT_U, PROP), 1, 0, ["Nonempty.intro"], 0, 0),
    ("Ctor", "Nonempty.intro", ["u"],
     ForallE("a", SORT_U, ForallE("val", BVar(0), App(Const("Nonempty", [LU]), BVar(1)))),
     "Nonempty", 0, 1, 1),
]

QUOT_DECLS = [
    ("Quot", "Quot", ["u"],
     ForallE("a", SORT_U, ForallE("r", ForallE("_", BVar(0), ForallE("_", BVar(1), PROP)), SORT_U)), 0),
    ("Quot", "Quot.mk", ["u"],
     ForallE("a", SORT_U, ForallE("r", ForallE("_", BVar(0), ForallE("_", BVar(1), PROP)),
       ForallE("x", BVar(1), Apps(Const("Quot", [LU]), BVar(2), BVar(1))))), 1),
    ("Quot", "Quot.lift", ["u", "v"],
     ForallE("a", SORT_U, ForallE("r", ForallE("_", BVar(0), ForallE("_", BVar(1), PROP)),
       ForallE("b", SORT_V, ForallE("f", ForallE("_", BVar(2), BVar(1)),
         ForallE("h", ForallE("x", BVar(3), ForallE("y", BVar(4), ForallE("_", Apps(BVar(4), BVar(1), BVar(0)),
           Apps(Const("Eq", [LV]), BVar(4), App(BVar(3), BVar(2)), App(BVar(3), BVar(1)))))),
           ForallE("q", Apps(Const("Quot", [LU]), BVar(4), BVar(3)), BVar(3))))))), 2),
    ("Quot", "Quot.ind", ["u"],
     ForallE("a", SORT_U, ForallE("r", ForallE("_", BVar(0), ForallE("_", BVar(1), PROP)),
       ForallE("b", ForallE("_", Apps(Const("Quot", [LU]), BVar(1), BVar(0)), PROP),
         ForallE("h", ForallE("x", BVar(2), App(BVar(1), Apps(Const("Quot.mk", [LU]), BVar(3), BVar(2), BVar(0)))),
           ForallE("q", Apps(Const("Quot", [LU]), BVar(3), BVar(2)), App(BVar(2), BVar(0))))))), 3),
]

passed = 0
def run_case(name, data, expect_ok, extra_args=(), expect_prefix=None):
    global passed
    p = os.path.join(TMP, f"{name}.ev")
    with open(p, "wb") as f:
        f.write(data)
    cmd = [LEMMYK] + list(extra_args) + [p]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if expect_ok:
        if r.returncode != 0:
            raise AssertionError(f"CASE {name} EXPECTED OK, GOT rc={r.returncode} stderr={r.stderr!r}")
        if expect_prefix and not r.stdout.startswith(expect_prefix):
            raise AssertionError(f"CASE {name} stdout={r.stdout!r} expected prefix {expect_prefix!r}")
    else:
        if r.returncode == 0:
            raise AssertionError(f"CASE {name} EXPECTED REJECT, GOT OK stdout={r.stdout!r}")
    passed += 1

# === POSITIVE CASES ===

# P1: Propositional identity + --stmt-hash + --content-hash + --proved-only
stmt_id = ForallE("P", PROP, ForallE("p", BVar(0), BVar(1)))
proof_id = Lam("P", PROP, Lam("p", BVar(0), BVar(0)))
d1, sh1 = encode_cic([("Thm", "id_prop", [], stmt_id, proof_id)], "id_prop", stmt_id)
run_case("p1_id", d1, True,
         ["--proved-only", "--stmt-hash", sh1.hex(), "--content-hash", sha256(d1).hex()],
         f"proved {sh1.hex()}")

# P2: Alpha-invariance & binder-info irrelevance of stmt_hash
stmt_id_alpha = ForallE("Q", PROP, ForallE("q", BVar(0), BVar(1), bi=1), bi=2)
d2, sh2 = encode_cic([("Thm", "id_prop2", [], stmt_id, proof_id)], "id_prop2", stmt_id_alpha)
assert sh1 == sh2, "alpha stmt_hash must match!"
run_case("p2_alpha", d2, True, ["--stmt-hash", sh1.hex()])

# P3: Universe polymorphism & level algebra (Max u v == Max v u, IMax u 0 == 0, Succ(Max u v) == Max (Succ u) (Succ v))
ty_uv = ForallE("x", Sort(LMax(LU, LV)), Sort(LMax(LV, LU)))
val_uv = Lam("x", Sort(LMax(LV, LU)), BVar(0))
d3, _ = encode_cic([("Def", "lvl_comm", ["u", "v"], ty_uv, val_uv, 1, 1)], "lvl_comm", ty_uv)
run_case("p3_levels", d3, True)

# P4: Beta + Zeta + Delta reduction
nat_add_def = ("Def", "Nat.add", [],
  ForallE("a", Const("Nat"), ForallE("b", Const("Nat"), Const("Nat"))),
  Lam("a", Const("Nat"), Lam("b", Const("Nat"),
    Apps(Const("Nat.rec", [LSucc(LZero())]),
         Lam("_", Const("Nat"), Const("Nat")),
         BVar(1),
         Lam("k", Const("Nat"), Lam("ih", Const("Nat"), App(Const("Nat.succ"), BVar(0)))),
         BVar(0)))),
  1, 1)
stmt_2p3 = Apps(Const("Eq", [LSucc(LZero())]), Const("Nat"),
                LetE("two", Const("Nat"), LitNat(2), Apps(Const("Nat.add"), BVar(0), LitNat(3))),
                LitNat(5))
proof_2p3 = Apps(Const("Eq.refl", [LSucc(LZero())]), Const("Nat"), LitNat(5))
d4, _ = encode_cic(EQ_DECLS + NAT_DECLS + [nat_add_def, ("Thm", "two_plus_three", [], stmt_2p3, proof_2p3)],
                   "two_plus_three", stmt_2p3)
run_case("p4_beta_zeta_delta_iota_litnat", d4, True)

# P5: Proof irrelevance in Sort(Zero) (Prop)
stmt_pirrel = ForallE("P", PROP, ForallE("h1", BVar(0), ForallE("h2", BVar(1),
                Apps(Const("Eq", [LZero()]), BVar(2), BVar(1), BVar(0)))))
proof_pirrel = Lam("P", PROP, Lam("h1", BVar(0), Lam("h2", BVar(1),
                Apps(Const("Eq.refl", [LZero()]), BVar(2), BVar(1)))))
d5, _ = encode_cic(EQ_DECLS + [("Thm", "pirrel", [], stmt_pirrel, proof_pirrel)], "pirrel", stmt_pirrel)
run_case("p5_proof_irrelevance", d5, True)

# P6: Eta for lambdas
stmt_eta = ForallE("A", TYPE0, ForallE("B", TYPE0,
             ForallE("f", ForallE("_", BVar(1), BVar(1)),
               Apps(Const("Eq", [LSucc(LZero())]),
                    ForallE("_", BVar(2), BVar(2)),
                    BVar(0),
                    Lam("x", BVar(2), App(BVar(1), BVar(0)))))))
proof_eta = Lam("A", TYPE0, Lam("B", TYPE0,
              Lam("f", ForallE("_", BVar(1), BVar(1)),
                Apps(Const("Eq.refl", [LSucc(LZero())]), ForallE("_", BVar(2), BVar(2)), BVar(0)))))
d6, _ = encode_cic(EQ_DECLS + [("Thm", "lam_eta", [], stmt_eta, proof_eta)], "lam_eta", stmt_eta)
run_case("p6_lambda_eta", d6, True)

# P7: Structure Proj reduction + Structure Eta on Prod
L1 = LSucc(LZero())
stmt_proj = ForallE("A", TYPE0, ForallE("B", TYPE0, ForallE("a", BVar(1), ForallE("b", BVar(1),
              Apps(Const("Eq", [L1]), BVar(3),
                   Proj("Prod", 0, Apps(Const("Prod.mk", [L1, L1]), BVar(3), BVar(2), BVar(1), BVar(0))),
                   BVar(1))))))
proof_proj = Lam("A", TYPE0, Lam("B", TYPE0, Lam("a", BVar(1), Lam("b", BVar(1),
               Apps(Const("Eq.refl", [L1]), BVar(3), BVar(1))))))
d7a, _ = encode_cic(EQ_DECLS + PROD_DECLS + [("Thm", "proj_fst", [], stmt_proj, proof_proj)], "proj_fst", stmt_proj)
run_case("p7a_proj_reduction", d7a, True)

stmt_seta = ForallE("A", TYPE0, ForallE("B", TYPE0,
              ForallE("p", Apps(Const("Prod", [L1, L1]), BVar(1), BVar(0)),
                Apps(Const("Eq", [L1]),
                     Apps(Const("Prod", [L1, L1]), BVar(2), BVar(1)),
                     Apps(Const("Prod.mk", [L1, L1]), BVar(2), BVar(1),
                          Proj("Prod", 0, BVar(0)), Proj("Prod", 1, BVar(0))),
                     BVar(0)))))
proof_seta = Lam("A", TYPE0, Lam("B", TYPE0,
               Lam("p", Apps(Const("Prod", [L1, L1]), BVar(1), BVar(0)),
                 Apps(Const("Eq.refl", [L1]), Apps(Const("Prod", [L1, L1]), BVar(2), BVar(1)), BVar(0)))))
d7b, _ = encode_cic(EQ_DECLS + PROD_DECLS + [("Thm", "struct_eta", [], stmt_seta, proof_seta)], "struct_eta", stmt_seta)
run_case("p7b_struct_eta", d7b, True)

# P8: K-like reduction on Eq.rec with abstract proof h : Eq a a
stmt_k = ForallE("A", TYPE0, ForallE("a", BVar(0),
           ForallE("P", ForallE("_", BVar(1), TYPE0),
             ForallE("x", App(BVar(0), BVar(1)),
               ForallE("h", Apps(Const("Eq", [L1]), BVar(3), BVar(2), BVar(2)),
                 Apps(Const("Eq", [L1]), App(BVar(2), BVar(3)),
                      Apps(Const("Eq.rec", [L1, L1]), BVar(4), BVar(3),
                           Lam("y", BVar(4), Lam("_", Apps(Const("Eq", [L1]), BVar(5), BVar(4), BVar(0)), App(BVar(4), BVar(1)))),
                           BVar(1), BVar(3), BVar(0)),
                      BVar(1)))))))
proof_k = Lam("A", TYPE0, Lam("a", BVar(0),
            Lam("P", ForallE("_", BVar(1), TYPE0),
              Lam("x", App(BVar(0), BVar(1)),
                Lam("h", Apps(Const("Eq", [L1]), BVar(3), BVar(2), BVar(2)),
                  Apps(Const("Eq.refl", [L1]), App(BVar(2), BVar(3)), BVar(1)))))))
d8, _ = encode_cic(EQ_DECLS + [("Thm", "eq_k", [], stmt_k, proof_k)], "eq_k", stmt_k)
run_case("p8_k_reduction", d8, True)

# P9: Allowlisted axioms: propext, Classical.choice, Quot.sound + Quot.lift reduction
propext_decl = ("Axiom", "propext", [],
  ForallE("a", PROP, ForallE("b", PROP,
    ForallE("h", Apps(Const("Iff"), BVar(1), BVar(0)),
      Apps(Const("Eq", [L1]), PROP, BVar(2), BVar(1))))), 0)
choice_decl = ("Axiom", "Classical.choice", ["u"],
  ForallE("a", SORT_U, ForallE("h", App(Const("Nonempty", [LU]), BVar(0)), BVar(1))), 0)
qsound_decl = ("Axiom", "Quot.sound", ["u"],
  ForallE("a", SORT_U, ForallE("r", ForallE("_", BVar(0), ForallE("_", BVar(1), PROP)),
    ForallE("x", BVar(1), ForallE("y", BVar(2),
      ForallE("h", Apps(BVar(2), BVar(1), BVar(0)),
        Apps(Const("Eq", [LU]), Apps(Const("Quot", [LU]), BVar(4), BVar(3)),
             Apps(Const("Quot.mk", [LU]), BVar(4), BVar(3), BVar(2)),
             Apps(Const("Quot.mk", [LU]), BVar(4), BVar(3), BVar(1)))))))), 0)
# Prove Quot.lift f h (Quot.mk r x) = f x by Eq.refl
stmt_qlift = ForallE("A", TYPE0, ForallE("r", ForallE("_", BVar(0), ForallE("_", BVar(1), PROP)),
               ForallE("B", TYPE0, ForallE("f", ForallE("_", BVar(2), BVar(1)),
                 ForallE("h", ForallE("x", BVar(3), ForallE("y", BVar(4), ForallE("_", Apps(BVar(4), BVar(1), BVar(0)),
                   Apps(Const("Eq", [L1]), BVar(4), App(BVar(3), BVar(2)), App(BVar(3), BVar(1)))))),
                   ForallE("x", BVar(4),
                     Apps(Const("Eq", [L1]), BVar(3),
                          Apps(Const("Quot.lift", [L1, L1]), BVar(5), BVar(4), BVar(3), BVar(2), BVar(1),
                               Apps(Const("Quot.mk", [L1]), BVar(5), BVar(4), BVar(0))),
                          App(BVar(2), BVar(0)))))))))
proof_qlift = Lam("A", TYPE0, Lam("r", ForallE("_", BVar(0), ForallE("_", BVar(1), PROP)),
                Lam("B", TYPE0, Lam("f", ForallE("_", BVar(2), BVar(1)),
                  Lam("h", ForallE("x", BVar(3), ForallE("y", BVar(4), ForallE("_", Apps(BVar(4), BVar(1), BVar(0)),
                    Apps(Const("Eq", [L1]), BVar(4), App(BVar(3), BVar(2)), App(BVar(3), BVar(1)))))),
                    Lam("x", BVar(4),
                      Apps(Const("Eq.refl", [L1]), BVar(3), App(BVar(2), BVar(0)))))))))
d9, _ = encode_cic(
  EQ_DECLS + IFF_DECLS + NONEMPTY_DECLS + QUOT_DECLS +
  [propext_decl, choice_decl, qsound_decl, ("Thm", "quot_beta", [], stmt_qlift, proof_qlift)],
  "quot_beta", stmt_qlift)
run_case("p9_allowlisted_axioms_and_quot", d9, True)

# P10: Fuzz Evidence Record (valid) -> passes default, rejected by --proved-only
f_gh = sha256(b"lemmy.gen.Arbitrary.v1")
f_seed = 0x4C454D4D595F3031 ^ struct.unpack("<Q", sh1[:8])[0]
fuzz_ok = encode_fuzz(sh1, f_gh, f_seed, 1024, 4096)
run_case("p10_fuzz_ok", fuzz_ok, True, ["--stmt-hash", sh1.hex()], f"fuzzed {sh1.hex()}")
run_case("n10_fuzz_proved_only", fuzz_ok, False, ["--proved-only"])

# === ADVERSARIAL NEGATIVE CASES ===

# N1: Forbidden axiom (sorryAx / custom axiom)
d_sorry, _ = encode_cic([
  ("Axiom", "sorryAx", ["u"], ForallE("a", SORT_U, BVar(0)), 0),
  ("Thm", "bad", [], ForallE("P", PROP, BVar(0)),
   Lam("P", PROP, App(Const("sorryAx", [LZero()]), BVar(0))))
], "bad", ForallE("P", PROP, BVar(0)))
run_case("n1_sorry_axiom", d_sorry, False)

# N2: Forged allowlisted axiom name (`axiom propext : ∀ P : Prop, P`)
d_forged_propext, _ = encode_cic([
  ("Axiom", "propext", [], ForallE("P", PROP, BVar(0)), 0),
  ("Thm", "bad", [], ForallE("P", PROP, BVar(0)), Const("propext"))
], "bad", ForallE("P", PROP, BVar(0)))
run_case("n2_forged_propext", d_forged_propext, False)

# N3: Forged Nonempty + Classical.choice
forged_ne = [
  ("Induct", "Nonempty", ["u"], ForallE("a", SORT_U, PROP), 1, 0, ["Nonempty.fake"], 0, 0),
  ("Ctor", "Nonempty.fake", ["u"], ForallE("a", SORT_U, App(Const("Nonempty", [LU]), BVar(0))), "Nonempty", 0, 1, 0),
  choice_decl,
  ("Thm", "bad", [], ForallE("P", PROP, BVar(0)),
   Lam("P", PROP, Apps(Const("Classical.choice", [LZero()]), BVar(0), App(Const("Nonempty.fake", [LZero()]), BVar(0)))))
]
d_forged_ne, _ = encode_cic(forged_ne, "bad", ForallE("P", PROP, BVar(0)))
run_case("n3_forged_nonempty", d_forged_ne, False)

# N4: Unsafe flag on Inductive
d_unsafe, _ = encode_cic([
  ("Induct", "U", [], TYPE0, 0, 0, [], 0, 1),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
run_case("n4_unsafe_induct", d_unsafe, False)

# N5: Theorem NOT in Prop (type is Type 0)
d_thm_type, _ = encode_cic([
  ("Thm", "not_prop", [], ForallE("a", TYPE0, BVar(0)), Lam("a", TYPE0, BVar(0)))
], "not_prop", ForallE("a", TYPE0, BVar(0)))
run_case("n5_thm_not_prop", d_thm_type, False)

# N6: Ill-typed proof / Eq.refl proving 2 = 3
stmt_2eq3 = Apps(Const("Eq", [L1]), Const("Nat"), LitNat(2), LitNat(3))
d_2eq3, _ = encode_cic(EQ_DECLS + NAT_DECLS + [("Thm", "bad_eq", [], stmt_2eq3, Apps(Const("Eq.refl", [L1]), Const("Nat"), LitNat(2)))],
                       "bad_eq", stmt_2eq3)
run_case("n6_two_eq_three", d_2eq3, False)

# N7: Proof irrelevance MUST NOT apply in Type 0 (Sort 1)!
stmt_bad_irrel = ForallE("A", TYPE0, ForallE("x", BVar(0), ForallE("y", BVar(1),
                   Apps(Const("Eq", [L1]), BVar(2), BVar(1), BVar(0)))))
proof_bad_irrel = Lam("A", TYPE0, Lam("x", BVar(0), Lam("y", BVar(1),
                    Apps(Const("Eq.refl", [L1]), BVar(2), BVar(1)))))
d_bad_irrel, _ = encode_cic(EQ_DECLS + [("Thm", "bad_irrel", [], stmt_bad_irrel, proof_bad_irrel)], "bad_irrel", stmt_bad_irrel)
run_case("n7_type_irrelevance_rejected", d_bad_irrel, False)

# N8: Non-strictly-positive inductive (Russell paradox)
d_neg_pos, _ = encode_cic([
  ("Induct", "Bad", [], TYPE0, 0, 0, ["Bad.mk"], 1, 0),
  ("Ctor", "Bad.mk", [], ForallE("f", ForallE("_", Const("Bad"), Const("Bad")), Const("Bad")), "Bad", 0, 0, 1),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
run_case("n8_negative_inductive", d_neg_pos, False)

# N9: Universe inconsistency (Type 0 field inside Type 0 inductive -> Sort 2 > Sort 1)
d_univ_bad, _ = encode_cic([
  ("Induct", "Big", [], TYPE0, 0, 0, ["Big.mk"], 0, 0),
  ("Ctor", "Big.mk", [], ForallE("T", TYPE0, Const("Big")), "Big", 0, 0, 1),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
run_case("n9_universe_violation", d_univ_bad, False)

# N10: Large elimination out of multi-constructor Prop (`Or.rec.{u}`)
or_bad_rec = [
  ("Induct", "Or", [], ForallE("a", PROP, ForallE("b", PROP, PROP)), 2, 0, ["Or.inl", "Or.inr"], 0, 0),
  ("Ctor", "Or.inl", [], ForallE("a", PROP, ForallE("b", PROP, ForallE("h", BVar(1), Apps(Const("Or"), BVar(2), BVar(1))))), "Or", 0, 2, 1),
  ("Ctor", "Or.inr", [], ForallE("a", PROP, ForallE("b", PROP, ForallE("h", BVar(0), Apps(Const("Or"), BVar(2), BVar(1))))), "Or", 1, 2, 1),
  ("Rec", "Or.rec", ["u"],
   ForallE("a", PROP, ForallE("b", PROP,
     ForallE("m", SORT_U,
       ForallE("l", ForallE("_", BVar(2), BVar(1)),
         ForallE("r", ForallE("_", BVar(2), BVar(2)),
           ForallE("t", Apps(Const("Or"), BVar(4), BVar(3)), BVar(3))))))),
   "Or", 2, 0, 1, 2, 0,
   [("Or.inl", 1, Lam("a", PROP, Lam("b", PROP, Lam("m", SORT_U, Lam("l", ForallE("_", BVar(2), BVar(1)), Lam("r", ForallE("_", BVar(2), BVar(2)), Lam("h", BVar(4), App(BVar(2), BVar(0))))))))),
    ("Or.inr", 1, Lam("a", PROP, Lam("b", PROP, Lam("m", SORT_U, Lam("l", ForallE("_", BVar(2), BVar(1)), Lam("r", ForallE("_", BVar(2), BVar(2)), Lam("h", BVar(3), App(BVar(1), BVar(0)))))))))],
   0),
  ("Thm", "ok", [], stmt_id, proof_id)
]
d_or_large, _ = encode_cic(or_bad_rec, "ok", stmt_id)
run_case("n10_large_elim_prop", d_or_large, False)

# N11: Illegal projection of Type field from Prop structure (`Ex.mk : A → Ex A`, `Proj("Ex", 0, h)`)
ex_proj_bad = [
  ("Induct", "Ex", [], ForallE("A", TYPE0, PROP), 1, 0, ["Ex.mk"], 0, 0),
  ("Ctor", "Ex.mk", [], ForallE("A", TYPE0, ForallE("x", BVar(0), App(Const("Ex"), BVar(1)))), "Ex", 0, 1, 1),
  ("Def", "extract", [], ForallE("A", TYPE0, ForallE("h", App(Const("Ex"), BVar(0)), BVar(1))),
   Lam("A", TYPE0, Lam("h", App(Const("Ex"), BVar(0)), Proj("Ex", 0, BVar(0)))), 1, 1),
]
d_prop_proj, _ = encode_cic(ex_proj_bad, "extract",
                            ForallE("A", TYPE0, ForallE("h", App(Const("Ex"), BVar(0)), BVar(1))))
run_case("n11_prop_projection_escape", d_prop_proj, False)

# N12: Forged recursor iota rule RHS (swapped Nat.zero rule)
bad_nat_rec = list(NAT_DECLS)
bad_nat_rec[3] = ("Rec", "Nat.rec", ["u"], NAT_DECLS[3][3], "Nat", 0, 0, 1, 2, 0,
  [("Nat.zero", 0,
    Lam("motive", ForallE("n", Const("Nat"), SORT_U),
      Lam("z", App(BVar(0), Const("Nat.zero")),
        Lam("s", ForallE("n", Const("Nat"), ForallE("ih", App(BVar(2), BVar(0)), App(BVar(3), App(Const("Nat.succ"), BVar(1))))),
          Apps(BVar(0), Const("Nat.zero"), BVar(1)))))),
   NAT_DECLS[3][10][1]], 0)
d_bad_rec, _ = encode_cic(bad_nat_rec + [("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)
run_case("n12_forged_recursor_rhs", d_bad_rec, False)

# N13: Illegal K-flag on Nat.rec
bad_k_nat = list(NAT_DECLS)
bad_k_nat[3] = tuple(list(NAT_DECLS[3][:9]) + [1, NAT_DECLS[3][10], 0])
d_bad_k, _ = encode_cic(bad_k_nat + [("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)
run_case("n13_illegal_k_flag", d_bad_k, False)

# N14: Target decl points to an Axiom
d_target_ax, _ = encode_cic(EQ_DECLS + IFF_DECLS + [propext_decl], "propext", propext_decl[3])
run_case("n14_target_is_axiom", d_target_ax, False)

# N15: Tampered stmt_hash (1 bit flipped) & caller --stmt-hash mismatch
bad_sh = bytes([sh1[0] ^ 1]) + sh1[1:]
d_bad_sh, _ = encode_cic([("Thm", "id_prop", [], stmt_id, proof_id)], "id_prop", stmt_id, override_stmt_hash=bad_sh)
run_case("n15a_tampered_stmt_hash", d_bad_sh, False)
run_case("n15b_cli_stmt_hash_mismatch", d1, False, ["--stmt-hash", bad_sh.hex()])
run_case("n15c_cli_content_hash_mismatch", d1, False, ["--content-hash", bad_sh.hex()])

# N16: Binary framing / DAG / Fuzz negative tests
run_case("n16a_bad_magic", b"XXXX" + d1[4:], False)
run_case("n16b_bad_version", b"LMEV\x02" + d1[5:], False)
run_case("n16c_nonzero_flags", b"LMEV\x01\x01\x01\x00" + d1[8:], False)
run_case("n16d_trailing_byte", d1 + b"\x00", False)
run_case("n16e_truncated", d1[:-5], False)
# Non-DAG forward reference in level table: levels[0] = Succ(0)
bad_dag = b"LMEV\x01\x01\x00\x00" + u32(0) + u32(1) + u8(1) + u32(0) + u32(0) + u32(0) + u32(0) + u32(0) + bytes(32)
run_case("n16f_non_dag_level", bad_dag, False)
# Invalid Fuzz records
run_case("n16g_fuzz_zero_samples", encode_fuzz(sh1, f_gh, f_seed, 0, 0), False)
run_case("n16h_fuzz_draws_lt_n", encode_fuzz(sh1, f_gh, f_seed, 100, 99), False)
run_case("n16i_fuzz_draws_gt_16n", encode_fuzz(sh1, f_gh, f_seed, 100, 1601), False)
run_case("n16j_fuzz_short", fuzz_ok[:-1], False)

# N17: Unbound BVar / FVar / duplicate decl / non-canonical LitNat / bad binder_info
d_bvar, _ = encode_cic([("Thm", "bad_bv", [], stmt_id, BVar(0))], "bad_bv", stmt_id)
run_case("n17a_unbound_bvar", d_bvar, False)
d_fvar, _ = encode_cic([("Thm", "bad_fv", [], stmt_id, FVar(77))], "bad_fv", stmt_id)
run_case("n17b_unbound_fvar", d_fvar, False)
d_dup, _ = encode_cic([("Thm", "id_prop", [], stmt_id, proof_id), ("Thm", "id_prop", [], stmt_id, proof_id)], "id_prop", stmt_id)
run_case("n17c_dup_decl", d_dup, False)
# Non-canonical LitNat with trailing zero byte [0x01, 0x00]
bad_litnat = b"LMEV\x01\x01\x00\x00" + u32(0) + u32(0) + u32(1) + u8(8) + u32(2) + b"\x01\x00" + u32(0) + u32(0) + u32(0) + bytes(32)
run_case("n17d_noncanon_litnat", bad_litnat, False)
# Invalid binder_info = 4 on ForallE
bad_bi = b"LMEV\x01\x01\x00\x00" + u32(1) + bstr("x") + u32(1) + u8(0) + u32(2) + u8(2) + u32(0) + u8(6) + u32(0) + u8(4) + u32(0) + u32(0) + u32(0) + u32(0) + u32(0) + bytes(32)
run_case("n17e_invalid_bi", bad_bi, False)

# N18: Hardened soundness attacks
d_interleaved, _ = encode_cic([
  ("Induct", "Bad", [], TYPE0, 0, 0, ["Bad.mk"], 1, 0),
  ("Def", "NegBad", [], TYPE0, ForallE("_", Const("Bad"), PROP), 1, 1),
  ("Ctor", "Bad.mk", [], ForallE("_", Const("NegBad"), Const("Bad")), "Bad", 0, 0, 1),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
run_case("n18a_interleaved_def_before_ctor", d_interleaved, False)

d_missing_ctor, _ = encode_cic([
  ("Induct", "Ghost", [], TYPE0, 0, 0, ["Ghost.mk"], 0, 0),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
run_case("n18b_missing_ctor", d_missing_ctor, False)

d_fake_nonrec, _ = encode_cic([
  ("Induct", "Stream", [], TYPE0, 0, 0, ["Stream.mk"], 0, 0),
  ("Ctor", "Stream.mk", [], ForallE("_", Const("Stream"), Const("Stream")), "Stream", 0, 0, 1),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
run_case("n18c_fake_nonrec_inductive", d_fake_nonrec, False)

d_forged_nat, _ = encode_cic([
  ("Induct", "Nat", [], PROP, 0, 0, [], 0, 0),
  ("Thm", "bad_nat", [], Const("Nat"), LitNat(0))
], "bad_nat", Const("Nat"))
run_case("n18d_forged_empty_nat_lit", d_forged_nat, False)

d_forged_str1, _ = encode_cic([
  ("Induct", "String", [], PROP, 0, 0, [], 0, 0),
  ("Thm", "bad_str", [], Const("String"), LitStr("a"))
], "bad_str", Const("String"))
run_case("n18e_forged_empty_string_lit", d_forged_str1, False)

d_forged_str2, _ = encode_cic([
  ("Induct", "Empty", [], TYPE0, 0, 0, [], 0, 0),
  ("Induct", "String", [], TYPE0, 0, 0, ["String.mk"], 0, 0),
  ("Ctor", "String.mk", [], ForallE("_", Const("Empty"), Const("String")), "String", 0, 0, 1),
  ("Def", "bad_s", [], Const("String"), LitStr("a"), 1, 1)
], "bad_s", Const("String"))
run_case("n18f_forged_uninhabited_string", d_forged_str2, False)

d_forged_iff, _ = encode_cic(EQ_DECLS + [
  ("Induct", "Iff", [], ForallE("a", PROP, ForallE("b", PROP, PROP)), 2, 0, ["Iff.fake"], 0, 0),
  ("Ctor", "Iff.fake", [], ForallE("a", PROP, ForallE("b", PROP, Apps(Const("Iff"), BVar(1), BVar(0)))), "Iff", 0, 2, 0),
  propext_decl,
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
run_case("n18g_forged_iff_propext", d_forged_iff, False)

# P11: Valid LitStr with canonical Lean-4 String (String.mk : List Char -> String, List.nil)
STR_DECLS = [
  ("Induct", "Char", [], TYPE0, 0, 0, [], 0, 0),
  ("Induct", "List", ["u"], ForallE("a", Sort(LSucc(LU)), Sort(LSucc(LU))), 1, 0, ["List.nil", "List.cons"], 1, 0),
  ("Ctor", "List.nil", ["u"], ForallE("a", Sort(LSucc(LU)), App(Const("List", [LU]), BVar(0))), "List", 0, 1, 0),
  ("Ctor", "List.cons", ["u"], ForallE("a", Sort(LSucc(LU)), ForallE("h", BVar(0), ForallE("t", App(Const("List", [LU]), BVar(1)), App(Const("List", [LU]), BVar(2))))), "List", 1, 1, 2),
  ("Induct", "String", [], TYPE0, 0, 0, ["String.mk"], 0, 0),
  ("Ctor", "String.mk", [], ForallE("data", App(Const("List", [LZero()]), Const("Char")), Const("String")), "String", 0, 0, 1),
]
stmt_str = Apps(Const("Eq", [L1]), Const("String"), LitStr("lemmy"), LitStr("lemmy"))
d_str_ok, _ = encode_cic(EQ_DECLS + STR_DECLS + [("Thm", "str_refl", [], stmt_str, Apps(Const("Eq.refl", [L1]), Const("String"), LitStr("lemmy")))],
                         "str_refl", stmt_str)
run_case("p11_valid_string_lit", d_str_ok, True)

# P12: Exponentially-shared 25-level diamond DAG (2^25 = 33.5M unshared leaves, ~60 DAG nodes)
memo_eh = {}
def hash_expr_memo(lparams, e):
    key = (tuple(lparams), id(e))
    if key in memo_eh:
        return memo_eh[key]
    t = e[0]
    if t == "App":
        h = sha256(b"LME4" + hash_expr_memo(lparams, e[1]) + hash_expr_memo(lparams, e[2]))
    elif t == "ForallE":
        h = sha256(b"LME6" + hash_expr_memo(lparams, e[3]) + hash_expr_memo(lparams, e[4]))
    else:
        h = hash_expr(lparams, e)
    memo_eh[key] = h
    return h

def build_diamond_dag():
    b = Builder()
    memo_id = {}
    def add_e(x):
        if id(x) in memo_id:
            return memo_id[id(x)]
        t = x[0]
        if t == "App":
            key = (4, add_e(x[1]), add_e(x[2]))
        elif t == "ForallE":
            key = (6, b.s(x[1]), x[2], add_e(x[3]), add_e(x[4]))
        elif t == "Lam":
            key = (5, b.s(x[1]), x[2], add_e(x[3]), add_e(x[4]))
        else:
            eid = b.e(x)
            memo_id[id(x)] = eid
            return eid
        if key not in b.emap:
            b.emap[key] = len(b.exprs)
            b.exprs.append(key)
        memo_id[id(x)] = b.emap[key]
        return b.emap[key]
    t_const = Const("True")
    p_const = Const("PairP")
    cur = t_const
    for _ in range(25):
        cur = App(App(p_const, cur), cur)
    stmt_dag = ForallE("h", cur, cur)
    proof_dag = Lam("h", cur, BVar(0))
    sh_dag = sha256(b"LMSTMTv1" + u32(0) + hash_expr_memo([], stmt_dag))
    enc_decls = [
        (3, b.s("True"), [], add_e(PROP), 0, 0, [b.s("True.intro")], 0, 0),
        (4, b.s("True.intro"), [], add_e(t_const), b.s("True"), 0, 0, 0),
        (3, b.s("PairP"), [], add_e(ForallE("a", PROP, ForallE("b", PROP, PROP))), 2, 0, [], 0, 0),
        (2, b.s("diamond25"), [], add_e(stmt_dag), add_e(proof_dag)),
    ]
    tstr = b.s("diamond25")
    sid = add_e(stmt_dag)
    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(len(b.strings))
    for s in b.strings: out += bstr(s)
    out += u32(len(b.levels))
    for lv in b.levels:
        out += u8(lv[0])
        for v in lv[1:]: out += u32(v)
    out += u32(len(b.exprs))
    for ex in b.exprs:
        tag = ex[0]
        out += u8(tag)
        if tag in (0, 1, 2, 9): out += u32(ex[1])
        elif tag == 3:
            out += u32(ex[1]) + u32(len(ex[2]))
            for lv in ex[2]: out += u32(lv)
        elif tag == 4: out += u32(ex[1]) + u32(ex[2])
        elif tag in (5, 6): out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
    out += u32(len(enc_decls))
    for ed in enc_decls:
        tag, ns, lps, tid = ed[0], ed[1], ed[2], ed[3]
        out += u8(tag) + u32(ns) + u32(len(lps)) + b"".join(u32(p) for p in lps) + u32(tid)
        if tag == 2: out += u32(ed[4])
        elif tag == 3:
            out += u32(ed[4]) + u32(ed[5]) + u32(len(ed[6])) + b"".join(u32(c) for c in ed[6]) + u8(ed[7]) + u8(ed[8])
        elif tag == 4: out += u32(ed[4]) + u32(ed[5]) + u32(ed[6]) + u32(ed[7])
    out += u32(tstr) + u32(sid) + sh_dag
    return bytes(out), sh_dag

d_dag25, sh_dag25 = build_diamond_dag()
assert len(d_dag25) < 4096
run_case("p12_diamond_dag_25", d_dag25, True, ["--proved-only", "--stmt-hash", sh_dag25.hex()], f"proved {sh_dag25.hex()}")

# === REGRESSION TESTS FOR ADVERSARIAL FALSIFICATION SUITE ===

# R1 (EXPLOIT 1): Universe-polymorphic PBool.{u} : Sort u | t | f MUST NOT allow large elim PBool.rec.{v, u}!
TRUE_FALSE_DECLS = [
    ("Induct", "True", [], PROP, 0, 0, ["True.intro"], 0, 0),
    ("Ctor", "True.intro", [], Const("True"), "True", 0, 0, 0),
    ("Induct", "False", [], PROP, 0, 0, [], 0, 0),
]
pbool_exploit = TRUE_FALSE_DECLS + [
    ("Induct", "PBool", ["u"], SORT_U, 0, 0, ["PBool.t", "PBool.f"], 0, 0),
    ("Ctor", "PBool.t", ["u"], Const("PBool", [LU]), "PBool", 0, 0, 0),
    ("Ctor", "PBool.f", ["u"], Const("PBool", [LU]), "PBool", 1, 0, 0),
    ("Rec", "PBool.rec", ["v", "u"],
     ForallE("m", ForallE("_", Const("PBool", [LU]), SORT_V),
       ForallE("ht", App(BVar(0), Const("PBool.t", [LU])),
         ForallE("hf", App(BVar(1), Const("PBool.f", [LU])),
           ForallE("x", Const("PBool", [LU]), App(BVar(3), BVar(0)))))),
     "PBool", 0, 0, 1, 2, 0,
     [("PBool.t", 0, Lam("m", ForallE("_", Const("PBool", [LU]), SORT_V), Lam("ht", App(BVar(0), Const("PBool.t", [LU])), Lam("hf", App(BVar(1), Const("PBool.f", [LU])), BVar(1))))),
      ("PBool.f", 0, Lam("m", ForallE("_", Const("PBool", [LU]), SORT_V), Lam("ht", App(BVar(0), Const("PBool.t", [LU])), Lam("hf", App(BVar(1), Const("PBool.f", [LU])), BVar(0)))))],
     0),
    ("Def", "disc", [], ForallE("_", Const("PBool", [LZero()]), PROP),
     Lam("x", Const("PBool", [LZero()]),
       Apps(Const("PBool.rec", [L1, LZero()]), Lam("_", Const("PBool", [LZero()]), PROP), Const("True"), Const("False"), BVar(0))),
     1, 1),
    ("Thm", "boom", [], Const("False"),
     Apps(Lam("h", App(Const("disc"), Const("PBool.t", [LZero()])), BVar(0)), Const("True.intro"))),
]
d_r1, _ = encode_cic(pbool_exploit, "boom", Const("False"))
run_case("r1_exploit1_pbool_false", d_r1, False)

# R2 (EXPLOIT 2): IMax(u, Max(v, w)) MUST NOT equate to Max(u, Max(v, w))!
LW = LParam("w")
d_r2, _ = encode_cic(TRUE_FALSE_DECLS + [
    ("Def", "as_prop", ["u", "v", "w"],
     ForallE("A", Sort(LMax(LU, LMax(LV, LW))), Sort(LIMax(LU, LMax(LV, LW)))),
     Lam("A", Sort(LMax(LU, LMax(LV, LW))), BVar(0)),
     1, 1),
], "as_prop", ForallE("A", Sort(LMax(LU, LMax(LV, LW))), Sort(LIMax(LU, LMax(LV, LW)))))
run_case("r2_exploit2_imax_max_false", d_r2, False)

# R2b (Positive): IMax(u, Max(v, w)) == Max(IMax(u, v), IMax(u, w)) and IMax(u, IMax(v, w)) == Max(IMax(u, w), IMax(v, w))!
ty_im_dist = ForallE("A", Sort(LIMax(LU, LMax(LV, LW))), Sort(LMax(LIMax(LU, LV), LIMax(LU, LW))))
d_r2b, _ = encode_cic([
    ("Def", "imax_dist_max", ["u", "v", "w"], ty_im_dist, Lam("A", Sort(LIMax(LU, LMax(LV, LW))), BVar(0)), 1, 1),
], "imax_dist_max", ty_im_dist)
run_case("r2b_imax_dist_max_ok", d_r2b, True)

ty_im_im = ForallE("A", Sort(LIMax(LU, LIMax(LV, LW))), Sort(LMax(LIMax(LU, LW), LIMax(LV, LW))))
d_r2c, _ = encode_cic([
    ("Def", "imax_dist_imax", ["u", "v", "w"], ty_im_im, Lam("A", Sort(LIMax(LU, LIMax(LV, LW))), BVar(0)), 1, 1),
], "imax_dist_imax", ty_im_im)
run_case("r2c_imax_dist_imax_ok", d_r2c, True)

# R3 (EXPLOIT 5): Fake opaque def `Quot.mk` MUST NOT trigger `Quot.lift` reduction!
BOOL_DECLS = [
    ("Induct", "Bool", [], TYPE0, 0, 0, ["Bool.true", "Bool.false"], 0, 0),
    ("Ctor", "Bool.true", [], Const("Bool"), "Bool", 0, 0, 0),
    ("Ctor", "Bool.false", [], Const("Bool"), "Bool", 1, 0, 0),
]
fake_qmk_decls = EQ_DECLS + BOOL_DECLS + [
    QUOT_DECLS[0],  # Quot
    QUOT_DECLS[2],  # Quot.lift (no genuine Quot.mk!)
    ("Def", "R", [], ForallE("_", Const("Bool"), ForallE("_", Const("Bool"), PROP)),
     Lam("_", Const("Bool"), Lam("_", Const("Bool"), Apps(Const("Eq", [L1]), Const("Bool"), BVar(1), BVar(0)))), 1, 1),
    ("Def", "Q1", [], TYPE0, Apps(Const("Quot", [L1]), Const("Bool"), Const("R")), 1, 2),
    ("Def", "Quot.mk", [],
     ForallE("q", Const("Q1"), ForallE("_", Const("Bool"), ForallE("_", Const("Bool"), Const("Q1")))),
     Lam("q", Const("Q1"), Lam("_", Const("Bool"), Lam("_", Const("Bool"), BVar(2)))), 0, 3),
    ("Thm", "fake_quot_red", [],
     ForallE("q", Const("Q1"),
       Apps(Const("Eq", [L1]), Const("Bool"),
            Apps(Const("Quot.lift", [L1, L1]), Const("Bool"), Const("R"), Const("Bool"),
                 Lam("x", Const("Bool"), BVar(0)),
                 Lam("a", Const("Bool"), Lam("b", Const("Bool"), Lam("h", Apps(Const("R"), BVar(1), BVar(0)), BVar(0)))),
                 Apps(Const("Quot.mk"), BVar(0), Const("Bool.true"), Const("Bool.true"))),
            Const("Bool.true"))),
     Lam("q", Const("Q1"), Apps(Const("Eq.refl", [L1]), Const("Bool"), Const("Bool.true")))),
]
d_r3, _ = encode_cic(fake_qmk_decls, "fake_quot_red", fake_qmk_decls[-1][3])
run_case("r3_exploit5_fake_opaque_quot_mk", d_r3, False)

# R4 (EXPLOIT 6): 24-level exponential level diamond DAG (Zero base & Param base, no DoS hang!)
def build_lvl_diamond(use_param, depth, eq_with_succ=False):
    b = Builder()
    if use_param:
        p_s = b.s("u")
        cur_l = len(b.levels); b.levels.append((4, p_s))
        lparams = ["u"]
    else:
        cur_l = len(b.levels); b.levels.append((0,))
        lparams = []
    for _ in range(depth):
        s_l = len(b.levels); b.levels.append((1, cur_l))
        m_l = len(b.levels); b.levels.append((2, cur_l, s_l))
        cur_l = m_l
    if eq_with_succ:
        rhs_l = len(b.levels); b.levels.append((1, cur_l))
    else:
        rhs_l = cur_l
    s_lhs = len(b.exprs); b.exprs.append((2, cur_l))
    s_rhs = len(b.exprs); b.exprs.append((2, rhs_l))
    bv0 = len(b.exprs); b.exprs.append((0, 0))
    xn = b.s("x")
    ty_id = len(b.exprs); b.exprs.append((6, xn, 0, s_lhs, s_rhs))
    val_id = len(b.exprs); b.exprs.append((5, xn, 0, s_lhs, bv0))
    # Compute normalized level DAG hashes bottom-up in Python
    nlvls = []
    nmap = {}
    def intern_nl(node):
        if node not in nmap:
            nmap[node] = len(nlvls)
            nlvls.append(node)
        return nmap[node]
    def norm_max_dag(a, b_id):
        k = 0
        while a != b_id and nlvls[a][0] == 1 and nlvls[b_id][0] == 1:
            a, b_id, k = nlvls[a][1], nlvls[b_id][1], k + 1
        if a == b_id: base = a
        elif nlvls[a][0] == 0: base = b_id
        elif nlvls[b_id][0] == 0: base = a
        else: base = intern_nl((2, a, b_id))
        for _ in range(k): base = intern_nl((1, base))
        return base
    o2n = []
    for lv in b.levels:
        if lv[0] == 0: o2n.append(intern_nl((0,)))
        elif lv[0] == 1: o2n.append(intern_nl((1, o2n[lv[1]])))
        elif lv[0] == 2: o2n.append(norm_max_dag(o2n[lv[1]], o2n[lv[2]]))
        elif lv[0] == 4: o2n.append(intern_nl((4, lv[1])))
    nhashes = []
    for lv in nlvls:
        if lv[0] == 0: nhashes.append(sha256(b"LML0"))
        elif lv[0] == 1: nhashes.append(sha256(b"LML1" + nhashes[lv[1]]))
        elif lv[0] == 2: nhashes.append(sha256(b"LML2" + nhashes[lv[1]] + nhashes[lv[2]]))
        elif lv[0] == 4:
            ps = b.strings[lv[1]]
            nhashes.append(sha256(b"LML4" + u32(lparams.index(ps))))
    eh_lhs = sha256(b"LME2" + nhashes[o2n[cur_l]])
    eh_rhs = sha256(b"LME2" + nhashes[o2n[rhs_l]])
    eh_ty = sha256(b"LME6" + eh_lhs + eh_rhs)
    sh = sha256(b"LMSTMTv1" + u32(len(lparams)) + eh_ty)
    dname = b.s("ldiam")
    lp_ids = [b.s(p) for p in lparams]
    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(len(b.strings))
    for s in b.strings: out += bstr(s)
    out += u32(len(b.levels))
    for lv in b.levels:
        out += u8(lv[0])
        for v in lv[1:]: out += u32(v)
    out += u32(len(b.exprs))
    for ex in b.exprs:
        out += u8(ex[0])
        if ex[0] in (0, 2): out += u32(ex[1])
        else: out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
    out += u32(1)
    out += u8(1) + u32(dname) + u32(len(lp_ids)) + b"".join(u32(p) for p in lp_ids) + u32(ty_id) + u32(val_id) + u8(1) + u32(1)
    out += u32(dname) + u32(ty_id) + sh
    return bytes(out), sh

d_r4a, sh_r4a = build_lvl_diamond(False, 24, False)
run_case("r4a_lvl_diamond_24_zero_ok", d_r4a, True, ["--stmt-hash", sh_r4a.hex()])
d_r4b, sh_r4b = build_lvl_diamond(True, 24, False)
run_case("r4b_lvl_diamond_24_param_ok", d_r4b, True, ["--stmt-hash", sh_r4b.hex()])
d_r4c, _ = build_lvl_diamond(True, 24, True)
run_case("r4c_lvl_diamond_24_param_neq", d_r4c, False)

# R5 (EXPLOIT 7): 135-deep linear Succ chain (passes fast) + 600-deep Succ chain (fails closed, never truncates!)
def build_succ_chain(depth, off_rhs=0):
    b = Builder()
    p_s = b.s("u")
    cur_l = len(b.levels); b.levels.append((4, p_s))
    for _ in range(depth):
        nl = len(b.levels); b.levels.append((1, cur_l))
        cur_l = nl
    rhs_l = cur_l
    for _ in range(off_rhs):
        nl = len(b.levels); b.levels.append((1, rhs_l))
        rhs_l = nl
    s_lhs = len(b.exprs); b.exprs.append((2, cur_l))
    s_rhs = len(b.exprs); b.exprs.append((2, rhs_l))
    bv0 = len(b.exprs); b.exprs.append((0, 0))
    xn = b.s("x")
    ty_id = len(b.exprs); b.exprs.append((6, xn, 0, s_lhs, s_rhs))
    val_id = len(b.exprs); b.exprs.append((5, xn, 0, s_lhs, bv0))
    h = sha256(b"LML4" + u32(0))
    for _ in range(depth): h = sha256(b"LML1" + h)
    hl = h
    hr = h
    for _ in range(off_rhs): hr = sha256(b"LML1" + hr)
    sh = sha256(b"LMSTMTv1" + u32(1) + sha256(b"LME6" + sha256(b"LME2" + hl) + sha256(b"LME2" + hr)))
    dname = b.s("schain")
    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(len(b.strings))
    for s in b.strings: out += bstr(s)
    out += u32(len(b.levels))
    for lv in b.levels:
        out += u8(lv[0])
        for v in lv[1:]: out += u32(v)
    out += u32(len(b.exprs))
    for ex in b.exprs:
        out += u8(ex[0])
        if ex[0] in (0, 2): out += u32(ex[1])
        else: out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
    out += u32(1)
    out += u8(1) + u32(dname) + u32(1) + u32(p_s) + u32(ty_id) + u32(val_id) + u8(1) + u32(1)
    out += u32(dname) + u32(ty_id) + sh
    return bytes(out), sh

d_r5a, sh_r5a = build_succ_chain(135, 0)
run_case("r5a_succ_135_ok", d_r5a, True, ["--stmt-hash", sh_r5a.hex()])
d_r5b, _ = build_succ_chain(599, 1)
run_case("r5b_succ_600_fail_closed", d_r5b, False)

# R6 (EXPLOIT 8): Deep nested App chain (depth 512 valid -> OK no SIGSEGV; depth 1200 -> clean reject no SIGSEGV!)
def build_deep_app(depth):
    b = Builder()
    z_l = b.l(LZero())
    prop_e = b.e(PROP)
    t_c = b.e(Const("True"))
    ti_c = b.e(Const("True.intro"))
    id_ty = b.e(ForallE("x", Const("True"), Const("True")))
    id_val = b.e(Lam("x", Const("True"), BVar(0)))
    id_c = b.e(Const("id_t"))
    cur = ti_c
    for _ in range(depth):
        eid = len(b.exprs)
        b.exprs.append((4, id_c, cur))
        cur = eid
    sh = compute_stmt_hash([], Const("True"))
    s_true = b.s("True")
    s_ti = b.s("True.intro")
    s_id = b.s("id_t")
    s_deep = b.s("deep_ok")
    enc_decls = [
        (3, s_true, [], prop_e, 0, 0, [s_ti], 0, 0),
        (4, s_ti, [], t_c, s_true, 0, 0, 0),
        (1, s_id, [], id_ty, id_val, 1, 1),
        (2, s_deep, [], t_c, cur),
    ]
    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(len(b.strings))
    for s in b.strings: out += bstr(s)
    out += u32(len(b.levels))
    for lv in b.levels:
        out += u8(lv[0])
        for v in lv[1:]: out += u32(v)
    out += u32(len(b.exprs))
    for ex in b.exprs:
        out += u8(ex[0])
        if ex[0] in (0, 1, 2, 9): out += u32(ex[1])
        elif ex[0] == 3:
            out += u32(ex[1]) + u32(len(ex[2]))
            for lv in ex[2]: out += u32(lv)
        elif ex[0] == 4: out += u32(ex[1]) + u32(ex[2])
        elif ex[0] in (5, 6): out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
    out += u32(len(enc_decls))
    for ed in enc_decls:
        tag, ns, lps, tid = ed[0], ed[1], ed[2], ed[3]
        out += u8(tag) + u32(ns) + u32(len(lps)) + b"".join(u32(p) for p in lps) + u32(tid)
        if tag == 1: out += u32(ed[4]) + u8(ed[5]) + u32(ed[6])
        elif tag == 2: out += u32(ed[4])
        elif tag == 3: out += u32(ed[4]) + u32(ed[5]) + u32(len(ed[6])) + b"".join(u32(c) for c in ed[6]) + u8(ed[7]) + u8(ed[8])
        elif tag == 4: out += u32(ed[4]) + u32(ed[5]) + u32(ed[6]) + u32(ed[7])
    out += u32(s_deep) + u32(t_c) + sh
    return bytes(out)

run_case("r6a_deep_app_512_ok", build_deep_app(512), True)
run_case("r6b_deep_app_1200_fail_closed_no_sigsegv", build_deep_app(1200), False)

# R7: Raw DagFVar(1) inside Lam body (attempt to capture kernel-allocated FVar 1!) -> must reject!
raw_fvar_decls = [
    ("Def", "leak_fvar", [], ForallE("x", PROP, PROP), Lam("x", PROP, FVar(1)), 1, 1),
    ("Thm", "use_leak", [], ForallE("P", PROP, ForallE("p", BVar(0), BVar(1))),
     Lam("P", PROP, Lam("p", BVar(0), BVar(0)))),
]
d_r7, _ = encode_cic(raw_fvar_decls, "use_leak", raw_fvar_decls[-1][3])
run_case("r7_raw_fvar_capture_in_lam", d_r7, False)

# R8: Duplicate string entries in string table for DagParam("u") -> Max(Param(0), Param(1)) == Param(0)!
def build_dup_str_param():
    b = Builder()
    s_u0 = len(b.strings); b.strings.append("u")
    s_u1 = len(b.strings); b.strings.append("u")  # intentional duplicate string entry!
    s_x = len(b.strings); b.strings.append("x")
    s_d = len(b.strings); b.strings.append("dup_ok")
    l_u0 = len(b.levels); b.levels.append((4, s_u0))
    l_u1 = len(b.levels); b.levels.append((4, s_u1))
    l_mx = len(b.levels); b.levels.append((2, l_u0, l_u1))
    e_s0 = len(b.exprs); b.exprs.append((2, l_mx))
    e_s1 = len(b.exprs); b.exprs.append((2, l_u0))
    e_bv0 = len(b.exprs); b.exprs.append((0, 0))
    e_ty = len(b.exprs); b.exprs.append((6, s_x, 0, e_s0, e_s1))
    e_val = len(b.exprs); b.exprs.append((5, s_x, 0, e_s0, e_bv0))
    # Canonical hash: Max(u, u) normalizes to Param(0)
    hl = sha256(b"LML4" + u32(0))
    hs = sha256(b"LME2" + hl)
    sh = sha256(b"LMSTMTv1" + u32(1) + sha256(b"LME6" + hs + hs))
    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(len(b.strings))
    for s in b.strings: out += bstr(s)
    out += u32(len(b.levels))
    for lv in b.levels:
        out += u8(lv[0])
        for v in lv[1:]: out += u32(v)
    out += u32(len(b.exprs))
    for ex in b.exprs:
        out += u8(ex[0])
        if ex[0] in (0, 2): out += u32(ex[1])
        else: out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
    out += u32(1)
    out += u8(1) + u32(s_d) + u32(1) + u32(s_u0) + u32(e_ty) + u32(e_val) + u8(1) + u32(1)
    out += u32(s_d) + u32(e_ty) + sh
    return bytes(out)

run_case("r8_dup_string_param_hash", build_dup_str_param(), True)

# R9: 24-level BVar(0) expression diamond inside Lam body -> O(N) memoized inst/abs, no hang!
def build_bvar_diamond(depth):
    b = Builder()
    prop_e = b.e(PROP)
    t_c = b.e(Const("True"))
    ti_c = b.e(Const("True.intro"))
    pair_ty = b.e(ForallE("a", Const("True"), ForallE("b", Const("True"), Const("True"))))
    pair_val = b.e(Lam("a", Const("True"), Lam("b", Const("True"), BVar(1))))
    pair_c = b.e(Const("pair_t"))
    cur = b.e(BVar(0))
    for _ in range(depth):
        p1 = len(b.exprs); b.exprs.append((4, pair_c, cur))
        p2 = len(b.exprs); b.exprs.append((4, p1, cur))
        cur = p2
    lam_ty = b.e(ForallE("x", Const("True"), Const("True")))
    s_x = b.s("x")
    lam_val = len(b.exprs); b.exprs.append((5, s_x, 0, t_c, cur))
    sh = compute_stmt_hash([], ForallE("x", Const("True"), Const("True")))
    s_true = b.s("True")
    s_ti = b.s("True.intro")
    s_pair = b.s("pair_t")
    s_bd = b.s("bvar_diam")
    enc_decls = [
        (3, s_true, [], prop_e, 0, 0, [s_ti], 0, 0),
        (4, s_ti, [], t_c, s_true, 0, 0, 0),
        (1, s_pair, [], pair_ty, pair_val, 1, 1),
        (2, s_bd, [], lam_ty, lam_val),
    ]
    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(len(b.strings))
    for s in b.strings: out += bstr(s)
    out += u32(len(b.levels))
    for lv in b.levels:
        out += u8(lv[0])
        for v in lv[1:]: out += u32(v)
    out += u32(len(b.exprs))
    for ex in b.exprs:
        out += u8(ex[0])
        if ex[0] in (0, 1, 2, 9): out += u32(ex[1])
        elif ex[0] == 3:
            out += u32(ex[1]) + u32(len(ex[2]))
            for lv in ex[2]: out += u32(lv)
        elif ex[0] == 4: out += u32(ex[1]) + u32(ex[2])
        elif ex[0] in (5, 6): out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
    out += u32(len(enc_decls))
    for ed in enc_decls:
        tag, ns, lps, tid = ed[0], ed[1], ed[2], ed[3]
        out += u8(tag) + u32(ns) + u32(len(lps)) + b"".join(u32(p) for p in lps) + u32(tid)
        if tag == 1: out += u32(ed[4]) + u8(ed[5]) + u32(ed[6])
        elif tag == 2: out += u32(ed[4])
        elif tag == 3: out += u32(ed[4]) + u32(ed[5]) + u32(len(ed[6])) + b"".join(u32(c) for c in ed[6]) + u8(ed[7]) + u8(ed[8])
        elif tag == 4: out += u32(ed[4]) + u32(ed[5]) + u32(ed[6]) + u32(ed[7])
    out += u32(s_bd) + u32(lam_ty) + sh
    return bytes(out)

run_case("r9_bvar_diamond_24_ok", build_bvar_diamond(24), True)

# R10: Adversarial IMax distributivity bomb (22 nested IMax-over-Max layers) -> fails closed cleanly!
def build_imax_bomb(layers):
    b = Builder()
    lps = [f"u{i}" for i in range(layers + 2)]
    lp_s = [b.s(p) for p in lps]
    lp_l = []
    for s in lp_s:
        lid = len(b.levels); b.levels.append((4, s))
        lp_l.append(lid)
    cur = len(b.levels); b.levels.append((2, lp_l[0], lp_l[1]))
    for i in range(layers):
        nxt = len(b.levels); b.levels.append((3, lp_l[i + 2], cur))
        cur = nxt
    s_lhs = len(b.exprs); b.exprs.append((2, cur))
    bv0 = len(b.exprs); b.exprs.append((0, 0))
    xn = b.s("x")
    ty_id = len(b.exprs); b.exprs.append((6, xn, 0, s_lhs, s_lhs))
    val_id = len(b.exprs); b.exprs.append((5, xn, 0, s_lhs, bv0))
    dname = b.s("ibomb")
    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(len(b.strings))
    for s in b.strings: out += bstr(s)
    out += u32(len(b.levels))
    for lv in b.levels:
        out += u8(lv[0])
        for v in lv[1:]: out += u32(v)
    out += u32(len(b.exprs))
    for ex in b.exprs:
        out += u8(ex[0])
        if ex[0] in (0, 2): out += u32(ex[1])
        else: out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
    out += u32(1)
    out += u8(1) + u32(dname) + u32(len(lp_s)) + b"".join(u32(p) for p in lp_s) + u32(ty_id) + u32(val_id) + u8(1) + u32(1)
    out += u32(dname) + u32(ty_id) + (b"\x00" * 32)
    return bytes(out)

run_case("r10_imax_dist_bomb_fail_closed", build_imax_bomb(22), False)

# R11: Structure eta MUST NOT apply to String (unit String.mk must not collapse distinct LitStr values, §5.5)
UNIT_STR_DECLS = [
    ("Induct", "String", [], TYPE0, 0, 0, ["String.mk"], 0, 0),
    ("Ctor", "String.mk", [], Const("String"), "String", 0, 0, 0),
]
stmt_str_eta_l = Apps(Const("Eq", [L1]), Const("String"), Const("String.mk"), LitStr("a"))
d_r11a, _ = encode_cic(
    EQ_DECLS + UNIT_STR_DECLS + [("Thm", "bad_str_eta_l", [], stmt_str_eta_l, Apps(Const("Eq.refl", [L1]), Const("String"), Const("String.mk")))],
    "bad_str_eta_l", stmt_str_eta_l,
)
run_case("r11a_string_no_struct_eta_lhs", d_r11a, False)

stmt_str_eta_r = Apps(Const("Eq", [L1]), Const("String"), LitStr("a"), Const("String.mk"))
d_r11b, _ = encode_cic(
    EQ_DECLS + UNIT_STR_DECLS + [("Thm", "bad_str_eta_r", [], stmt_str_eta_r, Apps(Const("Eq.refl", [L1]), Const("String"), LitStr("a")))],
    "bad_str_eta_r", stmt_str_eta_r,
)
run_case("r11b_string_no_struct_eta_rhs", d_r11b, False)

# R12: Arbitrary-precision DagLitNat (> 2^64, no 64-bit wraparound)
U64_MAX = (1 << 64) - 1
TWO_64 = 1 << 64
for nm, lhs, rhs, ok in [
    ("r12a_litnat_u64_succ_ok", LitNat(TWO_64), App(Const("Nat.succ"), LitNat(U64_MAX)), True),
    ("r12b_litnat_u64_plus1_succ_ok", LitNat(TWO_64 + 1), App(Const("Nat.succ"), LitNat(TWO_64)), True),
    ("r12c_litnat_u64_wrap_reject", LitNat(TWO_64 + 1), LitNat(1), False),
    ("r12d_litnat_u64_zero_reject", LitNat(TWO_64), LitNat(0), False),
]:
    st_r12 = Apps(Const("Eq", [L1]), Const("Nat"), lhs, rhs)
    dr12, _ = encode_cic(
        EQ_DECLS + NAT_DECLS + [("Thm", nm, [], st_r12, Apps(Const("Eq.refl", [L1]), Const("Nat"), lhs))],
        nm, st_r12,
    )
    run_case(nm, dr12, ok)

# R13: Multi-binder Lam beta-reduction & de Bruijn capture avoidance (k_inst_many / k_abs_many)
lam4 = Lam("a", Const("Nat"), Lam("b", Const("Nat"), Lam("c", Const("Nat"), Lam("d", Const("Nat"),
    Apps(Const("Nat.add"), BVar(3), BVar(1))))))
st_r13a = Apps(Const("Eq", [L1]), Const("Nat"), Apps(lam4, LitNat(1), LitNat(2), LitNat(3), LitNat(4)), LitNat(4))
dr13a, _ = encode_cic(
    EQ_DECLS + NAT_DECLS + [nat_add_def, ("Thm", "r13a", [], st_r13a, Apps(Const("Eq.refl", [L1]), Const("Nat"), LitNat(4)))],
    "r13a", st_r13a,
)
run_case("r13a_multilam_order_ok", dr13a, True)

st_r13b = Apps(Const("Eq", [L1]), Const("Nat"), Apps(lam4, LitNat(1), LitNat(2), LitNat(3), LitNat(4)), LitNat(3))
dr13b, _ = encode_cic(
    EQ_DECLS + NAT_DECLS + [nat_add_def, ("Thm", "r13b", [], st_r13b, Apps(Const("Eq.refl", [L1]), Const("Nat"), LitNat(3)))],
    "r13b", st_r13b,
)
run_case("r13b_multilam_swapped_reject", dr13b, False)

# Partial beta under binder: (fun a b => fun x => a + x) applied to a=5, b=7 must NOT capture x
lam_cap = Lam("a", Const("Nat"), Lam("b", Const("Nat"),
    Lam("x", Const("Nat"), Apps(Const("Nat.add"), BVar(2), BVar(0)))))
st_r13c = Apps(Const("Eq", [L1]), Const("Nat"), App(Apps(lam_cap, LitNat(5), LitNat(7)), LitNat(9)), LitNat(14))
dr13c, _ = encode_cic(
    EQ_DECLS + NAT_DECLS + [nat_add_def, ("Thm", "r13c", [], st_r13c, Apps(Const("Eq.refl", [L1]), Const("Nat"), LitNat(14)))],
    "r13c", st_r13c,
)
run_case("r13c_multilam_under_binder_ok", dr13c, True)

# Dependent outer-binder partial beta with lifting into inner lambda:
# (fun (y : Nat) => (fun (a : Nat) (b : Nat) => fun (x : Nat) => a) y 7) 11 99 == 11
lam_lift = Lam("y", Const("Nat"),
    Apps(Lam("a", Const("Nat"), Lam("b", Const("Nat"), Lam("x", Const("Nat"), BVar(2)))), BVar(0), LitNat(7)))
st_r13d = Apps(Const("Eq", [L1]), Const("Nat"), Apps(lam_lift, LitNat(11), LitNat(99)), LitNat(11))
dr13d, _ = encode_cic(
    EQ_DECLS + NAT_DECLS + [("Thm", "r13d", [], st_r13d, Apps(Const("Eq.refl", [L1]), Const("Nat"), LitNat(11)))],
    "r13d", st_r13d,
)
run_case("r13d_multilam_lift_ok", dr13d, True)

# R14: Deep flat WHNF tail-steps (> 1024 flat steps without blowing recursion depth)
st_r14a = Apps(Const("Eq", [L1]), Const("Nat"), Apps(Const("Nat.add"), LitNat(200), LitNat(50)), LitNat(250))
dr14a, _ = encode_cic(
    EQ_DECLS + NAT_DECLS + [nat_add_def, ("Thm", "r14a", [], st_r14a, Apps(Const("Eq.refl", [L1]), Const("Nat"), LitNat(250)))],
    "r14a", st_r14a,
)
run_case("r14a_deep_nat_add_200_ok", dr14a, True)

st_r14b = Apps(Const("Eq", [L1]), Const("Nat"), Apps(Const("Nat.add"), LitNat(200), LitNat(50)), LitNat(249))
dr14b, _ = encode_cic(
    EQ_DECLS + NAT_DECLS + [nat_add_def, ("Thm", "r14b", [], st_r14b, Apps(Const("Eq.refl", [L1]), Const("Nat"), LitNat(249)))],
    "r14b", st_r14b,
)
run_case("r14b_deep_nat_add_200_reject", dr14b, False)

# R15: Cache isolation across cur_lparams changes (shared expr IDs for Sort u must not leak into decl lacking u)
ty_u = ForallE("x", Sort(LU), Sort(LU))
val_u = Lam("x", Sort(LU), BVar(0))
dr15a, _ = encode_cic(
    [("Def", "ok_u", ["u"], ty_u, val_u, 1, 1),
     ("Def", "bad_v", ["v"], ty_u, val_u, 1, 1)],
    "bad_v", ty_u,
)
run_case("r15a_cache_cur_lparams_leak_reject", dr15a, False)

ty_uv_bad = ForallE("x", Sort(LU), Sort(LV))
val_uv_bad = Lam("x", Sort(LU), BVar(0))
dr15b, _ = encode_cic(
    [("Def", "ok_uu", ["u"], ty_u, val_u, 1, 1),
     ("Def", "bad_uv", ["u", "v"], ty_uv_bad, val_uv_bad, 1, 1)],
    "bad_uv", ty_uv_bad,
)
run_case("r15b_cache_distinct_lparams_reject", dr15b, False)

# R16: Proj on non-Sort struct type fails closed
dr16, _ = encode_cic(
    EQ_DECLS + NAT_DECLS + [
        ("Thm", "bad_proj_nat", [], Const("Nat"), Proj("Nat", 0, LitNat(0))),
    ],
    "bad_proj_nat", Const("Nat"),
)
run_case("r16_proj_multi_ctor_reject", dr16, False)

# R17: Non-canonical DagLitNat (trailing zero byte, e.g. [0] or [1, 0]) rejected in LMEV v1
def build_noncanon_litnat(raw_bytes):
    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(1) + bstr("bad_nc")  # strings
    out += u32(0)                   # levels
    out += u32(1) + u8(8) + u32(len(raw_bytes)) + bytes(raw_bytes)  # exprs: DagLitNat(raw_bytes)
    out += u32(1) + u8(2) + u32(0) + u32(0) + u32(0) + u32(0)       # decls
    out += u32(0) + u32(0) + (b"\x00" * 32)
    return bytes(out)

run_case("r17a_noncanon_litnat_zero_reject", build_noncanon_litnat(b"\x00"), False)
run_case("r17b_noncanon_litnat_trail_reject", build_noncanon_litnat(b"\x01\x00"), False)

# R18: Nested inductives (Lean 4 positivity through already-declared non-Prop inductives,
# parameter positions only, binder-free, no foreign locals; nested fields get no IH).
L0 = LZero()
LIST_DECLS = [
    ("Induct", "List", ["u"], ForallE("a", Sort(LSucc(LU)), Sort(LSucc(LU))), 1, 0, ["List.nil", "List.cons"], 1, 0),
    ("Ctor", "List.nil", ["u"], ForallE("a", Sort(LSucc(LU)), App(Const("List", [LU]), BVar(0))), "List", 0, 1, 0),
    ("Ctor", "List.cons", ["u"],
     ForallE("a", Sort(LSucc(LU)), ForallE("head", BVar(0), ForallE("tail", App(Const("List", [LU]), BVar(1)),
       App(Const("List", [LU]), BVar(2))))), "List", 1, 1, 2),
]
LIST_ROSE = App(Const("List", [L0]), Const("Rose"))
ROSE_MOTIVE_TY = ForallE("t", Const("Rose"), SORT_U)
ROSE_LEAF_TY = App(BVar(0), Const("Rose.leaf"))
ROSE_NODE_TY = ForallE("kids", LIST_ROSE, App(BVar(2), App(Const("Rose.node"), BVar(0))))

def rose_decls(is_rec=1, node_field=LIST_ROSE):
    node_ty = ForallE("kids", node_field, App(BVar(2), App(Const("Rose.node"), BVar(0))))
    return [
        ("Induct", "Rose", [], TYPE0, 0, 0, ["Rose.leaf", "Rose.node"], is_rec, 0),
        ("Ctor", "Rose.leaf", [], Const("Rose"), "Rose", 0, 0, 0),
        ("Ctor", "Rose.node", [], ForallE("kids", node_field, Const("Rose")), "Rose", 1, 0, 1),
        ("Rec", "Rose.rec", ["u"],
         ForallE("motive", ROSE_MOTIVE_TY,
           ForallE("leaf", ROSE_LEAF_TY,
             ForallE("node", node_ty,
               ForallE("t", Const("Rose"), App(BVar(3), BVar(0)))))),
         "Rose", 0, 0, 1, 2, 0,
         [("Rose.leaf", 0, Lam("motive", ROSE_MOTIVE_TY, Lam("leaf", ROSE_LEAF_TY, Lam("node", node_ty, BVar(1))))),
          ("Rose.node", 1, Lam("motive", ROSE_MOTIVE_TY, Lam("leaf", ROSE_LEAF_TY, Lam("node", node_ty,
             Lam("kids", node_field, App(BVar(1), BVar(0)))))))],
         0),
    ]

ONE = App(Const("Nat.succ"), Const("Nat.zero"))
stmt_rose_iota = ForallE("k", LIST_ROSE, Apps(Const("Eq", [L1]), Const("Nat"),
    Apps(Const("Rose.rec", [L1]), Lam("t", Const("Rose"), Const("Nat")), Const("Nat.zero"),
         Lam("kids", LIST_ROSE, ONE), App(Const("Rose.node"), BVar(0))),
    ONE))
proof_rose_iota = Lam("k", LIST_ROSE, Apps(Const("Eq.refl", [L1]), Const("Nat"), ONE))
d18a, _ = encode_cic(EQ_DECLS + NAT_DECLS + LIST_DECLS + rose_decls() +
                     [("Thm", "rose_iota", [], stmt_rose_iota, proof_rose_iota)], "rose_iota", stmt_rose_iota)
run_case("r18a_nested_rose_iota_accept", d18a, True)

# Nested occurrence under a negative arrow inside the container parameter
neg_field = App(Const("List", [L0]), ForallE("_", Const("Rose"), Const("Rose")))
d18b, _ = encode_cic(LIST_DECLS + rose_decls(node_field=neg_field)[:3] + [("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)
run_case("r18b_nested_negative_in_param_reject", d18b, False)

# Container that uses its parameter negatively: Neg α := mk (α → Nat)
NEG_DECLS = [
    ("Induct", "Neg", [], ForallE("a", TYPE0, TYPE0), 1, 0, ["Neg.mk"], 0, 0),
    ("Ctor", "Neg.mk", [], ForallE("a", TYPE0, ForallE("f", ForallE("_", BVar(0), Const("Nat")), App(Const("Neg"), BVar(1)))), "Neg", 0, 1, 1),
]
d18c, _ = encode_cic(NAT_DECLS + NEG_DECLS + rose_decls(node_field=App(Const("Neg"), Const("Rose")))[:3] +
                     [("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)
run_case("r18c_nested_through_negative_container_reject", d18c, False)

# Nested occurrence in an index position: IdxJ : Type → Type, mk : IdxJ Nat
IDX_DECLS = [
    ("Induct", "IdxJ", [], ForallE("t", TYPE0, TYPE0), 0, 1, ["IdxJ.mk"], 0, 0),
    ("Ctor", "IdxJ.mk", [], App(Const("IdxJ"), Const("Nat")), "IdxJ", 0, 0, 0),
]
d18d, _ = encode_cic(NAT_DECLS + IDX_DECLS + rose_decls(node_field=App(Const("IdxJ"), Const("Rose")))[:3] +
                     [("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)
run_case("r18d_nested_in_index_reject", d18d, False)

# Nested inductive declared with is_rec = 0 (would otherwise enable structure eta)
d18e, _ = encode_cic(LIST_DECLS + rose_decls(is_rec=0)[:3] + [("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)
run_case("r18e_nested_requires_rec_flag_reject", d18e, False)

# Nested application mentioning an earlier constructor field: mk : (b : Rose) → Pt Rose b → Rose
PT_DECLS = [
    ("Induct", "Pt", [], ForallE("a", TYPE0, ForallE("x", BVar(0), TYPE0)), 2, 0, ["Pt.mk"], 0, 0),
    ("Ctor", "Pt.mk", [], ForallE("a", TYPE0, ForallE("x", BVar(0), Apps(Const("Pt"), BVar(1), BVar(0)))), "Pt", 0, 2, 0),
]
d18f, _ = encode_cic(PT_DECLS + [
    ("Induct", "Rose", [], TYPE0, 0, 0, ["Rose.mk"], 1, 0),
    ("Ctor", "Rose.mk", [], ForallE("b", Const("Rose"), ForallE("p", Apps(Const("Pt"), Const("Rose"), BVar(0)), Const("Rose"))), "Rose", 0, 0, 2),
    ("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)
run_case("r18f_nested_foreign_local_reject", d18f, False)

# Nested through a Prop-valued inductive (Nonempty Rose) is rejected
d18g, _ = encode_cic(NONEMPTY_DECLS + rose_decls(node_field=App(Const("Nonempty", [L1]), Const("Rose")))[:3] +
                     [("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)
run_case("r18g_nested_through_prop_reject", d18g, False)

# Double nesting through a user container + List, plus a direct recursive field: T := leaf | node : T → List (Box T) → T
BOX_DECLS = [
    ("Induct", "Box", [], ForallE("a", TYPE0, TYPE0), 1, 0, ["Box.mk"], 0, 0),
    ("Ctor", "Box.mk", [], ForallE("a", TYPE0, ForallE("v", BVar(0), App(Const("Box"), BVar(1)))), "Box", 0, 1, 1),
]
LBT = App(Const("List", [L0]), App(Const("Box"), Const("T")))
T_MOT = ForallE("t", Const("T"), SORT_U)
T_LEAF = App(BVar(0), Const("T.leaf"))
T_NODE = ForallE("a", Const("T"), ForallE("bs", LBT, ForallE("ih", App(BVar(3), BVar(1)), App(BVar(4), Apps(Const("T.node"), BVar(2), BVar(1))))))
t_decls = [
    ("Induct", "T", [], TYPE0, 0, 0, ["T.leaf", "T.node"], 1, 0),
    ("Ctor", "T.leaf", [], Const("T"), "T", 0, 0, 0),
    ("Ctor", "T.node", [], ForallE("a", Const("T"), ForallE("bs", LBT, Const("T"))), "T", 1, 0, 2),
    ("Rec", "T.rec", ["u"],
     ForallE("motive", T_MOT, ForallE("leaf", T_LEAF, ForallE("node", T_NODE, ForallE("t", Const("T"), App(BVar(3), BVar(0)))))),
     "T", 0, 0, 1, 2, 0,
     [("T.leaf", 0, Lam("motive", T_MOT, Lam("leaf", T_LEAF, Lam("node", T_NODE, BVar(1))))),
      ("T.node", 2, Lam("motive", T_MOT, Lam("leaf", T_LEAF, Lam("node", T_NODE,
         Lam("a", Const("T"), Lam("bs", LBT,
           Apps(BVar(2), BVar(1), BVar(0), Apps(Const("T.rec", [LU]), BVar(4), BVar(3), BVar(2), BVar(1)))))))))],
     0),
    ("Thm", "ok", [], stmt_id, proof_id),
]
d18h, _ = encode_cic(LIST_DECLS + BOX_DECLS + t_decls, "ok", stmt_id)
run_case("r18h_double_nested_with_direct_ih_accept", d18h, True)

# A recursor that claims an induction hypothesis for the nested field is rejected (non-canonical)
bad_node = ForallE("kids", LIST_ROSE, ForallE("ih", App(BVar(1), Const("Rose.leaf")), App(BVar(3), App(Const("Rose.node"), BVar(1)))))
bad_rose = rose_decls()[:3] + [
    ("Rec", "Rose.rec", ["u"],
     ForallE("motive", ROSE_MOTIVE_TY, ForallE("leaf", ROSE_LEAF_TY, ForallE("node", bad_node,
       ForallE("t", Const("Rose"), App(BVar(3), BVar(0)))))),
     "Rose", 0, 0, 1, 2, 0,
     [("Rose.leaf", 0, Lam("motive", ROSE_MOTIVE_TY, Lam("leaf", ROSE_LEAF_TY, Lam("node", bad_node, BVar(1))))),
      ("Rose.node", 1, Lam("motive", ROSE_MOTIVE_TY, Lam("leaf", ROSE_LEAF_TY, Lam("node", bad_node,
         Lam("kids", LIST_ROSE, Apps(BVar(1), BVar(0), BVar(2)))))))],
     0),
    ("Thm", "ok", [], stmt_id, proof_id)]
d18i, _ = encode_cic(LIST_DECLS + bad_rose, "ok", stmt_id)
run_case("r18i_nested_forged_ih_recursor_reject", d18i, False)

# R19: Adversarial nested-inductive regressions (paste before the final `print(f"ALL {passed} ...")`
# in lemmyc/check/kernel.sh). Self-contained: all helpers are scoped inside _r19() so no kernel.sh
# globals are clobbered. Relies only on kernel.sh's existing encode_cic/run_case/AST helpers,
# EQ_DECLS, NAT_DECLS, stmt_id, proof_id.
def _r19():
    L0_ = LZero(); L1_ = LSucc(L0_)
    NAT_ = Const("Nat")
    LIST_ = [
        ("Induct", "List", ["u"], ForallE("a", Sort(LSucc(LU)), Sort(LSucc(LU))), 1, 0, ["List.nil", "List.cons"], 1, 0),
        ("Ctor", "List.nil", ["u"], ForallE("a", Sort(LSucc(LU)), App(Const("List", [LU]), BVar(0))), "List", 0, 1, 0),
        ("Ctor", "List.cons", ["u"],
         ForallE("a", Sort(LSucc(LU)), ForallE("head", BVar(0), ForallE("tail", App(Const("List", [LU]), BVar(1)),
           App(Const("List", [LU]), BVar(2))))), "List", 1, 1, 2),
    ]
    FALSE_ = [
        ("Induct", "False", [], PROP, 0, 0, [], 0, 0),
        ("Rec", "False.rec", ["u"],
         ForallE("motive", ForallE("t", Const("False"), SORT_U), ForallE("t", Const("False"), App(BVar(1), BVar(0)))),
         "False", 0, 0, 1, 0, 0, [], 0),
    ]
    BOX_ = [
        ("Induct", "Box", [], ForallE("a", TYPE0, TYPE0), 1, 0, ["Box.mk"], 0, 0),
        ("Ctor", "Box.mk", [], ForallE("a", TYPE0, ForallE("v", BVar(0), App(Const("Box"), BVar(1)))), "Box", 0, 1, 1),
    ]
    T_ = Const("T")
    def one_ctor(field):
        return [("Induct", "T", [], TYPE0, 0, 0, ["T.mk"], 1, 0),
                ("Ctor", "T.mk", [], ForallE("x", field, T_), "T", 0, 0, 1)]
    def triv(decls):
        return encode_cic(decls + [("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)[0]

    # Container using its parameter doubly negatively: DN A := mk ((A -> False) -> False)
    DN_ = [
        ("Induct", "DN", [], ForallE("a", TYPE0, TYPE0), 1, 0, ["DN.mk"], 0, 0),
        ("Ctor", "DN.mk", [], ForallE("a", TYPE0, ForallE("f", Arrow(Arrow(BVar(0), Const("False")), Const("False")), App(Const("DN"), BVar(1)))), "DN", 0, 1, 1),
    ]
    run_case("r19a_nested_double_neg_container_reject", triv(FALSE_ + DN_ + one_ctor(App(Const("DN"), T_))), False)

    # Prop-capable container J3.{u} (a : Sort u) : Sort (imax 1 u)
    J3_ = [
        ("Induct", "J3", ["u"], ForallE("a", SORT_U, Sort(LIMax(L1_, LU))), 1, 0, ["J3.mk"], 0, 0),
        ("Ctor", "J3.mk", ["u"], ForallE("a", SORT_U, ForallE("v", BVar(0), App(Const("J3", [LU]), BVar(1)))), "J3", 0, 1, 1),
    ]
    run_case("r19b_nested_imax_container_reject", triv(J3_ + one_ctor(App(Const("J3", [L1_]), T_))), False)

    # Prop inductive P := mk : J3c.{0} P -> P (accepted), but large elimination out of it is rejected
    J3C_ = [
        ("Induct", "J3c", ["u"], ForallE("a", SORT_U, Sort(LMax(L1_, LU))), 1, 0, ["J3c.mk"], 0, 0),
        ("Ctor", "J3c.mk", ["u"], ForallE("a", SORT_U, ForallE("v", BVar(0), App(Const("J3c", [LU]), BVar(1)))), "J3c", 0, 1, 1),
    ]
    P_ = Const("P")
    pf_ = App(Const("J3c", [L0_]), P_)
    PD_ = [("Induct", "P", [], PROP, 0, 0, ["P.mk"], 1, 0), ("Ctor", "P.mk", [], ForallE("x", pf_, P_), "P", 0, 0, 1)]
    run_case("r19c_nested_prop_decl_accept", triv(J3C_ + PD_), True)
    mot_ = ForallE("t", P_, SORT_U)
    mk_ = ForallE("x", pf_, App(BVar(1), App(Const("P.mk"), BVar(0))))
    run_case("r19d_nested_prop_large_elim_reject", triv(J3C_ + PD_ + [
        ("Rec", "P.rec", ["u"], ForallE("motive", mot_, ForallE("mk", mk_, ForallE("t", P_, App(BVar(2), BVar(0))))), "P", 0, 0, 1, 1, 0,
         [("P.mk", 1, Lam("motive", mot_, Lam("mk", mk_, Lam("x", pf_, App(BVar(1), BVar(0))))))], 0)]), False)
    # K-like flag on the nested Prop structure (has a field) is rejected
    motp_ = ForallE("t", P_, PROP)
    mkp_ = ForallE("x", pf_, App(BVar(1), App(Const("P.mk"), BVar(0))))
    run_case("r19e_nested_prop_kflag_reject", triv(J3C_ + PD_ + [
        ("Rec", "P.rec", [], ForallE("motive", motp_, ForallE("mk", mkp_, ForallE("t", P_, App(BVar(2), BVar(0))))), "P", 0, 0, 1, 1, 1,
         [("P.mk", 1, Lam("motive", motp_, Lam("mk", mkp_, Lam("x", pf_, App(BVar(1), BVar(0))))))], 0)]), False)
    # Projecting the Type-valued nested field out of the Prop structure is rejected
    run_case("r19f_nested_prop_struct_proj_reject", encode_cic(J3C_ + PD_ + [
        ("Def", "leak", [], ForallE("p", P_, pf_), Lam("p", P_, Proj("P", 0, BVar(0))), 1, 0)], "leak", ForallE("p", P_, pf_))[0], False)

    # Negativity hidden behind an opaque (reducibility 0) def wrapper, inside Box and inside List
    NEGW_ = [("Def", "NegW", [], ForallE("a", TYPE0, TYPE0), Lam("a", TYPE0, Arrow(BVar(0), NAT_)), 0, 0)]
    run_case("r19g_nested_box_of_opaque_neg_reject", triv(NAT_DECLS + NEGW_ + BOX_ + one_ctor(App(Const("Box"), App(Const("NegW"), T_)))), False)
    run_case("r19h_nested_list_of_opaque_neg_reject", triv(NAT_DECLS + NEGW_ + LIST_ + one_ctor(App(Const("List", [L0_]), App(Const("NegW"), T_)))), False)

    # Higher-order containers: HJ F := mk (F Nat), HJ2 F := mk (F (F Nat))
    HJ_ = [
        ("Induct", "HJ", [], ForallE("F", Arrow(TYPE0, TYPE0), TYPE0), 1, 0, ["HJ.mk"], 0, 0),
        ("Ctor", "HJ.mk", [], ForallE("F", Arrow(TYPE0, TYPE0), ForallE("v", App(BVar(0), NAT_), App(Const("HJ"), BVar(1)))), "HJ", 0, 1, 1),
    ]
    HJ2_ = [
        ("Induct", "HJ2", [], ForallE("F", Arrow(TYPE0, TYPE0), TYPE0), 1, 0, ["HJ2.mk"], 0, 0),
        ("Ctor", "HJ2.mk", [], ForallE("F", Arrow(TYPE0, TYPE0), ForallE("v", App(BVar(0), App(BVar(0), NAT_)), App(Const("HJ2"), BVar(1)))), "HJ2", 0, 1, 1),
    ]
    run_case("r19i_nested_hof_neg_lambda_reject", triv(NAT_DECLS + HJ_ + one_ctor(App(Const("HJ"), Lam("X", TYPE0, Arrow(T_, BVar(1)))))), False)
    run_case("r19j_nested_hof_double_apply_reject", triv(NAT_DECLS + HJ2_ + one_ctor(App(Const("HJ2"), Lam("X", TYPE0, Arrow(BVar(0), T_))))), False)

    # Uniform parametric nesting accepted; non-uniform List (TA (List A)) rejected
    def ta(inner):
        return [("Induct", "TA", [], ForallE("a", TYPE0, TYPE0), 1, 0, ["TA.mk"], 1, 0),
                ("Ctor", "TA.mk", [], ForallE("a", TYPE0, ForallE("x", App(Const("List", [L0_]), inner), App(Const("TA"), BVar(1)))), "TA", 0, 1, 1)]
    run_case("r19k_nested_uniform_param_accept", triv(LIST_ + ta(App(Const("TA"), BVar(0)))), True)
    run_case("r19l_nested_nonuniform_param_reject", triv(LIST_ + ta(App(Const("TA"), App(Const("List", [L0_]), BVar(0))))), False)

    # Forged IH  ih : (t : T) -> motive t  on the nested List T field
    LR_ = App(Const("List", [L0_]), T_)
    motT_ = ForallE("t", T_, SORT_U)
    bad_mk_ = ForallE("x", LR_, ForallE("ih", ForallE("t", T_, App(BVar(2), BVar(0))), App(BVar(2), App(Const("T.mk"), BVar(1)))))
    run_case("r19m_nested_forged_forall_ih_reject", triv(LIST_ + one_ctor(LR_) + [
        ("Rec", "T.rec", ["u"], ForallE("motive", motT_, ForallE("mk", bad_mk_, ForallE("t", T_, App(BVar(2), BVar(0))))),
         "T", 0, 0, 1, 1, 0, [("T.mk", 1, Lam("motive", motT_, Lam("mk", bad_mk_, Lam("x", LR_,
            App(App(BVar(1), BVar(0)), Lam("t", T_, Apps(Const("T.rec", [LU]), BVar(3), BVar(2), BVar(0))))))))], 0)]), False)

    # No structure eta on a nested single-constructor type: t = T.mk t.0 is NOT provable by rfl
    eqT = lambda a, b: Apps(Const("Eq", [L1_]), T_, a, b)
    st_eta = ForallE("t", T_, eqT(BVar(0), App(Const("T.mk"), Proj("T", 0, BVar(0)))))
    run_case("r19n_nested_no_struct_eta_reject", encode_cic(EQ_DECLS + LIST_ + one_ctor(LR_) +
        [("Thm", "eta", [], st_eta, Lam("t", T_, Apps(Const("Eq.refl", [L1_]), T_, BVar(0))))], "eta", st_eta)[0], False)

    # Potentially-Prop T.{u} : Sort u with a nested field is rejected; Sort (max 1 u) is accepted
    TU_ = Const("TU", [LU])
    run_case("r19o_nested_sort_u_reject", triv(J3C_ + [
        ("Induct", "TU", ["u"], SORT_U, 0, 0, ["TU.mk"], 1, 0),
        ("Ctor", "TU.mk", ["u"], ForallE("x", App(Const("J3c", [LU]), TU_), TU_), "TU", 0, 0, 1)]), False)
    LM_ = LMax(L1_, LU)
    TM_ = Const("TM", [LU])
    run_case("r19p_nested_sort_max1u_accept", triv(J3C_ + [
        ("Induct", "TM", ["u"], Sort(LM_), 0, 0, ["TM.mk"], 1, 0),
        ("Ctor", "TM.mk", ["u"], ForallE("x", App(Const("J3c", [LM_]), TM_), TM_), "TM", 0, 0, 1)]), True)

_r19()

# R20: Sound literal fast path for canonical Nat arithmetic. The prelude below is
# alpha-equivalent to lemmyc/prover.lemmy's canonical unary definitions; the kernel
# accelerates an op only when its definition (and every dependency) is canonical
# and transparent.
def _r20():
    NAT_T = Const("Nat")
    BOOL_T = Const("Bool")
    NP_T = Const("NatPair")
    BOOL_DECLS = [
        ("Induct", "Bool", [], TYPE0, 0, 0, ["Bool.false", "Bool.true"], 0, 0),
        ("Ctor", "Bool.false", [], BOOL_T, "Bool", 0, 0, 0),
        ("Ctor", "Bool.true", [], BOOL_T, "Bool", 1, 0, 0),
        ("Rec", "Bool.rec", ["u"],
         ForallE("motive", ForallE("b", BOOL_T, SORT_U),
           ForallE("f", App(BVar(0), Const("Bool.false")),
             ForallE("t", App(BVar(1), Const("Bool.true")),
               ForallE("b", BOOL_T, App(BVar(3), BVar(0)))))),
         "Bool", 0, 0, 1, 2, 0,
         [("Bool.false", 0, Lam("motive", ForallE("b", BOOL_T, SORT_U), Lam("f", App(BVar(0), Const("Bool.false")), Lam("t", App(BVar(1), Const("Bool.true")), BVar(1))))),
          ("Bool.true", 0, Lam("motive", ForallE("b", BOOL_T, SORT_U), Lam("f", App(BVar(0), Const("Bool.false")), Lam("t", App(BVar(1), Const("Bool.true")), BVar(0)))))],
         0),
    ]
    NATPAIR_DECLS = [
        ("Induct", "NatPair", [], TYPE0, 0, 0, ["NatPair.mk"], 0, 0),
        ("Ctor", "NatPair.mk", [], Arrow(NAT_T, Arrow(NAT_T, NP_T)), "NatPair", 0, 0, 2),
    ]
    REC1 = Const("Nat.rec", [L1])
    def nat_binop(base, step):
        return Lam("a", NAT_T, Lam("b", NAT_T, Apps(REC1, Lam("_", NAT_T, NAT_T), base, Lam("k", NAT_T, Lam("ih", NAT_T, step)), BVar(0))))
    def nat_cmp(zcase):
        nb = Arrow(NAT_T, BOOL_T)
        inner = Apps(REC1, Lam("_", NAT_T, BOOL_T), Const("Bool.false"), Lam("y", NAT_T, Lam("_", BOOL_T, App(BVar(3), BVar(1)))), BVar(0))
        return Lam("a", NAT_T, Apps(REC1, Lam("_", NAT_T, nb), zcase, Lam("x", NAT_T, Lam("ih", nb, Lam("b", NAT_T, inner))), BVar(0)))
    def ndef(name, ty, val, red=1):
        return ("Def", name, [], ty, val, red, 1)
    NN = Arrow(NAT_T, NAT_T)
    NNN = Arrow(NAT_T, Arrow(NAT_T, NAT_T))
    NNB = Arrow(NAT_T, Arrow(NAT_T, BOOL_T))
    pred_val = Lam("n", NAT_T, Apps(REC1, Lam("_", NAT_T, NAT_T), Const("Nat.zero"), Lam("k", NAT_T, Lam("_", NAT_T, BVar(1))), BVar(0)))
    add_val = nat_binop(BVar(1), App(Const("Nat.succ"), BVar(0)))
    sub_val = nat_binop(BVar(1), App(Const("Nat.pred"), BVar(0)))
    mul_val = nat_binop(Const("Nat.zero"), Apps(Const("Nat.add"), BVar(0), BVar(3)))
    beq_val = nat_cmp(Lam("b", NAT_T, Apps(REC1, Lam("_", NAT_T, BOOL_T), Const("Bool.true"), Lam("_", NAT_T, Lam("_", BOOL_T, Const("Bool.false"))), BVar(0))))
    ble_val = nat_cmp(Lam("_", NAT_T, Const("Bool.true")))
    pow2_val = Lam("n", NAT_T, Apps(REC1, Lam("_", NAT_T, NAT_T), LitNat(1), Lam("_", NAT_T, Lam("ih", NAT_T, Apps(Const("Nat.add"), BVar(0), BVar(0)))), BVar(0)))
    P0 = Proj("NatPair", 0, BVar(0))
    P1 = Proj("NatPair", 1, BVar(0))
    dm_step = Lam("_", NAT_T, Lam("ih", NP_T,
        Apps(Const("Bool.rec", [L1]), Lam("_", BOOL_T, NP_T),
             Apps(Const("NatPair.mk"), P0, App(Const("Nat.succ"), P1)),
             Apps(Const("NatPair.mk"), App(Const("Nat.succ"), P0), Const("Nat.zero")),
             Apps(Const("Nat.beq"), App(Const("Nat.succ"), P1), BVar(2)))))
    divmod_val = Lam("a", NAT_T, Lam("c", NAT_T, Apps(REC1, Lam("_", NAT_T, NP_T), Apps(Const("NatPair.mk"), Const("Nat.zero"), Const("Nat.zero")), dm_step, BVar(1))))
    div_val = Lam("a", NAT_T, Lam("c", NAT_T, Proj("NatPair", 0, Apps(Const("Nat.divMod"), BVar(1), BVar(0)))))
    mod_val = Lam("a", NAT_T, Lam("c", NAT_T, Proj("NatPair", 1, Apps(Const("Nat.divMod"), BVar(1), BVar(0)))))

    def natops(over=None, red_over=None):
        over = over or {}
        red_over = red_over or {}
        vals = [("Nat.pred", NN, pred_val), ("Nat.add", NNN, add_val), ("Nat.sub", NNN, sub_val), ("Nat.mul", NNN, mul_val),
                ("Nat.beq", NNB, beq_val), ("Nat.ble", NNB, ble_val), ("Nat.pow2", NN, pow2_val),
                ("Nat.divMod", Arrow(NAT_T, Arrow(NAT_T, NP_T)), divmod_val), ("Nat.div", NNN, div_val), ("Nat.mod", NNN, mod_val)]
        return [ndef(n, t, over.get(n, v), red_over.get(n, 1)) for (n, t, v) in vals]

    FAST_PRELUDE = EQ_DECLS + NAT_DECLS + BOOL_DECLS + NATPAIR_DECLS
    def lit(n):
        return LitNat(n) if n > 0 else Const("Nat.zero")
    def eq_thm(name, lhs, rhs_e, ty=NAT_T):
        stmt = Apps(Const("Eq", [L1]), ty, lhs, rhs_e)
        return ("Thm", name, [], stmt, Apps(Const("Eq.refl", [L1]), ty, rhs_e)), stmt

    def py_op(op, a, b):
        if op == "Nat.add": return a + b
        if op == "Nat.sub": return max(a - b, 0)
        if op == "Nat.mul": return a * b
        if op == "Nat.div": return 0 if b == 0 else a // b
        if op == "Nat.mod": return a if b == 0 else a % b
        if op == "Nat.beq": return a == b
        if op == "Nat.ble": return a <= b
        raise ValueError(op)
    def rhs_of(v):
        if isinstance(v, bool): return Const("Bool.true" if v else "Bool.false")
        return lit(v)

    import random
    rng = random.Random(20261226)
    BIG_OPS = ["Nat.add", "Nat.sub", "Nat.mul", "Nat.div", "Nat.mod", "Nat.beq", "Nat.ble"]
    big_thms = []
    for i in range(56):
        op = BIG_OPS[i % len(BIG_OPS)]
        a = rng.choice([0, 1, 7, rng.randrange(1, 10**6), rng.randrange(1, 2**64), rng.randrange(1, 2**200)])
        b = rng.choice([0, 1, 3, rng.randrange(1, 10**5), rng.randrange(1, 2**40), a])
        v = py_op(op, a, b)
        th, _ = eq_thm(f"big{i}", Apps(Const(op), lit(a), lit(b)), rhs_of(v), BOOL_T if isinstance(v, bool) else NAT_T)
        big_thms.append(th)
    th_p2, _ = eq_thm("p2big", App(Const("Nat.pow2"), LitNat(300)), LitNat(2**300))
    th_pr, _ = eq_thm("predbig", App(Const("Nat.pred"), LitNat(2**90)), LitNat(2**90 - 1))
    th_le, _ = eq_thm("le4096", Apps(Const("Nat.ble"), LitNat(4096), LitNat(4112)), Const("Bool.true"), BOOL_T)
    th_dm, _ = eq_thm("dmbig", Apps(Const("Nat.divMod"), LitNat(10**30 + 7), LitNat(97)),
                      Apps(Const("NatPair.mk"), LitNat((10**30 + 7) // 97), LitNat((10**30 + 7) % 97)), NP_T)
    th_d0, _ = eq_thm("div0", Apps(Const("Nat.div"), LitNat(987654321), Const("Nat.zero")), Const("Nat.zero"))
    all_big = big_thms + [th_p2, th_pr, th_le, th_dm, th_d0]
    d20a, _ = encode_cic(FAST_PRELUDE + natops() + all_big, all_big[-1][1], all_big[-1][3])
    run_case("r20a_fast_nat_literals_56_random_big_accept", d20a, True)

    # Exact agreement with unary evaluation on 56 randomized small inputs (both accelerated
    # and non-canonical eta-expanded unary prelude prove the identical theorems).
    small_thms = []
    for i in range(56):
        op = BIG_OPS[i % len(BIG_OPS)]
        a = rng.randrange(0, 24)
        b = rng.randrange(0, 9)
        v = py_op(op, a, b)
        th, _ = eq_thm(f"sm{i}", Apps(Const(op), lit(a), lit(b)), rhs_of(v), BOOL_T if isinstance(v, bool) else NAT_T)
        small_thms.append(th)
    d20b, _ = encode_cic(FAST_PRELUDE + natops() + small_thms, small_thms[-1][1], small_thms[-1][3])
    run_case("r20b_fast_small_random_accept", d20b, True)
    eta = lambda v: Lam("a", NAT_T, Lam("b", NAT_T, App(Lam("q", NNN, App(App(BVar(0), BVar(2)), BVar(1))), v)))
    slow_over = {n: eta(v) for (n, v) in [("Nat.add", add_val), ("Nat.sub", sub_val), ("Nat.mul", mul_val), ("Nat.div", div_val), ("Nat.mod", mod_val)]}
    slow_over["Nat.beq"] = Lam("a", NAT_T, Lam("b", NAT_T, App(Lam("q", NNB, App(App(BVar(0), BVar(2)), BVar(1))), beq_val)))
    slow_over["Nat.ble"] = Lam("a", NAT_T, Lam("b", NAT_T, App(Lam("q", NNB, App(App(BVar(0), BVar(2)), BVar(1))), ble_val)))
    d20c, _ = encode_cic(FAST_PRELUDE + natops(slow_over) + small_thms, small_thms[-1][1], small_thms[-1][3])
    run_case("r20c_unary_small_random_accept", d20c, True)

    # Negative controls: wrong arithmetic, mod-by-zero != 0, wrong ble
    bad_sum, bs_st = eq_thm("bad_sum", Apps(Const("Nat.add"), LitNat(2**70), LitNat(5)), LitNat(2**70 + 6))
    run_case("r20d_fast_wrong_sum_reject", encode_cic(FAST_PRELUDE + natops() + [bad_sum], "bad_sum", bs_st)[0], False)
    bad_mod0, bm_st = eq_thm("bad_mod0", Apps(Const("Nat.mod"), LitNat(12345), Const("Nat.zero")), Const("Nat.zero"))
    run_case("r20e_fast_mod_zero_is_dividend_reject", encode_cic(FAST_PRELUDE + natops() + [bad_mod0], "bad_mod0", bm_st)[0], False)
    ok_mod0, om_st = eq_thm("ok_mod0", Apps(Const("Nat.mod"), LitNat(12345), Const("Nat.zero")), LitNat(12345))
    run_case("r20f_fast_mod_zero_dividend_accept", encode_cic(FAST_PRELUDE + natops() + [ok_mod0], "ok_mod0", om_st)[0], True)
    bad_ble, bl_st = eq_thm("bad_ble", Apps(Const("Nat.ble"), LitNat(4113), LitNat(4112)), Const("Bool.true"), BOOL_T)
    run_case("r20g_fast_wrong_ble_reject", encode_cic(FAST_PRELUDE + natops() + [bad_ble], "bad_ble", bl_st)[0], False)

    # Forged Nat.add (succ (succ ih)) must not be accelerated: 2 + 2 = 6 by unary evaluation
    forged_add = nat_binop(BVar(1), App(Const("Nat.succ"), App(Const("Nat.succ"), BVar(0))))
    f4, f4_st = eq_thm("forged4", Apps(Const("Nat.add"), LitNat(2), LitNat(2)), LitNat(4))
    run_case("r20h_forged_add_not_accelerated_reject", encode_cic(FAST_PRELUDE + natops({"Nat.add": forged_add}) + [f4], "forged4", f4_st)[0], False)
    f6, f6_st = eq_thm("forged6", Apps(Const("Nat.add"), LitNat(2), LitNat(2)), LitNat(6))
    run_case("r20i_forged_add_unary_semantics_accept", encode_cic(FAST_PRELUDE + natops({"Nat.add": forged_add}) + [f6], "forged6", f6_st)[0], True)
    # Forged Nat.pred (identity) blocks Nat.sub acceleration
    forged_pred = Lam("n", NAT_T, BVar(0))
    fs, fs_st = eq_thm("forged_sub", Apps(Const("Nat.sub"), LitNat(9), LitNat(4)), LitNat(5))
    run_case("r20j_forged_pred_blocks_sub_reject", encode_cic(FAST_PRELUDE + natops({"Nat.pred": forged_pred}) + [fs], "forged_sub", fs_st)[0], False)
    # Swapped Bool constructors block Nat.beq acceleration
    SWAP_BOOL = [
        ("Induct", "Bool", [], TYPE0, 0, 0, ["Bool.true", "Bool.false"], 0, 0),
        ("Ctor", "Bool.true", [], BOOL_T, "Bool", 0, 0, 0),
        ("Ctor", "Bool.false", [], BOOL_T, "Bool", 1, 0, 0),
    ]
    sb, sb_st = eq_thm("swap_beq", Apps(Const("Nat.beq"), LitNat(2**80), LitNat(2**80)), Const("Bool.true"), BOOL_T)
    run_case("r20k_swapped_bool_not_accelerated_reject",
             encode_cic(EQ_DECLS + NAT_DECLS + SWAP_BOOL + NATPAIR_DECLS + natops()[:6] + [sb], "swap_beq", sb_st)[0], False)
    # Opaque (red=0) canonical Nat.add must not be accelerated
    op_add, oa_st = eq_thm("op_add", Apps(Const("Nat.add"), LitNat(2), LitNat(2)), LitNat(4))
    run_case("r20l_opaque_add_not_accelerated_reject",
             encode_cic(FAST_PRELUDE + natops(red_over={"Nat.add": 0}) + [op_add], "op_add", oa_st)[0], False)
    # Forged Nat.add also blocks Nat.mul acceleration (even when Nat.mul body is canonical)
    fm, fm_st = eq_thm("forged_mul", Apps(Const("Nat.mul"), LitNat(2), LitNat(3)), LitNat(6))
    run_case("r20m_forged_add_blocks_mul_reject",
             encode_cic(FAST_PRELUDE + natops({"Nat.add": forged_add}) + [fm], "forged_mul", fm_st)[0], False)
    # Forged Nat.add blocks Nat.pow2 acceleration (with forged add, pow2 3 = 27 != 8)
    fp2, fp2_st = eq_thm("forged_p2", App(Const("Nat.pow2"), LitNat(3)), LitNat(8))
    run_case("r20n_forged_add_blocks_pow2_reject",
             encode_cic(FAST_PRELUDE + natops({"Nat.add": forged_add}) + [fp2], "forged_p2", fp2_st)[0], False)
    # Swapped Bool constructors + matching swapped Bool.rec block Nat.divMod acceleration
    SWAP_BOOL_REC = SWAP_BOOL + [
        ("Rec", "Bool.rec", ["u"],
         ForallE("motive", ForallE("b", BOOL_T, SORT_U),
           ForallE("t", App(BVar(0), Const("Bool.true")),
             ForallE("f", App(BVar(1), Const("Bool.false")),
               ForallE("b", BOOL_T, App(BVar(3), BVar(0)))))),
         "Bool", 0, 0, 1, 2, 0,
         [("Bool.true", 0, Lam("motive", ForallE("b", BOOL_T, SORT_U), Lam("t", App(BVar(0), Const("Bool.true")), Lam("f", App(BVar(1), Const("Bool.false")), BVar(1))))),
          ("Bool.false", 0, Lam("motive", ForallE("b", BOOL_T, SORT_U), Lam("t", App(BVar(0), Const("Bool.true")), Lam("f", App(BVar(1), Const("Bool.false")), BVar(0)))))],
         0),
    ]
    sdm, sdm_st = eq_thm("swap_dm", Apps(Const("Nat.divMod"), LitNat(10), LitNat(3)),
                         Apps(Const("NatPair.mk"), LitNat(3), LitNat(1)), NP_T)
    run_case("r20o_swapped_bool_blocks_divmod_reject",
             encode_cic(EQ_DECLS + NAT_DECLS + SWAP_BOOL_REC + NATPAIR_DECLS + natops() + [sdm], "swap_dm", sdm_st)[0], False)
    # Forged Nat.divMod (always (0, 0)) blocks Nat.div/Nat.mod acceleration
    forged_dm = Lam("a", NAT_T, Lam("c", NAT_T, Apps(Const("NatPair.mk"), Const("Nat.zero"), Const("Nat.zero"))))
    fdv, fdv_st = eq_thm("forged_div", Apps(Const("Nat.div"), LitNat(10), LitNat(3)), LitNat(3))
    run_case("r20p_forged_divmod_blocks_div_reject",
             encode_cic(FAST_PRELUDE + natops({"Nat.divMod": forged_dm}) + [fdv], "forged_div", fdv_st)[0], False)

_r20()

# R21: Full nested recursors (`nm > 1` with auxiliary motives for nested containers).
def _r21():
    NAT_T = Const("Nat")
    LIST_T = lambda a: App(Const("List"), a)
    LIST_DECLS = [
        ("Induct", "List", [], Arrow(TYPE0, TYPE0), 1, 0, ["List.nil", "List.cons"], 1, 0),
        ("Ctor", "List.nil", [], ForallE("a", TYPE0, LIST_T(BVar(0))), "List", 0, 1, 0),
        ("Ctor", "List.cons", [], ForallE("a", TYPE0, Arrow(BVar(0), Arrow(LIST_T(BVar(1)), LIST_T(BVar(2))))), "List", 1, 1, 2),
        ("Rec", "List.rec", ["u"],
         ForallE("a", TYPE0,
           ForallE("m", ForallE("xs", LIST_T(BVar(0)), SORT_U),
             ForallE("hn", App(BVar(0), App(Const("List.nil"), BVar(1))),
               ForallE("hc", ForallE("h", BVar(2), ForallE("t", LIST_T(BVar(3)),
                 Arrow(App(BVar(3), BVar(0)), App(BVar(4), Apps(Const("List.cons"), BVar(5), BVar(2), BVar(1)))))),
                 ForallE("xs", LIST_T(BVar(3)), App(BVar(3), BVar(0))))))),
         "List", 1, 0, 1, 2, 0,
         [("List.nil", 0,
           Lam("a", TYPE0, Lam("m", ForallE("xs", LIST_T(BVar(0)), SORT_U),
             Lam("hn", App(BVar(0), App(Const("List.nil"), BVar(1))),
               Lam("hc", ForallE("h", BVar(2), ForallE("t", LIST_T(BVar(3)),
                 Arrow(App(BVar(3), BVar(0)), App(BVar(4), Apps(Const("List.cons"), BVar(5), BVar(2), BVar(1)))))),
                 BVar(1)))))),
          ("List.cons", 2,
           Lam("a", TYPE0, Lam("m", ForallE("xs", LIST_T(BVar(0)), SORT_U),
             Lam("hn", App(BVar(0), App(Const("List.nil"), BVar(1))),
               Lam("hc", ForallE("h", BVar(2), ForallE("t", LIST_T(BVar(3)),
                 Arrow(App(BVar(3), BVar(0)), App(BVar(4), Apps(Const("List.cons"), BVar(5), BVar(2), BVar(1)))))),
                 Lam("h", BVar(3), Lam("t", LIST_T(BVar(4)),
                   Apps(BVar(2), BVar(1), BVar(0), Apps(Const("List.rec", [LU]), BVar(5), BVar(4), BVar(3), BVar(2), BVar(0))))))))))],
         0),
    ]
    REC1 = Const("Nat.rec", [L1])
    ADD_DEF = ("Def", "Nat.add", [], Arrow(NAT_T, Arrow(NAT_T, NAT_T)),
               Lam("a", NAT_T, Lam("b", NAT_T, Apps(REC1, Lam("_", NAT_T, NAT_T), BVar(1), Lam("k", NAT_T, Lam("ih", NAT_T, App(Const("Nat.succ"), BVar(0)))), BVar(0)))),
               1, 1)
    BASE = EQ_DECLS + NAT_DECLS + [ADD_DEF] + LIST_DECLS

    # 1. Rose tree (`Rose.leaf Nat`, `Rose.node (List Rose)`) with nm=2 nested recursor `Rose.rec`
    ROSE_T = Const("Rose")
    LROSE_T = LIST_T(ROSE_T)
    M0_TY = ForallE("r", ROSE_T, SORT_U)
    M1_TY = ForallE("xs", LROSE_T, SORT_U)
    MIN_LEAF = ForallE("n", NAT_T, App(BVar(2), App(Const("Rose.leaf"), BVar(0))))
    MIN_NODE = ForallE("ks", LROSE_T, Arrow(App(BVar(2), BVar(0)), App(BVar(4), App(Const("Rose.node"), BVar(1)))))
    MIN_NIL  = App(BVar(2), App(Const("List.nil"), ROSE_T))
    MIN_CONS = ForallE("h", ROSE_T, ForallE("t", LROSE_T,
                 Arrow(App(BVar(6), BVar(1)),
                   Arrow(App(BVar(6), BVar(1)),
                     App(BVar(7), Apps(Const("List.cons"), ROSE_T, BVar(3), BVar(2)))))))
    ROSE_REC_TY = ForallE("m0", M0_TY, ForallE("m1", M1_TY,
                    ForallE("hl", MIN_LEAF, ForallE("hn", MIN_NODE,
                      ForallE("h0", MIN_NIL, ForallE("hc", MIN_CONS,
                        ForallE("r", ROSE_T, App(BVar(6), BVar(0)))))))))
    def rose_lam(body):
        return Lam("m0", M0_TY, Lam("m1", M1_TY,
                 Lam("hl", MIN_LEAF, Lam("hn", MIN_NODE,
                   Lam("h0", MIN_NIL, Lam("hc", MIN_CONS, body))))))
    # Under m0(5) m1(4) hl(3) hn(2) h0(1) hc(0):
    rhs_leaf = rose_lam(Lam("n", NAT_T, App(BVar(4), BVar(0))))
    # Under m0(6) m1(5) hl(4) hn(3) h0(2) hc(1) ks(0):
    # List.rec.{u} Rose m1 h0 (λ h t ih_t. hc h t (Rose.rec.{u} m0 m1 hl hn h0 hc h) ih_t) ks
    list_step = Lam("h", ROSE_T, Lam("t", LROSE_T, Lam("ih_t", App(BVar(7), BVar(0)),
                  Apps(BVar(4), BVar(2), BVar(1),
                       Apps(Const("Rose.rec", [LU]), BVar(9), BVar(8), BVar(7), BVar(6), BVar(5), BVar(4), BVar(2)),
                       BVar(0)))))
    rhs_node = rose_lam(Lam("ks", LROSE_T,
                 Apps(BVar(3), BVar(0),
                      Apps(Const("List.rec", [LU]), ROSE_T, BVar(5), BVar(2), list_step, BVar(0)))))
    ROSE_IND = [
        ("Induct", "Rose", [], TYPE0, 0, 0, ["Rose.leaf", "Rose.node"], 1, 0),
        ("Ctor", "Rose.leaf", [], Arrow(NAT_T, ROSE_T), "Rose", 0, 0, 1),
        ("Ctor", "Rose.node", [], Arrow(LROSE_T, ROSE_T), "Rose", 1, 0, 1),
    ]
    ROSE_REC = ("Rec", "Rose.rec", ["u"], ROSE_REC_TY, "Rose", 0, 0, 2, 4, 0,
                [("Rose.leaf", 1, rhs_leaf), ("Rose.node", 1, rhs_node)], 0)
    # Concrete rose_sum: leaf n => n, node ks => sum(ks), tested via Eq.refl!
    RSUM_DEF = ("Def", "rose_sum", [], Arrow(ROSE_T, NAT_T),
                Lam("r", ROSE_T,
                  Apps(Const("Rose.rec", [L1]),
                       Lam("_", ROSE_T, NAT_T),
                       Lam("_", LROSE_T, NAT_T),
                       Lam("n", NAT_T, BVar(0)),
                       Lam("ks", LROSE_T, Lam("ih", NAT_T, BVar(0))),
                       Const("Nat.zero"),
                       Lam("h", ROSE_T, Lam("t", LROSE_T, Lam("ih_h", NAT_T, Lam("ih_t", NAT_T, Apps(Const("Nat.add"), BVar(1), BVar(0)))))),
                       BVar(0))), 1, 2)
    def mk_rlist(elems):
        cur = App(Const("List.nil"), ROSE_T)
        for e in reversed(elems):
            cur = Apps(Const("List.cons"), ROSE_T, e, cur)
        return cur
    sample_rose = App(Const("Rose.node"), mk_rlist([
        App(Const("Rose.leaf"), LitNat(10)),
        App(Const("Rose.node"), mk_rlist([App(Const("Rose.leaf"), LitNat(20)), App(Const("Rose.leaf"), LitNat(12))]))
    ]))
    st_rsum = Apps(Const("Eq", [L1]), NAT_T, App(Const("rose_sum"), sample_rose), LitNat(42))
    th_rsum = ("Thm", "rsum_ok", [], st_rsum, Apps(Const("Eq.refl", [L1]), NAT_T, LitNat(42)))
    run_case("r21a_nested_rose_rec_nm2_compute_accept",
             encode_cic(BASE + ROSE_IND + [ROSE_REC, RSUM_DEF, th_rsum], "rsum_ok", st_rsum)[0], True)

    # Wrong concrete sum must reject
    st_rbad = Apps(Const("Eq", [L1]), NAT_T, App(Const("rose_sum"), sample_rose), LitNat(43))
    th_rbad = ("Thm", "rsum_bad", [], st_rbad, Apps(Const("Eq.refl", [L1]), NAT_T, LitNat(43)))
    run_case("r21b_nested_rose_wrong_sum_reject",
             encode_cic(BASE + ROSE_IND + [ROSE_REC, RSUM_DEF, th_rbad], "rsum_bad", st_rbad)[0], False)

    # 2. Two-level CoreType-like nested inductive: MyCT with FnPtr(List MyCT, List MyCT) and Struct(List (NestFT MyCT))
    NFT_T = lambda a: App(Const("NestFT"), a)
    NFT_DECLS = [
        ("Induct", "NestFT", [], Arrow(TYPE0, TYPE0), 1, 0, ["NestFT.mk"], 0, 0),
        ("Ctor", "NestFT.mk", [], ForallE("a", TYPE0, Arrow(BVar(0), Arrow(NAT_T, NFT_T(BVar(2))))), "NestFT", 0, 1, 2),
        ("Rec", "NestFT.rec", ["u"],
         ForallE("a", TYPE0,
           ForallE("m", ForallE("x", NFT_T(BVar(0)), SORT_U),
             ForallE("hmk", ForallE("t", BVar(1), ForallE("al", NAT_T, App(BVar(2), Apps(Const("NestFT.mk"), BVar(3), BVar(1), BVar(0))))),
               ForallE("x", NFT_T(BVar(2)), App(BVar(2), BVar(0)))))),
         "NestFT", 1, 0, 1, 1, 0,
         [("NestFT.mk", 2,
           Lam("a", TYPE0, Lam("m", ForallE("x", NFT_T(BVar(0)), SORT_U),
             Lam("hmk", ForallE("t", BVar(1), ForallE("al", NAT_T, App(BVar(2), Apps(Const("NestFT.mk"), BVar(3), BVar(1), BVar(0))))),
               Lam("t", BVar(2), Lam("al", NAT_T, Apps(BVar(2), BVar(1), BVar(0))))))))],
         0),
    ]
    CT_T = Const("MyCT")
    LCT_T = LIST_T(CT_T)
    FT_CT = NFT_T(CT_T)
    LFT_T = LIST_T(FT_CT)
    # Aux order: A0 = List MyCT, A1 = List (NestFT MyCT), A2 = NestFT MyCT => nm = 4, nmin = 3 + 2 + 2 + 1 = 8
    CM0 = ForallE("x", CT_T, SORT_U)
    CM1 = ForallE("x", LCT_T, SORT_U)
    CM2 = ForallE("x", LFT_T, SORT_U)
    CM3 = ForallE("x", FT_CT, SORT_U)
    # Minors under m0, m1, m2, m3 (stack grows by 1 per preceding minor!):
    # c0 (I32): under m0(3) m1(2) m2(1) m3(0)
    C_M_I32 = App(BVar(3), Const("MyCT.I32"))
    # c1 (Fn ps rs): under m0(4) m1(3) m2(2) m3(1) c0(0)
    C_M_FN = ForallE("ps", LCT_T, ForallE("rs", LCT_T,
               Arrow(App(BVar(5), BVar(1)), Arrow(App(BVar(6), BVar(1)),
                 App(BVar(8), Apps(Const("MyCT.Fn"), BVar(3), BVar(2)))))))
    # c2 (St fs): under m0(5) m1(4) m2(3) m3(2) c0(1) c1(0)
    C_M_ST = ForallE("fs", LFT_T, Arrow(App(BVar(4), BVar(0)), App(BVar(7), App(Const("MyCT.St"), BVar(1)))))
    # c3 (LCT nil): under m0(6) m1(5) m2(4) m3(3) c0..c2(2..0)
    C_M_LCT0 = App(BVar(5), App(Const("List.nil"), CT_T))
    # c4 (LCT cons): under m0(7) m1(6) m2(5) m3(4) c0..c3(3..0)
    C_M_LCT1 = ForallE("h", CT_T, ForallE("t", LCT_T,
                 Arrow(App(BVar(9), BVar(1)), Arrow(App(BVar(9), BVar(1)),
                   App(BVar(10), Apps(Const("List.cons"), CT_T, BVar(3), BVar(2)))))))
    # c5 (LFT nil): under m0(8) m1(7) m2(6) m3(5) c0..c4(4..0)
    C_M_LFT0 = App(BVar(6), App(Const("List.nil"), FT_CT))
    # c6 (LFT cons): under m0(9) m1(8) m2(7) m3(6) c0..c5(5..0)
    C_M_LFT1 = ForallE("f", FT_CT, ForallE("r", LFT_T,
                 Arrow(App(BVar(8), BVar(1)), Arrow(App(BVar(10), BVar(1)),
                   App(BVar(11), Apps(Const("List.cons"), FT_CT, BVar(3), BVar(2)))))))
    # c7 (FT mk): under m0(10) m1(9) m2(8) m3(7) c0..c6(6..0)
    C_M_FT = ForallE("ty", CT_T, ForallE("al", NAT_T,
               Arrow(App(BVar(12), BVar(1)),
                 App(BVar(10), Apps(Const("NestFT.mk"), CT_T, BVar(2), BVar(1))))))
    CT_REC_TY = ForallE("m0", CM0, ForallE("m1", CM1, ForallE("m2", CM2, ForallE("m3", CM3,
                  ForallE("c0", C_M_I32, ForallE("c1", C_M_FN, ForallE("c2", C_M_ST,
                    ForallE("c3", C_M_LCT0, ForallE("c4", C_M_LCT1, ForallE("c5", C_M_LFT0,
                      ForallE("c6", C_M_LFT1, ForallE("c7", C_M_FT,
                        ForallE("x", CT_T, App(BVar(12), BVar(0)))))))))))))))
    def ct_lam(body):
        return Lam("m0", CM0, Lam("m1", CM1, Lam("m2", CM2, Lam("m3", CM3,
                 Lam("c0", C_M_I32, Lam("c1", C_M_FN, Lam("c2", C_M_ST,
                   Lam("c3", C_M_LCT0, Lam("c4", C_M_LCT1, Lam("c5", C_M_LFT0,
                     Lam("c6", C_M_LFT1, Lam("c7", C_M_FT, body))))))))))))
    # Inside ct_lam (12 binders: m0=11,m1=10,m2=9,m3=8, c0=7,c1=6,c2=5,c3=4,c4=3,c5=2,c6=1,c7=0):
    def ct_rec_app(extra_depth, arg):
        # BVar(11+d) .. BVar(0+d)
        return Apps(Const("MyCT.rec", [LU]), *[BVar(11 + extra_depth - i) for i in range(12)], arg)
    def lct_elim(extra_depth, arg):
        # m1=10+d, c3=4+d, c4=3+d; inside step (3 binders: h=2,t=1,ih_t=0): d2=extra_depth+3
        d2 = extra_depth + 3
        stp = Lam("h", CT_T, Lam("t", LCT_T, Lam("ih_t", App(BVar(10 + extra_depth + 2), BVar(0)),
                Apps(BVar(3 + d2), BVar(2), BVar(1), ct_rec_app(d2, BVar(2)), BVar(0)))))
        return Apps(Const("List.rec", [LU]), CT_T, BVar(10 + extra_depth), BVar(4 + extra_depth), stp, arg)
    def ft_elim(extra_depth, arg):
        # m3=8+d, c7=0+d; inside step (2 binders: ty=1,al=0): d2=extra_depth+2
        d2 = extra_depth + 2
        stp = Lam("ty", CT_T, Lam("al", NAT_T, Apps(BVar(0 + d2), BVar(1), BVar(0), ct_rec_app(d2, BVar(1)))))
        return Apps(Const("NestFT.rec", [LU]), CT_T, BVar(8 + extra_depth), stp, arg)
    def lft_elim(extra_depth, arg):
        # m2=9+d, c5=2+d, c6=1+d; inside step (3 binders: f=2,r=1,ih_r=0): d2=extra_depth+3
        d2 = extra_depth + 3
        stp = Lam("f", FT_CT, Lam("r", LFT_T, Lam("ih_r", App(BVar(9 + extra_depth + 2), BVar(0)),
                Apps(BVar(1 + d2), BVar(2), BVar(1), ft_elim(d2, BVar(2)), BVar(0)))))
        return Apps(Const("List.rec", [LU]), FT_CT, BVar(9 + extra_depth), BVar(2 + extra_depth), stp, arg)
    ct_rhs_i32 = ct_lam(BVar(7))
    ct_rhs_fn  = ct_lam(Lam("ps", LCT_T, Lam("rs", LCT_T, Apps(BVar(8), BVar(1), BVar(0), lct_elim(2, BVar(1)), lct_elim(2, BVar(0))))))
    ct_rhs_st  = ct_lam(Lam("fs", LFT_T, Apps(BVar(6), BVar(0), lft_elim(1, BVar(0)))))
    CT_DECLS = NFT_DECLS + [
        ("Induct", "MyCT", [], TYPE0, 0, 0, ["MyCT.I32", "MyCT.Fn", "MyCT.St"], 1, 0),
        ("Ctor", "MyCT.I32", [], CT_T, "MyCT", 0, 0, 0),
        ("Ctor", "MyCT.Fn", [], Arrow(LCT_T, Arrow(LCT_T, CT_T)), "MyCT", 1, 0, 2),
        ("Ctor", "MyCT.St", [], Arrow(LFT_T, CT_T), "MyCT", 2, 0, 1),
        ("Rec", "MyCT.rec", ["u"], CT_REC_TY, "MyCT", 0, 0, 4, 8, 0,
         [("MyCT.I32", 0, ct_rhs_i32), ("MyCT.Fn", 2, ct_rhs_fn), ("MyCT.St", 1, ct_rhs_st)], 0),
    ]
    # Concrete rank function over MyCT: I32=>1, Fn ps rs => 1+rank(ps)+rank(rs), St fs => 1+rank(fs)
    RANK_DEF = ("Def", "ct_rank", [], Arrow(CT_T, NAT_T),
                Lam("x", CT_T,
                  Apps(Const("MyCT.rec", [L1]),
                       Lam("_", CT_T, NAT_T), Lam("_", LCT_T, NAT_T), Lam("_", LFT_T, NAT_T), Lam("_", FT_CT, NAT_T),
                       LitNat(1),
                       Lam("ps", LCT_T, Lam("rs", LCT_T, Lam("ip", NAT_T, Lam("ir", NAT_T,
                         Apps(Const("Nat.add"), LitNat(1), Apps(Const("Nat.add"), BVar(1), BVar(0))))))),
                       Lam("fs", LFT_T, Lam("if", NAT_T, Apps(Const("Nat.add"), LitNat(1), BVar(0)))),
                       Const("Nat.zero"),
                       Lam("h", CT_T, Lam("t", LCT_T, Lam("ih", NAT_T, Lam("it", NAT_T,
                         Apps(Const("Nat.add"), LitNat(1), Apps(Const("Nat.add"), BVar(1), BVar(0))))))),
                       Const("Nat.zero"),
                       Lam("f", FT_CT, Lam("r", LFT_T, Lam("if", NAT_T, Lam("ir", NAT_T,
                         Apps(Const("Nat.add"), LitNat(1), Apps(Const("Nat.add"), BVar(1), BVar(0))))))),
                       Lam("ty", CT_T, Lam("al", NAT_T, Lam("it", NAT_T, BVar(0)))),
                       BVar(0))), 1, 2)
    # St([FT(Fn([I32], []), 4)]) => 1 + (1 + (1 + (1 + 1 + 0) + 0) + 0) = 5
    ct_one = Apps(Const("List.cons"), CT_T, Const("MyCT.I32"), App(Const("List.nil"), CT_T))
    ct_fn  = Apps(Const("MyCT.Fn"), ct_one, App(Const("List.nil"), CT_T))
    ct_ft  = Apps(Const("NestFT.mk"), CT_T, ct_fn, LitNat(4))
    ct_st  = App(Const("MyCT.St"), Apps(Const("List.cons"), FT_CT, ct_ft, App(Const("List.nil"), FT_CT)))
    st_rk  = Apps(Const("Eq", [L1]), NAT_T, App(Const("ct_rank"), ct_st), LitNat(5))
    th_rk  = ("Thm", "ct_rank_ok", [], st_rk, Apps(Const("Eq.refl", [L1]), NAT_T, LitNat(5)))
    run_case("r21c_nested_2level_coretype_nm4_rank_accept",
             encode_cic(BASE + CT_DECLS + [RANK_DEF, th_rk], "ct_rank_ok", st_rk)[0], True)

    # 3. Prop nested inductive eliminating to Prop (nm=2, 0 extra lparams) -> accept; to Type (lparams=["u"]) -> reject!
    PLIST_T = lambda p: App(Const("PList"), p)
    PLIST_DECLS = [
        ("Induct", "PList", [], Arrow(PROP, TYPE0), 1, 0, ["PList.nil", "PList.cons"], 1, 0),
        ("Ctor", "PList.nil", [], ForallE("p", PROP, PLIST_T(BVar(0))), "PList", 0, 1, 0),
        ("Ctor", "PList.cons", [], ForallE("p", PROP, Arrow(BVar(0), Arrow(PLIST_T(BVar(1)), PLIST_T(BVar(2))))), "PList", 1, 1, 2),
        ("Rec", "PList.rec", ["u"],
         ForallE("p", PROP,
           ForallE("m", ForallE("xs", PLIST_T(BVar(0)), SORT_U),
             ForallE("hn", App(BVar(0), App(Const("PList.nil"), BVar(1))),
               ForallE("hc", ForallE("h", BVar(2), ForallE("t", PLIST_T(BVar(3)),
                 Arrow(App(BVar(3), BVar(0)), App(BVar(4), Apps(Const("PList.cons"), BVar(5), BVar(2), BVar(1)))))),
                 ForallE("xs", PLIST_T(BVar(3)), App(BVar(3), BVar(0))))))),
         "PList", 1, 0, 1, 2, 0,
         [("PList.nil", 0,
           Lam("p", PROP, Lam("m", ForallE("xs", PLIST_T(BVar(0)), SORT_U),
             Lam("hn", App(BVar(0), App(Const("PList.nil"), BVar(1))),
               Lam("hc", ForallE("h", BVar(2), ForallE("t", PLIST_T(BVar(3)),
                 Arrow(App(BVar(3), BVar(0)), App(BVar(4), Apps(Const("PList.cons"), BVar(5), BVar(2), BVar(1)))))),
                 BVar(1)))))),
          ("PList.cons", 2,
           Lam("p", PROP, Lam("m", ForallE("xs", PLIST_T(BVar(0)), SORT_U),
             Lam("hn", App(BVar(0), App(Const("PList.nil"), BVar(1))),
               Lam("hc", ForallE("h", BVar(2), ForallE("t", PLIST_T(BVar(3)),
                 Arrow(App(BVar(3), BVar(0)), App(BVar(4), Apps(Const("PList.cons"), BVar(5), BVar(2), BVar(1)))))),
                 Lam("h", BVar(3), Lam("t", PLIST_T(BVar(4)),
                   Apps(BVar(2), BVar(1), BVar(0), Apps(Const("PList.rec", [LU]), BVar(5), BVar(4), BVar(3), BVar(2), BVar(0))))))))))],
         0),
    ]
    PI_T = Const("PInd")
    LPI_T = PLIST_T(PI_T)
    PM0 = ForallE("x", PI_T, PROP)
    PM1 = ForallE("xs", LPI_T, PROP)
    P_MIN_MK = ForallE("xs", LPI_T, Arrow(App(BVar(1), BVar(0)), App(BVar(3), App(Const("PInd.mk"), BVar(1)))))
    P_MIN_0  = App(BVar(1), App(Const("PList.nil"), PI_T))
    P_MIN_C  = ForallE("h", PI_T, ForallE("t", LPI_T,
                 Arrow(App(BVar(5), BVar(1)), Arrow(App(BVar(5), BVar(1)),
                   App(BVar(6), Apps(Const("PList.cons"), PI_T, BVar(3), BVar(2)))))))
    P_REC_TY = ForallE("m0", PM0, ForallE("m1", PM1, ForallE("hmk", P_MIN_MK,
                 ForallE("h0", P_MIN_0, ForallE("hc", P_MIN_C, ForallE("x", PI_T, App(BVar(5), BVar(0))))))))
    p_step = Lam("h", PI_T, Lam("t", LPI_T, Lam("ih", App(BVar(6), BVar(0)),
               Apps(BVar(4), BVar(2), BVar(1),
                    Apps(Const("PInd.rec"), BVar(8), BVar(7), BVar(6), BVar(5), BVar(4), BVar(2)), BVar(0)))))
    p_rhs = Lam("m0", PM0, Lam("m1", PM1, Lam("hmk", P_MIN_MK, Lam("h0", P_MIN_0, Lam("hc", P_MIN_C,
              Lam("xs", LPI_T, Apps(BVar(3), BVar(0),
                Apps(Const("PList.rec", [L0]), PI_T, BVar(4), BVar(2), p_step, BVar(0)))))))))
    PIND_DECLS = PLIST_DECLS + [
        ("Induct", "PInd", [], PROP, 0, 0, ["PInd.mk"], 1, 0),
        ("Ctor", "PInd.mk", [], Arrow(LPI_T, PI_T), "PInd", 0, 0, 1),
    ]
    PIND_REC_OK = ("Rec", "PInd.rec", [], P_REC_TY, "PInd", 0, 0, 2, 3, 0, [("PInd.mk", 1, p_rhs)], 0)
    st_pi = Apps(Const("Eq", [L1]), NAT_T, Const("Nat.zero"), Const("Nat.zero"))
    th_pi = ("Thm", "pi_ok", [], st_pi, Apps(Const("Eq.refl", [L1]), NAT_T, Const("Nat.zero")))
    run_case("r21d_prop_nested_rec_to_prop_accept",
             encode_cic(BASE + PIND_DECLS + [PIND_REC_OK, th_pi], "pi_ok", st_pi)[0], True)

    # Adversarial negatives:
    # r21e: illegal large elimination out of Prop nested inductive
    PM0U = ForallE("x", PI_T, SORT_U)
    PM1U = ForallE("xs", LPI_T, SORT_U)
    P_REC_BADU = ("Rec", "PInd.rec", ["u"],
                  ForallE("m0", PM0U, ForallE("m1", PM1U, ForallE("hmk", P_MIN_MK,
                    ForallE("h0", P_MIN_0, ForallE("hc", P_MIN_C, ForallE("x", PI_T, App(BVar(5), BVar(0)))))))),
                  "PInd", 0, 0, 2, 3, 0, [("PInd.mk", 1, p_rhs)], 0)
    run_case("r21e_prop_nested_large_elim_reject",
             encode_cic(BASE + PIND_DECLS + [P_REC_BADU, th_pi], "pi_ok", st_pi)[0], False)

    # r21f: nm=2 on non-nested Nat rejected
    bad_nat_rec = ("Rec", "Nat.rec2", ["u"], ROSE_REC_TY, "Nat", 0, 0, 2, 2, 0,
                   [("Nat.zero", 0, Const("Nat.zero")), ("Nat.succ", 1, Const("Nat.zero"))], 0)
    run_case("r21f_nm2_on_non_nested_nat_reject",
             encode_cic(BASE + ROSE_IND + [bad_nat_rec, th_pi], "pi_ok", st_pi)[0], False)

    # r21g: wrong nm (nm=3 instead of 2 on Rose) rejected
    bad_nm = ("Rec", "Rose.rec", ["u"], ROSE_REC_TY, "Rose", 0, 0, 3, 4, 0,
              [("Rose.leaf", 1, rhs_leaf), ("Rose.node", 1, rhs_node)], 0)
    run_case("r21g_nested_wrong_nm_reject",
             encode_cic(BASE + ROSE_IND + [bad_nm, th_pi], "pi_ok", st_pi)[0], False)

    # r21h: wrong nmin (nmin=3 instead of 4 on Rose) rejected
    bad_nmin = ("Rec", "Rose.rec", ["u"], ROSE_REC_TY, "Rose", 0, 0, 2, 3, 0,
                [("Rose.leaf", 1, rhs_leaf), ("Rose.node", 1, rhs_node)], 0)
    run_case("r21h_nested_wrong_nmin_reject",
             encode_cic(BASE + ROSE_IND + [bad_nmin, th_pi], "pi_ok", st_pi)[0], False)

    # r21i: forged RHS returning h0 instead of List.rec on Rose.node rejected
    forged_rhs_node = rose_lam(Lam("ks", LROSE_T, Apps(BVar(3), BVar(0), BVar(2))))
    bad_rhs = ("Rec", "Rose.rec", ["u"], ROSE_REC_TY, "Rose", 0, 0, 2, 4, 0,
               [("Rose.leaf", 1, rhs_leaf), ("Rose.node", 1, forged_rhs_node)], 0)
    run_case("r21i_nested_forged_rhs_no_listrec_reject",
             encode_cic(BASE + ROSE_IND + [bad_rhs, th_pi], "pi_ok", st_pi)[0], False)

    # r21j: kflag=1 on nested recursor rejected
    bad_kf = ("Rec", "Rose.rec", ["u"], ROSE_REC_TY, "Rose", 0, 0, 2, 4, 1,
              [("Rose.leaf", 1, rhs_leaf), ("Rose.node", 1, rhs_node)], 0)
    run_case("r21j_nested_kflag_reject",
             encode_cic(BASE + ROSE_IND + [bad_kf, th_pi], "pi_ok", st_pi)[0], False)

    # r21k: swapped auxiliary motives on MyCT (m1=LFT_T, m2=LCT_T) rejected
    swapped_ty = ForallE("m0", CM0, ForallE("m1", CM2, ForallE("m2", CM1, ForallE("m3", CM3,
                   ForallE("c0", C_M_I32, ForallE("c1", C_M_FN, ForallE("c2", C_M_ST,
                     ForallE("c3", C_M_LCT0, ForallE("c4", C_M_LCT1, ForallE("c5", C_M_LFT0,
                       ForallE("c6", C_M_LFT1, ForallE("c7", C_M_FT,
                         ForallE("x", CT_T, App(BVar(12), BVar(0)))))))))))))))
    CT_SWAP = NFT_DECLS + [
        ("Induct", "MyCT", [], TYPE0, 0, 0, ["MyCT.I32", "MyCT.Fn", "MyCT.St"], 1, 0),
        ("Ctor", "MyCT.I32", [], CT_T, "MyCT", 0, 0, 0),
        ("Ctor", "MyCT.Fn", [], Arrow(LCT_T, Arrow(LCT_T, CT_T)), "MyCT", 1, 0, 2),
        ("Ctor", "MyCT.St", [], Arrow(LFT_T, CT_T), "MyCT", 2, 0, 1),
        ("Rec", "MyCT.rec", ["u"], swapped_ty, "MyCT", 0, 0, 4, 8, 0,
         [("MyCT.I32", 0, ct_rhs_i32), ("MyCT.Fn", 2, ct_rhs_fn), ("MyCT.St", 1, ct_rhs_st)], 0),
    ]
    run_case("r21k_nested_swapped_aux_motives_reject",
             encode_cic(BASE + CT_SWAP + [th_pi], "pi_ok", st_pi)[0], False)

    # r21l: nm=0 rejected
    bad_nm0 = ("Rec", "Rose.rec", ["u"], ROSE_REC_TY, "Rose", 0, 0, 0, 4, 0,
               [("Rose.leaf", 1, rhs_leaf), ("Rose.node", 1, rhs_node)], 0)
    run_case("r21l_nested_nm0_reject",
             encode_cic(BASE + ROSE_IND + [bad_nm0, th_pi], "pi_ok", st_pi)[0], False)

_r21()

print(f"ALL {passed} lemmyc/kernel.lemmy TESTS PASSED!")
PYEOF
