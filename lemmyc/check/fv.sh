#!/bin/sh
# Deterministic formal-verification regression suite for `lemmyc` and `lemmyk`.
# Covers:
#   1. §7.1 verbatim proof-erasure tests + ownership/bridge negative controls
#   2. §2.5 Lock place/Held/impl place, Writable.to_bytes / Readable.from_bytes,
#      WellFounded non-termination, authoring holes, and SSA/bridge forge regressions
#   3. Repository-wide --check-demands (main.lemmy 605/605) and
#      --check-demands --verify-evidence (evidence.lemmy, ir.lemmy, verified_rt.lemmy)
#   4. Parallel multi-ret SHA-256 ABI sanity (default parallel O1/O2 + O2 --jobs=1)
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

DENY="--deny=sorry,checked,trap,unimplemented"
TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmyc-fv-check.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT HUP INT TERM

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

expect_reject() {
  label="$1"
  file="$2"
  shift 2
  set +e
  out="$("$LEMMYC" "$@" "$file" 2>&1)"
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    fail "$label: unexpectedly accepted ($file): $out"
  fi
  if [ "$rc" -ne 7 ] && [ "$rc" -ne 8 ]; then
    fail "$label: expected checker/prover rejection (rc 7 or 8), got rc=$rc: $out"
  fi
}

echo "[1/4] Checking §7.1 verbatim erasure tests and negative controls..."

cat > "$TMPDIR/s71.lemmy" <<'EOF'
fn @init_lock(%p : ptr)
  lin (%cell : AtomicSlot %p i32)
  → ret() lin (%out : (∃ (v : View, h : List[AtomicEntry[BitVec[32]]]), (%p ↦ₐ{v} i32 h) ∗ AcqReceipt v)) / {}
{
entry:
  atomic.store relaxed i32 0, %p using %cell as (%at, %acq)
  shift %at, %acq ⇒ %out by frame
  ret() lin (%out)
}

fn @split_rejoin(%p : ptr, %n : iptr)
  ghost (xs : List[BitVec[32]], %len : xs.length == u(%n), %two : u(%n) == 2)
  lin (%s : %p ↦ [i32] xs)
  → ret() lin (%out : %p ↦ [i32] xs) / {}
{
entry:
  shift %s ⇒ %left, %right by Slice.split(1)
  shift %left, %right ⇒ %joined by Slice.join
  shift %joined ⇒ %out by frame
  ret() lin (%out)
}

fn @first_exchange(%p : ptr)
  lin (%cell : AtomicValue %p i32 19)
  → ret(%old : i32) lin (%out : (∃ (v : View, h : List[AtomicEntry[BitVec[32]]]), (%p ↦ₐ{v} i32 h) ∗ AcqReceipt v)) / {}
{
entry:
  %old = atomic.rmw relaxed xchg i32, %p, 7 using %cell as (%at, %acq)
  shift %at, %acq ⇒ %out by frame
  ret(%old) lin (%out)
}
EOF

"$LEMMYC" --emit-core --opt=O0 --trust=mebro "$TMPDIR/s71.lemmy" -o "$TMPDIR/s71.core" \
  || fail "s71 --emit-core --opt=O0 failed"

cat > "$TMPDIR/s71.expected" <<'EOF'
fn @init_lock(%p : ptr) → () {
entry:
  atomic.store relaxed i32 0, %p
  ret()
}
fn @split_rejoin(%p : ptr, %n : iptr) → () {
entry:
  ret()
}
fn @first_exchange(%p : ptr) → (i32) {
entry:
  %old = atomic.rmw relaxed xchg i32, %p, 7
  ret(%old)
}
EOF

norm_core() {
  sed -e 's/;.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/[[:space:]]\+/ /g' "$1" \
    | grep -v '^$'
}

norm_core "$TMPDIR/s71.core" > "$TMPDIR/s71.got.norm"
norm_core "$TMPDIR/s71.expected" > "$TMPDIR/s71.exp.norm"
if ! diff -u "$TMPDIR/s71.exp.norm" "$TMPDIR/s71.got.norm" >&2; then
  fail "§7.1 --emit-core --opt=O0 output differed from verbatim spec"
