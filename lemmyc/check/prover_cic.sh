#!/bin/sh
# Regression suite for CIC lifting, prover soundness, and `needs 🎲` fuzz evaluation.
# Verifies every positive theorem through `lemmyc2 --check-demands --verify-evidence`
# (which invokes the zero-extra-axiom `lemmyk` kernel with expected `stmt_hash`),
# and exercises standalone `lemmyk2` (including `--proved-only` rejection of fuzz records).
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
LEMMYC="${LEMMYC_BIN:-$ROOT/build/lemmyc2}"
LEMMYK="${LEMMYK_BIN:-$ROOT/build/lemmyk2}"
DENY="--deny=sorry,fuzzed,checked,trap,unimplemented"

[ -x "$LEMMYC" ] || { echo "FAIL: missing $LEMMYC" >&2; exit 1; }
[ -x "$LEMMYK" ] || { echo "FAIL: missing $LEMMYK" >&2; exit 1; }

TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmyc-prover-cic.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT INT TERM

PASS=0
FAIL=0

fail_msg() {
  echo "FAIL: $*" >&2
  FAIL=$((FAIL + 1))
}

pass_msg() {
  PASS=$((PASS + 1))
}

# expect_cic_ok <name> <expected_artifacts> <code_on_stdin>
expect_cic_ok() {
  _name="$1"
  _n="$2"
  _f="$TMPDIR/$_name.lemmy"
  cat > "$_f"
  set +e
  _out="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$_f" 2>&1)"
  _rc=$?
  set -e
  if [ "$_rc" -ne 0 ]; then
    fail_msg "$_name: expected rc=0, got rc=$_rc: $_out"
    return
  fi
  if ! printf '%s\n' "$_out" | grep -q "evidence verified: $_n artifacts ok"; then
    fail_msg "$_name: expected '$_n artifacts ok', got: $_out"
    return
  fi
  if ! printf '%s\n' "$_out" | grep -q "fuzzed=0 checked=0 sorry=0"; then
    fail_msg "$_name: unexpected weak/sorry evidence: $_out"
    return
  fi
  pass_msg
}

# expect_reject <name> <flags> <expected_substr_or_empty> <code_on_stdin>
expect_reject() {
  _name="$1"
  _flags="$2"
  _sub="$3"
  _f="$TMPDIR/$_name.lemmy"
  cat > "$_f"
  set +e
  # shellcheck disable=SC2086
  _out="$("$LEMMYC" $_flags "$_f" 2>&1)"
  _rc=$?
  set -e
  if [ "$_rc" -eq 0 ]; then
    fail_msg "$_name: unexpectedly succeeded: $_out"
    return
  fi
  if [ -n "$_sub" ] && ! printf '%s\n' "$_out" | grep -q "$_sub"; then
    fail_msg "$_name: expected substring '$_sub' (rc=$_rc), got: $_out"
    return
  fi
  pass_msg
}

# expect_fuzz_ok <name> <expected_substr> <code_on_stdin>
expect_fuzz_ok() {
  _name="$1"
  _sub="$2"
  _f="$TMPDIR/$_name.lemmy"
  cat > "$_f"
  set +e
  _out="$("$LEMMYC" --check-demands --verify-evidence "$_f" 2>&1)"
  _rc=$?
  set -e
  if [ "$_rc" -ne 0 ]; then
    fail_msg "$_name: expected rc=0, got rc=$_rc: $_out"
    return
  fi
  if ! printf '%s\n' "$_out" | grep -q "$_sub"; then
    fail_msg "$_name: expected '$_sub', got: $_out"
    return
  fi
  # Confirm `--deny=fuzzed` rejects it
  set +e
  "$LEMMYC" --check-demands --deny=fuzzed "$_f" >/dev/null 2>&1
  _drc=$?
  set -e
  if [ "$_drc" -eq 0 ]; then
    fail_msg "$_name: --deny=fuzzed unexpectedly accepted fuzz demand"
    return
  fi
  pass_msg
}

echo "[1/5] CIC lifting positive tests (zero extra axioms, kernel-verified)..."

expect_cic_ok "p01_enc_dec" 1 <<'EOF'
enum Op { Add, Sub, Xor }
def enc(o : Op) → Nat { match o { Op.Add ⇒ 1, Op.Sub ⇒ 41, Op.Xor ⇒ 49 } }
def dec(b : Nat) → Option[Op] {
  if b == 1 then some(Op.Add)
  else if b == 41 then some(Op.Sub)
  else if b == 49 then some(Op.Xor)
  else none
}
theorem enc_dec(o : Op) : dec(enc(o)) == some(o) by {
  cases o {
    Op.Add ⇒ { simp [enc, dec] }
    Op.Sub ⇒ { simp [enc, dec] }
    Op.Xor ⇒ { simp [enc, dec] }
  }
}
EOF

expect_cic_ok "p02_enums_and_noconfusion" 7 <<'EOF'
enum Perm { Excl, Ro }
enum Color { Red, Blue }
def is_excl(p : Perm) → Bool { match p { Perm.Excl ⇒ true, Perm.Ro ⇒ false } }
def flip(c : Color) → Color { match c { Color.Red ⇒ Color.Blue, Color.Blue ⇒ Color.Red } }
def is_zero(n : Nat) → Bool { n == 0 }
theorem t_excl : is_excl(Perm.Excl) == true by { simp [is_excl] }
theorem t_ro : is_excl(Perm.Ro) == false by { simp [is_excl] }
theorem flip_inv(c : Color) : flip(flip(c)) == c by {
  cases c {
    Color.Red ⇒ { simp [flip] }
    Color.Blue ⇒ { simp [flip] }
  }
}
theorem t_z0 : is_zero(0) == true by { simp [is_zero] }
theorem t_z1 : is_zero(1) == false by { simp [is_zero] }
theorem neq_perm : Perm.Excl == Perm.Ro → False by {
  intro h
  simp
}
theorem neq_perm2 : Perm.Excl ≠ Perm.Ro by auto
EOF

expect_cic_ok "p03_transitive_and_prop_defs" 4 <<'EOF'
def f1(n : Nat) → Nat { n + 1 }
def f2(n : Nat) → Nat { f1(n) * 2 }
theorem t_tr : f2(3) == 8 by { simp [f2, f1] }
theorem t_tr_auto : f2(3) == 8 by auto
def my_eq(a : Nat, b : Nat) → Prop { a == b }
theorem t_peq(x : Nat) : my_eq(x, x) by { simp [my_eq] }
def is_pos(x : Nat) → Prop { x > 0 }
theorem t_ppos(x : Nat) : x ≥ 1 → is_pos(x) by {
  intro h
  unfold [is_pos]
  omega
}
EOF

expect_cic_ok "p04_structural_recursion" 5 <<'EOF'
def add_n(n : Nat, m : Nat) → Nat {
  match n {
    0 ⇒ m
    succ(k) ⇒ add_n(k, m) + 1
  }
}
theorem add_n_zero(n : Nat) : add_n(n, 0) == n by {
  induction n {
    0 ⇒ { simp [add_n] }
    succ(k) ⇒ { simp [add_n, ih] }
  }
}
def dbl(n : Nat) → Nat {
  if n == 0 then 0 else dbl(n - 1) + 2
}
theorem dbl_eq(n : Nat) : dbl(n) == n + n by {
  induction n {
    0 ⇒ { simp [dbl] }
    succ(k) ⇒ { simp [dbl, ih] omega }
  }
}
enum Tree { Leaf(Nat), Node(Tree, Tree) }
def tsize(t : Tree) → Nat {
  match t {
    Tree.Leaf(_) ⇒ 1
    Tree.Node(l, r) ⇒ tsize(l) + tsize(r)
  }
}
theorem tsize_pos(t : Tree) : tsize(t) ≥ 1 by {
  induction t {
    Tree.Leaf(v) ⇒ { simp [tsize] }
    Tree.Node(l, r) ⇒ { simp [tsize] omega }
  }
}
enum Reg { Rax, Rcx }
def emit_all(rs : List[Reg]) → List[Nat] {
  match rs {
    [] ⇒ []
    r :: rest ⇒ 1 :: emit_all(rest)
  }
}
theorem emit_len(rs : List[Reg]) : emit_all(rs).length == rs.length by {
  induction rs {
    [] ⇒ { simp [emit_all] }
    r :: rest ⇒ { simp [emit_all, ih] }
  }
}
def sum_l(xs : List[Nat]) → Nat {
  match xs {
    [] ⇒ 0
    x :: rest ⇒ x + sum_l(rest)
  }
}
theorem sum_app(xs : List[Nat], ys : List[Nat]) : sum_l(xs ++ ys) == sum_l(xs) + sum_l(ys) by {
  induction xs {
    [] ⇒ { simp [sum_l] }
    x :: rest ⇒ { simp [sum_l, ih] omega }
  }
}
EOF

expect_cic_ok "p05_higher_order_and_wp" 3 <<'EOF'
def apply_f(f : Nat → Nat, x : Nat) → Nat { f(x) }
theorem t_ho1 : apply_f(fun (x : Nat) ⇒ x + 1, 4) == 5 by { simp [apply_f] }
def holds(P : Nat → Prop, x : Nat) → Prop { P(x) }
theorem t_ho2(P : Nat → Prop, x : Nat) : P(x) → holds(P, x) by {
  intro h
  unfold [holds]
  exact h
}
enum Stmt { Skip, Inc, Seq(Stmt, Stmt) }
def wp(s : Stmt, Q : Nat → Prop, st : Nat) → Prop {
  match s {
    Stmt.Skip ⇒ Q(st)
    Stmt.Inc ⇒ Q(st + 1)
    Stmt.Seq(a, b) ⇒ wp(a, fun (st2 : Nat) ⇒ wp(b, Q, st2), st)
  }
}
def eval(s : Stmt, st : Nat) → Nat {
  match s {
    Stmt.Skip ⇒ st
    Stmt.Inc ⇒ st + 1
    Stmt.Seq(a, b) ⇒ eval(b, eval(a, st))
  }
}
theorem wp_sound(s : Stmt) : ∀ (Q : Nat → Prop), ∀ (st : Nat), wp(s, Q, st) → Q(eval(s, st)) by {
  induction s {
    Stmt.Skip ⇒ {
      intros Q st h
      exact h
    }
    Stmt.Inc ⇒ {
      intros Q st h
      exact h
    }
    Stmt.Seq(a, b) ⇒ {
      intros Q st h
      exact ih1(Q, eval(a, st), ih0(fun (st2 : Nat) ⇒ wp(b, Q, st2), st, h))
    }
  }
}
EOF

expect_cic_ok "p06_records_data_param_types" 9 <<'EOF'
type Pt { x : Nat, y : Nat }
def move_x(p : Pt, dx : Nat) → Pt { { p with x := p.x + dx } }
theorem t_rec : move_x(Pt { x := 2, y := 5 }, 3).x == 5 by { simp [move_x] }
theorem t_rec_y(p : Pt, dx : Nat) : move_x(p, dx).y == p.y by { simp [move_x] }

def unwrap_or(o : Option[Nat], d : Nat) → Nat {
  match o { some(v) ⇒ v, none ⇒ d }
}
theorem t_opt1 : unwrap_or(some(7), 0) == 7 by { simp [unwrap_or] }
theorem t_opt2 : unwrap_or(none, 9) == 9 by { simp [unwrap_or] }

def is_ok(r : Result[Nat, Bool]) → Bool {
  match r { Ok(_) ⇒ true, Err(_) ⇒ false }
}
theorem t_res1 : is_ok(Ok(1)) == true by { simp [is_ok] }

def swap(p : (Nat × Bool)) → (Bool × Nat) { (p.2, p.1) }
theorem t_prod : swap((3, true)).1 == true by { simp [swap] }

enum Box[T] { Empty, Full(T) }
def unbox_nat(b : Box[Nat]) → Nat { match b { Box.Empty ⇒ 0, Box.Full(x) ⇒ x } }
theorem t_box : unbox_nat(Box.Full(42)) == 42 by { simp [unbox_nat] }

enum Box2 static (T : Type) { Empty2, Full2(T) }
def unbox2(b : Box2[Nat]) → Nat { match b { Box2.Empty2 ⇒ 0, Box2.Full2(x) ⇒ x } }
theorem t_box2 : unbox2(Box2.Full2(9)) == 9 by { simp [unbox2] }

type Pair static (A : Type) (B : Type) { fst : A, snd : B }
def get_fst(p : Pair[Nat, Bool]) → Nat { p.fst }
theorem t_pair(n : Nat, b : Bool) : get_fst(Pair { fst := n, snd := b }) == n by { simp [get_fst] }
EOF

expect_cic_ok "p07_let_stmt_int_bv_mod_list_ite" 18 <<'EOF'
def add3(x : Nat) → Nat {
  let y = x + 1
  let z = y + 2
  z
}
def f_stmt(x : Nat) → Nat {
  if x == 0 {
    return 10
  }
  let y = x + 1
  y * 2
}
theorem t_let(x : Nat) : add3(x) == x + 3 by { simp [add3] omega }
theorem t_f0 : f_stmt(0) == 10 by { simp [f_stmt] }
theorem t_f3 : f_stmt(3) == 8 by { simp [f_stmt] }

def is_neg(z : Int) → Bool { z < 0 }
theorem t_int1 : is_neg(-3) == true by { simp [is_neg] }
theorem t_int2 : is_neg(5) == false by { simp [is_neg] }
theorem t_bv1(x : BitVec[8]) : u(x) < 256 by auto
theorem t_bv2(x : BitVec[8]) : u(x) < 256 by { bv_decide }

theorem mod_lt(r : Nat) : r < 8 → (r mod 8) == r by auto
theorem mod_lin(a : Nat, b : Nat) : b < 8 → ((192 + a * 8 + b) mod 8) == b by auto
theorem mod_const : (221 mod 8) == 5 by auto

enum Reg { Rax, Rcx }
theorem l_nil_app(xs : List[Nat]) : ([] ++ xs) == xs by auto
theorem l_cons_app(x : Nat, xs : List[Nat], ys : List[Nat]) : ((x :: xs) ++ ys) == (x :: (xs ++ ys)) by auto
theorem l_app_assoc(xs : List[Nat], ys : List[Nat], zs : List[Nat]) : ((xs ++ ys) ++ zs) == (xs ++ (ys ++ zs)) by auto
theorem l_len_cons(x : Nat, xs : List[Nat]) : (x :: xs).length == xs.length + 1 by auto
theorem l_reg_nil(rs : List[Reg]) : ([] ++ rs) == rs by auto

theorem ite_bound(r : Nat) : (if r ≥ 8 then 4 else 0) ≤ 4 by auto
def rex_bytes(r : Nat) → List[Nat] { if r ≥ 8 then [65] else [] }
theorem rex_len(r : Nat) : rex_bytes(r).length ≤ 1 by { simp [rex_bytes] }

theorem t_chain(x : Nat) : add3(add3(x)) == x + 6 by {
  rw [t_let]
  rw [t_let]
  omega
}
EOF

expect_cic_ok "p08_tactics_and_demand_lookup" 14 <<'EOF'
theorem t_ex1(n : Nat) : ∃ (m : Nat), m == n + 1 by {
  use n + 1
  rfl
}
theorem t_ex2(P : Nat → Prop) : (∃ (x : Nat), P(x)) → (∀ (y : Nat), P(y) → y ≥ 0) → ∃ (z : Nat), z ≥ 0 by {
  intros hex hall
  cases hex {
    Exists.intro(w, hw) ⇒ {
      use w
      exact hall(w, hw)
    }
  }
}
theorem t_and(P : Prop, Q : Prop) : (P ∧ Q) → (Q ∧ P) by {
  intro h
  cases h {
    And.intro(hp, hq) ⇒ {
      split
      exact hq
      exact hp
    }
  }
}
theorem t_or(P : Prop, Q : Prop) : (P ∨ Q) → (Q ∨ P) by {
  intro h
  cases h {
    inl(hp) ⇒ { right exact hp }
    inr(hq) ⇒ { left exact hq }
  }
}
def f(x : Nat) → Nat { x + 1 }
theorem t_sym(a : Nat, b : Nat) : a == b → b == a by {
  intro h
  exact eq_symm(h)
}
theorem t_trans(a : Nat, b : Nat, c : Nat) : a == b → b == c → a == c by {
  intros h1 h2
  exact eq_trans(h1, h2)
}
theorem t_congr(a : Nat, b : Nat) : a == b → f(a) == f(b) by {
  intro h
  exact congrArg(f, h)
}
theorem t_apply(P : Nat → Prop, Q : Nat → Prop, h1 : ∀ (x : Nat), P(x) → Q(x), h2 : P(5)) : Q(5) by {
  apply h1
  exact h2
}
theorem t_have(x : Nat) : x + 2 == 2 + x by {
  have h : x + 1 == 1 + x by { omega }
  omega
}
theorem t_calc(a : Nat, b : Nat, c : Nat) : a == b → b == c → a + 2 == c + 2 by {
  intro h1 h2
  calc {
    a + 2 == b + 2 by { rw [h1] }
    _ == c + 2 by { rw [h2] }
  }
}
theorem t_nat_qual(n : Nat) : n + 0 == n by {
  induction n {
    Nat.zero ⇒ { rfl }
    Nat.succ(k) ⇒ { omega }
  }
}
def mux(c : Bool, a : Nat, b : Nat) → Nat { if c then a else b }
theorem t_mux(c : Bool, a : Nat, b : Nat) : a ≤ 10 → b ≤ 10 → mux(c, a, b) ≤ 10 by {
  intros ha hb
  cases c {
    true ⇒ { simp [mux] omega }
    false ⇒ { simp [mux] omega }
  }
}
def inc(x : Nat) → Nat { x + 1 }
theorem inc_gt(x : Nat) : inc(x) > x by { simp [inc] omega }
demand ∀ (x : Nat), inc(x) > x
EOF

