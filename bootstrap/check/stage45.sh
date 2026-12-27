#!/bin/sh
# End-to-end Stage 4 -> Stage 5 forced-knot verification gate.
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
LEMMYK2="${LEMMYK2:-$ROOT/build/lemmyk2}"
LEMMYK3="${LEMMYK3:-$ROOT/build/lemmyk3}"
LEMMYC2="${LEMMYC2:-$ROOT/build/lemmyc2}"
LEMMYC3="${LEMMYC3:-$ROOT/build/lemmyc3}"
LEMMYI2="${LEMMYI2:-$ROOT/build/lemmyi2}"
LEMMYI3="${LEMMYI3:-$ROOT/build/lemmyi3}"
LEMMY0="${LEMMY0:-$ROOT/build/lemmy0-tables}"
LD="${LD:-ld}"

for bin in "$LEMMYK2" "$LEMMYK3" "$LEMMYC2" "$LEMMYC3" "$LEMMYI2" "$LEMMYI3" "$LEMMY0"; do
  if [ ! -x "$bin" ]; then
    echo "FAIL: missing required binary: $bin" >&2
    exit 1
  fi
done

TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmy-stage45.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT

echo "[1/9] Stage 4 == Stage 5 bit-exact forced-knot identity (.o and linked ELF64)..."
cmp "$ROOT/build/stage4/lemmyc.o" "$ROOT/build/stage5/lemmyc.o"
cmp "$LEMMYC2" "$LEMMYC3"
cmp "$ROOT/build/stage4/lemmyk.o" "$ROOT/build/stage5/lemmyk.o"
cmp "$LEMMYK2" "$LEMMYK3"
cmp "$ROOT/build/stage4/lemmyi.o" "$ROOT/build/stage5/lemmyi.o"
cmp "$LEMMYI2" "$LEMMYI3"
echo "  lemmyc2 == lemmyc3: $(sha256sum "$LEMMYC2" | awk '{print $1}')"
echo "  lemmyk2 == lemmyk3: $(sha256sum "$LEMMYK2" | awk '{print $1}')"
echo "  lemmyi2 == lemmyi3: $(sha256sum "$LEMMYI2" | awk '{print $1}')"

echo "[2/9] Standalone lemmyk2/lemmyk3 CIC & Fuzz verification + lemmyc2 --verify-evidence..."
python3 - "$TMPDIR/proved.lmev" "$TMPDIR/tampered.lmev" "$TMPDIR/fuzz.lmev" <<'PY'
import hashlib, struct, sys

def u8(x): return struct.pack("<B", x)
def u32(x): return struct.pack("<I", x)
def u64(x): return struct.pack("<Q", x)
def bstr(s):
    b = s.encode("utf-8")
    return u32(len(b)) + b

# Minimal valid CIC proof of theorem id_prop : ∀ (P : Prop) (p : P), P := fun (P : Prop) (p : P) => p
# Strings: 0:"id_prop", 1:"P", 2:"p"
strings = ["id_prop", "P", "p"]
# Levels: 0:Zero
levels = [(0,)]
# Exprs:
#   0: Sort(0) [Prop]
#   1: BVar(0) [p]
#   2: BVar(1) [P]
#   3: Forall(name="p", bi=0, dom=BVar(0) [P at depth 1], body=BVar(1) [P at depth 2]) -> wait: under P, dom=BVar(0), body=BVar(1)
#   4: Forall(name="P", bi=0, dom=Sort(0), body=3)
#   5: Lam(name="p", bi=0, dom=BVar(0), body=BVar(0))
#   6: Lam(name="P", bi=0, dom=Sort(0), body=5)
# Expr tags: 0=BVar, 1=FVar, 2=Sort, 5=Lam, 6=ForallE
exprs = [
    (2, 0),          # 0: Sort(0) [Prop]
    (0, 0),          # 1: BVar(0)
    (0, 1),          # 2: BVar(1)
    (6, 2, 0, 1, 2), # 3: ForallE("p", 0, BVar(0), BVar(1))
    (6, 1, 0, 0, 3), # 4: ForallE("P", 0, Sort(0), expr3)
    (5, 2, 0, 1, 1), # 5: Lam("p", 0, BVar(0), BVar(0))
    (5, 1, 0, 0, 5), # 6: Lam("P", 0, Sort(0), expr5)
]
# Merkle hash matching lemmyc/evidence.lemmy ev_dag_stmt_hash
h_lvl0 = hashlib.sha256(b"LML0").digest()
h_e0 = hashlib.sha256(b"LME2" + h_lvl0).digest()
h_e1 = hashlib.sha256(b"LME0" + u32(0)).digest()
h_e2 = hashlib.sha256(b"LME0" + u32(1)).digest()
h_e3 = hashlib.sha256(b"LME6" + h_e1 + h_e2).digest()
h_e4 = hashlib.sha256(b"LME6" + h_e0 + h_e3).digest()
stmt_hash = hashlib.sha256(b"LMSTMTv1" + u32(0) + h_e4).digest()