fi

s71_out="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$TMPDIR/s71.lemmy" 2>&1)" \
  || fail "§7.1 --check-demands --verify-evidence failed: $s71_out"
printf '%s\n' "$s71_out" | grep -qE 'evidence verified: [1-9][0-9]* artifacts ok' \
  || fail "§7.1 did not verify >0 artifacts: $s71_out"
printf '%s\n' "$s71_out" | grep -q 'fuzzed=0 checked=0 sorry=0' \
  || fail "§7.1 reported weak/sorry evidence: $s71_out"
s71_tot="$(printf '%s\n' "$s71_out" | sed -n 's/.*total=\([0-9][0-9]*\).*/\1/p')"
s71_prv="$(printf '%s\n' "$s71_out" | sed -n 's/.*proved=\([0-9][0-9]*\).*/\1/p')"
[ -n "$s71_tot" ] && [ "$s71_tot" -gt 0 ] && [ "$s71_tot" = "$s71_prv" ] \
  || fail "§7.1 obligation mismatch: $s71_out"

# Negative controls
cat > "$TMPDIR/neg_split.lemmy" <<'EOF'
fn @bad_split(%p : ptr, %n : iptr)
  ghost (xs : List[BitVec[32]], %len : xs.length == u(%n), %two : u(%n) == 2)
  lin (%s : %p ↦ [i32] xs)
  → ret() / {}
{
entry:
  shift %s ⇒ %left, %right by Slice.split(3)
  ret()
}
EOF
expect_reject "Slice.split(3) on len-2" "$TMPDIR/neg_split.lemmy" --check-demands "$DENY"

cat > "$TMPDIR/neg_bare_uninit_atomic.lemmy" <<'EOF'
fn @bad_atomic_uninit(%p : ptr)
  lin (%cell : %p ↦ i32 ?)
  → ret() lin (%out : (∃ (v : View, h : List[AtomicEntry[BitVec[32]]]), (%p ↦ₐ{v} i32 h) ∗ AcqReceipt v)) / {}
{
entry:
  atomic.store relaxed i32 0, %p using %cell as (%at, %acq)
  shift %at, %acq ⇒ %out by frame
  ret() lin (%out)
}
EOF
expect_reject "bare ? on atomic.store" "$TMPDIR/neg_bare_uninit_atomic.lemmy" --check-demands "$DENY"

cat > "$TMPDIR/neg_slot_rmw.lemmy" <<'EOF'
fn @bad_slot_rmw(%p : ptr)
  lin (%cell : AtomicSlot %p i32)
  → ret(%old : i32) lin (%out : (∃ (v : View, h : List[AtomicEntry[BitVec[32]]]), (%p ↦ₐ{v} i32 h) ∗ AcqReceipt v)) / {}
{
entry:
  %old = atomic.rmw relaxed xchg i32, %p, 7 using %cell as (%at, %acq)
  shift %at, %acq ⇒ %out by frame
  ret(%old) lin (%out)
}
EOF
expect_reject "AtomicSlot on atomic.rmw" "$TMPDIR/neg_slot_rmw.lemmy" --check-demands "$DENY"

cat > "$TMPDIR/neg_indep_join.lemmy" <<'EOF'
fn @bad_join(%p : ptr, %q : ptr)
  ghost (xs1 : List[BitVec[32]], xs2 : List[BitVec[32]],
         %l1 : xs1.length == 1, %l2 : xs2.length == 1,
         %adj : u(%q) == u(%p) + 4)
  lin (%s1 : %p ↦ [i32] xs1, %s2 : %q ↦ [i32] xs2)
  → ret() lin (%out : %p ↦ [i32] (xs1 ++ xs2)) / {}
{
entry:
  shift %s1, %s2 ⇒ %joined by Slice.join
  shift %joined ⇒ %out by frame
  ret() lin (%out)
}
EOF
expect_reject "independent-alloc Slice.join" "$TMPDIR/neg_indep_join.lemmy" --check-demands "$DENY"

