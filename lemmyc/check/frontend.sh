#!/bin/sh
# End-to-end verification suite for the self-hosted `lemmyc` frontend:
# lexer, parser, hygienic form engine, multi-stratum semantic checker,
# prover/tactics/SplitMix64 fuzzer/evidence emission, Core IR lowerer, and CLI.
set -eu

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmyc-fe-check.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT

cd "$ROOT"

echo "[1/5] Checking Bootstrap-Lemmy constraints (zero user form decls in lemmyc/, zero daemon dep in core compiler + store)..."
if grep -rnE '^[[:space:]]*form[[:space:]]+[A-Za-z_]' lemmyc/*.lemmy >/dev/null 2>&1; then
  echo "FAIL: user-defined form declaration found in lemmyc/ (violates §8.4.3 Bootstrap-Lemmy)" >&2
  grep -rnE '^[[:space:]]*form[[:space:]]+[A-Za-z_]' lemmyc/*.lemmy >&2
  exit 1
fi
for f in lemmyc/*.lemmy; do
  case "$(basename "$f")" in
    daemon.lemmy|lemmyd_main.lemmy|lemmy_cli.lemmy|lemmy_main.lemmy|vcs.lemmy|ipc.lemmy) continue ;;
  esac
  if grep -n 'lemmyd' "$f" >/dev/null 2>&1; then
    echo "FAIL: store daemon dependency found in core compiler/store file $f" >&2
    grep -n 'lemmyd' "$f" >&2
    exit 1
  fi
done
echo "PASS: Bootstrap-Lemmy static checks"

echo "[2/5] Resolving shared IR and CIC evidence/kernel interfaces..."
IR_FILE="${LEMMYC_IR_FILE:-}"
if [ -z "$IR_FILE" ]; then
  if [ -f "lemmyc/ir.lemmy" ]; then
    IR_FILE="lemmyc/ir.lemmy"
  else
    git show lemmyc-backends:lemmyc/ir.lemmy > "$TMPDIR/ir.lemmy"
    IR_FILE="$TMPDIR/ir.lemmy"
  fi
fi

EV_FILE="${LEMMYC_EVIDENCE_FILE:-}"
if [ -z "$EV_FILE" ]; then
  if [ -f "lemmyc/evidence.lemmy" ]; then
    EV_FILE="lemmyc/evidence.lemmy"
  else
    git show cic-kernel:lemmyc/evidence.lemmy > "$TMPDIR/evidence.lemmy"
    EV_FILE="$TMPDIR/evidence.lemmy"
  fi
fi

KERN_FILE="${LEMMYC_KERNEL_FILE:-}"
HAS_KERNEL=0
if [ -n "$KERN_FILE" ] && [ -f "$KERN_FILE" ]; then
  HAS_KERNEL=1
elif [ -f "lemmyc/kernel.lemmy" ]; then
  KERN_FILE="lemmyc/kernel.lemmy"
  HAS_KERNEL=1
elif git show cic-kernel:lemmyc/kernel.lemmy > "$TMPDIR/kernel.lemmy" 2>/dev/null; then
  KERN_FILE="$TMPDIR/kernel.lemmy"
  HAS_KERNEL=1
fi

echo "[3/5] Compiling lemmy0d and all lemmyc frontend modules under strict ISO C99 (-Werror)..."
cc -std=c99 -O1 -Wall -Wextra -Werror bootstrap/lemmy0d.c -o "$TMPDIR/lemmy0d"

cat > "$TMPDIR/fe_suite.lemmy" << 'LEMMY_EOF'
; Embedded real-world fixtures and adversarial test cases for lemmyc frontend

def fe_test_stub_read(p : String) → Option[String] {
  if p == "dag_a.lemmy" then some("include \"dag_b.lemmy\"\ninclude \"dag_c.lemmy\"\nexport \"main\" fn @main() → (i32) {\nentry:\n  %v = call @leaf()\n  ret(%v)\n}\n")
  else if p == "dag_b.lemmy" then some("include \"dag_d.lemmy\"\n")
  else if p == "dag_c.lemmy" then some("include \"dag_d.lemmy\"\n")
  else if p == "dag_d.lemmy" then some("fn @leaf() → (i32) {\nentry:\n  ret(42)\n}\n")
  else if p == "cyc_a.lemmy" then some("include \"cyc_b.lemmy\"\n")
  else if p == "cyc_b.lemmy" then some("include \"cyc_a.lemmy\"\n")
  else if p == "tcb_prog.lemmy" then some(
    "extern \"write\" fn @sys_write(%fd : i32, %p : ptr, %n : i64) → (i64)\n" ++
    "capability Out { fn put(%x : i32) → ret() }\n" ++
    "tcb handler @Out.Host() for Out {\n" ++
    "  fn put(%x : i32) → ret() {\n" ++
    "  entry:\n" ++
    "    %n = call @sys_write(1, null, 0)\n" ++
    "    ret()\n" ++
    "  }\n" ++
    "}\n" ++
    "export \"main\" fn @main() → (i32) {\n" ++
    "entry:\n" ++
    "  ret(0)\n" ++
    "}\n")
  else if p == "safe_prog.lemmy" then some(
    "demand fn @ok_add(%a : i32, %b : i32) → ret(%r : i32) / {}\n" ++
    "  meets safe\n" ++
    "fn @ok_add(%a : i32, %b : i32) → ret(%r : i32) / {} {\n" ++
    "entry:\n" ++
    "  %r = add i32 %a, %b\n" ++
    "  ret(%r)\n" ++
    "}\n" ++
    "export \"main\" fn @main() → (i32) {\n" ++
    "entry:\n" ++
    "  %r = call @ok_add(2, 3)\n" ++
    "  ret(%r)\n" ++
    "}\n")
  else if p == "sorry_prog.lemmy" then some(
    "theorem t_sorry(x : Nat) : x == x + 1 by { sorry(\"pending\") }\n")
  else if p == "warn_prog.lemmy" then some(
    "fn @div_warn(%a : i32, %b : i32) → ret(%q : i32) / {} {\n" ++
    "entry:\n" ++
    "  %q = udiv i32 %a, %b ⚠️\n" ++
    "  ret(%q)\n" ++
    "}\n" ++
    "export \"main\" fn @main() → (i32) {\n" ++
    "entry:\n" ++
    "  %q = call @div_warn(10, 2)\n" ++
    "  ret(%q)\n" ++
    "}\n")
  else if p == "lower_prog.lemmy" then some(
    "fn @kernel(%x : i32) → (i32) {\n" ++
    "entry:\n" ++
    "  %r = add i32 %x, 1\n" ++
    "  ret(%r)\n" ++
    "}\n" ++
    "global @shader_spv : ByteSlice const =\n" ++
    "  lower @kernel\n" ++
    "    handle Gpu.Workgroup by @workgroup(64, 1, 1)\n" ++
    "    to SpirV { int64 := false, float64 := false, opt := .O2 }\n" ++
    "export \"main\" fn @main() → (i32) {\n" ++
    "entry:\n" ++
    "  ret(0)\n" ++
    "}\n")
  else if p == "lower_cycle.lemmy" then some(
    "fn @k_cyc() → (i32) {\n" ++
    "entry:\n" ++
    "  %p = addr @g_cyc\n" ++
    "  ret(0)\n" ++
    "}\n" ++
    "global @g_cyc : ByteSlice const = lower @k_cyc to X86_64 { opt := .O1 }\n")
  else if p == "bad_syntax.lemmy" then some("fn @broken( %x : ) → {\n")
  else none
}

def fe_test_stub_read_bytes(p : String) → Option[List[Nat]] {
  none
}

def fe_test_stub_compile(m : IrModule, opts : BuildOpts) → CompileResult {
  CompileResult.Ok([127, 69, 76, 70, 2, 1, 1, 0], ["stub_backend"])
}

def fe_expect_prover_reject(label : String, src : String) → Option[String] {
  let rd = fun (p : String) ⇒ if p == "neg.lemmy" then some(src) else none
  let r = cli_run_pipeline(
    ["--check-demands", "--verify-evidence", "neg.lemmy"],
    rd, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r.exit_code == 0 {
    return some("FAIL: prover accepted unsound case: " ++ label)
  }
  none
}

def fe_expect_cic_ok(label : String, src : String) → Option[String] {
  let rd = fun (p : String) ⇒ if p == "pos.lemmy" then some(src) else none
  let r = cli_run_pipeline(
    ["--check-demands", "--verify-evidence", "pos.lemmy"],
    rd, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r.exit_code ≠ 0 {
    return some("FAIL: valid CIC proof rejected (" ++ label ++ "): " ++ r.stderr_text)
  }
  none
}

def fe_expect_check_err(label : String, expected_code : String, src : String) → Option[String] {
  let af = match parse_file(label ++ ".lemmy", src) {
    Result.Ok(f)   ⇒ f
    Result.Err(ds) ⇒ return some("PARSE FAIL in neg test " ++ label ++ ": " ++ ast_diag_format(ds[0]))
  }
  let exp = match frm_expand_files([af]) {
    Result.Ok((efs, _)) ⇒ efs
    Result.Err(ds)      ⇒ return some("FORM FAIL in neg test " ++ label ++ ": " ++ ast_diag_format(ds[0]))
  }
  match chk_program(exp, 64) {
    Result.Ok(_)  ⇒ some("FAIL: checker accepted invalid case: " ++ label)
    Result.Err(ds) ⇒ {
      let has_code = ds.any(fun (d : Diag) ⇒ d.code == expected_code)
      if has_code then none
      else some("FAIL: checker rejected " ++ label ++ " with wrong code " ++ ds[0].code ++ " (expected " ++ expected_code ++ ")")
    }
  }
}

def fe_run_suite(
  ast_demand_src      : String,
  fill_machine_src    : String,
  fill_refinement_src : String,
  emit_fill_src       : String
) → String {
  ; --- 1. Lexer tests ---
  let lex_src =
    "⚓docs/spec/01-core.md#11-syntax\n" ++
    "; current note\n;! due note\n; \\!literal bang\n" ++
    "global @s : [4 × i8] const = \"else\"\n" ++
    "global @b : i32 const = 0\n" ++
    "let raw = \"\"\"\nhello\nworld\"\"\"\n" ++
    "form myf ((x : Expr)),* : Elab Unit := ⚠\n"
  let lr = match lex_scan_file("lex.lemmy", String.toBytes(lex_src)) {
    Result.Ok(r)   ⇒ r
    Result.Err(ds) ⇒ return "FAIL lex: " ++ ast_diag_format(ds[0])
  }
  if lr.notes.length ≠ 3 ∨ lr.notes[0].kind ≠ NoteKind.Current ∨ lr.notes[1].kind ≠ NoteKind.Due ∨ lr.notes[2].text ≠ "!literal bang" {
    return "FAIL lex notes"
  }
  if lr.anchors.length ≠ 1 ∨ lr.anchors[0].target ≠ "docs/spec/01-core.md#11-syntax" {
    return "FAIL lex anchors"
  }
  match lex_read_syn_trees("lex.lemmy", lr.effective_toks) {
    Result.Err(_) ⇒ return "FAIL lex delim reader"
    Result.Ok(_)  ⇒ { }
  }
  let bad_delim = match lex_scan_file("bad.lemmy", String.toBytes("( { ) }")) {
    Result.Ok(r)  ⇒ r
    Result.Err(_) ⇒ return "FAIL bad delim lex"
  }
  match lex_read_syn_trees("bad.lemmy", bad_delim.effective_toks) {
    Result.Ok(_)  ⇒ return "FAIL mismatched delim not rejected"
    Result.Err(_) ⇒ { }
  }

  ; --- 2. Parser tests on real contract & spec example files ---
  match parse_file("lemmyi/ast.demand", ast_demand_src) {
    Result.Err(ds) ⇒ return "FAIL parse lemmyi/ast.demand: " ++ ast_diag_format(ds[0])
    Result.Ok(af)  ⇒ if af.decls.length < 20 { return "FAIL ast.demand decl count too small" }
  }
  match parse_file("fill-machine.lemmy", fill_machine_src) {
    Result.Err(ds) ⇒ return "FAIL parse fill-machine.lemmy: " ++ ast_diag_format(ds[0])
    Result.Ok(af)  ⇒ if af.decls.length < 3 { return "FAIL fill-machine decl count" }
  }
  match parse_file("fill-refinement.lemmy", fill_refinement_src) {
    Result.Err(ds) ⇒ return "FAIL parse fill-refinement.lemmy: " ++ ast_diag_format(ds[0])
    Result.Ok(af)  ⇒ if af.decls.length < 10 { return "FAIL fill-refinement decl count" }
  }
  match parse_file("emit-fill.lemmy", emit_fill_src) {
    Result.Err(ds) ⇒ return "FAIL parse emit-fill.lemmy: " ++ ast_diag_format(ds[0])
    Result.Ok(af)  ⇒ if af.decls.length < 1 { return "FAIL emit-fill decl count" }
  }

  ; --- 3. Form engine tests (standard eval/if/while/for/defer + user form + hygiene + apply_spec) ---
  let form_src =
    "fn @eval_fn(%a : i32, %b : i32) → ret(%r : i32) / {} {\n" ++
    "entry:\n" ++
    "  %r = eval (%a + %b) * 2\n" ++
    "  ret(%r)\n" ++
    "}\n"
  let form_af = match parse_file("forms.lemmy", form_src) {
    Result.Ok(f)   ⇒ f
    Result.Err(ds) ⇒ return "FAIL parse forms test: " ++ ast_diag_format(ds[0])
  }
  match frm_expand_file(form_af) {
    Result.Err(ds) ⇒ return "FAIL expand eval form: " ++ ast_diag_format(ds[0])
    Result.Ok(_)   ⇒ { }
  }
  let user_form_src =
    "form twice (x : Expr) : Elab Expr := x\n" ++
    "def use_twice(v : Nat) → Nat {\n" ++
    "  twice v\n" ++
    "}\n"
  match parse_file("uform.lemmy", user_form_src) {
    Result.Err(ds) ⇒ return "FAIL parse user form: " ++ ast_diag_format(ds[0])
    Result.Ok(uf)  ⇒ {
      match frm_expand_file(uf) {
        Result.Err(ds) ⇒ return "FAIL expand user form: " ++ ast_diag_format(ds[0])
        Result.Ok(_)   ⇒ { }
      }
    }
  }
  ; apply_spec unification test
  let sp0 = span_zero("as.lemmy")
  let t_x = AstTerm.Ident("x", sp0)
  let t_42 = AstTerm.IntLit("42", sp0)
  let thm_body = AstTerm.Binary("==", t_x, t_x, sp0)
  let goal_eq = AstTerm.Binary("==", t_42, t_42, sp0)
  match frm_apply_spec_unify([("x", AstTerm.Ident("Nat", sp0))], thm_body, goal_eq) {
    Result.Err(m) ⇒ return "FAIL apply_spec_unify: " ++ m
    Result.Ok((subs, _)) ⇒ {
      match Map.lookup(subs, "x") {
        none ⇒ return "FAIL apply_spec_unify missing binding for x"
        some(_) ⇒ { }
      }
    }
  }

  ; --- 4. Checker adversarial negative tests (asserting exact diagnostic codes!) ---
  ; 4a. Duplicate class instance (global coherence)
  match fe_expect_check_err("dup_instance", "E_COHERENCE_DUP",
    "class Eq static (T : VType) { eq : T → T → Bool }\n" ++
    "instance Eq[Nat] { eq := fun (a, b) ⇒ a == b }\n" ++
    "instance Eq[Nat] { eq := fun (a, b) ⇒ a == b }\n") {
    some(e) ⇒ return e
    none    ⇒ { }
  }
  ; 4b. TCB primitive outside tcb handler
  match fe_expect_check_err("tcb_outside", "E_TCB_OUTSIDE_HANDLER",
    "fn @bad_fp(%a : f32, %b : f32) → ret(%r : f32) / {} {\n" ++
    "entry:\n" ++
    "  %r = fhw.add f32 %a, %b\n" ++
    "  ret(%r)\n" ++
    "}\n") {
    some(e) ⇒ return e
    none    ⇒ { }
  }
  ; 4c. Re-entrant open on same namespace
  match fe_expect_check_err("reentrant_open", "E_OPEN_REENTRANT",
    "fn @bad_open(%p : ptr) lin (%i : inv N emp) → ret() / {} mask ⊤ {\n" ++
    "entry:\n" ++
    "  dup %i as (%i1, %i2)\n" ++
    "  open %i1 as %r1 {\n" ++
    "    open %i2 as %r2 {\n" ++
    "      atomic.fence seq_cst\n" ++
    "    } close %r2\n" ++
    "  } close %r1\n" ++
    "  ret()\n" ++
    "}\n") {
    some(e) ⇒ return e
    none    ⇒ { }
  }
  ; 4d. Invalid atomic.cmpxchg ordering (release, acquire)
  match fe_expect_check_err("bad_cmpxchg", "E_CMPXCHG_ORD",
    "fn @bad_cas(%p : ptr) → ret(%old : i32, %ok : i1) / {} {\n" ++
    "entry:\n" ++
    "  %old, %ok = atomic.cmpxchg release acquire i32, %p, 0, 1\n" ++
    "  ret(%old, %ok)\n" ++
    "}\n") {
    some(e) ⇒ return e
    none    ⇒ { }
  }
  ; 4e. Aliased mut arguments in shell (@f(mut a, mut a))
  match fe_expect_check_err("mut_alias", "E_MUT_ALIAS",
    "shell @swap(mut x : Nat, mut y : Nat) → Unit / {} { return }\n" ++
    "shell @caller() → Unit / {} {\n" ++
    "  var a : Nat = 1\n" ++
    "  @swap(mut a, mut a)\n" ++
    "}\n") {
    some(e) ⇒ return e
    none    ⇒ { }
  }
  ; 4f. Generic resource R[i16] ended by bare @drop
  match fe_expect_check_err("bad_res_bare", "E_RES_TARGET_BARE_GENERIC",
    "demand fn @drop static (T : MType) (%p : ptr) → ret() / {}\n" ++
    "resource R static (T : MType) (%p : ptr) := emp ends by @drop\n") {
    some(e) ⇒ return e
    none    ⇒ { }
  }
  ; 4g. Pure def using trap / ⚠️
  match fe_expect_check_err("def_warn", "E_DEF_WARN_FORBIDDEN",
    "def bad_pure(x : Nat) → Nat {\n" ++
    "  assert x > 0 ⚠️\n" ++
    "  x\n" ++
    "}\n") {
    some(e) ⇒ return e
    none    ⇒ { }
  }

  ; --- 5. End-to-end CLI pipeline tests (DAG, --emit-core, --audit-tcb, --deny, lower, zero partial output) ---
  ; 5a. Diamond DAG include -> --emit-core -o out.core
  let r_dag = cli_run_pipeline(
    ["--emit-core", "--trust=mebro", "-o", "out.core", "dag_a.lemmy"],
    fe_test_stub_read, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_dag.exit_code ≠ 0 { return "FAIL cli dag emit-core: " ++ r_dag.stderr_text }
  match r_dag.out_file {
    none ⇒ return "FAIL cli dag missing out_file"
    some((op, bs)) ⇒ if op ≠ "out.core" ∨ bs.length == 0 { return "FAIL cli dag empty out_file" }
  }

  ; 5b. Cyclic include -> exit 1 AND ZERO partial output!
  let r_cyc = cli_run_pipeline(
    ["-o", "should_not_exist.o", "cyc_a.lemmy"],
    fe_test_stub_read, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_cyc.exit_code ≠ 1 { return "FAIL cli cycle wrong exit: " ++ ast_int_to_string(r_cyc.exit_code) }
  match r_cyc.out_file {
    some(_) ⇒ return "FAIL cli cycle produced partial output!"
    none    ⇒ { }
  }

  ; 5c. Syntax error -> exit 5 AND ZERO partial output!
  let r_syn = cli_run_pipeline(
    ["-o", "should_not_exist.o", "bad_syntax.lemmy"],
    fe_test_stub_read, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_syn.exit_code ≠ 5 { return "FAIL cli bad syntax wrong exit: " ++ ast_int_to_string(r_syn.exit_code) }
  match r_syn.out_file {
    some(_) ⇒ return "FAIL cli bad syntax produced partial output!"
    none    ⇒ { }
  }

  ; 5d. --audit-tcb prints TCB Audit Manifest
  let r_tcb = cli_run_pipeline(
    ["--audit-tcb", "tcb_prog.lemmy"],
    fe_test_stub_read, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_tcb.exit_code ≠ 0 { return "FAIL cli audit-tcb: " ++ r_tcb.stderr_text }
  if String.toBytes(r_tcb.stdout_text).length == 0 { return "FAIL cli audit-tcb empty stdout" }

  ; 5e. meets safe rejects --trust=mebro (exit 8) and --facts=any
  let r_safe_ok = cli_run_pipeline(
    ["--trust=verified", "--facts=proved", "--check-demands", "--verify-evidence", "safe_prog.lemmy"],
    fe_test_stub_read, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_safe_ok.exit_code ≠ 0 { return "FAIL cli safe_prog ok: " ++ r_safe_ok.stderr_text }
  let r_safe_bad = cli_run_pipeline(
    ["--trust=mebro", "-o", "no.o", "safe_prog.lemmy"],
    fe_test_stub_read, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_safe_bad.exit_code ≠ 8 { return "FAIL meets safe bad trust wrong exit: " ++ ast_int_to_string(r_safe_bad.exit_code) }
  match r_safe_bad.out_file {
    some(_) ⇒ return "FAIL meets safe bad trust produced partial output!"
    none    ⇒ { }
  }

  ; 5f. --deny=sorry and --deny=checked block sorry and ⚠️ at prover stage (exit 8!)
  let r_deny_s = cli_run_pipeline(
    ["--deny=sorry", "--check-demands", "sorry_prog.lemmy"],
    fe_test_stub_read, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_deny_s.exit_code ≠ 8 { return "FAIL --deny=sorry wrong exit: " ++ ast_int_to_string(r_deny_s.exit_code) ++ " " ++ r_deny_s.stderr_text }
  let r_deny_w = cli_run_pipeline(
    ["--deny=checked", "-o", "no.o", "warn_prog.lemmy"],
    fe_test_stub_read, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_deny_w.exit_code ≠ 8 { return "FAIL --deny=checked wrong exit: " ++ ast_int_to_string(r_deny_w.exit_code) ++ " " ++ r_deny_w.stderr_text }
  match r_deny_w.out_file {
    some(_) ⇒ return "FAIL --deny=checked produced partial output!"
    none    ⇒ { }
  }

  ; 5g. In-language `lower` -> ByteSlice + cyclic `lower` rejected (exit 9!)
  let r_low = cli_run_pipeline(
    ["--emit-core", "--trust=mebro", "-o", "lowered.core", "lower_prog.lemmy"],
    fe_test_stub_read, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_low.exit_code ≠ 0 { return "FAIL cli lower_prog: " ++ r_low.stderr_text }
  let r_lcyc = cli_run_pipeline(
    ["--emit-core", "--trust=mebro", "-o", "no.core", "lower_cycle.lemmy"],
    fe_test_stub_read, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_lcyc.exit_code ≠ 9 { return "FAIL cli cyclic lower wrong exit: " ++ ast_int_to_string(r_lcyc.exit_code) ++ " " ++ r_lcyc.stderr_text }
  match r_lcyc.out_file {
    some(_) ⇒ return "FAIL cli cyclic lower produced partial output!"
    none    ⇒ { }
  }

  ; 5h. Prover: omega + congruence closure + bv_decide + SplitMix64 fuzz + refutation + unreachable-generator + LMEV v1
  let ui = AstTerm.Call(AstTerm.Ident("u", sp0), [AstArg { is_mut := false, expr := AstTerm.Ssa("%i", sp0), span := sp0 }], sp0)
  let un = AstTerm.Call(AstTerm.Ident("u", sp0), [AstArg { is_mut := false, expr := AstTerm.Ssa("%n", sp0), span := sp0 }], sp0)
  let obl_om = CheckObligation {
    id := 10, owner_sym := "@fill", kind := CheckObligationKind.OverflowObl,
    ctx_binders := [], hyps := [AstTerm.Binary("<", ui, un, sp0)],
    goal := AstTerm.Binary("≤", AstTerm.Binary("+", ui, AstTerm.IntLit("1", sp0), sp0), un, sp0),
    evidence := AstEvidence.Auto, span := sp0, needs_ground := true, block_label := "write", instr_idx := 2
  }
  let obl_fz = CheckObligation {
    id := 11, owner_sym := "@fz", kind := CheckObligationKind.DemandPropObl,
    ctx_binders := [("x", AstTerm.Ident("Nat", sp0))], hyps := [],
    goal := AstTerm.Binary("==", AstTerm.Binary("+", t_x, AstTerm.IntLit("0", sp0), sp0), t_x, sp0),
    evidence := AstEvidence.Fuzz([AstFuzzOpt.Samples(AstTerm.IntLit("32", sp0))]),
    span := sp0, needs_ground := false, block_label := "", instr_idx := 0
  }
  let chk_p = CheckedProgram {
    files := [], decls := [], fn_infos := [], specializations := [],
    obligations := [obl_om, obl_fz], pre_facts := [],
    tcb_manifest := TcbAuditManifest { entries := [] }, ptr_width := 64
  }
  let pr_ok = match prv_verify_program(chk_p, cli_deny_none()) {
    Result.Ok(r)   ⇒ r
    Result.Err(ds) ⇒ return "FAIL prover suite: " ++ ast_diag_format(ds[0])
  }
  if pr_ok.evidence_blobs.length ≠ 2 ∨ pr_ok.evidence_blobs[1].bytes.length ≠ 96 {
    return "FAIL prover LMEV v1 blobs"
  }
  let obl_refute = CheckObligation {
    id := 12, owner_sym := "@ref", kind := CheckObligationKind.DemandPropObl,
    ctx_binders := [("x", AstTerm.Ident("Nat", sp0))], hyps := [],
    goal := AstTerm.Binary("<", t_x, AstTerm.IntLit("5", sp0), sp0),
    evidence := AstEvidence.Fuzz([AstFuzzOpt.Samples(AstTerm.IntLit("16", sp0))]),
    span := sp0, needs_ground := false, block_label := "", instr_idx := 0
  }
  match prv_verify_program({ chk_p with obligations := [obl_refute] }, cli_deny_none()) {
    Result.Ok(_)  ⇒ return "FAIL prover refutation did not fail"
    Result.Err(_) ⇒ { }
  }
  let obl_unr = CheckObligation {
    id := 13, owner_sym := "@unr", kind := CheckObligationKind.DemandPropObl,
    ctx_binders := [("x", AstTerm.Ident("Nat", sp0))],
    hyps := [AstTerm.Binary("<", t_x, AstTerm.IntLit("0", sp0), sp0)],
    goal := AstTerm.BoolLit(true, sp0),
    evidence := AstEvidence.Fuzz([AstFuzzOpt.Samples(AstTerm.IntLit("4", sp0))]),
    span := sp0, needs_ground := false, block_label := "", instr_idx := 0
  }
  match prv_verify_program({ chk_p with obligations := [obl_unr] }, cli_deny_none()) {
    Result.Ok(_)   ⇒ return "FAIL unreachable-generator did not fail"
    Result.Err(ds) ⇒ if ds[0].code ≠ "E_UNREACHABLE_GENERATOR" { return "FAIL unreachable code: " ++ ds[0].code }
  }
  ; Verify obl_om CIC proof + obl_fz Fuzz record against real expected stmt_hash AND reject tampered hash!
  let exp_om_h = prv_obl_expected_stmt_hash(chk_p, obl_om)
  match fe_test_stub_verify_ev(pr_ok.evidence_blobs[0].bytes, some(exp_om_h)) {
    Result.Err(m) ⇒ return "FAIL obl_om real CIC verify: " ++ m
    Result.Ok(_)  ⇒ { }
  }
  let bad_om_h = [if exp_om_h[0] == 0 then 1 else 0] ++ exp_om_h.slice(1, exp_om_h.length)
  match fe_test_stub_verify_ev(pr_ok.evidence_blobs[0].bytes, some(bad_om_h)) {
    Result.Ok(_)  ⇒ return "FAIL obl_om accepted tampered stmt_hash!"
    Result.Err(_) ⇒ { }
  }

  ; --- 6. Prover soundness & include-scanner regressions (all 9 #48 classes) ---
  ; 6a. `by <term>` must not assume unchecked term as hypothesis
  match fe_expect_prover_reject("by_false", "theorem f1() : 1 == 2 by false\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("by_goal", "theorem f1b() : 1 == 2 by (1 == 2)\n") { some(e) ⇒ return e, none ⇒ { } }
  ; 6b. `exact <tm>` must not close goal with itself or unrelated hypothesis
  match fe_expect_prover_reject("exact_self", "theorem f2() : 1 == 2 by { exact (1 == 2) }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("exact_unrel", "theorem f2b() : 0 == 0 → 1 == 2 by {\n  intro h\n  exact h\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  ; 6c. `bv_decide` must not wrap Nat/Int/i64 mod 2 or 2^64 mod 2^64; `omega` must not assume untruncated Nat sub
  match fe_expect_prover_reject("bv_nat", "theorem f3(x : Nat) : x + x == 0 by auto\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bv_int", "theorem f3b(x : Int) : x + x == 0 by auto\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bv_i64", "theorem f3c(x : i64) : x + x == 0 by auto\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bv_2pow64", "theorem f3d() : 18446744073709551616 == 0 by auto\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("nat_sub", "theorem f3e(x : Nat) : x - 1 < x by auto\n") { some(e) ⇒ return e, none ⇒ { } }
  ; 6d. Non-exhaustive `cases` and missing-base-case `induction`
  match fe_expect_prover_reject("nonexh_cases", "theorem f4(b : Bool) : b == true by { cases b { true ⇒ { simp } } }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("ind_no_base_list", "theorem f4b(xs : List[Nat]) : 1 == 2 by { induction xs { h :: t ⇒ { exact ih } } }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("ind_no_base_nat", "theorem f4c(n : Nat) : 1 == 2 by { induction n { succ(k) ⇒ { exact ih } } }\n") { some(e) ⇒ return e, none ⇒ { } }
  ; 6e. Disconnected / incompatible `calc`
  match fe_expect_prover_reject("calc_disc", "theorem f5() : 1 == 2 by { calc { 0 == 0 by auto } }\n") { some(e) ⇒ return e, none ⇒ { } }
  ; 6f. Linear resource duplication & non-affine drop in `frame`
  match fe_expect_prover_reject("frame_dup", "theorem f6(p : ptr) : p ↦ i32 5 ⊢ p ↦ i32 5 ∗ p ↦ i32 5 by { frame }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("frame_drop", "theorem f6b(p : ptr) : p ↦ i32 5 ⊢ emp by { frame }\n") { some(e) ⇒ return e, none ⇒ { } }
  ; 6g. Recursive `grounded` tainting across `apply_spec`/`exact` + cyclic theorem rejection
  let src_g =
    "theorem bad_ax() : 1 == 2 by sorry(\"assumed\")\n" ++
    "theorem derived() : 1 == 2 by { apply_spec bad_ax }\n" ++
    "theorem derived2() : 1 == 2 by { exact derived }\n"
  let af_g = match parse_file("g.lemmy", src_g) { Result.Ok(f) ⇒ f, Result.Err(ds) ⇒ return "FAIL parse_g: " ++ ast_diag_format(ds[0]) }
  let chk_g = match chk_program([af_g], 64) { Result.Ok(c) ⇒ c, Result.Err(ds) ⇒ return "FAIL chk_g: " ++ ast_diag_format(ds[0]) }
  let rep_g = match prv_verify_program(chk_g, cli_deny_none()) { Result.Ok(r) ⇒ r, Result.Err(ds) ⇒ return "FAIL prv_g: " ++ ast_diag_format(ds[0]) }
  if ("bad_ax" ∈ rep_g.grounded_syms) ∨ ("derived" ∈ rep_g.grounded_syms) ∨ ("derived2" ∈ rep_g.grounded_syms) {
    return "FAIL recursive grounded tainting broken"
  }
  if rep_g.obl_results.any(fun (r : PrvOblResult) ⇒ r.grounded) ∨ rep_g.evidence_blobs.length ≠ 0 {
    return "FAIL sorry-tainted theorem marked grounded or emitted CIC blob"
  }
  match fe_expect_prover_reject("cyc_thms", "theorem ca() : 1 == 2 by cb\ntheorem cb() : 1 == 2 by ca\n") { some(e) ⇒ return e, none ⇒ { } }
  ; 6h. Include scanner depth & trailing-token checks
  match io_scan_includes("body_inc.lemmy", "def f() → Nat {\n  let x = 1\n  include \"does_not_exist.lemmy\"\n  x\n}\n") {
    Result.Err(ds) ⇒ return "FAIL io body_inc: " ++ ast_diag_format(ds[0])
    Result.Ok(xs)  ⇒ if xs.length ≠ 0 { return "FAIL spurious include inside body" }
  }
  match io_scan_includes("trail_inc.lemmy", "include \"a.lemmy\" + \"b\"\n") {
    Result.Err(ds) ⇒ return "FAIL io trail_inc: " ++ ast_diag_format(ds[0])
    Result.Ok(xs)  ⇒ if xs.length ≠ 0 { return "FAIL spurious include with trailing tokens" }
  }
  ; 6i. Real zero-axiom CIC proof elaboration verified by `lemmyk` with expected stmt_hash!
  match fe_expect_cic_ok("cic_prop", "theorem p1(P : Prop, Q : Prop) : P ∧ Q → Q ∧ P by auto\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_ring", "theorem p2(x : Nat, y : Nat, z : Nat) : (x + y) + z == z + (y + x) by auto\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_farkas", "theorem p3(a : Nat, b : Nat, c : Nat) : a < b → a + c < b + c by auto\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_calc", "theorem p4(x : Nat, y : Nat, z : Nat) : x ≤ y → y ≤ z → x ≤ z by {\n  intro h1 h2\n  calc {\n    x ≤ y by exact h1\n    _ ≤ z by exact h2\n  }\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_bv_bool", "theorem p5(a : Bool, b : Bool) : ¬(a ∧ b) ↔ (¬a ∨ ¬b) by bv_decide\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_frame", "theorem p6(p : ptr, q : ptr) : p ↦ i32 5 ∗ q ↦ i32 6 ⊢ q ↦ i32 6 ∗ p ↦ i32 5 by { frame }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_chain", "theorem b_t() : 2 + 3 == 5 by auto\ntheorem c_t() : 2 + 3 == 5 by { apply_spec b_t }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_def", "def dbl(x : Nat) → Nat { x + x }\ntheorem d_t(x : Nat) : dbl(x) == x + x by { simp [dbl] }\n") { some(e) ⇒ return e, none ⇒ { } }

  ; --- 6j. Round-2 soundness regressions (all 5 #68 classes + positive Int/Exists/Opaque CIC) ---
  ; E1 & E2: Nat theorem applied to Int via exact / apply_spec / bare apply_spec
  match fe_expect_prover_reject("int_as_nat_exact",
    "theorem nat_ge0(n : Nat) : n ≥ 0 by { omega }\n" ++
    "theorem int_ge0(x : Int) : x ≥ 0 by { exact nat_ge0(x) }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("int_as_nat_apply_spec",
    "theorem nat_ge0(n : Nat) : n ≥ 0 by { omega }\n" ++
    "theorem int_ge0(x : Int) : x ≥ 0 by { apply_spec nat_ge0(x) }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("int_as_nat_bare_apply_spec",
    "theorem nat_ge0(n : Nat) : n ≥ 0 by { omega }\n" ++
    "theorem int_ge0(x : Int) : x ≥ 0 by { apply_spec nat_ge0 }\n") { some(e) ⇒ return e, none ⇒ { } }
  ; E3: User-defined `def u` / `opaque def u` / `u(x : Int)` must NEVER be hijacked as non-negative Nat
  match fe_expect_prover_reject("user_def_u",
    "def u(x : Int) → Int { 0 - 1 }\n" ++
    "theorem u_ge0(x : Int) : u(x) ≥ 0 by { omega }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("opaque_def_u",
    "opaque def u(x : Int) → Int { 0 - 1 }\n" ++
    "theorem u_ge0(x : Int) : u(x) ≥ 0 by { omega }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("u_on_int",
    "theorem u_int_ge0(x : Int) : u(x) ≥ 0 by { omega }\n") { some(e) ⇒ return e, none ⇒ { } }
  ; E4: Unchecked Prop parameter (`exfalso(0)`) rejected even under sorry-taint
  match fe_expect_prover_reject("exfalso_zero",
    "theorem exfalso(h : False) : 0 == 1 by { exact False.elim(h) }\n" ++
    "theorem boom() : 0 == 1 by { exact exfalso(0) }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("exfalso_zero_tainted",
    "theorem s_dep() : 0 == 0 by { sorry(\"taint\") }\n" ++
    "theorem exfalso(h : False) : 0 == 1 by { exact False.elim(h) }\n" ++
    "theorem boom() : 0 == 1 by {\n  have _ : 0 == 0 by exact s_dep\n  exact exfalso(0)\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  ; E5: `induction` must generalize dependent hypotheses + not fabricate `x == x + 1` on binder shadowing
  match fe_expect_prover_reject("ind_dep_hyp",
    "theorem ind_boom(x : Nat) : (x == 1) → (0 == 1) by {\n" ++
    "  intro h\n" ++
    "  induction x {\n" ++
    "    zero ⇒ { omega }\n" ++
    "    succ(k) ⇒ { exact ih }\n" ++
    "  }\n" ++
    "}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("ind_dep_hyp_tainted",
    "theorem s_dep() : 0 == 0 by { sorry(\"taint\") }\n" ++
    "theorem ind_boom(x : Nat) : (x == 1) → (0 == 1) by {\n" ++
    "  have _ : 0 == 0 by exact s_dep\n" ++
    "  intro h\n" ++
    "  induction x {\n" ++
    "    zero ⇒ { omega }\n" ++
    "    succ(k) ⇒ { exact ih }\n" ++
    "  }\n" ++
    "}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("cases_shadow",
    "theorem sh_boom(x : Nat) : (x == 0) ∨ (0 == 1) by {\n" ++
    "  cases x {\n" ++
    "    zero ⇒ { omega }\n" ++
    "    succ(x) ⇒ { omega }\n" ++
    "  }\n" ++
    "}\n") { some(e) ⇒ return e, none ⇒ { } }
  ; E6 & E7: `use` witness must match existential binder type (reject `-1 : Nat` and `0 : False`)
  match fe_expect_prover_reject("use_neg_nat",
    "theorem neg_nat_ex() : ∃ (n : Nat), n < 0 by {\n  use -1\n  omega\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("use_neg_nat_tainted",
    "theorem s_dep() : 0 == 0 by { sorry(\"taint\") }\n" ++
    "theorem neg_nat_ex() : ∃ (n : Nat), n < 0 by {\n  have _ : 0 == 0 by exact s_dep\n  use -1\n  omega\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("use_zero_false",
    "theorem false_ex() : ∃ (h : False), 0 == 0 by {\n  use 0\n  exact rfl\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("use_zero_false_tainted",
    "theorem s_dep() : 0 == 0 by { sorry(\"taint\") }\n" ++
    "theorem false_ex() : ∃ (h : False), 0 == 0 by {\n  have _ : 0 == 0 by exact s_dep\n  use 0\n  exact rfl\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  ; Positive real-`lemmyk` CIC proofs for Int, Exists, False.elim, and opaque user types
  match fe_expect_cic_ok("cic_int_trans",
    "theorem int_tr(a : Int, b : Int, c : Int) : a ≤ b → b ≤ c → a ≤ c by {\n" ++
    "  intro h1 h2\n" ++
    "  calc {\n" ++
    "    a ≤ b by exact h1\n" ++
    "    _ ≤ c by exact h2\n" ++
    "  }\n" ++
    "}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_int_sub_neg",
    "theorem int_neg() : (0 - 1) < 0 by { omega }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_int_lit_neg",
    "theorem int_neg2() : -1 < 0 by { omega }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_exists_nat",
    "theorem ex_n() : ∃ (n : Nat), n == 0 by {\n  use 0\n  exact rfl\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_exists_int",
    "theorem ex_i() : ∃ (x : Int), x < 0 by {\n  use -1\n  omega\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_exfalso_ok",
    "theorem ef(h : False) : 0 == 1 by { exact False.elim(h) }\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_cic_ok("cic_opaque_ty",
    "type OpaqueTok { v : Nat }\n" ++
    "theorem oq_eq(a : OpaqueTok) : a == a by { exact rfl }\n") { some(e) ⇒ return e, none ⇒ { } }

  ; --- 7. Stage-4 self-hosting regressions (forms in SSA, decreases, runtime_core, HL lowering) ---
  ; 7a. User-defined form inside SSA operands, eval, call, and ret
  let ssa_uform_src =
    "form id_e (x : Expr) : Elab Expr := x\n" ++
    "fn @helper(%x : i32) → ret(%r : i32) / {} {\n" ++
    "entry:\n" ++
    "  ret((id_e %x))\n" ++
    "}\n" ++
    "export \"main\" fn @main() → ret(%r : i32) / {} {\n" ++
    "entry:\n" ++
    "  %a = add i32 (id_e 40), 2\n" ++
    "  %b = call @helper((id_e 7))\n" ++
    "  %c = eval (id_e 40) + 2\n" ++
    "  ret(%a)\n" ++
    "}\n"
  let rd_uf = fun (p : String) ⇒ if p == "uf_ssa.lemmy" then some(ssa_uform_src) else none
  let r_uf = cli_run_pipeline(
    ["--emit-core", "--trust=mebro", "-o", "uf_ssa.core", "uf_ssa.lemmy"],
    rd_uf, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_uf.exit_code ≠ 0 { return "FAIL user-form SSA emit-core: " ++ r_uf.stderr_text }
  match r_uf.out_file {
    none ⇒ return "FAIL user-form SSA missing out_file"
    some((_, ubs)) ⇒ {
      let utxt = String.fromBytes(ubs)
      let want = String.toBytes("%a = add i32 40, 2")
      var found_add = false
      if ubs.length ≥ want.length {
        for i in 0 .. (ubs.length - want.length + 1) {
          var ok = true
          for j in 0 .. want.length {
            if ubs[i + j] ≠ want[j] { ok = false }
          }
          if ok { found_add = true }
        }
      }
      if ¬found_add { return "FAIL user-form SSA did not expand to 'add i32 40, 2': " ++ utxt }
    }
  }

  ; 7b. Sound decreases & shell Alloc negative regressions (incl. #142 signed Int & mut-record holes)
  match fe_expect_prover_reject("bad_dec_loop",
    "def bad_loop(n : Nat) → Nat\n  decreases n\n{\n  bad_loop(n)\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bad_dec_unguarded_sub",
    "def bad_sub(n : Nat) → Nat\n  decreases n\n{\n  bad_sub(n - 1)\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bad_dec_inc",
    "def bad_inc(n : Nat) → Nat\n  decreases n\n{\n  bad_inc(n + 1)\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bad_dec_signed_int",
    "def bad_int(x : Int) → Int\n  decreases x\n{\n  if x ≠ 0 then bad_int(x - 1) else 0\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bad_dec_mut_dummy",
    "type St { pos : Nat, dummy : Nat, len : Nat }\n" ++
    "def bad_mut(mut s : St) → Nat\n  decreases (if s.len > s.pos then s.len - s.pos else 0)\n{\n  s.dummy = 1\n  bad_mut(mut s)\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bad_dec_mut_sub",
    "type St { pos : Nat, dummy : Nat, len : Nat }\n" ++
    "def bad_mut_sub(mut s : St) → Nat\n  decreases (if s.len > s.pos then s.len - s.pos else 0)\n{\n  s.pos = s.pos - 1\n  bad_mut_sub(mut s)\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bad_dec_mut_noop",
    "type St { pos : Nat, dummy : Nat, len : Nat }\n" ++
    "def noop(mut s : St) → Unit {\n  s.dummy = 1\n}\n" ++
    "def bad_mut_noop(mut s : St) → Nat\n  decreases (if s.len > s.pos then s.len - s.pos else 0)\n{\n  noop(mut s)\n  bad_mut_noop(mut s)\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bad_dec_mut_hi_inc",
    "type St { pos : Nat, len : Nat }\n" ++
    "def bad_mut_hi(mut s : St) → Nat\n  decreases (if s.len > s.pos then s.len - s.pos else 0)\n{\n  s.pos = s.pos + 1\n  s.len = s.len + 1\n  bad_mut_hi(mut s)\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_prover_reject("bad_dec_mut_past_end",
    "type St { pos : Nat, len : Nat }\n" ++
    "def bad_past_end(mut s : St) → Nat\n  decreases (if s.len > s.pos then s.len - s.pos else 0)\n{\n  s.pos = s.pos + 1\n  bad_past_end(mut s)\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_check_err("shell_no_alloc", "E_SHELL_MISSING_ALLOC",
    "shell @mk() → List[Nat] / {} {\n  return [1, 2, 3]\n}\n") { some(e) ⇒ return e, none ⇒ { } }
  match fe_expect_check_err("main_explicit_empty_row", "E_SHELL_MISSING_ALLOC",
    "shell @main(args : List[String]) → Int / {} {\n  let xs = [1, 2]\n  return xs.length\n}\n") { some(e) ⇒ return e, none ⇒ { } }

  ; 7c. Self-contained runtime_core.lemmy checks (64-bit & 32-bit, 0 parse errors; persistent AVL Map/Set + ListBuf)
  let (g64, e64, f64, errs64) = rt_core_emit_runtime_checked(64)
  if errs64.length ≠ 0 ∨ g64.length ≠ 19 ∨ e64.length ≠ 8 ∨ f64.length ≠ 183 {
    return "FAIL runtime_core 64-bit mismatch: errs=" ++ ast_nat_to_string(errs64.length) ++
           " g=" ++ ast_nat_to_string(g64.length) ++ " e=" ++ ast_nat_to_string(e64.length) ++ " f=" ++ ast_nat_to_string(f64.length)
  }
  let (g32, e32, f32, errs32) = rt_core_emit_runtime_checked(32)
  if errs32.length ≠ 0 ∨ g32.length ≠ 19 ∨ e32.length ≠ 8 ∨ f32.length ≠ 183 {
    return "FAIL runtime_core 32-bit mismatch"
  }

  ; 7d. Lowering soundness regressions (const fnptr/ptr, null fnptr, global sym_refs, i32 lits, bridge cap guard, vec warn, Operand.Sym)
  let fp_src =
    "global @g_i32 : i32 const = 7\n" ++
    "fn @good() → ret(%r : i32) / {} {\n" ++
    "entry:\n" ++
    "  ret(42)\n" ++
    "}\n" ++
    "fn @tail(%x : i32) → ret(%r : i32) / {} {\n" ++
    "entry:\n" ++
    "  ret(%x)\n" ++
    "}\n" ++
    "fn @retm1() → ret(%r : i32) / {} {\n" ++
    "entry:\n" ++
    "  ret(-1)\n" ++
    "}\n" ++
    "global @vtbl : [2 × fnptr () → (i32)] const = [@good, @good]\n" ++
    "global @pair : {i32, ptr} const = {1, @g_i32}\n" ++
    "fn @id32(%x : i32) → ret(%r : i32) / {} {\n" ++
    "entry:\n" ++
    "  jmp next(-1)\n" ++
    "next(%y : i32):\n" ++
    "  %z = add i32 %x, %y\n" ++
    "  become @tail(-1)\n" ++
    "}\n" ++
    "export \"main\" fn @main() → ret(%r : i32) / {} {\n" ++
    "entry:\n" ++
    "  %fp = const fnptr () → (i32) @good\n" ++
    "  %gp = const ptr @g_i32\n" ++
    "  %sc = const {i32, i32} {10, 20}\n" ++
    "  %n = call @id32(-1)\n" ++
    "  %v = call.ind () → (i32) %fp()\n" ++
    "  ret(%v)\n" ++
    "}\n"
  let r_fp = cli_run_pipeline(
    ["--emit-core", "--trust=mebro", "-o", "fp.core", "fp.lemmy"],
    fun (p : String) ⇒ if p == "fp.lemmy" then some(fp_src) else none,
    fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_fp.exit_code ≠ 0 { return "FAIL fp emit-core: " ++ r_fp.stderr_text }
  match r_fp.out_file {
    none ⇒ return "FAIL fp missing out_file"
    some((_, fbs)) ⇒ {
      let ftxt = String.fromBytes(fbs)
      if ¬chk_str_contains_sub(ftxt, "%fp = addr @good") { return "FAIL const fnptr @good not lowered to addr: " ++ ftxt }
      if chk_str_contains_sub(ftxt, "const fnptr() → (i32) 0") { return "FAIL const fnptr emitted 0: " ++ ftxt }
      if ¬chk_str_contains_sub(ftxt, "%gp = addr @g_i32") { return "FAIL const ptr @g_i32 not lowered to addr: " ++ ftxt }
      if ¬chk_str_contains_sub(ftxt, "[@good, @good]") { return "FAIL global @vtbl sym_refs dropped: " ++ ftxt }
      if ¬chk_str_contains_sub(ftxt, "{1, @g_i32}") { return "FAIL global @pair sym_ref dropped: " ++ ftxt }
      if ¬chk_str_contains_sub(ftxt, "%sc = const {i32, i32} {10, 20}") { return "FAIL const struct literal zeroed: " ++ ftxt }
      if chk_str_contains_sub(ftxt, "18446744073709551615") { return "FAIL i32 -1 widened to i64: " ++ ftxt }
      if ¬chk_str_contains_sub(ftxt, "become @tail(4294967295)") { return "FAIL i32 become(-1) not wrapped to 32-bit: " ++ ftxt }
      if ¬chk_str_contains_sub(ftxt, "ret(4294967295)") { return "FAIL i32 ret(-1) not wrapped to 32-bit: " ++ ftxt }
      if ¬chk_str_contains_sub(ftxt, "jmp next(4294967295)") { return "FAIL i32 jmp(-1) not wrapped to 32-bit: " ++ ftxt }
      if ¬chk_str_contains_sub(ftxt, "call @id32(4294967295)") { return "FAIL i32 call(-1) not wrapped to 32-bit: " ++ ftxt }
    }
  }
  ; Null fnptr formats as `null` (not integer `0`)
  if low_fmt_val(CoreType.FnPtr(false, [], [CoreType.I32]), Val.Bits(64, 0), 16) ≠ "null" {
    return "FAIL null fnptr did not format as null"
  }
  ; Direct lowerer checks: extractvalue/insertvalue use ir_field_type (not ir_field_offset!), vector udiv ⚠️ reduces via reduce.and, sdiv ⚠️ guards INT_MIN/-1
  let low_env0 = low_build_env_from_decls([], 64)
  let low_acc0 = LowBlockAcc {
    blocks := [], cur_lbl := "entry", cur_ps := [], cur_cold := false, cur_ins := [],
    local_tys := Map.empty[String, CoreType], block_param_tys := Map.empty[String, List[CoreType]],
    ret_tys := [], tmp_id := 0
  }
  let sty_pair = AstTerm.StructType(false, [(AstTerm.Ident("i32", sp0), 0), (AstTerm.Ident("i8", sp0), 0)], sp0)
  let ev_acc = low_lower_ssa_instr(low_env0, low_acc0, AstSsaInstr.Op(
    ["%e1"], "extractvalue", [], [sty_pair], [AstTerm.Ssa("%sc", sp0), AstTerm.IntLit("1", sp0)],
    none, none, [], ast_empty_tail(), sp0))
  match Map.lookup(ev_acc.local_tys, "%e1") {
    some(CoreType.I8) ⇒ { }
    _ ⇒ return "FAIL extractvalue did not resolve field type i8 via ir_field_type"
  }
  let iv_acc = low_lower_ssa_instr(low_env0, low_acc0, AstSsaInstr.Op(
    ["%sc2"], "insertvalue", [], [sty_pair], [AstTerm.Ssa("%sc", sp0), AstTerm.Unary("-", AstTerm.IntLit("1", sp0), sp0), AstTerm.IntLit("1", sp0)],
    none, none, [], ast_empty_tail(), sp0))
  if iv_acc.cur_ins.length ≠ 1 ∨ ¬chk_str_contains_sub(low_fmt_instr(iv_acc.cur_ins[0]), ", 255, 1") {
    return "FAIL insertvalue did not wrap i8 -1 to 255"
  }
  let warn_tail = { ast_empty_tail() with evidence := AstEvidence.Warn }
  let vd_acc = low_lower_ssa_instr(low_env0, low_acc0, AstSsaInstr.Op(
    ["%q"], "udiv", [], [AstTerm.VecType(AstTerm.IntLit("2", sp0), AstTerm.Ident("i32", sp0), sp0)],
    [AstTerm.Ssa("%a", sp0), AstTerm.Ssa("%b", sp0)], none, none, [], warn_tail, sp0))
  let vd_txt = ast_str_join((vd_acc.blocks ++ [Block { label := vd_acc.cur_lbl, params := [], cold := false, instrs := vd_acc.cur_ins, term := Term.Trap }]).map(fun (b : Block) ⇒
    ast_str_join(b.instrs.map(low_fmt_instr), "\n")), "\n")
  if ¬chk_str_contains_sub(vd_txt, "reduce.and ⟨2 × i1⟩") {
    return "FAIL vec udiv warn missing reduce.and: " ++ vd_txt
  }
  let sd_acc = low_lower_ssa_instr(low_env0, low_acc0, AstSsaInstr.Op(
    ["%q"], "sdiv", [], [AstTerm.Ident("i32", sp0)],
    [AstTerm.Ssa("%a", sp0), AstTerm.Ssa("%b", sp0)], none, none, [], warn_tail, sp0))
  let sd_txt = ast_str_join((sd_acc.blocks ++ [Block { label := sd_acc.cur_lbl, params := [], cold := false, instrs := sd_acc.cur_ins, term := Term.Trap }]).map(fun (b : Block) ⇒
    ast_str_join(b.instrs.map(low_fmt_instr), "\n")), "\n")
  if ¬chk_str_contains_sub(sd_txt, "2147483648") ∨ ¬chk_str_contains_sub(sd_txt, "4294967295") {
    return "FAIL sdiv warn missing INT_MIN/-1 guard: " ++ sd_txt
  }
  ; Bridge capacity lowering uses @rt.to_i64_exact and upper-bound trap guard
  let br_src =
    "fn @empty_k(%dst : ptr, %cap : iptr) ghost (%dbs : List[BitVec[8]]) lin (%o : %dst ↦ [i8] %dbs) → ret(%n : iptr) lin (%out : %dst ↦ [i8] %dbs) / {}\n" ++
    "  ensures u(%n) ≤ u(%cap)\n" ++
    "{\n" ++
    "entry:\n" ++
    "  ret(0) lin (%o)\n" ++
    "}\n" ++
    "fn @scr_k(%buf : ptr, %nb : iptr) → ret(%n : i64) / {} {\n" ++
    "entry:\n" ++
    "  ret(0)\n" ++
    "}\n" ++
    "shell @main(args : List[String]) → Int / { Alloc } {\n" ++
    "  let s = String.buildRaw(args.length, @empty_k)\n" ++
    "  let _ = RawBuf.withScratch(args.length, @scr_k)\n" ++
    "  return s.length\n" ++
    "}\n"
  let r_br = cli_run_pipeline(
    ["--emit-core", "--trust=mebro", "-o", "br.core", "br.lemmy"],
    fun (p : String) ⇒ if p == "br.lemmy" then some(br_src) else none,
    fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r_br.exit_code ≠ 0 { return "FAIL bridge emit-core: " ++ r_br.stderr_text }
  match r_br.out_file {
    none ⇒ return "FAIL bridge missing out_file"
    some((_, bbs)) ⇒ {
      let btxt = String.fromBytes(bbs)
      if ¬chk_str_contains_sub(btxt, "@rt.to_i64_exact") { return "FAIL bridge missing @rt.to_i64_exact" }
      if ¬chk_str_contains_sub(btxt, "72057594037927903") { return "FAIL bridge missing 64-bit cap upper bound" }
    }
  }
  ; low_collect_called_syms preserves Operand.Sym in call.ind
  let ci_fn = FnDecl {
    name := "@caller", export_info := none, inline_hint := InlineHint.Default,
    params := [], results := [CoreType.I32],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [Instr.CallInd(["%r"], false, [], [CoreType.I32], Operand.Sym("@good"), [])],
      term := Term.Ret([Operand.Local("%r")])
    }]
  }
  if ¬("@good" ∈ low_collect_called_syms(ci_fn)) { return "FAIL low_collect_called_syms missed Operand.Sym" }

  "ALL_FRONTEND_TESTS_PASS"
}

def fe_check_inputs_fs(paths : List[String], read_text : String → Option[String]) → String {
  let r = cli_run_pipeline(
    ["--check-demands"] ++ paths,
    read_text, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r.exit_code ≠ 0 {
    return "FAIL inputs " ++ ast_str_join(paths, ",") ++ ": " ++ r.stderr_text
  }
  "OK"
}

def fe_emit_core(src : String) → Result[List[Nat], String] {
  let rd = fun (p : String) ⇒ if p == "e2e.lemmy" then some(src) else none
  let r = cli_run_pipeline(
    ["--emit-core", "--trust=mebro", "-o", "e2e.core", "e2e.lemmy"],
    rd, fe_test_stub_read_bytes, fe_test_stub_compile, fe_test_stub_verify_ev)
  if r.exit_code ≠ 0 {
    return Result.Err("exit=" ++ ast_int_to_string(r.exit_code) ++ " " ++ r.stderr_text)
  }
  match r.out_file {
    some((_, bs)) ⇒ Result.Ok(bs)
    none          ⇒ Result.Err("missing out_file")
  }
}

def fe_compile_hl_x86(src : String, compile_fn : IrModule → BuildOpts → CompileResult) → Result[List[Nat], String] {
  let rd = fun (p : String) ⇒ if p == "hl_e2e.lemmy" then some(src) else none
  let r = cli_run_pipeline(
    ["--target=x86_64", "--trust=mebro", "--standalone", "--opt=O1", "-o", "hl_e2e.o", "hl_e2e.lemmy"],
    rd, fe_test_stub_read_bytes, compile_fn, fe_test_stub_verify_ev)
  if r.exit_code ≠ 0 {
    return Result.Err("exit=" ++ ast_int_to_string(r.exit_code) ++ " " ++ r.stderr_text)
  }
  match r.out_file {
    some((_, bs)) ⇒ Result.Ok(bs)
    none          ⇒ Result.Err("missing out_file")
  }
}
def fe_compile_hl_x86_opt(src : String, opt : String, compile_fn : IrModule → BuildOpts → CompileResult) → Result[List[Nat], String] {
  let rd = fun (p : String) ⇒ if p == "hl_e2e.lemmy" then some(src) else none
  let r = cli_run_pipeline(
    ["--target=x86_64", "--trust=mebro", "--standalone", "--opt=" ++ opt, "-o", "hl_e2e.o", "hl_e2e.lemmy"],
    rd, fe_test_stub_read_bytes, compile_fn, fe_test_stub_verify_ev)
  if r.exit_code ≠ 0 {
    return Result.Err("exit=" ++ ast_int_to_string(r.exit_code) ++ " " ++ r.stderr_text)
  }
  match r.out_file {
    some((_, bs)) ⇒ Result.Ok(bs)
    none          ⇒ Result.Err("missing out_file")
  }
}
LEMMY_EOF

EXTRA_KERN=""
if [ "$HAS_KERNEL" -eq 1 ]; then
  EXTRA_KERN="$KERN_FILE"
  cat > "$TMPDIR/fe_verify_ev.lemmy" << 'VER_EOF'
def fe_test_stub_verify_ev(bs : List[Nat], exp : Option[List[Nat]]) → Result[String, String] {
  match kernel_verify_bytes(bs, exp) {
    KernelVerifyResult.KOk(_)       ⇒ Result.Ok("lemmyk_ok")
    KernelVerifyResult.KErr(_, msg) ⇒ Result.Err(msg)
  }
}
VER_EOF
else
  cat > "$TMPDIR/fe_verify_ev.lemmy" << 'VER_EOF'
def fe_test_stub_verify_ev(bs : List[Nat], exp : Option[List[Nat]]) → Result[String, String] {
  match ev_decode(bs) {
    EvDecodeResult.EvDecOk(art) ⇒ {
      match exp {
        none ⇒ Result.Ok("decoded")
        some(eh) ⇒ {
          let got = match art {
            EvArtifact.EvCic(_, sh) ⇒ sh
            EvArtifact.EvFuzz(rec)  ⇒ rec.stmt_hash
          }
          if got == eh then Result.Ok("decoded") else Result.Err("stmt_hash mismatch")
        }
      }
    }
    EvDecodeResult.EvDecErr(m) ⇒ Result.Err(m)
  }
}
VER_EOF
fi

EXTRA_BE=""
HAS_X86=0
if [ -f "lemmyc/opt.lemmy" ] && [ -f "lemmyc/elf64.lemmy" ] && [ -f "lemmyc/backend_x86_64_o0.lemmy" ] && [ -f "lemmyc/backend_x86_64.lemmy" ] && \
   [ -f "lemmyc/backend_aarch64.lemmy" ] && [ -f "lemmyc/backend_spirv.lemmy" ] && [ -f "lemmyc/backend_wgsl.lemmy" ]; then
  EXTRA_BE="lemmyc/opt.lemmy lemmyc/elf64.lemmy lemmyc/backend_x86_64_o0.lemmy lemmyc/backend_x86_64.lemmy lemmyc/backend_aarch64.lemmy lemmyc/backend_spirv.lemmy lemmyc/backend_wgsl.lemmy"
  HAS_X86=1
fi

"$TMPDIR/lemmy0d" -o "$TMPDIR/fe_gen.c" -h "$TMPDIR/fe_gen.h" \
  "$IR_FILE" $EXTRA_BE "$EV_FILE" $EXTRA_KERN \
  lemmyc/ast.lemmy lemmyc/lex.lemmy lemmyc/io.lemmy \
  lemmyc/parse.lemmy lemmyc/forms.lemmy lemmyc/check.lemmy \
  lemmyc/prover.lemmy lemmyc/runtime_core.lemmy lemmyc/lower_core.lemmy lemmyc/cli.lemmy \
  "$TMPDIR/fe_verify_ev.lemmy" "$TMPDIR/fe_suite.lemmy"

cc -std=c99 -O1 -pedantic -Wall -Wextra -Werror -I. -I"$TMPDIR" -c "$TMPDIR/fe_gen.c" -o "$TMPDIR/fe_gen.o"
echo "PASS: all lemmyc frontend modules compiled cleanly under strict ISO C99 -Werror"

echo "[4/5] Building and running executable end-to-end frontend test harness..."
cat > "$TMPDIR/fe_driver.c" << 'C_EOF'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define LEMMY0D_RT_IMPL
#include "fe_gen.h"

static LemVal load_file_str(const char *path) {
  FILE *f = fopen(path, "rb");
  size_t cap = 4096, len = 0, got;
  char *buf;
  LemVal r;
  if (!f) {
    fprintf(stderr, "unable to open fixture: %s\n", path);
    exit(2);
  }
  buf = (char *)malloc(cap);
  if (!buf) exit(2);
  while ((got = fread(buf + len, 1, cap - len, f)) > 0) {
    len += got;
    if (len == cap) {
      cap *= 2;
      buf = (char *)realloc(buf, cap);
      if (!buf) exit(2);
    }
  }
  fclose(f);
  r = lem_mk_str_n(buf, len);
  free(buf);
  return r;
}

static LemVal cb_read_text(LemVal *env, size_t nargs, const LemVal *args) {
  FILE *f;
  size_t cap = 4096, len = 0, got;
  char *buf;
  LemVal s;
  (void)env;
  if (nargs < 1) return lem_mk_none();
  f = fopen(args[0].v.str.data, "rb");
  if (!f) return lem_mk_none();
  buf = (char *)malloc(cap);
  if (!buf) { fclose(f); return lem_mk_none(); }
  while ((got = fread(buf + len, 1, cap - len, f)) > 0) {
    len += got;
    if (len == cap) {
      cap *= 2;
      buf = (char *)realloc(buf, cap);
      if (!buf) { fclose(f); return lem_mk_none(); }
    }
  }
  fclose(f);
  s = lem_mk_str_n(buf, len);
  free(buf);
  return lem_mk_some(s);
}

#ifdef FE_HAS_X86
static LemVal cb_compile(LemVal *env, size_t nargs, const LemVal *args) {
  (void)env; (void)nargs;
  return lem_fn_compile_module(args[0], args[1]);
}
#endif

int main(int argc, char **argv) {
  if (argc >= 4 && strcmp(argv[1], "--emit-core") == 0) {
    LemVal src = load_file_str(argv[2]);
    LemVal cr = lem_fn_fe_emit_core(src);
    const char *tag = lem_sym_str(cr.v.en->var_sym);
    if (strcmp(tag, "Result.Ok") != 0) {
      fprintf(stderr, "EMIT_CORE_ERR: %s\n", cr.v.en->args[0].v.str.data);
      return 1;
    }
    {
      LemVal bs = cr.v.en->args[0];
      FILE *out = fopen(argv[3], "wb");
      size_t i;
      if (!out) { perror(argv[3]); return 1; }
      for (i = 0; i < bs.v.seq->len; i++) {
        LemVal bv = bs.v.seq->items[i];
        unsigned char b = (unsigned char)(bv.v.big->len ? bv.v.big->limbs[0] : 0u);
        fwrite(&b, 1, 1, out);
      }
      fclose(out);
    }
    return 0;
  }
#ifdef FE_HAS_X86
  if (argc >= 4 && strcmp(argv[1], "--compile-x86") == 0) {
    LemVal src = load_file_str(argv[2]);
    LemVal cr = lem_fn_fe_compile_hl_x86(src, lem_mk_clos(cb_compile, 0, NULL));
    const char *tag = lem_sym_str(cr.v.en->var_sym);
    if (strcmp(tag, "Result.Ok") != 0) {
      fprintf(stderr, "X86_ERR: %s\n", cr.v.en->args[0].v.str.data);
      return 1;
    }
    {
      LemVal bs = cr.v.en->args[0];
      FILE *out = fopen(argv[3], "wb");
      size_t i;
      if (!out) { perror(argv[3]); return 1; }
      for (i = 0; i < bs.v.seq->len; i++) {
        LemVal bv = bs.v.seq->items[i];
        unsigned char b = (unsigned char)(bv.v.big->len ? bv.v.big->limbs[0] : 0u);
        fwrite(&b, 1, 1, out);
      }
      fclose(out);
    }
    return 0;
  }
#endif
#ifdef FE_HAS_X86
  if (argc >= 5 && strcmp(argv[1], "--compile-x86-opt") == 0) {
    LemVal src = load_file_str(argv[3]);
    LemVal cr = lem_fn_fe_compile_hl_x86_opt(src, lem_mk_str_n(argv[2], strlen(argv[2])), lem_mk_clos(cb_compile, 0, NULL));
    const char *tag = lem_sym_str(cr.v.en->var_sym);
    if (strcmp(tag, "Result.Ok") != 0) {
      fprintf(stderr, "X86_ERR: %s\n", cr.v.en->args[0].v.str.data);
      return 1;
    }
    {
      LemVal bs = cr.v.en->args[0];
      FILE *out = fopen(argv[4], "wb");
      size_t i;
      if (!out) { perror(argv[4]); return 1; }
      for (i = 0; i < bs.v.seq->len; i++) {
        LemVal bv = bs.v.seq->items[i];
        unsigned char b = (unsigned char)(bv.v.big->len ? bv.v.big->limbs[0] : 0u);
        fwrite(&b, 1, 1, out);
      }
      fclose(out);
    }
    return 0;
  }
#endif
  {
  LemVal s_ast = load_file_str("lemmyi/ast.demand");
  LemVal s_fm  = load_file_str("docs/spec/examples/fill-machine.lemmy");
  LemVal s_fr  = load_file_str("docs/spec/examples/fill-refinement.lemmy");
  LemVal s_ef  = load_file_str("docs/spec/examples/emit-fill.lemmy");
  LemVal res   = lem_fn_fe_run_suite(s_ast, s_fm, s_fr, s_ef);
  LemVal rd    = lem_mk_clos(cb_read_text, 0, NULL);
  const char *lemmyi_all[8] = {
    "lemmyi/ast.demand", "lemmyi/layout.demand", "lemmyi/ops.demand", "lemmyi/mem.demand",
    "lemmyi/step.demand", "lemmyi/grammar.demand", "lemmyi/store.demand", "lemmyi/lemmyi.demand"
  };
  const char *dags[2] = { "lemmyc/lemmyk_main.lemmy", "lemmyc/main.lemmy" };
  int di;
  printf("%s\n", res.v.str.data);
  if (strcmp(res.v.str.data, "ALL_FRONTEND_TESTS_PASS") != 0) return 1;

  /* Self-hosting check: all 8 lemmyi demand files combined + lemmyk_main + main DAGs */
  {
    LemVal li_items[8];
    LemVal dr;
    for (di = 0; di < 8; di++) li_items[di] = lem_mk_str_n(lemmyi_all[di], strlen(lemmyi_all[di]));
    dr = lem_fn_fe_check_inputs_fs(lem_mk_list(8, li_items), rd);
    printf("COMBINED lemmyi/*.demand (8 files): %s\n", dr.v.str.data);
    if (strcmp(dr.v.str.data, "OK") != 0) return 1;
  }
  for (di = 0; di < 2; di++) {
    LemVal one[1];
    LemVal dr;
    one[0] = lem_mk_str_n(dags[di], strlen(dags[di]));
    dr = lem_fn_fe_check_inputs_fs(lem_mk_list(1, one), rd);
    printf("DAG %s: %s\n", dags[di], dr.v.str.data);
    if (strcmp(dr.v.str.data, "OK") != 0) return 1;
  }

