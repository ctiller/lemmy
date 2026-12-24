#!/bin/sh
# Formal-proof verification and negative-tamper regression suite for `lemmyc/proofs/`.
# Checks:
#   1. Bootstrap-Lemmy hygiene (zero user `form`s, zero `axiom`s, zero `sorry`s)
#   2. `lemmyc2 --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented`
#      on `lemmyc/proofs/wp_adequacy.lemmy` (and `x86_o0_refinement.lemmy` once present),
#      asserting 0 weak/sorry/refuted obligations and `artifacts == proved == total > 0`
#   3. Standalone `lemmyk2 --proved-only` checks (valid `LMEV v1` kind=1 accepted with
#      `--stmt-hash` and `--content-hash`; tampered bytes, wrong hash, disallowed custom
#      `Axiom`, malformed input, and kind=2 fuzz records rejected; plus any persisted
#      `.lemmy/evidence/*` artifacts)
#   4. Negative tamper checks on copied `wp_adequacy.lemmy` (false conclusion, missing
#      `b ≠ 0` in `wp_udiv`, missing `s < 64` in `wp_shl`, `pts_uninit` passed to `load`,
#      `pts_ro` passed to `store`, `pts_freed` passed to `free`, injected `sorry`)
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
cd "$ROOT"

LEMMYC="${LEMMYC_BIN:-$ROOT/build/lemmyc2}"
LEMMYK="${LEMMYK_BIN:-$ROOT/build/lemmyk2}"

case "$LEMMYC" in /*) ;; *) LEMMYC="$ROOT/$LEMMYC" ;; esac
case "$LEMMYK" in /*) ;; *) LEMMYK="$ROOT/$LEMMYK" ;; esac

[ -x "$LEMMYC" ] || { echo "FAIL: missing executable $LEMMYC" >&2; exit 1; }
[ -x "$LEMMYK" ] || { echo "FAIL: missing executable $LEMMYK" >&2; exit 1; }

DENY="--deny=sorry,fuzzed,checked,trap,unimplemented"
WP_FILE="$ROOT/lemmyc/proofs/wp_adequacy.lemmy"
O0_FILE="$ROOT/lemmyc/proofs/x86_o0_refinement.lemmy"

[ -f "$WP_FILE" ] || { echo "FAIL: missing proof module $WP_FILE" >&2; exit 1; }

TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmyc-proofs-check.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT HUP INT TERM

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

echo "[1/4] Checking Bootstrap-Lemmy hygiene and zero sorry/axiom in lemmyc/proofs/..."

for f in "$ROOT"/lemmyc/proofs/*.lemmy; do
  [ -f "$f" ] || continue
  # Strip `;` line comments before scanning declarations/keywords
  stripped="$TMPDIR/$(basename "$f").stripped"
  sed 's/;.*$//' "$f" > "$stripped"
  if grep -En '^[[:space:]]*form[[:space:]]' "$stripped" >&2; then
    fail "$f contains a user-defined form declaration"
  fi
  if grep -En '^[[:space:]]*axiom[[:space:]]' "$stripped" >&2; then
    fail "$f contains an axiom declaration"
  fi
  if grep -En '\bsorry\b' "$stripped" >&2; then
    fail "$f contains sorry"
  fi
done
echo "  PASS: hygiene clean (0 forms, 0 axioms, 0 sorry)"

echo "[2/4] Verifying proof modules with lemmyc2 --check-demands --verify-evidence..."

verify_proof_file() {
  file="$1"
  base="$(basename "$file")"
  set +e
  out="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$file" 2>&1)"
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    fail "$base failed (rc=$rc):\n$out"
  fi
  if printf '%s\n' "$out" | grep -qiE '\b(refuted|sorry=[1-9]|fuzzed=[1-9]|checked=[1-9])\b'; then
    fail "$base reported weak/refuted/sorry obligations:\n$out"
  fi
  printf '%s\n' "$out" | grep -q 'fuzzed=0 checked=0 sorry=0' \
    || fail "$base missing zero weak/sorry summary:\n$out"
  tot="$(printf '%s\n' "$out" | sed -n 's/.*total=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
  prv="$(printf '%s\n' "$out" | sed -n 's/.*proved=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
  art="$(printf '%s\n' "$out" | sed -n 's/.*artifacts=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
  ver="$(printf '%s\n' "$out" | sed -n 's/.*evidence verified: \([0-9][0-9]*\) artifacts ok.*/\1/p' | tail -n 1)"
  [ -n "$tot" ] && [ "$tot" -gt 0 ] || fail "$base reported total<=0:\n$out"
  [ "$prv" = "$tot" ] || fail "$base proved=$prv != total=$tot:\n$out"
  [ "$art" = "$tot" ] || fail "$base artifacts=$art != total=$tot:\n$out"
  [ "$ver" = "$tot" ] || fail "$base evidence verified=$ver != total=$tot:\n$out"
  echo "  PASS: $base ($prv/$tot proved, $art/$tot artifacts verified, 0 weak/sorry)"
}

