#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

# 1. Static check: zero slot/alloca inside while loops in kernel.lemmy1
python3 - <<'PYEOF'
import re
with open("bootstrap/lemmy2/kernel.lemmy1") as f:
    lines = f.readlines()
depth = 0
while_depths = []
for idx, raw in enumerate(lines, 1):
    s = raw.split(';')[0].strip()
    if not s: continue
    if s.startswith('while '): while_depths.append(depth)
    if re.match(r'^slot\s+', s) or re.search(r'=\s*alloca\b', s):
        if while_depths:
            raise SystemExit(f"FAIL: loop-body slot/alloca at line {idx}: {s}")
    depth += s.count('{') - s.count('}')
    while while_depths and depth <= while_depths[-1]:
        while_depths.pop()
PYEOF

# 2. Build Stage-2 kernel test runner via lemmy1 -> lemmy0 -> cc (-DLEM_STDIO)
LEMMY0="./build/lemmy0"
if [ -x "./build/lemmy0-tables" ]; then
  LEMMY0="./build/lemmy0-tables"
fi
if [ ! -x "./build/lemmy1" ] || [ ! -x "$LEMMY0" ]; then
  make build/lemmy1 build/lemmy0
  LEMMY0="./build/lemmy0"
fi

cat > "$tmp/harness.lemmy1" <<'EOF'
extern "read" fn @ktest.read(%fd : i32, %p : ptr, %n : i64) → (i64)
extern "write" fn @ktest.write(%fd : i32, %p : ptr, %n : i64) → (i64)

export "main" fn @main() → (i32) {
e:
  %inbuf = alloca KernelBuf
  %out32 = alloca [32 × i8]
  %rc4 = alloca [4 × i8]
  slot %chunk : iptr = 4096
  %ok0 = call @kernel.buf_init(%inbuf, 8192)
  if (!%ok0) { return(99) }
  while true {
    %okr = call @kernel.buf_reserve(%inbuf, 4096)
    if (!%okr) {
      call @kernel.buf_free(%inbuf)
      return(99)
    }
    %ib = elemptr [1 × KernelBuf], %inbuf, 0
    let %dp : ptr = %ib.data
    let %lp : ptr = %ib.len
    %data = load ptr, %dp
    %len = load iptr, %lp
    %dst = ptradd %data, %len
    %got = call @ktest.read(0, %dst, 4096)
    if (%got ≤s 0) { break }
    let %got_p : iptr = %got
    %ib.len = (%len + %got_p)
  }
  %ib2 = elemptr [1 × KernelBuf], %inbuf, 0
  let %dp2 : ptr = %ib2.data
  let %lp2 : ptr = %ib2.len
  %buf = load ptr, %dp2
  %tot = load iptr, %lp2
  if (%tot == 0) {
    call @kernel.buf_free(%inbuf)
    return(98)
  }
  %mode = load i8, %buf
  if (%mode == 4) {
    %msg = ptradd %buf, 1
    let %mlen : iptr = (%tot - 1)
    call @kernel.sha256(%msg, %mlen, %out32)
    %w1 = call @ktest.write(1, %out32, 32)
    call @kernel.buf_free(%inbuf)
    return(0)
  }
  slot %rc : i32 = -99
  if (%mode == 0) {
    %art0 = ptradd %buf, 1
    let %len0 : iptr = (%tot - 1)
    %r0 = call @kernel.verify_evidence(%art0, %len0, null)
    *%rc = %r0
  } else if (%mode == 1) {
    if (%tot <u 33) {
      call @kernel.buf_free(%inbuf)
      return(97)
    }
    %exp1 = ptradd %buf, 1
    %art1 = ptradd %buf, 33
    let %len1 : iptr = (%tot - 33)
    %r1 = call @kernel.verify_evidence(%art1, %len1, %exp1)
    *%rc = %r1
  } else if (%mode == 2) {
    %art2 = ptradd %buf, 1
    let %len2 : iptr = (%tot - 1)
    %r2 = call @kernel.verify_proved(%art2, %len2, null)
    *%rc = %r2
  } else if (%mode == 3) {
    if (%tot <u 33) {
      call @kernel.buf_free(%inbuf)
      return(97)
    }
    %exp3 = ptradd %buf, 1
    %art3 = ptradd %buf, 33
    let %len3 : iptr = (%tot - 33)
    %r3 = call @kernel.verify_proved(%art3, %len3, %exp3)
    *%rc = %r3
  }
  %final_rc = load i32, %rc
  store i32 %final_rc, %rc4
  %w2 = call @ktest.write(1, %rc4, 4)
  call @kernel.buf_free(%inbuf)
  return(0)
}
EOF

cat bootstrap/lemmy2/kernel.lemmy1 "$tmp/harness.lemmy1" | ./build/lemmy1 > "$tmp/kernel.core"
"$LEMMY0" "$tmp/kernel.core" -o "$tmp/kernel.c"