#ifdef FE_HAS_X86
  if (argc >= 3) {
    LemVal hl_src = load_file_str(argv[1]);
    LemVal cr = lem_fn_fe_compile_hl_x86(hl_src, lem_mk_clos(cb_compile, 0, NULL));
    const char *tag = lem_sym_str(cr.v.en->var_sym);
    if (strcmp(tag, "Result.Ok") != 0) {
      fprintf(stderr, "HL_X86_ERR: %s\n", cr.v.en->args[0].v.str.data);
      return 1;
    }
    {
      LemVal bs = cr.v.en->args[0];
      FILE *out = fopen(argv[2], "wb");
      size_t i;
      if (!out) { perror(argv[2]); return 1; }
      for (i = 0; i < bs.v.seq->len; i++) {
        LemVal bv = bs.v.seq->items[i];
        unsigned char b = (unsigned char)(bv.v.big->len ? bv.v.big->limbs[0] : 0u);
        fwrite(&b, 1, 1, out);
      }
      fclose(out);
      printf("HL_X86_OBJ_OK: %zu bytes\n", bs.v.seq->len);
    }
  }
#else
  (void)argc; (void)argv;
#endif
  return 0;
  }
}
C_EOF

X86_FLAG=""
if [ "$HAS_X86" -eq 1 ]; then
  X86_FLAG="-DFE_HAS_X86"