expect_cic_ok "p_debruijn_capture_simp" 2 <<'EOF'
type Copy { src : Nat, dst : Nat }
type St { x : Nat, y : Nat }
enum Out { Goto(s : St), Halt(s : St) }

def apply_copies(cs : List[Copy], s : St) → St
  decreases cs
{
  match cs {
    [] ⇒ s
    c :: rest ⇒ apply_copies(rest, St { x := s.x + c.src, y := s.y + c.dst })
  }
}

def step_br(cond : Nat, cs_t : List[Copy], cs_f : List[Copy], s : St) → Out {
  if cond ≠ 0 then Out.Goto(apply_copies(cs_t, s)) else Out.Halt(apply_copies(cs_f, s))
}

theorem br_zero(cond : Nat, cs_t : List[Copy], cs_f : List[Copy], s : St, hz : cond == 0)
  : step_br(cond, cs_t, cs_f, s) == Out.Halt(apply_copies(cs_f, s)) by {
  have d : step_br(cond, cs_t, cs_f, s) == (if cond ≠ 0 then Out.Goto(apply_copies(cs_t, s)) else Out.Halt(apply_copies(cs_f, s))) by { rfl }
  rw [d]
  rw [hz]
  simp
}

theorem br_one(cond : Nat, cs_t : List[Copy], cs_f : List[Copy], s : St, ho : cond == 1)
  : step_br(cond, cs_t, cs_f, s) == Out.Goto(apply_copies(cs_t, s)) by {
  have d : step_br(cond, cs_t, cs_f, s) == (if cond ≠ 0 then Out.Goto(apply_copies(cs_t, s)) else Out.Halt(apply_copies(cs_f, s))) by { rfl }
  rw [d]
  rw [ho]
  simp
}
EOF

expect_cic_ok "p_string_cic_lifting" 8 <<'EOF'
def tag_of(s : String) → Nat {
  if s == "alpha" then 1 else if s == "beta" then 2 else 0
}
theorem s_eq_refl : "hello" == "hello" by auto
theorem s_neq_impl : "a" == "b" → 0 == 1 by { auto }
theorem s_neq_false : "ab" == "ac" → False by {
  intro h
  auto
}
theorem s_len_diff : "a" == "ab" → 0 == 1 by { auto }
theorem s_if_hit : tag_of("alpha") == 1 by { simp [tag_of] }
theorem s_if_miss : tag_of("gamma") == 0 by { simp [tag_of] }
theorem s_to_bytes : String.toBytes("ab") == [97, 98] by auto
theorem s_concat : "ab" ++ "c" == "abc" by auto
EOF

expect_cic_ok "p_list_nat_beq_and_multi_intro" 4 <<'EOF'
def is_pair(xs : List[Nat]) → Nat { if xs == [1, 2] then 10 else 20 }
theorem l_hit : is_pair([1, 2]) == 10 by { simp [is_pair] }
theorem l_miss : is_pair([1, 3]) == 20 by { simp [is_pair] }
theorem multi_have_intro(a : Nat, b : Nat, c : Nat, d : Nat)
  : a + 1 == b → b + 1 == c → c + 1 == d → a + 3 == d by {
  intro p1
  intro p2
  intro p3
  have h1 : a + 0 == a by auto
  have h2 : d + 0 == d by auto
  have h3 : (a + 1) + 2 == a + 3 by auto
  omega
}
theorem multi_forall_auto(a : Nat, b : Nat, c : Nat, d : Nat)
  : a + 1 == b → b + 1 == c → c + 1 == d → a + 3 == d by auto
EOF

expect_cic_ok "p_custom_gen_sound_shape" 2 <<'EOF'
def gen_pos(r : BitVec[64]) → Nat { (u(r) mod 1000) + 1 }
theorem cg_true : ∀ (_fuzz_r : BitVec[64]), True by auto
theorem cg_pos : ∀ (_fuzz_r : BitVec[64]), gen_pos(_fuzz_r) > 0 by auto
EOF

expect_cic_ok "p_hof_bare_ident" 4 <<'EOF'
def dbl(n : Nat) → Nat { n + n }
def add2(a : Nat, b : Nat) → Nat { a + b }
def is_pos(n : Nat) → Bool { n > 0 }
def is_zero(n : Nat) → Bool { n == 0 }
theorem t_map_ident() : [1, 2, 3].map(dbl) == [2, 4, 6] by { simp }
theorem t_foldl_ident() : [1, 2, 3].foldl(add2, 10) == 16 by { simp }
theorem t_all_ident() : [1, 2, 3].all(is_pos) == true by { simp }
theorem t_any_ident() : [1, 0, 3].any(is_zero) == true by { simp }
EOF

expect_cic_ok "p_list_index_getd" 4 <<'EOF'
def safe_idx(xs : List[Nat], i : Nat) → Nat {
  if i < xs.length then xs[i] else 0
}
theorem t_idx_lit() : [10, 20, 30][1] == 20 by { simp }
theorem t_idx_0(h : Nat, t : List[Nat]) : (h :: t)[0] == h by { refl }
theorem t_idx_succ(h : Nat, x : Nat, t : List[Nat]) : (h :: x :: t)[1] == x by { refl }
theorem t_safe_idx() : safe_idx([10, 20, 30], 2) == 30 by { refl }
EOF

expect_cic_ok "p_list_range" 3 <<'EOF'
theorem t_range_0() : List.range(0) == [] by { simp }
theorem t_range_4() : List.range(4) == [0, 1, 2, 3] by { simp }
theorem t_range_idx() : List.range(5)[3] == 3 by { simp }
EOF

expect_cic_ok "p_map_ops_and_laws" 10 <<'EOF'
theorem t_map_empty(k : Nat) : Map.lookup(Map.empty[Nat, Nat], k) == none by { auto }
theorem t_map_ins_concrete() : Map.lookup(Map.insert(Map.empty[Nat, Nat], 7, 42), 7) == some(42) by { simp }
theorem t_map_ins_miss_concrete() : Map.lookup(Map.insert(Map.empty[Nat, Nat], 7, 42), 8) == none by { simp }
theorem t_map_overwrite_concrete() : Map.lookup(Map.insert(Map.insert(Map.empty[Nat, Nat], 7, 10), 7, 99), 7) == some(99) by { simp }
theorem t_map_contains_hit() : Map.contains(Map.insert(Map.empty[Nat, Nat], 3, 11), 3) == true by { simp }
theorem t_map_contains_miss() : Map.contains(Map.insert(Map.empty[Nat, Nat], 3, 11), 4) == false by { simp }
theorem t_map_remove() : Map.lookup(Map.remove(Map.insert(Map.empty[Nat, Nat], 3, 11), 3), 3) == none by { simp }
theorem t_map_ins_eq_sym(m : Map[Nat, Nat], k : Nat, v : Nat) : Map.lookup(Map.insert(m, k, v), k) == some(v) by {
  auto
}
theorem t_map_ins_ne_sym(m : Map[Nat, Nat], k1 : Nat, k2 : Nat, v : Nat) : (k1 ≠ k2) → (Map.lookup(Map.insert(m, k1, v), k2) == Map.lookup(m, k2)) by {
  intro h
  auto
}
theorem t_map_ins_chain(m : Map[Nat, Nat], k1 : Nat, k2 : Nat, v1 : Nat, v2 : Nat) : (k1 ≠ k2) → (Map.lookup(Map.insert(Map.insert(m, k1, v1), k2, v2), k1) == some(v1)) by {
  intro h
  auto
}
EOF

# Live smoke: verbatim lemmyi/ops.demand:eval_int_un_scalar (incl. Bswap via List.range + bs[i])
_f_ops="$TMPDIR/p_live_lemmyi_ops.lemmy"
cat > "$_f_ops" <<EOF
include "$ROOT/lemmyi/ast.demand"
include "$ROOT/lemmyi/layout.demand"
include "$ROOT/lemmyi/ops.demand"

theorem t_ops_add() : eval_int_bin_scalar(IntBinOp.Add, 8, 3, 4) == some(7) by { simp }
theorem t_ops_icmp() : eval_icmp_scalar(CmpPred.Eq, 8, 5, 5) == 1 by { simp }
theorem t_ops_not() : eval_int_un_scalar(IntUnOp.Not, 8, 0) == 255 by { simp }
theorem t_ops_ctpop() : eval_int_un_scalar(IntUnOp.Ctpop, 8, 15) == 4 by { simp }
theorem t_ops_bswap() : eval_int_un_scalar(IntUnOp.Bswap, 16, 258) == 513 by { simp }
EOF
set +e
_out_ops="$("$LEMMYC" --check-demands --verify-evidence "$_f_ops" 2>&1)"
_rc_ops=$?
set -e
if [ "$_rc_ops" -ne 0 ] || ! printf '%s\n' "$_out_ops" | grep -q "evidence verified: 5 artifacts ok" || ! printf '%s\n' "$_out_ops" | grep -q "proved=5 fuzzed=0 checked=0 sorry=1"; then
  fail_msg "p_live_lemmyi_ops failed (rc=$_rc_ops): $_out_ops"
else
  pass_msg
fi

# Live smoke: shipped backend_x86_64_o0.lemmy:x86_o0_tr_fn + ir_field_offset (zero sorry!)
_f_o0="$TMPDIR/p_live_x86_o0_tr_fn.lemmy"
cat > "$_f_o0" <<EOF
include "$ROOT/lemmyc/ir.lemmy"
include "$ROOT/lemmyc/elf64.lemmy"
include "$ROOT/lemmyc/backend_x86_64_o0.lemmy"

def smoke_demo_fn() → FnDecl {
  FnDecl {
    name := "@id",
    export_info := none,
    inline_hint := InlineHint.Default,
    params := [],
    results := [CoreType.I64],
    blocks := [Block {
      label := "entry",
      params := [],
      cold := false,
      instrs := [Instr.Const("%0", CoreType.I64, Val.Bits(64, 42))],
      term := Term.Ret([Operand.Local("%0")])
    }]
  }
}

theorem t_smoke_fo_pk() : ir_field_offset(64, CoreType.PackedStruct([CoreType.I8, CoreType.I64]), 1) == 1 by { refl }
theorem t_smoke_fo_st() : ir_field_offset(64, CoreType.Struct([FieldType { ty := CoreType.I8, align_override := 0 }]), 0) == 0 by { refl }
theorem t_smoke_tr_fn_name() : x86_o0_tr_fn(smoke_demo_fn()).name == "@id" by { refl }
theorem t_smoke_tr_fn_res() : x86_o0_tr_fn(smoke_demo_fn()).results == [TrTy.I64] by { refl }
theorem t_smoke_tr_fn_blks() : x86_o0_tr_fn(smoke_demo_fn()).blocks[0].instrs.length == 1 by { refl }
theorem t_smoke_tr_fn_sym(f : FnDecl) : x86_o0_tr_fn(f).name == f.name by { refl }
EOF
set +e
_out_o0="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$_f_o0" 2>&1)"
_rc_o0=$?
set -e
if [ "$_rc_o0" -ne 0 ] || ! printf '%s\n' "$_out_o0" | grep -q "fuzzed=0 checked=0 sorry=0"; then
  fail_msg "p_live_x86_o0_tr_fn failed (rc=$_rc_o0): $_out_o0"
else
  pass_msg
fi

# Positive regressions: Int.* CIC prelude theorems, sign/abs rfl, and Map[K, V] theorem calls
expect_cic_ok "p_int_prelude_ring_order" 23 <<'EOF'
theorem t_ofNat_add(a : Nat, b : Nat) : Int.ofNat(a) + Int.ofNat(b) == Int.ofNat(a + b) by { exact Int.ofNat_add(a, b) }
theorem t_ofNat_mul(a : Nat, b : Nat) : Int.ofNat(a) * Int.ofNat(b) == Int.ofNat(a * b) by { exact Int.ofNat_mul(a, b) }
theorem t_ofNat_le(a : Nat, b : Nat, h : a ≤ b) : Int.ofNat(a) ≤ Int.ofNat(b) by { exact Int.ofNat_le(a, b, h) }
theorem t_ofNat_le_apply(a : Nat, b : Nat, h : a ≤ b) : Int.ofNat(a) ≤ Int.ofNat(b) by {
  apply Int.ofNat_le
  exact h
}
theorem t_zero_add(x : Int) : 0 + x == x by { exact Int.zero_add(x) }
theorem t_add_comm(x : Int, y : Int) : x + y == y + x by { exact Int.add_comm(x, y) }
theorem t_add_assoc(x : Int, y : Int, z : Int) : (x + y) + z == x + (y + z) by { exact Int.add_assoc(x, y, z) }
theorem t_add_neg_self(x : Int) : x + Int.neg(x) == 0 by { exact Int.add_neg_self(x) }
theorem t_neg_add(x : Int, y : Int) : Int.neg(x + y) == Int.neg(x) + Int.neg(y) by { exact Int.neg_add(x, y) }
theorem t_neg_neg(x : Int) : Int.neg(Int.neg(x)) == x by { exact Int.neg_neg(x) }
theorem t_mul_add(x : Int, y : Int, z : Int) : x * (y + z) == x * y + x * z by { exact Int.mul_add(x, y, z) }
theorem t_add_mul(x : Int, y : Int, z : Int) : (x + y) * z == x * z + y * z by { exact Int.add_mul(x, y, z) }
theorem t_mul_neg(x : Int, y : Int) : x * Int.neg(y) == Int.neg(x * y) by { exact Int.mul_neg(x, y) }
theorem t_neg_mul(x : Int, y : Int) : Int.neg(x) * y == Int.neg(x * y) by { exact Int.neg_mul(x, y) }
theorem t_zero_sub(x : Int) : 0 - x == Int.neg(x) by { exact Int.zero_sub(x) }
theorem t_zero_sub_call(x : Int) : Int.sub(0, x) == Int.neg(x) by { exact Int.zero_sub(x) }
theorem t_sub_def(x : Int, y : Int) : x - y == x + Int.neg(y) by { exact Int.sub_def(x, y) }
theorem t_add_sub_cancel(x : Int, y : Int) : (x + y) - y == x by { exact Int.add_sub_cancel(x, y) }
theorem t_sub_add_cancel(x : Int, y : Int) : (x - y) + y == x by { exact Int.sub_add_cancel(x, y) }
theorem t_natAbs_neg(x : Int) : Int.natAbs(Int.neg(x)) == Int.natAbs(x) by { exact Int.natAbs_neg(x) }
theorem t_lit_ofNat_rfl : 8 == Int.ofNat(8) by { rfl }
theorem t_rw_mixed_nat_int(a : Nat, b : Nat) : Int.ofNat(a + b) == Int.ofNat(b) + Int.ofNat(a) by {
  rw [Int.add_comm]
  rw [Int.ofNat_add]
  rfl
}
theorem t_rw_neg_mul_neg(x : Int, y : Int) : Int.neg(x) * Int.neg(y) == x * y by {
  rw [Int.neg_mul]
  rw [Int.mul_neg]
  rw [Int.neg_neg]
  rfl
}
EOF

expect_cic_ok "p_int_sign_abs_rfl" 7 <<'EOF'
theorem t_ofNat_ge_zero_bool(k : Nat) : (Int.ofNat(k) ≥ 0) == true by { rfl }
theorem t_ofNat_ge_zero_prop(k : Nat) : Int.ofNat(k) ≥ 0 by { auto }
theorem t_neg_succ_ge_zero_bool(n : Nat) : (Int.neg(Int.ofNat(Nat.succ(n))) ≥ 0) == false by { rfl }
theorem t_neg_add1_ge_zero_bool(n : Nat) : (Int.neg(Int.ofNat(n + 1)) ≥ 0) == false by { rfl }
theorem t_neg_succ_not_ge_zero_prop(n : Nat) : ¬(Int.neg(Int.ofNat(Nat.succ(n))) ≥ 0) by { auto }
theorem t_neg_succ_lt_zero_prop(n : Nat) : Int.neg(Int.ofNat(Nat.succ(n))) < 0 by { auto }
theorem t_natAbs_neg_succ(n : Nat) : Int.natAbs(Int.neg(Int.ofNat(Nat.succ(n)))) == Nat.succ(n) by { rfl }
EOF

expect_cic_ok "p_map_thm_value_dom" 5 <<'EOF'
theorem map_helper(mm : Map[Nat, Nat], k : Nat, v : Nat) : Map.lookup(Map.insert(mm, k, v), k) == some(v) by { auto }
theorem map_caller_direct(mm : Map[Nat, Nat], k : Nat, v : Nat) : Map.lookup(Map.insert(mm, k, v), k) == some(v) by {
  exact map_helper(mm, k, v)
}
theorem map_caller_nested(mm : Map[Nat, Nat], k1 : Nat, v1 : Nat, k2 : Nat, v2 : Nat) : Map.lookup(Map.insert(Map.insert(mm, k1, v1), k2, v2), k2) == some(v2) by {
  exact map_helper(Map.insert(mm, k1, v1), k2, v2)
}
theorem map_caller_rw(mm : Map[Nat, Nat], k : Nat, xs : List[Nat]) : Map.lookup(Map.insert(mm, k, xs[0]), k) == some(xs[0]) by {
  rw [map_helper(mm, k, xs[0])]
  rfl
}
theorem map_caller_empty(k : Nat, v : Nat) : Map.lookup(Map.insert(Map.empty[Nat, Nat], k, v), k) == some(v) by {
  exact map_helper(Map.empty[Nat, Nat], k, v)
}
EOF