# Verify EVERY @kernel.* function stayed in the fast unboxed native scalar subset!
if grep -E '^static void fn_kernel_' "$tmp/kernel.c" | head -n 5 | grep -q 'fn_kernel_'; then
  echo "FAIL: non-native boxed fallback emitted for @kernel.* function:" >&2
  grep -E '^static void fn_kernel_' "$tmp/kernel.c" >&2
  exit 1
fi

cc -std=c99 -pedantic -Wall -Wextra -Werror -O2 -DLEM_STDIO -I. \
  "$tmp/kernel.c" build/lemmyi_gen.o -o "$tmp/kernel_runner"

# 3. Run SHA-256 + positive + adversarial negative tests verifying exact return codes
python3 - "$tmp/kernel_runner" <<'PYEOF'
import hashlib, struct, subprocess, sys

RUNNER = sys.argv[1]

def sha256(b: bytes) -> bytes:
    return hashlib.sha256(b).digest()

def run_sha(msg: bytes) -> bytes:
    r = subprocess.run([RUNNER], input=b"\x04" + msg, capture_output=True)
    assert r.returncode == 0 and len(r.stdout) == 32, f"sha run failed rc={r.returncode} len={len(r.stdout)}"
    return r.stdout

def run_verify(mode: int, art: bytes, expected_sh: bytes = b"") -> int:
    payload = bytes([mode]) + expected_sh + art
    r = subprocess.run([RUNNER], input=payload, capture_output=True)
    assert r.returncode == 0 and len(r.stdout) == 4, (
        f"runner failed rc={r.returncode} out={r.stdout!r} err={r.stderr!r}")
    return struct.unpack("<i", r.stdout)[0]

# --- SHA-256 FIPS 180-4 vectors ---
for msg in [
    b"",
    b"abc",
    b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
    b"abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
    b"A" * 55,
    b"A" * 56,
    b"A" * 64,
    b"A" * 1000,
]:
    got = run_sha(msg)
    exp = sha256(msg)
    assert got == exp, f"SHA-256 mismatch len={len(msg)}: {got.hex()} != {exp.hex()}"

# --- LMEV v1 encoder ---
def u8(x): return struct.pack("<B", x)
def u32(x): return struct.pack("<I", x)
def u64(x): return struct.pack("<Q", x)
def bstr(s: str) -> bytes:
    b = s.encode("utf-8")
    return u32(len(b)) + b

def nat_le(n: int) -> bytes:
    if n == 0: return b""
    out = bytearray()
    while n > 0:
        out.append(n & 0xff)
        n >>= 8
    return bytes(out)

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
        if p in lparams: return sha256(b"LML4" + u32(lparams.index(p)))
        return sha256(b"LML5" + bstr(p))
    raise ValueError(l)

def hash_lvl(lparams, l): return hash_lvl_normed(lparams, lvl_norm(l))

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
        if name == target_name: target_lp = list(lparams)
        ns = b.s(name)
        lps = [b.s(p) for p in lparams]
        tid = b.e(ty)
        if kind == "Axiom": enc_decls.append((0, ns, lps, tid, d[4]))
        elif kind == "Def": enc_decls.append((1, ns, lps, tid, b.e(d[4]), d[5], d[6]))
        elif kind == "Thm": enc_decls.append((2, ns, lps, tid, b.e(d[4])))
        elif kind == "Induct": enc_decls.append((3, ns, lps, tid, d[4], d[5], [b.s(c) for c in d[6]], d[7], d[8]))
        elif kind == "Ctor": enc_decls.append((4, ns, lps, tid, b.s(d[4]), d[5], d[6], d[7]))
        elif kind == "Rec":
            rules = [(b.s(rn), rnf, b.e(rrhs)) for (rn, rnf, rrhs) in d[10]]
            enc_decls.append((5, ns, lps, tid, b.s(d[4]), d[5], d[6], d[7], d[8], d[9], d[11], rules))
        elif kind == "Quot": enc_decls.append((6, ns, lps, tid, d[4]))
        else: raise ValueError(d)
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

PROP = Sort(LZero())
L1 = LSucc(LZero())
TYPE0 = Sort(L1)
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
     ForallE("a", SORT_U, ForallE("b", SORT_V, Sort(LMax(L1, LMax(LU, LV))))),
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

checked = 0
def expect(name, mode, art, want_rc, exp_sh=b""):
    global checked
    got = run_verify(mode, art, exp_sh)
    assert got == want_rc, f"CASE {name}: got rc={got}, expected {want_rc}"
    checked += 1

# === POSITIVE CASES ===
stmt_id = ForallE("P", PROP, ForallE("p", BVar(0), BVar(1)))
proof_id = Lam("P", PROP, Lam("p", BVar(0), BVar(0)))
d1, sh1 = encode_cic([("Thm", "id_prop", [], stmt_id, proof_id)], "id_prop", stmt_id)
expect("p1_id_ev", 0, d1, 0)
expect("p1_id_ev_sh", 1, d1, 0, sh1)
expect("p1_id_proved", 3, d1, 0, sh1)