fi
cc -std=c99 -O1 -pedantic -Wall -Wextra -Werror $X86_FLAG -I. -I"$TMPDIR" "$TMPDIR/fe_gen.o" "$TMPDIR/fe_driver.c" -o "$TMPDIR/fe_driver"

if [ "$HAS_X86" -eq 1 ]; then
  cat > "$TMPDIR/hl_e2e.lemmy" << 'HL_EOF'
type Point {
  x : Int
  y : Int
}

enum Expr {
  Num(n : Int)
  Add(a : Expr, b : Expr)
  Mul(a : Expr, b : Expr)
}

def eval_expr(e : Expr) → Int {
  match e {
    Expr.Num(n)    ⇒ n
    Expr.Add(a, b) ⇒ eval_expr(a) + eval_expr(b)
    Expr.Mul(a, b) ⇒ eval_expr(a) * eval_expr(b)
  }
}

def bump_point(mut p : Point, dx : Int, dy : Int) → Unit {
  p.x = p.x + dx
  p.y = p.y + dy
}

capability Counter {
  fn inc(n : Int) → Int
  fn get() → Int
}

total handler @Counter.Mem(mut st : Int) for Counter {
  fn inc(n : Int) → Int {
    st = st + n
    return st
  }
  fn get() → Int {
    return st
  }
}

