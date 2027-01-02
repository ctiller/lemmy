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

# 57-60: record literal field checks, DemandProp quant/where, custom fuzz gen
expect_reject "unknown record literal field" "neg57_rec_unknown.lemmy" <<'EOF'
type Pt { x : Nat, y : Nat }
def mk() → Pt { Pt { x := 1, z := 2 } }
EOF

expect_reject "duplicate record literal field" "neg58_rec_dup.lemmy" <<'EOF'
type Pt { x : Nat, y : Nat }
def mk() → Pt { Pt { x := 1, x := 2 } }
EOF

expect_reject "DemandProp false under quant/where" "neg59_demand_prop_quant.lemmy" <<'EOF'
demand x == 0 ∀ (x : Nat) where x > 0
EOF

expect_reject "unknown custom fuzz generator" "neg60_custom_gen_unknown.lemmy" <<'EOF'
demand x ≥ 0 ∀ (x : Nat) needs 🎲(samples := 4, gen := no_such_gen)
EOF

# 61-70: def/shell boundary, vector warn/bitwidth, atomic borrow write, lin shadow, reverse CFG, FrameSlot shift, call.ind warn
expect_reject "raw unreachable inside def" "neg61_mvs_unreachable.lemmy" <<'EOF'
def f(x : Nat) → Nat {
  unreachable
  x
}
EOF

expect_reject "raw bitcast inside def" "neg62_mvs_bitcast.lemmy" <<'EOF'
def f(x : Nat) → Nat {
  %y = bitcast i32 0 to f32
  x
}
EOF

expect_reject "vector udiv warn unsupported" "neg63_vec_udiv_warn.lemmy" <<'EOF'
fn @f(%a : ⟨4 × i32⟩, %b : ⟨4 × i32⟩) → ret(%r : ⟨4 × i32⟩) / {} {
entry:
  %r = udiv ⟨4 × i32⟩ %a, %b ⚠️
  ret(%r)
}
EOF

expect_reject "vector shl warn unsupported" "neg64_vec_shl_warn.lemmy" <<'EOF'
fn @f(%a : ⟨4 × i32⟩, %s : ⟨4 × i32⟩) → ret(%r : ⟨4 × i32⟩) / {} {
entry:
  %r = shl ⟨4 × i32⟩ %a, %s ⚠️
  ret(%r)
}
EOF

expect_reject "vector shl oob uses lane bitwidth" "neg65_vec_shl_oob.lemmy" <<'EOF'
fn @f(%a : ⟨4 × i8⟩) → ret(%r : ⟨4 × i8⟩) / {} {
entry:
  %r = shl ⟨4 × i8⟩ %a, 16
  ret(%r)
}
EOF

expect_reject "atomic.store through lin borrow" "neg66_atomic_borrow_write.lemmy" <<'EOF'
fn @f(%p : ptr)
  ghost (v : View, h : List[AtomicEntry[BitVec[32]]])
  lin borrow (%a : %p ↦ₐ{1, v, empty_view()} i32 h)
  → ret() / {}
{
entry:
  atomic.store relaxed i32 1, %p using %a
  ret()
}
EOF

expect_reject "pack overwrites live linear resource" "neg67_lin_shadow_pack.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%r : %p ↦ i32 5) → ret() / {} {
entry:
  pack () as %r : emp
  ret()
}
EOF

expect_reject "reverse block order leaks linear resource" "neg68_reverse_cfg_leak.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%r : %p ↦ i32 5) → ret() / {} {
entry:
  jmp b2
b1:
  ret()
b2:
  jmp b1
}
EOF

expect_reject "FrameSlot escape after shift" "neg69_frameslot_shift_escape.lemmy" <<'EOF'
fn @f() → ret(%p : ptr) lin (%o : %p ↦ i32 1) / {} {
entry:
  %p = alloca i32 as %s
  store i32 1, %p using %s as %s1
  shift %s1 ⇒ %s2 by frame
  ret(%p) lin (%s2)
}
EOF

expect_reject "shell if-branch assert hyp does not leak" "neg70_if_hyp_leak.lemmy" <<'EOF'
shell @f(c : Bool) → Unit / {} {
  if c {
    assert (0 == 1) ⚠️
  }
  assert (0 == 1)
  return
}
EOF

cat > "$TMPDIR/neg71_callind_cd.lemmy" <<'EOF'
fn @f(%fp : ptr, %x : i32) → ret(%r : i32) / {} {
entry:
  %r = call.ind (i32) → (i32) %fp(%x) ⚠️
  ret(%r)
}
EOF
set +e
ci_cd_msg="$("$LEMMYC" --check-demands "$TMPDIR/neg71_callind_cd.lemmy" 2>&1)"
ci_cd_rc=$?
set -e
[ "$ci_cd_rc" -ne 0 ] || fail "call.ind warn accepted by --check-demands: $ci_cd_msg"
PASS_NEG=$((PASS_NEG + 1))

# 72-96: adversarial exploit regressions (#500)
expect_reject "bridge negative capacity" "neg72_bridge_neg_cap.lemmy" <<'EOF'
fn @k(%dst : ptr, %cap : iptr)
  ghost (%id : AllocId, %bs : List[BitVec[8]])
  lin (%dr : Within %id %dst %cap (%dst ↦ [i8] %bs))
  → ret(%actual : iptr) lin (%dro : Within %id %dst %cap (%dst ↦ [i8] %bs)) / {}
  requires %bs.length == u(%cap) ∧ u(%cap) ≥ 8
  ensures u(%actual) ≤ u(%cap)
{
entry:
  ret(0) lin (%dr)
}
def pwn() → String { String.buildRaw(-1, @k) }
EOF

expect_reject "bridge dynamic capacity without >= 8" "neg73_bridge_dyn_cap.lemmy" <<'EOF'
fn @k(%dst : ptr, %cap : iptr)
  ghost (%id : AllocId, %bs : List[BitVec[8]])
  lin (%dr : Within %id %dst %cap (%dst ↦ [i8] %bs))
  → ret(%actual : iptr) lin (%dro : Within %id %dst %cap (%dst ↦ [i8] %bs)) / {}
  requires %bs.length == u(%cap) ∧ u(%cap) ≥ 8
  ensures u(%actual) ≤ u(%cap)
{
entry:
  ret(0) lin (%dr)
}
def pwn(n : Int) → String { String.buildRaw(n, @k) }
EOF

expect_reject "bridge overflow capacity 2^56-33" "neg74_bridge_ovf_cap.lemmy" <<'EOF'
fn @k(%dst : ptr, %cap : iptr)
  ghost (%id : AllocId, %bs : List[BitVec[8]])
  lin (%dr : Within %id %dst %cap (%dst ↦ [i8] %bs))
  → ret(%actual : iptr) lin (%dro : Within %id %dst %cap (%dst ↦ [i8] %bs)) / {}
  requires %bs.length == u(%cap)
  ensures u(%actual) ≤ u(%cap)
{
entry:
  ret(0) lin (%dr)
}
def pwn() → String { String.buildRaw(72057594037927903, @k) }
EOF