stmt_id_alpha = ForallE("Q", PROP, ForallE("q", BVar(0), BVar(1), bi=1), bi=2)
d2, sh2 = encode_cic([("Thm", "id_prop2", [], stmt_id, proof_id)], "id_prop2", stmt_id_alpha)
assert sh1 == sh2
expect("p2_alpha", 1, d2, 0, sh1)

ty_uv = ForallE("x", Sort(LMax(LU, LV)), Sort(LMax(LV, LU)))
val_uv = Lam("x", Sort(LMax(LV, LU)), BVar(0))
d3, _ = encode_cic([("Def", "lvl_comm", ["u", "v"], ty_uv, val_uv, 1, 1)], "lvl_comm", ty_uv)
expect("p3_levels", 0, d3, 0)

nat_add_def = ("Def", "Nat.add", [],
  ForallE("a", Const("Nat"), ForallE("b", Const("Nat"), Const("Nat"))),
  Lam("a", Const("Nat"), Lam("b", Const("Nat"),
    Apps(Const("Nat.rec", [L1]),
         Lam("_", Const("Nat"), Const("Nat")),
         BVar(1),
         Lam("k", Const("Nat"), Lam("ih", Const("Nat"), App(Const("Nat.succ"), BVar(0)))),
         BVar(0)))),
  1, 1)
stmt_2p3 = Apps(Const("Eq", [L1]), Const("Nat"),
                LetE("two", Const("Nat"), LitNat(2), Apps(Const("Nat.add"), BVar(0), LitNat(3))),
                LitNat(5))
proof_2p3 = Apps(Const("Eq.refl", [L1]), Const("Nat"), LitNat(5))
d4, _ = encode_cic(EQ_DECLS + NAT_DECLS + [nat_add_def, ("Thm", "two_plus_three", [], stmt_2p3, proof_2p3)],
                   "two_plus_three", stmt_2p3)
expect("p4_beta_zeta_delta_iota_litnat", 0, d4, 0)

stmt_pirrel = ForallE("P", PROP, ForallE("h1", BVar(0), ForallE("h2", BVar(1),
                Apps(Const("Eq", [LZero()]), BVar(2), BVar(1), BVar(0)))))
proof_pirrel = Lam("P", PROP, Lam("h1", BVar(0), Lam("h2", BVar(1),
                Apps(Const("Eq.refl", [LZero()]), BVar(2), BVar(1)))))
d5, _ = encode_cic(EQ_DECLS + [("Thm", "pirrel", [], stmt_pirrel, proof_pirrel)], "pirrel", stmt_pirrel)
expect("p5_proof_irrelevance", 0, d5, 0)

stmt_eta = ForallE("A", TYPE0, ForallE("B", TYPE0,
             ForallE("f", ForallE("_", BVar(1), BVar(1)),
               Apps(Const("Eq", [L1]),
                    ForallE("_", BVar(2), BVar(2)),
                    BVar(0),
                    Lam("x", BVar(2), App(BVar(1), BVar(0)))))))
proof_eta = Lam("A", TYPE0, Lam("B", TYPE0,
              Lam("f", ForallE("_", BVar(1), BVar(1)),
                Apps(Const("Eq.refl", [L1]), ForallE("_", BVar(2), BVar(2)), BVar(0)))))
d6, _ = encode_cic(EQ_DECLS + [("Thm", "lam_eta", [], stmt_eta, proof_eta)], "lam_eta", stmt_eta)
expect("p6_lambda_eta", 0, d6, 0)

stmt_proj = ForallE("A", TYPE0, ForallE("B", TYPE0, ForallE("a", BVar(1), ForallE("b", BVar(1),
              Apps(Const("Eq", [L1]), BVar(3),
                   Proj("Prod", 0, Apps(Const("Prod.mk", [L1, L1]), BVar(3), BVar(2), BVar(1), BVar(0))),
                   BVar(1))))))
proof_proj = Lam("A", TYPE0, Lam("B", TYPE0, Lam("a", BVar(1), Lam("b", BVar(1),
               Apps(Const("Eq.refl", [L1]), BVar(3), BVar(1))))))
d7a, _ = encode_cic(EQ_DECLS + PROD_DECLS + [("Thm", "proj_fst", [], stmt_proj, proof_proj)], "proj_fst", stmt_proj)
expect("p7a_proj_reduction", 0, d7a, 0)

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
expect("p7b_struct_eta", 0, d7b, 0)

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
expect("p8_k_reduction", 0, d8, 0)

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
expect("p9_allowlisted_axioms_and_quot", 0, d9, 0)