expect_cic_ok "p_rec_match_arm_spec_and_shadow" 3 <<'EOF'
enum Peano { Z, S(Peano) }
enum St { Mk(Nat, Nat) }
def big_step(s : St) → St {
  match s {
    St.Mk(a, b) ⇒
      if a == 0 then St.Mk(b + 1, a + 2)
      else if a == 1 then St.Mk(b + 3, a + 4)
      else if a == 2 then St.Mk(b + 5, a + 6)
      else if a == 3 then St.Mk(b + 7, a + 8)
      else if a == 4 then St.Mk(b + 9, a + 10)
      else St.Mk(a + b, b + 1)
  }
}
def step_wrap(s : St) → St {
  match s {
    St.Mk(a, b) ⇒
      let s1 = big_step(St.Mk(a, b))
      let s2 = big_step(s1)
      let s3 = big_step(s2)
      match s3 {
        St.Mk(x, y) ⇒ if x == 99 then s else St.Mk(x, y)
      }
  }
}
def step_nu(st : St, u : Peano) → St {
  match u {
    Peano.Z ⇒ st
    Peano.S(k) ⇒ step_nu(step_wrap(st), k)
  }
}
def step_n3(st : St) → St { step_nu(st, Peano.S(Peano.S(Peano.S(Peano.Z)))) }
def shadow_p(k : Nat, u : Peano) → Nat {
  match u {
    Peano.Z ⇒ k
    Peano.S(k) ⇒ match k { Peano.Z ⇒ 10, Peano.S(_) ⇒ 20 }
  }
}
def capture_p(x : Nat, u : Peano) → Nat {
  match u {
    Peano.Z ⇒ x
    Peano.S(k) ⇒ x + match k { Peano.Z ⇒ 1, Peano.S(_) ⇒ 2 }
  }
}
theorem t_step_n3_rfl(a : Nat, b : Nat) : step_n3(St.Mk(a, b)) == step_wrap(step_wrap(step_wrap(St.Mk(a, b)))) by { rfl }
theorem t_shadow_p(k : Nat) : shadow_p(k, Peano.S(Peano.Z)) == 10 by { rfl }
theorem t_capture_p(x : Nat) : capture_p(x, Peano.S(Peano.Z)) == x + 1 by { rfl }
EOF

# Live smoke: shipped lemmyc/ir.lemmy:ir_wrap_bits push/imul/neg-succ patterns (zero sorry!)
_f_ir_int="$TMPDIR/p_live_ir_wrap_int.lemmy"
cat > "$_f_ir_int" <<EOF
include "$ROOT/lemmyc/ir.lemmy"

theorem t_push_sub8_nonwrap(k : Nat, hk : k < 4611686018427387904) : ir_wrap_bits(64, Int.ofNat(k + 8) - 8) == k by {
  have h8 : Int.ofNat(k + 8) - 8 == Int.ofNat(k + 8) - Int.ofNat(8) by { rfl }
  have hadd : Int.ofNat(k + 8) == Int.ofNat(k) + Int.ofNat(8) by { exact Eq.symm(Int.ofNat_add(k, 8)) }
  have hsub : Int.ofNat(k + 8) - 8 == Int.ofNat(k) by {
    rw [h8]
    rw [hadd]
    rw [Int.add_sub_cancel]
    rfl
  }
  rw [hsub]
  simp [ir_wrap_bits, ir_u64_wrap_spec]
  cases k < 4611686018427387904 {
    true ⇒ simp
    false ⇒ omega
  }
}

theorem t_u64_wrap_neg_succ(n : Nat, hn : Nat.succ(n) ≤ 18446744073709551616) : ir_wrap_bits(64, Int.neg(Int.ofNat(Nat.succ(n)))) == 18446744073709551616 - Nat.succ(n) by {
  have hzero : 0 - Int.neg(Int.ofNat(Nat.succ(n))) == Int.ofNat(Nat.succ(n)) by {
    rw [Int.zero_sub]
    rw [Int.neg_neg]
    rfl
  }
  simp [ir_wrap_bits, ir_u64_wrap_spec]
  rw [hzero]
  simp
  cases Nat.succ(n) ≤ 18446744073709551616 {
    true ⇒ simp
    false ⇒ omega
  }
}

theorem t_imul_neg_neg(a : Nat, b : Nat, hab : a * b < 4611686018427387904) : ir_wrap_bits(64, Int.neg(Int.ofNat(a)) * Int.neg(Int.ofNat(b))) == a * b by {
  have hprod : Int.neg(Int.ofNat(a)) * Int.neg(Int.ofNat(b)) == Int.ofNat(a * b) by {
    rw [Int.neg_mul]
    rw [Int.mul_neg]
    rw [Int.neg_neg]
    rw [Int.ofNat_mul]
    rfl
  }
  rw [hprod]
  simp [ir_wrap_bits, ir_u64_wrap_spec]
  cases a * b < 4611686018427387904 {
    true ⇒ simp
    false ⇒ omega
  }
}
EOF
set +e
_out_ir_int="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$_f_ir_int" 2>&1)"
_rc_ir_int=$?
set -e
if [ "$_rc_ir_int" -ne 0 ] || ! printf '%s\n' "$_out_ir_int" | grep -q "fuzzed=0 checked=0 sorry=0"; then
  fail_msg "p_live_ir_wrap_int failed (rc=$_rc_ir_int): $_out_ir_int"
else
  pass_msg
fi

echo "[2/5] Negative & soundness controls (both emit=F and emit=T)..."

expect_reject "n01_false_enc_dec_F" "--check-demands" "" <<'EOF'
enum Op { Add, Sub, Xor }
def enc(o : Op) → Nat { match o { Op.Add ⇒ 1, Op.Sub ⇒ 41, Op.Xor ⇒ 49 } }
def dec(b : Nat) → Option[Op] { if b == 1 then some(Op.Add) else if b == 41 then some(Op.Sub) else if b == 49 then some(Op.Xor) else none }
theorem enc_dec(o : Op) : dec(enc(o)) == none by { cases o { Op.Add ⇒ { simp [enc, dec] } Op.Sub ⇒ { simp [enc, dec] } Op.Xor ⇒ { simp [enc, dec] } } }
EOF

expect_reject "n01_false_enc_dec_T" "--check-demands --verify-evidence" "" <<'EOF'
enum Op { Add, Sub, Xor }
def enc(o : Op) → Nat { match o { Op.Add ⇒ 1, Op.Sub ⇒ 41, Op.Xor ⇒ 49 } }
def dec(b : Nat) → Option[Op] { if b == 1 then some(Op.Add) else if b == 41 then some(Op.Sub) else if b == 49 then some(Op.Xor) else none }
theorem enc_dec(o : Op) : dec(enc(o)) == none by { cases o { Op.Add ⇒ { simp [enc, dec] } Op.Sub ⇒ { simp [enc, dec] } Op.Xor ⇒ { simp [enc, dec] } } }
EOF

expect_reject "n02_missing_case" "--check-demands" "non_exhaustive" <<'EOF'
enum Op { Add, Sub, Xor }
theorem t(o : Op) : o == o by { cases o { Op.Add ⇒ { rfl } Op.Sub ⇒ { rfl } } }
EOF

expect_reject "n03_typo_dotted_ctor_F" "--check-demands" "" <<'EOF'
enum Op { Add, Sub, Xor }
theorem t(o : Op) : o == o by { cases o { Op.Add ⇒ { rfl } Op.Subd ⇒ { rfl } } }
EOF

expect_reject "n03_typo_dotted_ctor_T" "--check-demands --verify-evidence" "" <<'EOF'
enum Op { Add, Sub, Xor }
theorem t(o : Op) : o == o by { cases o { Op.Add ⇒ { rfl } Op.Subd ⇒ { rfl } } }
EOF

expect_reject "n04_forge28_quant_ty_F" "--check-demands" "" <<'EOF'
theorem bad(h : ∀ (x : Nat), x ≥ 0) : ∀ (x : Int), x ≥ 0 by { exact h }
EOF

expect_reject "n04_forge28_quant_ty_T" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad(h : ∀ (x : Nat), x ≥ 0) : ∀ (x : Int), x ≥ 0 by { exact h }
EOF

expect_reject "n05_false_exists" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad : ∃ (x : Nat), x + 1 == 0 by { use 0 simp }
EOF

expect_reject "n06_false_mod" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad(a : Nat, b : Nat) : ((192 + a * 8 + b) mod 8) == b by auto
EOF

expect_reject "n07_false_trans" "--check-demands" "" <<'EOF'
theorem bad(a : Nat, b : Nat, c : Nat) : a == b → a == c by { intro h exact h }
EOF

expect_reject "n08_self_cycle" "--check-demands" "" <<'EOF'
theorem loop : False by { exact loop }
EOF

expect_reject "n09_ind_missing_base" "--check-demands" "" <<'EOF'
theorem bad(n : Nat) : False by { induction n { succ(k) ⇒ { exact ih } } }
EOF

expect_reject "n10_unguarded_decreases" "--check-demands" "" <<'EOF'
def bad_rec(n : Nat) → Nat
  decreases n
{
  bad_rec(n + 1)
}
EOF

expect_reject "n11_nonpos_enum" "--check-demands" "E_NON_POSITIVE" <<'EOF'
enum Bad { Mk(f : Bad → False) }
EOF

expect_reject "n12_nonpos_enum_nested" "--check-demands" "E_NON_POSITIVE" <<'EOF'
enum Bad2 { Mk(f : (Bad2 → Nat) → Nat) }
EOF

expect_reject "n13_string_false_eq" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad : "a" == "b" by auto
EOF

expect_reject "n14_string_to_bytes_false" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad : String.toBytes("ab") == [97, 99] by auto
EOF

expect_reject "n15_custom_gen_bad_shape" "--check-demands --verify-evidence" "" <<'EOF'
def gen_zero(r : BitVec[64]) → Nat { 0 }
theorem bad : ∀ (_fuzz_r : BitVec[64]), gen_zero(_fuzz_r) > 0 by auto
EOF

# Spoofed .../lemmyi/layout.demand defining next_pow2_acc with a fake decreases or requires must NOT hit known_contract_finding_sorry
mkdir -p "$TMPDIR/spoof/lemmyi"
cat > "$TMPDIR/spoof/lemmyi/layout.demand" <<'EOF'
def next_pow2_acc(target : Nat, acc : Nat) → Nat
  decreases (if target > acc then target - acc else 0)
{
  next_pow2_acc(target, acc)
}
EOF
set +e
_spoof_out="$("$LEMMYC" --check-demands "$TMPDIR/spoof/lemmyi/layout.demand" 2>&1)"
_spoof_rc=$?
set -e
if [ "$_spoof_rc" -eq 0 ]; then
  fail_msg "n16_spoof_layout_sorry unexpectedly accepted: $_spoof_out"
else
  pass_msg
fi

# Round-2 soundness regressions: deep fuel truncation, prv_term_eq truncation, >2^140 BigInt literal, opaque key collision, non-positive TypeDecl, exact-line spoofed layout.demand
python3 - "$TMPDIR" <<'PY'
import sys, os
td = sys.argv[1]
def nest_add0(atom, d):
    s = atom
    for _ in range(d):
        s = f"({s} + 0)"
    return s
for d in (24, 32, 300):
    open(os.path.join(td, f"n17_zero_eq_one_{d}.lemmy"), "w").write(
        f"theorem bad() : {nest_add0('0', d)} == {nest_add0('1', d)} by {{ rfl }}\n"
    )
    open(os.path.join(td, f"n18_all_nats_eq_{d}.lemmy"), "w").write(
        f"theorem bad(x : Nat, y : Nat) : {nest_add0('x', d)} == {nest_add0('y', d)} by {{ rfl }}\n"
    )
def nest_fn(fn, atom, d):
    s = atom
    for _ in range(d):
        s = f"{fn}({s})"
    return s
open(os.path.join(td, "n19_opaque_key_collide.lemmy"), "w").write(
    "demand def unk(x : Nat) → Nat\n"
    f"theorem bad() : {nest_fn('unk', '0', 18)} == {nest_fn('unk', '1', 18)} by {{ rfl }}\n"
)
open(os.path.join(td, "n20_bigint_2p140.lemmy"), "w").write(
    f"theorem bad() : {(1 << 140) + 1} == 1 by {{ rfl }}\n"
)
# Exact line 17 copy of next_pow2_acc with a single extra comment line (wrong SHA-256)
sp2 = os.path.join(td, "spoof2", "lemmyi")
os.makedirs(sp2, exist_ok=True)
lines = ["; spoof\n"] * 12 + [
    "def next_pow2_acc(target : Nat, acc : Nat) → Nat\n",
    "  decreases (if target > acc then target - acc else 0)\n",
    "{\n",
    "  if acc ≥ target then acc\n",
    "  else next_pow2_acc(target, acc * 2)\n",
    "}\n",
]
open(os.path.join(sp2, "layout.demand"), "w").writelines(lines)
PY

for _d in 24 32 300; do
  expect_reject "n17_zero_eq_one_${_d}_V" "--check-demands --verify-evidence" "" < "$TMPDIR/n17_zero_eq_one_${_d}.lemmy"
  expect_reject "n17_zero_eq_one_${_d}_F" "--check-demands" "" < "$TMPDIR/n17_zero_eq_one_${_d}.lemmy"
  expect_reject "n18_all_nats_eq_${_d}_V" "--check-demands --verify-evidence" "" < "$TMPDIR/n18_all_nats_eq_${_d}.lemmy"
  expect_reject "n18_all_nats_eq_${_d}_F" "--check-demands" "" < "$TMPDIR/n18_all_nats_eq_${_d}.lemmy"
done
expect_reject "n19_opaque_key_collide_V" "--check-demands --verify-evidence" "" < "$TMPDIR/n19_opaque_key_collide.lemmy"
expect_reject "n19_opaque_key_collide_F" "--check-demands" "" < "$TMPDIR/n19_opaque_key_collide.lemmy"
expect_reject "n20_bigint_2p140_V" "--check-demands --verify-evidence" "" < "$TMPDIR/n20_bigint_2p140.lemmy"
expect_reject "n20_bigint_2p140_F" "--check-demands" "" < "$TMPDIR/n20_bigint_2p140.lemmy"
expect_reject "n21_nonpos_type" "--check-demands" "E_NON_POSITIVE" <<'EOF'
type BadRec { f : BadRec → False }
EOF
set +e
_sp2_out="$("$LEMMYC" --check-demands "$TMPDIR/spoof2/lemmyi/layout.demand" 2>&1)"
_sp2_rc=$?
set -e
if [ "$_sp2_rc" -eq 0 ]; then
  fail_msg "n22_spoof2_layout_sha unexpectedly accepted: $_sp2_out"
else
  pass_msg
fi

# Additional Round-2 regressions: prv_subst_term depth-20 capture, ctx_lookup depth-20, prop depth-32/600 (unlimited stack)
python3 - "$TMPDIR" <<'PY'
import sys, os
td = sys.argv[1]
def nest_add0(a, d):
    for _ in range(d): a = f"({a} + 0)"
    return a
def nest_unk(a, d):
    for _ in range(d): a = f"unk({a})"
    return a
def nest_and(a, d):
    for _ in range(d): a = f"(True ∧ {a})"
    return a
def nest_not(a, d):
    for _ in range(d): a = f"(¬{a})"
    return a
open(os.path.join(td, "n23_subst_capture.lemmy"), "w").write(
    f"def f_deep(x : Nat) → Nat {{ {nest_add0('x', 20)} }}\n"
    f"theorem bad(x : Nat) : f_deep(0) == {nest_add0('x', 20)} by {{ simp [f_deep] }}\n"
)
open(os.path.join(td, "n24_ctx_lookup_d20.lemmy"), "w").write(
    "demand def unk(x : Nat) → Nat\n"
    f"theorem bad(h : {nest_unk('0', 20)} == 0) : {nest_unk('1', 20)} == 0 by {{ auto }}\n"
)
open(os.path.join(td, "n25_prop_d32.lemmy"), "w").write(
    f"theorem bad() : {nest_and('True', 32)} → False by {{ intro h\n exact h }}\n"
)
open(os.path.join(td, "n26_not_d32.lemmy"), "w").write(
    f"theorem bad() : {nest_not('True', 32)} → False by {{ intro h\n exact h }}\n"
)
open(os.path.join(td, "n27_d600_val.lemmy"), "w").write(
    f"theorem bad() : {nest_add0('0', 600)} == {nest_add0('1', 600)} by {{ rfl }}\n"
)
open(os.path.join(td, "n28_d600_prop.lemmy"), "w").write(
    f"theorem bad() : {nest_and('True', 600)} → False by {{ intro h\n exact h }}\n"
)
open(os.path.join(td, "n29_d520_ctx.lemmy"), "w").write(
    "demand def unk(x : Nat) → Nat\n"
    f"theorem bad(h : {nest_unk('0', 520)} == 0) : {nest_unk('1', 520)} == 0 by {{ auto }}\n"
)
PY
for _nm in n23_subst_capture n24_ctx_lookup_d20 n25_prop_d32 n26_not_d32; do
  expect_reject "${_nm}_V" "--check-demands --verify-evidence" "" < "$TMPDIR/${_nm}.lemmy"
  expect_reject "${_nm}_F" "--check-demands" "" < "$TMPDIR/${_nm}.lemmy"
done
# Depth > 512 hits fuel == 0 directly (run with enlarged stack so parser completes and prover fails closed with E_PROVE_CIC_ELAB)
for _pair in "n27_d600_val:elab_val_depth_limit" "n28_d600_prop:elab_prop_depth_limit" "n29_d520_ctx:elab_term_key_depth_limit"; do
  _nm="${_pair%%:*}"
  _want="${_pair#*:}"
  set +e
  _out_v="$(ulimit -s unlimited 2>/dev/null; "$LEMMYC" --check-demands --verify-evidence "$TMPDIR/${_nm}.lemmy" 2>&1)"
  _rc_v=$?
  _out_f="$(ulimit -s unlimited 2>/dev/null; "$LEMMYC" --check-demands "$TMPDIR/${_nm}.lemmy" 2>&1)"
  _rc_f=$?
  set -e
  if [ "$_rc_v" -eq 0 ] || ! printf '%s\n' "$_out_v" | grep -q "$_want"; then
    fail_msg "${_nm}_V expected $_want reject (rc=$_rc_v): $_out_v"
  else
    pass_msg
  fi
  if [ "$_rc_f" -eq 0 ]; then
    fail_msg "${_nm}_F unexpectedly accepted: $_out_f"
  else
    pass_msg
  fi