cat > "$TMPDIR/neg_cap31.lemmy" <<EOF
include "$ROOT/lemmyc/evidence.lemmy"
def bad_sha256_cap31() → String {
  String.buildRawFrom("abc", 31, @ev_sha256_raw)
}
EOF
expect_reject "CAP31 ev_sha256_raw" "$TMPDIR/neg_cap31.lemmy" --check-demands "$DENY"

echo "  PASS: §7.1 erasure ($s71_prv/$s71_tot proved, kernel-verified) + 5/5 negative controls rejected"

echo "[2/4] Checking §2.5 Lock, SWAR bytes, WellFounded, authoring holes, and forge regressions..."

cat > "$TMPDIR/lock_place.lemmy" <<'EOF'
place Lock (%p : ptr) (R : Res) (V0 : View) : shared {
  layout { state : i32, .. }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)

  demand fn @Lock.acquire(%p : ptr)
    lin borrow (%pl : Lock %p R V0, %ready : AcqReceipt V0)
    → ret(%ok : i1)
    commits (fun (n : Nat) ⇒ (n, true))
    give    emp
    take    (if %ok == 1 then R ∗ Held %p else emp)

  demand fn @Lock.release(%p : ptr)
    lin borrow (%pl : Lock %p R V0, %ready : AcqReceipt V0)
    → ret()
    commits (fun (n : Nat) ⇒ (n + 1, true))
    give    R ∗ Held %p
    take    emp
}

resource Held(%p : ptr) ghost (γ_h : GhostName) :=
  ∃ (V_h : View), own γ_h (Excl V_h) ∗ AcqReceipt V_h
  ; @Lock.release remains an abstract demand fn until impl place repr unpacking
  ; lands in the prover to consume `commit ... take %g` (R ∗ Held %p).
  sealed to @Lock.acquire

impl place Lock (%p : ptr) (R : Res) (V0 : View) {
  layout { state : i32 }
  ghost  (γ : GhostName, γ_h : GhostName)
  repr := (∃ (n : Nat, H : List[AtomicEntry[BitVec[32]]], V_hist : View, B : View, k : Nat),
    Lock.State %p n ∗ (field_addr(Lock, %p, .state) ↦ₐ{1, V_hist, B} i32 H) ∗ own γ (Auth n)
    ∗ ⌜V0 ⊒ B ∧ k < H.length ∧ ts(H[k].rel, %p) == ts(V0, %p) ∧ H[k].val == 0⌝
    ∗ ⌜∀ (i : Nat), k ≤ i ∧ i + 1 < H.length → H[i].val == 1 ∨ H[i].rmw_consumed⌝
    ∗ (if H.last.val == 0
       then @(if k + 1 == H.length then V0 else H.last.rel) (R ∗ own γ_h (Excl H.last.rel))
       else ⌜H.last.val == 1⌝ ∗ own γ_h (AuthView H.last.rel)))
}

fn @Lock.acquire(%p : ptr)
  ghost (R : Res, V0 : View, n : Nat)
  lin borrow (%pl : Lock %p R V0, %ready : AcqReceipt V0)
  → ret(%ok : i1) / {}
{
entry:
  open %pl as %rep {
    commit (n, auto)
  } close %rep
  ret(0)
}

EOF
lock_out="$("$LEMMYC" --check-demands --verify-evidence --deny=sorry,checked,trap "$TMPDIR/lock_place.lemmy" 2>&1)" \
  || fail "§2.5 Lock place/Held/impl place failed: $lock_out"

sed 's/sealed to @Lock.acquire$/sealed to @Lock.acquire, @Lock.release/' "$TMPDIR/lock_place.lemmy" > "$TMPDIR/neg_lock_release_omit_take.lemmy"
cat >> "$TMPDIR/neg_lock_release_omit_take.lemmy" <<'EOF'