f_gh = sha256(b"lemmy.gen.Arbitrary.v1")
f_seed = 0x4C454D4D595F3031 ^ struct.unpack("<Q", sh1[:8])[0]
fuzz_ok = encode_fuzz(sh1, f_gh, f_seed, 1024, 4096)
expect("p10_fuzz_ok", 1, fuzz_ok, 1, sh1)
expect("n10_fuzz_proved_only", 2, fuzz_ok, -8)

# === ADVERSARIAL NEGATIVE CASES (EXACT ERROR CODES) ===
d_sorry, _ = encode_cic([
  ("Axiom", "sorryAx", ["u"], ForallE("a", SORT_U, BVar(0)), 0),
  ("Thm", "bad", [], ForallE("P", PROP, BVar(0)),
   Lam("P", PROP, App(Const("sorryAx", [LZero()]), BVar(0))))
], "bad", ForallE("P", PROP, BVar(0)))
expect("n1_sorry_axiom", 0, d_sorry, -3)

d_forged_propext, _ = encode_cic([
  ("Axiom", "propext", [], ForallE("P", PROP, BVar(0)), 0),
  ("Thm", "bad", [], ForallE("P", PROP, BVar(0)), Const("propext"))
], "bad", ForallE("P", PROP, BVar(0)))
expect("n2_forged_propext", 0, d_forged_propext, -3)

forged_ne = [
  ("Induct", "Nonempty", ["u"], ForallE("a", SORT_U, PROP), 1, 0, ["Nonempty.fake"], 0, 0),
  ("Ctor", "Nonempty.fake", ["u"], ForallE("a", SORT_U, App(Const("Nonempty", [LU]), BVar(0))), "Nonempty", 0, 1, 0),
  choice_decl,
  ("Thm", "bad", [], ForallE("P", PROP, BVar(0)),
   Lam("P", PROP, Apps(Const("Classical.choice", [LZero()]), BVar(0), App(Const("Nonempty.fake", [LZero()]), BVar(0)))))
]
d_forged_ne, _ = encode_cic(forged_ne, "bad", ForallE("P", PROP, BVar(0)))
expect("n3_forged_nonempty", 0, d_forged_ne, -3)