done

expect_reject "n30_match_rw_shadow_src_V" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad(o : Option[Nat], x : Nat, h : x == 0) : (match o { none ⇒ 0, some(x) ⇒ x }) == 0 by {
  rw [h]
  auto
}
EOF
expect_reject "n30_match_rw_shadow_src_F" "--check-demands" "" <<'EOF'
theorem bad(o : Option[Nat], x : Nat, h : x == 0) : (match o { none ⇒ 0, some(x) ⇒ x }) == 0 by {
  rw [h]
  auto
}
EOF
expect_reject "n31_match_rw_shadow_dst_V" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad(o : Option[Nat], x : Nat, y : Nat, h : y == x) : (match o { none ⇒ 0, some(x) ⇒ y }) == (match o { none ⇒ 0, some(x) ⇒ x }) by {
  rw [h]
  rfl
}
EOF
expect_reject "n31_match_rw_shadow_dst_F" "--check-demands" "" <<'EOF'
theorem bad(o : Option[Nat], x : Nat, y : Nat, h : y == x) : (match o { none ⇒ 0, some(x) ⇒ y }) == (match o { none ⇒ 0, some(x) ⇒ x }) by {
  rw [h]
  rfl
}
EOF

# Sibling `needs 🎲` anonymous `demand` must NOT taint unrelated `needs proved` `demand` CIC emission/verification
cat > "$TMPDIR/n32_dp_no_fuzz_taint.lemmy" <<'EOF'
demand (x == x) ∀ (x : Nat) needs 🎲(samples := 4, seed := 1)
demand (x + 0 == x) ∀ (x : Nat) needs proved
EOF
set +e
_n32_out="$("$LEMMYC" --check-demands --verify-evidence "$TMPDIR/n32_dp_no_fuzz_taint.lemmy" 2>&1)"
_n32_rc=$?
set -e
if [ "$_n32_rc" -ne 0 ] || ! printf '%s\n' "$_n32_out" | grep -q "evidence verified: 2 artifacts ok" || ! printf '%s\n' "$_n32_out" | grep -q "total=2 proved=1 fuzzed=1 checked=0 sorry=0 artifacts=2"; then
  fail_msg "n32_dp_no_fuzz_taint expected 2/2 artifacts (rc=$_n32_rc): $_n32_out"
else
  pass_msg
fi

# Conversely, a `demand` backed by a `sorry`-tainted theorem stays ungrounded (no fake CIC blob), while an unrelated proved `demand` still emits CIC
cat > "$TMPDIR/n33_dp_sorry_dep.lemmy" <<'EOF'
theorem t_s() : 0 == 1 by sorry("assumed")
theorem t_d() : 0 == 1 by { apply_spec t_s }
demand (0 == 1) needs proved
demand (0 == 0) needs proved
EOF
set +e
_n33_out="$("$LEMMYC" --check-demands --verify-evidence "$TMPDIR/n33_dp_sorry_dep.lemmy" 2>&1)"
_n33_rc=$?
set -e
if [ "$_n33_rc" -ne 0 ] || ! printf '%s\n' "$_n33_out" | grep -q "evidence verified: 1 artifacts ok" || ! printf '%s\n' "$_n33_out" | grep -q "total=4 proved=3 fuzzed=0 checked=0 sorry=1 artifacts=1"; then
  fail_msg "n33_dp_sorry_dep expected 1 artifact (rc=$_n33_rc): $_n33_out"
else
  pass_msg
fi

# A `⚠️` obligation on `fn @f` must NOT skip CIC verification of a sibling `Proved` obligation on `@f`
cat > "$TMPDIR/n34_fn_warn_sibling_proved.lemmy" <<'EOF'
fn @f(%a : i32, %b : i32) → ret(%r : i32) / {} {
entry:
  %q = udiv i32 %a, %b ⚠️
  %r = udiv i32 %q, 2
  ret(%r)
}
EOF
set +e
_n34_out="$("$LEMMYC" --check-demands --verify-evidence "$TMPDIR/n34_fn_warn_sibling_proved.lemmy" 2>&1)"
_n34_rc=$?
set -e
if [ "$_n34_rc" -ne 0 ] || ! printf '%s\n' "$_n34_out" | grep -q "evidence verified: 1 artifacts ok" || ! printf '%s\n' "$_n34_out" | grep -q "total=1 proved=1 fuzzed=0 checked=0 sorry=0 artifacts=1"; then
  fail_msg "n34_fn_warn_sibling_proved expected 1 verified CIC artifact (rc=$_n34_rc): $_n34_out"
else
  pass_msg
fi

# And `fn @f` with `⚠️` MUST remain ungrounded for `meets proved` / `meets safe`
expect_reject "n35_fn_warn_meets_proved" "--check-demands --verify-evidence" "E_GATE_NOT_PROVED" <<'EOF'
demand fn @f(%a : i32, %b : i32) → ret(%r : i32) / {}
  meets proved
fn @f(%a : i32, %b : i32) → ret(%r : i32) / {} {
entry:
  %q = udiv i32 %a, %b ⚠️
  %r = udiv i32 %q, 2
  ret(%r)
}
EOF

# `sorry`-tainted theorem chain still emits 0 CIC artifacts (mirrors frontend.sh:538)
cat > "$TMPDIR/n36_sorry_chain.lemmy" <<'EOF'
theorem bad_ax() : 1 == 2 by sorry("assumed")
theorem derived() : 1 == 2 by { apply_spec bad_ax }
theorem derived2() : 1 == 2 by { exact derived }
EOF
set +e
_n36_out="$("$LEMMYC" --check-demands --verify-evidence "$TMPDIR/n36_sorry_chain.lemmy" 2>&1)"
_n36_rc=$?
set -e
if [ "$_n36_rc" -ne 0 ] || ! printf '%s\n' "$_n36_out" | grep -q "evidence verified: 0 artifacts ok" || ! printf '%s\n' "$_n36_out" | grep -q "total=3 proved=2 fuzzed=0 checked=0 sorry=1 artifacts=0"; then
  fail_msg "n36_sorry_chain expected 0 artifacts (rc=$_n36_rc): $_n36_out"
else
  pass_msg
fi

# #549: Int.natAbs soundness (must NOT collapse to Int.toNat on negative Int) + large-enum (36-ctor) rec unfolding
cat > "$TMPDIR/n37_natabs_pos.lemmy" <<'EOF'
theorem natabs_neg5() : Int.natAbs(-5) == 5 by { rfl }
theorem natabs_sub5() : Int.natAbs(0 - 5) == 5 by { rfl }
theorem natabs_pos5() : Int.natAbs(Int.ofNat(5)) == 5 by { rfl }
theorem natabs_ofnat(n : Nat) : Int.natAbs(Int.ofNat(n)) == n by { rfl }
theorem tonat_neg5() : Int.toNat(-5) == 0 by { rfl }
theorem tonat_ofnat(n : Nat) : Int.toNat(Int.ofNat(n)) == n by { rfl }
EOF
set +e
_n37_out="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$TMPDIR/n37_natabs_pos.lemmy" 2>&1)"
_n37_rc=$?
set -e
if [ "$_n37_rc" -ne 0 ] || ! printf '%s\n' "$_n37_out" | grep -q "evidence verified: 6 artifacts ok"; then
  fail_msg "n37_natabs_pos failed (rc=$_n37_rc): $_n37_out"
else
  pass_msg
fi
expect_reject "n38_natabs_neg5_zero_V" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad() : Int.natAbs(-5) == 0 by { rfl }
EOF
expect_reject "n38_natabs_neg5_zero_F" "--check-demands" "" <<'EOF'
theorem bad() : Int.natAbs(-5) == 0 by { rfl }
EOF
expect_reject "n39_natabs_sub5_zero_V" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad() : Int.natAbs(0 - 5) == 0 by { rfl }
EOF
expect_reject "n39_natabs_sub5_zero_F" "--check-demands" "" <<'EOF'
theorem bad() : Int.natAbs(0 - 5) == 0 by { rfl }
EOF
expect_reject "n40_tonat_neg5_five_V" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad() : Int.toNat(-5) == 5 by { rfl }
EOF
expect_reject "n40_tonat_neg5_five_F" "--check-demands" "" <<'EOF'
theorem bad() : Int.toNat(-5) == 5 by { rfl }
EOF

python3 - "$TMPDIR/n41_big_enum.lemmy" <<'PY'
import sys
n = 36
vs = ", ".join(f"V{i}" for i in range(n))
arms = ", ".join(f"Big.V{i} ⇒ {i}" for i in range(n))
open(sys.argv[1], "w").write(
    f"enum Big {{ {vs} }}\n"
    f"def tag(b : Big) → Nat {{ match b {{ {arms} }} }}\n"
    "theorem t0() : tag(Big.V0) == 0 by { simp [tag] }\n"
    "theorem t35() : tag(Big.V35) == 35 by { simp [tag] }\n"
)
PY
set +e
_n41_out="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$TMPDIR/n41_big_enum.lemmy" 2>&1)"
_n41_rc=$?
set -e
if [ "$_n41_rc" -ne 0 ] || ! printf '%s\n' "$_n41_out" | grep -q "evidence verified: 2 artifacts ok"; then
  fail_msg "n41_big_enum failed (rc=$_n41_rc): $_n41_out"
else
  pass_msg
fi

# Nested inductives: self-nested enum (Rose), mutual enum/record group through containers (CT/FT),
# and the shipped `lemmyc/ir.lemmy` CoreType/FieldType/Val/FnDecl/IrModule types.
cat > "$TMPDIR/n42_nested_rose.lemmy" <<'EOF'
enum Rose {
  Leaf(v : Nat)
  Node(kids : List[Rose])
}
def rose_is_leaf(r : Rose) → Bool {
  match r {
    Rose.Leaf(_) ⇒ true
    Rose.Node(_) ⇒ false
  }
}
theorem rose_leaf_t(n : Nat) : rose_is_leaf(Rose.Leaf(n)) == true by { simp [rose_is_leaf] }
theorem rose_node_f(ks : List[Rose]) : rose_is_leaf(Rose.Node(ks)) == false by { simp [rose_is_leaf] }
theorem rose_refl(r : Rose) : r == r by { rfl }
EOF
cat > "$TMPDIR/n43_nested_group.lemmy" <<'EOF'
enum CT {
  I32
  Fn(params : List[CT])
  St(fields : List[FT])
}
type FT {
  ty : CT
  al : Nat
}
def ct_is_i32(t : CT) → Bool {
  match t {
    CT.I32 ⇒ true
    _ ⇒ false
  }
}
theorem ct_refl(t : CT) : t == t by { rfl }
theorem ct_i32() : ct_is_i32(CT.I32) == true by { simp [ct_is_i32] }
theorem ct_fn(ps : List[CT]) : ct_is_i32(CT.Fn(ps)) == false by { simp [ct_is_i32] }
theorem ft_ty(t : CT, a : Nat) : (FT { ty := t, al := a }).ty == t by { rfl }
EOF
cat > "$TMPDIR/n44_nested_ir.lemmy" <<EOF
include "$ROOT/lemmyc/ir.lemmy"
include "$ROOT/lemmyc/opt.lemmy"
theorem e2e_ct_refl(t : CoreType) : t == t by { rfl }
theorem e2e_val_refl(v : Val) : v == v by { rfl }
theorem e2e_is_int_i32(w : Nat) : ir_is_int_scalar(w, CoreType.I32) == true by { simp [ir_is_int_scalar] }
theorem e2e_struct_not_int(w : Nat, fs : List[FieldType]) : ir_is_int_scalar(w, CoreType.Struct(fs)) == false by { simp [ir_is_int_scalar] }
theorem e2e_fnptr_bits(w : Nat, c : Bool, ps : List[CoreType], rs : List[CoreType]) : ir_scalar_bit_width(w, CoreType.FnPtr(c, ps, rs)) == some(w) by { simp [ir_scalar_bit_width] }
theorem e2e_field_ty(t : CoreType, a : Nat) : (FieldType { ty := t, align_override := a }).ty == t by { rfl }
theorem e2e_fndecl_refl(f : FnDecl) : f == f by { rfl }
theorem e2e_fndecl_results(f : FnDecl) : f.results == f.results by { rfl }
theorem e2e_module_refl(m : IrModule) : m == m by { rfl }
theorem e2e_o0_plan(m : IrModule) : opt_plan_for_level(OptLevel.O0) == OptPlan.Identity by { simp [opt_plan_for_level, opt_schedule_ids] }
EOF
for _pair in "n42_nested_rose:3" "n43_nested_group:4" "n44_nested_ir:16"; do
  _nm="${_pair%%:*}"
  _cnt="${_pair#*:}"
  set +e
  _out="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$TMPDIR/${_nm}.lemmy" 2>&1)"
  _rc=$?
  set -e
  if [ "$_rc" -ne 0 ] || ! printf '%s\n' "$_out" | grep -q "evidence verified: ${_cnt} artifacts ok"; then
    fail_msg "${_nm} expected ${_cnt} verified artifacts (rc=$_rc): $_out"
  else
    pass_msg
  fi
done
expect_reject "n45_nested_nonpos" "--check-demands --verify-evidence" "E_NON_POSITIVE" <<'EOF'
enum Bad {
  Leaf
  Node(kids : List[Bad → Bool])
}
theorem bad_refl(r : Bad) : r == r by { rfl }
EOF
for _vf in V F; do
  if [ "$_vf" = "V" ]; then _mode="--check-demands --verify-evidence"; else _mode="--check-demands"; fi
  expect_reject "n46_nested_false_match_${_vf}" "$_mode" "" <<'EOF'
enum CT {
  I32
  Fn(params : List[CT])
  St(fields : List[FT])
}
type FT {
  ty : CT
  al : Nat
}
def ct_is_i32(t : CT) → Bool {
  match t {
    CT.I32 ⇒ true
    _ ⇒ false
  }
}
theorem bad(ps : List[CT]) : ct_is_i32(CT.Fn(ps)) == true by { simp [ct_is_i32] }
EOF
  expect_reject "n47_nested_false_proj_${_vf}" "$_mode" "" <<'EOF'
enum CT {
  I32
  St(fields : List[FT])
}
type FT {
  ty : CT
  al : Nat
}
theorem bad(t : CT) : (FT { ty := t, al := 1 }).al == 0 by { rfl }
EOF
done

# n48: match semantics agree with lowering exactly. Bare `zero`/`Nat.zero` match
# only 0; nested literal/ctor sub-patterns are honoured with fall-through to
# later arms; unqualified unique variant names are constructors; literal arms
# after a catch-all are unreachable; substitution never captures.
cat > "$TMPDIR/n48_defs.inc" <<'EOF'
enum In {
  X
  Y
}
enum E {
  A
  B(n : Nat)
}
enum F {
  FA
  FB(c : Option[Nat])
  FC(i : In)
}
def ps_zero(n : Nat) → Nat { match n { zero ⇒ 1
    _ ⇒ 2 } }
def ps_two(n : Nat) → Nat { match n { Nat.zero ⇒ 7
    succ(0) ⇒ 8
    succ(succ(k)) ⇒ k + 20 } }
def has_c(e : F) → Bool { match e {
    F.FB(some(_)) ⇒ true
    _ ⇒ false } }
def is_b0(e : E) → Bool { match e {
    E.B(0) ⇒ true
    _ ⇒ false } }
def is_bx(e : F) → Bool { match e {
    F.FC(In.X) ⇒ true
    _ ⇒ false } }
def fst_is0(p : (Nat × Nat)) → Bool { match p {
    (0, _) ⇒ true
    _ ⇒ false } }
def head_is0(xs : List[Nat]) → Bool { match xs {
    0 :: _ ⇒ true
    _ ⇒ false } }
def ok0(r : Result[Nat, Nat]) → Bool { match r {
    Ok(0) ⇒ true
    _ ⇒ false } }
def cls(e : E) → Nat { match e {
    E.B(0) ⇒ 10
    E.B(_) ⇒ 20
    E.A ⇒ 30 } }
def is_x(i : In) → Bool { match i {
    X ⇒ true
    _ ⇒ false } }
def g14(n : Nat) → Nat { match n {
    0 ⇒ 5
    m ⇒ m + 100
    succ(k) ⇒ 7 } }
def g15(n : Nat) → Nat { match n {
    0 ⇒ 0
    1 ⇒ 10
    succ(k) ⇒ 20 } }
def g16(xs : List[Nat]) → Nat { match xs {
    [a, b] ⇒ a + b
    _ :: (5 :: _) ⇒ 99
    _ ⇒ 1 } }
def g17(p : (Nat × Nat × Nat)) → Nat { match p {
    (1, b, c) ⇒ b
    (_, 2, c) ⇒ c
    (a, b, c) ⇒ a + b + c } }
def g18(o : Option[Option[Nat]]) → Nat { match o {
    some(some(3)) ⇒ 1
    some(none) ⇒ 2
    some(some(k)) ⇒ k
    none ⇒ 4 } }
def h_opt(x : Option[Nat]) → Nat { match x { none ⇒ 1
    _ ⇒ 2 } }
def h_succ(n : Nat) → Nat { match n { succ(k) ⇒ 1
    _ ⇒ 2 } }
def cap_let(a : Nat, b : Nat) → Nat {
  let y = 3
  a + y
}
def cap_arm(p : Option[Nat]) → Nat {
  match p {
    some(x) ⇒ {
      let y = 3
      x + y
    }
    none ⇒ 0
  }
}
def cap_fun(a : Nat) → Nat {
  let g = fun (y : Nat) ⇒ a + y
  g(3)
}
def int_p1(x : Int) → Nat { match x + 1 { 0 ⇒ 1
    _ ⇒ 2 } }