out = bytearray(b"LMEV\x01\x01\x00\x00")
out += u32(len(strings))
for s in strings: out += bstr(s)
out += u32(len(levels))
for lv in levels: out += u8(lv[0])
out += u32(len(exprs))
for ex in exprs:
    out += u8(ex[0])
    if ex[0] in (0, 2):
        out += u32(ex[1])
    else:
        out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
# 1 Theorem decl: kind=2, name=0, n_lps=0, type_id=4, val_id=6
out += u32(1)
out += u8(2) + u32(0) + u32(0) + u32(4) + u32(6)
# Target: name=0, stmt_id=4, stmt_hash
out += u32(0) + u32(4) + stmt_hash
open(sys.argv[1], "wb").write(out)

bad = bytearray(out)
bad[-1] ^= 0x01
open(sys.argv[2], "wb").write(bad)

fuzz = b"LMEV" + struct.pack("<BBH", 1, 2, 0) + (b"\x11" * 32) + (b"\x22" * 32) + struct.pack("<QQQ", 12345, 100, 100)
open(sys.argv[3], "wb").write(fuzz)
PY

"$LEMMYK2" --proved-only "$TMPDIR/proved.lmev" | grep -q "proved "
"$LEMMYK3" --proved-only "$TMPDIR/proved.lmev" | grep -q "proved "
if "$LEMMYK2" --proved-only "$TMPDIR/tampered.lmev" >/dev/null 2>&1; then
  echo "FAIL: lemmyk2 accepted tampered CIC artifact" >&2; exit 1
fi
"$LEMMYK2" "$TMPDIR/fuzz.lmev" | grep -q "fuzzed "
if "$LEMMYK2" --proved-only "$TMPDIR/fuzz.lmev" >/dev/null 2>&1; then
  echo "FAIL: lemmyk2 --proved-only accepted fuzz artifact" >&2; exit 1
fi

cat > "$TMPDIR/proofs.lemmy" <<'EOF'
theorem add_ok() : 2 + 3 == 5 by { auto }
theorem int_tr(a : Int, b : Int, c : Int) : a ≤ b → b ≤ c → a ≤ c by {
  intro h1 h2
  calc {
    a ≤ b by exact h1
    _ ≤ c by exact h2
  }
}
theorem bv_dm(a : Bool, b : Bool) : ¬(a ∧ b) ↔ (¬a ∨ ¬b) by bv_decide
EOF
OUT_PF="$("$LEMMYC2" --check-demands --verify-evidence "$TMPDIR/proofs.lemmy")"
echo "$OUT_PF" | grep -q "evidence verified: 3 artifacts ok"
echo "$OUT_PF" | grep -q "proved=3"

cat > "$TMPDIR/bad_thm.lemmy" <<'EOF'
theorem boom() : 0 == 1 by { auto }
EOF
if "$LEMMYC2" --check-demands --verify-evidence "$TMPDIR/bad_thm.lemmy" >/dev/null 2>&1; then
  echo "FAIL: lemmyc2 accepted false theorem" >&2; exit 1
fi

echo "[3/9] Native Stage-5 lemmyi3 execution + cross-check with lemmy0-tables + lemmyc3 checking all 8 lemmyi/*.demand..."
OUT_I3="$("$LEMMYI3")"
echo "$OUT_I3" | grep -q "LEMMYI_LAYOUT_OK"
echo "$OUT_I3" | grep -q "LEMMYI_OPS_FP_OK"
echo "$OUT_I3" | grep -q "LEMMYI_RC11_OK"
echo "$OUT_I3" | grep -q "LEMMYI_GRAMMAR_OK"
echo "$OUT_I3" | grep -q "LEMMYI_STORE_OK"
echo "$OUT_I3" | grep -q "ALL_LEMMYI_CHECKS_PASS"
"$LEMMY0" --check-demands --demand-file lemmyi/check/layout_ssa.demand >/dev/null
"$LEMMY0" --check-demands --demand-file lemmyi/check/ops_float.demand >/dev/null
"$LEMMY0" --check-demands --demand-file lemmyi/check/store.demand >/dev/null
"$LEMMYC3" --check-demands \
  "$ROOT/lemmyi/ast.demand" "$ROOT/lemmyi/layout.demand" "$ROOT/lemmyi/ops.demand" \
  "$ROOT/lemmyi/mem.demand" "$ROOT/lemmyi/step.demand" "$ROOT/lemmyi/grammar.demand" \
  "$ROOT/lemmyi/store.demand" "$ROOT/lemmyi/lemmyi.demand" >/dev/null

