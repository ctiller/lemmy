#!/bin/sh
# End-to-end Stage-3 verification for build/lemmyk1 and build/lemmyc1.
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
LEMMYK1="${LEMMYK1:-$ROOT/build/lemmyk1}"
LEMMYC1="${LEMMYC1:-$ROOT/build/lemmyc1}"
LEMMY0="${LEMMY0:-$ROOT/build/lemmy0-tables}"
CC="${CC:-cc}"

if [ ! -x "$LEMMYK1" ] || [ ! -x "$LEMMYC1" ] || [ ! -x "$LEMMY0" ]; then
  echo "FAIL: missing Stage-3 binaries ($LEMMYK1, $LEMMYC1, $LEMMY0)" >&2
  exit 1
fi

TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmy-stage3.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT

echo "[1/8] Stage-3 lemmyk1: LMEV v1 Fuzz acceptance, --proved-only rejection, and tamper rejection..."
python3 - "$TMPDIR/fuzz.lmev" "$TMPDIR/bad.lmev" <<'PY'
import struct, sys
# Valid 96-byte LMEV v1 Fuzz record (kind=2, flags=0, stmt_hash, gen_hash, seed, samples, draws)
fuzz = b"LMEV" + struct.pack("<BBH", 1, 2, 0) + (b"\x11" * 32) + (b"\x22" * 32) + struct.pack("<QQQ", 12345, 100, 100)
assert len(fuzz) == 96
with open(sys.argv[1], "wb") as f:
    f.write(fuzz)
# Tampered magic
with open(sys.argv[2], "wb") as f:
    f.write(b"BAD!" + fuzz[4:])
PY

OUT_K="$("$LEMMYK1" "$TMPDIR/fuzz.lmev")"
case "$OUT_K" in
  *fuzzed*1111111111111111*) ;;
  *) echo "FAIL: unexpected lemmyk1 output: $OUT_K" >&2; exit 1 ;;
esac

if "$LEMMYK1" --proved-only "$TMPDIR/fuzz.lmev" >/dev/null 2>&1; then
  echo "FAIL: lemmyk1 --proved-only accepted fuzz artifact" >&2
  exit 1
fi

if "$LEMMYK1" "$TMPDIR/bad.lmev" >/dev/null 2>&1; then
  echo "FAIL: lemmyk1 accepted tampered artifact" >&2
  exit 1
fi

echo "[2/8] Stage-3 lemmyc1: direct x86_64 standalone ELF64 compile + ld + execute (zero C99)..."
cat > "$TMPDIR/ret42.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %r = add i32 40, 2
  ret(%r)
}
EOF
"$LEMMYC1" --target=x86_64 --trust=mebro --standalone "$TMPDIR/ret42.lemmy" -o "$TMPDIR/ret42.o"
readelf -h "$TMPDIR/ret42.o" | grep -q "Advanced Micro Devices X86-64"
ld "$TMPDIR/ret42.o" -o "$TMPDIR/ret42"
set +e
"$TMPDIR/ret42"
RC_42=$?
set -e
if [ "$RC_42" -ne 42 ]; then
  echo "FAIL: standalone x86_64 ret42 exited $RC_42 (expected 42)" >&2
  exit 1
fi

echo "[3/8] Stage-3 lemmyc1: --emit-core validated by lemmy0-tables..."
"$LEMMYC1" --emit-core --trust=mebro "$TMPDIR/ret42.lemmy" -o "$TMPDIR/ret42.core"
"$LEMMY0" "$TMPDIR/ret42.core"

echo "[4/8] Stage-3 lemmyc1: AArch64 ELF64 target..."
"$LEMMYC1" --target=aarch64 --trust=mebro "$TMPDIR/ret42.lemmy" -o "$TMPDIR/ret42_a64.o"
readelf -h "$TMPDIR/ret42_a64.o" | grep -q "AArch64"

echo "[5/8] Stage-3 lemmyc1: SPIR-V 1.3 and WGSL GPU targets..."
cat > "$TMPDIR/gpu.lemmy" <<'EOF'
export "main" fn @main(%gid : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %gid, 1
  ret(%r)
}
EOF
"$LEMMYC1" --target=spirv --trust=mebro "$TMPDIR/gpu.lemmy" -o "$TMPDIR/gpu.spv"
python3 - "$TMPDIR/gpu.spv" <<'PY'
import struct, sys
data = open(sys.argv[1], "rb").read()
assert len(data) >= 20 and len(data) % 4 == 0, f"bad spv length {len(data)}"
magic, ver, _, bound, schema = struct.unpack_from("<5I", data, 0)
assert magic == 0x07230203 and ver >= 0x00010300 and bound > 1 and schema == 0
PY
"$LEMMYC1" --target=wgsl --trust=mebro "$TMPDIR/gpu.lemmy" -o "$TMPDIR/gpu.wgsl"
grep -q "@compute" "$TMPDIR/gpu.wgsl"
grep -q "fn main" "$TMPDIR/gpu.wgsl"

echo "[6/8] Stage-3 lemmyc1: DAG include + native x86_64 execution + --audit-tcb..."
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
"$LEMMYC1" --target=x86_64 --trust=mebro --standalone "$TMPDIR/inc_a.lemmy" -o "$TMPDIR/inc_a.o"
ld "$TMPDIR/inc_a.o" -o "$TMPDIR/inc_a"
set +e
"$TMPDIR/inc_a"
RC_INC=$?
set -e
if [ "$RC_INC" -ne 42 ]; then
  echo "FAIL: DAG include x86_64 exited $RC_INC (expected 42)" >&2
  exit 1
fi
"$LEMMYC1" --audit-tcb "$TMPDIR/inc_a.lemmy" | grep -q "TCB Audit Manifest"

echo "[7/8] Stage-3 lemmyc1: --check-demands --verify-evidence (prover + embedded lemmyk)..."
cat > "$TMPDIR/thm.lemmy" <<'EOF'
theorem add_ok() : 2 + 3 == 5 by { auto }
EOF
OUT_THM="$("$LEMMYC1" --check-demands --verify-evidence "$TMPDIR/thm.lemmy")"
echo "$OUT_THM" | grep -q "evidence verified: 1 artifacts ok"
echo "$OUT_THM" | grep -q "proved=1"

echo "[8/8] Stage-3 lemmyc1: --deny sorry rejection and zero partial output on failure..."
cat > "$TMPDIR/sorry.lemmy" <<'EOF'
theorem bad() : 0 == 1 by { sorry("reject") }
EOF
if "$LEMMYC1" --deny sorry "$TMPDIR/sorry.lemmy" -o "$TMPDIR/should_not_exist.o" >/dev/null 2>&1; then
  echo "FAIL: lemmyc1 --deny sorry accepted sorry proof" >&2
  exit 1
fi
if [ -e "$TMPDIR/should_not_exist.o" ]; then
  echo "FAIL: partial output file created on failure" >&2
  exit 1
fi

echo "Stage-3 verification checks passed."