EOF
_n48_case() {
  # _n48_case <name> <params> <claim> <tactic>
  { cat "$TMPDIR/n48_defs.inc"; printf 'theorem t(%s) : %s by { %s }\n' "$2" "$3" "$4"; } > "$TMPDIR/n48_$1.lemmy"
}
for _c in \
  "zero0|ps_zero(0) == 2|decide" \
  "succ_lit|ps_two(5) == 8|decide" \
  "zero0_simp|ps_zero(0) == 2|simp [ps_zero]" \
  "succ_lit_simp|ps_two(5) == 8|simp [ps_two]" \
  "opt_sub|has_c(F.FB(none)) == true|simp [has_c]" \
  "ctor_lit|is_b0(E.B(5)) == true|simp [is_b0]" \
  "ctor_ctor|is_bx(F.FC(In.Y)) == true|simp [is_bx]" \
  "tuple_lit|fst_is0((5, 1)) == true|simp [fst_is0]" \
  "cons_lit|head_is0([5]) == true|simp [head_is0]" \
  "ok_lit|ok0(Ok(7)) == true|simp [ok0]" \
  "later_arm|cls(E.B(3)) == 10|simp [cls]" \
  "unqual|is_x(In.Y) == true|simp [is_x]" \
  "binder_before_succ|g14(3) == 7|decide" \
  "lit_with_succ|g15(1) == 20|decide" \
  "list_nested|g16([1, 5, 6]) == 1|decide" \
  "tuple3|g17((1, 2, 3)) == 3|decide" \
  "opt_opt|g18(some(some(3))) == 3|decide"; do
  _nm="${_c%%|*}"; _rest="${_c#*|}"; _cl="${_rest%%|*}"; _tac="${_rest#*|}"
  _n48_case "$_nm" "" "$_cl" "$_tac"
  expect_reject "n48_${_nm}_V" "--check-demands --verify-evidence" "" < "$TMPDIR/n48_$_nm.lemmy"
  expect_reject "n48_${_nm}_F" "--check-demands" "" < "$TMPDIR/n48_$_nm.lemmy"
done
for _c in \
  "sym_opt|x : Option[Nat]|h_opt(x) == 2|simp [h_opt]" \
  "sym_succ|n : Nat|h_succ(n) == 2|simp [h_succ]" \
  "cap_let|y : Nat|cap_let(y, 0) == 6|simp [cap_let]" \
  "cap_arm|y : Nat|cap_arm(some(y)) == 6|simp [cap_arm]" \
  "cap_fun|y : Nat|cap_fun(y) == 6|simp [cap_fun]" \
  "int_p1|x : Int|int_p1(x) == 2|simp [int_p1]"; do
  _nm="${_c%%|*}"; _rest="${_c#*|}"; _ps="${_rest%%|*}"; _rest="${_rest#*|}"; _cl="${_rest%%|*}"; _tac="${_rest#*|}"
  _n48_case "$_nm" "$_ps" "$_cl" "$_tac"
  expect_reject "n48_${_nm}_V" "--check-demands --verify-evidence" "" < "$TMPDIR/n48_$_nm.lemmy"
  expect_reject "n48_${_nm}_F" "--check-demands" "" < "$TMPDIR/n48_$_nm.lemmy"
done
# Ambiguous bare variant name across two enums must fail closed (never act as a binder).
cat > "$TMPDIR/n48_amb_q.lemmy" <<'EOF'
enum Amb1 {
  Q
  R
}
enum Amb2 {
  Q
  S
}
def amb_q(a : Amb1) → Bool { match a { Q ⇒ true
    _ ⇒ false } }
theorem t() : amb_q(Amb1.R) == true by { simp [amb_q] }
EOF
expect_reject "n48_amb_q_V" "--check-demands --verify-evidence" "" < "$TMPDIR/n48_amb_q.lemmy"
expect_reject "n48_amb_q_F" "--check-demands" "" < "$TMPDIR/n48_amb_q.lemmy"
# The true values are kernel-verified.
{
  cat "$TMPDIR/n48_defs.inc"
  _i=0
  for _cl in "ps_zero(0) == 1" "ps_zero(3) == 2" "ps_two(5) == 23" "ps_two(1) == 8" "ps_two(0) == 7" \
             "g14(3) == 103" "g15(1) == 10" "g15(4) == 20" "g16([1, 5, 6]) == 99" "g16([1, 5]) == 6" \
             "g17((1, 2, 3)) == 2" "g17((4, 2, 3)) == 3" "g17((4, 5, 3)) == 12" \
             "g18(some(some(3))) == 1" "g18(some(some(8))) == 8" "g18(some(none)) == 2" "g18(none) == 4"; do
    printf 'theorem ok_d%s() : %s by { decide }\n' "$_i" "$_cl"
    _i=$((_i + 1))
  done
  for _pr in "has_c(F.FB(none)) == false|has_c" "has_c(F.FB(some(3))) == true|has_c" \
             "is_b0(E.B(5)) == false|is_b0" "is_b0(E.B(0)) == true|is_b0" "is_bx(F.FC(In.Y)) == false|is_bx" \
             "is_x(In.Y) == false|is_x" "is_x(In.X) == true|is_x" "fst_is0((5, 1)) == false|fst_is0" \
             "head_is0([5]) == false|head_is0" "head_is0([0, 2]) == true|head_is0" "ok0(Ok(7)) == false|ok0" \
             "ok0(Ok(0)) == true|ok0" "cls(E.B(3)) == 20|cls" "cls(E.B(0)) == 10|cls"; do
    printf 'theorem ok_s%s() : %s by { simp [%s] }\n' "$_i" "${_pr%%|*}" "${_pr#*|}"
    _i=$((_i + 1))
  done
  printf 'theorem ok_cap1(y : Nat) : cap_let(y, 0) == y + 3 by { simp [cap_let] }\n'
  printf 'theorem ok_cap2(y : Nat) : cap_arm(some(y)) == y + 3 by { simp [cap_arm] }\n'
  printf 'theorem ok_cap3(y : Nat) : cap_fun(y) == y + 3 by { simp [cap_fun] }\n'
} > "$TMPDIR/n48_pos.lemmy"
expect_cic_ok "n48_match_semantics_pos" 34 < "$TMPDIR/n48_pos.lemmy"

expect_cic_ok "p_fast_nat_literals" 10 <<'EOF'
def big_add(a : Nat, b : Nat) → Nat { a + b }
def big_sub(a : Nat, b : Nat) → Nat { a - b }
def big_mul(a : Nat, b : Nat) → Nat { a * b }
def big_div(a : Nat, b : Nat) → Nat { a / b }
def big_mod(a : Nat, b : Nat) → Nat { a mod b }
def big_le(a : Nat, b : Nat) → Bool { a ≤ b }
theorem t_le4096 : 4096 ≤ 4112 by { decide }
theorem t_lt4096 : 4096 < 4112 by { decide }
theorem t_add : big_add(100000000000000000000, 200000000000000000000) == 300000000000000000000 by { rfl }
theorem t_sub : big_sub(100000000000000000000, 123456789) == 99999999999876543211 by { rfl }
theorem t_mul : big_mul(12345678901234567890, 98765432109876543210) == 1219326311370217952237463801111263526900 by { rfl }
theorem t_div : big_div(1000000000000000000000000000007, 97) == 10309278350515463917525773195 by { rfl }
theorem t_mod : big_mod(1000000000000000000000000000007, 97) == 92 by { rfl }
theorem t_le  : big_le(100000000000000000000, 100000000000000000001) == true by { rfl }
theorem t_le_nat : big_add(4000, 96) ≤ big_add(4000, 112) by { decide }
theorem t_le_nat_big : big_add(1000000000, 4096) ≤ big_add(1000000000, 4112) by { decide }
EOF

expect_reject "n49_fast_nat_false_sum" "--check-demands --verify-evidence" "" <<'EOF'
def big_add(a : Nat, b : Nat) → Nat { a + b }
theorem bad : big_add(100000000000000000000, 200000000000000000000) == 300000000000000000001 by { rfl }
EOF

expect_reject "n50_fast_nat_false_le" "--check-demands --verify-evidence" "" <<'EOF'
theorem bad : 4113 ≤ 4112 by { decide }
EOF

expect_cic_ok "p_nested_recursors_and_list_hofs" 15 <<'EOF'
enum Rose {
  Leaf(v : Nat)
  Node(kids : List[Rose])
}
def rose_sum(r : Rose) → Nat {
  match r {
    Rose.Leaf(v) ⇒ v
    Rose.Node(ks) ⇒ ks.foldl(fun (acc : Nat, k : Rose) ⇒ acc + rose_sum(k), 0)
  }
}
def rose_inc(d : Nat, r : Rose) → Rose {
  match r {
    Rose.Leaf(v) ⇒ Rose.Leaf(v + d)
    Rose.Node(ks) ⇒ Rose.Node(ks.map(fun (k : Rose) ⇒ rose_inc(d, k)))
  }
}
def rose_all_pos(r : Rose) → Bool {
  match r {
    Rose.Leaf(v) ⇒ v > 0
    Rose.Node(ks) ⇒ ks.all(fun (k : Rose) ⇒ rose_all_pos(k))
  }
}
def rose_any_zero(r : Rose) → Bool {
  match r {
    Rose.Leaf(v) ⇒ v == 0
    Rose.Node(ks) ⇒ ks.any(fun (k : Rose) ⇒ rose_any_zero(k))
  }
}
enum CT {
  I32
  I64
  IPtr
  FnPtr(is_c : Bool, ps : List[CT], rs : List[CT])
  Vec(k : Nat, e : CT)
  Struct(fs : List[FT])
}
type FT {
  ty : CT
  al : Option[Nat]
}
def ct_rank_fields(fs : List[FT]) → Nat {
  match fs {
    [] ⇒ 0
    f :: rest ⇒ 1 + ct_rank(f.ty) + ct_rank_fields(rest)
  }
}
def ct_rank_list(ts : List[CT]) → Nat {
  match ts {
    [] ⇒ 0
    t :: rest ⇒ 1 + ct_rank(t) + ct_rank_list(rest)
  }
}
def ct_rank(t : CT) → Nat {
  match t {
    CT.FnPtr(_, ps, rs) ⇒ 1 + ct_rank_list(ps) + ct_rank_list(rs)
    CT.Vec(_, e) ⇒ 1 + ct_rank(e)
    CT.Struct(fs) ⇒ 1 + ct_rank_fields(fs)
    _ ⇒ 1
  }
}
def ct_resolve(w : Nat, t : CT) → CT {
  match t {
    CT.IPtr ⇒ if w == 64 then CT.I64 else CT.I32
    CT.FnPtr(c, ps, rs) ⇒ CT.FnPtr(c, ps.map(fun (x : CT) ⇒ ct_resolve(w, x)), rs.map(fun (x : CT) ⇒ ct_resolve(w, x)))
    CT.Vec(k, e) ⇒ CT.Vec(k, ct_resolve(w, e))
    CT.Struct(fs) ⇒ CT.Struct(fs.map(fun (f : FT) ⇒ FT { ty := ct_resolve(w, f.ty), al := f.al }))
    other ⇒ other
  }
}
theorem t_rose_sum : rose_sum(Rose.Node([Rose.Leaf(10), Rose.Node([Rose.Leaf(20), Rose.Leaf(12)])])) == 42 by { rfl }
theorem t_rose_inc : rose_inc(1, Rose.Node([Rose.Leaf(2), Rose.Node([Rose.Leaf(3)])])) == Rose.Node([Rose.Leaf(3), Rose.Node([Rose.Leaf(4)])]) by { rfl }
theorem t_rose_pos_t : rose_all_pos(Rose.Node([Rose.Leaf(1), Rose.Node([Rose.Leaf(2)])])) == true by { rfl }
theorem t_rose_pos_f : rose_all_pos(Rose.Node([Rose.Leaf(1), Rose.Node([Rose.Leaf(0)])])) == false by { rfl }
theorem t_rose_any_z : rose_any_zero(Rose.Node([Rose.Leaf(1), Rose.Node([Rose.Leaf(0)])])) == true by { rfl }
theorem t_rank_vec(e : CT) : ct_rank(CT.Vec(4, e)) == 1 + ct_rank(e) by { rfl }
theorem t_rank_fnptr(c : Bool, ps : List[CT], rs : List[CT]) : ct_rank(CT.FnPtr(c, ps, rs)) == 1 + ct_rank_list(ps) + ct_rank_list(rs) by { rfl }
theorem t_rank_struct(fs : List[FT]) : ct_rank(CT.Struct(fs)) == 1 + ct_rank_fields(fs) by { rfl }
theorem t_rank_list_cons(t : CT, rest : List[CT]) : ct_rank_list(t :: rest) == 1 + ct_rank(t) + ct_rank_list(rest) by { rfl }
theorem t_rank_fields_cons(t : CT, al : Option[Nat], rest : List[FT]) : ct_rank_fields(FT { ty := t, al := al } :: rest) == 1 + ct_rank(t) + ct_rank_fields(rest) by { rfl }
theorem t_rank_concrete : ct_rank(CT.Struct([FT { ty := CT.FnPtr(true, [CT.I32], []), al := none }])) == 5 by { rfl }
theorem t_res_iptr64 : ct_resolve(64, CT.IPtr) == CT.I64 by { rfl }
theorem t_res_i32(w : Nat) : ct_resolve(w, CT.I32) == CT.I32 by { rfl }
theorem t_res_fnptr : ct_resolve(64, CT.FnPtr(true, [CT.IPtr, CT.I32], [CT.IPtr])) == CT.FnPtr(true, [CT.I64, CT.I32], [CT.I64]) by { rfl }
theorem t_res_struct : ct_resolve(64, CT.Struct([FT { ty := CT.IPtr, al := some(8) }, FT { ty := CT.I32, al := none }])) == CT.Struct([FT { ty := CT.I64, al := some(8) }, FT { ty := CT.I32, al := none }]) by { rfl }
EOF

for _vf in V F; do
  if [ "$_vf" = "V" ]; then _mode="--check-demands --verify-evidence"; else _mode="--check-demands"; fi
  expect_reject "n51_nested_rec_false_rank_${_vf}" "$_mode" "" <<'EOF'
enum CT {
  I32
  Struct(fs : List[FT])
}
type FT {
  ty : CT
  al : Option[Nat]
}
def ct_rank_fields(fs : List[FT]) → Nat {
  match fs {
    [] ⇒ 0
    f :: rest ⇒ 1 + ct_rank(f.ty) + ct_rank_fields(rest)
  }
}
def ct_rank(t : CT) → Nat {
  match t {
    CT.Struct(fs) ⇒ 1 + ct_rank_fields(fs)
    _ ⇒ 1
  }
}
theorem bad : ct_rank(CT.Struct([FT { ty := CT.I32, al := none }])) == 4 by { rfl }
EOF
  expect_reject "n52_nested_rec_false_resolve_${_vf}" "$_mode" "" <<'EOF'
enum CT {
  I32
  I64
  IPtr
  Struct(fs : List[FT])
}
type FT {
  ty : CT
  al : Option[Nat]
}
def ct_resolve(w : Nat, t : CT) → CT {
  match t {
    CT.IPtr ⇒ if w == 64 then CT.I64 else CT.I32
    CT.Struct(fs) ⇒ CT.Struct(fs.map(fun (f : FT) ⇒ FT { ty := ct_resolve(w, f.ty), al := f.al }))
    other ⇒ other
  }
}
theorem bad : ct_resolve(64, CT.Struct([FT { ty := CT.IPtr, al := none }])) == CT.Struct([FT { ty := CT.I32, al := none }]) by { rfl }
EOF
done

expect_cic_ok "p_foldl_order_scoping_and_direct_sat" 7 <<'EOF'
def list_sum(xs : List[Nat]) → Nat {
  xs.foldl(fun (acc : Nat, x : Nat) ⇒ acc + x, 0)
}
def list_sub(xs : List[Nat]) → Nat {
  xs.foldl(fun (acc : Nat, x : Nat) ⇒ acc - x, 20)
}
enum E {
  Leaf(v : Nat)
  Node(cs : List[E])
}
def param_shadow(r : E, x : Nat) → Nat {
  match r {
    E.Leaf(x) ⇒ x
    E.Node(cs) ⇒ cs.foldl(fun (acc : Nat, c : E) ⇒ acc + param_shadow(c, x), 0)
  }
}
def f0_param(r : E, _f0 : Nat) → E {
  match r {
    E.Node(cs) ⇒ E.Node(cs.map(fun (c : E) ⇒ f0_param(c, _f0)))
    other ⇒ other
  }
}
type Wrap {
  tag : Nat
  inner : WTree
}
enum WTree {
  Leaf(v : Nat)
  Boxed(w : Wrap)
}
def eval_wt(e : WTree) → Nat {
  match e {
    WTree.Leaf(v) ⇒ v
    WTree.Boxed(w) ⇒ w.tag + eval_wt(w.inner)
  }
}
theorem t_fold_empty : list_sum([]) == 0 by { rfl }
theorem t_fold_sum : list_sum([1, 2, 3]) == 6 by { rfl }
theorem t_fold_sub : list_sub([3, 5]) == 12 by { rfl }
theorem t_param_shadow : param_shadow(E.Leaf(1), 99) == 1 by { simp [param_shadow] }
theorem t_param_node : param_shadow(E.Node([E.Leaf(4), E.Leaf(5)]), 99) == 9 by { simp [param_shadow] }
theorem t_f0_param : f0_param(E.Leaf(1), 99) == E.Leaf(1) by { simp [f0_param] }
theorem t_direct_sat : eval_wt(WTree.Boxed(Wrap { tag := 10, inner := WTree.Leaf(5) })) == 15 by { simp [eval_wt] }
EOF

for _vf in V F; do
  if [ "$_vf" = "V" ]; then _mode="--check-demands --verify-evidence"; else _mode="--check-demands"; fi
  expect_reject "n53_foldl_swapped_empty_${_vf}" "$_mode" "" <<'EOF'