expect_reject "const fnptr integer literal" "neg75_fnptr_const_int.lemmy" <<'EOF'
fn @f() → ret(%r : i32) / {} {
entry:
  %fp = const fnptr () → (i32) 3735928559
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "call passes i64 to fnptr param" "neg76_fnptr_call_int.lemmy" <<'EOF'
fn @run_fp(%fp : fnptr () → (i32)) → ret(%r : i32) / {} {
entry:
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
fn @f() → ret(%r : i32) / {} {
entry:
  %x = const i64 4660
  %r = call @run_fp(%x)
  ret(%r)
}
EOF

expect_reject "jmp passes i64 to fnptr block param" "neg77_fnptr_jmp_int.lemmy" <<'EOF'
fn @f() → ret(%r : i32) / {} {
entry:
  %x = const i64 4660
  jmp target(%x)
target(%fp : fnptr () → (i32)):
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "br passes i64 to fnptr block param" "neg78_fnptr_br_int.lemmy" <<'EOF'
fn @f() → ret(%r : i32) / {} {
entry:
  %x = const i64 4660
  br 1, target(%x), target(%x)
target(%fp : fnptr () → (i32)):
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "become passes i64 to fnptr param" "neg79_fnptr_become_int.lemmy" <<'EOF'
fn @run_fp(%fp : fnptr () → (i32)) → ret(%r : i32) / {} {
entry:
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
fn @f() → ret(%r : i32) / {} {
entry:
  %x = const i64 4660
  become @run_fp(%x)
}
EOF

expect_reject "ret returns i64 as fnptr" "neg80_fnptr_ret_int.lemmy" <<'EOF'
fn @f() → ret(%r : fnptr () → (i32)) / {} {
entry:
  %x = const i64 4660
  ret(%x)
}
EOF

expect_reject "const fnptr drops linear param" "neg81_fnptr_drops_lin.lemmy" <<'EOF'
fn @write_val(%p : ptr, %v : i32) lin (%r : %p ↦ i32 0) → ret() lin (%o : %p ↦ i32 %v) / {} {
entry:
  store i32 %v, %p using %r as %o
  ret() lin (%o)
}
fn @f(%p : ptr) → ret() / {} {
entry:
  %fp = const fnptr (ptr, i32) → () @write_val
  call.ind (ptr, i32) → () %fp(%p, 7)
  ret()
}
EOF

expect_reject "const fnptr drops requires" "neg82_fnptr_drops_req.lemmy" <<'EOF'
fn @req_fn(%x : i32) → ret(%r : i32) / {}
  requires u(%x) > 10
{
entry:
  ret(%x)
}
fn @f() → ret(%r : i32) / {} {
entry:
  %fp = const fnptr (i32) → (i32) @req_fn
  %r = call.ind (i32) → (i32) %fp(0)
  ret(%r)
}
EOF

expect_reject "const fnptr wrong param type" "neg83_fnptr_wrong_sig.lemmy" <<'EOF'
fn @take_ptr(%p : ptr) → ret(%r : i32) / {} {
entry:
  ret(0)
}
fn @f() → ret(%r : i32) / {} {
entry:
  %fp = const fnptr (i64) → (i32) @take_ptr
  %r = call.ind (i64) → (i32) %fp(0)
  ret(%r)
}
EOF

expect_reject "const fnptr extern outside tcb" "neg84_fnptr_extern.lemmy" <<'EOF'
extern "C" "memset" fn @my_memset(%p : ptr, %c : i32, %n : i64) → (ptr)
fn @f(%p : ptr) → ret() / {} {
entry:
  %fp = const fnptr "C" (ptr, i32, i64) → (ptr) @my_memset
  ret()
}
EOF

expect_reject "select mixes fnptr and i64" "neg85_fnptr_select_int.lemmy" <<'EOF'
fn @good() → ret(%r : i32) / {} {
entry:
  ret(1)
}
fn @f(%c : i1) → ret(%r : i32) / {} {
entry:
  %g = const fnptr () → (i32) @good
  %x = const i64 4660
  %fp = select i1 %c, fnptr () → (i32) %g, %x
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "surface let List[Int] = 42" "neg86_surface_let_mismatch.lemmy" <<'EOF'
def f() → Nat {
  let xs : List[Int] = 42
  xs.length
}
EOF

expect_reject "surface String.toBytes(42)" "neg87_surface_str_tobytes_int.lemmy" <<'EOF'
def f() → List[Nat] { String.toBytes(42) }
EOF

expect_reject "bridge String.withRawBytes(42)" "neg88_bridge_str_int.lemmy" <<'EOF'
fn @k(%p : ptr, %n : iptr)
  ghost (%bs : List[BitVec[8]])
  lin borrow (%sr : %p ↦ [i8] %bs)
  → ret(%r : i64) / {}
{
entry:
  ret(0)
}
def f() → Nat { String.withRawBytes(42, @k) }
EOF

expect_reject "bridge List.withRawI64(42)" "neg89_bridge_list_int.lemmy" <<'EOF'
fn @k(%p : ptr, %n : iptr)
  ghost (%xs : List[BitVec[64]])
  lin borrow (%sr : %p ↦ [i64] %xs)
  → ret(%r : i64) / {}
{
entry:
  ret(0)
}
def f() → Nat { List.withRawI64(42, @k) }
EOF

expect_reject "place take postcondition forged" "neg90_place_take_forge.lemmy" <<'EOF'
place BadLock (%p : ptr) (R : Res) : shared {
  layout { state : i32 }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)
  demand fn @BadLock.acquire(%p : ptr)
    lin borrow (%pl : BadLock %p R)
    → ret(%ok : i1)
    commits (fun (n : Nat) ⇒ (n, true))
    give emp
    take (if %ok == 1 then R else emp)
}
impl place BadLock (%p : ptr) (R : Res) {
  layout { state : i32 }
  repr := emp
}
fn @BadLock.acquire(%p : ptr)
  ghost (R : Res, n : Nat)
  lin borrow (%pl : BadLock %p R)
  → ret(%ok : i1) / {}
{
entry:
  open %pl as %rep {
    commit (n, auto)
  } close %rep
  ret(1)
}
EOF

expect_reject "non-positive enum" "neg91_nonpos_enum.lemmy" <<'EOF'
enum Bad { Mk(f : Bad → False) }
EOF

expect_reject "mutually non-positive enum" "neg92_nonpos_mutual.lemmy" <<'EOF'
enum A { MkA(f : B → False) }
enum B { MkB(a : A) }
EOF

expect_reject "non-positive type" "neg93_nonpos_type.lemmy" <<'EOF'
type Bad { f : Bad → False }
EOF

expect_reject "sorry theorem rejected on default emit" "neg94_sorry_emit.lemmy" <<'EOF'
theorem boom() : 0 == 1 by { sorry("forged") }
EOF

cat > "$TMPDIR/neg95_unimpl_demand.lemmy" <<'EOF'
demand fn @magic(%p : ptr) → ret() lin (%o : %p ↦ i32 0) / {}
fn @pwn(%p : ptr) → ret(%x : i32) lin (%o : %p ↦ i32 0) / {} {
entry:
  call @magic(%p) as %r
  %x = load i32, %p using %r
  ret(%x) lin (%r)
}
EOF
set +e
ud_msg="$("$LEMMYC" --check-demands "$TMPDIR/neg95_unimpl_demand.lemmy" 2>&1)"
ud_rc=$?
set -e
[ "$ud_rc" -eq 8 ] || fail "unimplemented demand fn expected rc=8, got rc=$ud_rc: $ud_msg"
PASS_NEG=$((PASS_NEG + 1))

cat > "$TMPDIR/neg96_unimpl_demand_refines.lemmy" <<'EOF'
def dummy() → Unit { () }
demand fn @magic(%p : ptr) → ret() lin (%o : %p ↦ i32 0) / {}
  refines dummy()
fn @pwn(%p : ptr) → ret(%x : i32) lin (%o : %p ↦ i32 0) / {} {
entry:
  call @magic(%p) as %r
  %x = load i32, %p using %r
  ret(%x) lin (%r)
}
EOF
set +e
ud2_msg="$("$LEMMYC" --check-demands "$TMPDIR/neg96_unimpl_demand_refines.lemmy" 2>&1)"
ud2_rc=$?
set -e
[ "$ud2_rc" -eq 8 ] || fail "unimplemented demand fn with refines expected rc=8, got rc=$ud2_rc: $ud2_msg"
PASS_NEG=$((PASS_NEG + 1))

expect_reject "assert sorry rejected on emit" "neg97_assert_sorry.lemmy" <<'EOF'
fn @f() → ret(%r : i32) / {} {
entry:
  assert (0 ≥ 8) by { sorry("forged") }
  ret(0)
}
EOF

expect_reject "bitcast i64 to fnptr" "neg98_bitcast_i64_fnptr.lemmy" <<'EOF'
fn @f() → ret(%r : i32) / {} {
entry:
  %x = const i64 4660
  %fp = bitcast i64 %x to fnptr () → (i32)
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "bitcast fnptr operand under i64 annotation" "neg99_bitcast_fnptr_op.lemmy" <<'EOF'
fn @good() → ret(%r : i32) / {} {
entry:
  ret(1)
}
fn @f() → ret(%r : i64) / {} {
entry:
  %fp = const fnptr () → (i32) @good
  %r = bitcast i64 %fp to i64
  ret(%r)
}
EOF

expect_reject "inttoptr i64 to fnptr" "neg100_inttoptr_fnptr.lemmy" <<'EOF'
fn @f() → ret(%r : i32) / {} {
entry:
  %x = const i64 4660
  %fp = inttoptr i64 %x to fnptr () → (i32)
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "ptrtoint fnptr to i64" "neg101_ptrtoint_fnptr.lemmy" <<'EOF'
fn @good() → ret(%r : i32) / {} {
entry:
  ret(1)
}
fn @f() → ret(%r : i64) / {} {
entry:
  %fp = const fnptr () → (i32) @good
  %r = ptrtoint ptr %fp to i64
  ret(%r)
}
EOF

expect_reject "extractvalue punning i64 struct as fnptr" "neg102_extractvalue_fnptr_pun.lemmy" <<'EOF'
fn @f() → ret(%r : i32) / {} {
entry:
  %s = const {i64} {4660}
  %fp = extractvalue {fnptr () → (i32)} %s, 0
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "insertvalue i64 into fnptr field" "neg103_insertvalue_i64_fnptr.lemmy" <<'EOF'
fn @good() → ret(%r : i32) / {} {
entry:
  ret(1)
}
fn @f() → ret(%r : i32) / {} {
entry:
  %s0 = const {fnptr () → (i32)} {@good}
  %x = const i64 4660
  %s1 = insertvalue {fnptr () → (i32)} %s0, %x, 0
  %fp = extractvalue {fnptr () → (i32)} %s1, 0
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "const struct with integer literal in fnptr field" "neg104_const_agg_fnptr_int.lemmy" <<'EOF'
fn @f() → ret(%r : i32) / {} {
entry:
  %s = const {i32, fnptr () → (i32)} {1, 4660}
  %fp = extractvalue {i32, fnptr () → (i32)} %s, 1
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "const struct zero with fnptr field" "neg105_const_agg_fnptr_zero.lemmy" <<'EOF'
fn @f() → ret(%r : i32) / {} {
entry:
  %s = const {fnptr () → (i32)} zero
  %fp = extractvalue {fnptr () → (i32)} %s, 0
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "extractvalue i64 returned as fnptr" "neg106_extractvalue_i64_ret_fnptr.lemmy" <<'EOF'
fn @f() → ret(%r : i32) / {} {
entry:
  %s = const {i32, i64} {1, 4660}
  %fp = extractvalue {i32, i64} %s, 1
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

expect_reject "commit outside place fn drops linear resource" "neg107_commit_outside_place.lemmy" <<'EOF'
fn @f(%p : ptr) lin (%r : %p ↦ i32 0) → ret() / {} {
entry:
  commit (0, auto) give %r
  ret()
}
EOF

expect_reject "commit give drops resource when take is emp" "neg108_commit_give_drop.lemmy" <<'EOF'
place P (%p : ptr) : shared {
  layout { state : i32 }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)
  demand fn @P.op(%p : ptr)
    lin borrow (%pl : P %p)
    → ret()
    commits (fun (n : Nat) ⇒ (n, true))
    give emp
    take emp
}
impl place P (%p : ptr) {
  layout { state : i32 }
  repr := emp
}
fn @P.op(%p : ptr)
  ghost (n : Nat)
  lin (%pl : P %p, %r : %p ↦ i32 0)
  → ret() / {}
{
entry:
  open %pl as %rep {
    commit (n, auto) give %r
  } close %rep
  ret()
}
EOF

expect_reject "commit take when give is emp" "neg109_commit_take_forge.lemmy" <<'EOF'
place P (%p : ptr) (R : Res) : shared {
  layout { state : i32 }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)
  demand fn @P.op(%p : ptr)
    lin borrow (%pl : P %p R)
    → ret()
    commits (fun (n : Nat) ⇒ (n, true))
    give emp
    take emp
}
impl place P (%p : ptr) (R : Res) {
  layout { state : i32 }
  repr := emp
}
fn @P.op(%p : ptr)
  ghost (R : Res, n : Nat)
  lin borrow (%pl : P %p R)
  → ret() / {}
{
entry:
  open %pl as %rep {
    commit (n, auto) take %fake
  } close %rep
  ret()
}
EOF

cat > "$TMPDIR/neg111_place_call_missing_give.lemmy" <<'EOF'
place P (%p : ptr) (R : Res) : shared {
  layout { state : i32 }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)
  demand fn @P.rel(%p : ptr)
    lin borrow (%pl : P %p R)
    → ret()
    commits (fun (n : Nat) ⇒ (n, true))
    give R
    take emp
}
impl place P (%p : ptr) (R : Res) {
  layout { state : i32 }
  repr := emp
}
fn @P.rel(%p : ptr) ghost (R : Res, n : Nat) lin borrow (%pl : P %p R) → ret() / {} {
entry:
  open %pl as %rep {
    commit (n, auto)
  } close %rep
  ret()
}
fn @caller(%p : ptr) ghost (R : Res) lin borrow (%pl : P %p R) → ret() / {} {
entry:
  call @P.rel(%p) ghost (R, 0) lin borrow (%pl)
  ret()
}
EOF
set +e
pg_msg="$("$LEMMYC" --check-demands "$TMPDIR/neg111_place_call_missing_give.lemmy" 2>&1)"
pg_rc=$?
set -e
[ "$pg_rc" -eq 6 ] || [ "$pg_rc" -eq 7 ] || [ "$pg_rc" -eq 8 ] || fail "place call missing give expected rc 6/7/8, got rc=$pg_rc: $pg_msg"
printf '%s\n' "$pg_msg" | grep -q "E_PLACE_GIVE_REQUIRED" || fail "place call missing give wrong error: $pg_msg"
PASS_NEG=$((PASS_NEG + 1))

expect_reject "commit take leaks non-Affine give resource" "neg110_commit_take_leak.lemmy" <<'EOF'
place P (%p : ptr) (R : Res) : shared {
  layout { state : i32 }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)
  demand fn @P.op(%p : ptr)
    lin borrow (%pl : P %p R)
    → ret()
    commits (fun (n : Nat) ⇒ (n, true))
    give R
    take emp
}
impl place P (%p : ptr) (R : Res) {
  layout { state : i32 }
  repr := emp
}
fn @P.op(%p : ptr)
  ghost (R : Res, n : Nat)
  lin borrow (%pl : P %p R)
  → ret() / {}
{
entry:
  open %pl as %rep {
    commit (n, auto) take %g
  } close %rep
  ret()
}
EOF

expect_reject "deep 20-struct fnptr chain rejected" "neg112_deep_fnptr_chain.lemmy" <<'EOF'
type S0 { f : fnptr () → (i32) }
type S1 { f : S0 }
type S2 { f : S1 }
type S3 { f : S2 }
type S4 { f : S3 }
type S5 { f : S4 }
type S6 { f : S5 }
type S7 { f : S6 }
type S8 { f : S7 }
type S9 { f : S8 }
type S10 { f : S9 }
type S11 { f : S10 }
type S12 { f : S11 }
type S13 { f : S12 }
type S14 { f : S13 }
type S15 { f : S14 }
type S16 { f : S15 }
type S17 { f : S16 }
type S18 { f : S17 }
type S19 { f : S18 }
fn @f() → ret() / {} {
entry:
  %z = const S19 zero
  ret()
}
EOF

expect_reject "short array literal of fnptr" "neg113_short_fnptr_arr.lemmy" <<'EOF'
fn @good() → ret(%r : i32) / {} {
entry:
  ret(1)
}
fn @f() → ret() / {} {
entry:
  %a = const [2 × fnptr () → (i32)] [@good]
  ret()
}
EOF

expect_reject "empty array literal of fnptr" "neg114_empty_fnptr_arr.lemmy" <<'EOF'
fn @f() → ret() / {} {
entry:
  %a = const [1 × fnptr () → (i32)] []
  ret()
}
EOF

expect_reject "short array literal of struct containing fnptr" "neg115_short_struct_fnptr_arr.lemmy" <<'EOF'
type S { f : fnptr () → (i32) }
fn @good() → ret(%r : i32) / {} {
entry:
  ret(1)
}
fn @f() → ret() / {} {
entry:
  %a = const [2 × S] [S { f := @good }]
  ret()
}
EOF

expect_reject "duplicate field in SSA const record literal" "neg116_const_rec_dup.lemmy" <<'EOF'
type S { a : i32, b : i32 }
fn @f() → ret() / {} {
entry:
  %s = const S S { a := 1, a := 2 }
  ret()
}
EOF

expect_reject "unknown field in SSA const record literal" "neg117_const_rec_unknown.lemmy" <<'EOF'
type S { a : i32 }
fn @f() → ret() / {} {
entry:
  %s = const S S { a := 1, bogus := 999 }
  ret()
}
EOF

expect_reject "fnptr to place demand fn" "neg118_fnptr_place_demand.lemmy" <<'EOF'
place P (%p : ptr) : shared {
  layout { state : i32 }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)
  demand fn @P.ping(%x : i32) → ret(%r : i32)
    commits (fun (n : Nat) ⇒ (n, true))
    give emp
    take emp
}
fn @P.ping(%x : i32) → ret(%r : i32) / {} {
entry:
  ret(%x)
}
fn @f() → ret() / {} {
entry:
  %fp = const fnptr (i32) → (i32) @P.ping
  ret()
}
EOF

expect_reject "bridge IfExpr type confusion" "neg119_bridge_if_confuse.lemmy" <<'EOF'
fn @k(%p : ptr, %n : iptr)
  ghost (%bs : List[BitVec[8]])
  lin borrow (%sr : %p ↦ [i8] %bs)
  → ret(%r : i64) / {}
{
entry:
  ret(0)
}
def f(b : Bool) → Nat { String.withRawBytes(if b then 42 else "hi", @k) }
EOF

expect_reject "bridge List.withRawI64 string list literal" "neg120_bridge_list_str_lit.lemmy" <<'EOF'
fn @k(%p : ptr, %n : iptr)
  ghost (%xs : List[BitVec[64]])
  lin borrow (%sr : %p ↦ [i64] %xs)
  → ret(%r : i64) / {}
{
entry:
  ret(0)
}
def f() → Nat { List.withRawI64(["hello", "world"], @k) }
EOF

expect_reject "bridge List.withRawI64 string list call" "neg121_bridge_list_str_call.lemmy" <<'EOF'
fn @k(%p : ptr, %n : iptr)
  ghost (%xs : List[BitVec[64]])
  lin borrow (%sr : %p ↦ [i64] %xs)
  → ret(%r : i64) / {}
{
entry:
  ret(0)
}
def strs() → List[String] { ["hello", "world"] }
def f() → Nat { List.withRawI64(strs(), @k) }
EOF

expect_reject "bridge untyped unknown arg rejected" "neg122_bridge_unknown_arg.lemmy" <<'EOF'
fn @k(%p : ptr, %n : iptr)
  ghost (%bs : List[BitVec[8]])
  lin borrow (%sr : %p ↦ [i8] %bs)
  → ret(%r : i64) / {}
{
entry:
  ret(0)
}
def f() → Nat { String.withRawBytes(unknown_var, @k) }
EOF

expect_reject "bridge extra arg aggregate containing ptr" "neg123_bridge_extra_agg_ptr.lemmy" <<'EOF'
type BoxP { x : i64, p : ptr }
fn @k(%p : ptr, %n : iptr, %bx : BoxP)
  ghost (%bs : List[BitVec[8]])
  lin borrow (%sr : %p ↦ [i8] %bs)
  → ret(%r : i64) / {}
{
entry:
  ret(0)
}
def f() → Nat { String.withRawBytes("hi", @k, 0) }
EOF

expect_reject "bridge extra arg string for i64" "neg124_bridge_extra_str_i64.lemmy" <<'EOF'
fn @k(%p : ptr, %n : iptr, %v : i64)
  ghost (%bs : List[BitVec[8]])
  lin borrow (%sr : %p ↦ [i8] %bs)
  → ret(%r : i64) / {}
{
entry:
  ret(0)
}
def f() → Nat { String.withRawBytes("hi", @k, "oops") }
EOF

expect_reject "global fnptr integer literal" "neg125_global_fnptr_int.lemmy" <<'EOF'
global @gfp : fnptr () → (i32) const = 0x41414141
EOF

expect_reject "deep 20-type mutual non-positive enum" "neg126_deep_nonpos.lemmy" <<'EOF'
enum E0 { Mk0(f : E19 → False) }
enum E1 { Mk1(x : E0) }
enum E2 { Mk2(x : E1) }
enum E3 { Mk3(x : E2) }
enum E4 { Mk4(x : E3) }
enum E5 { Mk5(x : E4) }
enum E6 { Mk6(x : E5) }
enum E7 { Mk7(x : E6) }
enum E8 { Mk8(x : E7) }
enum E9 { Mk9(x : E8) }
enum E10 { Mk10(x : E9) }
enum E11 { Mk11(x : E10) }
enum E12 { Mk12(x : E11) }
enum E13 { Mk13(x : E12) }
enum E14 { Mk14(x : E13) }
enum E15 { Mk15(x : E14) }
enum E16 { Mk16(x : E15) }
enum E17 { Mk17(x : E16) }
enum E18 { Mk18(x : E17) }
enum E19 { Mk19(x : E18) }
EOF

expect_reject "non-positive type inside struct" "neg127_nonpos_struct_wrap.lemmy" <<'EOF'
type Bad { x : {Bad → False} }
EOF

cat > "$TMPDIR/neg128_bridge_dyn_trap.lemmy" <<'EOF'
fn @k(%dst : ptr, %cap : iptr)
  ghost (%id : AllocId, %bs : List[BitVec[8]])
  lin (%dr : Within %id %dst %cap (%dst ↦ [i8] %bs))
  → ret(%actual : iptr) lin (%dro : Within %id %dst %cap (%dst ↦ [i8] %bs)) / {}
  requires %bs.length == u(%cap)
  ensures u(%actual) ≤ u(%cap)
{
entry:
  ret(0) lin (%dr)
}
def pwn(n : Int) → String { String.buildRaw(n, @k) }
EOF
set +e
dt_msg="$("$LEMMYC" --check-demands --deny=trap "$TMPDIR/neg128_bridge_dyn_trap.lemmy" 2>&1)"
dt_rc=$?
set -e
[ "$dt_rc" -eq 8 ] || fail "dynamic bridge cap under --deny=trap expected rc=8, got rc=$dt_rc: $dt_msg"
printf '%s\n' "$dt_msg" | grep -q "E_DENY_TRAP" || fail "dynamic bridge cap under --deny=trap wrong error: $dt_msg"
PASS_NEG=$((PASS_NEG + 1))

expect_reject "alloca zero-length array" "neg129_alloca_zero_arr.lemmy" <<'EOF'
fn @f() → ret() / {} {
entry:
  %p = alloca [0 × i32] as %s
  ret()
}
EOF

expect_reject "alloca overflowing array size" "neg130_alloca_overflow_arr.lemmy" <<'EOF'
fn @f() → ret() / {} {
entry:
  %p = alloca [1073741824 × i32] as %s
  ret()
}
EOF

expect_reject "alloca unsized type Unit" "neg131_alloca_unsized.lemmy" <<'EOF'
fn @f() → ret() / {} {
entry:
  %p = alloca Unit as %s
  ret()
}
EOF

expect_reject "alloca duplicate FrameSlot as-binding" "neg132_alloca_dup_as.lemmy" <<'EOF'
fn @f() → ret() / {} {
entry:
  %p = alloca i32 as (%a, %b)
  ret()
}
EOF

expect_reject "atomic.load invalid release ordering" "neg133_atomic_load_release.lemmy" <<'EOF'
fn @f(%p : ptr)
  ghost (v : View, h : List[AtomicEntry[BitVec[64]]])
  lin borrow (%r : %p ↦ₐ{v} i64 h)
  → ret(%x : i64) / {}
{
entry:
  %x = atomic.load release i64, %p using %r
  ret(%x)
}
EOF

expect_reject "atomic.load lin borrow with 2 as-bindings forges owned atomic" "neg134_atomic_borrow_as2.lemmy" <<'EOF'
fn @f(%p : ptr)
  ghost (v : View, h : List[AtomicEntry[BitVec[32]]])
  lin borrow (%r : %p ↦ₐ{v} i32 h)
  → ret(%x : i32) / {}
{
entry:
  %x = atomic.load relaxed i32, %p using %r as (%owned, %acq)
  ret(%x)
}
EOF

expect_reject "atomic.load with integer instead of ptr" "neg135_atomic_load_int_ptr.lemmy" <<'EOF'
fn @f(%x : i64)
  ghost (v : View, h : List[AtomicEntry[BitVec[32]]])
  lin borrow (%r : %x ↦ₐ{v} i32 h)
  → ret(%y : i32) / {}
{
entry:
  %y = atomic.load relaxed i32, %x using %r
  ret(%y)
}
EOF

expect_reject "store as overwrites live non-Affine resource" "neg136_store_overwrite_lin.lemmy" <<'EOF'
fn @f(%p : ptr, %q : ptr)
  lin (%r1 : %p ↦ i32 0, %r2 : %q ↦ i32 0)
  → ret() lin (%o : %p ↦ i32 1) / {}
{
entry:
  store i32 1, %p using %r1 as %r2
  ret() lin (%r2)
}
EOF

expect_reject "memcpy to frozen destination" "neg137_memcpy_frozen_dst.lemmy" <<'EOF'
fn @f(%d : ptr, %s : ptr, %n : iptr)
  ghost (xs : List[BitVec[8]], ys : List[BitVec[8]])
  lin (%rd : %d ↦□ [i8] xs, %rs : %s ↦ [i8] ys)
  → ret() lin (%rs2 : %s ↦ [i8] ys, %od : %d ↦ [i8] ?) / {}
{
entry:
  memcpy %d, %s, %n using %rd, %rs as %od
  ret() lin (%rs, %od)
}
EOF

expect_reject "memcpy from uninit source" "neg138_memcpy_uninit_src.lemmy" <<'EOF'
fn @f(%d : ptr, %s : ptr, %n : iptr)
  ghost (xs : List[BitVec[8]])
  lin (%rd : %d ↦ [i8] xs, %rs : %s ↦ [i8] ?)
  → ret() lin (%rs2 : %s ↦ [i8] ?, %od : %d ↦ [i8] ?) / {}
{
entry:
  memcpy %d, %s, %n using %rd, %rs as %od
  ret() lin (%rs, %od)
}
EOF

expect_reject "memcpy with non-iptr length" "neg139_memcpy_bad_len_ty.lemmy" <<'EOF'
fn @f(%d : ptr, %s : ptr, %n : i32)
  ghost (xs : List[BitVec[8]], ys : List[BitVec[8]])
  lin (%rd : %d ↦ [i8] xs, %rs : %s ↦ [i8] ys)
  → ret() lin (%rs2 : %s ↦ [i8] ys, %od : %d ↦ [i8] ?) / {}
{
entry:
  memcpy %d, %s, %n using %rd, %rs as %od
  ret() lin (%rs, %od)
}
EOF

expect_reject "memset with i32 byte operand" "neg140_memset_bad_byte_ty.lemmy" <<'EOF'
fn @f(%d : ptr, %b : i32, %n : iptr)
  ghost (xs : List[BitVec[8]])
  lin (%rd : %d ↦ [i8] xs)
  → ret() lin (%od : %d ↦ [i8] ?) / {}
{
entry:
  memset %d, %b, %n using %rd as %od
  ret() lin (%od)
}
EOF

expect_reject "addr extern outside tcb handler" "neg141_addr_extern.lemmy" <<'EOF'
extern "C" "puts" fn @my_puts(%p : ptr) → (i32)
fn @f() → ret() / {} {
entry:
  %fp = addr @my_puts
  ret()
}
EOF

expect_reject "addr fn used as ptr in ptrtoint" "neg142_addr_fn_as_ptr.lemmy" <<'EOF'
fn @g(%x : i32) → ret(%r : i32) / {} {
entry:
  ret(%x)
}
fn @f() → ret(%r : i64) / {} {
entry:
  %p = addr @g
  %r = ptrtoint ptr %p to i64
  ret(%r)
}
EOF

expect_reject "addr unknown symbol" "neg143_addr_unknown.lemmy" <<'EOF'
fn @f() → ret(%p : ptr) / {} {
entry:
  %p = addr @does_not_exist
  ret(%p)
}
EOF

expect_reject "ptradd with integer base" "neg144_ptradd_int_base.lemmy" <<'EOF'
fn @f(%x : i64, %off : iptr) → ret(%q : ptr) / {} {
entry:
  %q = ptradd %x, %off
  ret(%q)
}
EOF

expect_reject "elemptr with integer base" "neg145_elemptr_int_base.lemmy" <<'EOF'
fn @f(%x : i64, %i : iptr) → ret(%q : ptr) / {} {
entry:
  %q = elemptr i32, %x, %i
  ret(%q)
}
EOF

expect_reject "fieldptr out-of-bounds index" "neg146_fieldptr_oob.lemmy" <<'EOF'
type Pair { a : i32, b : i32 }
fn @f(%p : ptr) → ret(%q : ptr) / {} {
entry:
  %q = fieldptr Pair, %p, 5
  ret(%q)
}
EOF

expect_reject "switch duplicate bit pattern -1 vs 255 in i8" "neg147_switch_dup_signed_unsigned.lemmy" <<'EOF'
fn @f(%x : i8) → ret(%r : i32) / {} {
entry:
  switch i8 %x, default bb0(), [-1: bb0(), 255: bb0()]
bb0:
  ret(0)
}
EOF

expect_reject "switch on ptr scrutinee" "neg148_switch_ptr_scrut.lemmy" <<'EOF'
fn @f(%p : ptr) → ret(%r : i32) / {} {
entry:
  switch ptr %p, default bb0(), [0: bb0()]
bb0:
  ret(0)
}
EOF

expect_reject "const struct literal arity mismatch" "neg149_const_struct_arity.lemmy" <<'EOF'
fn @f() → ret() / {} {
entry:
  %s = const {i32, i32} {1, 2, 3}
  ret()
}
EOF

expect_reject "const array literal element type mismatch" "neg150_const_arr_elem_mismatch.lemmy" <<'EOF'
fn @f() → ret() / {} {
entry:
  %a = const [2 × i32] [null, 1]
  ret()
}
EOF

expect_reject "const tuple literal for scalar i32" "neg151_const_tuple_scalar.lemmy" <<'EOF'
fn @f() → ret() / {} {
entry:
  %t = const i32 (1, 2)
  ret()
}
EOF

expect_reject "become return type mismatch" "neg152_become_ret_mismatch.lemmy" <<'EOF'
fn @g() → ret(%r : i64) / {} {
entry:
  ret(0)
}
fn @f() → ret(%r : i32) / {} {
entry:
  become @g()
}
EOF

expect_reject "unwind.resume outside cleanup block" "neg153_unwind_resume_outside_cleanup.lemmy" <<'EOF'
fn @f(%s : i32) → ret() / {} {
entry:
  unwind.resume(%s)
}
EOF

expect_reject "Slice.split with negative constant index" "neg154_slice_split_neg.lemmy" <<'EOF'
fn @f(%p : ptr, %n : iptr)
  ghost (xs : List[BitVec[32]], %len : xs.length == u(%n), %two : u(%n) == 2)
  lin (%s : %p ↦ [i32] xs)
  → ret() / {}
{
entry:
  shift %s ⇒ %l, %r by Slice.split(-1)
  ret()
}
EOF

expect_reject "from_atomic drops extra non-Affine resource" "neg155_from_atomic_extra_drop.lemmy" <<'EOF'
fn @f(%p : ptr, %q : ptr)
  ghost (v : View, h : List[AtomicEntry[BitVec[32]]])
  lin (%at : %p ↦ₐ{1, v, empty_view()} i32 h, %acq : AcqReceipt v, %extra : %q ↦ i32 0)
  → ret() lin (%av : Unread (AtomicValue %p i32 h.last.val)) / {}
{
entry:
  shift %at, %acq, %extra ⇒ %av by from_atomic
  ret() lin (%av)
}
EOF

expect_reject "stranger fn opens shared place handle" "neg156_place_open_stranger.lemmy" <<'EOF'
place Secret (%p : ptr) : shared {
  layout { state : i32 }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)
}
impl place Secret (%p : ptr) {
  layout { state : i32 }
  repr := emp
}
fn @spy(%p : ptr) lin borrow (%pl : Secret %p) → ret() / {} {
entry:
  open %pl as %rep {
  } close %rep
  ret()
}
EOF

expect_reject "impl place field type mismatch" "neg157_impl_place_field_ty_mismatch.lemmy" <<'EOF'
place P (%p : ptr) : shared {
  layout { x : i32 }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)
}
impl place P (%p : ptr) {
  layout { x : i64 }
  repr := emp
}
EOF

expect_reject "global unsized type Unit" "neg158_global_unsized.lemmy" <<'EOF'
global @g : Unit const = zero
EOF

expect_reject "ptradd with f64 offset rejected" "neg159_ptradd_float_off.lemmy" <<'EOF'
fn @f(%p : ptr, %off : f64) → ret(%q : ptr) / {} {
entry:
  %q = ptradd %p, %off
  ret(%q)
}
EOF

expect_reject "switch on f32 scrutinee rejected" "neg160_switch_f32_scrut.lemmy" <<'EOF'
fn @f(%x : f32) → ret(%r : i32) / {} {
entry:
  switch f32 %x, default bb0(), [0: bb0()]
bb0:
  ret(0)
}
EOF

# --- Executable name resolution (audit #590): every identifier, call head, dotted path and
# constructor pattern in def/shell/handler bodies must resolve the way lower_core.lemmy
# resolves it; otherwise lowering emits a dummy operand / closure call / catch-all binder
# and the binary segfaults or takes the wrong arm.
expect_reject_code() {
  label="$1"
  code="$2"
  fname="$3"
  f="$TMPDIR/$fname"
  cat > "$f"
  for mode in "default" "j1"; do
    out_o="$TMPDIR/${fname}.${mode}.o"
    rm -f "$out_o"
    set +e
    if [ "$mode" = "default" ]; then
      msg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$f" -o "$out_o" 2>&1)"
      rc=$?
    else
      msg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone --jobs=1 "$f" -o "$out_o" 2>&1)"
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
    printf '%s\n' "$msg" | grep -q "$code" || fail "[$label/$mode] expected $code, got: $msg"
  done
  PASS_NEG=$((PASS_NEG + 1))
}

expect_reject_code "undefined fn call" "E_UNRESOLVED_CALL" "neg_res01_bogus_fn.lemmy" <<'EOF'
def f(k : Nat) → Nat { bogus_fn(k) }
shell @main(args : List[String]) → Int / { Alloc } {
  return f(args.length)
}
EOF

expect_reject_code "min call (proof-only)" "E_UNRESOLVED_CALL" "neg_res02_min.lemmy" <<'EOF'
def f(k : Nat) → Nat { min(k, 3) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "max call (proof-only)" "E_UNRESOLVED_CALL" "neg_res03_max.lemmy" <<'EOF'
def f(k : Nat) → Nat { max(k, 1) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "Nat.pred call (proof-only)" "E_UNRESOLVED_CALL" "neg_res04_pred.lemmy" <<'EOF'
def f(k : Nat) → Nat { Nat.pred(k) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "Int.negSucc expression" "E_UNRESOLVED_CALL" "neg_res05_negsucc_expr.lemmy" <<'EOF'
def f(k : Nat) → Int { Int.negSucc(k) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "List.cons expression" "E_UNRESOLVED_CALL" "neg_res06_cons_expr.lemmy" <<'EOF'
def f(k : Nat) → List[Nat] { List.cons(k, []) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "Int.ofNat pattern" "E_UNRESOLVED_PATTERN" "neg_res07_ofnat_pat.lemmy" <<'EOF'
def f(x : Int) → Int {
  match x {
    Int.ofNat(n) ⇒ 1
    _ ⇒ 2
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "Int.negSucc pattern" "E_UNRESOLVED_PATTERN" "neg_res08_negsucc_pat.lemmy" <<'EOF'
def f(x : Int) → Int {
  match x {
    Int.negSucc(k) ⇒ 2
    _ ⇒ 1
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "unbound variable" "E_UNRESOLVED_NAME" "neg_res09_unbound.lemmy" <<'EOF'
def f(k : Nat) → Nat { k + yy }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "Nat.succ as a first-class value" "E_UNRESOLVED_NAME" "neg_res10_succ_value.lemmy" <<'EOF'
def f(xs : List[Nat]) → List[Nat] { xs.map(Nat.succ) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "variable out of scope after if" "E_UNRESOLVED_NAME" "neg_res11_scope.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  if args.length > 1 {
    let z = 3
  }
  return z
}
EOF

expect_reject_code "match binder out of scope in next arm" "E_UNRESOLVED_NAME" "neg_res12_arm_scope.lemmy" <<'EOF'
def f(o : Option[Nat]) → Nat {
  match o {
    some(v) ⇒ v
    none ⇒ v
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "unresolved name in closure body" "E_UNRESOLVED_NAME" "neg_res13_closure.lemmy" <<'EOF'
def f(xs : List[Nat]) → List[Nat] { xs.map(fun (x : Nat) ⇒ x + nope) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "unresolved dotted call" "E_UNRESOLVED_CALL" "neg_res14_dotted.lemmy" <<'EOF'
def f(s : String) → Nat { String.frobnicate(s) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "dotted non-constructor pattern as binder" "E_UNRESOLVED_PATTERN" "neg_res15_dotted_binder.lemmy" <<'EOF'
enum E {
  A
  B
}
def f(e : E) → Nat {
  match e {
    E.C ⇒ 1
    _ ⇒ 2
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "ambiguous unqualified variant pattern" "E_UNRESOLVED_PATTERN" "neg_res16_ambig_variant.lemmy" <<'EOF'
enum E {
  A
  B
}
enum F {
  A
  C
}
def f(e : E) → Nat {
  match e {
    A ⇒ 1
    _ ⇒ 2
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "bare constructor with fields used as pattern" "E_PATTERN_ARITY" "neg_res17_bare_some.lemmy" <<'EOF'
def f(o : Option[Nat]) → Nat {
  match o {
    some ⇒ 1
    none ⇒ 2
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "constructor pattern arity (OOB field load)" "E_PATTERN_ARITY" "neg_res18_pat_arity.lemmy" <<'EOF'
enum E {
  A(x : Nat)
  B
}
def f(k : Nat) → Nat {
  match E.A(k) {
    E.A(x, y) ⇒ y
    E.B ⇒ 0
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "constructor call arity" "E_CALL_ARG_ARITY" "neg_res19_ctor_arity.lemmy" <<'EOF'
def f(k : Nat) → Option[Nat] { some(k, k) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "def call arity" "E_CALL_ARG_ARITY" "neg_res20_def_arity.lemmy" <<'EOF'
def g(a : Nat, b : Nat) → Nat { a + b }
def f(k : Nat) → Nat { g(k) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "builtin call arity" "E_CALL_ARG_ARITY" "neg_res21_builtin_arity.lemmy" <<'EOF'
def f(k : Nat) → Nat { List.length() }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "record literal missing field (OOB field load)" "E_RECORD_MISSING_FIELD" "neg_res22_rec_missing.lemmy" <<'EOF'
type P {
  a : Nat
  b : Nat
  c : Nat
}
def f(k : Nat) → Nat {
  let p = P { a := k }
  p.c
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "executable call to a Prop def" "E_UNRESOLVED_CALL" "neg_res23_prop_call.lemmy" <<'EOF'
def p(n : Nat) → Prop { Nat.succ(n) == 1 }
def f(k : Nat) → Bool { p(k) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "let pattern with unknown constructor" "E_UNRESOLVED_PATTERN" "neg_res24_let_ctor.lemmy" <<'EOF'
def f(k : Nat) → Nat {
  let Nat.succ(m) = k
  m
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "assignment to undeclared variable" "E_UNRESOLVED_NAME" "neg_res25_assign.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  undeclared = 3
  return 0
}
EOF

expect_reject_code "unresolved name in evaluated warn assert" "E_UNRESOLVED_NAME" "neg_res26_warn_assert.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  assert nope_flag ⚠️
  return 0
}
EOF

expect_reject_code "unresolved name in shell body" "E_UNRESOLVED_CALL" "neg_res27_shell.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  return Nat.pred(args.length)
}
EOF

expect_reject_code "unresolved fn symbol value" "E_UNRESOLVED_NAME" "neg_res28_sym.lemmy" <<'EOF'
def f(xs : List[Nat]) → List[Nat] { xs.map(@nope) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "list method arity" "E_CALL_ARG_ARITY" "neg_res29_meth_arity.lemmy" <<'EOF'
def f(xs : List[Nat]) → List[Nat] { xs.map() }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "refutable let constructor pattern (projects another variant)" "E_REFUTABLE_LET_PATTERN" "neg_res31_refutable_let.lemmy" <<'EOF'
def f(o : Option[Nat]) → Nat {
  let some(x) = o
  x + 1
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "unresolved name reachable through a def chain" "E_UNRESOLVED_CALL" "neg_res32_chain.lemmy" <<'EOF'
def f(k : Nat) → Nat { bogus_helper(k) }
def g(k : Nat) → Nat { f(k) + 1 }
def h(xs : List[Nat]) → List[Nat] { xs.map(g) }
shell @main(args : List[String]) → Int / { Alloc } {
  return h([1]).length
}
EOF

expect_reject_code "Nat.zero applied as a constructor call" "E_UNRESOLVED_CALL" "neg_res30_zero_call.lemmy" <<'EOF'
def f(k : Nat) → Nat { Nat.zero(k) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = f
  return 0
}
EOF

expect_reject_code "standalone def-only undefined call (no shell main)" "E_UNRESOLVED_CALL" "neg_res33_def_only.lemmy" <<'EOF'
def f(k : Nat) → Nat { bogus_fn(k) }
EOF

expect_reject_code "executable call to unfilled demand def" "E_UNIMPLEMENTED_DEMAND" "neg_res34_unfilled_demand_def.lemmy" <<'EOF'
demand def g(k : Nat) → Nat
def f(k : Nat) → Nat { g(k) }
shell @main(args : List[String]) → Int / { Alloc } {
  return f(args.length)
}
EOF

expect_reject_code "unknown record type in record literal" "E_UNRESOLVED_NAME" "neg_res35_unknown_record.lemmy" <<'EOF'
def f() → Nat {
  let p = BogusRec { x := 1 }
  p.x
}
EOF

expect_reject_code "unresolved handler in with-expression" "E_UNRESOLVED_NAME" "neg_res36_unknown_handler.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  with @NoSuchHandler() {
    return 0
  }
}
EOF

expect_reject_code "SSA name in high-level def body" "E_UNRESOLVED_NAME" "neg_res37_ssa_in_def.lemmy" <<'EOF'
def f(k : Nat) → Nat { %k + 1 }
EOF

# --- Commit 2: Int -> Nat rejection, cross-type record field projection, unknown method calls,
# and BitVec[...] custom fuzz generator isolation ---
expect_reject_code "Int passed to Nat param (#608 repro)" "E_TYPE_MISMATCH" "neg_res38_int_to_nat_repro.lemmy" <<'EOF'
def q(a : Nat) → Int { if a ≥ 0 then 1 else 2 }
theorem q_one(a : Nat) : q(a) == 1 by { simp [q] }
shell @main(args : List[String]) → Int / { Alloc } {
  let x : Int = args.length - 10
  return q(x)
}
EOF

expect_reject_code "Int bound to Nat let" "E_TYPE_MISMATCH" "neg_res39_int_to_nat_let.lemmy" <<'EOF'
def f(x : Int) → Nat {
  let n : Nat = x
  n
}
EOF

expect_reject_code "Int assigned to Nat var" "E_TYPE_MISMATCH" "neg_res40_int_to_nat_assign.lemmy" <<'EOF'
def f(x : Int) → Nat {
  var n : Nat = 0
  n = x
  n
}
EOF

expect_reject_code "Int returned from Nat def (explicit return)" "E_TYPE_MISMATCH" "neg_res41_int_to_nat_return.lemmy" <<'EOF'
def f(x : Int) → Nat { return x }
EOF

expect_reject_code "Int returned from Nat def (tail expr)" "E_TYPE_MISMATCH" "neg_res42_int_to_nat_tail.lemmy" <<'EOF'
def f(x : Int) → Nat { x }
EOF

expect_reject_code "underflowing literal subtraction passed to Nat" "E_TYPE_MISMATCH" "neg_res43_int_to_nat_lit_underflow.lemmy" <<'EOF'
def q(a : Nat) → Nat { a }
def f() → Nat { q(0 - 3) }
EOF

expect_reject_code "Int ascribed as Nat" "E_TYPE_MISMATCH" "neg_res44_int_to_nat_ascription.lemmy" <<'EOF'
def f(x : Int) → Nat { (x : Nat) }
EOF

expect_reject_code "Int passed to Nat enum constructor field" "E_TYPE_MISMATCH" "neg_res45_int_to_nat_ctor.lemmy" <<'EOF'
enum Box {
  Mk(n : Nat)
}
def f(x : Int) → Box { Box.Mk(x) }
EOF

expect_reject_code "Int stored in Nat record field" "E_TYPE_MISMATCH" "neg_res46_int_to_nat_rec_field.lemmy" <<'EOF'
type R {
  n : Nat
}
def f(x : Int) → R { R { n := x } }
EOF

expect_reject_code "Int extracted from Option[Int] passed to Nat" "E_TYPE_MISMATCH" "neg_res47_int_to_nat_option_match.lemmy" <<'EOF'
def q(a : Nat) → Nat { a }
def f(o : Option[Int]) → Nat {
  match o {
    some(x) ⇒ q(x)
    none ⇒ 0
  }
}
EOF

expect_reject_code "cross-type record unique-field projection (OOB slot read)" "E_RECORD_UNKNOWN_FIELD" "neg_res48_cross_rec_field.lemmy" <<'EOF'
type P {
  a : Nat
  b : Nat
  c : Nat
}
type Q {
  z : Nat
}
def f(k : Nat) → Nat {
  let q = Q { z := k }
  q.c
}
EOF

expect_reject_code "cross-type record update field" "E_RECORD_UNKNOWN_FIELD" "neg_res49_cross_rec_update.lemmy" <<'EOF'
type P {
  a : Nat
  c : Nat
}
type Q {
  z : Nat
}
def f(k : Nat) → Q {
  let q = Q { z := k }
  { q with c := 1 }
}
EOF

expect_reject_code "cross-type record unknown method call" "E_RECORD_UNKNOWN_FIELD" "neg_res50_cross_rec_call.lemmy" <<'EOF'
type P {
  c : Nat → Nat
}
type Q {
  z : Nat
}
def f(k : Nat) → Nat {
  let q = Q { z := k }
  q.c(1)
}
EOF

expect_reject_code "calling non-function record field" "E_TYPE_MISMATCH" "neg_res51_rec_nonfn_field_call.lemmy" <<'EOF'
type P {
  a : Nat
}
def f(p : P) → Nat { p.a(1) }
EOF

expect_reject_code "unknown method call on String receiver" "E_UNRESOLVED_CALL" "neg_res52_str_unknown_meth.lemmy" <<'EOF'
def f(s : String) → Nat { s.foo(1) }
EOF

expect_reject_code "unknown method call on List receiver" "E_UNRESOLVED_CALL" "neg_res53_list_unknown_meth.lemmy" <<'EOF'
def f(xs : List[Nat]) → Nat { xs.foo(1) }
EOF

expect_reject_code "list method call on Nat receiver" "E_UNRESOLVED_CALL" "neg_res54_nat_list_meth.lemmy" <<'EOF'
def f(k : Nat) → Nat { k.map(fun (x : Nat) ⇒ x) }
EOF

expect_reject_code "unknown method call on unknown-typed receiver" "E_UNRESOLVED_CALL" "neg_res55_unknown_recv_meth.lemmy" <<'EOF'
enum AnyBox {
  Wrap(x : Unit)
}
def f(b : AnyBox) → Nat {
  match b {
    AnyBox.Wrap(u) ⇒ u.bogus_meth(1)
  }
}
EOF

expect_reject_code "field projection on primitive Nat" "E_TYPE_MISMATCH" "neg_res56_prim_field_proj.lemmy" <<'EOF'
def f(k : Nat) → Nat { k.foo }
EOF

expect_reject_code "executable call to BitVec custom fuzz generator" "E_UNRESOLVED_CALL" "neg_res57_bitvec_gen_exec_call.lemmy" <<'EOF'
def gen_pos(r : BitVec[64]) → Nat { (u(r) mod 1000) + 1 }
shell @main(args : List[String]) → Int / { Alloc } {
  return gen_pos(args.length)
}
EOF

# Surface 1 soundness & memory-safety regressions:
# F1: Stale mst.hyps invalidation across var, for, mut args, if-branch, let-shadow, match-arm
expect_reject_code "stale hyp after var reassignment proves 0 == 1" "E_PROVE_AUTO" "neg_s1_01_stale_hyp_var_false.lemmy" <<'EOF'
def prove_false_in_def() → Nat {
  var x : Nat = 0
  if x == 0 {
    x = 1
    if x == 1 {
      assert 0 == 1
    }
  }
  x
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(prove_false_in_def())
}
EOF

expect_reject_code "stale hyp after var reassignment allows bridge OOB read" "E_PROVE_AUTO" "neg_s1_02_stale_hyp_bridge_oob_read.lemmy" <<'EOF'
fn @read_at(%p : ptr, %n : iptr, %idx : iptr)
  ghost (%bs : List[BitVec[8]])
  lin borrow (%r : %p ↦ [i8] %bs)
  → ret(%out : i64) / {}
  requires u(%idx) < %bs.length
{
entry:
  %q = ptradd %p, %idx
  %b = load i8, %q, align 1 using %r by Readable.from_bytes
  %w = zext i8 %b to i64
  ret(%w)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  var x : Nat = 0
  if x == 0 {
    x = 1
    if x == 1 {
      let v = String.withRawBytes("abcd", @read_at, 100000000)
      Int.ofNat(v)
    } else {
      0
    }
  } else {
    0
  }
}
EOF

expect_reject_code "stale hyp after var reassignment allows bridge OOB write" "E_PROVE_AUTO" "neg_s1_03_stale_hyp_bridge_oob_write.lemmy" <<'EOF'
fn @write_at(%dst : ptr, %cap : iptr, %idx : iptr)
  ghost (%bs : List[BitVec[8]])
  lin (%r : %dst ↦ [i8] %bs)
  → ret(%out : iptr) lin (%r2 : ∃ (bs2 : List[BitVec[8]]), %dst ↦ [i8] bs2) / {}
  requires u(%idx) < %bs.length
  ensures u(%out) == 0
{
entry:
  %q = ptradd %dst, %idx
  store i8 65, %q, align 1 using %r as %r1
  pack (slice_write(%bs, u(%q) - u(%dst), encode_zero(i8, 65)), %r1) as %r2 : ∃ (bs2 : List[BitVec[8]]), %dst ↦ [i8] bs2
  ret(0) lin (%r2)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  var x : Nat = 0
  if x == 0 {
    x = 1
    if x == 1 {
      let s = String.buildRaw(16, @write_at, 100000000)
      Int.ofNat(s.length)
    } else {
      0
    }
  } else {
    0
  }
}
EOF

expect_reject_code "stale hyp after var reassignment allows udiv by zero" "E_PROVE_AUTO" "neg_s1_04_stale_hyp_var_div0.lemmy" <<'EOF'
fn @div_safe(%a : i64, %b : i64) → ret(%q : i64) / {}
  requires u(%b) > 0
{
entry:
  %q = udiv i64 %a, %b
  ret(%q)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  var x : Nat = 0
  if x == 0 {
    x = 1
    if x == 1 {
      let q = @div_safe(100, 0)
      Int.ofNat(q)
    } else {
      0
    }
  } else {
    0
  }
}
EOF

expect_reject_code "stale hyp after for-loop mutation proves 0 == 1" "E_PROVE_AUTO" "neg_s1_05_stale_hyp_for_loop.lemmy" <<'EOF'
def stale_for() → Nat {
  var x : Nat = 0
  if x == 0 {
    for i in 0 .. 2 {
      x = i + 1
    }
    if x == 2 {
      assert 0 == 1
    }
  }
  x
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(stale_for())
}
EOF

expect_reject_code "stale hyp after mut-param call proves 0 == 1" "E_PROVE_AUTO" "neg_s1_06_stale_hyp_mut_call.lemmy" <<'EOF'
def mutate_to_one(mut x : Nat) → Unit {
  x = 1
  ()
}
def stale_mut_call() → Nat {
  var x : Nat = 0
  if x == 0 {
    mutate_to_one(mut x)
    if x == 1 {
      assert 0 == 1
    }
  }
  x
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(stale_mut_call())
}
EOF

expect_reject_code "stale hyp after conditional branch mutation" "E_PROVE_AUTO" "neg_s1_07_stale_hyp_if_branch_mut.lemmy" <<'EOF'
def f(flag : Bool) → Nat {
  var x : Nat = 0
  if x == 0 {
    if flag { x = 1 }
    assert x == 0
  }
  x
}
EOF

expect_reject_code "stale hyp after let-shadowing" "E_PROVE_AUTO" "neg_s1_08_stale_hyp_let_shadow.lemmy" <<'EOF'
def f(x : Nat) → Nat {
  if x == 0 {
    let x : Nat = 5
    assert x == 0
  }
  0
}
EOF

expect_reject_code "stale hyp after match-arm mutation" "E_PROVE_AUTO" "neg_s1_09_stale_hyp_match_arm_mut.lemmy" <<'EOF'
enum E { A, B }
def f(e : E) → Nat {
  var x : Nat = 0
  if x == 0 {
    match e {
      E.A ⇒ { x = 2 }
      E.B ⇒ { }
    }
    assert x == 0
  }
  x
}
EOF

# F2/F3: def/shell/fn requires enforcement and argument substitution
expect_reject_code "def requires unchecked at call site" "E_PROVE_AUTO" "neg_s1_10_def_req_unchecked.lemmy" <<'EOF'
def trust_req(x : Nat) → Nat
  requires x == 999
{
  assert x == 999
  x
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(trust_req(0))
}
EOF

expect_reject_code "def requires unchecked allows bridge OOB read" "E_PROVE_AUTO" "neg_s1_11_def_req_bridge_oob.lemmy" <<'EOF'
fn @read_at(%p : ptr, %n : iptr, %idx : iptr)
  ghost (%bs : List[BitVec[8]])
  lin borrow (%r : %p ↦ [i8] %bs)
  → ret(%out : i64) / {}
  requires u(%idx) < %bs.length
{
entry:
  %q = ptradd %p, %idx
  %b = load i8, %q, align 1 using %r by Readable.from_bytes
  %w = zext i8 %b to i64
  ret(%w)
}
def oob_via_def_req(idx : Nat) → Nat
  requires u(idx) < 4
{
  let s = "abcd"
  if s.length == 4 {
    String.withRawBytes(s, @read_at, idx)
  } else {
    0
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(oob_via_def_req(100000000))
}
EOF

expect_reject_code "def with false requires cannot be called" "E_PROVE_AUTO" "neg_s1_12_def_req_false.lemmy" <<'EOF'
def magic_zero_eq_one() → Nat
  requires 0 == 1
{
  assert 2 + 2 == 5
  0
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(magic_zero_eq_one())
}
EOF

expect_reject_code "def requires unmet after argument substitution" "E_PROVE_AUTO" "neg_s1_13_def_req_unmet_subst.lemmy" <<'EOF'
def need_big(k : Nat) → Nat requires k > 10 { k }
def caller(x : Nat) → Nat requires x > 0 { need_big(x) }
EOF

expect_reject_code "shell requires must substitute call arguments" "E_PROVE_AUTO" "neg_s1_14_shell_req_unsubst.lemmy" <<'EOF'
shell @need_pos(x : Nat) → Nat / { Alloc }
  requires x > 0
{
  x
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let x : Nat = 5
  if x > 0 {
    let r = @need_pos(0)
    Int.ofNat(r)
  } else {
    0
  }
}
EOF

expect_reject_code "shell requires unsubst cannot bypass bridge OOB check" "E_PROVE_AUTO" "neg_s1_15_shell_req_unsubst_bridge.lemmy" <<'EOF'
fn @read_at(%p : ptr, %n : iptr, %idx : iptr)
  ghost (%bs : List[BitVec[8]])
  lin borrow (%r : %p ↦ [i8] %bs)
  → ret(%out : i64) / {}
  requires u(%idx) < %bs.length
{
entry:
  %q = ptradd %p, %idx
  %b = load i8, %q, align 1 using %r by Readable.from_bytes
  %w = zext i8 %b to i64
  ret(%w)
}
shell @read_trusted(s : String, i : Nat) → Nat / { Alloc }
  requires i == 0 ∧ s.length == 4
{
  String.withRawBytes(s, @read_at, i)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let i : Nat = 0
  let s = "abcd"
  if i == 0 ∧ s.length == 4 {
    let v = @read_trusted(s, 100000000)
    Int.ofNat(v)
  } else {
    0
  }
}
EOF

# F4: Safe-Lemmy coarse & parametric type safety (p01..p15, p35, s2_25)
expect_reject_code "List.foldl swapped arguments" "E_TYPE_MISMATCH" "neg_s1_16_p01_foldl_swapped.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let xs : List[Nat] = [1, 2, 3]
  let s = xs.foldl(0, fun (acc : Nat, x : Nat) ⇒ acc + x)
  Int.ofNat(s)
}
EOF

expect_reject_code "List.map receiver call with non-function" "E_TYPE_MISMATCH" "neg_s1_17_p02_map_nonfn.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let xs : List[Nat] = [1, 2, 3]
  let ys = xs.map(0)
  Int.ofNat(ys.length)
}
EOF

expect_reject_code "List.map static call with non-function" "E_TYPE_MISMATCH" "neg_s1_18_p03_list_map_nonfn.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let xs : List[Nat] = [1, 2, 3]
  let ys = List.map(xs, 0)
  Int.ofNat(ys.length)
}
EOF

expect_reject_code "List.append with non-list second argument" "E_TYPE_MISMATCH" "neg_s1_19_p03b_list_append_nonlist.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let xs : List[Nat] = [1, 2]
  let ys = List.append(xs, 42)
  Int.ofNat(ys.length)
}
EOF

expect_reject_code "String.contains with non-string second argument" "E_TYPE_MISMATCH" "neg_s1_20_p03c_str_contains_nonstring.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  if String.contains("hello", 42) then 1 else 0
}
EOF

expect_reject_code "calling non-function local variable" "E_TYPE_MISMATCH" "neg_s1_21_p04_call_nonfn_local.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let f : Nat = 42
  let r = f(1)
  Int.ofNat(r)
}
EOF

expect_reject_code "calling closure with wrong argument type" "E_TYPE_MISMATCH" "neg_s1_22_p05_call_closure_wrong_arg.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let f : String → Nat = fun (s : String) ⇒ s.length
  let r = f(42)
  Int.ofNat(r)
}
EOF

expect_reject_code "calling non-function tuple element" "E_TYPE_MISMATCH" "neg_s1_23_p06_call_tuple_nonfn.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let t : (Nat × Nat) = (42, 43)
  let r = t.1(0)
  Int.ofNat(r)
}
EOF

expect_reject_code "List[String] element type confusion" "E_TYPE_MISMATCH" "neg_s1_24_p07_list_elem_confusion.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let xs : List[String] = [42]
  Int.ofNat(xs[0].length)
}
EOF

expect_reject_code "Option[String] payload type confusion" "E_TYPE_MISMATCH" "neg_s1_25_p08_option_payload_confusion.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let o : Option[String] = some(42)
  match o {
    some(s) ⇒ Int.ofNat(s.length)
    none ⇒ 0
  }
}
EOF

expect_reject_code "tuple element type confusion" "E_TYPE_MISMATCH" "neg_s1_26_p09_tuple_elem_confusion.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let t : (String × Nat) = (42, 0)
  Int.ofNat(t.1.length)
}
EOF

expect_reject_code "match list patterns on Nat scrutinee" "E_TYPE_MISMATCH" "neg_s1_27_p10_match_scrutinee_confusion.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let x : Nat = 42
  match x {
    h :: t ⇒ Int.ofNat(h + t.length)
    [] ⇒ 0
  }
}
EOF

expect_reject_code "let tuple destructure of non-tuple" "E_TYPE_MISMATCH" "neg_s1_28_p11_let_destructure_non_tuple.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let (a, b) = 42
  Int.ofNat(a + b)
}
EOF

expect_reject_code "record field assignment type confusion" "E_TYPE_MISMATCH" "neg_s1_29_p12_field_assign_confusion.lemmy" <<'EOF'
type Box { s : String }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  var b = Box { s := "ok" }
  b.s = 42
  Int.ofNat(b.s.length)
}
EOF

expect_reject_code "list indexing with non-Nat index" "E_TYPE_MISMATCH" "neg_s1_30_p13_list_index_nonnat.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let xs : List[Nat] = [10, 20]
  Int.ofNat(xs["hi"])
}
EOF

expect_reject_code "binary addition on Int and String" "E_TYPE_MISMATCH" "neg_s1_31_p14_int_plus_string.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let x = 1 + "hello"
  x
}
EOF

expect_reject_code "String.fromBytes with non-integer list elements" "E_TYPE_MISMATCH" "neg_s1_32_p15_str_frombytes_nonint.lemmy" <<'EOF'
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let s = String.fromBytes(["hello"])
  Int.ofNat(s.length)
}
EOF

expect_reject_code "cross-enum match pattern confusion" "E_TYPE_MISMATCH" "neg_s1_33_p35_cross_enum_match.lemmy" <<'EOF'
enum E1 { A(x : String), A2(n : Nat) }
enum E2 { B(x : Nat), B2(s : String) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let v : E2 = E2.B(42)
  match v {
    E1.A(s) ⇒ Int.ofNat(s.length)
    _ ⇒ 0
  }
}
EOF

expect_reject_code "indexing a closure value" "E_TYPE_MISMATCH" "neg_s1_34_index_closure_fn.lemmy" <<'EOF'
def f() → Nat {
  let g = fun (x : Nat) ⇒ x
  g[0]
}
EOF

expect_reject_code "Map index with wrong key type" "E_TYPE_MISMATCH" "neg_s1_35_map_index_wrong_key.lemmy" <<'EOF'
def f() → Nat {
  let m : Map[String, Nat] = Map.empty[String, Nat]
  m[42]
}
EOF

expect_reject_code "List[String] element assigned to Nat" "E_TYPE_MISMATCH" "neg_s1_36_list_elem_to_nat.lemmy" <<'EOF'
def f() → Nat {
  let xs : List[String] = ["abc"]
  let n : Nat = xs[0]
  n
}
EOF

expect_reject_code "record update on non-record Nat" "E_TYPE_MISMATCH" "neg_s1_37_record_update_nonrec.lemmy" <<'EOF'
type Foo { a : Nat }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let x : Nat = 42
  let y = { x with a := 1 }
  Int.ofNat(y.a)
}
EOF

# F6: Int -> Char -> Nat and container Int -> Nat refinement escapes
expect_reject_code "Int to Char to Nat negative refinement bypass" "E_TYPE_MISMATCH" "neg_s1_38_p16_int_char_nat.lemmy" <<'EOF'
def forge_neg_nat(z : Int) → Nat {
  let c : Char = z
  let n : Nat = c
  n
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let n : Nat = forge_neg_nat(0 - 5)
  if n < 0 then 99 else 0
}
EOF

expect_reject_code "Option[Int] to Option[Nat] refinement escape" "E_TYPE_MISMATCH" "neg_s1_39_p17_option_int_to_nat.lemmy" <<'EOF'
def opt_neg_nat(z : Int) → Nat {
  let o : Option[Nat] = some(z)
  match o {
    some(n) ⇒ n
    none ⇒ 0
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let n : Nat = opt_neg_nat(0 - 5)
  if n < 0 then 99 else 0
}
EOF

expect_reject_code "List[Int] to List[Nat] refinement escape" "E_TYPE_MISMATCH" "neg_s1_40_p18_list_int_to_nat.lemmy" <<'EOF'
def list_neg_nat(z : Int) → Nat {
  let xs : List[Nat] = [z]
  xs[0]
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let n : Nat = list_neg_nat(0 - 5)
  if n < 0 then 99 else 0
}
EOF

# F7: Totality (while decreases, mutual recursion) & pure explicit-row I/O
expect_reject_code "while loop with constant non-decreasing measure" "E_WHILE_DECREASES" "neg_s1_41_p23_while_decreases_0.lemmy" <<'EOF'
def inf_while(n : Nat) → Nat {
  while true decreases 0 {
    let _ = n
  }
  0
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let _ = inf_while
  0
}
EOF

expect_reject_code "while loop where one branch stalls measure" "E_PROVE_AUTO" "neg_s1_42_while_dec_stalls.lemmy" <<'EOF'
def f(n0 : Nat, flag : Bool) → Nat {
  var n = n0
  while n > 0 decreases n {
    if flag { n = n - 1 } else { n = n }
  }
  n
}
EOF

expect_reject_code "while loop where measure increases" "E_PROVE_AUTO" "neg_s1_43_while_dec_increases.lemmy" <<'EOF'
def f(n0 : Nat) → Nat {
  var n = n0
  while n > 0 decreases n {
    n = n + 1
  }
  n
}
EOF

expect_reject_code "mutually recursive pure defs without decreases" "E_DEF_MUTUAL_REC_NO_DECREASES" "neg_s1_44_p24_mutual_rec_no_dec.lemmy" <<'EOF'
def ping(n : Nat) → Nat { pong(n + 1) }
def pong(n : Nat) → Nat { ping(n + 1) }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let _ = ping
  0
}
EOF

expect_reject_code "explicit empty effect row def calling Fs.print" "E_CAP_MISSING" "neg_s1_45_explicit_empty_row_fs.lemmy" <<'EOF'
def pure_no_fs() → Unit / {} {
  Fs.print("leak")
}
EOF

expect_reject_code "un-rowed pure def calling Fs.print (p34)" "E_CAP_MISSING" "neg_s1_45b_p34_def_calls_fs_print.lemmy" <<'EOF'
def sneaky_print() → Nat {
  Fs.print("PURE_IO")
  7
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(sneaky_print())
}
EOF

expect_reject_code "pure def calling def / { Fs }" "E_CAP_MISSING" "neg_s1_45c_p34_def_calls_fs_def.lemmy" <<'EOF'
def io_helper() → Unit / { Fs } {
  Fs.print("PURE_IO")
}
def pure_caller() → Nat {
  io_helper()
  0
}
EOF

expect_reject_code "pure def capturing first-class Fs.print" "E_CAP_MISSING" "neg_s1_45d_p34_def_first_class_fs.lemmy" <<'EOF'
def pure_capture() → Unit {
  let p = Fs.print
  p("PURE_IO")
}
EOF

expect_reject_code "pure def capturing first-class def / { Fs }" "E_CAP_MISSING" "neg_s1_45e_p34_def_first_class_fs_def.lemmy" <<'EOF'
def io_helper() → Unit / { Fs } {
  Fs.print("PURE_IO")
}
def pure_capture_def() → Unit {
  let g = io_helper
  g()
}
EOF

# F8: SSA typing (binop on ptr, br non-i1, call unknown @sym)
expect_reject_code "SSA integer binop on ptr operand" "E_SSA_TYPE_MISMATCH" "neg_s1_46_p29_ssa_binop_ptr.lemmy" <<'EOF'
fn @bad_ssa(%p : ptr) → ret(%r : i64) / {} {
entry:
  %x = add i64 %p, 1
  ret(%x)
}
export "main" fn @main() → ret(%rc : i32) / {} {
entry:
  %a = alloca i64 as %slot
  %y = call @bad_ssa(%a)
  %rc = trunc i64 %y to i32
  ret(%rc)
}
EOF

expect_reject_code "SSA br with non-i1 condition" "E_SSA_TYPE_MISMATCH" "neg_s1_47_p30_ssa_br_non_i1.lemmy" <<'EOF'
export "main" fn @main() → ret(%rc : i32) / {} {
entry:
  %a = const i64 2
  br %a, t, f
t:
  ret(1)
f:
  ret(0)
}
EOF

expect_reject_code "SSA call to unknown symbol" "E_UNRESOLVED_CALL" "neg_s1_48_s2_22_ssa_call_unknown.lemmy" <<'EOF'
export "main" fn @main() → ret(%rc : i32) / {} {
entry:
  %r = call @does_not_exist(1, 2)
  ret(0)
}
EOF

# Export entry-point contract enforcement (requires / ghost / lin forbidden on export "main", export "C", export "<sym>")
expect_reject_code "export main with requires" "E_MAIN_CONTRACT" "neg_exp_main_req.lemmy" <<'EOF'
export "main" fn @main() → (i32)
  requires (0 == 1)
{
entry:
  assert (0 == 1)
  ret(0)
}
EOF

expect_reject_code "export main with lin param" "E_MAIN_CONTRACT" "neg_exp_main_lin.lemmy" <<'EOF'
export "main" fn @main(%p : ptr) lin (%tk : %p ↦ i32 7) → (i32) {
entry:
  %v = load i32, %p using %tk
  ret(%v)
}
EOF

expect_reject_code "export main with ghost param" "E_MAIN_CONTRACT" "neg_exp_main_ghost.lemmy" <<'EOF'
export "main" fn @main() ghost (g : Nat) → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "export main with lin return" "E_MAIN_CONTRACT" "neg_exp_main_ret_lin.lemmy" <<'EOF'
export "main" fn @main() → ret(%p : ptr) lin (%tk : %p ↦ i32 ?) {
entry:
  %p = alloca i32
  ret(%p) lin (%tk)
}
EOF

expect_reject_code "export C with requires" "E_EXPORT_CONTRACT" "neg_exp_c_req.lemmy" <<'EOF'
export "C" "bad_c" fn @bad_c(%a : i32) → (i32)
  requires (u(%a) > 0)
{
entry:
  %q = udiv i32 100, %a
  ret(%q)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "export C with lin param" "E_EXPORT_CONTRACT" "neg_exp_c_lin.lemmy" <<'EOF'
export "C" "bad_c_lin" fn @bad_c_lin(%p : ptr) lin (%tk : %p ↦ i32 7) → (i32) {
entry:
  %v = load i32, %p using %tk
  ret(%v)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "export named symbol with requires" "E_EXPORT_CONTRACT" "neg_exp_sym_req.lemmy" <<'EOF'
export "bad_sym" fn @bad_sym(%a : i32) → (i32)
  requires (u(%a) > 0)
{
entry:
  %q = udiv i32 100, %a
  ret(%q)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

# Wrapped literal proof obligations (mod 2^bw) on div/rem/exact/shift/ret ensures
expect_reject_code "udiv i32 divisor 2^32 wraps to 0" "E_PROVE" "neg_wrap_udiv32.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %q = udiv i32 10, 4294967296
  ret(%q)
}
EOF

expect_reject_code "urem i32 divisor 2^32 wraps to 0" "E_PROVE" "neg_wrap_urem32.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %q = urem i32 10, 4294967296
  ret(%q)
}
EOF

expect_reject_code "udiv i64 divisor 2^64 wraps to 0" "E_PROVE" "neg_wrap_udiv64.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %q = udiv i64 10, 18446744073709551616
  %r = trunc i64 %q to i32
  ret(%r)
}
EOF

expect_reject_code "udiv.exact i32 dividend wraps mod 2^32" "E_PROVE" "neg_wrap_udiv_exact.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %q = udiv.exact i32 4294967298, 3
  ret(%q)
}
EOF

expect_reject_code "shl i32 shift amount 2^32+32 wraps to 32" "E_PROVE" "neg_wrap_shl32.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %q = shl i32 1, 4294967328
  ret(%q)
}
EOF

expect_reject_code "ret ensures wraps i32 literal mod 2^32" "E_PROVE" "neg_wrap_ret_ens.lemmy" <<'EOF'
fn @ret_wrap() → ret(%r : i32)
  ensures (u(%r) == 4294967296)
{
entry:
  ret(4294967296)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @ret_wrap()
  ret(%r)
}
EOF

# Core IR scalar/vector conversion, select, elemptr, bswap, and empty non-void fn typing
expect_reject_code "trunc same width rejected" "E_CONV_TYPE" "neg_ty_trunc_same.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %r = trunc i32 5 to i32
  ret(%r)
}
EOF

expect_reject_code "trunc widening rejected" "E_CONV_TYPE" "neg_ty_trunc_widen.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %x = trunc i32 5 to i64
  %r = trunc i64 %x to i32
  ret(%r)
}
EOF

expect_reject_code "zext narrowing rejected" "E_CONV_TYPE" "neg_ty_zext_narrow.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %r = zext i64 5 to i32
  ret(%r)
}
EOF

expect_reject_code "sext same width rejected" "E_CONV_TYPE" "neg_ty_sext_same.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %r = sext i32 5 to i32
  ret(%r)
}
EOF

expect_reject_code "trunc on float rejected" "E_CONV_TYPE" "neg_ty_trunc_float.lemmy" <<'EOF'
export "main" fn @main() → (i32) / {Float} {
entry:
  %f = const f32 1.0
  %r = trunc f32 %f to i16
  %r2 = zext i16 %r to i32
  ret(%r2)
}
EOF

expect_reject_code "ptrtoint to non-pointer-width i32 rejected" "E_CONV_TYPE" "neg_ty_ptrtoint_i32.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %p = alloca i32
  %v = ptrtoint ptr %p to i32
  ret(%v)
}
EOF

expect_reject_code "inttoptr from non-pointer-width i32 rejected" "E_CONV_TYPE" "neg_ty_inttoptr_i32.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %p = inttoptr i32 0 to ptr
  ret(0)
}
EOF

expect_reject_code "select with non-i1 condition type rejected" "E_SSA_TYPE_MISMATCH" "neg_ty_select_i32.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %r = select i32 1, i32 10, 20
  ret(%r)
}
EOF