verify_proof_file "$WP_FILE"
if [ -f "$O0_FILE" ]; then
  verify_proof_file "$O0_FILE"
else
  echo "  SKIP: x86_o0_refinement.lemmy not present yet"
fi

echo "[3/4] Running standalone lemmyk2 --proved-only checks..."

python3 - "$LEMMYK" "$TMPDIR" <<'PY'
import hashlib, os, struct, subprocess, sys

lemmyk, tmp = sys.argv[1], sys.argv[2]

def u8(x): return struct.pack("<B", x)
def u32(x): return struct.pack("<I", x)
def u64(x): return struct.pack("<Q", x)
def bstr(s):
    b = s.encode("utf-8")
    return u32(len(b)) + b
def sha256(b): return hashlib.sha256(b).digest()

# Minimal LMEV v1 kind=1: id_prop : ∀ (P : Prop) (p : P), P
def encode_id_prop(extra_axiom=False):
    strings = ["P", "p", "id_prop"]
    if extra_axiom:
        strings.append("Evil.ax")
    levels = [(0,)]  # 0: Zero
    exprs = [
        (2, 0),        # 0: Sort 0 (Prop)
        (0, 0),        # 1: BVar 0
        (0, 1),        # 2: BVar 1
        (6, 1, 0, 1, 2),  # 3: ForallE p : BVar 0, BVar 1
        (6, 0, 0, 0, 3),  # 4: ForallE P : Prop, ...
        (5, 1, 0, 1, 1),  # 5: Lam p : BVar 0, BVar 0
        (5, 0, 0, 0, 5),  # 6: Lam P : Prop, ...
    ]
    h_l0 = sha256(b"LML0")
    h_prop = sha256(b"LME2" + h_l0)
    h_b0 = sha256(b"LME0" + u32(0))
    h_b1 = sha256(b"LME0" + u32(1))
    h_e3 = sha256(b"LME6" + h_b0 + h_b1)
    h_e4 = sha256(b"LME6" + h_prop + h_e3)
    stmt_hash = sha256(b"LMSTMTv1" + u32(0) + h_e4)

    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(len(strings))
    for s in strings:
        out += bstr(s)
    out += u32(len(levels))
    for lv in levels:
        out += u8(lv[0])
    out += u32(len(exprs))
    for ex in exprs:
        out += u8(ex[0])
        if ex[0] in (0, 2):
            out += u32(ex[1])
        else:
            out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
    ndecls = 2 if extra_axiom else 1
    out += u32(ndecls)
    if extra_axiom:
        # tag=0 Axiom, name="Evil.ax" (3), lparams=[], ty=Prop (0), is_unsafe=0
        out += u8(0) + u32(3) + u32(0) + u32(0) + u8(0)
    # tag=2 Theorem, name="id_prop" (2), lparams=[], ty=4, val=6
    out += u8(2) + u32(2) + u32(0) + u32(4) + u32(6)
    out += u32(2) + u32(4) + stmt_hash
    return bytes(out), stmt_hash

def run_k(label, data, expect_ok, args=()):
    p = os.path.join(tmp, f"k_{label}.lmev")
    with open(p, "wb") as f:
        f.write(data)
    r = subprocess.run([lemmyk, *args, p], capture_output=True, text=True)
    if expect_ok and r.returncode != 0:
        raise SystemExit(f"FAIL: lemmyk2 {label} expected ok, got rc={r.returncode}: {r.stderr}")
    if not expect_ok and r.returncode == 0:
        raise SystemExit(f"FAIL: lemmyk2 {label} unexpectedly accepted: {r.stdout}")
    return r.stdout

good, sh = encode_id_prop(False)
ch = sha256(good)
out = run_k("good_proved_only", good, True, ["--proved-only", "--stmt-hash", sh.hex(), "--content-hash", ch.hex()])
if not out.startswith(f"proved {sh.hex()}"):
    raise SystemExit(f"FAIL: unexpected lemmyk2 stdout: {out!r}")

bad_bit = bytearray(good)
bad_bit[len(bad_bit) - 50] ^= 0x01
run_k("tampered_cic", bytes(bad_bit), False, ["--proved-only"])

wrong_sh = bytes([sh[0] ^ 0xFF]) + sh[1:]
run_k("wrong_stmt_hash", good, False, ["--proved-only", "--stmt-hash", wrong_sh.hex()])

evil_ax, _ = encode_id_prop(True)
run_k("disallowed_axiom", evil_ax, False, ["--proved-only"])

gen_h = sha256(b"lemmy.gen.Arbitrary.v1")
fuzz = b"LMEV\x01\x02\x00\x00" + sh + gen_h + u64(1) + u64(1024) + u64(1024)
run_k("fuzz_default_ok", fuzz, True)
run_k("fuzz_proved_only_reject", fuzz, False, ["--proved-only"])