def f() → Nat {
  let xs : List[Nat] = []
  xs.foldl(0, fun (acc : Nat, x : Nat) ⇒ acc + x)
}
theorem bad : f() == 0 by { simp [f] }
EOF
  expect_reject "n54_foldl_swapped_nonempty_${_vf}" "$_mode" "" <<'EOF'
def f() → Nat {
  let xs : List[Nat] = [1]
  xs.foldl(0, fun (acc : Nat, x : Nat) ⇒ acc + x)
}
theorem bad : f() == 1 by { simp [f] }
EOF
done

expect_reject "n55_ih_shadow_aux" "--check-demands --verify-evidence" "" <<'EOF'
enum Rose { Leaf(v : Nat), Node(cs : List[Rose]) }
def f(r : Rose) → Nat {
  match r {
    Rose.Leaf(v) ⇒ v
    Rose.Node(cs) ⇒ {
      let cs = [Rose.Leaf(99)]
      cs.foldl(fun (acc : Nat, c : Rose) ⇒ acc + f(c), 0)
    }
  }
}
theorem bad : f(Rose.Node([])) == 0 by { rfl }
EOF

expect_reject "n56_ih_shadow_lam" "--check-demands --verify-evidence" "" <<'EOF'
enum Rose { Leaf(v : Nat), Node(cs : List[Rose]) }
def g(r : Rose) → Nat {
  match r {
    Rose.Leaf(v) ⇒ v
    Rose.Node(cs) ⇒ cs.foldl(fun (acc : Nat, c : Rose) ⇒ {
      let c = Rose.Leaf(99)
      acc + g(c)
    }, 0)
  }
}
theorem bad : g(Rose.Node([Rose.Leaf(1)])) == 1 by { rfl }
EOF

expect_reject "n57_ih_shadow_mut" "--check-demands --verify-evidence" "" <<'EOF'
enum Rose { Leaf(v : Nat), Node(cs : List[Rose]) }
def m_tree(r : Rose) → Nat {
  match r {
    Rose.Leaf(v) ⇒ v
    Rose.Node(cs) ⇒ {
      let cs = [Rose.Leaf(99)]
      m_list(cs)
    }
  }
}
def m_list(xs : List[Rose]) → Nat {
  match xs {
    [] ⇒ 0
    h :: t ⇒ m_tree(h) + m_list(t)
  }
}
theorem bad : m_tree(Rose.Node([])) == 0 by { rfl }
EOF

expect_reject "n58_ih_shadow_ord" "--check-demands --verify-evidence" "" <<'EOF'
def h(n : Nat) → Nat
  decreases n
{
  match n {
    0 ⇒ 10
    succ(k) ⇒ {
      let k = 0
      1 + h(k)
    }
  }
}
theorem bad : h(2) == 12 by { rfl }
EOF

expect_reject "n59_ih_shadow_match" "--check-demands --verify-evidence" "" <<'EOF'
enum Rose { Leaf(v : Nat), Node(cs : List[Rose]) }
def p(r : Rose, opt : Option[List[Rose]]) → Nat {
  match r {
    Rose.Leaf(v) ⇒ v
    Rose.Node(cs) ⇒ match opt {
      none ⇒ 0
      some(cs) ⇒ cs.foldl(fun (acc : Nat, c : Rose) ⇒ acc + p(c, none), 0)
    }
  }
}
theorem bad : p(Rose.Node([]), some([Rose.Leaf(77)])) == 0 by { rfl }
EOF

expect_reject "n60_param_shadow_wrong" "--check-demands --verify-evidence" "" <<'EOF'
enum E { Leaf(v : Nat), Node(cs : List[E]) }
def bad_param(r : E, x : Nat) → Nat {
  match r {
    E.Leaf(x) ⇒ x
    E.Node(cs) ⇒ cs.foldl(fun (acc : Nat, c : E) ⇒ acc + bad_param(c, x), 0)
  }
}
theorem bad : bad_param(E.Leaf(1), 99) == 99 by { simp [bad_param] }
EOF

expect_reject "n61_f0_capture_wrong" "--check-demands --verify-evidence" "" <<'EOF'
enum E { Leaf(v : Nat), Node(cs : List[E]) }
def bad_f0(r : E, _f0 : Nat) → E {
  match r {
    E.Node(cs) ⇒ E.Node(cs.map(fun (c : E) ⇒ bad_f0(c, _f0)))
    other ⇒ other
  }
}
theorem bad : bad_f0(E.Leaf(1), 99) == E.Leaf(99) by { simp [bad_f0] }
EOF

expect_cic_ok "p_imperative_lifting" 26 <<'EOF'
def sum_to(n : Nat) → Nat {
  var acc : Nat = 0
  for i in 0 .. n {
    acc += i
  }
  return acc
}
def sum_range(lo : Nat, hi : Nat) → Nat {
  var acc : Nat = 0
  for i in lo .. hi {
    acc += i
  }
  return acc
}
def fact_imp(n : Nat) → Nat {
  var acc : Nat = 1
  for i in 1 .. (n + 1) {
    acc *= i
  }
  return acc
}
def sub_nat_loop(init : Nat, k : Nat) → Nat {
  var cur : Nat = init
  for _ in 0 .. k {
    cur -= 3
  }
  return cur
}
def sub_int_loop(init : Int, k : Nat) → Int {
  var cur : Int = init
  for _ in 0 .. k {
    cur -= 3
  }
  return cur
}
def branch_mutate(x : Nat, y : Nat) → (Nat × Bool) {
  var a : Nat = x
  var flag : Bool = false
  if x > y {
    a += 10
    flag = true
  } else {
    a = y
  }
  if a > 20 {
    a -= 5
  }
  return (a, flag)
}
def early_ret_range(n : Nat, target : Nat) → Nat {
  var cnt : Nat = 0
  for i in 0 .. n {
    if i == target {
      return cnt
    }
    cnt += 10
  }
  return 999
}
def early_ret_zero_mut(xs : List[Nat], target : Nat) → Bool {
  for x in xs {
    if x == target {
      return true
    }
  }
  return false
}
enum PassId {
  ConstFold
  DeadCode
  Forbidden
}
enum SchedOut {
  Ok(count : Nat, tags : List[Nat])
  Err(bad_code : Nat)
}
def run_pure_sched(init : Nat, sched : List[PassId]) → SchedOut {
  var cur : Nat = init
  var tags : List[Nat] = []
  for pid in sched {
    match pid {
      PassId.Forbidden ⇒ { return SchedOut.Err(cur) }
      PassId.ConstFold ⇒ {
        cur += 1
        tags = tags ++ [1]
      }
      PassId.DeadCode ⇒ {
        cur += 2
        tags = tags ++ [2]
      }
    }
  }
  return SchedOut.Ok(cur, tags)
}
def get_b4(b0 : Nat, b1 : Nat, b2 : Nat, b3 : Nat, idx : Nat) → Nat {
  if idx == 0 then b0 else if idx == 1 then b1 else if idx == 2 then b2 else b3
}
def decode_pfx10(b0 : Nat, b1 : Nat, b2 : Nat, b3 : Nat) → (Nat × Bool × Bool × Nat × Nat) {
  var p : Nat = 0
  var has_66 : Bool = false
  var has_f2 : Bool = false
  var has_f3 : Bool = false
  var has_rex : Bool = false
  var rex_w : Nat = 0
  var rex_r : Nat = 0
  var rex_x : Nat = 0
  var rex_b : Nat = 0
  var done_pfx : Bool = false
  for _ in 0 .. 5 {
    if ¬done_pfx {
      let b = get_b4(b0, b1, b2, b3, p)
      if b == 102 {
        has_66 = true
        p += 1
      } else if b == 242 {
        has_f2 = true
        p += 1
      } else if b == 243 {
        has_f3 = true
        p += 1
      } else if b == 240 {
        p += 1
      } else if b ≥ 64 ∧ b ≤ 79 {
        has_rex = true
        rex_w = (b / 8) mod 2
        rex_r = (b / 4) mod 2
        rex_x = (b / 2) mod 2
        rex_b = b mod 2
        p += 1
        done_pfx = true
      } else {
        done_pfx = true
      }
    }
  }
  return (p, has_66, has_rex, rex_w, rex_b)
}
def find_pair_sum(m : Nat, n : Nat, target : Nat) → Nat {
  var steps : Nat = 0
  for i in 0 .. m {
    for j in 0 .. n {
      steps += 1
      if i + j == target { return steps }
    }
  }
  return 0
}
def lex_cap_var() → (Nat × Nat) {
  var x : Nat = 1
  let y = x
  x = 5
  return (x, y)
}
def mut_bound_and_list() → (Nat × Nat × Nat × List[Nat]) {
  var n : Nat = 3
  var acc : Nat = 0
  for _ in 0 .. n {
    n = 10
    acc += 1
  }
  var xs : List[Nat] = [1, 2]
  var s : Nat = 0
  for x in xs {
    xs = []
    s += x
  }
  return (acc, n, s, xs)
}
theorem t_sum0 : sum_to(0) == 0 by { rfl }
theorem t_sum5 : sum_to(5) == 10 by { rfl }
theorem t_sum_step(n : Nat) : sum_to(n + 1) == sum_to(n) + n by { rfl }
theorem t_range_2_5 : sum_range(2, 5) == 9 by { rfl }
theorem t_range_empty : sum_range(5, 2) == 0 by { rfl }
theorem t_range_eq : sum_range(7, 7) == 0 by { rfl }
theorem t_fact5 : fact_imp(5) == 120 by { rfl }
theorem t_sub_nat1 : sub_nat_loop(10, 3) == 1 by { rfl }
theorem t_sub_nat0 : sub_nat_loop(5, 3) == 0 by { rfl }
theorem t_sub_int : sub_int_loop(2, 2) == -4 by { rfl }
theorem t_br_t : branch_mutate(15, 3) == (20, true) by { rfl }
theorem t_br_f : branch_mutate(2, 7) == (7, false) by { rfl }
theorem t_er_hit : early_ret_range(10, 3) == 30 by { rfl }
theorem t_er_miss : early_ret_range(4, 9) == 999 by { rfl }
theorem t_er_first : early_ret_range(5, 0) == 0 by { rfl }
theorem t_er_empty : early_ret_range(0, 0) == 999 by { rfl }
theorem t_er_zm_t : early_ret_zero_mut([3, 7, 9], 7) == true by { rfl }
theorem t_er_zm_f : early_ret_zero_mut([3, 7, 9], 5) == false by { rfl }
theorem t_sched_ok : run_pure_sched(10, [PassId.ConstFold, PassId.DeadCode]) == SchedOut.Ok(13, [1, 2]) by { rfl }
theorem t_sched_err : run_pure_sched(10, [PassId.ConstFold, PassId.Forbidden, PassId.DeadCode]) == SchedOut.Err(11) by { rfl }
theorem t_pfx_rex : decode_pfx10(102, 73, 144, 0) == (2, true, true, 1, 1) by { rfl }
theorem t_pfx_none : decode_pfx10(144, 0, 0, 0) == (0, false, false, 0, 0) by { rfl }
theorem t_pair_hit : find_pair_sum(3, 3, 3) == 6 by { rfl }
theorem t_pair_miss : find_pair_sum(2, 2, 9) == 0 by { rfl }
theorem t_lex_cap : lex_cap_var() == (5, 1) by { rfl }
theorem t_mut_bl : mut_bound_and_list() == (3, 10, 3, []) by { rfl }
EOF

expect_cic_ok "p_imp_regressions" 8 <<'EOF'
; 1. Nested match arm with `let ...; match ...` inside MatchExpr body_stmts
def nested_let_match(a : Option[Nat], b : Option[Nat]) → Option[Nat] {
  match a {
    none ⇒ none
    some(x) ⇒ match b {
      none ⇒ none
      some(y) ⇒
        let z = x + y
        match z {
          0 ⇒ some(99)
          _ ⇒ some(z)
        }
    }
  }
}
theorem t_nlm_0 : nested_let_match(some(0), some(0)) == some(99) by { rfl }
theorem t_nlm_7 : nested_let_match(some(3), some(4)) == some(7) by { rfl }
theorem t_nlm_none(a : Option[Nat]) : nested_let_match(a, none) == none by {
  cases a {
    none ⇒ { rfl }
    some(_) ⇒ { rfl }
  }
}

; 2. Rewriting `a + 1` after `unfold`/`simp` (must not coerce `Nat.add a 1` to `Nat.succ a`)
def add1_wrap(f : Nat, a : Nat) → Nat { f + (a + 1) }
theorem t_rw_add1(f : Nat, a : Nat, h : a + 1 == 7) : add1_wrap(f, a) == f + 7 by {
  unfold [add1_wrap]
  rw [h]
  rfl
}

; 3. RecordUpdate projection with nested symbolic Nat.div/Nat.mod must not blow simp budget
type RegBox { m : Nat, r : Nat }
def div_chain(v : Nat) → Nat { (((((v / 4294967296) mod 4294967296) / 256) / 256) / 256) mod 256 }
theorem t_rec_div_simp(b : RegBox, v : Nat) : ({ b with m := div_chain(v), r := b.r + 3 }).m == div_chain(v) by { simp }

; 4. `Int.ediv` 0-divisor guard + `Int.ediv_zero` + `Int.ediv_emod_spec` kernel-verified
theorem t_ediv_spec(a : Int) : 3 * (a / 3) + (a mod 3) == a by omega
theorem t_ediv_mod_lt(a : Int) : a mod 3 < 3 by omega
theorem t_ediv_neg_div_spec(a : Int, ha : a == -5) : 3 * (a / 3) + (a mod 3) == -5 by omega
EOF

for _vf in V F; do
  if [ "$_vf" = "V" ]; then _mode="--check-demands --verify-evidence"; else _mode="--check-demands"; fi
  expect_reject "n62_imp_mut_arg_${_vf}" "$_mode" "" <<'EOF'
def bump(mut x : Nat) → Nat {
  x += 1
  return 0
}
def f() → Nat {
  var a : Nat = 0
  let _ = bump(mut a)
  return a
}
theorem bad : f() == 0 by { simp [f] }
EOF
  expect_reject "n63_imp_while_${_vf}" "$_mode" "" <<'EOF'
def f(n : Nat) → Nat {
  var i : Nat = 0
  while i < n decreases n - i {
    i += 1
  }
  return i
}
theorem bad : f(3) == 0 by { simp [f] }
EOF
  expect_reject "n64_imp_break_${_vf}" "$_mode" "" <<'EOF'
def f() → Nat {
  var s : Nat = 0
  for i in 0 .. 5 {
    if i == 2 { break }
    s += 1
  }
  return s
}
theorem bad : f() == 5 by { simp [f] }
EOF
  expect_reject "n65_imp_continue_${_vf}" "$_mode" "" <<'EOF'
def f() → Nat {
  var s : Nat = 0
  for i in 0 .. 5 {
    if i == 2 { continue }
    s += 1
  }
  return s
}
theorem bad : f() == 5 by { simp [f] }
EOF
  expect_reject "n66_imp_shadow_var_${_vf}" "$_mode" "" <<'EOF'
def f(c : Bool) → Nat {
  var x : Nat = 1
  if c {
    var x : Nat = 99
    x = 100
  }
  return x
}
theorem bad : f(true) == 100 by { simp [f] }
EOF
  expect_reject "n67_imp_shadow_let_${_vf}" "$_mode" "" <<'EOF'
def f(c : Bool) → Nat {
  var x : Nat = 1
  var y : Nat = 0
  if c {
    let x : Nat = 99
    y = x
  }
  return x
}
theorem bad : f(true) == 99 by { simp [f] }
EOF
  expect_reject "n68_imp_shadow_for_${_vf}" "$_mode" "" <<'EOF'
def f() → Nat {
  var i : Nat = 50
  var s : Nat = 0
  for i in 0 .. 3 {
    s += i
  }
  return i
}
theorem bad : f() == 2 by { simp [f] }
EOF
  expect_reject "n69_imp_shadow_match_${_vf}" "$_mode" "" <<'EOF'
def f(o : Option[Nat]) → Nat {
  var x : Nat = 50
  var y : Nat = 0
  match o {
    some(x) ⇒ { y = x }
    none ⇒ {}
  }
  return x
}
theorem bad : f(some(99)) == 99 by { simp [f] }
EOF
  expect_reject "n70_imp_neg_range_lit_${_vf}" "$_mode" "" <<'EOF'
def f() → Nat {
  var c : Nat = 0
  for _ in (-3) .. 2 {
    c += 1
  }
  return c
}
theorem bad : f() == 0 by { rfl }
EOF
  expect_reject "n71_imp_neg_range_var_${_vf}" "$_mode" "" <<'EOF'
def f(lo : Int) → Nat {
  var c : Nat = 0
  for _ in lo .. 2 {
    c += 1
  }
  return c
}
theorem bad : f(-3) == 0 by { rfl }
EOF
  expect_reject "n72_imp_early_ret_overwrite_${_vf}" "$_mode" "" <<'EOF'
def f() → Nat {
  for i in 0 .. 5 {
    if i == 1 { return 11 }
    if i == 2 { return 22 }
  }
  return 99
}
theorem bad : f() == 22 by { rfl }
EOF
  expect_reject "n73_imp_match_expr_mut_${_vf}" "$_mode" "" <<'EOF'
def f(c : Bool) → Nat {
  var x : Nat = 0
  let _ = match c {
    true ⇒ {
      x = 1
      2
    }
    false ⇒ 3
  }
  return x
}
theorem bad : f(true) == 0 by { simp [f] }
EOF
  expect_reject "n74_imp_int_sub_wrong_${_vf}" "$_mode" "" <<'EOF'
def f() → Int {
  var cur : Int = 2
  for _ in 0 .. 2 {
    cur -= 3
  }
  return cur
}
theorem bad : f() == 0 by { rfl }
EOF
  expect_reject "n75_hof_bare_ident_wrong_${_vf}" "$_mode" "" <<'EOF'