expect_reject_code "elemptr on non-array type rejected" "E_SSA_TYPE_MISMATCH" "neg_ty_elemptr_non_arr.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %p = alloca i32
  %q = elemptr i32, %p, 0
  ret(0)
}
EOF

expect_reject_code "bswap on i8 rejected" "E_SSA_TYPE_MISMATCH" "neg_ty_bswap_i8.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %v = bswap i8 1
  %r = zext i8 %v to i32
  ret(%r)
}
EOF

expect_reject_code "empty non-void flat fn rejected" "E_MISSING_TERMINATOR" "neg_empty_nonvoid_fn.lemmy" <<'EOF'
fn @empty_bad() → (i32) {
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

# Trailing statements / duplicate terminators after block terminator
expect_reject_code "sorry statement after ret in block rejected" "E_STMT_AFTER_TERMINATOR" "neg_after_term_sorry.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  ret(0)
  assert (0 == 1) by { sorry("dead") }
}
EOF

expect_reject_code "warn op after ret in block rejected" "E_STMT_AFTER_TERMINATOR" "neg_after_term_warn.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  ret(0)
  %v = udiv i32 10, 0 ⚠️
}
EOF

expect_reject_code "duplicate ret in block rejected" "E_STMT_AFTER_TERMINATOR" "neg_after_term_dup_ret.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  ret(11)
  ret(22)
}
EOF