def run_counter() → Int {
  var c : Int = 10
  with @Counter.Mem(mut c) {
    let _ = Counter.inc(5)
    let _ = Counter.inc(7)
  }
  c
}

def make_adder(k : Int) → Int → Int {
  fun (x : Int) ⇒ x + k
}

shell @main(args : List[String]) → Int / { Alloc } {
  let ex = Expr.Add(Expr.Mul(Expr.Num(6), Expr.Num(7)), Expr.Num(1))
  let v1 = eval_expr(ex)
  if v1 ≠ 43 { return 1 }
  var pt = Point { x := 3, y := 4 }
  bump_point(mut pt, 10, 20)
  let pt2 = { pt with x := pt.x + 1 }
  if pt.x ≠ 13 ∨ pt.y ≠ 24 ∨ pt2.x ≠ 14 ∨ pt2.y ≠ 24 { return 2 }
  let cv = run_counter()
  if cv ≠ 22 { return 3 }
  let add10 = make_adder(10)
  var xs : List[Int] = []
  for i in 1 .. 6 {
    xs = xs ++ [i]
  }
  let ys = xs.map(add10).filter(fun (z : Int) ⇒ z > 12)
  let sum = ys.foldl(fun (a : Int, b : Int) ⇒ a + b, 0)
  if sum ≠ 42 { return 4 }
  var mp = Map.empty[String, Int]
  mp = Map.insert(mp, "k1", 100)
  mp = Map.insert(mp, "k2", 200)
  let mv = match Map.lookup(mp, "k2") { some(v) ⇒ v, none ⇒ 0 }
  if mv ≠ 200 ∨ ¬Map.contains(mp, "k1") { return 5 }
  ; AVL Map/Set + ListBuf stress (1000 scrambled inserts, persistence, delete, slice)
  var am = Map.empty[Int, Int]
  var aset = Set.empty[Int]
  for k in 0 .. 1000 {
    let key = (k * 37) mod 1000
    am = Map.insert(am, key, k + 1)
    aset = Set.insert(aset, key)
  }
  let am_snap = am
  for k in 0 .. 500 {
    am = Map.remove(am, k * 2)
  }
  if Map.contains(am, 100) ∨ ¬Map.contains(am, 101) ∨ ¬Map.contains(am_snap, 100) { return 9 }
  if ¬(999 ∈ aset) ∨ (1001 ∈ aset) { return 10 }
  let s1 = Set.insert(Set.singleton("a"), "b")
  if ¬("a" ∈ s1) ∨ ("c" ∈ s1) { return 6 }
  let sym = Symbol.ofString("hello_sym")
  if Symbol.toString(sym) ≠ "hello_sym" { return 7 }
  let big = 100000000000000000000 * 100000000000000000000
  if Int.toString(big) ≠ "10000000000000000000000000000000000000000" { return 8 }
  ; Type ascription `(e : T)` & cast `(e as T)` lowering (incl. inside closure FVs)
  let asc_v = (1 : Int) - 10
  let cast_v = (42 : Nat as Int)
  let asc_fn = fun (d : Int) ⇒ (1 : Int) - d + asc_v
  if asc_v ≠ -9 ∨ cast_v ≠ 42 ∨ asc_fn(5) ≠ -13 { return 11 }
  let arg1 = if args.length ≥ 2 then args[1] else "none"
  Fs.print("HL_NATIVE_OK:" ++ arg1 ++ ":" ++ Int.toString(v1 + cv + sum) ++ "\n")
  return 0
}
HL_EOF
  "$TMPDIR/fe_driver" "$TMPDIR/hl_e2e.lemmy" "$TMPDIR/hl_e2e.o"
  ld -static -o "$TMPDIR/hl_e2e_bin" "$TMPDIR/hl_e2e.o"
  HL_OUT="$("$TMPDIR/hl_e2e_bin" stage4_arg)"
  echo "HL_NATIVE_EXEC: $HL_OUT"
  if [ "$HL_OUT" != "HL_NATIVE_OK:stage4_arg:107" ]; then
    echo "FAIL: unexpected native HL output: $HL_OUT" >&2
    exit 1
  fi

  cat > "$TMPDIR/fnptr_e2e.lemmy" << 'FP_EOF'