def dbl(n : Nat) → Nat { n + n }
theorem bad() : [1, 2, 3].map(dbl) == [2, 4, 7] by { simp }
EOF
  expect_reject "n76_list_index_wrong_${_vf}" "$_mode" "" <<'EOF'
theorem bad() : [10, 20, 30][1] == 30 by { simp }
EOF
  expect_reject "n77_list_range_wrong_${_vf}" "$_mode" "" <<'EOF'
theorem bad() : List.range(3) == [0, 1, 3] by { simp }
EOF
  expect_reject "n78_map_lookup_wrong_${_vf}" "$_mode" "" <<'EOF'
theorem bad() : Map.lookup(Map.insert(Map.empty[Nat, Nat], 7, 42), 7) == some(43) by { simp }
EOF
  expect_reject "n79_map_order_neq_unsound_${_vf}" "$_mode" "" <<'EOF'
theorem bad() : Map.insert(Map.insert(Map.empty[Nat, Nat], 1, 10), 1, 20) ≠ Map.insert(Map.empty[Nat, Nat], 1, 20) by { auto }
EOF
  expect_reject "n80_map_comm_neq_unsound_${_vf}" "$_mode" "" <<'EOF'
theorem bad() : Map.insert(Map.insert(Map.empty[Nat, Nat], 1, 10), 2, 20) ≠ Map.insert(Map.insert(Map.empty[Nat, Nat], 2, 20), 1, 10) by { auto }
EOF
  expect_reject "n81_map_ne_without_hyp_${_vf}" "$_mode" "" <<'EOF'
theorem bad(m : Map[Nat, Nat], k1 : Nat, k2 : Nat, v : Nat) : Map.lookup(Map.insert(m, k1, v), k2) == Map.lookup(m, k2) by { auto }
EOF
  expect_reject "n82_int_sub_def_on_nat_${_vf}" "$_mode" "" <<'EOF'
theorem bad(a : Nat, b : Nat) : a - b == a + Int.neg(b) by {
  rw [Int.sub_def]
  rfl
}
EOF
  expect_reject "n83_int_zero_sub_on_nat_${_vf}" "$_mode" "" <<'EOF'
theorem bad(n : Nat) : 0 - n == Int.neg(n) by {
  rw [Int.zero_sub]
  rfl
}
EOF
  expect_reject "n84_int_neg_ofNat_zero_ge_${_vf}" "$_mode" "" <<'EOF'
theorem bad(n : Nat) : (Int.neg(Int.ofNat(n)) ≥ 0) == false by { rfl }
EOF
  expect_reject "n85_int_neg_ofNat_zero_lt_${_vf}" "$_mode" "" <<'EOF'
theorem bad(n : Nat) : Int.neg(Int.ofNat(n)) < 0 by { auto }
EOF
  expect_reject "n86_int_ofNat_le_rev_${_vf}" "$_mode" "" <<'EOF'
theorem bad(a : Nat, b : Nat, h : b ≤ a) : Int.ofNat(a) ≤ Int.ofNat(b) by { exact Int.ofNat_le(a, b, h) }
EOF
  expect_reject "n87_int_add_comm_on_nat_${_vf}" "$_mode" "" <<'EOF'
theorem bad(a : Nat, b : Nat) : a + b == b + a by { exact Int.add_comm(a, b) }
EOF
  expect_reject "n88_int_div_zigzag_bug_${_vf}" "$_mode" "" <<'EOF'
def idiv(a : Int, b : Int) → Int { a / b }
theorem bad : idiv(10, 2) == 2 by auto
EOF
  expect_reject "n89_int_mod_zigzag_bug_${_vf}" "$_mode" "" <<'EOF'
def imod(a : Int, b : Int) → Int { a mod b }
theorem bad : imod(10, 2) == 2 by auto
EOF
  expect_reject "n90_int_div_neg_wrong_${_vf}" "$_mode" "" <<'EOF'
def idiv(a : Int, b : Int) → Int { a / b }
theorem bad : idiv(-7, 2) == -3 by auto
EOF
  expect_reject "n91_int_mod_zero_wrong_${_vf}" "$_mode" "" <<'EOF'
def imod(a : Int, b : Int) → Int { a mod b }
theorem bad : imod(10, 0) == 0 by auto
EOF
  expect_reject "n92_frac_11_short_sum_${_vf}" "$_mode" "E_PROVE" <<'EOF'
fn @bad_11(%p : ptr)
  lin (%r : (%p ↦{1/11} i32 42) ∗ (%p ↦{9/11} i32 42))
  → ret() lin (%o : %p ↦ i32 42) / {} {
entry:
  ret() lin (%r)
}
EOF
  expect_reject "n93_r5_1a_oob_read_${_vf}" "$_mode" "E_PROVE" <<'EOF'
fn @bad1a(%p : ptr, %q : ptr)
  lin (%r : %p ↦ i32 65537)
  → ret(%x : i32) lin (%o : %p ↦ i32 65537) / {}
  requires u(%p) == 0 ∧ u(%q) == 1 {
entry:
  %x = load i32, %q, align 1 using %r
  ret(%x) lin (%r)
}
EOF
  expect_reject "n94_r5_1b_type_confuse_${_vf}" "$_mode" "E_PROVE" <<'EOF'
fn @bad1b(%p : ptr)
  lin (%r : %p ↦ i32 257)
  → ret(%x : i64) lin (%o : %p ↦ i32 257) / {} {
entry:
  %x = load i64, %p, align 4 using %r
  ret(%x) lin (%r)
}
EOF
  expect_reject "n95_r5_1c_misaligned_odd_slice_${_vf}" "$_mode" "E_PROVE" <<'EOF'
fn @bad1c(%p : ptr, %q : ptr, %id : AllocId, %xs : List[i64])
  lin (%r : Within %id %p 16 (%p ↦ [i64] %xs))
  → ret(%x : i64) lin (%o : Within %id %p 16 (%p ↦ [i64] %xs)) / {}
  requires u(%q) == u(%p) + 1 ∧ %xs.length == 2 {
entry:
  %x = load i64, %q, align 8 using %r
  ret(%x) lin (%r)
}
EOF
  expect_reject "n96_r5_1d_hash_collide_bigstruct_${_vf}" "$_mode" "E_PROVE" <<'EOF'
type BigStruct732 { a : i64, b : i64, c : i64, d : i64, e : i64, f : i64, g : i64, h : i64 }
fn @bad1d(%p : ptr, %v : BigStruct732)
  lin (%r : %p ↦ i8 0)
  → ret() lin (%o : %p ↦ BigStruct732 %v) / {} {
entry:
  store BigStruct732 %v, %p, align 1 using %r as %r1
  ret() lin (%r1)
}
EOF
  expect_reject "n97_r5_1e_oob_uninit_bslice_${_vf}" "$_mode" "E_PROVE" <<'EOF'
fn @bad1e(%p : ptr, %q : ptr, %id : AllocId)
  lin (%r : Within %id %p 1 (%p ↦ [i8] ?))
  → ret() lin (%o : Within %id %p 1 (%p ↦ [i8] ?)) / {}
  requires u(%p) == 100 ∧ u(%q) == 999999 {
entry:
  store i64 0, %q, align 1 using %r as %r1 by Writable.to_bytes
  ret() lin (%r1)
}
EOF
done

expect_cic_ok "p_int_divmod_exact" 14 <<'EOF'
def idiv(a : Int, b : Int) → Int { a / b }
def imod(a : Int, b : Int) → Int { a mod b }
theorem t_idiv_10_2 : idiv(10, 2) == 5 by { simp [idiv] }
theorem t_imod_10_2 : imod(10, 2) == 0 by { simp [imod] }
theorem t_idiv_m7_2 : idiv(-7, 2) == -4 by { simp [idiv] }
theorem t_imod_m7_2 : imod(-7, 2) == 1 by { simp [imod] }
theorem t_idiv_7_m2 : idiv(7, -2) == -3 by { simp [idiv] }
theorem t_imod_7_m2 : imod(7, -2) == 1 by { simp [imod] }
theorem t_idiv_m7_m2 : idiv(-7, -2) == 4 by { simp [idiv] }
theorem t_imod_m7_m2 : imod(-7, -2) == 1 by { simp [imod] }
theorem t_idiv_10_0 : idiv(10, 0) == 0 by { simp [idiv] }
theorem t_imod_10_0 : imod(10, 0) == 10 by { simp [imod] }
theorem t_imod_m7_0 : imod(-7, 0) == 0 by { simp [imod] }
theorem t_sym_euclid(a : Int) : 2 * (a / 2) + (a mod 2) == a by { omega }
theorem t_sym_rem_lo(a : Int) : 0 ≤ (a mod 2) by { omega }
theorem t_sym_rem_hi(a : Int) : (a mod 2) < 2 by { omega }
EOF

expect_cic_ok "p_res_exact_fracs" 6 <<'EOF'
fn @join_11(%p : ptr)
  lin (%r : (%p ↦{1/11} i32 42) ∗ (%p ↦{10/11} i32 42))
  → ret() lin (%o : %p ↦ i32 42) / {} {
entry:
  ret() lin (%r)
}

fn @split_11(%p : ptr)
  lin (%full : %p ↦ i32 42)
  → ret() lin (%o : (%p ↦{1/11} i32 42) ∗ (%p ↦{10/11} i32 42)) / {} {
entry:
  ret() lin (%full)
}

fn @join_7(%p : ptr)
  lin (%r : (%p ↦{1/7} i32 9) ∗ (%p ↦{6/7} i32 9))
  → ret() lin (%o : %p ↦ i32 9) / {} {
entry:
  ret() lin (%r)
}

fn @join_3way(%p : ptr)
  lin (%r : ((%p ↦{1/3} i32 7) ∗ (%p ↦{1/5} i32 7)) ∗ (%p ↦{7/15} i32 7))
  → ret() lin (%o : %p ↦ i32 7) / {} {
entry:
  ret() lin (%r)
}

fn @join_97(%p : ptr)
  lin (%r : (%p ↦{1/97} i32 5) ∗ (%p ↦{96/97} i32 5))
  → ret() lin (%o : %p ↦ i32 5) / {} {
entry:
  ret() lin (%r)
}

fn @excl_11(%p : ptr)
  lin (%r : (%p ↦{1/11} i32 5) ∗ (%p ↦ i32 5))
  → ret() lin (%o : ⌜False⌝) / {} {
entry:
  ret() lin (%r)
}
EOF

expect_cic_ok "p_int_succ_sym_all_cons" 10 <<'EOF'
def is_lt_zero(z : Int) → Bool { z < 0 }
theorem t_int_succ_pos(n : Nat) : is_lt_zero(Int.ofNat(n)) == false by { simp [is_lt_zero] }
theorem t_int_succ_neg(n : Nat) : is_lt_zero(Int.negSucc(n)) == true by {
  cases n {
    0 ⇒ { simp [is_lt_zero] }
    succ(k) ⇒ { simp [is_lt_zero] }
  }
}

theorem t_sym_eq : .foo == .foo by { simp }
theorem t_sym_ne : .foo ≠ .bar by { simp }
def sym_get(m : Map[Symbol, Nat], k : Symbol) → Option[Nat] { Map.lookup(m, k) }
theorem t_sym_map : sym_get(Map.insert(Map.empty[Symbol, Nat], .alpha, 42), .alpha) == some(42) by { simp [sym_get] }
theorem t_sym_map_miss : sym_get(Map.insert(Map.empty[Symbol, Nat], .alpha, 42), .beta) == none by { simp [sym_get] }

def is_ok(x : Nat) → Bool { x > 0 }
def all_pos(xs : List[Nat]) → Bool { xs.all(fun (x : Nat) ⇒ is_ok(x)) }
def any_zero(xs : List[Nat]) → Bool { xs.any(fun (x : Nat) ⇒ x == 0) }
theorem t_all_cons(x : Nat, xs : List[Nat]) : is_ok(x) == true → all_pos(xs) == true → all_pos(x :: xs) == true by {
  intro hx hxs
  simp [all_pos, hx, hxs]
}
theorem t_all_cons_simp(xs : List[Nat]) : all_pos(1 :: xs) == all_pos(xs) by {
  simp [all_pos, is_ok]
}
theorem t_any_cons_simp(xs : List[Nat]) : any_zero(0 :: xs) == true by {
  simp [any_zero]
}
theorem t_all_cons_direct(x : Nat, xs : List[Nat]) : ((x :: xs).all(fun (y : Nat) ⇒ y == 0)) == ((x == 0) ∧ xs.all(fun (y : Nat) ⇒ y == 0)) by {
  simp
}
EOF

# Native x86_64 execution parity for Int / and mod (matching CIC Int.div / Int.mod 100%)
if command -v "${LD:-ld.lld}" >/dev/null 2>&1; then
  _idiv_f="$TMPDIR/int_divmod_native.lemmy"
  cat > "$_idiv_f" <<'EOF'
def idiv(a : Int, b : Int) → Int { a / b }
def imod(a : Int, b : Int) → Int { a mod b }
shell @main(args : List[String]) → Int / {} {
  let _ = args
  if idiv(10, 2) ≠ 5 then 1
  else if imod(10, 2) ≠ 0 then 2
  else if idiv(-7, 2) ≠ -4 then 3
  else if imod(-7, 2) ≠ 1 then 4
  else if idiv(7, -2) ≠ -3 then 5
  else if imod(7, -2) ≠ 1 then 6
  else if idiv(-7, -2) ≠ 4 then 7
  else if imod(-7, -2) ≠ 1 then 8
  else if idiv(10, 0) ≠ 0 then 9
  else if imod(10, 0) ≠ 10 then 10
  else if imod(-7, 0) ≠ 0 then 11
  else 0
}
EOF
  if "$LEMMYC" --target=x86_64 --trust=mebro --standalone "$_idiv_f" -o "$TMPDIR/int_divmod_native.o" >/dev/null 2>&1 && \
     "${LD:-ld.lld}" -static "$TMPDIR/int_divmod_native.o" -o "$TMPDIR/int_divmod_native" >/dev/null 2>&1 && \
     "$TMPDIR/int_divmod_native"; then
    pass_msg
  else
    fail_msg "native x86_64 Int / and mod parity check failed"
  fi
fi

# Direct standalone lemmyk2 --proved-only --stmt-hash rejection checks for all 5 Res exploits + Opaque decode_bytes
if python3 - "$LEMMYK" "$TMPDIR" <<'PY'
import sys, os, struct, hashlib, subprocess

lemmyk, tmpdir = sys.argv[1], sys.argv[2]

def u8(x): return struct.pack("<B", x)
def u32(x): return struct.pack("<I", x)
def bstr(s):
    bs = s.encode("utf-8")
    return u32(len(bs)) + bs
def nat_le(n):
    if n == 0: return b""
    out = bytearray()
    while n > 0:
        out.append(n & 0xff)
        n >>= 8
    return bytes(out)
def sha256(b): return hashlib.sha256(b).digest()

Zero = ("Zero",)
def Succ(l): return ("Succ", l)
L0 = Zero
L1 = Succ(L0)
L2 = Succ(L1)
def Param(n): return ("Param", n)
def Sort(l): return ("Sort", l)
def BVar(i): return ("BVar", i)
def Const(n, ls=()): return ("Const", n, tuple(ls))
def App(f, a): return ("App", f, a)
def Apps(f, *args):
    r = f
    for a in args: r = App(r, a)
    return r
def Lam(n, ty, body): return ("Lam", n, 0, ty, body)
def ForallE(n, ty, body): return ("ForallE", n, 0, ty, body)
def Arrow(a, b): return ForallE("_", a, b)
def LitNat(n): return ("LitNat", n)
def Proj(tn, idx, s): return ("Proj", tn, idx, s)

def hash_lvl(lparams, lv):
    t = lv[0]
    if t == "Zero": return sha256(b"LML0")
    if t == "Succ": return sha256(b"LML1" + hash_lvl(lparams, lv[1]))
    if t == "Param": return sha256(b"LML4" + u32(lparams.index(lv[1])))
    raise ValueError(lv)

def hash_expr(lparams, e):
    t = e[0]
    if t == "BVar": return sha256(b"LME0" + u32(e[1]))
    if t == "Sort": return sha256(b"LME2" + hash_lvl(lparams, e[1]))
    if t == "Const": return sha256(b"LME3" + bstr(e[1]) + u32(len(e[2])) + b"".join(hash_lvl(lparams, l) for l in e[2]))
    if t == "App": return sha256(b"LME4" + hash_expr(lparams, e[1]) + hash_expr(lparams, e[2]))
    if t == "Lam": return sha256(b"LME5" + hash_expr(lparams, e[3]) + hash_expr(lparams, e[4]))
    if t == "ForallE": return sha256(b"LME6" + hash_expr(lparams, e[3]) + hash_expr(lparams, e[4]))
    if t == "LitNat":
        nb = nat_le(e[1])
        return sha256(b"LME8" + u32(len(nb)) + nb)
    if t == "Proj": return sha256(b"LMEA" + bstr(e[1]) + u32(e[2]) + hash_expr(lparams, e[3]))
    raise ValueError(e)

def compute_stmt_hash(stmt):
    return sha256(b"LMSTMTv1" + u32(0) + hash_expr([], stmt))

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
        elif t == "Param": key = (4, self.s(x[1]))
        else: raise ValueError(x)
        if key not in self.lmap:
            self.lmap[key] = len(self.levels)
            self.levels.append(key)
        return self.lmap[key]
    def e(self, x):
        t = x[0]
        if t == "BVar": key = (0, x[1])
        elif t == "Sort": key = (2, self.l(x[1]))
        elif t == "Const": key = (3, self.s(x[1]), tuple(self.l(li) for li in x[2]))
        elif t == "App": key = (4, self.e(x[1]), self.e(x[2]))
        elif t == "Lam": key = (5, self.s(x[1]), x[2], self.e(x[3]), self.e(x[4]))
        elif t == "ForallE": key = (6, self.s(x[1]), x[2], self.e(x[3]), self.e(x[4]))
        elif t == "LitNat": key = (8, nat_le(x[1]))
        elif t == "Proj": key = (10, self.s(x[1]), x[2], self.e(x[3]))
        else: raise ValueError(x)
        if key not in self.emap:
            self.emap[key] = len(self.exprs)
            self.exprs.append(key)
        return self.emap[key]