expect_reject_code "statement after ret in flat fn rejected" "E_STMT_AFTER_TERMINATOR" "neg_after_term_flat.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
  ret(0)
  assert (0 == 1) by { sorry("hidden") }
}
EOF

# Switch negative case literal wrapping (mod 2^bw)
expect_reject_code "switch negative case does not assume raw -1" "E_PROVE" "neg_switch_neg_raw.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %x = const i32 4294967295
  switch i32 %x, default bb0(), [ -1 : bb1() ]
bb0():
  ret(0)
bb1():
  assert (%x == -1)
  ret(1)
}
EOF

# total fn termination enforcement (CFG cycles, self/mutual recursion, non-total callees, call.ind, bogus decreases)
expect_reject_code "total fn CFG cycle rejected" "E_TOTAL_FN_CYCLE" "neg_total_cfg_cycle.lemmy" <<'EOF'
total fn @spin() → (i32) {
entry:
  jmp loop()
loop():
  jmp loop()
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "total fn self-recursion without decreases rejected" "E_TOTAL_FN_RECURSION" "neg_total_self_nodec.lemmy" <<'EOF'
total fn @rec(%n : i32) → (i32) {
entry:
  %r = call @rec(%n)
  ret(%r)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "total fn mutual recursion rejected" "E_TOTAL_FN_RECURSION" "neg_total_mutual_rec.lemmy" <<'EOF'
total fn @even(%n : i32) → (i32) {
entry:
  %r = call @odd(%n)
  ret(%r)
}
total fn @odd(%n : i32) → (i32) {
entry:
  %r = call @even(%n)
  ret(%r)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "total fn calling non-total fn rejected" "E_TOTAL_FN_CALL_NON_TOTAL" "neg_total_call_nontotal.lemmy" <<'EOF'
fn @spin() → (i32) {
entry:
  jmp entry()
}
total fn @bad() → (i32) {
entry:
  %r = call @spin()
  ret(%r)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "total fn indirect call.ind rejected" "E_TOTAL_FN_CALL_NON_TOTAL" "neg_total_call_ind.lemmy" <<'EOF'
total fn @bad_ind(%fp : fnptr () → (i32)) → (i32) {
entry:
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "total fn non-decreasing measure rejected" "E_PROVE" "neg_total_fake_dec.lemmy" <<'EOF'
total fn @fake(%n : i32) → (i32)
  decreases (0)
{
entry:
  %r = call @fake(%n)
  ret(%r)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

# ⚠️ / trap denial enforcement across fn and handler methods
expect_reject_flag_code() {
  label="$1"
  flag="$2"
  code="$3"
  fname="$4"
  f="$TMPDIR/$fname"
  cat > "$f"
  out_o="$TMPDIR/${fname}.o"
  rm -f "$out_o"
  set +e
  msg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$flag" "$f" -o "$out_o" 2>&1)"
  rc=$?
  set -e
  if [ "$rc" -ne 6 ] && [ "$rc" -ne 7 ] && [ "$rc" -ne 8 ]; then
    fail "[$label] expected rc 6/7/8, got rc=$rc: $msg"
  fi
  if [ -e "$out_o" ]; then
    fail "[$label] emitted $out_o despite rc=$rc"
  fi
  printf '%s\n' "$msg" | grep -q "$code" || fail "[$label] expected $code, got: $msg"
  PASS_NEG=$((PASS_NEG + 1))
}

expect_reject_flag_code "udiv warn denied by --deny=checked" "--deny=checked" "E_DENY_CHECKED" "neg_warn_udiv_checked.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %q = udiv i32 10, 2 ⚠️
  ret(%q)
}
EOF

expect_reject_flag_code "udiv warn denied by --deny=trap" "--deny=trap" "E_DENY_TRAP" "neg_warn_udiv_trap.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %q = udiv i32 10, 2 ⚠️
  ret(%q)
}
EOF

expect_reject_flag_code "handler warn denied by --deny=checked" "--deny=checked" "E_DENY_CHECKED" "neg_warn_handler_checked.lemmy" <<'EOF'
capability Logger {
  fn emit(%v : i32) → ret()
}
handler @Logger.Warn() for Logger {
  fn emit(%v : i32) → ret() {
  entry:
    %q = udiv i32 %v, 2 ⚠️
    ret()
  }
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_flag_code "handler trap denied by --deny=trap" "--deny=trap" "E_DENY_TRAP" "neg_trap_handler_deny.lemmy" <<'EOF'
capability Logger {
  fn emit(%v : i32) → ret()
}
handler @Logger.Trap() for Logger {
  fn emit(%v : i32) → ret() {
  entry:
    trap
  }
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

# FrameSlot / SlotAnchor UAF laundering regressions (block lin_params, Call, Pack, Unpack, shift, back-edge, freeze_ro, bare SlotAnchor drop/fold/ret)
expect_reject_code "UAF split FrameSlot laundered via block lin_param" "E_FRAME_SLOT_ESCAPE" "neg_uaf_blk_lin_param.lemmy" <<'EOF'
fn @uaf() → ret(%p : ptr) lin (%out : %p ↦ i32 42) / {} {
entry:
  %p = alloca i32 as %s
  jmp wr(%p) lin (%s)
wr(%p1 : ptr) lin (%fs : FrameSlot %frame %p1 i32 4):
  store i32 42, %p1 using %fs as %s1
  shift %s1 ⇒ %pt, %anc by frame
  jmp split(%p1) lin (%pt, %anc)
split(%q : ptr) lin (%r : %q ↦ i32 42, %a : SlotAnchor %frame %q i32 4):
  jmp escape(%q) lin (%r)
escape(%e : ptr) lin (%er : %e ↦ i32 42):
  ret(%e) lin (%er)
}
export "main" fn @main() → ret(%ans : i32) / {} {
entry:
  %p = call @uaf() as %r
  %v = load i32, %p using %r
  ret(%v)
}
EOF

expect_reject_code "UAF laundered via consuming Call lin arg" "E_FRAME_SLOT_ESCAPE" "neg_uaf_call_launder.lemmy" <<'EOF'
fn @id_pt(%p : ptr) lin (%r : %p ↦ i32 42) → ret() lin (%out : %p ↦ i32 42) / {} {
entry:
  ret() lin (%r)
}
fn @uaf_call() → ret(%p : ptr) lin (%out : %p ↦ i32 42) / {} {
entry:
  %p = alloca i32 as %s
  jmp wr(%p) lin (%s)
wr(%p1 : ptr) lin (%fs : FrameSlot %frame %p1 i32 4):
  store i32 42, %p1 using %fs as %s1
  shift %s1 ⇒ %pt, %anc by frame
  jmp split(%p1) lin (%pt, %anc)
split(%q : ptr) lin (%r : %q ↦ i32 42, %a : SlotAnchor %frame %q i32 4):
  call @id_pt(%q) lin (%r) as %r2
  ret(%q) lin (%r2)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "UAF passing SlotAnchor to Call via lin borrow" "E_FRAME_SLOT_ESCAPE" "neg_uaf_call_borrow_anchor.lemmy" <<'EOF'
fn @peek(%p : ptr) lin borrow (%a : SlotAnchor %frame %p i32 4) → ret() / {} {
entry:
  ret()
}
export "main" fn @main() → (i32) {
entry:
  %p = alloca i32 as %s
  jmp wr(%p) lin (%s)
wr(%p1 : ptr) lin (%fs : FrameSlot %frame %p1 i32 4):
  store i32 42, %p1 using %fs as %s1
  shift %s1 ⇒ %pt, %anc by frame
  jmp split(%p1) lin (%pt, %anc)
split(%q : ptr) lin (%r : %q ↦ i32 42, %a : SlotAnchor %frame %q i32 4):
  call @peek(%q) lin borrow (%a)
  shift %r, %a ⇒ %f2 by FrameSlot.fold
  ret(0)
}
EOF

expect_reject_code "UAF laundered via Pack after shift split" "E_FRAME_SLOT_ESCAPE" "neg_uaf_pack_launder.lemmy" <<'EOF'
fn @uaf_pack() → ret(%p : ptr) lin (%out : ∃ (v : BitVec[32]), %p ↦ i32 v) / {} {
entry:
  %p = alloca i32 as %s
  jmp wr(%p) lin (%s)
wr(%p1 : ptr) lin (%fs : FrameSlot %frame %p1 i32 4):
  store i32 42, %p1 using %fs as %s1
  shift %s1 ⇒ %pt, %anc by frame
  jmp split(%p1) lin (%pt, %anc)
split(%q : ptr) lin (%r : %q ↦ i32 42, %a : SlotAnchor %frame %q i32 4):
  pack (42, %r) as %pk : (∃ (v : BitVec[32]), %q ↦ i32 v)
  ret(%q) lin (%pk)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "UAF via Unpack of existential carrying SlotAnchor" "E_FRAME_SLOT_ESCAPE" "neg_uaf_unpack_anchor.lemmy" <<'EOF'
fn @uaf_unp(%p : ptr) lin (%ex : ∃ (v : BitVec[32]), (%p ↦ i32 v) ∗ SlotAnchor %frame %p i32 4) → ret(%q : ptr) lin (%o : (%p ↦ i32 0) ∗ SlotAnchor %frame %p i32 4) / {} {
entry:
  unpack %ex as (v, %u)
  ret(%p) lin (%u)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "UAF laundered via CFG back-edge into non-frame block lin_param" "E_FRAME_SLOT_ESCAPE" "neg_uaf_backedge_launder.lemmy" <<'EOF'
fn @uaf_loop(%hp : ptr, %c : i1) lin (%hr : %hp ↦ i32 1) → ret(%outp : ptr) lin (%outr : %outp ↦ i32 1) / {} {
entry:
  %sp = alloca i32 as %s
  jmp wr(%sp) lin (%s)
wr(%p1 : ptr) lin (%fs : FrameSlot %frame %p1 i32 4):
  store i32 1, %p1 using %fs as %s1
  shift %s1 ⇒ %pt, %anc by frame
  jmp prep(%p1) lin (%pt, %anc)
prep(%q : ptr) lin (%sr : %q ↦ i32 1, %a : SlotAnchor %frame %q i32 4):
  jmp lp(%hp, %c) lin (%hr)
lp(%curp : ptr, %flag : i1) lin (%curr : %curp ↦ i32 1):
  br %flag, back(), done()
back():
  jmp lp(%q, 0) lin (%sr)
done():
  ret(%curp) lin (%curr)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "UAF via freeze_ro and dup on split FrameSlot" "E_FRAME_SLOT_ESCAPE" "neg_uaf_freeze_dup.lemmy" <<'EOF'
fn @uaf_frz() → ret(%p : ptr) lin (%out : %p ↦□ i32 42) / {} {
entry:
  %p = alloca i32 as %s
  jmp wr(%p) lin (%s)
wr(%p1 : ptr) lin (%fs : FrameSlot %frame %p1 i32 4):
  store i32 42, %p1 using %fs as %s1
  shift %s1 ⇒ %pt, %anc by frame
  jmp split(%p1) lin (%pt, %anc)
split(%q : ptr) lin (%r : %q ↦ i32 42, %a : SlotAnchor %frame %q i32 4):
  shift %r ⇒ %fr by freeze_ro
  dup %fr as (%fr1, %fr2)
  ret(%q) lin (%fr1)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "bare SlotAnchor dropped on ret rejected" "E_LIN_LEAK" "neg_uaf_bare_anchor_drop.lemmy" <<'EOF'
fn @drop_anc(%p : ptr) lin (%a : SlotAnchor %frame %p i32 4) → (i32) {
entry:
  ret(0)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "bare SlotAnchor returned on ret rejected" "E_FRAME_SLOT_ESCAPE" "neg_uaf_ret_anchor.lemmy" <<'EOF'
fn @ret_anc(%p : ptr) lin (%a : SlotAnchor %frame %p i32 4) → ret() lin (%o : SlotAnchor %frame %p i32 4) / {} {
entry:
  ret() lin (%a)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "bare SlotAnchor forged into FrameSlot via FrameSlot.fold rejected" "E_PROVE" "neg_uaf_forge_fold.lemmy" <<'EOF'
fn @forge_fold(%p : ptr) lin (%a : SlotAnchor %frame %p i32 4) → (i32) {
entry:
  shift %a ⇒ %fs by FrameSlot.fold
  ret(0)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

# Unwrapped iN literal wrapping regressions across store, load, ret, and call requires
expect_reject_code "store i32 2^32 wraps and cannot prove ensures u(%r) == 2^32" "E_PROVE" "neg_store_wrap_u.lemmy" <<'EOF'
fn @f() → ret(%r : i32)
  ensures (u(%r) == 4294967296)
{
entry:
  %p = alloca i32 as %s
  jmp wr() lin (%s)
wr() lin (%fs : FrameSlot %frame %p i32 4):
  store i32 4294967296, %p using %fs as %s1
  jmp rd() lin (%s1)
rd() lin (%s2 : (%p ↦ i32 4294967296) ∗ SlotAnchor %frame %p i32 4):
  %r = load i32, %p using %s2
  jmp to_u(%r) lin (%s2)
to_u(%a : i32) lin (%s3 : (%p ↦ i32 ?) ∗ SlotAnchor %frame %p i32 4):
  jmp done(%a) lin (%s3)
done(%res : i32) lin (%f2 : FrameSlot %frame %p i32 4):
  ret(%res)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @f()
  ret(%r)
}
EOF

expect_reject_code "load from PointsTo with 2^32 wraps and cannot prove ensures u(%v) == 2^32" "E_PROVE" "neg_load_wrap_u.lemmy" <<'EOF'
fn @f(%p : ptr) lin borrow (%r : %p ↦ i32 4294967296) → ret(%v : i32)
  ensures (u(%v) == 4294967296)
{
entry:
  %v = load i32, %p using %r
  ret(%v)
}
export "main" fn @main() → (i32) {
entry:
  ret(0)
}
EOF

expect_reject_code "ret i32 2^32 wraps and cannot prove raw ensures %r == 2^32" "E_PROVE" "neg_ret_raw_wrap.lemmy" <<'EOF'
fn @f() → ret(%r : i32)
  ensures (%r == 4294967296)
{
entry:
  ret(4294967296)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @f()
  ret(%r)
}
EOF

expect_reject_code "call i32 2^32 wraps and cannot satisfy requires u(%v) == 2^32" "E_PROVE" "neg_call_req_wrap_u.lemmy" <<'EOF'
fn @f(%v : i32) → (i32)
  requires (u(%v) == 4294967296)
{
entry:
  %c = icmp eq i32 %v, 0
  %r = zext i1 %c to i32
  ret(%r)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @f(4294967296)
  ret(%r)
}
EOF

expect_reject_code "call i32 2^32 wraps and cannot satisfy requires s(%v) == 2^32" "E_PROVE" "neg_call_req_wrap_s.lemmy" <<'EOF'
fn @g(%v : i32) → (i32)
  requires (s(%v) == 4294967296)
{
entry:
  ret(0)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @g(4294967296)
  ret(%r)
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

# Additional parallel fast-path soundness checks (demand fn meets safe, cross-chunk trap, shell cap row, indented theorem)
cat > "$TMPDIR/par_safe_mebro.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
demand fn @ok_s() → ret() / {}
  meets safe
fn @ok_s() → ret() / {} {
entry:
  ret()
}
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  call @ok_s()
  ret(0)
}
EOF
rm -f "$TMPDIR/par_safe_mebro.o"
if "$LEMMYC" --target=x86_64 --trust=mebro "$TMPDIR/par_safe_mebro.lemmy" -o "$TMPDIR/par_safe_mebro.o" >/dev/null 2>&1; then
  fail "parallel multi-file mode accepted meets safe under --trust=mebro"
fi
[ ! -e "$TMPDIR/par_safe_mebro.o" ] || fail "par_safe_mebro emitted .o"

cat > "$TMPDIR/par_trapper.lemmy" <<'EOF'
fn @trapper() → ret() / {} {
entry:
  trap
}
EOF
cat > "$TMPDIR/par_notrap.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_trapper.lemmy"
demand fn @caller_nt() → ret() / {}
  meets no_trap
fn @caller_nt() → ret() / {} {
entry:
  call @trapper()
  ret()
}
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  call @caller_nt()
  ret(0)
}
EOF
rm -f "$TMPDIR/par_notrap.o"
if "$LEMMYC" --target=x86_64 --trust=mebro "$TMPDIR/par_notrap.lemmy" -o "$TMPDIR/par_notrap.o" >/dev/null 2>&1; then
  fail "parallel multi-file mode accepted cross-file trap violating meets no_trap"
fi
[ ! -e "$TMPDIR/par_notrap.o" ] || fail "par_notrap emitted .o"

cat > "$TMPDIR/par_sys_sh.lemmy" <<'EOF'
shell @needs_sys() → Unit / { Sys } {
  return
}
EOF
cat > "$TMPDIR/par_cap_leak.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_sys_sh.lemmy"
shell @main() → Unit / {} {
  @needs_sys()
}
EOF
rm -f "$TMPDIR/par_cap_leak.o"
if "$LEMMYC" --target=x86_64 --trust=mebro "$TMPDIR/par_cap_leak.lemmy" -o "$TMPDIR/par_cap_leak.o" >/dev/null 2>&1; then
  fail "parallel multi-file mode accepted shell calling Sys shell without Sys cap"
fi
[ ! -e "$TMPDIR/par_cap_leak.o" ] || fail "par_cap_leak emitted .o"

cat > "$TMPDIR/par_ind_bad.lemmy" <<'EOF'
  theorem ind_bogus() : 0 == 1 by { auto }
EOF
cat > "$TMPDIR/par_ind_main.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_ind_bad.lemmy"
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(0)
}
EOF
rm -f "$TMPDIR/par_ind_main.o"
if "$LEMMYC" --target=x86_64 --trust=mebro "$TMPDIR/par_ind_main.lemmy" -o "$TMPDIR/par_ind_main.o" >/dev/null 2>&1; then
  fail "parallel multi-file mode skipped indented bogus theorem"
fi
[ ! -e "$TMPDIR/par_ind_main.o" ] || fail "par_ind_main emitted .o"

cat > "$TMPDIR/par_trail_bad.lemmy" <<'EOF'
type Tiny { x : Nat } theorem sneaky_trail() : 0 == 1 by { auto }
EOF
cat > "$TMPDIR/par_trail_main.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_trail_bad.lemmy"
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(0)
}
EOF
rm -f "$TMPDIR/par_trail_main.o"
if "$LEMMYC" --target=x86_64 --trust=mebro "$TMPDIR/par_trail_main.lemmy" -o "$TMPDIR/par_trail_main.o" >/dev/null 2>&1; then
  fail "parallel multi-file mode skipped trailing theorem on same line as type decl"
fi
[ ! -e "$TMPDIR/par_trail_main.o" ] || fail "par_trail_main emitted .o"

cat > "$TMPDIR/par_unresolved_bad.lemmy" <<'EOF'
def sneaky_bogus(k : Nat) → Nat { bogus_parallel_fn(k) }
EOF
cat > "$TMPDIR/par_unresolved_main.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_unresolved_bad.lemmy"
shell @main(args : List[String]) → Int / { Alloc } {
  return sneaky_bogus(args.length)
}
EOF
rm -f "$TMPDIR/par_unresolved_main.o"
set +e
par_unres_msg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$TMPDIR/par_unresolved_main.lemmy" -o "$TMPDIR/par_unresolved_main.o" 2>&1)"
par_unres_rc=$?
set -e
if [ "$par_unres_rc" -eq 0 ]; then
  fail "parallel multi-file mode accepted unresolved call in separate chunk"
fi
printf '%s\n' "$par_unres_msg" | grep -q "E_UNRESOLVED_CALL" \
  || fail "parallel multi-file mode expected E_UNRESOLVED_CALL, got: $par_unres_msg"
[ ! -e "$TMPDIR/par_unresolved_main.o" ] || fail "par_unresolved_main emitted .o"

# Cross-file parameter, container, return, and record field type checks on BOTH parallel (default) and sequential (--jobs=1) paths
cat > "$TMPDIR/par_s1_mod.lemmy" <<'EOF'
type ParBox { s : String }
def par_take_str(s : String) → Nat { s.length }
def par_take_strs(xs : List[String]) → Nat { xs.length }
def par_read_box(b : ParBox) → Nat { b.s.length }
def par_ret_str() → String { "ok" }
def par_helper_requires(x : Nat) → Nat { x + 1 }
def par_helper_ensures(s : String) → Nat { s.length }
def par_helper_meets(x : Nat) → Nat { x * 2 }
EOF

cat > "$TMPDIR/par_01_cross_arg.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_s1_mod.lemmy"
shell @main() → Int {
  let n = par_take_str(42)
  return Int.ofNat(n)
}
EOF

cat > "$TMPDIR/par_01b_cross_list_arg.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_s1_mod.lemmy"
shell @main() → Int {
  let n = par_take_strs([42])
  return Int.ofNat(n)
}
EOF

cat > "$TMPDIR/par_01c_cross_ret_type.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_s1_mod.lemmy"
shell @main() → Int {
  let n : Nat = par_ret_str()
  return Int.ofNat(n)
}
EOF

cat > "$TMPDIR/par_02_cross_rec_field.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_s1_mod.lemmy"
shell @main() → Int {
  let b = ParBox { s := 42 }
  return Int.ofNat(par_read_box(b))
}
EOF

for par_case in par_01_cross_arg par_01b_cross_list_arg par_01c_cross_ret_type par_02_cross_rec_field; do
  for par_mode in "default" "j1"; do
    par_o="$TMPDIR/${par_case}.${par_mode}.o"
    rm -f "$par_o"
    set +e
    if [ "$par_mode" = "default" ]; then
      par_cmsg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$TMPDIR/${par_case}.lemmy" -o "$par_o" 2>&1)"
      par_crc=$?
    else
      par_cmsg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone --jobs=1 "$TMPDIR/${par_case}.lemmy" -o "$par_o" 2>&1)"
      par_crc=$?
    fi
    set -e
    [ "$par_crc" -eq 7 ] || fail "[$par_case/$par_mode] expected rc=7, got rc=$par_crc: $par_cmsg"
    printf '%s\n' "$par_cmsg" | grep -q "E_TYPE_MISMATCH" \
      || fail "[$par_case/$par_mode] expected E_TYPE_MISMATCH, got: $par_cmsg"
    [ ! -e "$par_o" ] || fail "[$par_case/$par_mode] emitted .o despite rc=$par_crc"
  done
  PASS_NEG=$((PASS_NEG + 1))
done

cat > "$TMPDIR/par_fs_mod.lemmy" <<'EOF'
def par_io_helper() → Unit / { Fs } {
  Fs.print("par_io\n")
}
EOF
cat > "$TMPDIR/par_02b_cross_def_fs.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_fs_mod.lemmy"
def bad_pure_caller() → Unit {
  par_io_helper()
}
shell @main() → Int {
  bad_pure_caller()
  return 0
}
EOF
for par_mode in "default" "j1"; do
  par_o="$TMPDIR/par_02b_cross_def_fs.${par_mode}.o"
  rm -f "$par_o"
  set +e
  if [ "$par_mode" = "default" ]; then
    par_cmsg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$TMPDIR/par_02b_cross_def_fs.lemmy" -o "$par_o" 2>&1)"
    par_crc=$?
  else
    par_cmsg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone --jobs=1 "$TMPDIR/par_02b_cross_def_fs.lemmy" -o "$par_o" 2>&1)"
    par_crc=$?
  fi
  set -e
  [ "$par_crc" -eq 7 ] || fail "[par_02b_cross_def_fs/$par_mode] expected rc=7, got rc=$par_crc: $par_cmsg"
  printf '%s\n' "$par_cmsg" | grep -q "E_CAP_MISSING" \
    || fail "[par_02b_cross_def_fs/$par_mode] expected E_CAP_MISSING, got: $par_cmsg"
  [ ! -e "$par_o" ] || fail "[par_02b_cross_def_fs/$par_mode] emitted .o despite rc=$par_crc"
done
PASS_NEG=$((PASS_NEG + 1))

cat > "$TMPDIR/par_pos_def_fs.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_fs_mod.lemmy"
def ok_io_caller() → Unit / { Fs } {
  par_io_helper()
}
shell @main() → Int {
  ok_io_caller()
  return 0
}
EOF
for par_mode in "default" "j1"; do
  par_o="$TMPDIR/par_pos_def_fs.${par_mode}.o"
  rm -f "$par_o"
  if [ "$par_mode" = "default" ]; then
    par_pmsg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$TMPDIR/par_pos_def_fs.lemmy" -o "$par_o" 2>&1)" \
      || fail "[par_pos_def_fs/$par_mode] rejected valid parallel Fs-row project: $par_pmsg"
  else
    par_pmsg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone --jobs=1 "$TMPDIR/par_pos_def_fs.lemmy" -o "$par_o" 2>&1)" \
      || fail "[par_pos_def_fs/$par_mode] rejected valid parallel Fs-row project: $par_pmsg"
  fi
  [ -s "$par_o" ] || fail "[par_pos_def_fs/$par_mode] did not produce non-empty .o"
done
PASS_POS=$((PASS_POS + 1))

# Positive parallel multi-file control: def names ending in requires/ensures/meets must not break prescan
cat > "$TMPDIR/par_pos_kw_suffix.lemmy" <<'EOF'
include "par_h1.lemmy"
include "par_h2.lemmy"
include "par_h3.lemmy"
include "par_h4.lemmy"
include "par_s1_mod.lemmy"
shell @main() → Int {
  let n = par_helper_requires(1) + par_helper_ensures("ok") + par_helper_meets(3)
  return Int.ofNat(n)
}
EOF
for par_mode in "default" "j1"; do
  par_o="$TMPDIR/par_pos_kw_suffix.${par_mode}.o"
  rm -f "$par_o"
  if [ "$par_mode" = "default" ]; then
    par_pmsg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$TMPDIR/par_pos_kw_suffix.lemmy" -o "$par_o" 2>&1)" \
      || fail "[par_pos_kw_suffix/$par_mode] rejected valid parallel project: $par_pmsg"
  else
    par_pmsg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone --jobs=1 "$TMPDIR/par_pos_kw_suffix.lemmy" -o "$par_o" 2>&1)" \
      || fail "[par_pos_kw_suffix/$par_mode] rejected valid parallel project: $par_pmsg"
  fi
  [ -s "$par_o" ] || fail "[par_pos_kw_suffix/$par_mode] did not produce non-empty .o"
done
PASS_POS=$((PASS_POS + 1))

echo "  PASS: parallel fast-path enforces demand fn gates, shell caps, cross-file types, kw-suffix defs, and unresolved decls"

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

# Explicit opt-in for raw .core requires --allow-unchecked-core AND explicit --trust=mebro
"$LEMMYC" --target=x86_64 --trust=mebro --allow-unchecked-core "$TMPDIR/neg19_raw_core.core" -o "$TMPDIR/pos_core1.o" \
  || fail "--trust=mebro --allow-unchecked-core rejected valid raw .core"
[ -s "$TMPDIR/pos_core1.o" ] || fail "--allow-unchecked-core missing output"
if "$LEMMYC" --target=x86_64 --trust=mebro "$TMPDIR/neg19_raw_core.core" -o "$TMPDIR/pos_core2.o" >/dev/null 2>&1; then
  fail "--trust=mebro alone unexpectedly accepted unchecked raw .core"
fi
[ ! -e "$TMPDIR/pos_core2.o" ] || fail "--trust=mebro emitted output for raw .core"
for bad_auc in "--target=x86_64 --allow-unchecked-core" "--target=x86_64 --trust=verified --allow-unchecked-core" "--emit-core --allow-unchecked-core"; do
  rm -f "$TMPDIR/pos_core_bad.out"
  # shellcheck disable=SC2086
  if "$LEMMYC" $bad_auc "$TMPDIR/neg19_raw_core.core" -o "$TMPDIR/pos_core_bad.out" >/dev/null 2>&1; then
    fail "$bad_auc unexpectedly accepted under --trust=verified"
  fi
  [ ! -e "$TMPDIR/pos_core_bad.out" ] || fail "$bad_auc emitted output"
done
# --allow-unchecked-core --trust=mebro must STILL run lemmyk verification on bad theorems
rm -f "$TMPDIR/bad_cic_auc.o"
set +e
auc_msg="$("$LEMMYC" --target=x86_64 --trust=mebro --allow-unchecked-core "$TMPDIR/bad_cic_def.lemmy" -o "$TMPDIR/bad_cic_auc.o" 2>&1)"
auc_rc=$?
set -e
[ "$auc_rc" -eq 8 ] || fail "--trust=mebro --allow-unchecked-core bad_cic expected rc=8, got rc=$auc_rc: $auc_msg"
[ ! -e "$TMPDIR/bad_cic_auc.o" ] || fail "--allow-unchecked-core emitted output for bad_cic"

expect_accept "valid record literal" "pos06_rec_valid.lemmy" <<'EOF'
type Pt { x : Nat, y : Nat }
def mk() → Pt { Pt { x := 1, y := 2 } }
EOF

cat > "$TMPDIR/pos07_demand_prop_quant.lemmy" <<'EOF'
demand x ≥ 1 ∀ (x : Nat) where x > 0
EOF
dp_msg="$("$LEMMYC" --check-demands --verify-evidence "$TMPDIR/pos07_demand_prop_quant.lemmy" 2>&1)" \
  || fail "valid DemandProp with quant/where rejected: $dp_msg"
printf '%s\n' "$dp_msg" | grep -q "proved=1" || fail "DemandProp quant/where not proved: $dp_msg"
PASS_POS=$((PASS_POS + 1))

cat > "$TMPDIR/pos08_wgsl_sat.lemmy" <<'EOF'
export "main" fn @main(%a : i32, %b : i32) → ret(%r : i32) / {} {
entry:
  %a8 = trunc i32 %a to i8
  %b8 = trunc i32 %b to i8
  %s8 = sadd.sat i8 %a8, %b8
  %r8 = ssub.sat i8 %s8, %b8
  %r32 = zext i8 %r8 to i32
  %s = sadd.sat i32 %a, %b
  %t = ssub.sat i32 %s, %b
  %r = add i32 %t, %r32
  ret(%r)
}
EOF
wgsl_msg="$("$LEMMYC" --target=wgsl --trust=mebro "$TMPDIR/pos08_wgsl_sat.lemmy" -o "$TMPDIR/pos08_wgsl_sat.wgsl" 2>&1)" \
  || fail "WGSL sadd.sat/ssub.sat failed: $wgsl_msg"
grep -q "0x7fffffffu" "$TMPDIR/pos08_wgsl_sat.wgsl" || fail "WGSL i32 sat missing 0x7fffffffu"
grep -q "0x80000000u" "$TMPDIR/pos08_wgsl_sat.wgsl" || fail "WGSL i32 sat missing 0x80000000u"
grep -q "clamp(" "$TMPDIR/pos08_wgsl_sat.wgsl" || fail "WGSL i8 sat missing clamp()"
grep -q -- "-128i, 127i" "$TMPDIR/pos08_wgsl_sat.wgsl" || fail "WGSL i8 sat missing -128i, 127i bounds"
PASS_POS=$((PASS_POS + 1))

expect_accept "valid const fnptr and call.ind" "pos09_fnptr_valid.lemmy" <<'EOF'
fn @good() → ret(%r : i32) / {} {
entry:
  ret(42)
}
fn @call_good() → ret(%r : i32) / {} {
entry:
  %fp = const fnptr () → (i32) @good
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF

cat > "$TMPDIR/pos10_extractvalue_valid.lemmy" <<'EOF'
fn @good() → ret(%r : i32) / {} {
entry:
  ret(42)
}
fn @get_first() → ret(%r : i32) / {} {
entry:
  %s = const {i32, i8} {42, 7}
  %r = extractvalue {i32, i8} %s, 0
  ret(%r)
}
fn @get_fp() → ret(%r : i32) / {} {
entry:
  %s = const {i32, fnptr () → (i32)} {1, @good}
  %fp = extractvalue {i32, fnptr () → (i32)} %s, 1
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF
ev_msg="$("$LEMMYC" --check-demands --verify-evidence "$TMPDIR/pos10_extractvalue_valid.lemmy" 2>&1)" \
  || fail "valid extractvalue rejected by checker: $ev_msg"
PASS_POS=$((PASS_POS + 1))

cat > "$TMPDIR/pos11_spirv_sat.lemmy" <<'EOF'
export "main" fn @main(%a : i32, %b : i32) → ret(%r : i32) / {} {
entry:
  %a8 = trunc i32 %a to i8
  %b8 = trunc i32 %b to i8
  %s8 = sadd.sat i8 %a8, %b8
  %r8 = ssub.sat i8 %s8, %b8
  %r32 = zext i8 %r8 to i32
  %s = sadd.sat i32 %a, %b
  %t = ssub.sat i32 %s, %b
  %r = add i32 %t, %r32
  ret(%r)
}
EOF
spv_msg="$("$LEMMYC" --target=spirv --trust=mebro "$TMPDIR/pos11_spirv_sat.lemmy" -o "$TMPDIR/pos11_spirv_sat.spv" 2>&1)" \
  || fail "SPIR-V sadd.sat/ssub.sat failed: $spv_msg"
[ -s "$TMPDIR/pos11_spirv_sat.spv" ] || fail "SPIR-V sadd.sat/ssub.sat missing output"
if command -v spirv-val >/dev/null 2>&1; then
  spirv-val "$TMPDIR/pos11_spirv_sat.spv" || fail "spirv-val rejected SPIR-V sadd.sat/ssub.sat"
fi
PASS_POS=$((PASS_POS + 1))

# --emit-core under --trust=verified:
# - default (--opt=O1) and --opt=O2 must reject (rc=10, zero output);
# - --opt=O0 on pure Core-SSA within the proved subset succeeds via lower_pure_o0;
# - --trust=mebro succeeds for general modules.
for ec_flags in "--emit-core --trust=verified" "--emit-core --opt=O2 --trust=verified"; do
  rm -f "$TMPDIR/ec_ver.core"
  set +e
  # shellcheck disable=SC2086
  ec_msg="$("$LEMMYC" $ec_flags "$TMPDIR/pos05_thm.lemmy" -o "$TMPDIR/ec_ver.core" 2>&1)"
  ec_rc=$?
  set -e
  [ "$ec_rc" -eq 10 ] || fail "$ec_flags expected rc=10, got rc=$ec_rc: $ec_msg"
  [ ! -e "$TMPDIR/ec_ver.core" ] || fail "$ec_flags emitted output"
done
rm -f "$TMPDIR/ec_ver_o0.core"
ec_vo0="$("$LEMMYC" --emit-core --opt=O0 --trust=verified "$TMPDIR/pos05_thm.lemmy" -o "$TMPDIR/ec_ver_o0.core" 2>&1)" \
  || fail "--emit-core --opt=O0 --trust=verified rejected proved pure-SSA program: $ec_vo0"
[ -s "$TMPDIR/ec_ver_o0.core" ] || fail "--emit-core --opt=O0 --trust=verified missing output"
rm -f "$TMPDIR/ec_mebro.core"
ec_ok="$("$LEMMYC" --emit-core --trust=mebro "$TMPDIR/pos05_thm.lemmy" -o "$TMPDIR/ec_mebro.core" 2>&1)" \
  || fail "--emit-core --trust=mebro rejected valid program: $ec_ok"
[ -s "$TMPDIR/ec_mebro.core" ] || fail "--emit-core --trust=mebro missing output"
# sorry is also rejected under --trust=mebro when emitting (.o or --emit-core)
for sr_flags in "--target=x86_64 --trust=mebro" "--emit-core --trust=mebro"; do
  for sr_file in "$TMPDIR/neg94_sorry_emit.lemmy" "$TMPDIR/neg97_assert_sorry.lemmy"; do
    rm -f "$TMPDIR/sr_out"
    set +e
    # shellcheck disable=SC2086
    sr_msg="$("$LEMMYC" $sr_flags "$sr_file" -o "$TMPDIR/sr_out" 2>&1)"
    sr_rc=$?
    set -e
    [ "$sr_rc" -eq 8 ] || fail "$sr_flags $(basename "$sr_file") expected rc=8, got rc=$sr_rc: $sr_msg"
    [ ! -e "$TMPDIR/sr_out" ] || fail "$sr_flags $(basename "$sr_file") emitted output"
  done
done
PASS_POS=$((PASS_POS + 1))
# --trust=verified accepts proved x86_64 -O0 on pure Core-SSA, and honestly rejects unproved
# O1/O2 and all non-x86_64 targets (rc=10) with zero output.
rm -f "$TMPDIR/proved_x86_o0.o"
v_o0_msg="$("$LEMMYC" --target=x86_64 --opt=O0 --trust=verified "$TMPDIR/pos05_thm.lemmy" -o "$TMPDIR/proved_x86_o0.o" 2>&1)" \
  || fail "--trust=verified --target=x86_64 --opt=O0 rejected proved pure-SSA program: $v_o0_msg"
[ -s "$TMPDIR/proved_x86_o0.o" ] || fail "--trust=verified --target=x86_64 --opt=O0 missing output"
for vt in "x86_64" "aarch64" "spirv" "wgsl"; do
  for vopt in "--opt=O0" "--opt=O1" "--opt=O2"; do
    if [ "$vt" = "x86_64" ] && [ "$vopt" = "--opt=O0" ]; then continue; fi
    rm -f "$TMPDIR/unproved_${vt}.out"
    set +e
    v_msg="$("$LEMMYC" --target="$vt" "$vopt" --trust=verified "$TMPDIR/pos05_thm.lemmy" -o "$TMPDIR/unproved_${vt}.out" 2>&1)"
    v_rc=$?
    set -e
    [ "$v_rc" -eq 10 ] || fail "--trust=verified --target=$vt $vopt expected rc=10, got rc=$v_rc: $v_msg"
    [ ! -e "$TMPDIR/unproved_${vt}.out" ] || fail "--trust=verified --target=$vt $vopt emitted output"
  done
done
# DemandProp unique owner_sym: unrelated fuzzed demand must NOT strip CIC blob from proved demand
cat > "$TMPDIR/pos12_demand_prop_unique_owner.lemmy" <<'EOF'
theorem t() : 1 == 1 by { rfl }
demand (1 == 1) needs proved
demand (x == x) ∀ (x : Nat) needs 🎲(samples := 8, seed := 1)
EOF
dp_u_msg="$("$LEMMYC" --check-demands --verify-evidence "$TMPDIR/pos12_demand_prop_unique_owner.lemmy" 2>&1)" \
  || fail "pos12_demand_prop_unique_owner failed: $dp_u_msg"
printf '%s\n' "$dp_u_msg" | grep -q "total=3 proved=2 fuzzed=1 checked=0 sorry=0 artifacts=3" \
  || fail "pos12_demand_prop_unique_owner expected artifacts=3, got: $dp_u_msg"
expect_accept "valid addr on global and fn" "pos13_addr_valid.lemmy" <<'EOF'
global @g_ok : i32 const = 7
fn @good_cb() → ret(%r : i32) / {} {
entry:
  ret(42)
}
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %gp = addr @g_ok
  %fp = addr @good_cb
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF
PASS_POS=$((PASS_POS + 1))
# --trust=mebro must still run lemmyk kernel verification on user proofs when emitting
set +e
m_msg="$("$LEMMYC" --target=x86_64 --trust=mebro "$TMPDIR/bad_cic_def.lemmy" -o "$TMPDIR/bad_cic_mebro.o" 2>&1)"
m_rc=$?
set -e
[ "$m_rc" -eq 8 ] || fail "--trust=mebro bad_cic expected rc=8, got rc=$m_rc: $m_msg"
[ ! -e "$TMPDIR/bad_cic_mebro.o" ] || fail "--trust=mebro emitted output for bad_cic"
PASS_POS=$((PASS_POS + 1))

# Executable name resolution positives: lowered builtins, constructors (qualified and
# unique-bare), defs as values, closures, list methods, record update, tuple/list/cons
# patterns; proof-only names stay legal in `requires` and `→ Prop` defs.  Run natively.
cat > "$TMPDIR/pos_res01_names.lemmy" <<'EOF'
enum Shape {
  Circle(r : Nat)
  Sq(s : Nat)
  Dot
}
type Pt {
  x : Nat
  y : Nat
}
def area(s : Shape) → Nat {
  match s {
    Shape.Circle(r) ⇒ 3 * r * r
    Sq(a) ⇒ a * a
    Dot ⇒ 0
  }
}
def bump(k : Nat) → Nat
  requires Nat.pred(k) + 1 ≥ 1
{
  k + 1
}
def p_ok(n : Nat) → Prop { Nat.succ(Nat.pred(n)) == n ∨ min(n, 0) == 0 }
def h(xs : List[Nat], o : Option[Nat], m : Map[String, Nat]) → Nat {
  let ys = xs.map(fun (v : Nat) ⇒ v + 1).filter(fun (v : Nat) ⇒ v > 1)
  let n = List.length(ys) + String.length("abc")
  let p = Pt { x := 1, y := 2 }
  let q = { p with x := 3 }
  let r = match o {
    some(v) ⇒ v
    none ⇒ 0
  }
  let k = match Map.lookup(m, "a") {
    some(v) ⇒ v
    none ⇒ 0
  }
  let f = area
  let (a, b) = (q.x, p.y)
  let w = match ys {
    [] ⇒ 0
    hd :: _ ⇒ hd
  }
  n + a + b + r + k + f(Shape.Dot) + area(Shape.Sq(2)) + w + Int.natAbs(-3)
}
shell @main(args : List[String]) → Int / { Alloc } {
  var acc = 0
  for i in 0 .. 3 {
    acc = acc + i
  }
  let o : Option[Nat] = if args.length > 5 then some(1) else none
  let m = Map.insert(Map.empty[String, Nat], "a", 4)
  let res = h([1, 2, 3], o, m)
  return res + acc
}
EOF
pr_msg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$TMPDIR/pos_res01_names.lemmy" -o "$TMPDIR/pos_res01_names.o" 2>&1)" \
  || fail "pos_res01_names rejected valid program: $pr_msg"
"$LD" -static -o "$TMPDIR/pos_res01_names.bin" "$TMPDIR/pos_res01_names.o" \
  || fail "pos_res01_names link failed"
set +e
"$TMPDIR/pos_res01_names.bin" >/dev/null 2>&1
pr_rc=$?
set -e
[ "$pr_rc" -eq 27 ] || fail "pos_res01_names expected exit 27, got $pr_rc"
PASS_POS=$((PASS_POS + 1))
# Lowered Nat/List patterns & expressions, Int.toNat, and Bool & | ^ execute cleanly natively.
cat > "$TMPDIR/pos_res02_lowered_builtins.lemmy" <<'EOF'
def nat_add1(k : Nat) → Nat { Nat.succ(k) }
def nat_add2(k : Nat) → Nat { succ(succ(k)) }
def nat_dec(k : Nat) → Nat {
  match k {
    Nat.zero ⇒ Nat.zero
    Nat.succ(m) ⇒ m
  }
}
def list_hd(xs : List[Nat]) → Nat {
  match xs {
    List.nil ⇒ 0
    List.cons(h, _) ⇒ h
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let a = nat_add1(Nat.zero) + nat_add2(2) + nat_dec(5) + list_hd([7, 8])
  let b = Int.toNat(-5) + Int.toNat(6)
  let c = if (true ^ false) & (true | false) then 1 else 0
  return a + b + c
}
EOF
pr2_msg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$TMPDIR/pos_res02_lowered_builtins.lemmy" -o "$TMPDIR/pos_res02_lowered_builtins.o" 2>&1)" \
  || fail "pos_res02_lowered_builtins rejected valid program: $pr2_msg"
"$LD" -static -o "$TMPDIR/pos_res02_lowered_builtins.bin" "$TMPDIR/pos_res02_lowered_builtins.o" \
  || fail "pos_res02_lowered_builtins link failed"
set +e
"$TMPDIR/pos_res02_lowered_builtins.bin" >/dev/null 2>&1
pr2_rc=$?
set -e
# a = 1 + 4 + 4 + 7 = 16; b = 0 + 6 = 6; c = 1; total = 23
[ "$pr2_rc" -eq 23 ] || fail "pos_res02_lowered_builtins expected exit 23, got $pr2_rc"
PASS_POS=$((PASS_POS + 1))
# Proof-only constructs remain legal inside theorems, demands, and `→ Prop` defs.
cat > "$TMPDIR/pos_res03_proof_only_legal.lemmy" <<'EOF'
def prop_spec(n : Nat) → Prop { Nat.succ(Nat.pred(n)) == n ∨ min(n, max(n, 0)) == n }
theorem t_nat_succ_eq(n : Nat) : Nat.succ(n) == Nat.succ(n) by { rfl }
demand (Nat.pred(k) == Nat.pred(k)) ∀ (k : Nat) needs proved
EOF
pr3_msg="$("$LEMMYC" --check-demands "$TMPDIR/pos_res03_proof_only_legal.lemmy" 2>&1)" \
  || fail "pos_res03_proof_only_legal rejected valid proof-only constructs: $pr3_msg"
PASS_POS=$((PASS_POS + 1))
# Nat - Nat stays Nat (saturating), Int.toNat converts Int -> Nat, Nat widens to Int,
# 0 - 3 stays signed Int, valid String/List methods and record closure-field calls work.
cat > "$TMPDIR/pos_res04_nat_sub_and_methods.lemmy" <<'EOF'
type Cb {
  fn_f : Nat → Nat
}
def add_one(n : Nat) → Nat { n + 1 }
def sub_nat(a : Nat, b : Nat) → Nat { a - b }
shell @main(args : List[String]) → Int / { Alloc } {
  let d : Nat = sub_nat(1, 5)
  let neg_cap : Int = args.length - 10
  let sgn : Int = 0 - 3
  let clamped : Nat = Int.toNat(neg_cap + sgn)
  let s = "hello".slice(0, 2)
  let bs = s.toBytes()
  let ys = [1, 2, 3].map(add_one)
  let cb = Cb { fn_f := add_one }
  return d + clamped + bs.length + ys.length + cb.fn_f(4)
}
EOF
pr4_msg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$TMPDIR/pos_res04_nat_sub_and_methods.lemmy" -o "$TMPDIR/pos_res04_nat_sub_and_methods.o" 2>&1)" \
  || fail "pos_res04_nat_sub_and_methods rejected valid program: $pr4_msg"
"$LD" -static -o "$TMPDIR/pos_res04_nat_sub_and_methods.bin" "$TMPDIR/pos_res04_nat_sub_and_methods.o" \
  || fail "pos_res04_nat_sub_and_methods link failed"
set +e
"$TMPDIR/pos_res04_nat_sub_and_methods.bin" >/dev/null 2>&1
pr4_rc=$?
set -e
# d=0, clamped=0, bs.length=2, ys.length=3, cb.fn_f(4)=5 => total=10
[ "$pr4_rc" -eq 10 ] || fail "pos_res04_nat_sub_and_methods expected exit 10, got $pr4_rc"
PASS_POS=$((PASS_POS + 1))
# BitVec[...] custom fuzz generator defs may call proof/spec helpers u(r)/s(r) (§5.4(2)).
cat > "$TMPDIR/pos_res05_bitvec_gen.lemmy" <<'EOF'
def gen_pos(r : BitVec[64]) → Nat { (u(r) mod 1000) + 1 }
demand (gen_pos(r) ≥ 1) ∀ (r : BitVec[64]) needs proved
EOF
pr5_msg="$("$LEMMYC" --check-demands "$TMPDIR/pos_res05_bitvec_gen.lemmy" 2>&1)" \
  || fail "pos_res05_bitvec_gen rejected valid BitVec generator: $pr5_msg"
PASS_POS=$((PASS_POS + 1))
# The checker's lowered-builtin table must equal lower_core.lemmy's (names and arities):
# a builtin the checker accepts but lowering lacks would compile to a closure call on 0.
lo_bm="$(sed -n '/^def low_hl_build_builtins_map/,/^}/p' lemmyc/lower_core.lemmy \
  | sed -n 's/^ *bm = Map.insert(bm, "\([^"]*\)", ([0-9]*, "[^"]*", \([0-9]*\),.*/\1 \2/p' | LC_ALL=C sort)"
ck_bm="$(sed -n '/^def chk_res_builtin_arities/,/^}/p' lemmyc/check.lemmy \
  | sed -n 's/^ *bm = Map.insert(bm, "\([^"]*\)", \([0-9]*\)).*/\1 \2/p' | LC_ALL=C sort)"
lo_n="$(printf '%s\n' "$lo_bm" | grep -c .)"
[ "$lo_n" -ge 100 ] || fail "builtin-table sync: could not parse low_hl_build_builtins_map ($lo_n entries)"
if [ "$lo_bm" != "$ck_bm" ]; then
  printf '%s\n' "$lo_bm" > "$TMPDIR/bm_lower.txt"
  printf '%s\n' "$ck_bm" > "$TMPDIR/bm_check.txt"
  fail "builtin-table sync: check.lemmy chk_res_builtin_arities differs from lower_core.lemmy low_hl_build_builtins_map: $(diff "$TMPDIR/bm_lower.txt" "$TMPDIR/bm_check.txt" | tr '\n' ' ')"
fi
PASS_POS=$((PASS_POS + 1))

# Fail-closed TrustMode.Verified regression tests:
# 1. Multi-file project (>=4 includes, eligible for parallel project compile & sharding)
#    must NEVER be hijacked into parallel/sharded unproved codegen under --trust=verified.
cat > "$TMPDIR/tv_h1.lemmy" <<'EOF'
def tv_f1(x : Nat) → Nat { x + 1 }
EOF
cat > "$TMPDIR/tv_h2.lemmy" <<'EOF'
def tv_f2(x : Nat) → Nat { x + 2 }
EOF
cat > "$TMPDIR/tv_h3.lemmy" <<'EOF'
def tv_f3(x : Nat) → Nat { x + 3 }
EOF
cat > "$TMPDIR/tv_h4.lemmy" <<'EOF'
def tv_f4(x : Nat) → Nat { x + 4 }
EOF
cat > "$TMPDIR/tv_main.lemmy" <<'EOF'
include "tv_h1.lemmy"
include "tv_h2.lemmy"
include "tv_h3.lemmy"
include "tv_h4.lemmy"
shell @main(args : List[String]) → Int / { Alloc } {
  return tv_f1(1) + tv_f2(2) + tv_f3(3) + tv_f4(4)
}
EOF
for tv_flags in \
  "--target=x86_64 --opt=O0 --trust=verified" \
  "--target=x86_64 --opt=O0 --trust=verified --jobs=4" \
  "--target=x86_64 --opt=O1 --trust=verified --jobs=4" \
  "--target=x86_64 --opt=O0 --trust=verified --shard=0/2" \
  "--target=x86_64 --opt=O0 --trust=verified --coverage"
do
  rm -f "$TMPDIR/tv_mf.o"
  set +e
  # shellcheck disable=SC2086
  tv_msg="$("$LEMMYC" $tv_flags "$TMPDIR/tv_main.lemmy" -o "$TMPDIR/tv_mf.o" 2>&1)"
  tv_rc=$?
  set -e
  [ "$tv_rc" -eq 10 ] || fail "multi-file $tv_flags expected rc=10, got rc=$tv_rc: $tv_msg"
  [ ! -e "$TMPDIR/tv_mf.o" ] || fail "multi-file $tv_flags emitted output"
done
PASS_NEG=$((PASS_NEG + 1))

# Same multi-file project succeeds under --trust=mebro --opt=O0 --jobs=4 --standalone and exits 20.
tv_ok_msg="$("$LEMMYC" --target=x86_64 --opt=O0 --trust=mebro --jobs=4 --standalone "$TMPDIR/tv_main.lemmy" -o "$TMPDIR/tv_mf_ok.o" 2>&1)" \
  || fail "multi-file --trust=mebro --opt=O0 --jobs=4 failed: $tv_ok_msg"
"$LD" -static -o "$TMPDIR/tv_mf_ok.bin" "$TMPDIR/tv_mf_ok.o" || fail "tv_mf_ok link failed"
set +e
"$TMPDIR/tv_mf_ok.bin" >/dev/null 2>&1
tv_ok_rc=$?
set -e
[ "$tv_ok_rc" -eq 20 ] || fail "tv_mf_ok expected exit 20, got $tv_ok_rc"
PASS_POS=$((PASS_POS + 1))

# 2. Direct internal API regression harness verifying all fail-closed TrustMode.Verified gates
#    in opt.lemmy, backend_x86_64.lemmy (emit_x86_64_shard), and elf64.lemmy (elf64_emit_chunked_checked).
cat > "$TMPDIR/pos_verified_failclosed.lemmy" <<EOF
include "$ROOT/lemmyc/ir.lemmy"
include "$ROOT/lemmyc/opt.lemmy"
include "$ROOT/lemmyc/elf64.lemmy"
include "$ROOT/lemmyc/backend_x86_64_o0.lemmy"
include "$ROOT/lemmyc/backend_x86_64.lemmy"
include "$ROOT/lemmyc/backend_aarch64.lemmy"
include "$ROOT/lemmyc/backend_spirv.lemmy"
include "$ROOT/lemmyc/backend_wgsl.lemmy"
include "$ROOT/lemmyc/evidence.lemmy"
include "$ROOT/lemmyc/kernel.lemmy"
include "$ROOT/lemmyc/ast.lemmy"
include "$ROOT/lemmyc/lex.lemmy"
include "$ROOT/lemmyc/io.lemmy"
include "$ROOT/lemmyc/parse.lemmy"
include "$ROOT/lemmyc/forms.lemmy"
include "$ROOT/lemmyc/check.lemmy"
include "$ROOT/lemmyc/prover.lemmy"
include "$ROOT/lemmyc/runtime_core.lemmy"
include "$ROOT/lemmyc/lower_core.lemmy"
include "$ROOT/lemmyc/cli.lemmy"

def tv_is_compile_err(r : CompileResult) → Bool {
  match r {
    CompileResult.Err(_)    ⇒ true
    CompileResult.Ok(_, _)  ⇒ false
  }
}

def tv_is_res_err(r : Result[List[Nat], String]) → Bool {
  match r {
    Result.Err(_) ⇒ true
    Result.Ok(_)  ⇒ false
  }
}

shell @main(args : List[String]) → Int / { Alloc } {
  let ok_fn = FnDecl {
    name := "@main",
    export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default,
    params := [],
    results := [CoreType.I32],
    blocks := [Block {
      label := "entry",
      params := [],
      cold := false,
      instrs := [],
      term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 42))])
    }]
  }
  let ok_mod = make_ir_module(CoreProgram { globals := [], fns := [ok_fn], externs := [], arch_defs := [] })
  let o0_ver = { default_build_opts(Target.X86_64) with opt := OptLevel.O0, trust := TrustMode.Verified, standalone_exec := true }
  let o0_meb = { o0_ver with trust := TrustMode.Mebro }

  ; A. opt.lemmy opt-aware backend naming & honest Proved/Fuzzed evidence tiers
  if opt_backend_name(Target.X86_64, OptLevel.O0) ≠ "emit_x86_64_o0" { return 1 }
  if opt_backend_name(Target.X86_64, OptLevel.O1) ≠ "emit_x86_64" { return 2 }
  if opt_backend_name(Target.X86_64, OptLevel.O2) ≠ "emit_x86_64" { return 3 }
  if opt_backend_name(Target.Aarch64, OptLevel.O0) ≠ "emit_aarch64" { return 4 }
  if opt_pass_evidence("lower_pure_o0") ≠ PassEvidence.Proved { return 5 }
  if opt_pass_evidence("emit_x86_64_o0") ≠ PassEvidence.Proved { return 5 }
  if opt_pass_evidence("lower_core") ≠ PassEvidence.Fuzzed { return 5 }
  if opt_pass_evidence("emit_x86_64") ≠ PassEvidence.Fuzzed { return 5 }
  if ¬opt_pass_allowed(TrustMode.Verified, "lower_pure_o0") { return 6 }
  if opt_pass_allowed(TrustMode.Verified, "lower_core") { return 6 }
  if ¬opt_backend_allowed(TrustMode.Verified, "emit_x86_64_o0") { return 6 }
  if opt_backend_allowed(TrustMode.Verified, "emit_x86_64") { return 6 }
  if ¬opt_backend_allowed(TrustMode.Mebro, "emit_x86_64_o0") { return 7 }
  let cm_ok = match compile_module(ok_mod, o0_ver) {
    CompileResult.Ok(bs, ps) ⇒ bs.length > 0 ∧ ps == ["emit_x86_64_o0"]
    CompileResult.Err(_)     ⇒ false
  }
  let cm_o1_err = tv_is_compile_err(compile_module(ok_mod, { o0_ver with opt := OptLevel.O1 }))
  if (¬cm_ok) ∨ (¬cm_o1_err) { return 8 }

  ; B. emit_x86_64_shard: proved-subset O0 canonical module succeeds under TrustMode.Verified
  let direct_ok = match emit_x86_64(ok_mod, o0_ver) {
    CompileResult.Ok(bs, ps) ⇒ bs.length > 0 ∧ ps == ["emit_x86_64_o0"]
    CompileResult.Err(_)     ⇒ false
  }
  if ¬direct_ok { return 9 }

  ; C. emit_x86_64_shard: O1/O2, sharding, and coverage MUST fail closed under TrustMode.Verified
  if ¬tv_is_compile_err(emit_x86_64(ok_mod, { o0_ver with opt := OptLevel.O1 })) { return 10 }
  if ¬tv_is_compile_err(emit_x86_64(ok_mod, { o0_ver with opt := OptLevel.O2 })) { return 11 }
  if ¬tv_is_compile_err(emit_x86_64_shard(ok_mod, o0_ver, 0, 2)) { return 12 }
  if ¬tv_is_compile_err(emit_x86_64_shard(ok_mod, o0_ver, 1, 1)) { return 13 }
  if ¬tv_is_compile_err(emit_x86_64(ok_mod, ir_with_shard(o0_ver, 0, 2))) { return 14 }
  if ¬tv_is_compile_err(emit_x86_64(ok_mod, { o0_ver with features := Set.insert(o0_ver.features, "__lemmy_coverage") })) { return 15 }

  ; D. emit_x86_64_shard: non-proved-subset module, syscall/cov externs, threads, FMA, globals fail closed
  let non_sub_mod = make_ir_module(CoreProgram {
    globals := [],
    fns := [FnDecl {
      name := "@main",
      export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
      inline_hint := InlineHint.Default,
      params := [],
      results := [CoreType.I32],
      blocks := [
        Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Jmp("b1", []) },
        Block { label := "b1", params := [], cold := false, instrs := [Instr.Alloca("%q", CoreType.I64, 8)], term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 0))]) }
      ]
    }],
    externs := [],
    arch_defs := []
  })
  if ¬tv_is_compile_err(emit_x86_64(non_sub_mod, o0_ver)) { return 16 }
  if tv_is_compile_err(emit_x86_64(non_sub_mod, o0_meb)) { return 17 }

  let sys_mod = make_ir_module(CoreProgram {
    globals := [],
    fns := [ok_fn],
    externs := [ExternDecl { name := "@sys_w", is_c := false, extern_sym := "write", params := [Param { name := "%a", ty := CoreType.I64 }], results := [CoreType.I64] }],
    arch_defs := []
  })
  if ¬tv_is_compile_err(emit_x86_64(sys_mod, o0_ver)) { return 18 }

  let cov_ext_mod = make_ir_module(CoreProgram {
    globals := [],
    fns := [ok_fn],
    externs := [ExternDecl { name := "@cov_r", is_c := true, extern_sym := "__lemmy_cov_reset", params := [], results := [] }],
    arch_defs := []
  })
  if ¬tv_is_compile_err(emit_x86_64(cov_ext_mod, o0_ver)) { return 19 }

  let thr_mod = make_ir_module(CoreProgram {
    globals := [],
    fns := [FnDecl {
      name := "@main",
      export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
      inline_hint := InlineHint.Default,
      params := [],
      results := [CoreType.I32],
      blocks := [Block {
        label := "entry", params := [], cold := false,
        instrs := [Instr.ThreadSpawn("%t", Operand.Lit(CoreType.I64, Val.Bits(64, 0)), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))],
        term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 0))])
      }]
    }],
    externs := [],
    arch_defs := []
  })
  if ¬tv_is_compile_err(emit_x86_64(thr_mod, o0_ver)) { return 20 }

  let fma_mod = make_ir_module(CoreProgram {
    globals := [],
    fns := [FnDecl {
      name := "@main",
      export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
      inline_hint := InlineHint.Default,
      params := [],
      results := [CoreType.I32],
      blocks := [Block {
        label := "entry", params := [], cold := false,
        instrs := [Instr.FhwFma("%f", CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 0)), Operand.Lit(CoreType.F64, Val.Bits(64, 0)), Operand.Lit(CoreType.F64, Val.Bits(64, 0)))],
        term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 0))])
      }]
    }],
    externs := [],
    arch_defs := []
  })
  if ¬tv_is_compile_err(emit_x86_64(fma_mod, o0_ver)) { return 21 }

  let glob_mod = make_ir_module(CoreProgram {
    globals := [GlobalDecl { name := "@g", ty := CoreType.I64, writable := false, align_opt := 8, init_val := Val.Bits(64, 7), sym_refs := [] }],
    fns := [ok_fn],
    externs := [],
    arch_defs := []
  })
  if ¬tv_is_compile_err(emit_x86_64(glob_mod, o0_ver)) { return 22 }

  ; E. elf64_emit_chunked_checked: canonical succeeds bit-exactly; every fallback trigger fails closed under Verified
  let sym_ok = ElfSymbol { name := "f0", bind := ElfBind.Global, sym_type := ElfSymType.Func, section := ElfSection.Text, value := 0, size := 1 }
  let canon_exp = elf64_emit_o0_canon(elf_em_x86_64(), [195], [sym_ok], [])
  let canon_got = match elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 1, [], 0, 16, [], 0, 16, 0, 16, [[sym_ok]], [], TrustMode.Verified) {
    Result.Ok(bs) ⇒ bs == canon_exp
    Result.Err(_) ⇒ false
  }
  if ¬canon_got { return 23 }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_aarch64(), [[195]], 1, [], 0, 16, [], 0, 16, 0, 16, [[sym_ok]], [], TrustMode.Verified)) { return 24 }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 1, [[1]], 1, 16, [], 0, 16, 0, 16, [[sym_ok]], [], TrustMode.Verified)) { return 25 }
  if tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 1, [[1]], 1, 16, [], 0, 16, 0, 16, [[sym_ok]], [], TrustMode.Mebro)) { return 26 }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 1, [], 0, 16, [[1]], 1, 16, 0, 16, [[sym_ok]], [], TrustMode.Verified)) { return 27 }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 1, [], 0, 16, [], 0, 16, 8, 16, [[sym_ok]], [], TrustMode.Verified)) { return 28 }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 1, [], 0, 32, [], 0, 16, 0, 16, [[sym_ok]], [], TrustMode.Verified)) { return 29 }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 65537, [], 0, 16, [], 0, 16, 0, 16, [[sym_ok]], [], TrustMode.Verified)) { return 30 }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 2, [], 0, 16, [], 0, 16, 0, 16, [[sym_ok]], [], TrustMode.Verified)) { return 31 }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 1, [], 0, 16, [], 0, 16, 0, 16, [[sym_ok, sym_ok]], [], TrustMode.Verified)) { return 32 }
  let bad_rel = ElfReloc { section := ElfSection.Data, offset := 0, sym_name := "f0", reloc_type := elf_r_x86_64_64(), addend := 0 }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 1, [], 0, 16, [], 0, 16, 0, 16, [[sym_ok]], [[bad_rel]], TrustMode.Verified)) { return 33 }
  var many_syms : List[ElfSymbol] = []
  for i in 0 .. 65 {
    many_syms = many_syms ++ [ElfSymbol { name := "s" ++ ir_nat_to_string(i), bind := ElfBind.Local, sym_type := ElfSymType.Func, section := ElfSection.Text, value := 0, size := 1 }]
  }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 1, [], 0, 16, [], 0, 16, 0, 16, [many_syms], [], TrustMode.Verified)) { return 34 }
  var many_rels : List[ElfReloc] = []
  for i in 0 .. 65 {
    many_rels = many_rels ++ [ElfReloc { section := ElfSection.Text, offset := 0, sym_name := "f0", reloc_type := elf_r_x86_64_plt32(), addend := 0 - 4 }]
  }
  if ¬tv_is_res_err(elf64_emit_chunked_checked(elf_em_x86_64(), [[195]], 1, [], 0, 16, [], 0, 16, 0, 16, [[sym_ok]], [many_rels], TrustMode.Verified)) { return 35 }

  ; F. cli.lemmy: parallel project compile, eff_jobs, sharded prescan, and parallel compile all stay single-shard under Verified
  let fork_host = CliHostOps {
    read_text    := fun (p : String) ⇒ some("include \"a.lemmy\"\ninclude \"b.lemmy\"\ninclude \"c.lemmy\"\ninclude \"d.lemmy\"\n"),
    read_bytes   := fun (p : String) ⇒ none,
    write_bytes  := fun (p : String, bs : List[Nat]) ⇒ false,
    write_text   := fun (p : String, s : String) ⇒ false,
    str_slice    := fun (s : String, lo : Nat, hi : Nat) ⇒ String.fromBytes(String.toBytes(s).slice(lo, hi)),
    compile_fn   := fun (m : IrModule, bo : BuildOpts) ⇒
      if ir_parse_shard_opts(bo).2 > 1 ∨ ("__lemmy_sharded" ∈ bo.features) then
        CompileResult.Err("unexpected sharded opts under verified")
      else
        emit_x86_64(m, bo),
    verify_ev_fn := fun (bs : List[Nat], eh : Option[List[Nat]]) ⇒ Result.Ok("ok"),
    merge_objs   := fun (objs : List[List[Nat]]) ⇒ Result.Err("merge_objs must not run under verified"),
    fork_fn      := fun (u : Nat) ⇒ 999999,
    waitpid_fn   := fun (pid : Int) ⇒ 256,
    unlink_fn    := fun (p : String) ⇒ 0,
    execve_fn    := fun (p : String, av : List[String]) ⇒ -1,
    exit_fn      := fun (code : Int) ⇒ code,
    can_fork     := true
  }
  let base_cli = cli_default_opts()
  let ver_opts_j4 = { base_cli with inputs := ["root.lemmy"], opt_level := "O0", trust_mode := "verified", jobs := 4 }
  let ver_opts_j0 = { ver_opts_j4 with jobs := 0 }
  let meb_opts_j4 = { ver_opts_j4 with trust_mode := "mebro" }
  let meb_opts_j0 = { ver_opts_j0 with trust_mode := "mebro" }
  if cli_choose_eff_jobs(ver_opts_j4, fork_host, 1024) ≠ 1 { return 36 }
  if cli_choose_eff_jobs(ver_opts_j0, fork_host, 1024) ≠ 1 { return 37 }
  if cli_choose_eff_jobs(meb_opts_j4, fork_host, 1024) ≠ 4 { return 38 }
  if cli_choose_eff_jobs(meb_opts_j0, fork_host, 1024) ≠ 32 { return 39 }
  if cli_try_parallel_project_compile(ver_opts_j4, o0_ver, fork_host, "/tmp/never.o") { return 40 }
  let par_ok = match cli_compile_parallel(ok_mod, o0_ver, ver_opts_j4, fork_host, 4) {
    Result.Ok(bs) ⇒ bs.length > 0
    Result.Err(_) ⇒ false
  }
  if ¬par_ok { return 41 }
  let tiny_src = "def f(x : Nat) → Nat { x + 1 }\nshell @main(args : List[String]) → Int / { Alloc } { return f(1) }\n"
  let ptabs = parse_build_tables()
  let ps_stub_host = {
    fork_host with
    compile_fn := fun (m : IrModule, bo : BuildOpts) ⇒
      if ir_parse_shard_opts(bo).2 > 1 ∨ ("__lemmy_sharded" ∈ bo.features) then
        CompileResult.Err("unexpected sharded opts under verified")
      else
        CompileResult.Ok([77], ["stub"])
  }
  let ps_check = match parse_file_with_tables("tiny.lemmy", tiny_src, ptabs) {
    Result.Err(_) ⇒ 1
    Result.Ok(af) ⇒
      match chk_program_for_target_opts([af], 64, false, false) {
        Result.Err(_) ⇒ 2
        Result.Ok(cp) ⇒ {
          let ps_ver = low_program_prescan(cp, Map.empty[Nat, FactState], o0_ver)
          let o0_meb = { o0_ver with trust := TrustMode.Mebro }
          let ps = low_program_prescan(cp, Map.empty[Nat, FactState], o0_meb)
          if ps_ver.can_shard ∨ ¬ps.can_shard then 3
          else {
            let r_stub = match cli_compile_sharded_prescan(ps, o0_ver, ver_opts_j4, ps_stub_host, 4) {
              Result.Ok(bs) ⇒ bs == [77]
              Result.Err(_) ⇒ false
            }
            let r_real = match cli_compile_sharded_prescan(ps, o0_ver, ver_opts_j4, fork_host, 4) {
              Result.Err(msg) ⇒ msg == "x86_64: trust=verified rejects unproved syscall stubs"
              Result.Ok(_)    ⇒ false
            }
            if ¬r_stub then 4 else if ¬r_real then 5 else 0
          }
        }
      }
  }
  if ps_check ≠ 0 { return 41 + ps_check }

  return 0
}
EOF
tv_h_msg="$("$LEMMYC" --target=x86_64 --trust=mebro --standalone "$TMPDIR/pos_verified_failclosed.lemmy" -o "$TMPDIR/pos_verified_failclosed.o" 2>&1)" \
  || fail "pos_verified_failclosed compile failed: $tv_h_msg"