fn @good() → ret(%r : i32) / {} {
entry:
  ret(42)
}

export "main" fn @main() → ret(%r : i32) / {} {
entry:
  %fp = const fnptr () → (i32) @good
  %v = call.ind () → (i32) %fp()
  ret(%v)
}
FP_EOF
  "$TMPDIR/fe_driver" --compile-x86 "$TMPDIR/fnptr_e2e.lemmy" "$TMPDIR/fnptr_e2e.o"
  ld -static -o "$TMPDIR/fnptr_e2e_bin" "$TMPDIR/fnptr_e2e.o"
  set +e
  "$TMPDIR/fnptr_e2e_bin"
  FP_RC=$?
  set -e
  if [ "$FP_RC" -ne 42 ]; then
    echo "FAIL: fnptr_e2e x86_64 binary exited $FP_RC (expected 42)" >&2
    exit 1
  fi
  echo "PASS: fnptr_e2e x86_64 binary returned 42"

  "$TMPDIR/fe_driver" --emit-core "$TMPDIR/fnptr_e2e.lemmy" "$TMPDIR/fnptr_e2e.core"
  LEMMY0_BIN=""
  if [ -x "$ROOT/build/lemmy0" ]; then
    LEMMY0_BIN="$ROOT/build/lemmy0"
  elif [ -x "$ROOT/build/lemmy0-tables" ]; then
    LEMMY0_BIN="$ROOT/build/lemmy0-tables"
  fi
  if [ -n "$LEMMY0_BIN" ]; then
    set +e
    "$LEMMY0_BIN" --host "$TMPDIR/fnptr_e2e.core"
    L0_RC=$?
    set -e
    if [ "$L0_RC" -ne 42 ]; then
      echo "FAIL: fnptr_e2e lemmy0 --host exited $L0_RC (expected 42)" >&2
      exit 1
    fi
    echo "PASS: fnptr_e2e lemmy0 --host returned 42"
  fi

  cat > "$TMPDIR/bridge_e2e.lemmy" << 'BR_EOF'