fn @Lock.release(%p : ptr)
  ghost (R : Res, V0 : View, n : Nat)
  lin borrow (%pl : Lock %p R V0, %ready : AcqReceipt V0)
  → ret() / {}
{
entry:
  open %pl as %rep {
    commit (n + 1, auto)
  } close %rep
  ret()
}
EOF
set +e
lr_out="$("$LEMMYC" --check-demands "$DENY" "$TMPDIR/neg_lock_release_omit_take.lemmy" 2>&1)"
lr_rc=$?
set -e
[ "$lr_rc" -ne 0 ] || fail "Lock.release omitting commit take unexpectedly passed"
printf '%s\n' "$lr_out" | grep -q "E_COMMIT_TAKE_REQUIRED" || fail "Lock.release omitting commit take wrong error: $lr_out"

cat > "$TMPDIR/swar_bytes.lemmy" <<'EOF'
fn @swar_rw(%p : ptr, %n : iptr, %v : i64)
  ghost (%id : AllocId, %bs : List[BitVec[8]], %hlen : %bs.length == u(%n), %h8 : u(%n) ≥ 8)
  lin (%s : Within %id %p %n (%p ↦ [i8] %bs))
  → ret(%x : i64)
  ghost (%bs2 : List[BitVec[8]])
  lin (%s2 : Within %id %p %n (%p ↦ [i8] %bs2)) / {}
{
entry:
  %x = load i64, %p, align 1 using %s by Readable.from_bytes
  store i64 %v, %p, align 1 using %s as %s1 by Writable.to_bytes
  ret(%x) ghost (slice_write(%bs, 0, encode_zero(i64, %v))) lin (%s1)
}
EOF
swar_out="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$TMPDIR/swar_bytes.lemmy" 2>&1)" \
  || fail "Writable.to_bytes / Readable.from_bytes failed: $swar_out"
printf '%s\n' "$swar_out" | grep -q 'fuzzed=0 checked=0 sorry=0' \
  || fail "SWAR bytes reported weak/sorry evidence: $swar_out"

cat > "$TMPDIR/neg_loop_forever.lemmy" <<'EOF'
def loop_forever(n : Nat) → Nat
  decreases n
{
  loop_forever(n)
}
EOF
expect_reject "WellFounded loop_forever" "$TMPDIR/neg_loop_forever.lemmy" --check-demands "$DENY"

cat > "$TMPDIR/neg_evil_dec_mul.lemmy" <<'EOF'
def evil_dec_mul(lo : Nat, hi : Nat) → Nat
  decreases (if lo < hi then hi - lo else 0)
{
  if lo < hi then evil_dec_mul(lo * 2, hi) else 0
}
EOF
expect_reject "WellFounded evil_dec_mul" "$TMPDIR/neg_evil_dec_mul.lemmy" --check-demands "$DENY"

# layout.demand:next_pow2_acc must remain blocked by --deny=sorry (finding filed)
cat > "$TMPDIR/neg_layout_sorry.lemmy" <<EOF
include "$ROOT/lemmyi/ast.demand"
include "$ROOT/lemmyi/layout.demand"
EOF
expect_reject "lemmyi/layout.demand next_pow2_acc under --deny=sorry" "$TMPDIR/neg_layout_sorry.lemmy" --check-demands --deny=sorry

cat > "$TMPDIR/neg_holes.lemmy" <<'EOF'
theorem hole_anon() : 1 + 1 == 2 by { ?_ }
theorem hole_named(x : Nat) : x == x by { ?todo_refl }
EOF
set +e
hole_out="$("$LEMMYC" --check-demands "$TMPDIR/neg_holes.lemmy" 2>&1)"
hole_rc=$?
set -e
[ "$hole_rc" -ne 0 ] || fail "authoring holes unexpectedly accepted"
printf '%s\n' "$hole_out" | grep -q 'E_PROOF_HOLE' \
  || fail "authoring holes missing E_PROOF_HOLE: $hole_out"
printf '%s\n' "$hole_out" | grep -q 'sorry=0' && fail "authoring holes emitted demands summary" || true

# forge1: forged points-to value 0 -> 42 across jmp lin edge
cat > "$TMPDIR/neg_forge1.lemmy" <<'EOF'
fn @forge1(%p : ptr)
  lin (%s : %p ↦ i32 0)
  → ret() lin (%out : %p ↦ i32 42) / {}
{
entry:
  jmp done() lin (%s)
done lin (%r : %p ↦ i32 42):
  ret() lin (%r)
}
EOF
expect_reject "forge1 (0 -> 42 jmp lin)" "$TMPDIR/neg_forge1.lemmy" --check-demands "$DENY"