def encode_cic(decls, target_name, stmt_expr):
    b = Builder()
    enc = []
    for d in decls:
        k, nm, lps, ty = d[0], d[1], d[2], d[3]
        ns, lpi, tid = b.s(nm), [b.s(p) for p in lps], b.e(ty)
        if k == "Def": enc.append((1, ns, lpi, tid, b.e(d[4]), d[5], d[6]))
        elif k == "Thm": enc.append((2, ns, lpi, tid, b.e(d[4])))
        elif k == "Induct": enc.append((3, ns, lpi, tid, d[4], d[5], [b.s(c) for c in d[6]], d[7], d[8]))
        elif k == "Ctor": enc.append((4, ns, lpi, tid, b.s(d[4]), d[5], d[6], d[7]))
        elif k == "Rec":
            rules = [(b.s(rn), rnf, b.e(rrhs)) for (rn, rnf, rrhs) in d[10]]
            enc.append((5, ns, lpi, tid, b.s(d[4]), d[5], d[6], d[7], d[8], d[9], d[11], rules))
        else: raise ValueError(d)
    tstr, sid = b.s(target_name), b.e(stmt_expr)
    sh = compute_stmt_hash(stmt_expr)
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
        if tag in (0, 2): out += u32(ex[1])
        elif tag == 3:
            out += u32(ex[1]) + u32(len(ex[2]))
            for lv in ex[2]: out += u32(lv)
        elif tag == 4: out += u32(ex[1]) + u32(ex[2])
        elif tag in (5, 6): out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
        elif tag == 8: out += u32(len(ex[1])) + ex[1]
        elif tag == 10: out += u32(ex[1]) + u32(ex[2]) + u32(ex[3])
    out += u32(len(enc))
    for ed in enc:
        tag, ns, lpi, tid = ed[0], ed[1], ed[2], ed[3]
        out += u8(tag) + u32(ns) + u32(len(lpi)) + b"".join(u32(p) for p in lpi) + u32(tid)
        if tag == 1: out += u32(ed[4]) + u8(ed[5]) + u32(ed[6])
        elif tag == 2: out += u32(ed[4])
        elif tag == 3: out += u32(ed[4]) + u32(ed[5]) + u32(len(ed[6])) + b"".join(u32(c) for c in ed[6]) + u8(ed[7]) + u8(ed[8])
        elif tag == 4: out += u32(ed[4]) + u32(ed[5]) + u32(ed[6]) + u32(ed[7])
        elif tag == 5:
            out += u32(ed[4]) + u32(ed[5]) + u32(ed[6]) + u32(ed[7]) + u32(ed[8]) + u8(ed[9]) + u8(ed[10]) + u32(len(ed[11]))
            for (rc, rnf, rrhs) in ed[11]: out += u32(rc) + u32(rnf) + u32(rrhs)
    out += u32(tstr) + u32(sid) + sh
    return bytes(out), sh

# Minimal zero-axiom core + injective ResTag / ResArgs / ResSlot / Opaque Res.decode_bytes / strict Res.align_ok
Prop, Type0 = Sort(L0), Sort(L1)
Eq_c, Nat_c, Bool_c = Const("Eq", (L1,)), Const("Nat"), Const("Bool")
ResArgs_c, ResSlot_c, ResTag_c = Const("ResArgs"), Const("ResSlot"), Const("ResTag")
def mk_eq(ty, a, b): return Apps(Eq_c, ty, a, b)
def mk_refl(ty, a): return Apps(Const("Eq.refl", (L1,)), ty, a)
def mk_ra(xs):
    cur = Const("ResArgs.nil")
    for x in reversed(xs):
        cur = Apps(Const("ResArgs.cons"), x, cur)
    return cur

base_decls = [
    ("Induct", "Eq", ["u"], ForallE("a", Sort(Param("u")), Arrow(BVar(0), Arrow(BVar(1), Prop))), 2, 1, ["Eq.refl"], False, False),
    ("Ctor", "Eq.refl", ["u"], ForallE("a", Sort(Param("u")), ForallE("x", BVar(0), Apps(Const("Eq", (Param("u"),)), BVar(1), BVar(0), BVar(0)))), "Eq", 0, 2, 0),
    ("Induct", "Nat", [], Type0, 0, 0, ["Nat.zero", "Nat.succ"], True, False),
    ("Ctor", "Nat.zero", [], Nat_c, "Nat", 0, 0, 0),
    ("Ctor", "Nat.succ", [], Arrow(Nat_c, Nat_c), "Nat", 1, 0, 1),
    ("Induct", "ResArgs", [], Type0, 0, 0, ["ResArgs.nil", "ResArgs.cons"], True, False),
    ("Ctor", "ResArgs.nil", [], ResArgs_c, "ResArgs", 0, 0, 0),
    ("Ctor", "ResArgs.cons", [], Arrow(Nat_c, Arrow(ResArgs_c, ResArgs_c)), "ResArgs", 1, 0, 2),
    ("Induct", "ResSlot", [], Type0, 0, 0, ["ResSlot.mk"], False, False),
    ("Ctor", "ResSlot.mk", [], Arrow(Nat_c, Arrow(ResArgs_c, ResSlot_c)), "ResSlot", 0, 0, 2),
    ("Induct", "ResTag", [], Type0, 0, 0, ["ResTag.plainOnly", "ResTag.unread", "ResTag.within", "ResTag.ptsVal", "ResTag.bsVal"], False, False),
    ("Ctor", "ResTag.plainOnly", [], ResTag_c, "ResTag", 0, 0, 0),
    ("Ctor", "ResTag.unread", [], ResTag_c, "ResTag", 1, 0, 0),
    ("Ctor", "ResTag.within", [], Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, ResTag_c))), "ResTag", 2, 0, 3),
    ("Ctor", "ResTag.ptsVal", [], Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, ResTag_c))))), "ResTag", 3, 0, 5),
    ("Ctor", "ResTag.bsVal", [], Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, ResTag_c)))), "ResTag", 4, 0, 4),
    ("Def", "Res.decode_bytes", [], Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, Nat_c))))),
     Lam("_lp", Nat_c, Lam("_blen", Nat_c, Lam("_vid", Nat_c, Lam("_p", Nat_c, Lam("_tsz", Nat_c, Const("Nat.zero")))))), 0, 1),
    ("Def", "Res.slot_pts", [], Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, ResSlot_c)))),
     Lam("p", Nat_c, Lam("tid", Nat_c, Lam("tsz", Nat_c, Lam("tal", Nat_c,
       Apps(Const("ResSlot.mk"), LitNat(0), mk_ra([BVar(3), BVar(2), BVar(1), BVar(0)])))))), 2, 2),
    ("Def", "Res.bs_slot", [], Arrow(Nat_c, Arrow(Nat_c, Arrow(Nat_c, ResSlot_c))),
     Lam("lp", Nat_c, Lam("blen", Nat_c, Lam("sl_tal", Nat_c,
       Apps(Const("ResSlot.mk"), LitNat(3), mk_ra([BVar(2), BVar(1), BVar(0)]))))), 2, 2),
]

def check_k(name, stmt, pf, expect_ok):
    blob, sh = encode_cic(base_decls + [("Thm", "t", [], stmt, pf)], "t", stmt)
    p = os.path.join(tmpdir, f"k_{name}.lmev")
    open(p, "wb").write(blob)
    r = subprocess.run([lemmyk, "--proved-only", "--stmt-hash", sh.hex(), p], capture_output=True, text=True)
    ok = (r.returncode == 0)
    if ok != expect_ok:
        raise SystemExit(f"FAIL standalone lemmyk2 [{name}]: expect_ok={expect_ok}, rc={r.returncode}, err={r.stderr.strip()}")

# Sanity positive: identical ResTag.ptsVal & Res.bs_slot prove by Eq.refl
t_ok = Apps(Const("ResTag.ptsVal"), LitNat(8), LitNat(4), LitNat(4), LitNat(4), LitNat(42))
check_k("pos_sanity", mk_eq(ResTag_c, t_ok, t_ok), mk_refl(ResTag_c, t_ok), True)

# Exploit 1a: old rtag_id linear collision (p=0, val=65537) vs (p=1, val=0) MUST FAIL
t_1a_l = Apps(Const("ResTag.ptsVal"), LitNat(0), LitNat(7), LitNat(4), LitNat(4), LitNat(65537))
t_1a_r = Apps(Const("ResTag.ptsVal"), LitNat(1), LitNat(7), LitNat(4), LitNat(4), LitNat(0))
check_k("neg_1a_rtag_collision", mk_eq(ResTag_c, t_1a_l, t_1a_r), mk_refl(ResTag_c, t_1a_l), False)

# Exploit 1b: old type-confusion collision (tid=7, val=257) vs (tid=8, val=0) MUST FAIL
t_1b_l = Apps(Const("ResTag.ptsVal"), LitNat(0), LitNat(7), LitNat(4), LitNat(4), LitNat(257))
t_1b_r = Apps(Const("ResTag.ptsVal"), LitNat(0), LitNat(8), LitNat(4), LitNat(4), LitNat(0))
check_k("neg_1b_tid_collision", mk_eq(ResTag_c, t_1b_l, t_1b_r), mk_refl(ResTag_c, t_1b_l), False)

# Exploit 1c: strict Res.align_ok at odd p=1, al=8 (1 mod 8 = 1 != 0) MUST FAIL
check_k("neg_1c_align_odd", mk_eq(Nat_c, LitNat(1), LitNat(0)), mk_refl(Nat_c, LitNat(0)), False)

# Exploit 1d: distinct type/size slots (1B i8 vs 64B struct) MUST NOT collide
s_1d_l = Apps(Const("Res.slot_pts"), LitNat(1), LitNat(2), LitNat(1), LitNat(1))
s_1d_r = Apps(Const("Res.slot_pts"), LitNat(1), LitNat(16), LitNat(64), LitNat(8))
check_k("neg_1d_size_tid_collision", mk_eq(ResSlot_c, s_1d_l, s_1d_r), mk_refl(ResSlot_c, s_1d_l), False)

# Exploit 1e: bs_slot binds blen (1-byte uninit slice vs 2MB forged blen) MUST NOT collide
s_1e_l = Apps(Const("Res.bs_slot"), LitNat(100), LitNat(1), LitNat(1))
s_1e_r = Apps(Const("Res.bs_slot"), LitNat(100), LitNat(2000000), LitNat(1))
check_k("neg_1e_bs_slot_blen", mk_eq(ResSlot_c, s_1e_l, s_1e_r), mk_refl(ResSlot_c, s_1e_l), False)

# Opaque Res.decode_bytes MUST NOT delta-unfold to 0 by Eq.refl
dec_e = Apps(Const("Res.decode_bytes"), LitNat(100), LitNat(8), LitNat(99), LitNat(100), LitNat(8))
check_k("neg_1f_opaque_decode", mk_eq(Nat_c, dec_e, LitNat(0)), mk_refl(Nat_c, LitNat(0)), False)
PY
then
  pass_msg
else
  fail_msg "standalone lemmyk2 --proved-only Res exploit rejection checks failed"
fi

echo "[3/5] Static soundness audit (no stale next_pow2_acc exemption, zero Axiom emission, no Res hash/linear collisions)..."

if grep -q 'ir_next_pow2_acc\|chk_next_pow2_acc' "$ROOT/lemmyc/prover.lemmy"; then
  fail_msg "stale ir_next_pow2_acc/chk_next_pow2_acc Sorry exemption still present in prover.lemmy"
else
  pass_msg
fi

if grep 'CicConstInfo\.Axiom(' "$ROOT/lemmyc/prover.lemmy" | grep -qv '⇒'; then
  fail_msg "prover.lemmy must not construct CicConstInfo.Axiom in proofs"
else
  pass_msg
fi

if grep -q 'Res\.rtag_id\|Res\.bstag_id\|Res\.slot_id\|mod 251' "$ROOT/lemmyc/prover.lemmy"; then
  fail_msg "prover.lemmy must not use linear/hash-colliding Res tag/slot/type encodings"
else
  pass_msg
fi

echo "[4/5] Fuzz evaluator (\`needs 🎲\`) and standalone lemmyk2 kind=2 record checks..."

expect_fuzz_ok "z01_sq" "fuzzed=1" <<'EOF'
def sq(x : Nat) → Nat { x * x }
demand sq(x) ≥ x ∀ (x : Nat) needs 🎲(samples := 32)
EOF

expect_reject "z02_refute" "--check-demands --verify-evidence" "E_FUZZ_REFUTED" <<'EOF'
demand x * x < 100 ∀ (x : Nat) needs 🎲(samples := 32)
EOF

expect_fuzz_ok "z03_where" "fuzzed=1" <<'EOF'
demand x * x > 0 ∀ (x : Nat) where x > 0 needs 🎲(samples := 32)
EOF

expect_fuzz_ok "z04_custom_gen" "fuzzed=" <<'EOF'
def gen_pos(seed : Nat) → Nat { (seed mod 1000) + 1 }
demand x ≥ 1 ∧ x ≤ 1000 ∀ (x : Nat) needs 🎲(samples := 32, gen := gen_pos)
EOF

expect_reject "z05_custom_gen_refute" "--check-demands --verify-evidence" "E_FUZZ_REFUTED" <<'EOF'
def gen_big(seed : Nat) → Nat { (seed mod 100) + 20 }
demand x < 10 ∀ (x : Nat) needs 🎲(samples := 32, gen := gen_big)
EOF

expect_reject "z06_custom_gen_unknown" "--check-demands" "E_FUZZ_GEN_SOUNDNESS" <<'EOF'
demand x ≥ 0 ∀ (x : Nat) needs 🎲(samples := 8, gen := nonexistent_gen)
EOF

expect_fuzz_ok "z07_enum_record" "fuzzed=1" <<'EOF'
enum Dir { L, R }
type Pos { x : Nat, d : Dir }
def flip_d(d : Dir) → Dir { match d { Dir.L ⇒ Dir.R, Dir.R ⇒ Dir.L } }
demand flip_d(flip_d(p.d)) == p.d ∀ (p : Pos) needs 🎲(samples := 32)
EOF

expect_fuzz_ok "z08_multi_types" "fuzzed=5" <<'EOF'
demand (match o { some(n) ⇒ n ≥ 0, none ⇒ true }) ∀ (o : Option[Nat]) needs 🎲(samples := 16)
demand (xs.length ≥ 0) ∀ (xs : List[Nat]) needs 🎲(samples := 16)
demand (z + 0 == z) ∀ (z : Int) needs 🎲(samples := 16)
demand ((b == true) ∨ (b == false)) ∀ (b : Bool) needs 🎲(samples := 16)
demand (u(v) < 256) ∀ (v : BitVec[8]) needs 🎲(samples := 16)
EOF

# Verify standalone lemmyk2 accepts a valid 96-byte LMEV v1 kind=2 fuzz record and rejects it under --proved-only
python3 - "$TMPDIR/fuzz.lmev" "$TMPDIR/fuzz_bad.lmev" <<'PY'
import sys, struct, hashlib
stmt_h = hashlib.sha256(b"demo_stmt").digest()
gen_h = hashlib.sha256(b"lemmy.gen.Arbitrary.v1").digest()
rec = b"LMEV\x01\x02\x00\x00" + stmt_h + gen_h + struct.pack("<QQQ", 42, 32, 32)
assert len(rec) == 96
open(sys.argv[1], "wb").write(rec)
# Tamper draws_used < samples
bad = b"LMEV\x01\x02\x00\x00" + stmt_h + gen_h + struct.pack("<QQQ", 42, 32, 5)
open(sys.argv[2], "wb").write(bad)
PY

if "$LEMMYK" "$TMPDIR/fuzz.lmev" >/dev/null 2>&1; then
  pass_msg
else
  fail_msg "lemmyk2 rejected valid 96-byte LMEV v1 kind=2 fuzz record"
fi
if "$LEMMYK" --proved-only "$TMPDIR/fuzz.lmev" >/dev/null 2>&1; then
  fail_msg "lemmyk2 --proved-only unexpectedly accepted fuzz record"
else
  pass_msg
fi
if "$LEMMYK" "$TMPDIR/fuzz_bad.lmev" >/dev/null 2>&1; then
  fail_msg "lemmyk2 unexpectedly accepted invalid fuzz record (draws_used < samples)"
else
  pass_msg
fi

echo "[5/5] Performance check (50 kernel-verified theorems)..."

_p50="$TMPDIR/perf50.lemmy"
{
  printf 'enum Op { A, B, C }\n'
  printf 'def enc(o : Op) → Nat { match o { Op.A ⇒ 1, Op.B ⇒ 2, Op.C ⇒ 3 } }\n'
  _i=0
  while [ "$_i" -lt 50 ]; do
    printf 'theorem lem_%s(x : Nat, o : Op) : enc(o) + x + %s == %s + x + enc(o) by { omega }\n' "$_i" "$_i" "$_i"
    _i=$((_i + 1))
  done
} > "$_p50"
_t0="$(date +%s)"
set +e
_out50="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$_p50" 2>&1)"
_rc50=$?
set -e
_t1="$(date +%s)"
_dt=$((_t1 - _t0))
if [ "$_rc50" -ne 0 ] || ! printf '%s\n' "$_out50" | grep -q "evidence verified: 50 artifacts ok"; then
  fail_msg "perf50 failed (rc=$_rc50, ${_dt}s): $_out50"
elif [ "$_dt" -gt 30 ]; then
  fail_msg "perf50 too slow (${_dt}s > 30s)"
else
  echo "  perf50: 50 artifacts ok in ${_dt}s"
  pass_msg
fi

echo "prover_cic.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