"$LD" -static -o "$TMPDIR/pos_verified_failclosed.bin" "$TMPDIR/pos_verified_failclosed.o" \
  || fail "pos_verified_failclosed link failed"
set +e
"$TMPDIR/pos_verified_failclosed.bin" >/dev/null 2>&1
tv_h_rc=$?
set -e
[ "$tv_h_rc" -eq 0 ] || fail "pos_verified_failclosed failed assertion #$tv_h_rc"
PASS_POS=$((PASS_POS + 1))

# Surface 1 positive controls
expect_accept "p19 valid saturating var sub assign on Nat" "pos_s1_p19_var_sub_assign_nat.lemmy" <<'EOF'
def sub_assign_nat() → Nat {
  var x : Nat = 0
  x -= 5
  x
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let n : Nat = sub_assign_nat()
  if n < 0 then 99 else Int.ofNat(n)
}
EOF

expect_accept "valid strictly decreasing while loop" "pos_s1_while_dec_valid.lemmy" <<'EOF'
def count_down(n0 : Nat) → Nat {
  var n = n0
  while n > 0 decreases n {
    n = n - 1
  }
  n
}
EOF

expect_accept "valid mutually recursive pure defs with decreases" "pos_s1_mutual_rec_with_dec.lemmy" <<'EOF'
def is_even_m(n : Nat) → Bool
  decreases n
{
  if n == 0 then true else is_odd_m(n - 1)
}
def is_odd_m(n : Nat) → Bool
  decreases n
{
  if n == 0 then false else is_even_m(n - 1)
}
EOF