run_k("garbage_reject", b"not-lmev", False, ["--proved-only"])
print("  PASS: lemmyk2 --proved-only checks (7/7: valid CIC, tamper, hash mismatch, axiom, fuzz accept/reject, garbage)")
PY

if [ -d "$ROOT/.lemmy/evidence" ]; then
  ev_count=0
  for blob in "$ROOT"/.lemmy/evidence/*; do
    [ -f "$blob" ] || continue
    "$LEMMYK" --proved-only "$blob" >/dev/null 2>&1 \
      || fail "lemmyk2 --proved-only rejected persisted artifact $blob"
    ev_count=$((ev_count + 1))
  done
  if [ "$ev_count" -gt 0 ]; then
    echo "  PASS: $ev_count persisted .lemmy/evidence/* artifacts verified by lemmyk2 --proved-only"
  fi
fi

echo "[4/4] Running negative tamper checks on copied wp_adequacy.lemmy..."

python3 - "$LEMMYC" "$WP_FILE" "$TMPDIR" <<'PY'
import os, re, subprocess, sys

lemmyk_c, wp_file, tmp = sys.argv[1], sys.argv[2], sys.argv[3]
deny = "--deny=sorry,fuzzed,checked,trap,unimplemented"
src = open(wp_file, "r", encoding="utf-8").read()

def run_reject(label, mutated):
    if mutated == src:
        raise SystemExit(f"FAIL: tamper '{label}' did not modify source")
    p = os.path.join(tmp, f"tamper_{label}.lemmy")
    with open(p, "w", encoding="utf-8") as f:
        f.write(mutated)
    r = subprocess.run([lemmyk_c, "--check-demands", "--verify-evidence", deny, p],
                       capture_output=True, text=True)
    if r.returncode == 0:
        raise SystemExit(f"FAIL: tamper '{label}' was unexpectedly ACCEPTED:\n{r.stdout}\n{r.stderr}")
    if r.returncode not in (7, 8):
        raise SystemExit(f"FAIL: tamper '{label}' expected checker/prover exit 7 or 8, got {r.returncode}:\n{r.stderr}")

def mutate_theorem(name, old_pat, repl):
    m = re.search(rf"(theorem\s+{re.escape(name)}\b.*?\n\}})", src, re.S)
    if not m:
        raise SystemExit(f"FAIL: could not locate theorem {name} in {wp_file}")
    blk = m.group(1)
    nblk, n = re.subn(old_pat, repl, blk, count=1)
    if n != 1:
        raise SystemExit(f"FAIL: tamper pattern {old_pat!r} did not match theorem {name}")
    return src[:m.start(1)] + nblk + src[m.end(1):]

# 1. Mutate conclusion of wp_ret to False
run_reject("false_concl", mutate_theorem("wp_ret", r": wp\([^\n]+?\)\nby \{", ": False\nby {"))

# 2. Remove divisor-nonzero guard from wp_udiv
run_reject("udiv_drop_nz", mutate_theorem("wp_udiv", r"b\s*≠\s*0\s*→\s*", ""))

# 3. Remove shift-width guard from wp_shl
run_reject("shl_drop_bound", mutate_theorem("wp_shl", r"s\s*<\s*64\s*→\s*", ""))

# 4. Mutate pts_to precondition to pts_uninit in wp_load_excl
run_reject("load_uninit", mutate_theorem("wp_load_excl", r"Assert\.PtsTo\(Ptr\.Mk\(a,\s*o\),\s*v\)", "Assert.PtsUninit(Ptr.Mk(a, o))"))

# 5. Mutate pts_to precondition to pts_ro in wp_store_excl
run_reject("store_ro", mutate_theorem("wp_store_excl", r"Assert\.PtsTo\(Ptr\.Mk\(a,\s*o\),\s*v\)", "Assert.PtsRo(Ptr.Mk(a, o), v)"))

# 6. Mutate pts_to precondition to pts_freed in wp_free (double-free)
run_reject("free_freed", mutate_theorem("wp_free", r"Assert\.PtsTo\(Ptr\.Mk\(a,\s*o\),\s*v\)", "Assert.PtsFreed(Ptr.Mk(a, o))"))

# 7. Inject a sorry theorem
run_reject("inject_sorry", src + '\ntheorem tamper_sorry() : 0 == 1 by { sorry("tamper") }\n')

# 8. Standalone unguarded udiv / uninit load / false conclusion with `by { auto }`
run_reject("auto_false", src + '\ntheorem tamper_auto_false() : False by { auto }\n')
run_reject("auto_udiv", src + '\ntheorem tamper_auto_udiv(fuel : Nat, a : Nat, b : Nat, hx : Ptr → Cell, qx : Nat → (Ptr → Cell) → Prop) : qx(a / b, hx) → wp(fuel, Expr.UDiv(Atom.Lit(a), Atom.Lit(b)), hx, qx) by { auto }\n')

print("  PASS: 9/9 negative tamper checks rejected by lemmyc2 --verify-evidence")
PY

echo "ALL_PROOF_CHECKS_PASSED"