fn @empty_k(%dst : ptr, %cap : iptr)
  ghost (%dbs : List[BitVec[8]])
  lin (%o : %dst ↦ [i8] %dbs)
  → ret(%n : iptr) lin (%out : %dst ↦ [i8] %dbs) / {}
  ensures u(%n) ≤ u(%cap)
{
entry:
  ret(0) lin (%o)
}

fn @scr_k(%buf : ptr, %nb : iptr) → ret(%n : i64) / {} {
entry:
  ret(0)
}

shell @main(args : List[String]) → Int / { Alloc } {
  let mode = if args.length ≥ 2 then args[1] else "ok"
  if mode == "ok" {
    let neg_cap : Int = args.length - 10
    let s1 = String.buildRaw(0, @empty_k)
    let s2 = String.buildRaw(neg_cap, @empty_k)
    let r = RawBuf.withScratch(neg_cap, @scr_k)
    if s1.length ≠ 0 ∨ s2.length ≠ 0 ∨ r ≠ 0 { return 1 }
    return 0
  }
  if mode == "p63" {
    let p63 : Int = 4611686018427387904 * args.length
    let _ = String.buildRaw(p63, @empty_k)
    return 99
  }
  if mode == "big" {
    let big : Int = 10000000000 * 10000000000 * args.length
    let _ = RawBuf.withScratch(big, @scr_k)
    return 99
  }
  return 0
}
BR_EOF
  "$TMPDIR/fe_driver" --compile-x86 "$TMPDIR/bridge_e2e.lemmy" "$TMPDIR/bridge_e2e.o"
  ld -static -o "$TMPDIR/bridge_e2e_bin" "$TMPDIR/bridge_e2e.o"
  "$TMPDIR/bridge_e2e_bin" ok
  for bmode in p63 big; do
    set +e
    "$TMPDIR/bridge_e2e_bin" "$bmode"
    BRC=$?
    set -e
    if [ "$BRC" -ne 2 ]; then
      echo "FAIL: bridge_e2e $bmode exited $BRC (expected 2)" >&2
      exit 1
    fi
  done
  echo "PASS: bridge_e2e negative clamp & 2^63/10^20 overflow traps"

  # Executable `Int` `/`/`mod` must agree with the prover's Euclidean `Int.ediv`/`Int.emod`
  # (§5.2(3)); `rem` truncates. `g_lt` is kernel-verified, so `g(-3)` must stay below 4.
  cat > "$TMPDIR/divmod_repro.lemmy" << 'DMR_EOF'
