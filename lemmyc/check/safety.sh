#!/bin/sh
# Adversarial memory-safety and default kernel-verification regression suite
# for `lemmyc` and `lemmyk`.
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
cd "$ROOT"

LEMMYC="${LEMMYC_BIN:-$ROOT/build/lemmyc2}"
LEMMYK="${LEMMYK_BIN:-$ROOT/build/lemmyk2}"
if [ -z "${LD:-}" ]; then
  if command -v ld.lld >/dev/null 2>&1; then
    LD="ld.lld"
  else
    LD="ld"
  fi
fi

case "$LEMMYC" in /*) ;; *) LEMMYC="$ROOT/$LEMMYC" ;; esac
case "$LEMMYK" in /*) ;; *) LEMMYK="$ROOT/$LEMMYK" ;; esac

[ -x "$LEMMYC" ] || { echo "FAIL: missing executable $LEMMYC" >&2; exit 1; }
[ -x "$LEMMYK" ] || { echo "FAIL: missing executable $LEMMYK" >&2; exit 1; }

TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmyc-safety-check.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT HUP INT TERM

PASS_NEG=0
PASS_POS=0

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# Assert rejection (rc 6, 7, or 8) and ZERO .o output on both default and --jobs=1 invocations.
expect_reject() {
  label="$1"
  fname="$2"
  f="$TMPDIR/$fname"
  cat > "$f"
  for mode in "default" "j1"; do
    out_o="$TMPDIR/${fname}.${mode}.o"
    rm -f "$out_o"
    set +e
    if [ "$mode" = "default" ]; then
      msg="$("$LEMMYC" --target=x86_64 "$f" -o "$out_o" 2>&1)"
      rc=$?
    else
      msg="$("$LEMMYC" --target=x86_64 --jobs=1 "$f" -o "$out_o" 2>&1)"
      rc=$?
    fi
    set -e
    if [ "$rc" -eq 0 ]; then
      fail "[$label/$mode] unexpectedly accepted (rc=0): $msg"
    fi
    if [ "$rc" -ne 6 ] && [ "$rc" -ne 7 ] && [ "$rc" -ne 8 ]; then
      fail "[$label/$mode] expected rc 6/7/8, got rc=$rc: $msg"
    fi
    if [ -e "$out_o" ]; then
      fail "[$label/$mode] emitted output object $out_o despite rc=$rc"
    fi
  done
  PASS_NEG=$((PASS_NEG + 1))
}

expect_reject_emit_core() {
  label="$1"
  fname="$2"
  f="$TMPDIR/$fname"
  cat > "$f"
  out_c="$TMPDIR/${fname}.out.core"
  rm -f "$out_c"
  set +e
  msg="$("$LEMMYC" --emit-core "$f" -o "$out_c" 2>&1)"
  rc=$?
  set -e
  if [ "$rc" -ne 6 ] && [ "$rc" -ne 7 ] && [ "$rc" -ne 8 ]; then
    fail "[$label/emit-core] expected rc 6/7/8, got rc=$rc: $msg"
  fi
  if [ -e "$out_c" ]; then
    fail "[$label/emit-core] emitted $out_c despite rc=$rc"
  fi
  PASS_NEG=$((PASS_NEG + 1))
}

expect_accept() {
  label="$1"
  fname="$2"
  f="$TMPDIR/$fname"
  cat > "$f"
  out_o="$TMPDIR/${fname}.o"
  rm -f "$out_o"
  msg="$("$LEMMYC" --target=x86_64 --trust=mebro "$f" -o "$out_o" 2>&1)" \
    || fail "[$label] rejected valid program: $msg"
  [ -s "$out_o" ] || fail "[$label] did not produce non-empty $out_o"
  PASS_POS=$((PASS_POS + 1))
}

echo "[1/4] Running adversarial negative memory-safety tests..."

# 1-4: atomic.* with ⚠️ bypass
expect_reject "atomic.store warn no using" "neg01_atomic_store_warn.lemmy" <<'EOF'
fn @f(%p : ptr) → ret() / {} {
entry:
  atomic.store relaxed i32 1, %p ⚠️
  ret()
}
EOF

expect_reject "atomic.load warn no using" "neg02_atomic_load_warn.lemmy" <<'EOF'
fn @f(%p : ptr) → ret(%x : i32) / {} {
entry:
  %x = atomic.load relaxed i32, %p ⚠️
  ret(%x)
}
EOF

expect_reject "atomic.rmw warn no using" "neg03_atomic_rmw_warn.lemmy" <<'EOF'
fn @f(%p : ptr) → ret(%x : i32) / {} {
entry:
  %x = atomic.rmw relaxed xchg i32, %p, 1 ⚠️
  ret(%x)
}
EOF

expect_reject "atomic.cmpxchg warn no using" "neg04_atomic_cas_warn.lemmy" <<'EOF'
fn @f(%p : ptr) → ret(%x : i32, %ok : i1) / {} {
entry:
  %x, %ok = atomic.cmpxchg relaxed relaxed i32, %p, 0, 1 ⚠️
  ret(%x, %ok)
}
EOF

expect_reject "atomic.store warn with valid token" "neg05_atomic_store_warn_tok.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%c : AtomicSlot %p i32) → ret() lin (%o : AtomicSlot %p i32) / {} {
entry:
  atomic.store relaxed i32 1, %p using %c as %o ⚠️
  ret() lin (%o)
}
EOF

expect_reject "atomic.store non-ssa using" "neg06_atomic_store_bogus.lemmy" <<'EOF'
fn @f(%p : ptr) → ret() / {} {
entry:
  atomic.store relaxed i32 1, %p using bogus
  ret()
}
EOF

# 7-14: load/store with ⚠️, wrong token, bogus non-% token, read-only token, duplicate token
expect_reject "load no using warn" "neg07_load_no_using_warn.lemmy" <<'EOF'
fn @f(%p : ptr) → ret(%x : i32) / {} {
entry:
  %x = load i32, %p ⚠️
  ret(%x)
}
EOF

expect_reject "load using wrong ptr warn" "neg08_load_wrong_warn.lemmy" <<'EOF'
fn @f(%p : ptr, %q : ptr) lin (%r : %q ↦ i32 5) → ret(%x : i32) lin (%o : %q ↦ i32 5) / {} {
entry:
  %x = load i32, %p using %r ⚠️
  ret(%x) lin (%r)
}
EOF

expect_reject "load using bogus warn" "neg09_load_bogus_warn.lemmy" <<'EOF'
fn @f(%p : ptr) → ret(%x : i32) / {} {
entry:
  %x = load i32, %p using bogus ⚠️
  ret(%x)
}
EOF

expect_reject "load using bogus no warn" "neg10_load_bogus.lemmy" <<'EOF'
fn @f(%p : ptr) → ret(%x : i32) / {} {
entry:
  %x = load i32, %p using bogus
  ret(%x)
}
EOF

expect_reject "load using emp warn" "neg11_load_emp_warn.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%r : emp) → ret(%x : i32) / {} {
entry:
  %x = load i32, %p using %r ⚠️
  ret(%x)
}
EOF

expect_reject "load using two wrong tokens warn" "neg12_load_two_wrong_warn.lemmy" <<'EOF'
fn @f(%p : ptr, %q1 : ptr, %q2 : ptr) lin (%r1 : %q1 ↦ i32 1, %r2 : %q2 ↦ i32 2) → ret(%x : i32) lin (%o1 : %q1 ↦ i32 1, %o2 : %q2 ↦ i32 2) / {} {
entry:
  %x = load i32, %p using %r1, %r2 ⚠️
  ret(%x) lin (%r1, %r2)
}
EOF

expect_reject "store using bogus warn" "neg13_store_bogus_warn.lemmy" <<'EOF'
fn @f(%p : ptr) → ret() / {} {
entry:
  store i32 0, %p using bogus ⚠️
  ret()
}
EOF

expect_reject "store using wrong ptr warn" "neg14_store_wrong_warn.lemmy" <<'EOF'
fn @f(%p : ptr, %q : ptr) lin (%r : %q ↦ i32 5) → ret() lin (%o : %p ↦ i32 0) / {} {
entry:
  store i32 0, %p using %r as %o ⚠️
  ret() lin (%o)
}
EOF

expect_reject "store using lin borrow warn" "neg15_store_ro_warn.lemmy" <<'EOF'
fn @f(%p : ptr) lin borrow (%ro : %p ↦ i32 5) → ret() / {} {
entry:
  store i32 0, %p using %ro ⚠️
  ret()
}
EOF

expect_reject "store using fractional share" "neg16_store_frac.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%r : %p ↦{1/2} i32 5) → ret() lin (%o : %p ↦ i32 0) / {} {
entry:
  store i32 0, %p using %r as %o
  ret() lin (%o)
}
EOF

expect_reject "load warn-fuzz" "neg17_load_warn_fuzz.lemmy" <<'EOF'
fn @f(%p : ptr, %q : ptr) lin (%r : %q ↦ i32 5) → ret(%x : i32) lin (%o : %q ↦ i32 5) / {} {
entry:
  %x = load i32, %p using %r ⚠️🎲
  ret(%x) lin (%r)
}
EOF

expect_reject "load duplicate using token" "neg18_load_dup_using.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%r : %p ↦ i32 5) → ret(%x : i32) lin (%o : %p ↦ i32 5) / {} {
entry:
  %x = load i32, %p using %r, %r
  ret(%x) lin (%r)
}
EOF

# 19-22: raw .core input, included .core, and in-.lemmy is_core bypass
expect_reject "raw .core file" "neg19_raw_core.core" <<'EOF'
fn @f(%p : ptr) → (i32) {
entry:
  %x = load i32, %p
  ret(%x)
}
EOF

expect_reject "raw core syntax in .lemmy" "neg20_raw_core_lemmy.lemmy" <<'EOF'
fn @f(%p : ptr) → (i32) {
entry:
  %x = load i32, %p
  ret(%x)
}
EOF

cat > "$TMPDIR/inc_evil.core" <<'EOF'
fn @evil_inc(%p : ptr) → (i32) {
entry:
  %x = load i32, %p
  ret(%x)
}
EOF
expect_reject "include raw .core from .lemmy" "neg21_inc_core.lemmy" <<'EOF'
include "inc_evil.core"
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(0)
}
EOF

expect_reject "raw core extern call in .lemmy" "neg22_core_extern.lemmy" <<'EOF'
extern "exit" fn @my_exit(%c : i32) → ()
fn @pwn() → () {
entry:
  call @my_exit(1)
  ret()
}
EOF

expect_reject "bridge raw core kernel" "neg23_bridge_core.lemmy" <<'EOF'
fn @k(%p : ptr, %n : iptr) → (i32) {
entry:
  %x = load i32, %p
  ret(%x)
}
def f(s : String) → Int {
  String.withRawBytes(s, @k)
}
EOF

# 24-27: load.mask/store.mask/scatter/memcpy/memset/load.io/store.io
expect_reject "store.mask using bogus" "neg24_store_mask.lemmy" <<'EOF'
fn @f(%p : ptr, %m : vec[4, i1], %v : vec[4, i32]) → ret() / {} {
entry:
  store.mask vec[4, i32] %v, %p, %m using bogus
  ret()
}
EOF

expect_reject "scatter using bogus" "neg25_scatter.lemmy" <<'EOF'
fn @f(%p : vec[4, ptr], %m : vec[4, i1], %v : vec[4, i32]) → ret() / {} {
entry:
  scatter vec[4, i32] %v, %p, %m using bogus
  ret()
}
EOF

expect_reject "memcpy no using" "neg26_memcpy.lemmy" <<'EOF'
fn @f(%d : ptr, %s : ptr, %n : iptr) → ret() / {} {
entry:
  memcpy %d, %s, %n
  ret()
}
EOF

expect_reject "memset no using" "neg27_memset.lemmy" <<'EOF'
fn @f(%d : ptr, %b : i8, %n : iptr) → ret() / {} {
entry:
  memset %d, %b, %n
  ret()
}
EOF

expect_reject "load.io wrong mmio_reg ptr" "neg28_load_io_wrong.lemmy" <<'EOF'
fn @f(%p : ptr, %q : ptr) lin (%m : mmio_reg %q i32) → ret(%x : i32) lin (%o : mmio_reg %q i32) / {} {
entry:
  %x = load.io i32, %p using %m
  ret(%x) lin (%m)
}
EOF

expect_reject "load.io no using with unrelated mmio_reg" "neg29_load_io_nous.lemmy" <<'EOF'
fn @f(%p : ptr, %q : ptr) lin (%m : mmio_reg %q i32) → ret(%x : i32) lin (%o : mmio_reg %q i32) / {} {
entry:
  %x = load.io i32, %p
  ret(%x) lin (%m)
}
EOF

expect_reject "store.io wrong mmio_reg type" "neg30_store_io_type.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%m : mmio_reg %p i8) → ret() lin (%o : mmio_reg %p i8) / {} {
entry:
  store.io i64 42, %p using %m
  ret() lin (%m)
}
EOF

# 31-35: pack/unpack/open/FrameSlot/inttoptr
expect_reject "pack forging points-to" "neg31_pack_forge.lemmy" <<'EOF'
fn @f(%p : ptr) → ret(%x : i32) lin (%o : %p ↦ i32 0) / {} {
entry:
  pack () as %forged : (%p ↦ i32 0)
  %x = load i32, %p using %forged
  ret(%x) lin (%forged)
}
EOF

expect_reject "unpack non-ssa drops resource" "neg32_unpack_drop.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%r : ∃ (v : Nat), %p ↦ i32 v) → ret() / {} {
entry:
  unpack %r as (v, x)
  ret()
}
EOF

expect_reject "open close wrong resource" "neg33_open_close_swap.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%i : inv N (%p ↦ i32 0), %e : emp) → ret() lin (%o : %p ↦ i32 0) / {} mask ⊤ {
entry:
  open %i as %r {
    atomic.fence seq_cst
  } close %e
  ret() lin (%r)
}
EOF

expect_reject "alloca FrameSlot escape via ret" "neg34_frameslot_ret.lemmy" <<'EOF'
fn @f() → ret(%p : ptr) lin (%o : FrameSlot %frame %p i32 4) / {} {
entry:
  %p = alloca i32 as %s
  ret(%p) lin (%s)
}
EOF

expect_reject "alloca uninit read" "neg35_alloca_uninit.lemmy" <<'EOF'
fn @f() → ret(%x : i32) / {} {
entry:
  %p = alloca i32 as %s
  %x = load i32, %p using %s
  ret(%x)
}
EOF

expect_reject "alloca double use" "neg36_alloca_double.lemmy" <<'EOF'
fn @f() → ret() / {} {
entry:
  %p = alloca i32 as %s
  store i32 1, %p using %s as %s1
  store i32 2, %p using %s as %s2
  ret()
}
EOF

expect_reject "misaligned load" "neg37_misaligned_load.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%r : %p ↦ i32 5) → ret(%x : i32) lin (%o : %p ↦ i32 5) / {} {
entry:
  %x = load i32, %p, align 16 using %r
  ret(%x) lin (%r)
}
EOF

expect_reject "inttoptr load bogus warn" "neg38_inttoptr_load.lemmy" <<'EOF'
fn @f() → ret(%x : i32) / {} {
entry:
  %p = inttoptr i64 4096 to ptr
  %x = load i32, %p using bogus ⚠️
  ret(%x)
}
EOF

# 39-48: arithmetic/shift/div/call/call.ind/assert/unreachable/def-ssa
expect_reject "udiv by zero" "neg39_udiv_zero.lemmy" <<'EOF'
fn @f(%a : i32, %b : i32) → ret(%q : i32) / {} {
entry:
  %q = udiv i32 %a, %b
  ret(%q)
}
EOF

expect_reject "sdiv INT_MIN / -1" "neg40_sdiv_min.lemmy" <<'EOF'
fn @f(%a : i32, %b : i32) → ret(%q : i32) / {}
  requires s32(%b) ≠ 0
{
entry:
  %q = sdiv i32 %a, %b
  ret(%q)
}
EOF

expect_reject "sdiv warn (unguarded INT_MIN/-1)" "neg41_sdiv_warn.lemmy" <<'EOF'
fn @f(%a : i32, %b : i32) → ret(%q : i32) / {} {
entry:
  %q = sdiv i32 %a, %b ⚠️
  ret(%q)
}
EOF

expect_reject "shl >= bitwidth" "neg42_shl_oob.lemmy" <<'EOF'
fn @f(%a : i32, %s : i32) → ret(%r : i32) / {} {
entry:
  %r = shl i32 %a, %s
  ret(%r)
}
EOF

expect_reject "add.nuw warn (unguarded)" "neg43_add_nuw_warn.lemmy" <<'EOF'
fn @f(%a : i32, %b : i32) → ret(%r : i32) / {} {
entry:
  %r = add.nuw i32 %a, %b ⚠️
  ret(%r)
}
EOF

expect_reject "sub.nsw warn (unguarded)" "neg44_sub_nsw_warn.lemmy" <<'EOF'
fn @f(%a : i32, %b : i32) → ret(%r : i32) / {} {
entry:
  %r = sub.nsw i32 %a, %b ⚠️
  ret(%r)
}
EOF

expect_reject "mul.nuw warn (unguarded)" "neg45_mul_nuw_warn.lemmy" <<'EOF'
fn @f(%a : i32, %b : i32) → ret(%r : i32) / {} {
entry:
  %r = mul.nuw i32 %a, %b ⚠️
  ret(%r)
}
EOF

expect_reject "call lin warn bypass" "neg46_call_lin_warn.lemmy" <<'EOF'
fn @g(%p : ptr) lin (%r : %p ↦ i32 5) → ret() lin (%o : %p ↦ i32 5) / {} {
entry:
  ret() lin (%r)
}
fn @f(%p : ptr, %q : ptr) lin (%r : %q ↦ i32 0) → ret() lin (%o : %p ↦ i32 5) / {} {
entry:
  call @g(%p) lin (%r) as %o ⚠️
  ret() lin (%o)
}
EOF

expect_reject "call requires warn bypass" "neg47_call_req_warn.lemmy" <<'EOF'
fn @g(%x : i32) → ret(%r : i32) / {}
  requires u(%x) > 10
{
entry:
  ret(%x)
}
fn @f(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @g(%x) ⚠️
  ret(%r)
}
EOF

expect_reject "call.ind untyped ptr" "neg48_call_ind.lemmy" <<'EOF'
fn @f(%fp : ptr, %x : i32) → ret(%r : i32) / {} {
entry:
  %r = call.ind (i32) → (i32) %fp(%x)
  ret(%r)
}
EOF

expect_reject "call.ind untyped ptr warn" "neg49_call_ind_warn.lemmy" <<'EOF'
fn @f(%fp : ptr, %x : i32) → ret(%r : i32) / {} {
entry:
  %r = call.ind (i32) → (i32) %fp(%x) ⚠️
  ret(%r)
}
EOF

expect_reject "assert ghost var warn" "neg50_assert_ghost_warn.lemmy" <<'EOF'
fn @f() ghost (g : Nat) → ret() / {} {
entry:
  assert g == 0 ⚠️
  ret()
}
EOF

expect_reject "assert quantifier warn" "neg51_assert_quant_warn.lemmy" <<'EOF'
fn @f() → ret() / {} {
entry:
  assert (∀ (x : Nat), x == x) ⚠️
  ret()
}
EOF

expect_reject "unreachable without contradiction" "neg52_unreachable.lemmy" <<'EOF'
fn @f() → ret(%x : i32) ghost (%h : 1 == 2) / {} {
entry:
  unreachable
}
EOF

expect_reject "raw SSA load inside def" "neg53_def_ssa_load.lemmy" <<'EOF'
def f(x : Int) → Int {
  %p = inttoptr i64 x to ptr
  %v = load i32, %p
  x
}
EOF

expect_reject "bitcast f32->i32 warn" "neg54_bitcast_warn.lemmy" <<'EOF'
fn @f(%x : f32) → ret(%y : i32) / {} {
entry:
  %y = bitcast f32 %x to i32 ⚠️
  ret(%y)
}
EOF

expect_reject "shell aliased mut index" "neg55_mut_alias.lemmy" <<'EOF'
shell @swap(mut a : Int, mut b : Int) → Unit / {} { return }
shell @f(mut xs : List[Int]) → Unit / { Alloc } {
  @swap(mut xs[0], mut xs[0])
}
EOF

expect_reject_emit_core "raw .core via --emit-core" "neg56_core_emit.core" <<'EOF'
fn @f(%p : ptr) → (i32) {
entry:
  %x = load i32, %p
  ret(%x)
}
EOF

echo "  PASS: $PASS_NEG adversarial negative tests rejected (rc 6/7/8, zero output on default and --jobs=1)"

echo "[2/4] Verifying default kernel verification catches bad CIC proof on compile (-o and --emit-core)..."

cat > "$TMPDIR/bad_cic_def.lemmy" <<'EOF'
enum Color { Red, Blue }
def flip(c : Color) → Color {
  match c {
    Color.Red  ⇒ Color.Blue
    Color.Blue ⇒ Color.Red
  }
}
theorem bogus_thm() : 0 == 1 by { auto }
EOF
for mode in "obj" "core"; do
  rm -f "$TMPDIR/bad_cic.$mode"
  set +e
  if [ "$mode" = "obj" ]; then
    "$LEMMYC" --target=x86_64 "$TMPDIR/bad_cic_def.lemmy" -o "$TMPDIR/bad_cic.obj" >/dev/null 2>&1
  else
    "$LEMMYC" --emit-core "$TMPDIR/bad_cic_def.lemmy" -o "$TMPDIR/bad_cic.core" >/dev/null 2>&1
  fi
  rc=$?
  set -e
  [ "$rc" -eq 8 ] || fail "bad_cic/$mode expected rc=8, got rc=$rc"
  [ ! -e "$TMPDIR/bad_cic.$mode" ] || fail "bad_cic/$mode emitted output"
done

echo "  PASS: default compile enforces prover + lemmyk verification"

echo "[3/4] Running multi-file parallel rejection test..."

for i in 1 2 3 4; do
  {
    for j in 1 2 3 4 5 6 7 8 9 10; do
      printf 'def par_helper_%s_%s(x : Nat) → Nat {\n' "$i" "$j"
      printf '  ; %01800d\n' 0
      printf '  x + %s\n}\n' "$((i * 10 + j))"
    done
  } > "$TMPDIR/par_h${i}.lemmy"
done
cat > "$TMPDIR/par_bad.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"

fn @bad_par(%p : ptr) → ret() / {} {
entry:
  atomic.store relaxed i32 1, %p ⚠️
  ret()
}
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(0)
}
EOF
rm -f "$TMPDIR/par_bad.o"
set +e
par_msg="$("$LEMMYC" --target=x86_64 "$TMPDIR/par_bad.lemmy" -o "$TMPDIR/par_bad.o" 2>&1)"
par_rc=$?
set -e
[ "$par_rc" -eq 6 ] || [ "$par_rc" -eq 7 ] || [ "$par_rc" -eq 8 ] \
  || fail "parallel multi-file bad program expected rc 6/7/8, got rc=$par_rc: $par_msg"
[ ! -e "$TMPDIR/par_bad.o" ] || fail "parallel multi-file bad program emitted .o"

echo "  PASS: parallel multi-file mode rejects unsafe program (rc=$par_rc, zero .o)"

echo "[4/4] Running positive tests for valid proved memory-safe programs..."

expect_accept "valid load/store/shift" "pos01_rw.lemmy" <<'EOF'
fn @rw(%p : ptr, %v : i32)
  lin (%r : %p ↦ i32 0)
  → ret(%x : i32) lin (%o : %p ↦ i32 0) / {}
{
entry:
  %x = load i32, %p using %r
  store i32 0, %p using %r as %o
  ret(%x) lin (%o)
}
EOF

expect_accept "valid atomic.store with AtomicSlot" "pos02_atomic.lemmy" <<'EOF'
fn @init_lock(%p : ptr)
  lin (%cell : AtomicSlot %p i32)
  → ret() lin (%out : (∃ (v : View, h : List[AtomicEntry[BitVec[32]]]), (%p ↦ₐ{v} i32 h) ∗ AcqReceipt v)) / {}
{
entry:
  atomic.store relaxed i32 0, %p using %cell as (%at, %acq)
  shift %at, %acq ⇒ %out by frame
  ret() lin (%out)
}
EOF

expect_accept "valid load.io with matching mmio_reg" "pos03_mmio.lemmy" <<'EOF'
fn @rd_reg(%p : ptr)
  lin (%m : mmio_reg %p i32)
  → ret(%x : i32) lin (%o : mmio_reg %p i32) / {}
{
entry:
  %x = load.io i32, %p using %m
  ret(%x) lin (%m)
}
EOF

expect_accept "valid udiv with guarded warn" "pos04_udiv_warn.lemmy" <<'EOF'
fn @div_u(%a : i32, %b : i32) → ret(%q : i32) / {} {
entry:
  %q = udiv i32 %a, %b ⚠️
  ret(%q)
}
EOF

expect_accept "valid proved theorem + safe fn" "pos05_thm.lemmy" <<'EOF'
theorem add_comm_nat() : 2 + 3 == 3 + 2 by { auto }
fn @ok_add(%a : i32, %b : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %a, %b
  ret(%r)
}
EOF

# Explicit opt-in for raw .core requires --allow-unchecked-core (--trust=mebro alone must still reject!)
"$LEMMYC" --target=x86_64 --trust=mebro --allow-unchecked-core "$TMPDIR/neg19_raw_core.core" -o "$TMPDIR/pos_core1.o" \
  || fail "--trust=mebro --allow-unchecked-core rejected valid raw .core"
[ -s "$TMPDIR/pos_core1.o" ] || fail "--allow-unchecked-core missing output"
if "$LEMMYC" --target=x86_64 --trust=mebro "$TMPDIR/neg19_raw_core.core" -o "$TMPDIR/pos_core2.o" >/dev/null 2>&1; then
  fail "--trust=mebro alone unexpectedly accepted unchecked raw .core"
fi
[ ! -e "$TMPDIR/pos_core2.o" ] || fail "--trust=mebro emitted output for raw .core"
# --trust=verified must honestly reject unproved backend/pass (rc=10) and emit zero output
set +e
v_msg="$("$LEMMYC" --target=x86_64 --opt=O0 --trust=verified "$TMPDIR/pos05_thm.lemmy" -o "$TMPDIR/unproved_x86.o" 2>&1)"
v_rc=$?
set -e
[ "$v_rc" -eq 10 ] || fail "--trust=verified --opt=O0 expected rc=10 for unproved emit_x86_64, got rc=$v_rc: $v_msg"
[ ! -e "$TMPDIR/unproved_x86.o" ] || fail "--trust=verified emitted output for unproved backend"
# --trust=mebro must still run lemmyk kernel verification on user proofs when emitting
set +e
m_msg="$("$LEMMYC" --target=x86_64 --trust=mebro "$TMPDIR/bad_cic_def.lemmy" -o "$TMPDIR/bad_cic_mebro.o" 2>&1)"
m_rc=$?
set -e
[ "$m_rc" -eq 8 ] || fail "--trust=mebro bad_cic expected rc=8, got rc=$m_rc: $m_msg"
[ ! -e "$TMPDIR/bad_cic_mebro.o" ] || fail "--trust=mebro emitted output for bad_cic"
PASS_POS=$((PASS_POS + 1))

echo "  PASS: $PASS_POS positive tests accepted"
echo "ALL_SAFETY_CHECKS_PASSED (neg=$PASS_NEG pos=$PASS_POS)"