echo "[4/9] Native Stage-5 lemmyc3 across all 4 targets (x86_64, aarch64, spirv, wgsl)..."
cat > "$TMPDIR/ret42.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %r = add i32 40, 2
  ret(%r)
}
EOF
"$LEMMYC3" --target=x86_64 --trust=mebro --standalone "$TMPDIR/ret42.lemmy" -o "$TMPDIR/ret42.o"
readelf -h "$TMPDIR/ret42.o" | grep -q "Advanced Micro Devices X86-64"
"$LD" -static "$TMPDIR/ret42.o" -o "$TMPDIR/ret42"
set +e
"$TMPDIR/ret42"
RC_42=$?
set -e
if [ "$RC_42" -ne 42 ]; then echo "FAIL: x86_64 ret42 exit=$RC_42" >&2; exit 1; fi

cat > "$TMPDIR/hl_app.lemmy" <<'EOF'
def sum_map(n : Nat) → Nat {
  var m = Map.empty[Nat, Nat]
  for i in 0 .. n {
    m = Map.insert(m, i, i * 2)
  }
  var acc : Nat = 0
  for i in 0 .. n {
    match Map.lookup(m, i) {
      some(v) ⇒ { acc = acc + v }
      none    ⇒ { }
    }
  }
  acc
}
shell @main(args : List[String]) → Int / { Alloc } {
  let tag = if args.length > 1 then args[1] else "none"
  if sum_map(50) == 2450 {
    Fs.print("STAGE5_OK:" ++ tag ++ "\n")
    return 0
  }
  return 1
}
EOF
"$LEMMYC3" --target=x86_64 --trust=mebro --standalone --opt=O1 "$TMPDIR/hl_app.lemmy" -o "$TMPDIR/hl_app.o"
"$LD" -static "$TMPDIR/hl_app.o" -o "$TMPDIR/hl_app"
OUT_HL="$("$TMPDIR/hl_app" knot)"
if [ "$OUT_HL" != "STAGE5_OK:knot" ]; then echo "FAIL: hl_app x86_64 output=[$OUT_HL]" >&2; exit 1; fi

"$LEMMYC3" --target=aarch64 --trust=mebro --standalone --opt=O1 "$TMPDIR/hl_app.lemmy" -o "$TMPDIR/hl_app_a64.o"
readelf -h "$TMPDIR/hl_app_a64.o" | grep -q "AArch64"
LLD_BIN=""
for cand in ld.lld-21 ld.lld; do
  if command -v "$cand" >/dev/null 2>&1; then LLD_BIN="$cand"; break; fi
done
if [ -n "$LLD_BIN" ] && command -v qemu-aarch64 >/dev/null 2>&1; then
  "$LLD_BIN" -static "$TMPDIR/hl_app_a64.o" -o "$TMPDIR/hl_app_a64"
  OUT_A64="$(qemu-aarch64 "$TMPDIR/hl_app_a64" knot)"
  if [ "$OUT_A64" != "STAGE5_OK:knot" ]; then echo "FAIL: qemu-aarch64 output=[$OUT_A64]" >&2; exit 1; fi
fi

cat > "$TMPDIR/gpu.lemmy" <<'EOF'
export "main" fn @main(%gid : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %gid, 1
  ret(%r)
}
EOF
"$LEMMYC3" --target=spirv --trust=mebro "$TMPDIR/gpu.lemmy" -o "$TMPDIR/gpu.spv"
python3 - "$TMPDIR/gpu.spv" <<'PY'
import struct, sys
data = open(sys.argv[1], "rb").read()
assert len(data) >= 20 and len(data) % 4 == 0
magic, ver, _, bound, schema = struct.unpack_from("<5I", data, 0)
assert magic == 0x07230203 and ver >= 0x00010300 and bound > 1 and schema == 0
words = struct.unpack(f"<{len(data)//4}I", data)
i = 5
ops = set()
while i < len(words):
    wc = words[i] >> 16
    ops.add(words[i] & 0xFFFF)
    assert wc >= 1 and i + wc <= len(words)
    i += wc