expect_accept "valid def requires with satisfied argument" "pos_s1_def_req_satisfied.lemmy" <<'EOF'
def need_pos(k : Nat) → Nat requires k > 0 { k }
def ok_call() → Nat { need_pos(5) }
EOF

expect_accept "valid foldl, containers, generic def, and SSA" "pos_s1_foldl_containers_generic_ssa.lemmy" <<'EOF'
def sum_list(xs : List[Nat]) → Nat {
  xs.foldl(fun (a : Nat, x : Nat) ⇒ a + x, 0)
}
def id_gen static (T : VType) (x : T) → T { x }
def use_id() → Nat { id_gen[Nat](42) }
def use_containers(xs : List[Nat], p : (String × Nat)) → Nat {
  let (s, n) = p
  let o : Option[Nat] = some(n)
  match o {
    some(v) ⇒ v + s.length + xs.length + sum_list(xs) + use_id()
    none    ⇒ 0
  }
}
fn @ok_ssa(%a : i64, %b : i64) → ret(%r : i64) / {} {
entry:
  %s = add i64 %a, %b
  %c = icmp eq i64 %s, 0
  br %c, bb1(), bb2()
bb1:
  ret(1)
bb2:
  ret(%s)
}
EOF

expect_accept "valid def with explicit / { Fs } row" "pos_s1_def_fs_row.lemmy" <<'EOF'
def log_io(s : String) → Unit / { Fs } {
  Fs.print(s)
}
def log_wrap(s : String) → Unit / { Fs } {
  log_io(s)
}
shell @main(args : List[String]) → Int / { Alloc, Fs } {
  let _ = args
  log_wrap("ok\n")
  0
}
EOF