# forge2: omitted lin arg to forge ownership ex nihilo
cat > "$TMPDIR/neg_forge2.lemmy" <<'EOF'
fn @forge2(%p : ptr)
  → ret() lin (%out : %p ↦ i32 42) / {}
{
entry:
  jmp done()
done lin (%r : %p ↦ i32 42):
  ret() lin (%r)
}
EOF
expect_reject "forge2 (omitted lin arg)" "$TMPDIR/neg_forge2.lemmy" --check-demands "$DENY"

# forge7: forged ghost Prop 1 == 2 on jmp
cat > "$TMPDIR/neg_forge7.lemmy" <<'EOF'
fn @forge7()
  → ret(%r : i32) / {}
{
entry:
  jmp done() ghost (auto)
done ghost (%h : 1 == 2):
  ret(0)
}
EOF
expect_reject "forge7 (1 == 2 ghost jmp)" "$TMPDIR/neg_forge7.lemmy" --check-demands "$DENY"

# forge46: become target missing caller ret_ghost Prop
cat > "$TMPDIR/neg_forge46.lemmy" <<'EOF'
fn @forge46_callee() → ret(%x : i32) / {} {
entry:
  ret(0)
}
fn @forge46() → ret(%x : i32) ghost (%h : 1 == 2) / {} {
entry:
  become @forge46_callee()
}
EOF
expect_reject "forge46 (become ret_ghost Prop)" "$TMPDIR/neg_forge46.lemmy" --check-demands "$DENY"

# forge73: bridge intrinsic kernel with unprovable ghost Prop param
cat > "$TMPDIR/neg_forge73.lemmy" <<'EOF'
fn @forge73_kern(%src : ptr, %n : iptr, %dst : ptr, %cap : iptr)
  ghost (%id_s : AllocId, %qs : Frac, %bs : List[BitVec[8]],
         %id_d : AllocId, %bd : List[BitVec[8]],
         %bad : 1 == 2)
  lin (%ss : Within %id_s %src %n (%src ↦{%qs} [i8] %bs),
       %sd : Within %id_d %dst %cap (%dst ↦ [i8] %bd))
  → ret(%actual : iptr)
  ghost (%bd_out : List[BitVec[8]])
  lin (%ss_out : Within %id_s %src %n (%src ↦{%qs} [i8] %bs),
       %sd_out : Within %id_d %dst %cap (%dst ↦ [i8] %bd_out)) / {}
{
entry:
  %z = add iptr 0, 0
  ret(%z) ghost (%bd) lin (%ss, %sd)
}
def forge73_call() → String {
  String.buildRawFrom("abc", 8, @forge73_kern)
}
EOF
expect_reject "forge73 (bridge ghost Prop 1 == 2)" "$TMPDIR/neg_forge73.lemmy" --check-demands "$DENY"

# same-target br %c, bb, bb ex-falso
cat > "$TMPDIR/neg_br_same.lemmy" <<'EOF'
fn @br_same_exfalso(%c : i1) → ret(%r : i32) ghost (%h : 1 == 2) / {} {
entry:
  br %c, bb, bb
bb:
  ret(0) ghost (auto)
}
EOF
expect_reject "same-target br %c, bb, bb ex-falso" "$TMPDIR/neg_br_same.lemmy" --check-demands "$DENY"

echo "  PASS: Lock place, SWAR read/write, WellFounded (3), authoring holes, and 6/6 forge regressions"

echo "[3/4] Checking repository-wide formal proofs..."