for req in (17, 14, 15, 16, 54):
    assert req in ops, f"missing SPIR-V op {req}"
PY
"$LEMMYC3" --target=wgsl --trust=mebro "$TMPDIR/gpu.lemmy" -o "$TMPDIR/gpu.wgsl"
grep -q "@compute" "$TMPDIR/gpu.wgsl"
grep -q "fn main" "$TMPDIR/gpu.wgsl"

echo "[5/9] Stage-5 lemmyc3 --emit-core (low-level zero-runtime & high-level) validated by lemmy0-tables..."
"$LEMMYC3" --emit-core --trust=mebro "$TMPDIR/ret42.lemmy" -o "$TMPDIR/ret42.core"
if grep -q "@rt\." "$TMPDIR/ret42.core"; then echo "FAIL: @rt.* bloat in pure fn module" >&2; exit 1; fi
"$LEMMY0" "$TMPDIR/ret42.core"
"$LEMMYC3" --emit-core --trust=mebro "$TMPDIR/hl_app.lemmy" -o "$TMPDIR/hl_app.core"
"$LEMMY0" "$TMPDIR/hl_app.core"

echo "[6/9] Stage-5 lemmyc3 DAG include, cycle rejection, and --audit-tcb..."
cat > "$TMPDIR/inc_b.lemmy" <<'EOF'
fn @add_two(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %x, 2
  ret(%r)
}
EOF
cat > "$TMPDIR/inc_a.lemmy" <<'EOF'
include "inc_b.lemmy"
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %r = call @add_two(40)
  ret(%r)
}
EOF
"$LEMMYC3" --target=x86_64 --trust=mebro --standalone "$TMPDIR/inc_a.lemmy" -o "$TMPDIR/inc_a.o"
"$LD" -static "$TMPDIR/inc_a.o" -o "$TMPDIR/inc_a"
set +e
"$TMPDIR/inc_a"
RC_INC=$?
set -e
if [ "$RC_INC" -ne 42 ]; then echo "FAIL: DAG include exit=$RC_INC" >&2; exit 1; fi
"$LEMMYC3" --audit-tcb "$TMPDIR/inc_a.lemmy" | grep -q "TCB Audit Manifest"

cat > "$TMPDIR/cyc_a.lemmy" <<'EOF'
include "cyc_b.lemmy"
EOF
cat > "$TMPDIR/cyc_b.lemmy" <<'EOF'
include "cyc_a.lemmy"
EOF
if "$LEMMYC3" --target=x86_64 "$TMPDIR/cyc_a.lemmy" -o "$TMPDIR/cyc.o" >/dev/null 2>&1; then
  echo "FAIL: lemmyc3 accepted include cycle" >&2; exit 1
fi
test ! -e "$TMPDIR/cyc.o"

echo "[7/9] Stage-5 lemmyc3 user-defined form expansion (outside Bootstrap-Lemmy)..."
cat > "$TMPDIR/uform.lemmy" <<'EOF'
form id_e (x : Expr) : Elab Expr := x
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %r = add i32 (id_e 40), 2
  ret(%r)
}
EOF
"$LEMMYC3" --target=x86_64 --trust=mebro --standalone "$TMPDIR/uform.lemmy" -o "$TMPDIR/uform.o"
"$LD" -static "$TMPDIR/uform.o" -o "$TMPDIR/uform"
set +e
"$TMPDIR/uform"
RC_UF=$?
set -e
if [ "$RC_UF" -ne 42 ]; then echo "FAIL: user form binary exit=$RC_UF" >&2; exit 1; fi

echo "[8/9] Stage-5 lemmyc3 in-language lower (SpirV shader embedded in native x86_64 binary)..."
cat > "$TMPDIR/lower_spv.lemmy" <<'EOF'
fn @k_inc(%x : i32) → (i32) {
entry:
  %r = add i32 %x, 1
  ret(%r)
}
global @shader_spv : ByteSlice const =
  lower @k_inc
    handle Gpu.Workgroup by @workgroup(64, 1, 1)
    to SpirV { int64 := false, float64 := false, opt := .O1, trust := .mebro }