d_unsafe, _ = encode_cic([
  ("Induct", "U", [], TYPE0, 0, 0, [], 0, 1),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
expect("n4_unsafe_induct", 0, d_unsafe, -3)

d_thm_type, _ = encode_cic([
  ("Thm", "not_prop", [], ForallE("a", TYPE0, BVar(0)), Lam("a", TYPE0, BVar(0)))
], "not_prop", ForallE("a", TYPE0, BVar(0)))
expect("n5_thm_not_prop", 0, d_thm_type, -4)

stmt_2eq3 = Apps(Const("Eq", [L1]), Const("Nat"), LitNat(2), LitNat(3))
d_2eq3, _ = encode_cic(EQ_DECLS + NAT_DECLS + [("Thm", "bad_eq", [], stmt_2eq3, Apps(Const("Eq.refl", [L1]), Const("Nat"), LitNat(2)))],
                       "bad_eq", stmt_2eq3)
expect("n6_two_eq_three", 0, d_2eq3, -5)

stmt_bad_irrel = ForallE("A", TYPE0, ForallE("x", BVar(0), ForallE("y", BVar(1),
                   Apps(Const("Eq", [L1]), BVar(2), BVar(1), BVar(0)))))
proof_bad_irrel = Lam("A", TYPE0, Lam("x", BVar(0), Lam("y", BVar(1),
                    Apps(Const("Eq.refl", [L1]), BVar(2), BVar(1)))))
d_bad_irrel, _ = encode_cic(EQ_DECLS + [("Thm", "bad_irrel", [], stmt_bad_irrel, proof_bad_irrel)], "bad_irrel", stmt_bad_irrel)
expect("n7_type_irrelevance_rejected", 0, d_bad_irrel, -5)

d_neg_pos, _ = encode_cic([
  ("Induct", "Bad", [], TYPE0, 0, 0, ["Bad.mk"], 1, 0),
  ("Ctor", "Bad.mk", [], ForallE("f", ForallE("_", Const("Bad"), Const("Bad")), Const("Bad")), "Bad", 0, 0, 1),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
expect("n8_negative_inductive", 0, d_neg_pos, -6)

d_univ_bad, _ = encode_cic([
  ("Induct", "Big", [], TYPE0, 0, 0, ["Big.mk"], 0, 0),
  ("Ctor", "Big.mk", [], ForallE("T", TYPE0, Const("Big")), "Big", 0, 0, 1),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
expect("n9_universe_violation", 0, d_univ_bad, -6)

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
expect("n10_large_elim_prop", 0, d_or_large, -6)

ex_proj_bad = [
  ("Induct", "Ex", [], ForallE("A", TYPE0, PROP), 1, 0, ["Ex.mk"], 0, 0),
  ("Ctor", "Ex.mk", [], ForallE("A", TYPE0, ForallE("x", BVar(0), App(Const("Ex"), BVar(1)))), "Ex", 0, 1, 1),
  ("Def", "extract", [], ForallE("A", TYPE0, ForallE("h", App(Const("Ex"), BVar(0)), BVar(1))),
   Lam("A", TYPE0, Lam("h", App(Const("Ex"), BVar(0)), Proj("Ex", 0, BVar(0)))), 1, 1),
]
d_prop_proj, _ = encode_cic(ex_proj_bad, "extract",
                            ForallE("A", TYPE0, ForallE("h", App(Const("Ex"), BVar(0)), BVar(1))))
expect("n11_prop_projection_escape", 0, d_prop_proj, -4)

bad_nat_rec = list(NAT_DECLS)
bad_nat_rec[3] = ("Rec", "Nat.rec", ["u"], NAT_DECLS[3][3], "Nat", 0, 0, 1, 2, 0,
  [("Nat.zero", 0,
    Lam("motive", ForallE("n", Const("Nat"), SORT_U),
      Lam("z", App(BVar(0), Const("Nat.zero")),
        Lam("s", ForallE("n", Const("Nat"), ForallE("ih", App(BVar(2), BVar(0)), App(BVar(3), App(Const("Nat.succ"), BVar(1))))),
          Apps(BVar(0), Const("Nat.zero"), BVar(1)))))),
   NAT_DECLS[3][10][1]], 0)
d_bad_rec, _ = encode_cic(bad_nat_rec + [("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)
expect("n12_forged_recursor_rhs", 0, d_bad_rec, -6)

bad_k_nat = list(NAT_DECLS)
bad_k_nat[3] = tuple(list(NAT_DECLS[3][:9]) + [1, NAT_DECLS[3][10], 0])
d_bad_k, _ = encode_cic(bad_k_nat + [("Thm", "ok", [], stmt_id, proof_id)], "ok", stmt_id)
expect("n13_illegal_k_flag", 0, d_bad_k, -6)

d_target_ax, _ = encode_cic(EQ_DECLS + IFF_DECLS + [propext_decl], "propext", propext_decl[3])
expect("n14_target_is_axiom", 0, d_target_ax, -9)

bad_sh = bytes([sh1[0] ^ 1]) + sh1[1:]
d_bad_sh, _ = encode_cic([("Thm", "id_prop", [], stmt_id, proof_id)], "id_prop", stmt_id, override_stmt_hash=bad_sh)
expect("n15a_tampered_stmt_hash", 0, d_bad_sh, -7)
expect("n15b_expected_sh_mismatch", 1, d1, -7, bad_sh)

expect("n16a_bad_magic", 0, b"XXXX" + d1[4:], -1)
expect("n16b_bad_version", 0, b"LMEV\x02" + d1[5:], -1)
expect("n16c_nonzero_flags", 0, b"LMEV\x01\x01\x01\x00" + d1[8:], -1)
expect("n16d_trailing_byte", 0, d1 + b"\x00", -1)
expect("n16e_truncated", 0, d1[:-5], -1)
bad_dag = b"LMEV\x01\x01\x00\x00" + u32(0) + u32(1) + u8(1) + u32(0) + u32(0) + u32(0) + u32(0) + u32(0) + bytes(32)
expect("n16f_non_dag_level", 0, bad_dag, -1)
expect("n16g_fuzz_zero_samples", 0, encode_fuzz(sh1, f_gh, f_seed, 0, 0), -8)
expect("n16h_fuzz_draws_lt_n", 0, encode_fuzz(sh1, f_gh, f_seed, 100, 99), -8)
expect("n16i_fuzz_draws_gt_16n", 0, encode_fuzz(sh1, f_gh, f_seed, 100, 1601), -8)
expect("n16j_fuzz_short", 0, fuzz_ok[:-1], -1)
expect("n16k_fuzz_sh_mismatch", 1, fuzz_ok, -7, bad_sh)

# N17: Unbound BVar / FVar / duplicate decl name
d_bvar, _ = encode_cic([("Thm", "bad_bv", [], stmt_id, BVar(0))], "bad_bv", stmt_id)
expect("n17a_unbound_bvar", 0, d_bvar, -4)
d_fvar, _ = encode_cic([("Thm", "bad_fv", [], stmt_id, FVar(77))], "bad_fv", stmt_id)
expect("n17b_unbound_fvar", 0, d_fvar, -4)
d_dup, _ = encode_cic([("Thm", "id_prop", [], stmt_id, proof_id), ("Thm", "id_prop", [], stmt_id, proof_id)], "id_prop", stmt_id)
expect("n17c_dup_decl", 0, d_dup, -1)

# N18: Hardened soundness attacks
# N18a: Interleaved Def between Induct and Ctor (hidden negative occurrence attack)
d_interleaved, _ = encode_cic([
  ("Induct", "Bad", [], TYPE0, 0, 0, ["Bad.mk"], 1, 0),
  ("Def", "NegBad", [], TYPE0, ForallE("_", Const("Bad"), PROP), 1, 1),
  ("Ctor", "Bad.mk", [], ForallE("_", Const("NegBad"), Const("Bad")), "Bad", 0, 0, 1),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
expect("n18a_interleaved_def_before_ctor", 0, d_interleaved, -6)

# N18b: Missing declared constructor at end of decls
d_missing_ctor, _ = encode_cic([
  ("Induct", "Ghost", [], TYPE0, 0, 0, ["Ghost.mk"], 0, 0),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
expect("n18b_missing_ctor", 0, d_missing_ctor, -6)

# N18c: Fake is_rec=0 on recursive inductive (blocks unsound structure eta)
d_fake_nonrec, _ = encode_cic([
  ("Induct", "Stream", [], TYPE0, 0, 0, ["Stream.mk"], 0, 0),
  ("Ctor", "Stream.mk", [], ForallE("_", Const("Stream"), Const("Stream")), "Stream", 0, 0, 1),
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
expect("n18c_fake_nonrec_inductive", 0, d_fake_nonrec, -6)

# N18d: Forged empty Nat inhabited by LitNat(0)
d_forged_nat, _ = encode_cic([
  ("Induct", "Nat", [], PROP, 0, 0, [], 0, 0),
  ("Thm", "bad_nat", [], Const("Nat"), LitNat(0))
], "bad_nat", Const("Nat"))
expect("n18d_forged_empty_nat_lit", 0, d_forged_nat, -4)

# N18e: Forged empty String inhabited by LitStr("a")
d_forged_str1, _ = encode_cic([
  ("Induct", "String", [], PROP, 0, 0, [], 0, 0),
  ("Thm", "bad_str", [], Const("String"), LitStr("a"))
], "bad_str", Const("String"))
expect("n18e_forged_empty_string_lit", 0, d_forged_str1, -4)

# N18f: Forged String with uninhabited field (String.mk : Empty -> String)
d_forged_str2, _ = encode_cic([
  ("Induct", "Empty", [], TYPE0, 0, 0, [], 0, 0),
  ("Induct", "String", [], TYPE0, 0, 0, ["String.mk"], 0, 0),
  ("Ctor", "String.mk", [], ForallE("_", Const("Empty"), Const("String")), "String", 0, 0, 1),
  ("Def", "bad_s", [], Const("String"), LitStr("a"), 1, 1)
], "bad_s", Const("String"))
expect("n18f_forged_uninhabited_string", 0, d_forged_str2, -4)

# N18g: Forged Iff + propext
d_forged_iff, _ = encode_cic(EQ_DECLS + [
  ("Induct", "Iff", [], ForallE("a", PROP, ForallE("b", PROP, PROP)), 2, 0, ["Iff.fake"], 0, 0),
  ("Ctor", "Iff.fake", [], ForallE("a", PROP, ForallE("b", PROP, Apps(Const("Iff"), BVar(1), BVar(0)))), "Iff", 0, 2, 0),
  propext_decl,
  ("Thm", "ok", [], stmt_id, proof_id)
], "ok", stmt_id)
expect("n18g_forged_iff_propext", 0, d_forged_iff, -3)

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
expect("p11_valid_string_lit", 0, d_str_ok, 0)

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
    # True : Prop, PairP : Prop -> Prop -> Prop
    t_const = Const("True")
    p_const = Const("PairP")
    cur = t_const
    for _ in range(25):
        cur = App(App(p_const, cur), cur)
    stmt_dag = ForallE("h", cur, cur)
    proof_dag = Lam("h", cur, BVar(0))
    sh_dag = sha256(b"LMSTMTv1" + u32(0) + hash_expr_memo([], stmt_dag))
    # Build decls manually with shared expr IDs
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
assert len(d_dag25) < 4096, f"DAG should be compact, got {len(d_dag25)} bytes"
expect("p12_diamond_dag_25", 1, d_dag25, 0, sh_dag25)

# === REGRESSION TESTS FOR ADVERSARIAL FALSIFICATION SUITE (EXACT RETURN CODES) ===

# R1 (EXPLOIT 1): Universe-polymorphic PBool.{u} : Sort u | t | f MUST NOT allow large elim!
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
expect("r1_exploit1_pbool_false", 0, d_r1, -6)

# R2 (EXPLOIT 2): IMax(u, Max(v, w)) MUST NOT equate to Max(u, Max(v, w))!
LW = LParam("w")
d_r2, _ = encode_cic(TRUE_FALSE_DECLS + [
    ("Def", "as_prop", ["u", "v", "w"],
     ForallE("A", Sort(LMax(LU, LMax(LV, LW))), Sort(LIMax(LU, LMax(LV, LW)))),
     Lam("A", Sort(LMax(LU, LMax(LV, LW))), BVar(0)),
     1, 1),
], "as_prop", ForallE("A", Sort(LMax(LU, LMax(LV, LW))), Sort(LIMax(LU, LMax(LV, LW)))))
expect("r2_exploit2_imax_max_false", 0, d_r2, -5)

ty_im_dist = ForallE("A", Sort(LIMax(LU, LMax(LV, LW))), Sort(LMax(LIMax(LU, LV), LIMax(LU, LW))))
d_r2b, _ = encode_cic([
    ("Def", "imax_dist_max", ["u", "v", "w"], ty_im_dist, Lam("A", Sort(LIMax(LU, LMax(LV, LW))), BVar(0)), 1, 1),
], "imax_dist_max", ty_im_dist)
expect("r2b_imax_dist_max_ok", 0, d_r2b, 0)

ty_im_im = ForallE("A", Sort(LIMax(LU, LIMax(LV, LW))), Sort(LMax(LIMax(LU, LW), LIMax(LV, LW))))
d_r2c, _ = encode_cic([
    ("Def", "imax_dist_imax", ["u", "v", "w"], ty_im_im, Lam("A", Sort(LIMax(LU, LIMax(LV, LW))), BVar(0)), 1, 1),
], "imax_dist_imax", ty_im_im)
expect("r2c_imax_dist_imax_ok", 0, d_r2c, 0)

# R3 (EXPLOIT 5): Fake opaque def `Quot.mk` MUST NOT trigger `Quot.lift` reduction!
BOOL_DECLS = [
    ("Induct", "Bool", [], TYPE0, 0, 0, ["Bool.true", "Bool.false"], 0, 0),
    ("Ctor", "Bool.true", [], Const("Bool"), "Bool", 0, 0, 0),
    ("Ctor", "Bool.false", [], Const("Bool"), "Bool", 1, 0, 0),
]
fake_qmk_decls = EQ_DECLS + BOOL_DECLS + [
    QUOT_DECLS[0],
    QUOT_DECLS[2],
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
expect("r3_exploit5_fake_opaque_quot_mk", 0, d_r3, -5)

# R4 (EXPLOIT 6): 24-level exponential level diamond DAG (no DoS hang!)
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
    nlvls, nmap = [], {}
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
expect("r4a_lvl_diamond_24_zero_ok", 1, d_r4a, 0, sh_r4a)
d_r4b, sh_r4b = build_lvl_diamond(True, 24, False)
expect("r4b_lvl_diamond_24_param_ok", 1, d_r4b, 0, sh_r4b)
d_r4c, _ = build_lvl_diamond(True, 24, True)
expect("r4c_lvl_diamond_24_param_neq", 0, d_r4c, -5)

# R5 (EXPLOIT 7): 135-deep Succ chain (OK) + 600-deep Succ chain (fails closed -2, never truncates!)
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
expect("r5a_succ_135_ok", 1, d_r5a, 0, sh_r5a)
d_r5b, _ = build_succ_chain(599, 1)
expect("r5b_succ_600_fail_closed", 0, d_r5b, -2)

# R6 (EXPLOIT 8): Deep nested App chain (depth 512 -> 0; depth 1200 -> -2)
def build_deep_app(depth):
    b = Builder()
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

expect("r6a_deep_app_512_ok", 0, build_deep_app(512), 0)
expect("r6b_deep_app_1200_fail_closed", 0, build_deep_app(1200), -2)

# R7: Raw DagFVar(1) inside Lam body (attempt to capture kernel-allocated FVar 1!) -> -4!
raw_fvar_decls = [
    ("Def", "leak_fvar", [], ForallE("x", PROP, PROP), Lam("x", PROP, FVar(1)), 1, 1),
    ("Thm", "use_leak", [], ForallE("P", PROP, ForallE("p", BVar(0), BVar(1))),
     Lam("P", PROP, Lam("p", BVar(0), BVar(0)))),
]
d_r7, _ = encode_cic(raw_fvar_decls, "use_leak", raw_fvar_decls[-1][3])
expect("r7_raw_fvar_capture_in_lam", 0, d_r7, -4)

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
    return bytes(out), sh

d_r8, sh_r8 = build_dup_str_param()
expect("r8_dup_string_param_hash", 1, d_r8, 0, sh_r8)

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

expect("r9_bvar_diamond_24_ok", 0, build_bvar_diamond(24), 0)

# R10: Adversarial IMax distributivity bomb (22 nested IMax-over-Max layers) -> fails closed -2!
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

expect("r10_imax_dist_bomb_fail_closed", 0, build_imax_bomb(22), -2)

print(f"ALL 8 SHA-256 VECTORS + {checked} Stage-2 kernel.lemmy1 TESTS PASSED (exact return codes verified)!")
PYEOF

# 6. Cross-stage byte-for-byte test: lemmyc/evidence.lemmy encoder -> Stage-2 kernel.lemmy1 verifier!
cc -std=c99 -O1 -pedantic -Wall -Wextra -Werror bootstrap/lemmy0d.c -o "$tmp/lemmy0d"
cat > "$tmp/emit_cross.lemmy" <<'EOF'
def cross_emit_all() → (List[Nat] × List[Nat] × List[Nat] × List[Nat]) {
  let prop = CicExpr.Sort(CicLevel.Zero)
  let b0 = CicExpr.BVar(0)
  let b1 = CicExpr.BVar(1)
  let stmt = CicExpr.ForallE("P", prop, CicExpr.ForallE("p", b0, b1, CicBinderInfo.Default), CicBinderInfo.Default)
  let proof = CicExpr.Lam("P", prop, CicExpr.Lam("p", b0, b0, CicBinderInfo.Default), CicBinderInfo.Default)
  let thm = CicConstInfo.Theorem("cross_id", [], stmt, proof)
  let cic = CicProof { decls := [thm], target_decl := "cross_id", stmt_expr := stmt }
  let bytes = ev_encode_cic(cic)
  let sh = ev_stmt_hash([], stmt)
  let gh = ev_default_gen_hash()
  let fuzz_rec = EvFuzzRecord { stmt_hash := sh, gen_hash := gh, seed := 42, samples := 1024, draws_used := 1024 }
  let fuzz_bytes = ev_encode_fuzz(fuzz_rec)
  let ch = ev_content_hash(bytes)
  (bytes, sh, fuzz_bytes, ch)
}
EOF
"$tmp/lemmy0d" -o "$tmp/ev_gen.c" -h "$tmp/ev_gen.h" lemmyc/evidence.lemmy "$tmp/emit_cross.lemmy"
cat > "$tmp/emit_cross.c" <<'EOF'
#define LEMMY0D_RT_IMPL
#include <stdio.h>
#include <stdlib.h>
#include "ev_gen.h"

static void write_byte_list(const char *path, LemVal lst) {
  FILE *fp = fopen(path, "wb");
  size_t i;
  if (!fp) { perror("fopen"); exit(1); }
  for (i = 0; i < lst.v.seq->len; i++) {
    unsigned char b = (unsigned char)lem_big_to_u64(lst.v.seq->items[i].v.big);
    fputc(b, fp);
  }
  fclose(fp);
}

int main(int argc, char **argv) {
  LemVal tup;
  if (argc != 5) return 2;
  tup = lem_fn_cross_emit_all();
  write_byte_list(argv[1], tup.v.seq->items[0]);
  write_byte_list(argv[2], tup.v.seq->items[1]);
  write_byte_list(argv[3], tup.v.seq->items[2]);
  write_byte_list(argv[4], tup.v.seq->items[3]);
  return 0;
}
EOF
cc -std=c99 -O1 -pedantic -Wall -Wextra -Werror -I. -I"$tmp" \
  "$tmp/ev_gen.c" "$tmp/emit_cross.c" -o "$tmp/emit_cross"
"$tmp/emit_cross" "$tmp/cross_cic.ev" "$tmp/cross_sh.bin" "$tmp/cross_fuzz.ev" "$tmp/cross_ch.bin"
python3 - "$tmp/kernel_runner" "$tmp/cross_cic.ev" "$tmp/cross_sh.bin" "$tmp/cross_fuzz.ev" "$tmp/cross_ch.bin" <<'PYEOF'
import struct, subprocess, sys
drv, cic_p, sh_p, fuzz_p, ch_p = sys.argv[1:]
cic = open(cic_p, "rb").read()
sh = open(sh_p, "rb").read()
fuzz = open(fuzz_p, "rb").read()
ch = open(ch_p, "rb").read()

def run(mode, art, h=b""):
    inp = bytes([mode]) + h + art
    r = subprocess.run([drv], input=inp, capture_output=True)
    assert r.returncode == 0 and len(r.stdout) == 4
    return struct.unpack("<i", r.stdout)[0]

# Mode 4 = SHA-256 check
r_sha = subprocess.run([drv], input=b"\x04" + cic, capture_output=True)
assert r_sha.returncode == 0 and r_sha.stdout == ch, "cross-stage SHA-256 mismatch!"
assert run(1, cic, sh) == 0, "cross-stage CIC verify_evidence failed!"
assert run(3, cic, sh) == 0, "cross-stage CIC verify_proved failed!"
assert run(1, fuzz, sh) == 1, "cross-stage Fuzz verify_evidence failed!"
assert run(3, fuzz, sh) == -8, "cross-stage Fuzz verify_proved should return -8!"
print("CROSS-STAGE BYTE-FOR-BYTE COMPATIBILITY PASSED (lemmyc/evidence.lemmy -> bootstrap/lemmy2/kernel.lemmy1)!")
PYEOF