def g(n : Int) → Int { 3 - (n mod 4) }
theorem g_lt(n : Int) : g(n) < 4 by {
  simp [g]
  omega
}
shell @main(args : List[String]) → Int {
  let _ = args
  let n : Int = 0 - 3
  g(n)
}
DMR_EOF
  cat > "$TMPDIR/divmod_e2e.lemmy" << 'DM_EOF'
def g(n : Int) → Int { 3 - (n mod 4) }
shell @main(args : List[String]) → Int {
  let z : Int = args.length - 1
  let p7 : Int = z + 7
  let m7 : Int = z - 7
  let p2 : Int = z + 2
  let m2 : Int = z - 2
  if g(z - 3) ≥ 4 { return 10 }
  if g(z - 3) ≠ 2 { return 11 }
  if m7 / p2 ≠ 0 - 4 { return 12 }
  if m7 mod p2 ≠ 1 { return 13 }
  if m7 rem p2 ≠ 0 - 1 { return 14 }
  if p7 / m2 ≠ 0 - 3 { return 15 }
  if p7 mod m2 ≠ 1 { return 16 }
  if p7 rem m2 ≠ 1 { return 17 }
  if m7 / m2 ≠ 4 { return 18 }
  if m7 mod m2 ≠ 1 { return 19 }
  if m7 rem m2 ≠ 0 - 1 { return 20 }
  if p7 / p2 ≠ 3 ∨ p7 mod p2 ≠ 1 ∨ p7 rem p2 ≠ 1 { return 21 }
  let m8 : Int = z - 8
  if m8 / p2 ≠ 0 - 4 ∨ m8 mod p2 ≠ 0 ∨ m8 rem p2 ≠ 0 { return 22 }
  if m8 / m2 ≠ 4 ∨ m8 mod m2 ≠ 0 { return 23 }
  if m7 / z ≠ 0 ∨ m7 mod z ≠ 0 ∨ m7 rem z ≠ 0 { return 24 }
  let lo : Int = z - 4611686018427387904
  let m1 : Int = z - 1
  if lo / m1 ≠ 4611686018427387904 ∨ lo mod m1 ≠ 0 ∨ lo rem m1 ≠ 0 { return 25 }
  if lo / (z + 3) ≠ 0 - 1537228672809129302 ∨ lo mod (z + 3) ≠ 2 ∨ lo rem (z + 3) ≠ 0 - 1 { return 26 }
  let e10 : Int = z + 10000000000
  let big : Int = e10 * e10 + 7
  let nbig : Int = z - big
  if nbig / e10 ≠ (0 - e10) - 1 { return 30 }
  if nbig mod e10 ≠ e10 - 7 { return 31 }
  if nbig rem e10 ≠ 0 - 7 { return 32 }
  if big / (z - e10) ≠ 0 - e10 { return 33 }
  if big mod (z - e10) ≠ 7 { return 34 }
  if nbig / (z - e10) ≠ e10 + 1 { return 35 }
  if nbig mod (z - e10) ≠ e10 - 7 { return 36 }
  if nbig rem (z - e10) ≠ 0 - 7 { return 37 }
  if m7 / big ≠ 0 - 1 ∨ m7 mod big ≠ big - 7 ∨ m7 rem big ≠ 0 - 7 { return 38 }
  if m7 / nbig ≠ 1 ∨ m7 mod nbig ≠ big - 7 { return 39 }
  let w62 : Int = z + 13835058055282163713
  if (z - w62) mod 4 ≠ 3 ∨ (z - w62) / 4 ≠ 0 - 3458764513820540929 ∨ (z - w62) rem 4 ≠ 0 - 1 { return 40 }
  if (z - w62) mod (z - 4) ≠ 3 ∨ (z - w62) / (z - 4) ≠ 3458764513820540929 { return 41 }
  if (z - big) / big ≠ 0 - 1 ∨ (z - big) mod big ≠ 0 { return 42 }
  if (z - big - 1) / big ≠ 0 - 2 ∨ (z - big - 1) mod big ≠ big - 1 { return 43 }
  if nbig / z ≠ 0 ∨ nbig mod z ≠ 0 { return 44 }
  for i in 0 .. 25 {
    for j in 0 .. 9 {
      let a : Int = z + i - 12
      let b : Int = z + j - 4
      if b ≠ 0 {
        let q = a / b
        let r = a mod b
        let ab = if b < 0 then 0 - b else b
        if a ≠ b * q + r ∨ r < 0 ∨ r ≥ ab { return 50 }
        let tr = a rem b
        let aa = if a < 0 then 0 - a else a
        if (a ≥ 0 ∧ tr ≠ aa mod ab) ∨ (a < 0 ∧ tr ≠ 0 - (aa mod ab)) { return 51 }
      }
    }
  }
  return 0
}
DM_EOF
  # Built-in `Nat` patterns `succ(k)` / `zero` lower as `n ≥ 1` binding `k = n - 1` / `n == 0`.
  cat > "$TMPDIR/succ_e2e.lemmy" << 'SC_EOF'