export "main" fn @main() → (i32) {
entry:
  %p = addr @shader_spv
  %bp = load ptr, %p
  %magic = load i32, %bp
  %lp = fieldptr { ptr, iptr }, %p, 1
  %len = load iptr, %lp
  %ok_len = icmp ugt iptr %len, 20
  %ok_mag = icmp eq i32 %magic, 119734787
  %ok = and i1 %ok_len, %ok_mag
  %res = select i1 %ok, i32 42, 1
  ret(%res)
}
EOF
"$LEMMYC3" --target=x86_64 --trust=mebro --standalone --allow-unchecked-core "$TMPDIR/lower_spv.lemmy" -o "$TMPDIR/lower_spv.o"
"$LD" -static "$TMPDIR/lower_spv.o" -o "$TMPDIR/lower_spv"
set +e
"$TMPDIR/lower_spv"
RC_LW=$?
set -e
if [ "$RC_LW" -ne 42 ]; then echo "FAIL: in-language lower binary exit=$RC_LW" >&2; exit 1; fi

echo "[9/9] Stage-5 lemmyc3 meets safe, --trust/--facts gates, and --deny=sorry..."
cat > "$TMPDIR/safe_prog.lemmy" <<'EOF'
demand fn @ok_add(%a : i32, %b : i32) → ret(%r : i32) / {}
  meets safe
fn @ok_add(%a : i32, %b : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %a, %b
  ret(%r)
}
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %r = call @ok_add(40, 2)
  ret(%r)
}
EOF
"$LEMMYC3" --check-demands --verify-evidence --trust=verified --facts=proved "$TMPDIR/safe_prog.lemmy" >/dev/null
# Proved -O0 pipeline: pure Core-SSA x86_64 -O0 succeeds under --trust=verified --facts=proved,
# links standalone, and exits 42; unproved O1 / non-x86_64 targets must still fail closed (rc=10).
"$LEMMYC3" --target=x86_64 --opt=O0 --standalone --trust=verified --facts=proved "$TMPDIR/safe_prog.lemmy" -o "$TMPDIR/safe_prog.o"
"$LD" -static "$TMPDIR/safe_prog.o" -o "$TMPDIR/safe_prog.bin"
set +e
"$TMPDIR/safe_prog.bin"
RC_SAFE=$?
set -e
if [ "$RC_SAFE" -ne 42 ]; then echo "FAIL: --trust=verified --opt=O0 binary exit=$RC_SAFE" >&2; exit 1; fi
if "$LEMMYC3" --target=x86_64 --opt=O1 --standalone --trust=verified --facts=proved "$TMPDIR/safe_prog.lemmy" -o "$TMPDIR/safe_prog_o1.o" >/dev/null 2>&1; then
  echo "FAIL: --trust=verified unexpectedly accepted unproved O1 emit_x86_64" >&2; exit 1
fi
test ! -e "$TMPDIR/safe_prog_o1.o"
if "$LEMMYC3" --target=aarch64 --opt=O0 --standalone --trust=verified --facts=proved "$TMPDIR/safe_prog.lemmy" -o "$TMPDIR/safe_prog_a64.o" >/dev/null 2>&1; then
  echo "FAIL: --trust=verified unexpectedly accepted unproved emit_aarch64" >&2; exit 1
fi
test ! -e "$TMPDIR/safe_prog_a64.o"

if "$LEMMYC3" --target=x86_64 --trust=mebro "$TMPDIR/safe_prog.lemmy" -o "$TMPDIR/safe_bad1.o" >/dev/null 2>&1; then
  echo "FAIL: meets safe accepted under --trust=mebro" >&2; exit 1
fi
test ! -e "$TMPDIR/safe_bad1.o"

if "$LEMMYC3" --target=x86_64 --facts=any "$TMPDIR/safe_prog.lemmy" -o "$TMPDIR/safe_bad2.o" >/dev/null 2>&1; then
  echo "FAIL: meets safe accepted under --facts=any" >&2; exit 1
fi
test ! -e "$TMPDIR/safe_bad2.o"

cat > "$TMPDIR/sorry.lemmy" <<'EOF'
theorem bad() : 0 == 1 by { sorry("reject") }
EOF
if "$LEMMYC3" --deny=sorry "$TMPDIR/sorry.lemmy" -o "$TMPDIR/sorry.o" >/dev/null 2>&1; then
  echo "FAIL: --deny=sorry accepted sorry proof" >&2; exit 1
fi
test ! -e "$TMPDIR/sorry.o"

echo "Stage 4->5 forced-knot verification checks passed."