check_repo_file() {
  file="$1"
  expected="$2"
  mode="$3"
  if [ "$mode" = "verify" ]; then
    out="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$file" 2>&1)" \
      || fail "$file (--verify-evidence) failed: $out"
    printf '%s\n' "$out" | grep -q "evidence verified: $expected artifacts ok" \
      || fail "$file: expected $expected verified artifacts, got: $out"
  else
    out="$("$LEMMYC" --check-demands "$DENY" "$file" 2>&1)" \
      || fail "$file (--check-demands) failed: $out"
  fi
  printf '%s\n' "$out" | grep -q "demands checked: total=$expected proved=$expected fuzzed=0 checked=0 sorry=0" \
    || fail "$file: expected $expected/$expected proved with 0 weak/sorry, got: $out"
  echo "  PASS: $file ($expected/$expected proved, mode=$mode)"
}

check_repo_file "lemmyc/main.lemmy" 605 "verify"
check_repo_file "lemmyc/evidence.lemmy" 14 "verify"
check_repo_file "lemmyc/ir.lemmy" 6 "verify"
check_repo_file "lemmyc/verified_rt.lemmy" 83 "verify"

echo "[4/4] Checking parallel multi-ret SHA-256 ABI sanity and lemmyk2 standalone..."

# Verify lemmyk2 rejects a missing/invalid artifact cleanly and lemmyc2 verifies its own SHA-256 bundle
cat > "$TMPDIR/one_thm.lemmy" <<'EOF'
theorem one_plus_one() : 2 + 2 == 4 by { auto }
EOF
one_out="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$TMPDIR/one_thm.lemmy" 2>&1)" \
  || fail "lemmyc2 --verify-evidence one_thm failed: $one_out"
printf '%s\n' "$one_out" | grep -q 'evidence verified: 1 artifacts ok' \
  || fail "one_thm expected 1 artifact ok, got: $one_out"

cat > "$TMPDIR/bad.lmev" <<'EOF'
not-a-valid-lmev-artifact
EOF
if "$LEMMYK" "$TMPDIR/bad.lmev" >/dev/null 2>&1; then
  fail "lemmyk2 accepted invalid artifact"
fi

# Compile a multi-file program using ev_sha256_str under parallel O2, parallel O1, and serial O2
cat > "$TMPDIR/sha_helper.lemmy" <<'EOF'
def sha_check_vec(label : String, got : String, want : String) → Bool / { Fs } {
  if got == want then true
  else {
    Fs.eprint("MISMATCH " ++ label ++ ": got=" ++ got ++ " want=" ++ want ++ "\n")
    false
  }
}
EOF

cat > "$TMPDIR/sha_main.lemmy" <<EOF
include "$ROOT/lemmyc/evidence.lemmy"
include "$TMPDIR/sha_helper.lemmy"

def sha_hex(s : String) → String {
  ev_bytes_to_hex(String.toBytes(ev_sha256_str(s)))
}

shell @main(args : List[String]) → Int {
  let _ = args
  let ok1 = sha_check_vec("empty", sha_hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
  let ok2 = sha_check_vec("abc", sha_hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  let ok3 = sha_check_vec("448bit", sha_hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"), "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
  let ok4 = sha_check_vec("64a", sha_hex("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"), "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb")
  if ok1 ∧ ok2 ∧ ok3 ∧ ok4 then 0 else 1
}
EOF

for cfg in "O2:" "O1:" "O2:--jobs=1" "O2:--jobs=8"; do
  opt="${cfg%%:*}"
  jflag="${cfg#*:}"
  tag="${opt}_${jflag#--}"
  tag="${tag:-${opt}_par}"
  obj="$TMPDIR/sha_${tag}.o"
  bin="$TMPDIR/sha_${tag}"
  # shellcheck disable=SC2086
  "$LEMMYC" --target=x86_64 --trust=mebro "--opt=$opt" --standalone $jflag "$TMPDIR/sha_main.lemmy" -o "$obj" \
    || fail "parallel SHA-256 compile failed ($opt $jflag)"
  "$LD" -static "$obj" -o "$bin" || fail "parallel SHA-256 link failed ($opt $jflag)"
  "$bin" || fail "parallel SHA-256 runtime mismatch/crash ($opt $jflag)"
done

echo "  PASS: SHA-256 parallel multi-ret sanity (O2 par, O1 par, O2 j1, O2 j8) + lemmyc2/lemmyk2 evidence check"
echo "ALL_FV_CHECKS_PASSED"