def ps_pred(n : Nat) → Nat {
  match n {
    0 ⇒ 100
    succ(k) ⇒ k
  }
}
theorem ps_pred_5() : ps_pred(5) == 4 by { rfl }
def ps_count(fuel : Nat, acc : Nat) → Nat
  decreases fuel
{
  match fuel {
    0 ⇒ acc
    succ(k) ⇒ ps_count(k, acc + 1)
  }
}
def ps_two(n : Nat) → Nat {
  match n {
    Nat.zero ⇒ 7
    succ(0) ⇒ 8
    succ(succ(k)) ⇒ k + 20
  }
}
def ps_zero(n : Nat) → Nat {
  match n {
    zero ⇒ 1
    _ ⇒ 2
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let z : Nat = args.length - 1
  if ps_pred(z + 5) ≠ 4 { return 10 }
  if ps_pred(z) ≠ 100 { return 11 }
  if ps_count(z + 37, 0) ≠ 37 { return 12 }
  if ps_two(z) ≠ 7 ∨ ps_two(z + 1) ≠ 8 ∨ ps_two(z + 2) ≠ 20 ∨ ps_two(z + 9) ≠ 27 { return 13 }
  if ps_zero(z) ≠ 1 ∨ ps_zero(z + 3) ≠ 2 { return 14 }
  let big : Nat = (z + 10000000000) * 10000000000
  if ps_pred(big) ≠ big - 1 { return 15 }
  if ps_two(big) ≠ big - 2 + 20 { return 16 }
  if ps_pred(z + 4611686018427387904) ≠ 4611686018427387903 { return 17 }
  return 0
}
SC_EOF
  # `Int.toNat`, Bool `&`/`|`/`^`, `List.nil`/`List.cons` patterns, `Nat.succ(e)`/`succ(e)`/`Nat.zero`
  # expressions: each previously crashed or took the wrong arm although the checker accepted it.
  cat > "$TMPDIR/lowfix_e2e.lemmy" << 'LF_EOF'
def nadd(a : Nat, b : Nat) → Nat
  decreases a
{
  match a {
    0 ⇒ b
    succ(k) ⇒ Nat.succ(nadd(k, b))
  }
}
def bump(n : Nat) → Nat { succ(n) }
def nz(n : Nat) → Nat { n + Nat.zero }
def tn(x : Int) → Nat { Int.toNat(x) }
theorem tn7() : tn(7) == 7 by { decide }
def bx(a : Bool, b : Bool) → Bool { a ^ b }
def ba(a : Bool, b : Bool) → Bool { a & b }
def bo(a : Bool, b : Bool) → Bool { a | b }
theorem bx_tt() : bx(true, true) == false by { decide }
def lh(xs : List[Nat]) → Nat {
  match xs {
    List.nil ⇒ 50
    List.cons(h, List.nil) ⇒ h + 100
    List.cons(_, t) ⇒ t.length
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let z : Nat = args.length - 1
  let zi : Int = args.length - 1
  if nadd(z + 3, z + 4) ≠ 7 { return 10 }
  if bump(z + 41) ≠ 42 ∨ nz(z + 5) ≠ 5 { return 11 }
  if tn(zi + 7) ≠ 7 ∨ tn(zi - 7) ≠ 0 ∨ tn(zi - 100000000000000000000) ≠ 0 { return 12 }
  if tn(zi + 100000000000000000000) ≠ 100000000000000000000 { return 13 }
  let t : Bool = z == 0
  let f : Bool = z == 1
  if bx(t, t) ∨ ¬bx(t, f) ∨ ¬bx(f, t) ∨ bx(f, f) { return 14 }
  if ¬ba(t, t) ∨ ba(t, f) ∨ ba(f, t) ∨ ba(f, f) { return 15 }
  if ¬bo(t, t) ∨ ¬bo(t, f) ∨ ¬bo(f, t) ∨ bo(f, f) { return 16 }
  if (zi + 12) ^ (zi + 10) ≠ 6 ∨ (zi + 12) & (zi + 10) ≠ 8 ∨ (zi + 12) | (zi + 10) ≠ 14 { return 17 }
  if lh([]) ≠ 50 ∨ lh([z + 7]) ≠ 107 ∨ lh([z + 7, z + 8, z + 9]) ≠ 2 { return 18 }
  return 0
}
LF_EOF
  # Nested built-in patterns under a user enum ctor (native only: `lemmy0 --host` gets
  # Stuck(misaligned_or_oob_load) on any program declaring a user enum, independent of this test).
  cat > "$TMPDIR/lowfix_enum_e2e.lemmy" << 'LE_EOF'
enum Pk {
  Ka
  Kb(v : Nat)
}
def pk(p : Pk) → Nat {
  match p {
    Pk.Ka ⇒ 1
    Pk.Kb(succ(k)) ⇒ k
    Pk.Kb(_) ⇒ 99
  }
}
shell @main(args : List[String]) → Int / { Alloc } {
  let z : Nat = args.length - 1
  if pk(Pk.Ka) ≠ 1 ∨ pk(Pk.Kb(z + 5)) ≠ 4 ∨ pk(Pk.Kb(z)) ≠ 99 { return 19 }
  return 0
}
LE_EOF
  # Saturating `Nat` `-` (matches CIC `Nat.sub` and preserves `a : Nat => a >= 0`) vs signed `Int` `-`.
  cat > "$TMPDIR/natsub_e2e.lemmy" << 'NS_EOF'
def q(a : Nat) → Int { if a ≥ 0 then 1 else 2 }
theorem q_one(a : Nat) : q(a) == 1 by { simp [q] }
def nat_diff(a : Nat, b : Nat) → Nat { a - b }
def int_diff(a : Nat, b : Nat) → Int { a - b }
theorem idiff_1_5() : int_diff(1, 5) == 0 - 4 by { decide }
def nat_chain(a : Nat, b : Nat) → Nat {
  let d = a - b
  d + 10
}
def nat_eq0(a : Nat, b : Nat) → Bool { a - b == 0 }
def nat_mut(n : Nat, k : Nat) → Nat {
  var x : Nat = n
  x = x - k
  x
}
def nat_subeq(n : Nat, k : Nat) → Nat {
  var x : Nat = n
  x -= k
  x
}
def int_ctx(n : Nat) → Int {
  let x : Int = n - 10
  x
}
def nat_big(a : Nat, b : Nat) → Nat { a - b }
shell @main(args : List[String]) → Int / { Alloc } {
  let n : Nat = args.length
  let d : Nat = n - (n + 4)
  if q(d) ≠ 1 { return 10 }
  if d ≠ 0 { return 11 }
  if nat_diff(n, n + 4) ≠ 0 { return 12 }
  if nat_diff(n + 7, n + 2) ≠ 5 { return 13 }
  if int_diff(n, n + 4) ≠ 0 - 4 { return 14 }
  if nat_chain(n, n + 4) ≠ 10 { return 15 }
  if ¬nat_eq0(n, n + 4) ∨ nat_eq0(n + 5, n) { return 16 }
  if nat_mut(n, n + 9) ≠ 0 ∨ nat_subeq(n, n + 9) ≠ 0 { return 17 }
  if int_ctx(n) ≠ 0 - 9 { return 18 }
  let neg_cap : Int = args.length - 10
  if neg_cap ≠ 0 - 9 { return 19 }
  if Int.ofNat(nat_diff(n, n + 4)) ≠ 0 { return 20 }
  let b1 : Nat = (n + 9999999999) * 10000000000
  let b2 : Nat = b1 + 7
  if nat_big(b1, b2) ≠ 0 ∨ nat_big(b2, b1) ≠ 7 { return 21 }
  if nat_big(n, b1) ≠ 0 ∨ nat_big(b1, n) ≠ b1 - n { return 22 }
  let asc_v = (1 : Int) - 10
  if asc_v ≠ 0 - 9 { return 23 }
  let asc_n = (1 : Nat) - 10
  if asc_n ≠ 0 { return 24 }
  let neg_lit = 0 - 3
  if neg_lit ≠ 0 - 3 { return 25 }
  let lam = fun (x : Nat, y : Nat) ⇒ x - y
  if lam(n, n + 5) ≠ 0 ∨ lam(n + 5, n) ≠ 5 { return 26 }
  return 0
}
NS_EOF
  for prog in divmod_repro:2:h divmod_e2e:0:h succ_e2e:0:h lowfix_e2e:0:h lowfix_enum_e2e:0:n natsub_e2e:0:h; do
    pname="${prog%%:*}"
    prest="${prog#*:}"
    pexp="${prest%%:*}"
    phost="${prest##*:}"
    for popt in O0 O1 O2; do
      "$TMPDIR/fe_driver" --compile-x86-opt "$popt" "$TMPDIR/$pname.lemmy" "$TMPDIR/${pname}_$popt.o"
      ld -static -o "$TMPDIR/${pname}_$popt" "$TMPDIR/${pname}_$popt.o"
      set +e
      "$TMPDIR/${pname}_$popt"
      PRC=$?
      set -e
      if [ "$PRC" -ne "$pexp" ]; then
        echo "FAIL: $pname x86_64 -$popt exited $PRC (expected $pexp)" >&2
        exit 1
      fi
    done
    if [ -n "$LEMMY0_BIN" ] && [ "$phost" = h ]; then
      "$TMPDIR/fe_driver" --emit-core "$TMPDIR/$pname.lemmy" "$TMPDIR/$pname.core"
      set +e
      "$LEMMY0_BIN" --host "$TMPDIR/$pname.core"
      PRC=$?
      set -e
      if [ "$PRC" -ne "$pexp" ]; then
        echo "FAIL: $pname lemmy0 --host exited $PRC (expected $pexp)" >&2
        exit 1
      fi
    fi
    echo "PASS: $pname exits $pexp at -O0/-O1/-O2 (host=$phost)"
  done
else
  "$TMPDIR/fe_driver"
fi

echo "[5/5] Checking lemmyc/main.lemmy include list and neutrality..."
for inc in $(sed -n 's/^include "\([^"]*\)"/\1/p' lemmyc/main.lemmy); do
  case "$inc" in
    ir.lemmy|opt.lemmy|elf64.lemmy|backend_*.lemmy|evidence.lemmy|kernel.lemmy) ;;
    *)
      if [ ! -f "lemmyc/$inc" ]; then
        echo "FAIL: lemmyc/main.lemmy includes missing frontend file lemmyc/$inc" >&2
        exit 1
      fi
      ;;
  esac
done
echo "ALL_FRONTEND_CHECKS_PASSED"