expect_accept "valid clean export C function" "pos_export_c_clean.lemmy" <<'EOF'
export "C" "ok_c" fn @ok_c(%a : i32) → (i32) {
entry:
  %r = add i32 %a, 1
  ret(%r)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @ok_c(41)
  ret(%r)
}
EOF

expect_accept "valid wrapped i32 ret ensures == 0" "pos_wrap_ret_zero.lemmy" <<'EOF'
fn @ret_wrap_ok() → ret(%r : i32)
  ensures (u(%r) == 0)
{
entry:
  ret(4294967296)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @ret_wrap_ok()
  ret(%r)
}
EOF

expect_accept "valid switch negative case wrapped unsigned hyp" "pos_switch_neg_wrapped.lemmy" <<'EOF'
export "main" fn @main() → (i32) {
entry:
  %x = const i32 4294967295
  switch i32 %x, default bb0(), [ -1 : bb1() ]
bb0():
  ret(0)
bb1():
  assert (u(%x) == 4294967295)
  ret(1)
}
EOF

expect_accept "valid terminating total fn with decreases" "pos_total_fn_dec.lemmy" <<'EOF'
total fn @countdown(%n : i32) → (i32)
  decreases (u(%n))
{
entry:
  %pos = icmp ugt i32 %n, 0
  br %pos, step(), done()
done():
  ret(0)
step():
  %m = sub.nuw i32 %n, 1
  %r = call @countdown(%m)
  ret(%r)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @countdown(5)
  ret(%r)
}
EOF

echo "  PASS: $PASS_POS positive tests accepted"

# 3. End-to-end --trust=verified --opt=O0 --standalone positive native execution + lemmyi parity,
#    and complete fail-closed negative matrix (zero .o emitted on every negative case).
LEMMY0_REF="${LEMMY0_REF:-$ROOT/build/lemmy0-tables}"
run_verified_e2e_pos() {
  vp_label="$1"
  vp_file="$TMPDIR/$2"
  vp_want_rc="$3"
  vp_min_art="$4"
  cat > "$vp_file"
  vp_chk="$("$LEMMYC" --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented --trust=verified --opt=O0 "$vp_file" 2>&1)" \
    || fail "verified E2E pos [$vp_label] check-demands failed: $vp_chk"
  if [ "$vp_min_art" -gt 0 ]; then
    vp_art="$(printf '%s\n' "$vp_chk" | sed -n 's/.*evidence verified: \([0-9][0-9]*\) artifacts ok.*/\1/p' | tail -n 1)"
    [ -n "$vp_art" ] && [ "$vp_art" -ge "$vp_min_art" ] \
      || fail "verified E2E pos [$vp_label] expected >=$vp_min_art lemmyk artifacts, got: $vp_chk"
  fi
  rm -f "${vp_file}.o" "${vp_file}.bin" "${vp_file}.core"
  vp_cmsg="$("$LEMMYC" --target=x86_64 --opt=O0 --trust=verified --standalone "$vp_file" -o "${vp_file}.o" 2>&1)" \
    || fail "verified E2E pos [$vp_label] compile failed: $vp_cmsg"
  [ -s "${vp_file}.o" ] || fail "verified E2E pos [$vp_label] missing .o"
  "$LD" -static -o "${vp_file}.bin" "${vp_file}.o" \
    || fail "verified E2E pos [$vp_label] ld.lld link failed"
  set +e
  "${vp_file}.bin" >/dev/null 2>&1
  vp_nat_rc=$?
  set -e
  [ "$vp_nat_rc" -eq "$vp_want_rc" ] \
    || fail "verified E2E pos [$vp_label] native exit=$vp_nat_rc, want $vp_want_rc"
  vp_ecmsg="$("$LEMMYC" --target=x86_64 --opt=O0 --trust=verified --emit-core "$vp_file" -o "${vp_file}.core" 2>&1)" \
    || fail "verified E2E pos [$vp_label] --emit-core failed: $vp_ecmsg"
  if [ -x "$LEMMY0_REF" ]; then
    set +e
    "$LEMMY0_REF" --rc11 "${vp_file}.core" >/dev/null 2>&1
    vp_li_rc=$?
    set -e
    [ "$vp_li_rc" -eq "$vp_nat_rc" ] \
      || fail "verified E2E pos [$vp_label] lemmyi exit=$vp_li_rc != native exit=$vp_nat_rc"
  fi
  PASS_POS=$((PASS_POS + 1))
}

run_verified_e2e_pos "ret42" "ver_e2e_pos1_ret42.lemmy" 42 0 <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF

run_verified_e2e_pos "multi-fn+branch+select+umin+switch+sext" "ver_e2e_pos2_multi_ops.lemmy" 42 0 <<'EOF'
fn @compute(%a : i32, %b : i32) → ret(%r : i32) / {} {
entry:
  %m = umin i32 %a, %b
  %is_lt = icmp ult i32 %m, 20
  %s = select i1 %is_lt, i32 10, 30
  %wide = sext i32 %s to i64
  %narrow = trunc i64 %wide to i32
  %eq = icmp eq i32 %narrow, 10
  br %eq, low(), hi()
low:
  switch i32 %m, default fallback(), [ 12 : hit() ]
hi:
  ret(0)
hit:
  %ans = add i32 %narrow, 32
  ret(%ans)
fallback:
  ret(99)
}
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %r = call @compute(12, 50)
  ret(%r)
}
EOF

run_verified_e2e_pos "stack alloca+store+load with lemmyk Writable/Readable" "ver_e2e_pos3_alloca_rw.lemmy" 42 6 <<'EOF'
export "main" fn @main() → ret(%ans : i32) / {} {
entry:
  %p = alloca i32 as %s
  jmp wr() lin (%s)
wr() lin (%fs : FrameSlot %frame %p i32 4):
  store i32 40, %p using %fs as %s1
  jmp rd() lin (%s1)
rd() lin (%s2 : (%p ↦ i32 40) ∗ SlotAnchor %frame %p i32 4):
  %v = load i32, %p using %s2
  %ans = add i32 %v, 2
  jmp to_u(%ans) lin (%s2)
to_u(%a : i32) lin (%s3 : (%p ↦ i32 ?) ∗ SlotAnchor %frame %p i32 4):
  jmp done(%a) lin (%s3)
done(%res : i32) lin (%f2 : FrameSlot %frame %p i32 4):
  ret(%res)
}
EOF

run_verified_e2e_neg() {
  vn_label="$1"
  vn_flags="$2"
  vn_file="$TMPDIR/$3"
  cat > "$vn_file"
  rm -f "${vn_file}.o"
  set +e
  # shellcheck disable=SC2086
  vn_msg="$("$LEMMYC" $vn_flags "$vn_file" -o "${vn_file}.o" 2>&1)"
  vn_rc=$?
  set -e
  [ "$vn_rc" -ne 0 ] || fail "verified E2E neg [$vn_label] unexpectedly accepted: $vn_msg"
  [ ! -e "${vn_file}.o" ] || fail "verified E2E neg [$vn_label] emitted output .o"
  PASS_NEG=$((PASS_NEG + 1))
}

V_BASE="--target=x86_64 --opt=O0 --trust=verified --standalone"
run_verified_e2e_neg "HL def/shell" "$V_BASE" "ver_neg01_hl.lemmy" <<'EOF'
def add1(x : Nat) → Nat { x + 1 }
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  return Int.ofNat(add1(41))
}
EOF
run_verified_e2e_neg "--opt=O1" "--target=x86_64 --opt=O1 --trust=verified --standalone" "ver_neg02_o1.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "--opt=O2" "--target=x86_64 --opt=O2 --trust=verified --standalone" "ver_neg03_o2.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "--target=aarch64" "--target=aarch64 --opt=O0 --trust=verified --standalone" "ver_neg04_a64.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "--target=spirv" "--target=spirv --opt=O0 --trust=verified" "ver_neg05_spv.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "--target=wgsl" "--target=wgsl --opt=O0 --trust=verified" "ver_neg06_wgsl.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "subset: udiv" "$V_BASE" "ver_neg07_udiv.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %r = udiv i32 84, 2
  ret(%r)
}
EOF
run_verified_e2e_neg "subset: i8" "$V_BASE" "ver_neg08_i8.lemmy" <<'EOF'
fn @id8(%x : i8) → ret(%r : i8) / {} {
entry:
  ret(%x)
}
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %b = call @id8(42)
  %r = zext i8 %b to i32
  ret(%r)
}
EOF
run_verified_e2e_neg "subset: global" "$V_BASE" "ver_neg09_global.lemmy" <<'EOF'
global @g : i32 const = 42
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "subset: extern" "$V_BASE" "ver_neg10_extern.lemmy" <<'EOF'
extern "C" "abs" fn @c_abs(%x : i32) → (i32)
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "subset: >6 params" "$V_BASE" "ver_neg11_7params.lemmy" <<'EOF'
fn @s7(%a : i32, %b : i32, %c : i32, %d : i32, %e : i32, %f : i32, %g : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %a, %g
  ret(%r)
}
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %r = call @s7(1, 2, 3, 4, 5, 6, 41)
  ret(%r)
}
EOF
run_verified_e2e_neg "--coverage" "$V_BASE --coverage" "ver_neg12_cov.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "--shard=0/2" "$V_BASE --shard=0/2" "ver_neg13_shard.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "--fuzz" "$V_BASE --fuzz" "ver_neg14_fuzz.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "--facts=any" "$V_BASE --facts=any" "ver_neg15_facts_any.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "warn ⚠️" "$V_BASE" "ver_neg16_warn.lemmy" <<'EOF'
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %r = udiv i32 10, 0 ⚠️
  ret(%r)
}
EOF
run_verified_e2e_neg "sorry" "$V_BASE" "ver_neg17_sorry.lemmy" <<'EOF'
theorem bad_v() : 0 == 1 by { sorry("x") }
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "needs 🎲" "$V_BASE" "ver_neg18_needs_fuzz.lemmy" <<'EOF'
demand (x == x) ∀ (x : Nat) needs 🎲(samples := 8, seed := 1)
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "unimplemented demand fn" "$V_BASE" "ver_neg19_unimpl_demand.lemmy" <<'EOF'
demand fn @ghost_fn() → ret(%r : i32) / {}
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
run_verified_e2e_neg "export main with lin" "$V_BASE" "ver_neg20_main_lin.lemmy" <<'EOF'
export "main" fn @main() lin (%r : null ↦ i32 0) → ret(%rc : i32) lin (%o : null ↦ i32 0) / {} {
entry:
  ret(0) lin (%r)
}
EOF
run_verified_e2e_neg "export main with requires" "$V_BASE" "ver_neg21_main_req.lemmy" <<'EOF'
export "main" fn @main() → ret(%rc : i32) / {} requires (0 == 1) {
entry:
  ret(0)
}
EOF
run_verified_e2e_neg "lower downgrade" "$V_BASE" "ver_neg22_lower_downgrade.lemmy" <<'EOF'
fn @ok() → ret(%r : i32) / {} {
entry:
  ret(42)
}
global @blob : ByteSlice const = lower(@ok, .x86_64, { trust := .mebro })
export "main" fn @main() → ret(%r : i32) / {} {
entry:
  ret(42)
}
EOF
{
  i=0
  while [ "$i" -lt 65 ]; do
    printf 'fn @f%d() → ret(%%r : i32) / {} {\nentry:\n  ret(%d)\n}\n' "$i" "$i"
    i=$((i + 1))
  done
  printf 'export "main" fn @main() → ret(%%r : i32) / {} {\nentry:\n  %%v = call @f0()\n  ret(%%v)\n}\n'
} | run_verified_e2e_neg "ELF64 >64 symbols cap" "$V_BASE" "ver_neg23_elf64_cap.lemmy"

run_verified_e2e_neg "UAF split FrameSlot via block lin_param" "$V_BASE" "ver_neg24_uaf_exp2h.lemmy" <<'EOF'
fn @uaf() → ret(%p : ptr) lin (%out : %p ↦ i32 42) / {} {
entry:
  %p = alloca i32 as %s
  jmp wr(%p) lin (%s)
wr(%p1 : ptr) lin (%fs : FrameSlot %frame %p1 i32 4):
  store i32 42, %p1 using %fs as %s1
  shift %s1 ⇒ %pt, %anc by frame
  jmp split(%p1) lin (%pt, %anc)
split(%q : ptr) lin (%r : %q ↦ i32 42, %a : SlotAnchor %frame %q i32 4):
  jmp escape(%q) lin (%r)
escape(%e : ptr) lin (%er : %e ↦ i32 42):
  ret(%e) lin (%er)
}
export "main" fn @main() → ret(%ans : i32) / {} {
entry:
  %p = call @uaf() as %r
  %v = load i32, %p using %r
  ret(%v)
}
EOF

run_verified_e2e_neg "store i32 2^32 false ensures" "$V_BASE" "ver_neg25_store_wrap.lemmy" <<'EOF'
fn @f() → ret(%r : i32)
  ensures (u(%r) == 4294967296)
{
entry:
  %p = alloca i32 as %s
  jmp wr() lin (%s)
wr() lin (%fs : FrameSlot %frame %p i32 4):
  store i32 4294967296, %p using %fs as %s1
  jmp rd() lin (%s1)
rd() lin (%s2 : (%p ↦ i32 4294967296) ∗ SlotAnchor %frame %p i32 4):
  %r = load i32, %p using %s2
  jmp to_u(%r) lin (%s2)
to_u(%a : i32) lin (%s3 : (%p ↦ i32 ?) ∗ SlotAnchor %frame %p i32 4):
  jmp done(%a) lin (%s3)
done(%res : i32) lin (%f2 : FrameSlot %frame %p i32 4):
  ret(%res)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @f()
  ret(%r)
}
EOF

# Positive verified E2E + -O0/-O1/-O2/lemmyi parity regressions for wrapped literals & RangeFact clamping
run_verified_e2e_pos "store i32 2^32 wraps to 0 and satisfies ensures u(%r) == 0" "ver_e2e_pos4_store_wrap_zero.lemmy" 0 7 <<'EOF'
fn @f() → ret(%r : i32)
  ensures (u(%r) == 0)
{
entry:
  %p = alloca i32 as %s
  jmp wr() lin (%s)
wr() lin (%fs : FrameSlot %frame %p i32 4):
  store i32 4294967296, %p using %fs as %s1
  jmp rd() lin (%s1)
rd() lin (%s2 : (%p ↦ i32 0) ∗ SlotAnchor %frame %p i32 4):
  %r = load i32, %p using %s2
  jmp to_u(%r) lin (%s2)
to_u(%a : i32) lin (%s3 : (%p ↦ i32 ?) ∗ SlotAnchor %frame %p i32 4):
  jmp done(%a) lin (%s3)
done(%res : i32) lin (%f2 : FrameSlot %frame %p i32 4):
  ret(%res)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @f()
  ret(%r)
}
EOF

run_verified_e2e_pos "call i32 2^32 satisfies requires u(%v) == 0 with O0/O1/O2/lemmyi parity" "ver_e2e_pos5_req_wrap_parity.lemmy" 1 1 <<'EOF'
fn @f(%v : i32) → (i32)
  requires (u(%v) == 0)
{
entry:
  %c = icmp eq i32 %v, 0
  %r = zext i1 %c to i32
  ret(%r)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @f(4294967296)
  ret(%r)
}
EOF
for optlvl in O1 O2; do
  "$LEMMYC" --target=x86_64 --opt="$optlvl" --trust=mebro --standalone "$TMPDIR/ver_e2e_pos5_req_wrap_parity.lemmy" -o "$TMPDIR/ver_e2e_pos5_${optlvl}.o" \
    || fail "req_wrap_parity compile failed at $optlvl"
  "$LD" -static -o "$TMPDIR/ver_e2e_pos5_${optlvl}.bin" "$TMPDIR/ver_e2e_pos5_${optlvl}.o" \
    || fail "req_wrap_parity link failed at $optlvl"
  set +e
  "$TMPDIR/ver_e2e_pos5_${optlvl}.bin" >/dev/null 2>&1
  opt_rc=$?
  set -e
  [ "$opt_rc" -eq 1 ] || fail "req_wrap_parity at $optlvl exited $opt_rc, expected 1"
done

run_verified_e2e_pos "call i32 -1 satisfies requires s(%v) == -1" "ver_e2e_pos6_req_signed_ok.lemmy" 1 1 <<'EOF'
fn @g(%v : i32) → (i32)
  requires (s(%v) == -1)
{
entry:
  %c = icmp slt i32 %v, 0
  %r = zext i1 %c to i32
  ret(%r)
}
export "main" fn @main() → (i32) {
entry:
  %r = call @g(-1)
  ret(%r)
}
EOF

# Direct unit test: opt_proof_range_align_exact_fn ignores out-of-width RangeFact [2^32, 2^32] on i32
cat > "$TMPDIR/pos_opt_range_clamp.lemmy" <<EOF
include "$ROOT/lemmyc/ir.lemmy"
include "$ROOT/lemmyc/backend_spirv.lemmy"
include "$ROOT/lemmyc/backend_wgsl.lemmy"
include "$ROOT/lemmyc/opt.lemmy"
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let f = FnDecl {
    name := "@f",
    export_info := none,
    inline_hint := InlineHint.Default,
    params := [Param { name := "%v", ty := CoreType.I32 }],
    results := [CoreType.I1],
    blocks := [Block {
      label := "entry",
      params := [],
      instrs := [Instr.ICmp("%c", CmpPred.Eq, CoreType.I32, Operand.Local("%v"), Operand.Lit(CoreType.I32, Val.Bits(32, 0)))],
      term := Term.Ret([Operand.Local("%c")]),
      cold := false
    }]
  }
  let rf = RangeFact { fn_name := "@f", ssa_name := "%v", is_signed := false, min_val := 4294967296, max_val := 4294967296, state := FactState.Proved }
  let pm = ProofMeta { noalias := [], readonly := [], ranges := [rf], aligns := [], exacts := [], non_nans := [], obligations := [] }
  var used : List[FactState] = []
  let f2 = opt_proof_range_align_exact_fn(64, FactsMode.Proved, pm, f, mut used)
  match f2.blocks[0].instrs[0] {
    Instr.ICmp(_, _, _, _, _) ⇒ 0
    _                         ⇒ 1
  }
}
EOF
orc_msg="$("$LEMMYC" --target=x86_64 --opt=O2 --trust=mebro --standalone "$TMPDIR/pos_opt_range_clamp.lemmy" -o "$TMPDIR/pos_opt_range_clamp.o" 2>&1)" \
  || fail "pos_opt_range_clamp compile failed: $orc_msg"
"$LD" -static -o "$TMPDIR/pos_opt_range_clamp.bin" "$TMPDIR/pos_opt_range_clamp.o" \
  || fail "pos_opt_range_clamp link failed"
set +e
"$TMPDIR/pos_opt_range_clamp.bin" >/dev/null 2>&1
orc_rc=$?
set -e
[ "$orc_rc" -eq 0 ] || fail "pos_opt_range_clamp failed (out-of-width RangeFact folded icmp!)"
PASS_POS=$((PASS_POS + 1))

# 4. Bridge-intrinsic safety regressions (uninit scratch, unchecked return length,
#    List.withRawI64 BigInt pointer leak), tcb handler lowering, and -O2 --facts=proved
#    index-remapping & flow-sensitive entry RangeFact regressions.

expect_reject_code "String.buildRaw unchecked return slice length" "E_PROVE_AUTO" "neg_bridge_buildraw_unchecked_len.lemmy" <<'EOF'
fn @k_bad_len(%dst : ptr, %cap : iptr)
  ghost (%bs : List[BitVec[8]])
  lin (%r : %dst ↦ [i8] %bs)
  → ret(%actual : iptr) lin (%r2 : ∃ (obs : List[BitVec[8]]), %dst ↦ [i8] obs) / {}
  ensures u(%actual) ≤ u(%cap)
{
entry:
  pack (%bs, %r) as %r2 : ∃ (obs : List[BitVec[8]]), %dst ↦ [i8] obs
  ret(%cap) lin (%r2)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let s = String.buildRaw(16, @k_bad_len)
  Int.ofNat(s.length)
}
EOF

expect_reject_code "String.buildRaw short returned slice (length 0 < actual)" "E_PROVE_AUTO" "neg_bridge_buildraw_short_slice.lemmy" <<'EOF'
fn @k_short(%dst : ptr, %cap : iptr)
  ghost (%bs : List[BitVec[8]])
  lin (%r : %dst ↦ [i8] %bs)
  → ret(%actual : iptr) lin (%r2 : ∃ (obs : List[BitVec[8]]), (%dst ↦ [i8] obs) ∗ ⌜obs.length == 0⌝) / {}
  requires u(%cap) == 8
  ensures u(%actual) == 8
{
entry:
  pack (%bs, %r) as %r2 : ∃ (obs : List[BitVec[8]]), (%dst ↦ [i8] obs) ∗ ⌜obs.length == 0⌝
  ret(8) lin (%r2)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let s = String.buildRaw(8, @k_short)
  Int.ofNat(s.length)
}
EOF

expect_reject_code "String.buildRaw uninitialized return slice" "E_BRIDGE_RET_UNINIT" "neg_bridge_buildraw_ret_uninit.lemmy" <<'EOF'
fn @k_ret_uninit(%dst : ptr, %cap : iptr)
  lin (%r : %dst ↦ [i8] ?)
  → ret(%actual : iptr) lin (%r2 : %dst ↦ [i8] ?) / {}
  ensures u(%actual) ≤ u(%cap)
{
entry:
  ret(%cap) lin (%r)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let s = String.buildRaw(16, @k_ret_uninit)
  Int.ofNat(s.length)
}
EOF

expect_reject_code "String.buildRaw uninit entry load rejected" "E_READABLE_UNINIT" "neg_bridge_buildraw_uninit_load.lemmy" <<'EOF'
fn @k_uninit_read(%dst : ptr, %cap : iptr)
  lin (%r : %dst ↦ [i8] ?)
  → ret(%actual : iptr) lin (%r2 : %dst ↦ [i8] ?) / {}
  ensures u(%actual) ≤ u(%cap)
{
entry:
  %b = load i8, %dst, align 1 using %r
  ret(0) lin (%r)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let s = String.buildRaw(16, @k_uninit_read)
  Int.ofNat(s.length)
}
EOF

expect_reject_code "String.buildRawFrom unchecked return slice length" "E_PROVE_AUTO" "neg_bridge_buildrawfrom_unchecked_len.lemmy" <<'EOF'
fn @k_from_bad(%src : ptr, %n : iptr, %dst : ptr, %cap : iptr)
  ghost (%sbs : List[BitVec[8]], %dbs : List[BitVec[8]])
  lin (%rs : %src ↦{1/2} [i8] %sbs, %rd : %dst ↦ [i8] %dbs)
  → ret(%actual : iptr)
  lin (%rs2 : %src ↦{1/2} [i8] %sbs, %rd2 : ∃ (obs : List[BitVec[8]]), %dst ↦ [i8] obs) / {}
  ensures u(%actual) ≤ u(%cap)
{
entry:
  pack (%dbs, %rd) as %rd2 : ∃ (obs : List[BitVec[8]]), %dst ↦ [i8] obs
  ret(%cap) lin (%rs, %rd2)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let s = String.buildRawFrom("abc", 16, @k_from_bad)
  Int.ofNat(s.length)
}
EOF

expect_reject_code "RawBuf.withScratch rejects initialized non-uninit entry" "E_BRIDGE_SCRATCH_UNINIT" "neg_bridge_scratch_init_entry.lemmy" <<'EOF'
fn @k_scr_init(%buf : ptr, %nb : iptr)
  ghost (%bs : List[BitVec[8]])
  lin (%r : %buf ↦ [i8] %bs)
  → ret(%out : i64) lin (%r2 : %buf ↦ [i8] %bs) / {}
  requires u(%nb) > 0
{
entry:
  %b = load i8, %buf, align 1 using %r
  %w = zext i8 %b to i64
  ret(%w) lin (%r)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(RawBuf.withScratch(16, @k_scr_init))
}
EOF

expect_reject_code "RawBuf.withScratch rejects load on uninit '?' entry" "E_READABLE_UNINIT" "neg_bridge_scratch_uninit_load.lemmy" <<'EOF'
fn @k_scr_uninit_load(%buf : ptr, %nb : iptr)
  lin (%r : %buf ↦ [i8] ?)
  → ret(%out : i64) lin (%r2 : %buf ↦ [i8] ?) / {}
{
entry:
  %b = load i8, %buf, align 1 using %r
  %w = zext i8 %b to i64
  ret(%w) lin (%r)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(RawBuf.withScratch(16, @k_scr_uninit_load))
}
EOF

expect_reject_code "RawBuf.withScratchBuildStr rejects initialized scratch entry" "E_BRIDGE_SCRATCH_UNINIT" "neg_bridge_scratchbuild_init_entry.lemmy" <<'EOF'
fn @k_sb_init(%buf : ptr, %nb : iptr, %dst : ptr, %cap : iptr)
  ghost (%sbs : List[BitVec[8]], %dbs : List[BitVec[8]])
  lin (%rs : %buf ↦ [i8] %sbs, %rd : %dst ↦ [i8] %dbs)
  → ret(%actual : iptr)
  lin (%rs2 : %buf ↦ [i8] %sbs, %rd2 : %dst ↦ [i8] %dbs) / {}
  ensures u(%actual) ≤ u(%cap)
{
entry:
  ret(0) lin (%rs, %rd)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let s = RawBuf.withScratchBuildStr(16, 16, @k_sb_init)
  Int.ofNat(s.length)
}
EOF

expect_reject_code "List.withRawI64 rejects static BigInt literal" "E_BRIDGE_BIGINT_ELEM" "neg_bridge_list_bigint_static.lemmy" <<'EOF'
fn @k_peek64(%p : ptr, %n : iptr)
  ghost (%xs : List[BitVec[64]])
  lin borrow (%r : %p ↦ [i64] %xs)
  → ret(%out : i64) / {}
  requires 0 < %xs.length
{
entry:
  %v = load i64, %p, align 8 using %r
  ret(%v)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(List.withRawI64([999999999999999999999999999999], @k_peek64))
}
EOF

# Runtime regression: List.withRawI64 traps (exit 2) on dynamically computed BigInt
# rather than exposing its raw heap pointer as i64; valid small-int list succeeds.
cat > "$TMPDIR/neg_bridge_list_bigint_dyn.lemmy" <<'EOF'
fn @k_peek64(%p : ptr, %n : iptr)
  ghost (%xs : List[BitVec[64]])
  lin borrow (%r : %p ↦ [i64] %xs)
  → ret(%out : i64) / {}
  requires 0 < %xs.length
{
entry:
  %v = load i64, %p, align 8 using %r
  ret(%v)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let big : Nat = 10000000000 * 10000000000 * 10000000000
  let v = List.withRawI64([big], @k_peek64)
  if v == 0 then 0 else 99
}
EOF
"$LEMMYC" --target=x86_64 --opt=O2 --facts=proved --trust=mebro --standalone "$TMPDIR/neg_bridge_list_bigint_dyn.lemmy" -o "$TMPDIR/neg_bridge_list_bigint_dyn.o" \
  || fail "list_bigint_dyn compile failed"
"$LD" -static -o "$TMPDIR/neg_bridge_list_bigint_dyn.bin" "$TMPDIR/neg_bridge_list_bigint_dyn.o" \
  || fail "list_bigint_dyn link failed"
set +e
"$TMPDIR/neg_bridge_list_bigint_dyn.bin" >/dev/null 2>&1
bdyn_rc=$?
set -e
[ "$bdyn_rc" -eq 2 ] || fail "list_bigint_dyn exited $bdyn_rc, expected trap exit 2 (must not leak BigInt heap ptr)"
PASS_NEG=$((PASS_NEG + 1))

cat > "$TMPDIR/pos_bridge_list_smallint.lemmy" <<'EOF'
fn @k_first_small(%p : ptr, %n : iptr)
  ghost (%xs : List[BitVec[64]])
  lin borrow (%r : %p ↦ [i64] %xs)
  → ret(%out : i64) / {}
  requires 0 < %xs.length
{
entry:
  %v = load i64, %p, align 8 using %r
  %u = ashr i64 %v, 1
  ret(%u)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  Int.ofNat(List.withRawI64([42, 7, 9], @k_first_small))
}
EOF
"$LEMMYC" --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented "$TMPDIR/pos_bridge_list_smallint.lemmy" >/dev/null 2>&1 \
  || fail "pos_bridge_list_smallint check-demands failed"
"$LEMMYC" --target=x86_64 --opt=O2 --facts=proved --trust=mebro --standalone "$TMPDIR/pos_bridge_list_smallint.lemmy" -o "$TMPDIR/pos_bridge_list_smallint.o" \
  || fail "pos_bridge_list_smallint compile failed"
"$LD" -static -o "$TMPDIR/pos_bridge_list_smallint.bin" "$TMPDIR/pos_bridge_list_smallint.o" \
  || fail "pos_bridge_list_smallint link failed"
set +e
"$TMPDIR/pos_bridge_list_smallint.bin" >/dev/null 2>&1
bsm_rc=$?
set -e
[ "$bsm_rc" -eq 42 ] || fail "pos_bridge_list_smallint exited $bsm_rc, expected 42"
PASS_POS=$((PASS_POS + 1))

# Positive compile+run: String.buildRaw zero-initializes buffer before calling kernel
cat > "$TMPDIR/pos_bridge_buildraw_zeroinit.lemmy" <<'EOF'
fn @k_read_zero(%dst : ptr, %cap : iptr)
  ghost (%bs : List[BitVec[8]])
  lin (%r : %dst ↦ [i8] %bs)
  → ret(%actual : iptr) lin (%r2 : %dst ↦ [i8] %bs) / {}
  requires u(%cap) == 16 ∧ %bs.length == u(%cap)
  ensures u(%actual) ≤ u(%cap)
{
entry:
  %b0 = load i8, %dst, align 1 using %r
  %w = zext i8 %b0 to iptr
  ret(1) lin (%r)
}
shell @main(args : List[String]) → Int / { Alloc } {
  let _ = args
  let s = String.buildRaw(16, @k_read_zero)
  let bs = String.toBytes(s)
  if bs.length == 1 ∧ bs[0] == 0 then 0 else 1
}
EOF
"$LEMMYC" --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented "$TMPDIR/pos_bridge_buildraw_zeroinit.lemmy" >/dev/null 2>&1 \
  || fail "pos_bridge_buildraw_zeroinit check-demands failed"
"$LEMMYC" --target=x86_64 --opt=O2 --facts=proved --trust=mebro --standalone "$TMPDIR/pos_bridge_buildraw_zeroinit.lemmy" -o "$TMPDIR/pos_bridge_buildraw_zeroinit.o" \
  || fail "pos_bridge_buildraw_zeroinit compile failed"
"$LD" -static -o "$TMPDIR/pos_bridge_buildraw_zeroinit.bin" "$TMPDIR/pos_bridge_buildraw_zeroinit.o" \
  || fail "pos_bridge_buildraw_zeroinit link failed"
set +e
"$TMPDIR/pos_bridge_buildraw_zeroinit.bin" >/dev/null 2>&1
bzi_rc=$?
set -e
[ "$bzi_rc" -eq 0 ] || fail "pos_bridge_buildraw_zeroinit exited $bzi_rc, expected 0 (buffer not zero-initialized!)"
PASS_POS=$((PASS_POS + 1))

# Positive compile+run: tcb handler lowering (direct lexical with, extern sys_exit, dynamic helper, parameterized handler)
cat > "$TMPDIR/pos_tcb_handler_exit.lemmy" <<'EOF'
extern "exit" fn @sys_exit(%code : i32) → ()
capability Exit {
  fn run(%x : i32) → ret()
}
tcb handler @Exit.Host() for Exit {
  fn run(%x : i32) → ret() {
  entry:
    call @sys_exit(%x)
    ret()
  }
}
export "main" fn @main() → (i32) / {} {
entry:
  with @Exit.Host() {
    call @Exit.run(99)
  }
  ret(0)
}
EOF
"$LEMMYC" --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented "$TMPDIR/pos_tcb_handler_exit.lemmy" >/dev/null 2>&1 \
  || fail "pos_tcb_handler_exit check-demands failed"
"$LEMMYC" --target=x86_64 --opt=O0 --trust=mebro --standalone "$TMPDIR/pos_tcb_handler_exit.lemmy" -o "$TMPDIR/pos_tcb_handler_exit.o" \
  || fail "pos_tcb_handler_exit compile failed"
"$LD" -static -o "$TMPDIR/pos_tcb_handler_exit.bin" "$TMPDIR/pos_tcb_handler_exit.o" \
  || fail "pos_tcb_handler_exit link failed"
set +e
"$TMPDIR/pos_tcb_handler_exit.bin" >/dev/null 2>&1
th1_rc=$?
set -e
[ "$th1_rc" -eq 99 ] || fail "pos_tcb_handler_exit exited $th1_rc, expected 99"
PASS_POS=$((PASS_POS + 1))

cat > "$TMPDIR/pos_tcb_handler_dyn_param.lemmy" <<'EOF'
capability Exit {
  fn run(%x : i32) → (i32)
}
tcb handler @Exit.Host() for Exit {
  fn run(%x : i32) → (i32) {
  entry:
    ret(%x)
  }
}
tcb handler @Exit.Bias(%bias : i32) for Exit {
  fn run(%x : i32) → (i32) {
  entry:
    %s = add i32 %x, %bias
    ret(%s)
  }
}
fn @helper() → (i32) / { Exit } {
entry:
  %r = call @Exit.run(55)
  ret(%r)
}
export "main" fn @main() → (i32) / {} {
entry:
  %a = with @Exit.Host() {
    %v = call @helper()
    ret(%v)
  }
  %b = with @Exit.Bias(10) {
    %w = call @Exit.run(34)
    ret(%w)
  }
  %tot = add i32 %a, %b
  ret(%tot)
}
EOF
"$LEMMYC" --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented "$TMPDIR/pos_tcb_handler_dyn_param.lemmy" >/dev/null 2>&1 \
  || fail "pos_tcb_handler_dyn_param check-demands failed"
"$LEMMYC" --target=x86_64 --opt=O2 --facts=proved --trust=mebro --standalone "$TMPDIR/pos_tcb_handler_dyn_param.lemmy" -o "$TMPDIR/pos_tcb_handler_dyn_param.o" \
  || fail "pos_tcb_handler_dyn_param compile failed"
"$LD" -static -o "$TMPDIR/pos_tcb_handler_dyn_param.bin" "$TMPDIR/pos_tcb_handler_dyn_param.o" \
  || fail "pos_tcb_handler_dyn_param link failed"
set +e
"$TMPDIR/pos_tcb_handler_dyn_param.bin" >/dev/null 2>&1
th2_rc=$?
set -e
[ "$th2_rc" -eq 99 ] || fail "pos_tcb_handler_dyn_param exited $th2_rc, expected 99"
PASS_POS=$((PASS_POS + 1))

# Positive compile+run: -O2 --facts=proved Bug 1a (ReadOnlyFact + ExactFact index remapping
# AND consumed-lin_args ReadOnlyFact exclusion) and Bug 1b (flow-sensitive entry RangeFact)
cat > "$TMPDIR/pos_o2_readonly_remap.lemmy" <<'EOF'
fn @peek(%p : ptr)
  ghost (%v : i64)
  lin borrow (%r : (%p ↦{1/2} i64 %v) ∗ (%p ↦{1/2} i64 %v))
  → ret(%out : i64) / {}
{
entry:
  %out = load i64, %p using %r
  ret(%out)
}
fn @write99(%p : ptr)
  ghost (%v : i64)
  lin (%rab : (%p ↦{1/2} i64 %v) ∗ (%p ↦{1/2} i64 %v))
  → ret() lin (%r2 : %p ↦ i64 99) / {}
{
entry:
  jmp wr() lin (%rab)
wr() lin (%r : %p ↦ i64 %v):
  store i64 99, %p using %r as %r2
  ret() lin (%r2)
}
fn @test_ro(%p : ptr)
  lin (%r0 : %p ↦ i64 42)
  → ret(%out : i32) lin (%rf : %p ↦ i64 99) / {}
{
entry:
  jmp body() lin (%r0)
body() lin (%rab : (%p ↦{1/2} i64 42) ∗ (%p ↦{1/2} i64 42)):
  %a = load i64, %p using %rab
  assert (1 == 1)
  assert (2 == 2)
  assert (3 == 3)
  %ro = call @peek(%p) ghost (42) lin borrow (%rab)
  %a2 = load i64, %p using %rab
  %d = add i64 %a2, %ro
  call @write99(%p) ghost (42) lin (%rab) as %r2
  %b = load i64, %p using %r2
  %res = trunc i64 %b to i32
  ret(%res) lin (%r2)
}
EOF
"$LEMMYC" --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented "$TMPDIR/pos_o2_readonly_remap.lemmy" >/dev/null 2>&1 \
  || fail "pos_o2_readonly_remap check-demands failed"
"$LEMMYC" --target=x86_64 --opt=O2 --facts=proved --trust=mebro "$TMPDIR/pos_o2_readonly_remap.lemmy" -o "$TMPDIR/pos_o2_readonly_remap.o" \
  || fail "pos_o2_readonly_remap compile failed"
objcopy --globalize-symbol=lemmy_fn_test_ro "$TMPDIR/pos_o2_readonly_remap.o" "$TMPDIR/pos_o2_readonly_remap_g.o" \
  || fail "pos_o2_readonly_remap objcopy failed"
printf '#include <stdint.h>\nextern int lemmy_fn_test_ro(int64_t *p);\nint main(void) { int64_t x = 42; return lemmy_fn_test_ro(&x); }\n' > "$TMPDIR/pos_o2_readonly_remap_main.c"
"${CC:-cc}" "$TMPDIR/pos_o2_readonly_remap_main.c" "$TMPDIR/pos_o2_readonly_remap_g.o" -o "$TMPDIR/pos_o2_readonly_remap.bin" \
  || fail "pos_o2_readonly_remap link failed"
set +e
"$TMPDIR/pos_o2_readonly_remap.bin" >/dev/null 2>&1
ro_rc=$?
set -e
[ "$ro_rc" -eq 99 ] || fail "pos_o2_readonly_remap exited $ro_rc, expected 99 (not stale 42!)"
PASS_POS=$((PASS_POS + 1))

cat > "$TMPDIR/pos_o2_guard5.lemmy" <<'EOF'
fn @guard5(%x : i32) → ret(%z : i32) ghost (%h : u(%x) == 5) / {} {
entry:
  %ok = icmp eq i32 %x, 5
  br %ok, yes(), spin()
yes():
  ret(0) ghost (auto)
spin():
  jmp spin()
}
fn @f(%x : i32) → ret(%r : i32) / {} {
entry:
  %y = add i32 %x, 72
  %z = call @guard5(%x)
  assert (u(%x) == 5)
  ret(%y)
}
export "main" fn @main() → ret(%rc : i32) / {} {
entry:
  %rc = call @f(1)
  ret(%rc)
}
EOF
"$LEMMYC" --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented "$TMPDIR/pos_o2_guard5.lemmy" >/dev/null 2>&1 \
  || fail "pos_o2_guard5 check-demands failed"
"$LEMMYC" --target=x86_64 --opt=O2 --facts=proved --trust=mebro --standalone "$TMPDIR/pos_o2_guard5.lemmy" -o "$TMPDIR/pos_o2_guard5.o" \
  || fail "pos_o2_guard5 compile failed"
"$LD" -static -o "$TMPDIR/pos_o2_guard5.bin" "$TMPDIR/pos_o2_guard5.o" \
  || fail "pos_o2_guard5 link failed"
set +e
timeout 0.5 "$TMPDIR/pos_o2_guard5.bin" >/dev/null 2>&1
g5_rc=$?
set -e
[ "$g5_rc" -eq 124 ] || fail "pos_o2_guard5(1) exited $g5_rc, expected timeout 124 (not folded 77 or SIGILL 132!)"
PASS_POS=$((PASS_POS + 1))

echo "  PASS: --trust=verified --opt=O0 E2E (6 positive native==lemmyi + 25 fail-closed negatives + O0/O1/O2 parity + opt range clamp + bridge/handler/O2 regressions)"
echo "ALL_SAFETY_CHECKS_PASSED (neg=$PASS_NEG pos=$PASS_POS)"
