#!/bin/sh
# End-to-end verification suite for lemmyc backends, optimizer, ELF64 writer,
# GPU subset enforcement, and pure-stratum machine models.
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
CC="${CC:-cc}"
CFLAGS="-std=c99 -pedantic -Wall -Wextra -Werror -O1"

TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmyc-backends.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT

BACKEND_SRCS="
$ROOT/lemmyc/ir.lemmy
$ROOT/lemmyc/elf64.lemmy
$ROOT/lemmyc/opt.lemmy
$ROOT/lemmyc/backend_x86_64_o0.lemmy
$ROOT/lemmyc/backend_x86_64.lemmy
$ROOT/lemmyc/backend_aarch64.lemmy
$ROOT/lemmyc/backend_spirv.lemmy
$ROOT/lemmyc/backend_wgsl.lemmy
$ROOT/lemmyc/models.lemmy
"

echo "[1/7] Checking Bootstrap-Lemmy constraints (zero user-defined forms)..."
for f in $BACKEND_SRCS; do
  if grep -Eq '^[[:space:]]*form[[:space:]]' "$f"; then
    echo "FAIL: user-defined form declaration found in $f" >&2
    exit 1
  fi
done

echo "  Checking lemmyc/models.lemmy SHA-256 content hashes..."
python3 - "$ROOT/lemmyc/models.lemmy" <<'PY'
import hashlib, re, sys
path = sys.argv[1]
txt = open(path, "r", encoding="utf-8").read()
pat = re.compile(r'^(.*⇒\s*)(\d+)(\s*;\s*@mdl_content_hash:([a-z0-9_]+)\s*)$', re.M)
norm = pat.sub(r'\g<1>0\g<3>', txt)
found = set()
for m in pat.finditer(txt):
    got = int(m.group(2))
    tag = m.group(4)
    want = int.from_bytes(hashlib.sha256(f"{tag}:\n".encode("utf-8") + norm.encode("utf-8")).digest()[:8], "big") & 0x7fffffffffffffff
    want = want or 1
    if got != want:
        raise SystemExit(f"FAIL: stale mdl_model_hash for {tag} in models.lemmy: got={got} want={want}")
    found.add(tag)
if found != {"x86_64", "aarch64", "spirv", "wgsl"}:
    raise SystemExit(f"FAIL: missing @mdl_content_hash markers in models.lemmy: {sorted(found)}")
PY

echo "[2/7] Compiling lemmy0d seed + all 8 backend modules + test harness..."
if [ -x "$ROOT/build/lemmy0d" ]; then
  LEMMY0D="$ROOT/build/lemmy0d"
else
  LEMMY0D="$TMPDIR/lemmy0d"
  $CC $CFLAGS "$ROOT/bootstrap/lemmy0d.c" -o "$LEMMY0D"
fi

cat > "$TMPDIR/suite.lemmy" <<'EOF'
; ---- Optimizer verification suite ----
def chk_mebro_opts(tgt : Target) → BuildOpts {
  { default_build_opts(tgt) with trust := TrustMode.Mebro }
}

def chk_count_loads(f : FnDecl) → Nat {
  var c : Nat = 0
  for b in f.blocks {
    for ins in b.instrs {
      match ins {
        Instr.Load(_, _, _, _) ⇒ { c += 1 }
        _ ⇒ {}
      }
    }
  }
  return c
}

def chk_first_load_align(f : FnDecl) → Nat {
  for b in f.blocks {
    for ins in b.instrs {
      match ins {
        Instr.Load(_, _, _, al) ⇒ { return al }
        _ ⇒ {}
      }
    }
  }
  return 0
}

def chk_has_udiv_exact(f : FnDecl) → Bool {
  for b in f.blocks {
    for ins in b.instrs {
      match ins {
        Instr.IntBin(_, IntBinOp.UDivExact, _, _, _) ⇒ { return true }
        _ ⇒ {}
      }
    }
  }
  return false
}

def chk_run_opt_tests() → Nat {
  let fn_noop = FnDecl {
    name := "@noop", export_info := none, inline_hint := InlineHint.Never,
    params := [], results := [],
    blocks := [Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Ret([]) }]
  }
  let fn_f = FnDecl {
    name := "@opt_target", export_info := none, inline_hint := InlineHint.Default,
    params := [
      Param { name := "%p1", ty := CoreType.Ptr },
      Param { name := "%p2", ty := CoreType.Ptr },
      Param { name := "%x", ty := CoreType.I64 }
    ],
    results := [CoreType.I64],
    blocks := [
      Block {
        label := "entry", params := [], cold := false,
        instrs := [
          Instr.Load("%v1", CoreType.I64, Operand.Local("%p1"), 8),
          Instr.Store(CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 99)), Operand.Local("%p2"), 8),
          Instr.Load("%v2", CoreType.I64, Operand.Local("%p1"), 8),
          Instr.Call([], "@noop", []),
          Instr.Load("%v3", CoreType.I64, Operand.Local("%p1"), 8),
          Instr.ICmp("%inb", CmpPred.Ult, CoreType.I64, Operand.Local("%x"), Operand.Lit(CoreType.I64, Val.Bits(64, 100))),
          Instr.IntBin("%q", IntBinOp.UDiv, CoreType.I64, Operand.Local("%x"), Operand.Lit(CoreType.I64, Val.Bits(64, 2))),
          Instr.IntBin("%dead", IntBinOp.Add, CoreType.I64, Operand.Local("%x"), Operand.Lit(CoreType.I64, Val.Bits(64, 777))),
          Instr.Select("%sel", CoreType.I1, Operand.Local("%inb"), CoreType.I64, Operand.Local("%v2"), Operand.Local("%v3")),
          Instr.IntBin("%s1", IntBinOp.Add, CoreType.I64, Operand.Local("%sel"), Operand.Local("%v1")),
          Instr.IntBin("%s2", IntBinOp.Add, CoreType.I64, Operand.Local("%s1"), Operand.Local("%q"))
        ],
        term := Term.Ret([Operand.Local("%s2")])
      }
    ]
  }
  let prog = CoreProgram { globals := [], fns := [fn_noop, fn_f], externs := [], arch_defs := [] }
  let mk_meta = fun (st : FactState) ⇒ ProofMeta {
    noalias     := [NoAliasFact { fn_name := "@opt_target", ptr_a := "%p1", size_a := 8, ptr_b := "%p2", size_b := 8, state := st }],
    readonly    := [ReadOnlyFact { fn_name := "@opt_target", ptr_name := "%p1", size_bytes := 8, call_block := "entry", call_idx := 3, state := st }],
    ranges      := [RangeFact { fn_name := "@opt_target", ssa_name := "%x", is_signed := false, min_val := 0, max_val := 50, state := st }],
    aligns      := [AlignFact { fn_name := "@opt_target", ptr_name := "%p1", align_bytes := 32, state := st }],
    exacts      := [ExactFact { fn_name := "@opt_target", block_label := "entry", instr_idx := 6, state := st }],
    non_nans    := [],
    obligations := []
  }
  let m_proved = IrModule { prog := prog, proofs := mk_meta(FactState.Proved), gpu_meta := none, source_hash := 1 }
  let m_fuzzed = IrModule { prog := prog, proofs := mk_meta(FactState.Fuzzed), gpu_meta := none, source_hash := 2 }

  var mask : Nat = 0
  let o2_p = { default_build_opts(Target.X86_64) with opt := OptLevel.O2, facts := FactsMode.Proved, trust := TrustMode.Mebro }
  let o2_a = { default_build_opts(Target.X86_64) with opt := OptLevel.O2, facts := FactsMode.Any,    trust := TrustMode.Mebro }
  let o2_m = { default_build_opts(Target.X86_64) with opt := OptLevel.O2, facts := FactsMode.Proved, trust := TrustMode.Mebro }
  let o0_v = { default_build_opts(Target.X86_64) with opt := OptLevel.O0, trust := TrustMode.Verified }
  let o1_v = { default_build_opts(Target.X86_64) with opt := OptLevel.O1, trust := TrustMode.Verified }
  let o2_v = { default_build_opts(Target.X86_64) with opt := OptLevel.O2, trust := TrustMode.Verified }

  match optimize_module(m_proved, o2_p) {
    OptOutcome.Ok(r) ⇒ {
      let f1 = r.module.prog.fns[1]
      if chk_count_loads(f1) == 1 { mask += 1 }
      if chk_first_load_align(f1) == 32 { mask += 2 }
      if chk_has_udiv_exact(f1) { mask += 4 }
      if r.executed_passes.all(fun (p : String) ⇒ opt_pass_allowed(TrustMode.Mebro, p)) { mask += 8 }
    }
    _ ⇒ {}
  }
  match optimize_module(m_fuzzed, o2_p) {
    OptOutcome.Ok(r) ⇒ {
      let f1 = r.module.prog.fns[1]
      if chk_count_loads(f1) == 3 { mask += 16 }
      if chk_first_load_align(f1) == 8 { mask += 32 }
      if ¬chk_has_udiv_exact(f1) { mask += 64 }
    }
    _ ⇒ {}
  }
  match optimize_module(m_fuzzed, o2_a) {
    OptOutcome.Ok(r) ⇒ {
      let f1 = r.module.prog.fns[1]
      if chk_count_loads(f1) == 1 { mask += 128 }
      if chk_first_load_align(f1) == 32 { mask += 256 }
      if chk_has_udiv_exact(f1) { mask += 512 }
    }
    _ ⇒ {}
  }
  match optimize_module(m_proved, o0_v) {
    OptOutcome.Ok(r) ⇒ { if r.executed_passes.length == 0 ∧ r.module.prog == m_proved.prog { mask += 1024 } }
    _ ⇒ {}
  }
  match optimize_module(m_proved, o2_m) {
    OptOutcome.Ok(r) ⇒ {
      if ¬r.executed_passes.all(opt_pass_is_grounded) ∧
         ¬(r.executed_passes.any(fun (p : String) ⇒ p == "speculative_fuzzed_sink")) {
        mask += 2048
      }
    }
    _ ⇒ {}
  }

  ; Regression check (Finding 3a): deleting idx 0 identity (add %x, 0) must NOT shift non-exact UDiv at idx 2 into ExactFact(idx=1)
  let fn_shift = FnDecl {
    name := "@shift_chk", export_info := none, inline_hint := InlineHint.Default,
    params := [Param { name := "%x", ty := CoreType.I64 }, Param { name := "%y", ty := CoreType.I64 }],
    results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.IntBin("%id0", IntBinOp.Add, CoreType.I64, Operand.Local("%x"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),
        Instr.IntBin("%sum1", IntBinOp.Add, CoreType.I64, Operand.Local("%id0"), Operand.Lit(CoreType.I64, Val.Bits(64, 1))),
        Instr.IntBin("%q2", IntBinOp.UDiv, CoreType.I64, Operand.Local("%sum1"), Operand.Local("%y"))
      ],
      term := Term.Ret([Operand.Local("%q2")])
    }]
  }
  let m_shift = IrModule {
    prog := CoreProgram { globals := [], fns := [fn_shift], externs := [], arch_defs := [] },
    proofs := ProofMeta {
      noalias := [], readonly := [], ranges := [], aligns := [], non_nans := [], obligations := [],
      exacts := [ExactFact { fn_name := "@shift_chk", block_label := "entry", instr_idx := 1, state := FactState.Proved }]
    },
    gpu_meta := none, source_hash := 3
  }
  match optimize_module(m_shift, o2_p) {
    OptOutcome.Ok(r) ⇒ {
      if ¬chk_has_udiv_exact(r.module.prog.fns[0]) { mask += 4096 }
    }
    _ ⇒ {}
  }

  ; 13: 280-block reversed copy chain under O1 collapses directly to Lit(42) (no dangling SSA)
  var lc_blks : List[Block] = [
    Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Jmp("b0", []) },
    Block { label := "use_b", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Local("%c280")]) }
  ]
  for k in 0..280 {
    let i = 280 - k
    let dst_nm = "%c" ++ ir_nat_to_string(i)
    let src_nm = "%c" ++ ir_nat_to_string(i - 1)
    let next_lbl = if i == 280 then "use_b" else "b" ++ ir_nat_to_string(i + 1)
    lc_blks = lc_blks ++ [Block {
      label := "b" ++ ir_nat_to_string(i), params := [], cold := false,
      instrs := [Instr.IntBin(dst_nm, IntBinOp.Add, CoreType.I64, Operand.Local(src_nm), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))],
      term := Term.Jmp(next_lbl, [])
    }]
  }
  lc_blks = lc_blks ++ [Block {
    label := "b0", params := [], cold := false,
    instrs := [Instr.Const("%c0", CoreType.I64, Val.Bits(64, 42))],
    term := Term.Jmp("b1", [])
  }]
  let m_lc = make_ir_module(CoreProgram {
    globals := [],
    fns := [FnDecl { name := "@lc280", export_info := none, inline_hint := InlineHint.Default, params := [], results := [CoreType.I64], blocks := lc_blks }],
    externs := [], arch_defs := []
  })
  match optimize_module(m_lc, { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1 }) {
    OptOutcome.Ok(r) ⇒ {
      var ret_ok : Bool = false
      for b in r.module.prog.fns[0].blocks {
        if b.label == "use_b" {
          match b.term {
            Term.Ret([Operand.Lit(CoreType.I64, Val.Bits(64, 42))]) ⇒ { ret_ok = true }
            _ ⇒ {}
          }
        }
      }
      if ret_ok { mask += 8192 }
    }
    _ ⇒ {}
  }

  ; 14: Honest TrustMode.Verified rejects O1 and O2 (Fuzzed, not Proved)
  let o1_rej = match optimize_module(m_proved, o1_v) { OptOutcome.Err(_) ⇒ true, _ ⇒ false }
  let o2_rej = match optimize_module(m_proved, o2_v) { OptOutcome.Err(_) ⇒ true, _ ⇒ false }
  if o1_rej ∧ o2_rej { mask += 16384 }

  ; 15: Honest PassEvidence tiers & opt_backend_allowed / opt_pass_allowed
  let ev_ok =
    pass_is_grounded(opt_pass_evidence("opt_O0")) ∧
    pass_is_grounded(opt_pass_evidence("lower_pure_o0")) ∧
    pass_is_grounded(opt_pass_evidence("emit_x86_64_o0")) ∧
    ¬pass_is_grounded(opt_pass_evidence("const_fold")) ∧
    ¬pass_is_grounded(opt_pass_evidence("copy_prop")) ∧
    ¬pass_is_grounded(opt_pass_evidence("proof_range_align_exact")) ∧
    ¬pass_is_grounded(opt_pass_evidence("proof_alias_readonly")) ∧
    ¬pass_is_grounded(opt_pass_evidence("dce")) ∧
    ¬pass_is_grounded(opt_pass_evidence("lower_core")) ∧
    ¬pass_is_grounded(opt_pass_evidence("emit_x86_64")) ∧
    ¬pass_is_grounded(opt_pass_evidence("emit_aarch64")) ∧
    ¬pass_is_grounded(opt_pass_evidence("emit_spirv")) ∧
    ¬pass_is_grounded(opt_pass_evidence("emit_wgsl")) ∧
    pass_is_fuzzed_or_better(opt_pass_evidence("const_fold")) ∧
    pass_is_fuzzed_or_better(opt_pass_evidence("emit_x86_64")) ∧
    ¬pass_is_fuzzed_or_better(opt_pass_evidence("unproved_pass")) ∧
    opt_pass_allowed(TrustMode.Verified, "lower_pure_o0") ∧
    opt_backend_allowed(TrustMode.Verified, "emit_x86_64_o0") ∧
    ¬opt_pass_allowed(TrustMode.Verified, "lower_core") ∧
    ¬opt_backend_allowed(TrustMode.Verified, "emit_x86_64") ∧
    ¬opt_backend_allowed(TrustMode.Verified, "emit_aarch64") ∧
    ¬opt_backend_allowed(TrustMode.Verified, "emit_spirv") ∧
    ¬opt_backend_allowed(TrustMode.Verified, "emit_wgsl") ∧
    opt_backend_allowed(TrustMode.Mebro, "emit_x86_64") ∧
    opt_backend_allowed(TrustMode.Mebro, "emit_aarch64") ∧
    opt_backend_allowed(TrustMode.Mebro, "emit_spirv") ∧
    opt_backend_allowed(TrustMode.Mebro, "emit_wgsl") ∧
    ¬opt_backend_allowed(TrustMode.Mebro, "unproved_backend") ∧
    ¬opt_pass_allowed(TrustMode.Mebro, "unproved_pass")
  if ev_ok { mask += 32768 }

  ; 16: DCE must keep potentially trapping IntBin/Load/FhwCvt/LoadMask/Gather/ExtractElement/InsertElement/ArchOp
  ;     while still dropping truly dead pure instructions (Add/Const)
  let fn_dce_trap = FnDecl {
    name := "@dce_trap", export_info := none, inline_hint := InlineHint.Default,
    params := [
      Param { name := "%a", ty := CoreType.I64 },
      Param { name := "%b", ty := CoreType.I64 },
      Param { name := "%p", ty := CoreType.Ptr },
      Param { name := "%f", ty := CoreType.F64 },
      Param { name := "%v", ty := CoreType.Vec(2, CoreType.I64) },
      Param { name := "%i", ty := CoreType.I32 }
    ],
    results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.IntBin("%dead_pure", IntBinOp.Add, CoreType.I64, Operand.Local("%a"), Operand.Local("%b")),
        Instr.IntBin("%t_udiv", IntBinOp.UDiv, CoreType.I64, Operand.Local("%a"), Operand.Local("%b")),
        Instr.IntBin("%t_nuw", IntBinOp.AddNuw, CoreType.I64, Operand.Local("%a"), Operand.Local("%b")),
        Instr.IntBin("%t_nsw", IntBinOp.MulNsw, CoreType.I64, Operand.Local("%a"), Operand.Local("%b")),
        Instr.IntBin("%t_shl", IntBinOp.Shl, CoreType.I64, Operand.Local("%a"), Operand.Local("%b")),
        Instr.IntBin("%t_ex", IntBinOp.LShrExact, CoreType.I64, Operand.Local("%a"), Operand.Local("%b")),
        Instr.Load("%t_ld", CoreType.I64, Operand.Local("%p"), 8),
        Instr.FhwCvt("%t_cvt", FhwCvtOp.FpToSi, CoreType.F64, Operand.Local("%f"), CoreType.I64),
        Instr.LoadMask("%t_lm", CoreType.Vec(2, CoreType.I64), Operand.Local("%p"), Operand.Lit(CoreType.Vec(2, CoreType.I1), Val.Agg([Val.Bits(1, 1), Val.Bits(1, 1)])), Operand.Local("%v"), 8),
        Instr.Gather("%t_ga", CoreType.Vec(2, CoreType.I64), Operand.Local("%p"), Operand.Lit(CoreType.Vec(2, CoreType.I1), Val.Agg([Val.Bits(1, 1), Val.Bits(1, 1)])), Operand.Local("%v"), 8),
        Instr.ExtractElement("%t_ee", CoreType.Vec(2, CoreType.I64), Operand.Local("%v"), Operand.Local("%i")),
        Instr.InsertElement("%t_ie", CoreType.Vec(2, CoreType.I64), Operand.Local("%v"), Operand.Local("%a"), Operand.Local("%i")),
        Instr.ArchOp("%t_ao", Target.X86_64, "Avx2", "op", [CoreType.I64], CoreType.I64, [Operand.Local("%a")])
      ],
      term := Term.Ret([Operand.Lit(CoreType.I64, Val.Bits(64, 0))])
    }]
  }
  let m_dce_trap = make_ir_module(CoreProgram { globals := [], fns := [fn_dce_trap], externs := [], arch_defs := [] })
  match optimize_module(m_dce_trap, o2_p) {
    OptOutcome.Ok(r) ⇒ {
      let ins_out = r.module.prog.fns[0].blocks[0].instrs
      if ins_out.length == 12 { mask += 65536 }
    }
    _ ⇒ {}
  }

  ; 17: proof_alias_readonly checks alignment before forwarding Load and clears cache on LoadIo/ArchOp
  let fn_al_chk = FnDecl {
    name := "@al_chk", export_info := none, inline_hint := InlineHint.Default,
    params := [
      Param { name := "%p", ty := CoreType.Ptr },
      Param { name := "%q", ty := CoreType.Ptr },
      Param { name := "%v", ty := CoreType.I64 }
    ],
    results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        ; Store align 4 -> Load align 8 MUST NOT be forwarded (stricter align trap)
        Instr.Store(CoreType.I64, Operand.Local("%v"), Operand.Local("%p"), 4),
        Instr.Load("%l1", CoreType.I64, Operand.Local("%p"), 8),
        ; Load align 8 -> Load align 4 MAY be forwarded (weaker align implied by 8)
        Instr.Load("%l2", CoreType.I64, Operand.Local("%p"), 4),
        ; LoadIo MUST clear cache so Load %l3 is kept
        Instr.LoadIo("%io", CoreType.I64, Operand.Local("%q")),
        Instr.Load("%l3", CoreType.I64, Operand.Local("%p"), 8),
        ; ArchOp MUST clear cache so Load %l4 is kept
        Instr.ArchOp("%ao", Target.X86_64, "Avx2", "op", [CoreType.I64], CoreType.I64, [Operand.Local("%l3")]),
        Instr.Load("%l4", CoreType.I64, Operand.Local("%p"), 8),
        Instr.IntBin("%s1", IntBinOp.Add, CoreType.I64, Operand.Local("%l1"), Operand.Local("%l2")),
        Instr.IntBin("%s2", IntBinOp.Add, CoreType.I64, Operand.Local("%s1"), Operand.Local("%l3")),
        Instr.IntBin("%s3", IntBinOp.Add, CoreType.I64, Operand.Local("%s2"), Operand.Local("%l4")),
        Instr.IntBin("%s4", IntBinOp.Add, CoreType.I64, Operand.Local("%s3"), Operand.Local("%io")),
        Instr.IntBin("%s5", IntBinOp.Add, CoreType.I64, Operand.Local("%s4"), Operand.Local("%ao"))
      ],
      term := Term.Ret([Operand.Local("%s5")])
    }]
  }
  let m_al_chk = IrModule {
    prog := CoreProgram { globals := [], fns := [fn_al_chk], externs := [], arch_defs := [] },
    proofs := ProofMeta {
      noalias := [NoAliasFact { fn_name := "@al_chk", ptr_a := "%p", size_a := 8, ptr_b := "%q", size_b := 8, state := FactState.Proved }],
      readonly := [], ranges := [], aligns := [], exacts := [], non_nans := [], obligations := []
    },
    gpu_meta := none, source_hash := 4
  }
  match optimize_module(m_al_chk, o2_p) {
    OptOutcome.Ok(r) ⇒ {
      ; Expect 3 loads kept (%l1, %l3, %l4) and 1 forwarded (%l2)
      if chk_count_loads(r.module.prog.fns[0]) == 3 { mask += 131072 }
    }
    _ ⇒ {}
  }

  return mask
}

; ---- Shared CPU executable program (works on both X86_64 and Aarch64) ----
def chk_cpu_prog(banner : String) → IrModule {
  let msg_bs = String.toBytes(banner)
  let g_msg = GlobalDecl {
    name := "@msg", ty := CoreType.Array(msg_bs.length, CoreType.I8),
    writable := false, align_opt := 1,
    init_val := Val.Agg(msg_bs.map(fun (b : Nat) ⇒ Val.Bits(8, b))), sym_refs := []
  }
  let g_cnt = GlobalDecl {
    name := "@cnt", ty := CoreType.I64, writable := true, align_opt := 8,
    init_val := Val.Bits(64, 10), sym_refs := []
  }
  let g_path = GlobalDecl {
    name := "@bad_path", ty := CoreType.Array(4, CoreType.I8), writable := false, align_opt := 1,
    init_val := Val.Agg([Val.Bits(8, 116), Val.Bits(8, 0), Val.Bits(8, 115), Val.Bits(8, 116)]),
    sym_refs := []
  }
  let ext_write = ExternDecl {
    name := "@sys_write", is_c := false, extern_sym := "write",
    params := [Param { name := "%fd", ty := CoreType.I32 }, Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 }],
    results := [CoreType.I64]
  }
  let ext_open = ExternDecl {
    name := "@sys_open", is_c := false, extern_sym := "open",
    params := [Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 },
               Param { name := "%fl", ty := CoreType.I32 }, Param { name := "%md", ty := CoreType.I32 }],
    results := [CoreType.I32]
  }
  let ext_map = ExternDecl {
    name := "@sys_map", is_c := false, extern_sym := "map",
    params := [Param { name := "%n", ty := CoreType.I64 }], results := [CoreType.Ptr]
  }
  let ext_unmap = ExternDecl {
    name := "@sys_unmap", is_c := false, extern_sym := "unmap",
    params := [Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 }],
    results := [CoreType.I32]
  }
  let fn_sum = FnDecl {
    name := "@sum_tail", export_info := none, inline_hint := InlineHint.Default,
    params := [Param { name := "%n", ty := CoreType.I64 }, Param { name := "%acc", ty := CoreType.I64 }],
    results := [CoreType.I64],
    blocks := [
      Block {
        label := "entry", params := [], cold := false,
        instrs := [Instr.ICmp("%z", CmpPred.Eq, CoreType.I64, Operand.Local("%n"), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))],
        term := Term.Br(Operand.Local("%z"), "done", [], "step", [])
      },
      Block {
        label := "step", params := [], cold := false,
        instrs := [
          Instr.IntBin("%n1", IntBinOp.Sub, CoreType.I64, Operand.Local("%n"), Operand.Lit(CoreType.I64, Val.Bits(64, 1))),
          Instr.IntBin("%a1", IntBinOp.Add, CoreType.I64, Operand.Local("%acc"), Operand.Local("%n"))
        ],
        term := Term.Become("@sum_tail", [Operand.Local("%n1"), Operand.Local("%a1")])
      },
      Block { label := "done", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Local("%acc")]) }
    ]
  }
  let fn_pair = FnDecl {
    name := "@pair_op", export_info := none, inline_hint := InlineHint.Default,
    params := [Param { name := "%x", ty := CoreType.I64 }, Param { name := "%y", ty := CoreType.I64 }],
    results := [CoreType.I64, CoreType.I64],
    blocks := [
      Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Jmp("swap", [Operand.Local("%y"), Operand.Local("%x")]) },
      Block {
        label := "swap", params := [Param { name := "%a", ty := CoreType.I64 }, Param { name := "%b", ty := CoreType.I64 }],
        cold := false,
        instrs := [
          Instr.IntBin("%s", IntBinOp.Add, CoreType.I64, Operand.Local("%b"), Operand.Local("%a")),
          Instr.IntBin("%d", IntBinOp.Sub, CoreType.I64, Operand.Local("%b"), Operand.Local("%a"))
        ],
        term := Term.Ret([Operand.Local("%s"), Operand.Local("%d")])
      }
    ]
  }
  let fn_main = FnDecl {
    name := "@main",
    export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [CoreType.I32],
    blocks := [
      Block {
        label := "entry", params := [], cold := false,
        instrs := [
          Instr.Addr("%mp", "@msg"),
          Instr.Call(["%wr"], "@sys_write", [Operand.Lit(CoreType.I32, Val.Bits(32, 1)), Operand.Local("%mp"), Operand.Lit(CoreType.I64, Val.Bits(64, msg_bs.length))]),
          ; Tail recursion 50000 iterations
          Instr.Call(["%ts"], "@sum_tail", [Operand.Lit(CoreType.I64, Val.Bits(64, 50000)), Operand.Lit(CoreType.I64, Val.Bits(64, 0))]),
          Instr.ICmp("%ok1", CmpPred.Eq, CoreType.I64, Operand.Local("%ts"), Operand.Lit(CoreType.I64, Val.Bits(64, 1250025000))),
          ; 128-bit mul + udiv
          Instr.Const("%big", CoreType.I128, Val.Bits(128, 18446744073709551623)),
          Instr.IntBin("%big3", IntBinOp.Mul, CoreType.I128, Operand.Local("%big"), Operand.Lit(CoreType.I128, Val.Bits(128, 3))),
          Instr.IntBin("%bigq", IntBinOp.UDiv, CoreType.I128, Operand.Local("%big3"), Operand.Lit(CoreType.I128, Val.Bits(128, 3))),
          Instr.ICmp("%ok2", CmpPred.Eq, CoreType.I128, Operand.Local("%bigq"), Operand.Local("%big")),
          ; f64 sqrt(9.0) == 3.0
          Instr.FhwCvt("%f9", FhwCvtOp.SiToFp, CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 9)), CoreType.F64),
          Instr.FhwUn("%f3", FhwUnOp.Sqrt, CoreType.F64, Operand.Local("%f9")),
          Instr.FhwCvt("%i3", FhwCvtOp.FpToSi, CoreType.F64, Operand.Local("%f3"), CoreType.I64),
          Instr.ICmp("%ok3", CmpPred.Eq, CoreType.I64, Operand.Local("%i3"), Operand.Lit(CoreType.I64, Val.Bits(64, 3))),
          ; atomic.rmw add + atomic.load
          Instr.Addr("%cp", "@cnt"),
          Instr.AtomicRmw("%old", MemOrd.SeqCst, RmwOp.Add, CoreType.I64, Operand.Local("%cp"), Operand.Lit(CoreType.I64, Val.Bits(64, 5))),
          Instr.AtomicLoad("%cur", MemOrd.Acquire, CoreType.I64, Operand.Local("%cp")),
          Instr.IntBin("%ac", IntBinOp.Add, CoreType.I64, Operand.Local("%old"), Operand.Local("%cur")),
          Instr.ICmp("%ok4", CmpPred.Eq, CoreType.I64, Operand.Local("%ac"), Operand.Lit(CoreType.I64, Val.Bits(64, 25))),
          ; map + store/load + unmap
          Instr.Call(["%buf"], "@sys_map", [Operand.Lit(CoreType.I64, Val.Bits(64, 100))]),
          Instr.Store(CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 77)), Operand.Local("%buf"), 8),
          Instr.Load("%lv", CoreType.I64, Operand.Local("%buf"), 8),
          Instr.Call(["%ur"], "@sys_unmap", [Operand.Local("%buf"), Operand.Lit(CoreType.I64, Val.Bits(64, 100))]),
          Instr.ICmp("%ok5", CmpPred.Eq, CoreType.I64, Operand.Local("%lv"), Operand.Lit(CoreType.I64, Val.Bits(64, 77))),
          ; multi-return + parallel block-param swap
          Instr.Call(["%p1", "%p2"], "@pair_op", [Operand.Lit(CoreType.I64, Val.Bits(64, 20)), Operand.Lit(CoreType.I64, Val.Bits(64, 12))]),
          Instr.IntBin("%ps", IntBinOp.Add, CoreType.I64, Operand.Local("%p1"), Operand.Local("%p2")),
          Instr.ICmp("%ok6", CmpPred.Eq, CoreType.I64, Operand.Local("%ps"), Operand.Lit(CoreType.I64, Val.Bits(64, 40))),
          ; open with valid flags/mode returns -1 (no trap, no SIGSEGV) on embedded NUL, n==0 with NULL path, and NULL path
          Instr.Addr("%bp", "@bad_path"),
          Instr.Call(["%bf1"], "@sys_open", [Operand.Local("%bp"), Operand.Lit(CoreType.I64, Val.Bits(64, 4)), Operand.Lit(CoreType.I32, Val.Bits(32, 0)), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
          Instr.Call(["%bf2"], "@sys_open", [Operand.Lit(CoreType.Ptr, Val.Bits(64, 0)), Operand.Lit(CoreType.I64, Val.Bits(64, 0)), Operand.Lit(CoreType.I32, Val.Bits(32, 0)), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
          Instr.Call(["%bf3"], "@sys_open", [Operand.Lit(CoreType.Ptr, Val.Bits(64, 0)), Operand.Lit(CoreType.I64, Val.Bits(64, 4)), Operand.Lit(CoreType.I32, Val.Bits(32, 0)), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
          Instr.ICmp("%ok7a", CmpPred.Slt, CoreType.I32, Operand.Local("%bf1"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))),
          Instr.ICmp("%ok7b", CmpPred.Slt, CoreType.I32, Operand.Local("%bf2"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))),
          Instr.ICmp("%ok7c", CmpPred.Slt, CoreType.I32, Operand.Local("%bf3"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))),
          Instr.IntBin("%ok7ab", IntBinOp.And, CoreType.I1, Operand.Local("%ok7a"), Operand.Local("%ok7b")),
          Instr.IntBin("%ok7", IntBinOp.And, CoreType.I1, Operand.Local("%ok7ab"), Operand.Local("%ok7c")),
          ; Combine all 7 checks
          Instr.IntBin("%c12", IntBinOp.And, CoreType.I1, Operand.Local("%ok1"), Operand.Local("%ok2")),
          Instr.IntBin("%c34", IntBinOp.And, CoreType.I1, Operand.Local("%ok3"), Operand.Local("%ok4")),
          Instr.IntBin("%c56", IntBinOp.And, CoreType.I1, Operand.Local("%ok5"), Operand.Local("%ok6")),
          Instr.IntBin("%c14", IntBinOp.And, CoreType.I1, Operand.Local("%c12"), Operand.Local("%c34")),
          Instr.IntBin("%c57", IntBinOp.And, CoreType.I1, Operand.Local("%c56"), Operand.Local("%ok7")),
          Instr.IntBin("%all_ok", IntBinOp.And, CoreType.I1, Operand.Local("%c14"), Operand.Local("%c57")),
          Instr.Select("%ec", CoreType.I1, Operand.Local("%all_ok"), CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 42)), Operand.Lit(CoreType.I32, Val.Bits(32, 99)))
        ],
        term := Term.Ret([Operand.Local("%ec")])
      }
    ]
  }
  make_ir_module(CoreProgram {
    globals := [g_msg, g_cnt, g_path],
    fns := [fn_sum, fn_pair, fn_main],
    externs := [ext_write, ext_open, ext_map, ext_unmap],
    arch_defs := []
  })
}

; ---- X86_64 C-ABI + Threads + Syscall File I/O + Floats + Probes ----
def chk_x86_interop_prog(tmp_io_path : String) → IrModule {
  let path_bs = String.toBytes(tmp_io_path)
  let g_path = GlobalDecl {
    name := "@path", ty := CoreType.Array(path_bs.length, CoreType.I8),
    writable := false, align_opt := 1,
    init_val := Val.Agg(path_bs.map(fun (b : Nat) ⇒ Val.Bits(8, b))), sym_refs := []
  }
  let pay_bs = String.toBytes("LEMMY_IO_OK!")
  let g_pay = GlobalDecl {
    name := "@pay", ty := CoreType.Array(pay_bs.length, CoreType.I8),
    writable := false, align_opt := 1,
    init_val := Val.Agg(pay_bs.map(fun (b : Nat) ⇒ Val.Bits(8, b))), sym_refs := []
  }
  let g_target = GlobalDecl {
    name := "@g_target", ty := CoreType.I64, writable := true, align_opt := 8,
    init_val := Val.Bits(64, 987654), sym_refs := []
  }
  let g_ptr = GlobalDecl {
    name := "@g_ptr", ty := CoreType.Ptr, writable := false, align_opt := 8,
    init_val := Val.Bits(64, 0), sym_refs := [SymRef { offset := 0, sym := "@g_target" }]
  }
  let g_box = GlobalDecl {
    name := "@thr_box", ty := CoreType.I32, writable := true, align_opt := 4,
    init_val := Val.Bits(32, 0), sym_refs := []
  }
  let ext_open = ExternDecl {
    name := "@sys_open", is_c := false, extern_sym := "open",
    params := [Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 },
               Param { name := "%fl", ty := CoreType.I32 }, Param { name := "%md", ty := CoreType.I32 }],
    results := [CoreType.I32]
  }
  let ext_read = ExternDecl {
    name := "@sys_read", is_c := false, extern_sym := "read",
    params := [Param { name := "%fd", ty := CoreType.I32 }, Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 }],
    results := [CoreType.I64]
  }
  let ext_write = ExternDecl {
    name := "@sys_write", is_c := false, extern_sym := "write",
    params := [Param { name := "%fd", ty := CoreType.I32 }, Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 }],
    results := [CoreType.I64]
  }
  let ext_close = ExternDecl {
    name := "@sys_close", is_c := false, extern_sym := "close",
    params := [Param { name := "%fd", ty := CoreType.I32 }], results := [CoreType.I32]
  }
  let ext_clock = ExternDecl {
    name := "@sys_clock", is_c := false, extern_sym := "clock_ns", params := [], results := [CoreType.I64]
  }
  let ext_c = ExternDecl {
    name := "@c_add7", is_c := true, extern_sym := "c_host_add7",
    params := [Param { name := "%a", ty := CoreType.I64 }, Param { name := "%b", ty := CoreType.I64 }],
    results := [CoreType.I64]
  }
  let fn_worker = FnDecl {
    name := "@worker", export_info := none, inline_hint := InlineHint.Default,
    params := [Param { name := "%p", ty := CoreType.Ptr }], results := [CoreType.Ptr],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [Instr.AtomicStore(MemOrd.Release, CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 88)), Operand.Local("%p"))],
      term := Term.Ret([Operand.Local("%p")])
    }]
  }
  let fn_c = FnDecl {
    name := "@interop",
    export_info := some(ExportSpec { is_c := true, export_sym := "lemmy_c_interop" }),
    inline_hint := InlineHint.Default,
    params := [
      Param { name := "%a0", ty := CoreType.I64 }, Param { name := "%a1", ty := CoreType.I64 },
      Param { name := "%a2", ty := CoreType.I64 }, Param { name := "%a3", ty := CoreType.I64 },
      Param { name := "%a4", ty := CoreType.I64 }, Param { name := "%a5", ty := CoreType.I64 },
      Param { name := "%a6", ty := CoreType.I64 }
    ],
    results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.IntBin("%s01", IntBinOp.Add, CoreType.I64, Operand.Local("%a0"), Operand.Local("%a1")),
        Instr.IntBin("%s23", IntBinOp.Add, CoreType.I64, Operand.Local("%a2"), Operand.Local("%a3")),
        Instr.IntBin("%s45", IntBinOp.Add, CoreType.I64, Operand.Local("%a4"), Operand.Local("%a5")),
        Instr.IntBin("%s03", IntBinOp.Add, CoreType.I64, Operand.Local("%s01"), Operand.Local("%s23")),
        Instr.IntBin("%s46", IntBinOp.Add, CoreType.I64, Operand.Local("%s45"), Operand.Local("%a6")),
        Instr.IntBin("%sum7", IntBinOp.Add, CoreType.I64, Operand.Local("%s03"), Operand.Local("%s46")),
        Instr.ICmp("%ok0", CmpPred.Eq, CoreType.I64, Operand.Local("%sum7"), Operand.Lit(CoreType.I64, Val.Bits(64, 28))),

        Instr.Call(["%c1"], "@c_add7", [Operand.Lit(CoreType.I64, Val.Bits(64, 10)), Operand.Lit(CoreType.I64, Val.Bits(64, 5))]),
        Instr.Addr("%cfp", "@c_add7"),
        Instr.CallInd(["%c2"], true, [CoreType.I64, CoreType.I64], [CoreType.I64], Operand.Local("%cfp"), [Operand.Lit(CoreType.I64, Val.Bits(64, 10)), Operand.Lit(CoreType.I64, Val.Bits(64, 5))]),
        Instr.IntBin("%cs", IntBinOp.Add, CoreType.I64, Operand.Local("%c1"), Operand.Local("%c2")),
        Instr.ICmp("%ok1", CmpPred.Eq, CoreType.I64, Operand.Local("%cs"), Operand.Lit(CoreType.I64, Val.Bits(64, 44))),

        Instr.Addr("%pp", "@g_ptr"),
        Instr.Load("%tp", CoreType.Ptr, Operand.Local("%pp"), 8),
        Instr.Load("%tv", CoreType.I64, Operand.Local("%tp"), 8),
        Instr.ICmp("%ok2", CmpPred.Eq, CoreType.I64, Operand.Local("%tv"), Operand.Lit(CoreType.I64, Val.Bits(64, 987654))),

        Instr.Alloca("%bigbuf", CoreType.Array(16384, CoreType.I8), 16),
        Instr.ElemPtr("%bend", CoreType.Array(16384, CoreType.I8), Operand.Local("%bigbuf"), Operand.Lit(CoreType.I64, Val.Bits(64, 16380))),
        Instr.Store(CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 321)), Operand.Local("%bend"), 4),
        Instr.Load("%bv", CoreType.I32, Operand.Local("%bend"), 4),
        Instr.ICmp("%ok3", CmpPred.Eq, CoreType.I32, Operand.Local("%bv"), Operand.Lit(CoreType.I32, Val.Bits(32, 321))),

        Instr.Addr("%path_p", "@path"),
        Instr.Addr("%pay_p", "@pay"),
        Instr.Call(["%fdw"], "@sys_open", [Operand.Local("%path_p"), Operand.Lit(CoreType.I64, Val.Bits(64, path_bs.length)), Operand.Lit(CoreType.I32, Val.Bits(32, 1)), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
        Instr.Call(["%nw"], "@sys_write", [Operand.Local("%fdw"), Operand.Local("%pay_p"), Operand.Lit(CoreType.I64, Val.Bits(64, pay_bs.length))]),
        Instr.Call(["%cw"], "@sys_close", [Operand.Local("%fdw")]),
        Instr.Call(["%fdr"], "@sys_open", [Operand.Local("%path_p"), Operand.Lit(CoreType.I64, Val.Bits(64, path_bs.length)), Operand.Lit(CoreType.I32, Val.Bits(32, 0)), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
        Instr.Alloca("%rbuf", CoreType.Array(32, CoreType.I8), 8),
        Instr.Call(["%nr"], "@sys_read", [Operand.Local("%fdr"), Operand.Local("%rbuf"), Operand.Lit(CoreType.I64, Val.Bits(64, 32))]),
        Instr.Call(["%cr"], "@sys_close", [Operand.Local("%fdr")]),
        Instr.Load("%rb0", CoreType.I8, Operand.Local("%rbuf"), 1),
        Instr.ICmp("%ok4a", CmpPred.Eq, CoreType.I64, Operand.Local("%nr"), Operand.Lit(CoreType.I64, Val.Bits(64, pay_bs.length))),
        Instr.ICmp("%ok4b", CmpPred.Eq, CoreType.I8, Operand.Local("%rb0"), Operand.Lit(CoreType.I8, Val.Bits(8, 76))),
        Instr.IntBin("%ok4", IntBinOp.And, CoreType.I1, Operand.Local("%ok4a"), Operand.Local("%ok4b")),

        Instr.Call(["%clk"], "@sys_clock", []),
        Instr.ICmp("%ok5", CmpPred.Sgt, CoreType.I64, Operand.Local("%clk"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),

        Instr.Addr("%bp", "@thr_box"),
        Instr.Addr("%wf", "@worker"),
        Instr.ThreadSpawn("%tid", Operand.Local("%wf"), Operand.Local("%bp")),
        Instr.ThreadJoin("%jr", Operand.Local("%tid")),
        Instr.AtomicLoad("%tbv", MemOrd.Acquire, CoreType.I32, Operand.Local("%jr")),
        Instr.ICmp("%ok6", CmpPred.Eq, CoreType.I32, Operand.Local("%tbv"), Operand.Lit(CoreType.I32, Val.Bits(32, 88))),

        Instr.FhwBin("%frem", FhwBinOp.Rem, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 4620130267728707584)), Operand.Lit(CoreType.F64, Val.Bits(64, 4611686018427387904))),
        Instr.FhwCmp("%ok7", FCmpPred.Oeq, CoreType.F64, Operand.Local("%frem"), Operand.Lit(CoreType.F64, Val.Bits(64, 4609434218613702656))),

        Instr.FhwBin("%fmn", FhwBinOp.Min, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 9223372036854775808)), Operand.Lit(CoreType.F64, Val.Bits(64, 0))),
        Instr.Conv("%fmn_i", ConvOp.Bitcast, CoreType.F64, Operand.Local("%fmn"), CoreType.I64),
        Instr.ICmp("%ok8", CmpPred.Eq, CoreType.I64, Operand.Local("%fmn_i"), Operand.Lit(CoreType.I64, Val.Bits(64, 9223372036854775808))),

        Instr.Splat("%v4", 4, CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 10))),
        Instr.InsertElement("%v4b", CoreType.Vec(4, CoreType.I32), Operand.Local("%v4"), Operand.Lit(CoreType.I32, Val.Bits(32, 12)), Operand.Lit(CoreType.I32, Val.Bits(32, 2))),
        Instr.Reduce("%vs", ReduceOp.Add, CoreType.Vec(4, CoreType.I32), Operand.Local("%v4b")),
        Instr.ICmp("%ok9", CmpPred.Eq, CoreType.I32, Operand.Local("%vs"), Operand.Lit(CoreType.I32, Val.Bits(32, 42))),

        Instr.IntBin("%a01", IntBinOp.And, CoreType.I1, Operand.Local("%ok0"), Operand.Local("%ok1")),
        Instr.IntBin("%a23", IntBinOp.And, CoreType.I1, Operand.Local("%ok2"), Operand.Local("%ok3")),
        Instr.IntBin("%a45", IntBinOp.And, CoreType.I1, Operand.Local("%ok4"), Operand.Local("%ok5")),
        Instr.IntBin("%a67", IntBinOp.And, CoreType.I1, Operand.Local("%ok6"), Operand.Local("%ok7")),
        Instr.IntBin("%a89", IntBinOp.And, CoreType.I1, Operand.Local("%ok8"), Operand.Local("%ok9")),
        Instr.IntBin("%b03", IntBinOp.And, CoreType.I1, Operand.Local("%a01"), Operand.Local("%a23")),
        Instr.IntBin("%b47", IntBinOp.And, CoreType.I1, Operand.Local("%a45"), Operand.Local("%a67")),
        Instr.IntBin("%b07", IntBinOp.And, CoreType.I1, Operand.Local("%b03"), Operand.Local("%b47")),
        Instr.IntBin("%all", IntBinOp.And, CoreType.I1, Operand.Local("%b07"), Operand.Local("%a89")),
        Instr.Conv("%res", ConvOp.ZExt, CoreType.I1, Operand.Local("%all"), CoreType.I64)
      ],
      term := Term.Ret([Operand.Local("%res")])
    }]
  }
  make_ir_module(CoreProgram {
    globals := [g_path, g_pay, g_target, g_ptr, g_box],
    fns := [fn_worker, fn_c],
    externs := [ext_open, ext_read, ext_write, ext_close, ext_clock, ext_c],
    arch_defs := []
  })
}

; ---- GPU Shaders (Compute SAXPY + 16-byte Packed Uniform + §7.3 Rejections) ----
def chk_gpu_saxpy_module() → IrModule {
  let packed_u = CoreType.PackedStruct([CoreType.F32, CoreType.I32]) ; size 8 < 16 => forces [1 x <4 x u32>] packing!
  let arr_f32 = CoreType.Array(64, CoreType.F32)
  let gmeta = GpuShaderMeta {
    stage := ShaderStage.Compute,
    workgroup_x := 64, workgroup_y := 1, workgroup_z := 1,
    bindings := [
      GpuBinding { param_name := "%u", kind := GpuBindingKind.Uniform, set_idx := 0, binding := 0, val_ty := packed_u },
      GpuBinding { param_name := "%x", kind := GpuBindingKind.ReadStorage, set_idx := 0, binding := 1, val_ty := arr_f32 },
      GpuBinding { param_name := "%y", kind := GpuBindingKind.Storage, set_idx := 0, binding := 2, val_ty := arr_f32 }
    ],
    inputs := [GpuStageIO { name := "%gid", ty := CoreType.Vec(3, CoreType.I32), builtin := GpuBuiltinKind.GlobalInvocationId }],
    outputs := [],
    has_host_caps := false,
    has_mem_retype := false
  }
  let fn_main = FnDecl {
    name := "@saxpy",
    export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default,
    params := [
      Param { name := "%u", ty := CoreType.Ptr },
      Param { name := "%x", ty := CoreType.Ptr },
      Param { name := "%y", ty := CoreType.Ptr },
      Param { name := "%gid", ty := CoreType.Vec(3, CoreType.I32) }
    ],
    results := [],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.ExtractElement("%idx", CoreType.Vec(3, CoreType.I32), Operand.Local("%gid"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))),
        Instr.FieldPtr("%ap", packed_u, Operand.Local("%u"), 0),
        Instr.Load("%a", CoreType.F32, Operand.Local("%ap"), 4),
        Instr.ElemPtr("%xp", arr_f32, Operand.Local("%x"), Operand.Local("%idx")),
        Instr.ElemPtr("%yp", arr_f32, Operand.Local("%y"), Operand.Local("%idx")),
        Instr.Load("%xv", CoreType.F32, Operand.Local("%xp"), 4),
        Instr.Load("%yv", CoreType.F32, Operand.Local("%yp"), 4),
        Instr.FhwBin("%ax", FhwBinOp.Mul, CoreType.F32, Operand.Local("%a"), Operand.Local("%xv")),
        Instr.FhwBin("%out", FhwBinOp.Add, CoreType.F32, Operand.Local("%ax"), Operand.Local("%yv")),
        Instr.Store(CoreType.F32, Operand.Local("%out"), Operand.Local("%yp"), 4)
      ],
      term := Term.Ret([])
    }]
  }
  IrModule {
    prog := CoreProgram { globals := [], fns := [fn_main], externs := [], arch_defs := [] },
    proofs := ProofMeta {
      noalias := [], readonly := [], ranges := [], aligns := [], exacts := [], non_nans := [],
      obligations := [FnObligation { fn_name := "@saxpy", kind := "bounds", state := FactState.Proved }]
    },
    gpu_meta := some(gmeta),
    source_hash := 42
  }
}

def chk_is_err(r : CompileResult) → Bool {
  match r {
    CompileResult.Err(_) ⇒ true
    _ ⇒ false
  }
}

def chk_is_ok(r : CompileResult) → Bool {
  match r {
    CompileResult.Ok(_, _) ⇒ true
    _ ⇒ false
  }
}

def chk_gpu_reject_suite() → Nat {
  let base = chk_gpu_saxpy_module()
  let spv_opts = chk_mebro_opts(Target.SpirV)
  let wgsl_opts = chk_mebro_opts(Target.Wgsl)
  var mask : Nat = 0

  ; 0: Valid Compute SAXPY succeeds on both SpirV and Wgsl
  if chk_is_ok(compile_module(base, spv_opts)) ∧ chk_is_ok(compile_module(base, wgsl_opts)) { mask += 1 }

  ; 1: Term.Trap rejected on both
  let m_trap = { base with prog := { base.prog with fns := [
    { base.prog.fns[0] with blocks := [Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Trap }] }
  ] } }
  if chk_is_err(compile_module(m_trap, spv_opts)) ∧ chk_is_err(compile_module(m_trap, wgsl_opts)) { mask += 2 }

  ; 2: Checked (⚠️) obligation rejected on both
  let m_chk = { base with proofs := { base.proofs with obligations := [FnObligation { fn_name := "@saxpy", kind := "div", state := FactState.Checked }] } }
  if chk_is_err(compile_module(m_chk, spv_opts)) ∧ chk_is_err(compile_module(m_chk, wgsl_opts)) { mask += 4 }

  ; 3: Ungrounded Fuzzed (🎲) / Sorry rejected on both
  let m_fuz = { base with proofs := { base.proofs with obligations := [FnObligation { fn_name := "@saxpy", kind := "b", state := FactState.Fuzzed }] } }
  let m_sor = { base with proofs := { base.proofs with obligations := [FnObligation { fn_name := "@saxpy", kind := "b", state := FactState.Sorry }] } }
  if chk_is_err(compile_module(m_fuz, spv_opts)) ∧ chk_is_err(compile_module(m_fuz, wgsl_opts)) ∧
     chk_is_err(compile_module(m_sor, spv_opts)) ∧ chk_is_err(compile_module(m_sor, wgsl_opts)) { mask += 8 }

  ; 4: Recursive / cyclic call graph rejected on both
  let f_rec = FnDecl {
    name := "@saxpy", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [],
    blocks := [Block { label := "entry", params := [], cold := false, instrs := [Instr.Call([], "@saxpy", [])], term := Term.Ret([]) }]
  }
  let m_rec = { base with prog := { base.prog with fns := [f_rec] } }
  if chk_is_err(compile_module(m_rec, spv_opts)) ∧ chk_is_err(compile_module(m_rec, wgsl_opts)) { mask += 16 }

  ; 5: Irreducible multi-entry loop rejected on both
  let f_irr = FnDecl {
    name := "@saxpy", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [Param { name := "%c", ty := CoreType.I1 }], results := [],
    blocks := [
      Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Br(Operand.Local("%c"), "L1", [], "L2", []) },
      Block { label := "L1", params := [], cold := false, instrs := [], term := Term.Br(Operand.Local("%c"), "L2", [], "exit", []) },
      Block { label := "L2", params := [], cold := false, instrs := [], term := Term.Br(Operand.Local("%c"), "L1", [], "exit", []) },
      Block { label := "exit", params := [], cold := false, instrs := [], term := Term.Ret([]) }
    ]
  }
  let m_irr = { base with prog := { base.prog with fns := [f_irr] } }
  if chk_is_err(compile_module(m_irr, spv_opts)) ∧ chk_is_err(compile_module(m_irr, wgsl_opts)) { mask += 32 }

  ; 6: Host capabilities / PtrToInt / PtrAdd rejected on both
  let m_host = match base.gpu_meta {
    some(gm) ⇒ { base with gpu_meta := some({ gm with has_host_caps := true }) }
    none     ⇒ base
  }
  let f_p2i = FnDecl {
    name := "@saxpy", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [],
    blocks := [Block { label := "entry", params := [], cold := false,
      instrs := [
        Instr.Alloca("%a", CoreType.I32, 4),
        Instr.Conv("%i", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%a"), CoreType.I32)
      ], term := Term.Ret([]) }]
  }
  let m_p2i = { base with prog := { base.prog with fns := [f_p2i] } }
  if chk_is_err(compile_module(m_host, spv_opts)) ∧ chk_is_err(compile_module(m_host, wgsl_opts)) ∧
     chk_is_err(compile_module(m_p2i, spv_opts)) ∧ chk_is_err(compile_module(m_p2i, wgsl_opts)) { mask += 64 }

  ; 7: Merging pointers from distinct base resources at block parameter rejected on both
  let f_pmerge = FnDecl {
    name := "@saxpy", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [Param { name := "%c", ty := CoreType.I1 }], results := [],
    blocks := [
      Block { label := "entry", params := [], cold := false,
        instrs := [Instr.Alloca("%a", CoreType.I32, 4), Instr.Alloca("%b", CoreType.I32, 4)],
        term := Term.Br(Operand.Local("%c"), "merge", [Operand.Local("%a")], "merge", [Operand.Local("%b")]) },
      Block { label := "merge", params := [Param { name := "%p", ty := CoreType.Ptr }], cold := false,
        instrs := [Instr.Store(CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 1)), Operand.Local("%p"), 4)],
        term := Term.Ret([]) }
    ]
  }
  let m_pmerge = { base with prog := { base.prog with fns := [f_pmerge] } }
  if chk_is_err(compile_module(m_pmerge, spv_opts)) ∧ chk_is_err(compile_module(m_pmerge, wgsl_opts)) { mask += 128 }

  ; 8: I128 always rejected; I64/F64 rejected on Wgsl & default SpirV, accepted on SpirV with spirv_int64/float64
  let f_i128 = FnDecl {
    name := "@saxpy", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [],
    blocks := [Block { label := "entry", params := [], cold := false,
      instrs := [Instr.Const("%v", CoreType.I128, Val.Bits(128, 1))], term := Term.Ret([]) }]
  }
  let f_i64 = FnDecl {
    name := "@saxpy", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [],
    blocks := [Block { label := "entry", params := [], cold := false,
      instrs := [
        Instr.Const("%a", CoreType.I64, Val.Bits(64, 5)),
        Instr.IntBin("%b", IntBinOp.Add, CoreType.I64, Operand.Local("%a"), Operand.Lit(CoreType.I64, Val.Bits(64, 7)))
      ], term := Term.Ret([]) }]
  }
  let m_i128 = { base with prog := { base.prog with fns := [f_i128] } }
  let m_i64  = { base with prog := { base.prog with fns := [f_i64] } }
  let spv_i64_opts = { spv_opts with spirv_int64 := true }
  if chk_is_err(compile_module(m_i128, spv_opts)) ∧ chk_is_err(compile_module(m_i128, wgsl_opts)) ∧
     chk_is_err(compile_module(m_i64, spv_opts)) ∧ chk_is_err(compile_module(m_i64, wgsl_opts)) ∧
     chk_is_ok(compile_module(m_i64, spv_i64_opts)) { mask += 256 }

  ; 9: NaN payload opacity: float bitcast rejected without NonNanFact, accepted WITH grounded NonNanFact
  let f_bc = FnDecl {
    name := "@saxpy", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default,
    params := [
      Param { name := "%u", ty := CoreType.Ptr },
      Param { name := "%x", ty := CoreType.Ptr },
      Param { name := "%y", ty := CoreType.Ptr },
      Param { name := "%gid", ty := CoreType.Vec(3, CoreType.I32) }
    ],
    results := [],
    blocks := [Block { label := "entry", params := [], cold := false,
      instrs := [
        Instr.ElemPtr("%xp", CoreType.Array(64, CoreType.F32), Operand.Local("%x"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))),
        Instr.Load("%fv", CoreType.F32, Operand.Local("%xp"), 4),
        Instr.Conv("%iv", ConvOp.Bitcast, CoreType.F32, Operand.Local("%fv"), CoreType.I32)
      ], term := Term.Ret([]) }]
  }
  let m_bc_bad = { base with prog := { base.prog with fns := [f_bc] } }
  let m_bc_ok  = { m_bc_bad with proofs := { m_bc_bad.proofs with non_nans := [NonNanFact { fn_name := "@saxpy", ssa_name := "%fv", state := FactState.Proved }] } }
  if chk_is_err(compile_module(m_bc_bad, spv_opts)) ∧ chk_is_err(compile_module(m_bc_bad, wgsl_opts)) ∧
     chk_is_ok(compile_module(m_bc_ok, spv_opts)) ∧ chk_is_ok(compile_module(m_bc_ok, wgsl_opts)) { mask += 512 }

  ; 10: C-ABI rejection on both X86_64 and Aarch64 (multi-return export "C")
  let f_bad_c = FnDecl {
    name := "@bad_c", export_info := some(ExportSpec { is_c := true, export_sym := "bad_c" }),
    inline_hint := InlineHint.Default, params := [], results := [CoreType.I32, CoreType.I32],
    blocks := [Block { label := "entry", params := [], cold := false, instrs := [],
      term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 1)), Operand.Lit(CoreType.I32, Val.Bits(32, 2))]) }]
  }
  let m_bad_c = make_ir_module(CoreProgram { globals := [], fns := [f_bad_c], externs := [], arch_defs := [] })
  if chk_is_err(compile_module(m_bad_c, chk_mebro_opts(Target.X86_64))) ∧
     chk_is_err(compile_module(m_bad_c, chk_mebro_opts(Target.Aarch64))) { mask += 1024 }

  return mask
}

; ---- Machine Models (§7.4) cross-checked on REAL emitted target bytes ----
def chk_simple_ret42_prog() → IrModule {
  let fn_main = FnDecl {
    name := "@main", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [CoreType.I32],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.IntBin("%a", IntBinOp.Add, CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 20)), Operand.Lit(CoreType.I32, Val.Bits(32, 22)))
      ],
      term := Term.Ret([Operand.Local("%a")])
    }]
  }
  make_ir_module(CoreProgram { globals := [], fns := [fn_main], externs := [], arch_defs := [] })
}

def chk_models_suite() → Nat {
  var mask : Nat = 0
  let m = chk_simple_ret42_prog()
  let tape = mdl_default_tape()

  ; 0: X86_64 emitted ELF64 executed on pure X86_64 machine model == Exited(42) + recording validation!
  match compile_module(m, { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O0, standalone_exec := true }) {
    CompileResult.Ok(bs, _) ⇒ {
      let tr = mdl_run_target(Target.X86_64, bs, [], tape, 2000)
      if tr.status == MdlStatus.Exited(42) { mask += 1 }
      let rec = MdlRecording {
        target := Target.X86_64, device_id := "x86_64_ref",
        module_bytes := bs, input_args := [], observed := tr,
        model_hash := mdl_model_hash(Target.X86_64)
      }
      if mdl_validate_recording(rec, [tape], 2000) { mask += 2 }
      let bad_rec = { rec with observed := MdlTrace { events := [], status := MdlStatus.Exited(99) } }
      if ¬mdl_validate_recording(bad_rec, [tape], 2000) { mask += 4 }
    }
    _ ⇒ {}
  }

  ; 1: Aarch64 emitted ELF64 executed on pure Aarch64 machine model == Exited(42)
  match compile_module(m, { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O0, standalone_exec := true }) {
    CompileResult.Ok(bs, _) ⇒ {
      let tr = mdl_run_target(Target.Aarch64, bs, [], tape, 2000)
      if tr.status == MdlStatus.Exited(42) { mask += 8 }
    }
    _ ⇒ {}
  }

  ; 2: SPIR-V emitted binary validated & executed on pure SPIR-V machine model (not Stuck!)
  let gpu_m = chk_gpu_saxpy_module()
  match compile_module(gpu_m, chk_mebro_opts(Target.SpirV)) {
    CompileResult.Ok(bs, _) ⇒ {
      let tr = mdl_run_target(Target.SpirV, bs, [], tape, 2000)
      match tr.status {
        MdlStatus.Exited(0) ⇒ { mask += 16 }
        _ ⇒ {}
      }
    }
    _ ⇒ {}
  }

  ; 3: WGSL emitted UTF-8 source validated & executed on pure WGSL machine model (not Stuck!)
  match compile_module(gpu_m, chk_mebro_opts(Target.Wgsl)) {
    CompileResult.Ok(bs, _) ⇒ {
      let tr = mdl_run_target(Target.Wgsl, bs, [], tape, 2000)
      match tr.status {
        MdlStatus.Exited(0) ⇒ { mask += 32 }
        _ ⇒ {}
      }
    }
    _ ⇒ {}
  }

  ; 4: Malformed inputs enter Stuck on all 4 models
  let bad_x86 = mdl_run_target(Target.X86_64, [0, 1, 2], [], tape, 100)
  let bad_a64 = mdl_run_target(Target.Aarch64, [0, 1, 2], [], tape, 100)
  let bad_spv = mdl_run_target(Target.SpirV, [0, 1, 2, 3], [], tape, 100)
  let bad_wg  = mdl_run_target(Target.Wgsl, String.toBytes("not valid {{{ wgsl"), [], tape, 100)
  let is_stuck = fun (tr : MdlTrace) ⇒ match tr.status { MdlStatus.Stuck(_) ⇒ true, _ ⇒ false }
  if is_stuck(bad_x86) ∧ is_stuck(bad_a64) ∧ is_stuck(bad_spv) ∧ is_stuck(bad_wg) { mask += 64 }

  ; 5: Refinement relation §7.4(2): ONLY StackExhausted allowed against Exited(0);
  ;    non-stack Trapped (ud2/div_by_zero/null-page segfault) rejected against Exited(0)
  ;    and accepted only against Trapped; Stuck forbidden; FactsMode.Any vacuous on false weak obligation.
  ;    Also verify live x86_64 execution classifies ud2/null-deref as Trapped and stack-guard as StackExhausted.
  let base_regs = mdl_list_set_nat(mdl_repeat_nat(16, 0), 4, 2147483640) ; valid rsp = stack_top - 8
  let ud2_st0 = { mdl_x86_empty_state(MdlStatus.Running) with
    rip := 65536, regs := base_regs, mem := mdl_mem_load_bytes(Map.empty[Nat, Nat], 65536, [15, 11]) }
  let (_, ud2_st1) = mdl_x86_64_step(ud2_st0, tape)
  let null_st0 = { mdl_x86_empty_state(MdlStatus.Running) with
    rip := 65536, regs := base_regs, mem := mdl_mem_load_bytes(Map.empty[Nat, Nat], 65536, [72, 139, 0]) } ; mov rax, [rax] with rax=0
  let (_, null_st1) = mdl_x86_64_step(null_st0, tape)
  let div0_st0 = { mdl_x86_empty_state(MdlStatus.Running) with
    rip := 65536, regs := base_regs, mem := mdl_mem_load_bytes(Map.empty[Nat, Nat], 65536, [72, 247, 249]) } ; idiv rcx with rcx=0
  let (_, div0_st1) = mdl_x86_64_step(div0_st0, tape)
  let guard_addr = mdl_x86_stack_guard(ud2_st0) - 8
  let guard_st0 = { mdl_x86_empty_state(MdlStatus.Running) with
    rip := 65536, regs := mdl_list_set_nat(base_regs, 0, guard_addr),
    mem := mdl_mem_load_bytes(Map.empty[Nat, Nat], 65536, [72, 139, 0]) } ; mov rax, [rax] in stack guard
  let (_, guard_st1) = mdl_x86_64_step(guard_st0, tape)
  if mdl_behavior_refines(MdlStatus.Exited(0), MdlStatus.StackExhausted, FactsMode.Proved, false) ∧
     ¬mdl_behavior_refines(MdlStatus.Exited(0), MdlStatus.Trapped, FactsMode.Proved, false) ∧
     mdl_behavior_refines(MdlStatus.Trapped, MdlStatus.Trapped, FactsMode.Proved, false) ∧
     mdl_behavior_refines(MdlStatus.Exited(0), MdlStatus.Trapped, FactsMode.Any, true) ∧
     ¬mdl_behavior_refines(MdlStatus.Exited(0), MdlStatus.Stuck("x"), FactsMode.Proved, false) ∧
     ¬mdl_behavior_refines(MdlStatus.Exited(0), MdlStatus.Exited(1), FactsMode.Proved, true) ∧
     mdl_behavior_refines(MdlStatus.Exited(0), MdlStatus.Exited(1), FactsMode.Any, true) ∧
     ud2_st1.status == MdlStatus.Trapped ∧
     null_st1.status == MdlStatus.Trapped ∧
     div0_st1.status == MdlStatus.Trapped ∧
     guard_st1.status == MdlStatus.StackExhausted ∧
     ¬mdl_trace_refines(Target.X86_64, MdlTrace { events := [], status := MdlStatus.Exited(0) }, MdlTrace { events := [MdlEvent.TrapEvent("ud2")], status := ud2_st1.status }, FactsMode.Proved, false, 0) ∧
     mdl_trace_refines(Target.X86_64, MdlTrace { events := [], status := MdlStatus.Exited(0) }, MdlTrace { events := [MdlEvent.TrapEvent("stack_overflow")], status := guard_st1.status }, FactsMode.Proved, false, 0) {
    mask += 128
  }

  ; 6: compile_module allows proved X86_64 -O0 under TrustMode.Verified (exiting 42),
  ;    while rejecting unproved X86_64 -O1 and Aarch64 -O0; honest mdl_pass_is_grounded
  let x86_v_o0_ok = match compile_module(m, { default_build_opts(Target.X86_64) with opt := OptLevel.O0, standalone_exec := true }) {
    CompileResult.Ok(bs, ps) ⇒
      ps == ["emit_x86_64_o0"] ∧ mdl_run_target(Target.X86_64, bs, [], tape, 2000).status == MdlStatus.Exited(42)
    CompileResult.Err(_) ⇒ false
  }
  let x86_v_o1_rej = chk_is_err(compile_module(m, { default_build_opts(Target.X86_64) with opt := OptLevel.O1, standalone_exec := true }))
  let a64_v_rej = chk_is_err(compile_module(m, { default_build_opts(Target.Aarch64) with opt := OptLevel.O0, standalone_exec := true }))
  let mdl_honest =
    mdl_pass_is_grounded("opt_O0") ∧
    ¬mdl_pass_is_grounded("const_fold") ∧
    ¬mdl_pass_is_grounded("emit_x86_64") ∧
    mdl_pass_is_fuzzed_or_better("emit_x86_64") ∧
    ¬mdl_pass_is_fuzzed_or_better("unproved_pass") ∧
    ¬mdl_pass_refinement_obligation("const_fold", TrustMode.Verified, FactsMode.Proved, MdlTrace { events := [], status := MdlStatus.Exited(0) }, MdlTrace { events := [], status := MdlStatus.Exited(0) }, Target.X86_64, false, 0) ∧
    mdl_pass_refinement_obligation("const_fold", TrustMode.Mebro, FactsMode.Proved, MdlTrace { events := [], status := MdlStatus.Exited(0) }, MdlTrace { events := [], status := MdlStatus.Exited(0) }, Target.X86_64, false, 0) ∧
    ¬mdl_pass_refinement_obligation("unproved_pass", TrustMode.Mebro, FactsMode.Proved, MdlTrace { events := [], status := MdlStatus.Exited(0) }, MdlTrace { events := [], status := MdlStatus.Exited(0) }, Target.X86_64, false, 0)
  if x86_v_o0_ok ∧ x86_v_o1_rej ∧ a64_v_rej ∧ mdl_honest { mask += 256 }

  ; 7: Regression: mdl_wgsl_eval_expr preserves i32 signedness across bitcast<i32> for cmp, >>, and /
  let wg_src =
    "@group(0) @binding(0) var<storage, read_write> b: array<u32, 4>;\n" ++
    "@compute @workgroup_size(1, 1, 1) fn main() {\n" ++
    "  let lt: bool = (bitcast<i32>(0u) < bitcast<i32>(0xffffffffu));\n" ++
    "  let ash: u32 = bitcast<u32>(bitcast<i32>(0xffffffffu) >> 1u);\n" ++
    "  let sd: u32 = bitcast<u32>(bitcast<i32>(0xfffffff7u) / bitcast<i32>(3u));\n" ++
    "  b[0] = select(7u, 9u, lt);\n" ++
    "  b[1] = ash;\n" ++
    "  b[2] = sd;\n" ++
    "}\n"
  let wg_tr = mdl_wgsl_run(String.toBytes(wg_src), [0, 0, 0, 0], tape, 200)
  if wg_tr.status == MdlStatus.Exited(0) ∧ wg_tr.events.length == 1 {
    match wg_tr.events[0] {
      MdlEvent.ShaderOutput(0, ws) ⇒ {
        if ws.length ≥ 3 ∧ ws[0] == 7 ∧ ws[1] == 4294967295 ∧ ws[2] == 4294967293 {
          mask += 512
        }
      }
      _ ⇒ {}
    }
  }

  ; 8: ForeignCall oracle memory writes, stale model_hash=0 rejection, and distinct model hashes
  let fm1 = mdl_apply_mem_writes(Map.empty[Nat, Nat], [MdlMemWrite { addr := 4096, bytes := [10, 20, 30] }])
  let fm_ok = mdl_mem_read_bytes(fm1, 4096, 3) == [10, 20, 30]
  let hx = mdl_model_hash(Target.X86_64)
  let ha = mdl_model_hash(Target.Aarch64)
  let hs = mdl_model_hash(Target.SpirV)
  let hw = mdl_model_hash(Target.Wgsl)
  let h_dist = hx ≠ 0 ∧ ha ≠ 0 ∧ hs ≠ 0 ∧ hw ≠ 0 ∧ hx ≠ ha ∧ hx ≠ hs ∧ hx ≠ hw ∧ ha ≠ hs ∧ ha ≠ hw ∧ hs ≠ hw
  let stale_rec = MdlRecording {
    target := Target.X86_64, device_id := "stale", module_bytes := [],
    input_args := [], observed := mdl_run_target(Target.X86_64, [], [], tape, 4),
    model_hash := 0
  }
  let valid_empty = { stale_rec with model_hash := hx }
  if fm_ok ∧ h_dist ∧ mdl_validate_recording(valid_empty, [tape], 4) ∧ ¬mdl_validate_recording(stale_rec, [tape], 4) {
    mask += 1024
  }

  ; 9: Proved-subset canonical -O0 x86_64 backend (backend_x86_64_o0.lemmy) coverage
  let o0_add6 = FnDecl {
    name := "@o0_add6", export_info := none, inline_hint := InlineHint.Never,
    params := [
      Param { name := "%a", ty := CoreType.I64 }, Param { name := "%b", ty := CoreType.I64 },
      Param { name := "%c", ty := CoreType.I64 }, Param { name := "%d", ty := CoreType.I64 },
      Param { name := "%e", ty := CoreType.I64 }, Param { name := "%f", ty := CoreType.I64 }
    ],
    results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.IntBin("%s1", IntBinOp.Add, CoreType.I64, Operand.Local("%a"), Operand.Local("%b")),
        Instr.IntBin("%s2", IntBinOp.Add, CoreType.I64, Operand.Local("%s1"), Operand.Local("%c")),
        Instr.IntBin("%s3", IntBinOp.Add, CoreType.I64, Operand.Local("%s2"), Operand.Local("%d")),
        Instr.IntBin("%s4", IntBinOp.Add, CoreType.I64, Operand.Local("%s3"), Operand.Local("%e")),
        Instr.IntBin("%s5", IntBinOp.Add, CoreType.I64, Operand.Local("%s4"), Operand.Local("%f"))
      ],
      term := Term.Ret([Operand.Local("%s5")])
    }]
  }
  let o0_main = FnDecl {
    name := "@main",
    export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default,
    params := [], results := [CoreType.I32],
    blocks := [
      Block {
        label := "entry", params := [], cold := false,
        instrs := [
          Instr.Alloca("%p", CoreType.I64, 8),
          Instr.Store(CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 10)), Operand.Local("%p"), 8),
          Instr.Load("%lv", CoreType.I64, Operand.Local("%p"), 8),
          Instr.Call(["%sum"], "@o0_add6", [
            Operand.Local("%lv"), Operand.Lit(CoreType.I64, Val.Bits(64, 1)),
            Operand.Lit(CoreType.I64, Val.Bits(64, 2)), Operand.Lit(CoreType.I64, Val.Bits(64, 3)),
            Operand.Lit(CoreType.I64, Val.Bits(64, 4)), Operand.Lit(CoreType.I64, Val.Bits(64, 5))
          ]),
          Instr.ICmp("%lt", CmpPred.Slt, CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 18446744073709551615)), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))
        ],
        term := Term.Br(Operand.Local("%lt"), "swap", [Operand.Local("%sum"), Operand.Lit(CoreType.I64, Val.Bits(64, 7))], "bad", [])
      },
      Block {
        label := "swap",
        params := [Param { name := "%x", ty := CoreType.I64 }, Param { name := "%y", ty := CoreType.I64 }],
        cold := false,
        instrs := [],
        term := Term.Jmp("done", [Operand.Local("%y"), Operand.Local("%x")])
      },
      Block {
        label := "done",
        params := [Param { name := "%u", ty := CoreType.I64 }, Param { name := "%v", ty := CoreType.I64 }],
        cold := false,
        instrs := [
          Instr.IntBin("%diff", IntBinOp.Sub, CoreType.I64, Operand.Local("%v"), Operand.Local("%u")),
          Instr.ICmp("%ok", CmpPred.Eq, CoreType.I64, Operand.Local("%diff"), Operand.Lit(CoreType.I64, Val.Bits(64, 18)))
        ],
        term := Term.Br(Operand.Local("%ok"), "ret42", [], "bad", [])
      },
      Block {
        label := "ret42", params := [], cold := false,
        instrs := [],
        term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 42))])
      },
      Block {
        label := "bad", params := [], cold := false,
        instrs := [],
        term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 99))])
      }
    ]
  }
  let o0_mod = make_ir_module(CoreProgram { globals := [], fns := [o0_add6, o0_main], externs := [], arch_defs := [] })
  let o0_bad_ext = make_ir_module(CoreProgram {
    globals := [], fns := [o0_main],
    externs := [ExternDecl { name := "@ext", is_c := false, extern_sym := "exit", params := [Param { name := "%c", ty := CoreType.I32 }], results := [] }],
    arch_defs := []
  })
  let o0_bad_alloca = make_ir_module(CoreProgram {
    globals := [],
    fns := [FnDecl {
      name := "@main", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
      inline_hint := InlineHint.Default, params := [], results := [CoreType.I32],
      blocks := [
        Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Jmp("b1", []) },
        Block { label := "b1", params := [], cold := false, instrs := [Instr.Alloca("%q", CoreType.I64, 8)], term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 0))]) }
      ]
    }],
    externs := [], arch_defs := []
  })
  let o0_sub_ok = x86_o0_in_proved_subset(o0_mod) ∧ ¬x86_o0_in_proved_subset(o0_bad_ext) ∧ ¬x86_o0_in_proved_subset(o0_bad_alloca)
  let o0_emit_ok = match x86_o0_emit_core_fn(o0_main, [o0_add6, o0_main]) {
    Result.Ok(er) ⇒ er.bytes.length > 0 ∧ er.relocs.length == 1
    Result.Err(_) ⇒ false
  }
  let o0_run_ok = match compile_module(o0_mod, { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O0, standalone_exec := true }) {
    CompileResult.Ok(bs, _) ⇒ mdl_run_target(Target.X86_64, bs, [], tape, 5000).status == MdlStatus.Exited(42)
    CompileResult.Err(_)    ⇒ false
  }
  if o0_sub_ok ∧ o0_emit_ok ∧ o0_run_ok { mask += 2048 }

  return mask
}

; ---- Adversarial regression suite covering all 7 verifier findings ----
def chk_adv_regression_prog() → IrModule {
  ; 1. Cross-block forwarded Load elimination (Finding 1)
  let fn_xblk = FnDecl {
    name := "@adv_xblk", export_info := none, inline_hint := InlineHint.Default,
    params := [], results := [CoreType.I64],
    blocks := [
      Block {
        label := "entry", params := [], cold := false,
        instrs := [
          Instr.Alloca("%a", CoreType.I64, 8),
          Instr.Alloca("%b", CoreType.I64, 8),
          Instr.Store(CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 42)), Operand.Local("%a"), 8),
          Instr.Load("%v1", CoreType.I64, Operand.Local("%a"), 8),
          Instr.Store(CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 99)), Operand.Local("%b"), 8),
          Instr.Load("%v2", CoreType.I64, Operand.Local("%a"), 8)
        ],
        term := Term.Jmp("tail", [])
      },
      Block {
        label := "tail", params := [], cold := false,
        instrs := [],
        term := Term.Ret([Operand.Local("%v2")])
      }
    ]
  }
  ; 2. Overlapping 8-byte Load/Store with 4-byte NoAliasFact(4, 4) (Finding 2)
  let fn_ovlp = FnDecl {
    name := "@adv_ovlp", export_info := none, inline_hint := InlineHint.Default,
    params := [], results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.Alloca("%buf", CoreType.Array(16, CoreType.I8), 8),
        Instr.PtrAdd("%p1", Operand.Local("%buf"), Operand.Lit(CoreType.I64, Val.Bits(64, 0)), 1),
        Instr.PtrAdd("%p2", Operand.Local("%buf"), Operand.Lit(CoreType.I64, Val.Bits(64, 4)), 1),
        Instr.Store(CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 1)), Operand.Local("%p1"), 8),
        Instr.Load("%old8", CoreType.I64, Operand.Local("%p1"), 8),
        Instr.Store(CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 42)), Operand.Local("%p2"), 4),
        Instr.Load("%new8", CoreType.I64, Operand.Local("%p1"), 8),
        Instr.IntBin("%hi", IntBinOp.LShr, CoreType.I64, Operand.Local("%new8"), Operand.Lit(CoreType.I64, Val.Bits(64, 32)))
      ],
      term := Term.Ret([Operand.Local("%hi")])
    }]
  }
  ; 3. Non-dominator textual block order in copy_prop (Finding 3b: use_blk before def_blk!)
  let fn_order = FnDecl {
    name := "@adv_order", export_info := none, inline_hint := InlineHint.Default,
    params := [Param { name := "%x", ty := CoreType.I64 }], results := [CoreType.I64],
    blocks := [
      Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Jmp("def_blk", []) },
      Block { label := "use_blk", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Local("%z")]) },
      Block {
        label := "def_blk", params := [], cold := false,
        instrs := [Instr.IntBin("%z", IntBinOp.Add, CoreType.I64, Operand.Local("%x"), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))],
        term := Term.Jmp("use_blk", [])
      }
    ]
  }
  ; 4. i128 Term.Switch checking upper 64 bits (Finding 5)
  let fn_sw128 = FnDecl {
    name := "@adv_sw128", export_info := none, inline_hint := InlineHint.Default,
    params := [], results := [CoreType.I64],
    blocks := [
      Block {
        label := "entry", params := [], cold := false,
        instrs := [Instr.Const("%v", CoreType.I128, Val.Bits(128, 18446744073709551616))],
        term := Term.Switch(CoreType.I128, Operand.Local("%v"), "def_b", [], [
          SwitchCase { lit_val := 0, target := "bad_b", args := [] }
        ])
      },
      Block { label := "bad_b", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Lit(CoreType.I64, Val.Bits(64, 99))]) },
      Block { label := "def_b", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Lit(CoreType.I64, Val.Bits(64, 42))]) }
    ]
  }
  ; 5. 280-block reversed copy chain (%c0=42, %c_i = %c_{i-1} + 0 in blocks b280..b1, use_b: ret %c280)
  var lc_blocks : List[Block] = [
    Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Jmp("b0", []) },
    Block { label := "use_b", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Local("%c280")]) }
  ]
  for k in 0..280 {
    let i = 280 - k
    let dst_nm = "%c" ++ ir_nat_to_string(i)
    let src_nm = "%c" ++ ir_nat_to_string(i - 1)
    let next_lbl = if i == 280 then "use_b" else "b" ++ ir_nat_to_string(i + 1)
    lc_blocks = lc_blocks ++ [Block {
      label := "b" ++ ir_nat_to_string(i), params := [], cold := false,
      instrs := [Instr.IntBin(dst_nm, IntBinOp.Add, CoreType.I64, Operand.Local(src_nm), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))],
      term := Term.Jmp(next_lbl, [])
    }]
  }
  lc_blocks = lc_blocks ++ [Block {
    label := "b0", params := [], cold := false,
    instrs := [Instr.Const("%c0", CoreType.I64, Val.Bits(64, 42))],
    term := Term.Jmp("b1", [])
  }]
  let fn_long_chain = FnDecl {
    name := "@adv_long_chain", export_info := none, inline_hint := InlineHint.Default,
    params := [], results := [CoreType.I64],
    blocks := lc_blocks
  }
  ; 5. Main combining all 7 regressions + FpToSiSat/FpToUiSat + i128 FP cvt + exact single-rounded FMA + Vec FP!
  let fn_main = FnDecl {
    name := "@main", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [CoreType.I32],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.Call(["%r1"], "@adv_xblk", []),
        Instr.ICmp("%ok1", CmpPred.Eq, CoreType.I64, Operand.Local("%r1"), Operand.Lit(CoreType.I64, Val.Bits(64, 42))),

        Instr.Call(["%r2"], "@adv_ovlp", []),
        Instr.ICmp("%ok2", CmpPred.Eq, CoreType.I64, Operand.Local("%r2"), Operand.Lit(CoreType.I64, Val.Bits(64, 42))),

        Instr.Call(["%r3"], "@adv_order", [Operand.Lit(CoreType.I64, Val.Bits(64, 42))]),
        Instr.ICmp("%ok3", CmpPred.Eq, CoreType.I64, Operand.Local("%r3"), Operand.Lit(CoreType.I64, Val.Bits(64, 42))),

        Instr.Call(["%r4"], "@adv_sw128", []),
        Instr.ICmp("%ok4", CmpPred.Eq, CoreType.I64, Operand.Local("%r4"), Operand.Lit(CoreType.I64, Val.Bits(64, 42))),

        ; Finding 4: FpToSiSat / FpToUiSat (5 verifier cases: +1e30->i32/i64, NaN->i64, -5.0->i32, NaN->i64) + i128
        ; +1e30 in f64 = 0x46293e5939a08cea = 5055640446995631338
        ; qNaN  in f64 = 0x7ff8000000000000 = 9221120237041090560
        ; -5.0  in f64 = 0xc014000000000000 = 13840687574351085568
        Instr.FhwCvt("%s1", FhwCvtOp.FpToSiSat, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 5055640446995631338)), CoreType.I32),
        Instr.FhwCvt("%s2", FhwCvtOp.FpToSiSat, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 5055640446995631338)), CoreType.I64),
        Instr.FhwCvt("%s3", FhwCvtOp.FpToSiSat, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 9221120237041090560)), CoreType.I64),
        Instr.FhwCvt("%s4", FhwCvtOp.FpToUiSat, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 13840687574351085568)), CoreType.I32),
        Instr.FhwCvt("%s5", FhwCvtOp.FpToUiSat, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 9221120237041090560)), CoreType.I64),
        Instr.FhwCvt("%s6", FhwCvtOp.SiToFp, CoreType.I128, Operand.Lit(CoreType.I128, Val.Bits(128, 18446744073709551616)), CoreType.F64),
        Instr.FhwCvt("%s7", FhwCvtOp.FpToUiSat, CoreType.F64, Operand.Local("%s6"), CoreType.I128),
        Instr.ICmp("%ok5a", CmpPred.Eq, CoreType.I32, Operand.Local("%s1"), Operand.Lit(CoreType.I32, Val.Bits(32, 2147483647))),
        Instr.ICmp("%ok5b", CmpPred.Eq, CoreType.I64, Operand.Local("%s2"), Operand.Lit(CoreType.I64, Val.Bits(64, 9223372036854775807))),
        Instr.ICmp("%ok5c", CmpPred.Eq, CoreType.I64, Operand.Local("%s3"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),
        Instr.ICmp("%ok5d", CmpPred.Eq, CoreType.I32, Operand.Local("%s4"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))),
        Instr.ICmp("%ok5e", CmpPred.Eq, CoreType.I64, Operand.Local("%s5"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),
        Instr.ICmp("%ok5f", CmpPred.Eq, CoreType.I128, Operand.Local("%s7"), Operand.Lit(CoreType.I128, Val.Bits(128, 18446744073709551616))),

        ; Finding 6: open(NULL, 4, 0, 0) returns -1 without SIGSEGV on BOTH X86_64 and Aarch64
        Instr.Call(["%fd_null"], "@open", [
          Operand.Lit(CoreType.Ptr, Val.Bits(64, 0)),
          Operand.Lit(CoreType.I64, Val.Bits(64, 4)),
          Operand.Lit(CoreType.I32, Val.Bits(32, 0)),
          Operand.Lit(CoreType.I32, Val.Bits(32, 0))
        ]),
        Instr.ICmp("%ok_open_null", CmpPred.Eq, CoreType.I32, Operand.Local("%fd_null"), Operand.Lit(CoreType.I32, Val.Bits(32, 4294967295))),

        ; Finding 7a: exact single-rounded IEEE FMA without FMA ISA (both f64 and f32):
        ; fma(1 + 2^-52 = 0x3ff0000000000001, 1 - 2^-52 = 0x3feffffffffffffe, -1.0 = 0xbff0000000000000) == -2^-104 = 0xb970000000000000
        Instr.FhwFma("%fma64", CoreType.F64,
          Operand.Lit(CoreType.F64, Val.Bits(64, 4607182418800017409)),
          Operand.Lit(CoreType.F64, Val.Bits(64, 4607182418800017406)),
          Operand.Lit(CoreType.F64, Val.Bits(64, 13830554455654793216))),
        Instr.Conv("%fma64_b", ConvOp.Bitcast, CoreType.F64, Operand.Local("%fma64"), CoreType.I64),
        Instr.ICmp("%ok6a", CmpPred.Eq, CoreType.I64, Operand.Local("%fma64_b"), Operand.Lit(CoreType.I64, Val.Bits(64, 13362180094408261632))),
        ; fmaf(1 + 2^-23 = 0x3f800001, 1 - 2^-23 = 0x3f7ffffe, -1.0f = 0xbf800000) == -2^-46 = 0xa8800000
        Instr.FhwFma("%fma32", CoreType.F32,
          Operand.Lit(CoreType.F32, Val.Bits(32, 1065353217)),
          Operand.Lit(CoreType.F32, Val.Bits(32, 1065353214)),
          Operand.Lit(CoreType.F32, Val.Bits(32, 3212836864))),
        Instr.Conv("%fma32_b", ConvOp.Bitcast, CoreType.F32, Operand.Local("%fma32"), CoreType.I32),
        Instr.ICmp("%ok6b", CmpPred.Eq, CoreType.I32, Operand.Local("%fma32_b"), Operand.Lit(CoreType.I32, Val.Bits(32, 2826960896))),
        Instr.IntBin("%ok6", IntBinOp.And, CoreType.I1, Operand.Local("%ok6a"), Operand.Local("%ok6b")),

        ; Finding 7b: Vector FhwUn (Sqrt/Neg), FhwFma, FhwCmp, and FhwCvt (FpToSiSat) on Vec(2, F64)
        ; 9.0 = 0x4022000000000000 = 4621256167635550208, 3.0 = 0x4008000000000000 = 4613937818241073152, -3.0 = 0xc008000000000000 = 13837309855095848960
        Instr.Splat("%v9", 2, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 4621256167635550208))),
        Instr.FhwUn("%v3", FhwUnOp.Sqrt, CoreType.Vec(2, CoreType.F64), Operand.Local("%v9")),
        Instr.FhwUn("%vn3", FhwUnOp.Neg, CoreType.Vec(2, CoreType.F64), Operand.Local("%v3")),
        Instr.Splat("%vexp", 2, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 13837309855095848960))),
        Instr.FhwCmp("%vcmp", FCmpPred.Oeq, CoreType.Vec(2, CoreType.F64), Operand.Local("%vn3"), Operand.Local("%vexp")),
        Instr.ExtractElement("%vc0", CoreType.Vec(2, CoreType.I1), Operand.Local("%vcmp"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))),
        Instr.ExtractElement("%vc1", CoreType.Vec(2, CoreType.I1), Operand.Local("%vcmp"), Operand.Lit(CoreType.I32, Val.Bits(32, 1))),
        Instr.IntBin("%ok7a", IntBinOp.And, CoreType.I1, Operand.Local("%vc0"), Operand.Local("%vc1")),
        ; Vec(2, F64) FhwFma: (-3.0)*(-3.0) + (-3.0) = 6.0 -> FpToSiSat -> 6
        Instr.FhwFma("%vfma", CoreType.Vec(2, CoreType.F64), Operand.Local("%vn3"), Operand.Local("%vn3"), Operand.Local("%vn3")),
        Instr.FhwCvt("%vcvt", FhwCvtOp.FpToSiSat, CoreType.Vec(2, CoreType.F64), Operand.Local("%vfma"), CoreType.Vec(2, CoreType.I32)),
        Instr.ExtractElement("%vi0", CoreType.Vec(2, CoreType.I32), Operand.Local("%vcvt"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))),
        Instr.ExtractElement("%vi1", CoreType.Vec(2, CoreType.I32), Operand.Local("%vcvt"), Operand.Lit(CoreType.I32, Val.Bits(32, 1))),
        Instr.ICmp("%ok7b", CmpPred.Eq, CoreType.I32, Operand.Local("%vi0"), Operand.Lit(CoreType.I32, Val.Bits(32, 6))),
        Instr.ICmp("%ok7c", CmpPred.Eq, CoreType.I32, Operand.Local("%vi1"), Operand.Lit(CoreType.I32, Val.Bits(32, 6))),
        Instr.IntBin("%ok7bc", IntBinOp.And, CoreType.I1, Operand.Local("%ok7b"), Operand.Local("%ok7c")),
        Instr.IntBin("%ok7ab", IntBinOp.And, CoreType.I1, Operand.Local("%ok7a"), Operand.Local("%ok7bc")),
        Instr.IntBin("%ok7", IntBinOp.And, CoreType.I1, Operand.Local("%ok7ab"), Operand.Local("%ok_open_null")),

        ; Long 280-block reversed copy chain
        Instr.Call(["%rlc"], "@adv_long_chain", []),
        Instr.ICmp("%ok_lc", CmpPred.Eq, CoreType.I64, Operand.Local("%rlc"), Operand.Lit(CoreType.I64, Val.Bits(64, 42))),

        ; CF-carry + exact i128->FP single-rounding regressions:
        ; 1. SiToFp(i128 -> f64) on -2^80 == 0xc4f0000000000000 (14190842425844432896)
        Instr.Const("%neg2_80", CoreType.I128, Val.Bits(128, 340282366920937254537554992802593505280)),
        Instr.FhwCvt("%f_neg2_80", FhwCvtOp.SiToFp, CoreType.I128, Operand.Local("%neg2_80"), CoreType.F64),
        Instr.Conv("%f_neg2_80_b", ConvOp.Bitcast, CoreType.F64, Operand.Local("%f_neg2_80"), CoreType.I64),
        Instr.ICmp("%ok8a", CmpPred.Eq, CoreType.I64, Operand.Local("%f_neg2_80_b"), Operand.Lit(CoreType.I64, Val.Bits(64, 14190842425844432896))),
        ; 2. FpToSiSat(f64 -> i128) on -2^80 == -2^80
        Instr.FhwCvt("%rt_neg2_80", FhwCvtOp.FpToSiSat, CoreType.F64, Operand.Local("%f_neg2_80"), CoreType.I128),
        Instr.ICmp("%ok8b", CmpPred.Eq, CoreType.I128, Operand.Local("%rt_neg2_80"), Operand.Local("%neg2_80")),
        ; 3. SDiv(i128, -2^80, 2) == -2^79 (340282366920937859000464800117180858368)
        Instr.IntBin("%q_neg2_79", IntBinOp.SDiv, CoreType.I128, Operand.Local("%neg2_80"), Operand.Lit(CoreType.I128, Val.Bits(128, 2))),
        Instr.ICmp("%ok8c", CmpPred.Eq, CoreType.I128, Operand.Local("%q_neg2_79"), Operand.Lit(CoreType.I128, Val.Bits(128, 340282366920937859000464800117180858368))),
        ; 4. fma(1.0, 1.0, -2^-200) == 1.0 AND fma(1.5, 1+2^-52, -2^-200) == 1.5+2^-52 (tests sticky borrow CF!)
        Instr.FhwFma("%fma_tiny", CoreType.F64,
          Operand.Lit(CoreType.F64, Val.Bits(64, 4607182418800017408)),
          Operand.Lit(CoreType.F64, Val.Bits(64, 4607182418800017408)),
          Operand.Lit(CoreType.F64, Val.Bits(64, 12929834530180694016))),
        Instr.Conv("%fma_tiny_b", ConvOp.Bitcast, CoreType.F64, Operand.Local("%fma_tiny"), CoreType.I64),
        Instr.ICmp("%ok8d", CmpPred.Eq, CoreType.I64, Operand.Local("%fma_tiny_b"), Operand.Lit(CoreType.I64, Val.Bits(64, 4607182418800017408))),
        Instr.FhwFma("%fma_bor", CoreType.F64,
          Operand.Lit(CoreType.F64, Val.Bits(64, 4609434218613702656)),
          Operand.Lit(CoreType.F64, Val.Bits(64, 4607182418800017409)),
          Operand.Lit(CoreType.F64, Val.Bits(64, 12929834530180694016))),
        Instr.Conv("%fma_bor_b", ConvOp.Bitcast, CoreType.F64, Operand.Local("%fma_bor"), CoreType.I64),
        Instr.ICmp("%ok8e", CmpPred.Eq, CoreType.I64, Operand.Local("%fma_bor_b"), Operand.Lit(CoreType.I64, Val.Bits(64, 4609434218613702657))),
        ; 5. UiToFp(i128 -> f32) single-rounding: (1<<80)+(1<<56)+1 -> 0x67800001, (1<<80)+(1<<56) -> 0x67800000
        Instr.Const("%u128_up", CoreType.I128, Val.Bits(128, 1208925891672223212634113)),
        Instr.FhwCvt("%f32_up", FhwCvtOp.UiToFp, CoreType.I128, Operand.Local("%u128_up"), CoreType.F32),
        Instr.Conv("%f32_up_b", ConvOp.Bitcast, CoreType.F32, Operand.Local("%f32_up"), CoreType.I32),
        Instr.ICmp("%ok8f", CmpPred.Eq, CoreType.I32, Operand.Local("%f32_up_b"), Operand.Lit(CoreType.I32, Val.Bits(32, 1736441857))),
        Instr.Const("%u128_ev", CoreType.I128, Val.Bits(128, 1208925891672223212634112)),
        Instr.FhwCvt("%f32_ev", FhwCvtOp.UiToFp, CoreType.I128, Operand.Local("%u128_ev"), CoreType.F32),
        Instr.Conv("%f32_ev_b", ConvOp.Bitcast, CoreType.F32, Operand.Local("%f32_ev"), CoreType.I32),
        Instr.ICmp("%ok8g", CmpPred.Eq, CoreType.I32, Operand.Local("%f32_ev_b"), Operand.Lit(CoreType.I32, Val.Bits(32, 1736441856))),

        ; Combine all checks -> return 42 if all pass
        Instr.IntBin("%t1", IntBinOp.And, CoreType.I1, Operand.Local("%ok1"), Operand.Local("%ok2")),
        Instr.IntBin("%t2", IntBinOp.And, CoreType.I1, Operand.Local("%ok3"), Operand.Local("%ok4")),
        Instr.IntBin("%t3", IntBinOp.And, CoreType.I1, Operand.Local("%ok5a"), Operand.Local("%ok5b")),
        Instr.IntBin("%t4", IntBinOp.And, CoreType.I1, Operand.Local("%ok5c"), Operand.Local("%ok5d")),
        Instr.IntBin("%t5", IntBinOp.And, CoreType.I1, Operand.Local("%ok5e"), Operand.Local("%ok5f")),
        Instr.IntBin("%t6", IntBinOp.And, CoreType.I1, Operand.Local("%ok6"), Operand.Local("%ok7")),
        Instr.IntBin("%t7", IntBinOp.And, CoreType.I1, Operand.Local("%ok_lc"), Operand.Local("%ok8a")),
        Instr.IntBin("%t8", IntBinOp.And, CoreType.I1, Operand.Local("%ok8b"), Operand.Local("%ok8c")),
        Instr.IntBin("%t9", IntBinOp.And, CoreType.I1, Operand.Local("%ok8d"), Operand.Local("%ok8e")),
        Instr.IntBin("%t10", IntBinOp.And, CoreType.I1, Operand.Local("%ok8f"), Operand.Local("%ok8g")),
        Instr.IntBin("%u1", IntBinOp.And, CoreType.I1, Operand.Local("%t1"), Operand.Local("%t2")),
        Instr.IntBin("%u2", IntBinOp.And, CoreType.I1, Operand.Local("%t3"), Operand.Local("%t4")),
        Instr.IntBin("%u3", IntBinOp.And, CoreType.I1, Operand.Local("%t5"), Operand.Local("%t6")),
        Instr.IntBin("%u4", IntBinOp.And, CoreType.I1, Operand.Local("%t7"), Operand.Local("%t8")),
        Instr.IntBin("%u5", IntBinOp.And, CoreType.I1, Operand.Local("%t9"), Operand.Local("%t10")),
        Instr.IntBin("%u12", IntBinOp.And, CoreType.I1, Operand.Local("%u1"), Operand.Local("%u2")),
        Instr.IntBin("%u34", IntBinOp.And, CoreType.I1, Operand.Local("%u3"), Operand.Local("%u4")),
        Instr.IntBin("%u1234", IntBinOp.And, CoreType.I1, Operand.Local("%u12"), Operand.Local("%u34")),
        Instr.IntBin("%all", IntBinOp.And, CoreType.I1, Operand.Local("%u1234"), Operand.Local("%u5")),
        Instr.Select("%ec", CoreType.I1, Operand.Local("%all"), CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 42)), Operand.Lit(CoreType.I32, Val.Bits(32, 99)))
      ],
      term := Term.Ret([Operand.Local("%ec")])
    }]
  }
  IrModule {
    prog := CoreProgram {
      globals := [],
      fns := [fn_xblk, fn_ovlp, fn_order, fn_sw128, fn_long_chain, fn_main],
      externs := [ExternDecl {
        name := "@open", is_c := false, extern_sym := "open",
        params := [
          Param { name := "%p", ty := CoreType.Ptr },
          Param { name := "%n", ty := CoreType.I64 },
          Param { name := "%fl", ty := CoreType.I32 },
          Param { name := "%md", ty := CoreType.I32 }
        ],
        results := [CoreType.I32]
      }],
      arch_defs := []
    },
    proofs := ProofMeta {
      noalias := [
        NoAliasFact { fn_name := "@adv_xblk", ptr_a := "%a", size_a := 8, ptr_b := "%b", size_b := 8, state := FactState.Proved },
        NoAliasFact { fn_name := "@adv_ovlp", ptr_a := "%p1", size_a := 4, ptr_b := "%p2", size_b := 4, state := FactState.Proved }
      ],
      readonly := [], ranges := [], aligns := [], exacts := [], non_nans := [], obligations := []
    },
    gpu_meta := none, source_hash := 77
  }
}

; ---- Large-function scaling stress test (1000 blocks, ~6000 instrs, block params & branches) ----
def chk_large_fn_stress_prog() → IrModule {
  var blks : List[Block] = [
    Block {
      label := "entry", params := [], cold := false,
      instrs := [Instr.Const("%s0", CoreType.I64, Val.Bits(64, 0))],
      term := Term.Jmp("b0", [Operand.Local("%s0")])
    }
  ]
  for i in 0..1000 {
    let is = ir_nat_to_string(i)
    let pnm = "%acc_" ++ is
    let a1 = "%a1_" ++ is
    let a2 = "%a2_" ++ is
    let a3 = "%a3_" ++ is
    let cmp = "%c_" ++ is
    let nxt = if i + 1 < 1000 then "b" ++ ir_nat_to_string(i + 1) else "done"
    blks = blks ++ [Block {
      label := "b" ++ is,
      params := [Param { name := pnm, ty := CoreType.I64 }],
      cold := false,
      instrs := [
        Instr.IntBin(a1, IntBinOp.Add, CoreType.I64, Operand.Local(pnm), Operand.Lit(CoreType.I64, Val.Bits(64, 1))),
        Instr.IntBin(a2, IntBinOp.Xor, CoreType.I64, Operand.Local(a1), Operand.Lit(CoreType.I64, Val.Bits(64, 3))),
        Instr.IntBin(a3, IntBinOp.Xor, CoreType.I64, Operand.Local(a2), Operand.Lit(CoreType.I64, Val.Bits(64, 3))),
        Instr.ICmp(cmp, CmpPred.Uge, CoreType.I64, Operand.Local(a3), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))
      ],
      term := Term.Br(Operand.Local(cmp), nxt, [Operand.Local(a3)], "done", [Operand.Lit(CoreType.I64, Val.Bits(64, 999))])
    }]
  }
  blks = blks ++ [Block {
    label := "done",
    params := [Param { name := "%fin", ty := CoreType.I64 }],
    cold := false,
    instrs := [
      ; Verify O(n) ir_encode_zero on [4096 x i8] and [2 x Struct(I8, I64)] globals
      Instr.Addr("%bp", "@big_ro_str"),
      Instr.ElemPtr("%bp_last", CoreType.Array(4096, CoreType.I8), Operand.Local("%bp"), Operand.Lit(CoreType.I64, Val.Bits(64, 4095))),
      Instr.Load("%b_last", CoreType.I8, Operand.Local("%bp_last"), 1),
      Instr.ICmp("%ok_b", CmpPred.Eq, CoreType.I8, Operand.Local("%b_last"), Operand.Lit(CoreType.I8, Val.Bits(8, 252))),
      Instr.Addr("%pp", "@padded_arr"),
      Instr.ElemPtr("%pe1", CoreType.Array(2, CoreType.Struct([FieldType { ty := CoreType.I8, align_override := 0 }, FieldType { ty := CoreType.I64, align_override := 0 }])), Operand.Local("%pp"), Operand.Lit(CoreType.I64, Val.Bits(64, 1))),
      Instr.FieldPtr("%pf1", CoreType.Struct([FieldType { ty := CoreType.I8, align_override := 0 }, FieldType { ty := CoreType.I64, align_override := 0 }]), Operand.Local("%pe1"), 1),
      Instr.Load("%pv1", CoreType.I64, Operand.Local("%pf1"), 8),
      Instr.ICmp("%ok_p", CmpPred.Eq, CoreType.I64, Operand.Local("%pv1"), Operand.Lit(CoreType.I64, Val.Bits(64, 200))),
      Instr.ICmp("%ok_f", CmpPred.Eq, CoreType.I64, Operand.Local("%fin"), Operand.Lit(CoreType.I64, Val.Bits(64, 1000))),
      Instr.IntBin("%ok_bp", IntBinOp.And, CoreType.I1, Operand.Local("%ok_b"), Operand.Local("%ok_p")),
      Instr.IntBin("%ok", IntBinOp.And, CoreType.I1, Operand.Local("%ok_f"), Operand.Local("%ok_bp")),
      Instr.Select("%ec", CoreType.I1, Operand.Local("%ok"), CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 42)), Operand.Lit(CoreType.I32, Val.Bits(32, 99)))
    ],
    term := Term.Ret([Operand.Local("%ec")])
  }]
  var big_vs : List[Val] = []
  for j in 0..4096 {
    big_vs = big_vs ++ [Val.Bits(8, (j * 7 + 3) mod 256)]
  }
  let g_big = GlobalDecl {
    name := "@big_ro_str", ty := CoreType.Array(4096, CoreType.I8),
    writable := false, align_opt := 1, init_val := Val.Agg(big_vs), sym_refs := []
  }
  let sty = CoreType.Struct([FieldType { ty := CoreType.I8, align_override := 0 }, FieldType { ty := CoreType.I64, align_override := 0 }])
  let g_pad = GlobalDecl {
    name := "@padded_arr", ty := CoreType.Array(2, sty),
    writable := false, align_opt := 8,
    init_val := Val.Agg([
      Val.Agg([Val.Bits(8, 1), Val.Bits(64, 100)]),
      Val.Agg([Val.Bits(8, 2), Val.Bits(64, 200)])
    ]),
    sym_refs := []
  }
  let fn_main = FnDecl {
    name := "@main", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [CoreType.I32],
    blocks := blks
  }
  make_ir_module(CoreProgram { globals := [g_big, g_pad], fns := [fn_main], externs := [], arch_defs := [] })
}

def chk_emit_x86_large() → CompileResult {
  compile_module(chk_large_fn_stress_prog(), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_a64_large() → CompileResult {
  compile_module(chk_large_fn_stress_prog(), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O1, standalone_exec := true })
}

; ---- §1.6 extern "open" precondition trap probes (bad_open_len / bad_open_flags / bad_open_mode) ----
def chk_open_trap_prog(n_bits : Nat, fl_bits : Nat, md_bits : Nat) → IrModule {
  let ext_open = ExternDecl {
    name := "@sys_open", is_c := false, extern_sym := "open",
    params := [Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 },
               Param { name := "%fl", ty := CoreType.I32 }, Param { name := "%md", ty := CoreType.I32 }],
    results := [CoreType.I32]
  }
  let fn_main = FnDecl {
    name := "@main", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [CoreType.I32],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        ; Pass NULL path to prove trap triggers BEFORE dereferencing path!
        Instr.Call(["%fd"], "@sys_open", [
          Operand.Lit(CoreType.Ptr, Val.Bits(64, 0)),
          Operand.Lit(CoreType.I64, Val.Bits(64, n_bits)),
          Operand.Lit(CoreType.I32, Val.Bits(32, fl_bits)),
          Operand.Lit(CoreType.I32, Val.Bits(32, md_bits))
        ])
      ],
      term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 0))])
    }]
  }
  make_ir_module(CoreProgram { globals := [], fns := [fn_main], externs := [ext_open], arch_defs := [] })
}

; ---- Artifact emitters for external tool checks ----
def chk_emit_x86_open_trap_len() → CompileResult {
  compile_module(chk_open_trap_prog(18446744073709551615, 0, 0), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_x86_open_trap_fl3() → CompileResult {
  compile_module(chk_open_trap_prog(4, 3, 0), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_x86_open_trap_flneg() → CompileResult {
  compile_module(chk_open_trap_prog(4, 4294967295, 0), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_x86_open_trap_mode() → CompileResult {
  compile_module(chk_open_trap_prog(4, 0, 420), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_a64_open_trap_len() → CompileResult {
  compile_module(chk_open_trap_prog(18446744073709551615, 0, 0), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_a64_open_trap_fl3() → CompileResult {
  compile_module(chk_open_trap_prog(4, 3, 0), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_a64_open_trap_flneg() → CompileResult {
  compile_module(chk_open_trap_prog(4, 4294967295, 0), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_a64_open_trap_mode() → CompileResult {
  compile_module(chk_open_trap_prog(4, 0, 420), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_x86_cc() → CompileResult {
  compile_module(chk_cpu_prog("HELLO_X86_64\n"), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O2, standalone_exec := false })
}
def chk_emit_x86_ld() → CompileResult {
  compile_module(chk_cpu_prog("HELLO_X86_64\n"), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O2, standalone_exec := true })
}
def chk_emit_x86_nocov() → CompileResult {
  compile_module(chk_cpu_prog("HELLO_X86_64\n"), ir_with_coverage({ chk_mebro_opts(Target.X86_64) with opt := OptLevel.O2, standalone_exec := true }, false))
}
def chk_emit_x86_adv() → CompileResult {
  compile_module(chk_adv_regression_prog(), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O2, standalone_exec := false })
}
def chk_emit_a64_adv() → CompileResult {
  compile_module(chk_adv_regression_prog(), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O2, standalone_exec := true })
}
def chk_emit_x86_interop(tmp_path : String) → CompileResult {
  compile_module(chk_x86_interop_prog(tmp_path), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1 })
}
def chk_emit_a64_cc() → CompileResult {
  compile_module(chk_cpu_prog("HELLO_AARCH64\n"), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O2, standalone_exec := false })
}
def chk_emit_a64_ld() → CompileResult {
  compile_module(chk_cpu_prog("HELLO_AARCH64\n"), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O2, standalone_exec := true })
}
def chk_emit_a64_nocov() → CompileResult {
  compile_module(chk_cpu_prog("HELLO_AARCH64\n"), ir_with_coverage({ chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O2, standalone_exec := true }, false))
}

; ---- Native Edge-Coverage (--coverage) + Extended Linux OS Syscalls Suite ----
def chk_cov_sys_prog(tmp_dir : String) → IrModule {
  let dir_s = tmp_dir ++ "/sub"
  let file_s = dir_s ++ "/f.bin"
  let dir_bs = String.toBytes(dir_s)
  let file_bs = String.toBytes(file_s)
  let g_dir = GlobalDecl {
    name := "@cov_dir", ty := CoreType.Array(dir_bs.length, CoreType.I8),
    writable := false, align_opt := 16,
    init_val := Val.Agg(dir_bs.map(fun (b : Nat) ⇒ Val.Bits(8, b))), sym_refs := []
  }
  let g_file = GlobalDecl {
    name := "@cov_file", ty := CoreType.Array(file_bs.length, CoreType.I8),
    writable := false, align_opt := 16,
    init_val := Val.Agg(file_bs.map(fun (b : Nat) ⇒ Val.Bits(8, b))), sym_refs := []
  }

  let ext_open = ExternDecl {
    name := "@sys_open", is_c := false, extern_sym := "open",
    params := [Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 },
               Param { name := "%fl", ty := CoreType.I32 }, Param { name := "%md", ty := CoreType.I32 }],
    results := [CoreType.I32]
  }
  let ext_close = ExternDecl {
    name := "@sys_close", is_c := false, extern_sym := "close",
    params := [Param { name := "%fd", ty := CoreType.I32 }], results := [CoreType.I32]
  }
  let ext_unmap = ExternDecl {
    name := "@sys_unmap", is_c := false, extern_sym := "unmap",
    params := [Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 }],
    results := [CoreType.I32]
  }
  let ext_exit = ExternDecl {
    name := "@sys_exit", is_c := false, extern_sym := "exit",
    params := [Param { name := "%c", ty := CoreType.I32 }], results := []
  }

  let ext_cov_get = ExternDecl {
    name := "@cov_get_map", is_c := true, extern_sym := "__lemmy_cov_get_map",
    params := [], results := [CoreType.Ptr]
  }
  let ext_cov_set = ExternDecl {
    name := "@cov_set_map", is_c := true, extern_sym := "__lemmy_cov_set_map",
    params := [Param { name := "%p", ty := CoreType.Ptr }], results := []
  }
  let ext_cov_rst = ExternDecl {
    name := "@cov_reset", is_c := true, extern_sym := "__lemmy_cov_reset",
    params := [], results := []
  }
  let ext_cov_sz = ExternDecl {
    name := "@cov_map_size", is_c := true, extern_sym := "__lemmy_cov_map_size",
    params := [], results := [CoreType.I64]
  }

  let ext_map_sh = ExternDecl {
    name := "@sys_map_shared", is_c := true, extern_sym := "__lemmy_sys_map_shared",
    params := [Param { name := "%n", ty := CoreType.I64 }], results := [CoreType.Ptr]
  }
  let ext_fork = ExternDecl {
    name := "@sys_fork", is_c := true, extern_sym := "__lemmy_sys_fork",
    params := [], results := [CoreType.I64]
  }
  let ext_wait4 = ExternDecl {
    name := "@sys_wait4", is_c := true, extern_sym := "__lemmy_sys_wait4",
    params := [Param { name := "%pid", ty := CoreType.I64 }, Param { name := "%opt", ty := CoreType.I32 }],
    results := [CoreType.I64]
  }
  let ext_kill = ExternDecl {
    name := "@sys_kill", is_c := true, extern_sym := "__lemmy_sys_kill",
    params := [Param { name := "%pid", ty := CoreType.I64 }, Param { name := "%sig", ty := CoreType.I32 }],
    results := [CoreType.I32]
  }
  let ext_alarm = ExternDecl {
    name := "@sys_alarm_ms", is_c := true, extern_sym := "__lemmy_sys_alarm_ms",
    params := [Param { name := "%ms", ty := CoreType.I64 }], results := [CoreType.I32]
  }
  let ext_mkdir = ExternDecl {
    name := "@sys_mkdir", is_c := true, extern_sym := "__lemmy_sys_mkdir",
    params := [Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 },
               Param { name := "%md", ty := CoreType.I32 }],
    results := [CoreType.I32]
  }
  let ext_unlink = ExternDecl {
    name := "@sys_unlink", is_c := true, extern_sym := "__lemmy_sys_unlink",
    params := [Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 }],
    results := [CoreType.I32]
  }
  let ext_getdents = ExternDecl {
    name := "@sys_getdents64", is_c := true, extern_sym := "__lemmy_sys_getdents64",
    params := [Param { name := "%fd", ty := CoreType.I32 }, Param { name := "%b", ty := CoreType.Ptr },
               Param { name := "%n", ty := CoreType.I64 }],
    results := [CoreType.I64]
  }

  let fn_branch = FnDecl {
    name := "@branch_target", export_info := none, inline_hint := InlineHint.Never,
    params := [Param { name := "%mode", ty := CoreType.I64 }], results := [CoreType.I64],
    blocks := [
      Block {
        label := "entry", params := [], cold := false,
        instrs := [Instr.ICmp("%is1", CmpPred.Eq, CoreType.I64, Operand.Local("%mode"), Operand.Lit(CoreType.I64, Val.Bits(64, 1)))],
        term := Term.Br(Operand.Local("%is1"), "b_one", [], "b_chk2", [])
      },
      Block { label := "b_one", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Lit(CoreType.I64, Val.Bits(64, 101))]) },
      Block {
        label := "b_chk2", params := [], cold := false,
        instrs := [Instr.ICmp("%is2", CmpPred.Eq, CoreType.I64, Operand.Local("%mode"), Operand.Lit(CoreType.I64, Val.Bits(64, 2)))],
        term := Term.Br(Operand.Local("%is2"), "b_two", [], "b_other", [])
      },
      Block { label := "b_two", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Lit(CoreType.I64, Val.Bits(64, 202))]) },
      Block { label := "b_other", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Lit(CoreType.I64, Val.Bits(64, 303))]) }
    ]
  }

  let fn_loop = FnDecl {
    name := "@loop_target", export_info := none, inline_hint := InlineHint.Never,
    params := [Param { name := "%n", ty := CoreType.I64 }], results := [CoreType.I64],
    blocks := [
      Block {
        label := "entry", params := [], cold := false, instrs := [],
        term := Term.Jmp("lp", [Operand.Lit(CoreType.I64, Val.Bits(64, 0)), Operand.Lit(CoreType.I64, Val.Bits(64, 0))])
      },
      Block {
        label := "lp", params := [Param { name := "%i", ty := CoreType.I64 }, Param { name := "%acc", ty := CoreType.I64 }], cold := false,
        instrs := [Instr.ICmp("%lt", CmpPred.Slt, CoreType.I64, Operand.Local("%i"), Operand.Local("%n"))],
        term := Term.Br(Operand.Local("%lt"), "body", [], "done", [])
      },
      Block {
        label := "body", params := [], cold := false,
        instrs := [
          Instr.IntBin("%i1", IntBinOp.Add, CoreType.I64, Operand.Local("%i"), Operand.Lit(CoreType.I64, Val.Bits(64, 1))),
          Instr.IntBin("%a1", IntBinOp.Add, CoreType.I64, Operand.Local("%acc"), Operand.Local("%i1"))
        ],
        term := Term.Jmp("lp", [Operand.Local("%i1"), Operand.Local("%a1")])
      },
      Block { label := "done", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Local("%acc")]) }
    ]
  }

  ; Uninstrumented scanner (prefix @__lemmy_cov_) so scanning never perturbs any map!
  let fn_scan = FnDecl {
    name := "@__lemmy_cov_scan_map", export_info := none, inline_hint := InlineHint.Never,
    params := [Param { name := "%p", ty := CoreType.Ptr }],
    results := [CoreType.I64, CoreType.I64, CoreType.I64],
    blocks := [
      Block {
        label := "entry", params := [], cold := false, instrs := [],
        term := Term.Jmp("lp", [
          Operand.Lit(CoreType.I64, Val.Bits(64, 0)),
          Operand.Lit(CoreType.I64, Val.Bits(64, 0)),
          Operand.Lit(CoreType.I64, Val.Bits(64, 0)),
          Operand.Lit(CoreType.I64, Val.Bits(64, 0))
        ])
      },
      Block {
        label := "lp",
        params := [
          Param { name := "%i", ty := CoreType.I64 },
          Param { name := "%cnt", ty := CoreType.I64 },
          Param { name := "%sat", ty := CoreType.I64 },
          Param { name := "%h", ty := CoreType.I64 }
        ],
        cold := false,
        instrs := [Instr.ICmp("%lt", CmpPred.Ult, CoreType.I64, Operand.Local("%i"), Operand.Lit(CoreType.I64, Val.Bits(64, 65536)))],
        term := Term.Br(Operand.Local("%lt"), "step", [], "done", [])
      },
      Block {
        label := "step", params := [], cold := false,
        instrs := [
          Instr.PtrAdd("%ep", Operand.Local("%p"), Operand.Local("%i"), 1),
          Instr.Load("%b", CoreType.I8, Operand.Local("%ep"), 1),
          Instr.Conv("%v", ConvOp.ZExt, CoreType.I8, Operand.Local("%b"), CoreType.I64),
          Instr.ICmp("%nz", CmpPred.Ne, CoreType.I64, Operand.Local("%v"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),
          Instr.ICmp("%is255", CmpPred.Eq, CoreType.I64, Operand.Local("%v"), Operand.Lit(CoreType.I64, Val.Bits(64, 255))),
          Instr.IntBin("%cnt1", IntBinOp.Add, CoreType.I64, Operand.Local("%cnt"), Operand.Lit(CoreType.I64, Val.Bits(64, 1))),
          Instr.Select("%ncnt", CoreType.I1, Operand.Local("%nz"), CoreType.I64, Operand.Local("%cnt1"), Operand.Local("%cnt")),
          Instr.IntBin("%sat1", IntBinOp.Add, CoreType.I64, Operand.Local("%sat"), Operand.Lit(CoreType.I64, Val.Bits(64, 1))),
          Instr.Select("%nsat", CoreType.I1, Operand.Local("%is255"), CoreType.I64, Operand.Local("%sat1"), Operand.Local("%sat")),
          Instr.IntBin("%h1", IntBinOp.Mul, CoreType.I64, Operand.Local("%h"), Operand.Lit(CoreType.I64, Val.Bits(64, 131))),
          Instr.IntBin("%i257", IntBinOp.Mul, CoreType.I64, Operand.Local("%i"), Operand.Lit(CoreType.I64, Val.Bits(64, 257))),
          Instr.IntBin("%term", IntBinOp.Add, CoreType.I64, Operand.Local("%i257"), Operand.Local("%v")),
          Instr.IntBin("%h2", IntBinOp.Add, CoreType.I64, Operand.Local("%h1"), Operand.Local("%term")),
          Instr.Select("%nh", CoreType.I1, Operand.Local("%nz"), CoreType.I64, Operand.Local("%h2"), Operand.Local("%h")),
          Instr.IntBin("%ni", IntBinOp.Add, CoreType.I64, Operand.Local("%i"), Operand.Lit(CoreType.I64, Val.Bits(64, 1)))
        ],
        term := Term.Jmp("lp", [Operand.Local("%ni"), Operand.Local("%ncnt"), Operand.Local("%nsat"), Operand.Local("%nh")])
      },
      Block {
        label := "done", params := [], cold := false, instrs := [],
        term := Term.Ret([Operand.Local("%cnt"), Operand.Local("%sat"), Operand.Local("%h")])
      }
    ]
  }

  let fn_spin = FnDecl {
    name := "@spin_forever", export_info := none, inline_hint := InlineHint.Never,
    params := [], results := [CoreType.I64],
    blocks := [
      Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Jmp("sp", []) },
      Block { label := "sp", params := [], cold := false, instrs := [], term := Term.Jmp("sp", []) }
    ]
  }

  let fn_main = FnDecl {
    name := "@main", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [CoreType.I32],
    blocks := [
      Block {
        label := "entry", params := [], cold := false,
        instrs := [
          ; 1. map_size == 65536
          Instr.Call(["%msz"], "@cov_map_size", []),
          Instr.ICmp("%ok1", CmpPred.Eq, CoreType.I64, Operand.Local("%msz"), Operand.Lit(CoreType.I64, Val.Bits(64, 65536)))
        ],
        term := Term.Br(Operand.Local("%ok1"), "s2", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 1))])
      },
      Block {
        label := "s2", params := [], cold := false,
        instrs := [
          ; 2. default map auto-initialized & non-zero
          Instr.Call(["%dmap"], "@cov_get_map", []),
          Instr.Conv("%dmap_i", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%dmap"), CoreType.I64),
          Instr.ICmp("%ok2", CmpPred.Ne, CoreType.I64, Operand.Local("%dmap_i"), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))
        ],
        term := Term.Br(Operand.Local("%ok2"), "s3", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 2))])
      },
      Block {
        label := "s3", params := [], cold := false,
        instrs := [
          ; 3. MAP_SHARED buffer allocation
          Instr.Call(["%shm"], "@sys_map_shared", [Operand.Lit(CoreType.I64, Val.Bits(64, 65536))]),
          Instr.Conv("%shm_i", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%shm"), CoreType.I64),
          Instr.ICmp("%ok3", CmpPred.Ne, CoreType.I64, Operand.Local("%shm_i"), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))
        ],
        term := Term.Br(Operand.Local("%ok3"), "s4", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 3))])
      },
      Block {
        label := "s4", params := [], cold := false,
        instrs := [
          ; 4. Default map records edge hits on branch_target(1)
          Instr.Call([], "@cov_reset", []),
          Instr.Call(["%r_def"], "@branch_target", [Operand.Lit(CoreType.I64, Val.Bits(64, 1))]),
          Instr.Call([], "@cov_set_map", [Operand.Local("%shm")]),
          Instr.Call(["%c_def", "%s_def", "%h_def"], "@__lemmy_cov_scan_map", [Operand.Local("%dmap")]),
          Instr.ICmp("%ok4a", CmpPred.Uge, CoreType.I64, Operand.Local("%c_def"), Operand.Lit(CoreType.I64, Val.Bits(64, 2))),
          Instr.ICmp("%ok4b", CmpPred.Eq, CoreType.I64, Operand.Local("%r_def"), Operand.Lit(CoreType.I64, Val.Bits(64, 101))),
          Instr.IntBin("%ok4", IntBinOp.And, CoreType.I1, Operand.Local("%ok4a"), Operand.Local("%ok4b"))
        ],
        term := Term.Br(Operand.Local("%ok4"), "s5", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 4))])
      },
      Block {
        label := "s5", params := [], cold := false,
        instrs := [
          ; 5. cov_reset clears custom shared map, cov_set_map(0) restores default map
          Instr.Call([], "@cov_set_map", [Operand.Local("%shm")]),
          Instr.Call([], "@cov_reset", []),
          Instr.Call([], "@cov_set_map", [Operand.Lit(CoreType.Ptr, Val.Bits(64, 0))]),
          Instr.Call(["%cz", "%sz", "%hz"], "@__lemmy_cov_scan_map", [Operand.Local("%shm")]),
          Instr.Call(["%rmap"], "@cov_get_map", []),
          Instr.Conv("%rmap_i", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%rmap"), CoreType.I64),
          Instr.ICmp("%ok5a", CmpPred.Eq, CoreType.I64, Operand.Local("%cz"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),
          Instr.ICmp("%ok5b", CmpPred.Eq, CoreType.I64, Operand.Local("%rmap_i"), Operand.Local("%dmap_i")),
          Instr.IntBin("%ok5", IntBinOp.And, CoreType.I1, Operand.Local("%ok5a"), Operand.Local("%ok5b"))
        ],
        term := Term.Br(Operand.Local("%ok5"), "s6", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 5))])
      },
      Block {
        label := "s6", params := [], cold := false,
        instrs := [
          ; 6. Distinct branches produce distinct non-empty edge fingerprints
          Instr.Call([], "@cov_set_map", [Operand.Local("%shm")]),
          Instr.Call([], "@cov_reset", []),
          Instr.Call(["%r1"], "@branch_target", [Operand.Lit(CoreType.I64, Val.Bits(64, 1))]),
          Instr.Call([], "@cov_set_map", [Operand.Lit(CoreType.Ptr, Val.Bits(64, 0))]),
          Instr.Call(["%c1", "%s1", "%h1"], "@__lemmy_cov_scan_map", [Operand.Local("%shm")]),
          Instr.Call([], "@cov_set_map", [Operand.Local("%shm")]),
          Instr.Call([], "@cov_reset", []),
          Instr.Call(["%r2"], "@branch_target", [Operand.Lit(CoreType.I64, Val.Bits(64, 2))]),
          Instr.Call([], "@cov_set_map", [Operand.Lit(CoreType.Ptr, Val.Bits(64, 0))]),
          Instr.Call(["%c2", "%s2", "%h2"], "@__lemmy_cov_scan_map", [Operand.Local("%shm")]),
          Instr.ICmp("%ok6a", CmpPred.Uge, CoreType.I64, Operand.Local("%c1"), Operand.Lit(CoreType.I64, Val.Bits(64, 2))),
          Instr.ICmp("%ok6b", CmpPred.Uge, CoreType.I64, Operand.Local("%c2"), Operand.Lit(CoreType.I64, Val.Bits(64, 2))),
          Instr.ICmp("%ok6c", CmpPred.Ne, CoreType.I64, Operand.Local("%h1"), Operand.Local("%h2")),
          Instr.IntBin("%ok6ab", IntBinOp.And, CoreType.I1, Operand.Local("%ok6a"), Operand.Local("%ok6b")),
          Instr.IntBin("%ok6", IntBinOp.And, CoreType.I1, Operand.Local("%ok6ab"), Operand.Local("%ok6c"))
        ],
        term := Term.Br(Operand.Local("%ok6"), "s7", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 6))])
      },
      Block {
        label := "s7", params := [], cold := false,
        instrs := [
          ; 7. 300-iteration loop saturates u8 edge counter at 255 (never wraps to 0)
          Instr.Call([], "@cov_set_map", [Operand.Local("%shm")]),
          Instr.Call([], "@cov_reset", []),
          Instr.Call(["%rlp"], "@loop_target", [Operand.Lit(CoreType.I64, Val.Bits(64, 300))]),
          Instr.Call([], "@cov_set_map", [Operand.Lit(CoreType.Ptr, Val.Bits(64, 0))]),
          Instr.Call(["%clp", "%slp", "%hlp"], "@__lemmy_cov_scan_map", [Operand.Local("%shm")]),
          Instr.ICmp("%ok7a", CmpPred.Uge, CoreType.I64, Operand.Local("%slp"), Operand.Lit(CoreType.I64, Val.Bits(64, 1))),
          Instr.ICmp("%ok7b", CmpPred.Eq, CoreType.I64, Operand.Local("%rlp"), Operand.Lit(CoreType.I64, Val.Bits(64, 45150))),
          Instr.IntBin("%ok7", IntBinOp.And, CoreType.I1, Operand.Local("%ok7a"), Operand.Local("%ok7b"))
        ],
        term := Term.Br(Operand.Local("%ok7"), "s8", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 7))])
      },
      Block {
        label := "s8", params := [], cold := false,
        instrs := [
          ; 8. Fork + shared-memory coverage transfer + wait4 normal exit status
          Instr.Call([], "@cov_set_map", [Operand.Local("%shm")]),
          Instr.Call([], "@cov_reset", []),
          Instr.Call([], "@cov_set_map", [Operand.Lit(CoreType.Ptr, Val.Bits(64, 0))]),
          Instr.Call(["%pid1"], "@sys_fork", []),
          Instr.ICmp("%is_ch1", CmpPred.Eq, CoreType.I64, Operand.Local("%pid1"), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))
        ],
        term := Term.Br(Operand.Local("%is_ch1"), "ch1", [], "par1", [])
      },
      Block {
        label := "ch1", params := [], cold := false,
        instrs := [
          Instr.Call([], "@cov_set_map", [Operand.Local("%shm")]),
          Instr.Call(["%rc1"], "@branch_target", [Operand.Lit(CoreType.I64, Val.Bits(64, 2))]),
          Instr.Call([], "@sys_exit", [Operand.Lit(CoreType.I32, Val.Bits(32, 17))])
        ],
        term := Term.Trap
      },
      Block {
        label := "par1", params := [], cold := false,
        instrs := [
          Instr.ICmp("%p1ok", CmpPred.Sgt, CoreType.I64, Operand.Local("%pid1"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),
          Instr.Call(["%ws1"], "@sys_wait4", [Operand.Local("%pid1"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
          Instr.IntBin("%ec1_sh", IntBinOp.LShr, CoreType.I64, Operand.Local("%ws1"), Operand.Lit(CoreType.I64, Val.Bits(64, 8))),
          Instr.IntBin("%ec1", IntBinOp.And, CoreType.I64, Operand.Local("%ec1_sh"), Operand.Lit(CoreType.I64, Val.Bits(64, 255))),
          Instr.Call(["%cf", "%sf", "%hf"], "@__lemmy_cov_scan_map", [Operand.Local("%shm")]),
          Instr.ICmp("%ok8a", CmpPred.Eq, CoreType.I64, Operand.Local("%ec1"), Operand.Lit(CoreType.I64, Val.Bits(64, 17))),
          Instr.ICmp("%ok8b", CmpPred.Uge, CoreType.I64, Operand.Local("%cf"), Operand.Lit(CoreType.I64, Val.Bits(64, 2))),
          Instr.IntBin("%ok8t", IntBinOp.And, CoreType.I1, Operand.Local("%p1ok"), Operand.Local("%ok8a")),
          Instr.IntBin("%ok8", IntBinOp.And, CoreType.I1, Operand.Local("%ok8t"), Operand.Local("%ok8b"))
        ],
        term := Term.Br(Operand.Local("%ok8"), "s9", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 8))])
      },
      Block {
        label := "s9", params := [], cold := false,
        instrs := [
          ; 9. Fork + kill(SIGKILL=9) + wait4 signal status
          Instr.Call(["%pid2"], "@sys_fork", []),
          Instr.ICmp("%is_ch2", CmpPred.Eq, CoreType.I64, Operand.Local("%pid2"), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))
        ],
        term := Term.Br(Operand.Local("%is_ch2"), "ch2", [], "par2", [])
      },
      Block {
        label := "ch2", params := [], cold := false,
        instrs := [Instr.Call(["%sp2"], "@spin_forever", [])],
        term := Term.Trap
      },
      Block {
        label := "par2", params := [], cold := false,
        instrs := [
          Instr.Call(["%kr"], "@sys_kill", [Operand.Local("%pid2"), Operand.Lit(CoreType.I32, Val.Bits(32, 9))]),
          Instr.Call(["%ws2"], "@sys_wait4", [Operand.Local("%pid2"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
          Instr.IntBin("%sig2", IntBinOp.And, CoreType.I64, Operand.Local("%ws2"), Operand.Lit(CoreType.I64, Val.Bits(64, 127))),
          Instr.ICmp("%ok9", CmpPred.Eq, CoreType.I64, Operand.Local("%sig2"), Operand.Lit(CoreType.I64, Val.Bits(64, 9)))
        ],
        term := Term.Br(Operand.Local("%ok9"), "s10", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 9))])
      },
      Block {
        label := "s10", params := [], cold := false,
        instrs := [
          ; 10. Fork + alarm_ms(40) + wait4 -> SIGALRM(14)
          Instr.Call(["%pid3"], "@sys_fork", []),
          Instr.ICmp("%is_ch3", CmpPred.Eq, CoreType.I64, Operand.Local("%pid3"), Operand.Lit(CoreType.I64, Val.Bits(64, 0)))
        ],
        term := Term.Br(Operand.Local("%is_ch3"), "ch3", [], "par3", [])
      },
      Block {
        label := "ch3", params := [], cold := false,
        instrs := [
          Instr.Call(["%ar"], "@sys_alarm_ms", [Operand.Lit(CoreType.I64, Val.Bits(64, 40))]),
          Instr.Call(["%sp3"], "@spin_forever", [])
        ],
        term := Term.Trap
      },
      Block {
        label := "par3", params := [], cold := false,
        instrs := [
          Instr.Call(["%ws3"], "@sys_wait4", [Operand.Local("%pid3"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
          Instr.IntBin("%sig3", IntBinOp.And, CoreType.I64, Operand.Local("%ws3"), Operand.Lit(CoreType.I64, Val.Bits(64, 127))),
          Instr.ICmp("%ok10", CmpPred.Eq, CoreType.I64, Operand.Local("%sig3"), Operand.Lit(CoreType.I64, Val.Bits(64, 14)))
        ],
        term := Term.Br(Operand.Local("%ok10"), "s11", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 10))])
      },
      Block {
        label := "s11", params := [], cold := false,
        instrs := [
          ; 11. mkdir + open/close + getdents64 + unlink + unmap
          Instr.Addr("%dp", "@cov_dir"),
          Instr.Addr("%fp", "@cov_file"),
          Instr.Call(["%mkr"], "@sys_mkdir", [Operand.Local("%dp"), Operand.Lit(CoreType.I64, Val.Bits(64, dir_bs.length)), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
          Instr.Call(["%ffd"], "@sys_open", [Operand.Local("%fp"), Operand.Lit(CoreType.I64, Val.Bits(64, file_bs.length)), Operand.Lit(CoreType.I32, Val.Bits(32, 1)), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
          Instr.Call(["%c1r"], "@sys_close", [Operand.Local("%ffd")]),
          Instr.Call(["%dfd"], "@sys_open", [Operand.Local("%dp"), Operand.Lit(CoreType.I64, Val.Bits(64, dir_bs.length)), Operand.Lit(CoreType.I32, Val.Bits(32, 0)), Operand.Lit(CoreType.I32, Val.Bits(32, 0))]),
          Instr.Alloca("%dbuf", CoreType.Array(1024, CoreType.I8), 8),
          Instr.Call(["%gd"], "@sys_getdents64", [Operand.Local("%dfd"), Operand.Local("%dbuf"), Operand.Lit(CoreType.I64, Val.Bits(64, 1024))]),
          Instr.Call(["%c2r"], "@sys_close", [Operand.Local("%dfd")]),
          Instr.Call(["%ulr"], "@sys_unlink", [Operand.Local("%fp"), Operand.Lit(CoreType.I64, Val.Bits(64, file_bs.length))]),
          Instr.Call(["%umr"], "@sys_unmap", [Operand.Local("%shm"), Operand.Lit(CoreType.I64, Val.Bits(64, 65536))]),
          Instr.ICmp("%ok11a", CmpPred.Eq, CoreType.I32, Operand.Local("%mkr"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))),
          Instr.ICmp("%ok11b", CmpPred.Sgt, CoreType.I64, Operand.Local("%gd"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),
          Instr.ICmp("%ok11c", CmpPred.Eq, CoreType.I32, Operand.Local("%ulr"), Operand.Lit(CoreType.I32, Val.Bits(32, 0))),
          Instr.IntBin("%ok11t", IntBinOp.And, CoreType.I1, Operand.Local("%ok11a"), Operand.Local("%ok11b")),
          Instr.IntBin("%ok11", IntBinOp.And, CoreType.I1, Operand.Local("%ok11t"), Operand.Local("%ok11c"))
        ],
        term := Term.Br(Operand.Local("%ok11"), "pass", [], "fail", [Operand.Lit(CoreType.I32, Val.Bits(32, 11))])
      },
      Block { label := "pass", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 42))]) },
      Block { label := "fail", params := [Param { name := "%ec", ty := CoreType.I32 }], cold := false, instrs := [], term := Term.Ret([Operand.Local("%ec")]) }
    ]
  }

  make_ir_module(CoreProgram {
    globals := [g_dir, g_file],
    fns := [fn_branch, fn_loop, fn_scan, fn_spin, fn_main],
    externs := [
      ext_open, ext_close, ext_unmap, ext_exit,
      ext_cov_get, ext_cov_set, ext_cov_rst, ext_cov_sz,
      ext_map_sh, ext_fork, ext_wait4, ext_kill, ext_alarm, ext_mkdir, ext_unlink, ext_getdents
    ],
    arch_defs := []
  })
}

def chk_emit_x86_cov_ld(tmp_dir : String) → CompileResult {
  compile_module(chk_cov_sys_prog(tmp_dir), ir_with_coverage({ chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1, standalone_exec := true }, true))
}
def chk_emit_x86_cov_cc(tmp_dir : String) → CompileResult {
  compile_module(chk_cov_sys_prog(tmp_dir), ir_with_coverage({ chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1, standalone_exec := false }, true))
}
def chk_emit_a64_cov_ld(tmp_dir : String) → CompileResult {
  compile_module(chk_cov_sys_prog(tmp_dir), ir_with_coverage({ chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O1, standalone_exec := true }, true))
}

; ---- 4-Shard Object Emission & Pure-Lemmy elf64_merge_objs Suite ----
; 8 functions spread across 4 shards (fn_idx mod 4):
;   shard 0: @sh_f0, @sh_f4 (+ globals, syscall stubs, _start)
;   shard 1: @sh_f1, @sh_f5
;   shard 2: @sh_f2 (f64 .Lro pool), @sh_f6
;   shard 3: @sh_f3 (f64 .Lro pool), @main (cross-shard _start -> @main!)
def chk_sharded_prog() → IrModule {
  let msg_bs = String.toBytes("SHARD_OK\n")
  let g_msg = GlobalDecl {
    name := "@sh_msg", ty := CoreType.Array(msg_bs.length, CoreType.I8),
    writable := false, align_opt := 16,
    init_val := Val.Agg(msg_bs.map(fun (b : Nat) ⇒ Val.Bits(8, b))), sym_refs := []
  }
  let g_ro = GlobalDecl {
    name := "@sh_ro_val", ty := CoreType.I64, writable := false, align_opt := 16,
    init_val := Val.Bits(64, 10), sym_refs := []
  }
  let g_bss = GlobalDecl {
    name := "@sh_bss_acc", ty := CoreType.I64, writable := true, align_opt := 8,
    init_val := Val.Bits(64, 0), sym_refs := []
  }
  let g_dptr = GlobalDecl {
    name := "@sh_data_ptr", ty := CoreType.Ptr, writable := true, align_opt := 8,
    init_val := Val.Bits(64, 0), sym_refs := [SymRef { offset := 0, sym := "@sh_ro_val" }]
  }
  let ext_write = ExternDecl {
    name := "@sys_write", is_c := false, extern_sym := "write",
    params := [Param { name := "%fd", ty := CoreType.I32 }, Param { name := "%p", ty := CoreType.Ptr }, Param { name := "%n", ty := CoreType.I64 }],
    results := [CoreType.I64]
  }
  let f0 = FnDecl {
    name := "@sh_f0", export_info := none, inline_hint := InlineHint.Never,
    params := [], results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.Call(["%a"], "@sh_f1", []),
        Instr.Call(["%b"], "@sh_f2", []),
        Instr.IntBin("%s", IntBinOp.Add, CoreType.I64, Operand.Local("%a"), Operand.Local("%b"))
      ],
      term := Term.Ret([Operand.Local("%s")])
    }]
  }
  let f1 = FnDecl {
    name := "@sh_f1", export_info := none, inline_hint := InlineHint.Never,
    params := [], results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.Addr("%rp", "@sh_ro_val"),
        Instr.Load("%rv", CoreType.I64, Operand.Local("%rp"), 8),
        Instr.Call(["%c"], "@sh_f3", []),
        Instr.IntBin("%s", IntBinOp.Add, CoreType.I64, Operand.Local("%rv"), Operand.Local("%c"))
      ],
      term := Term.Ret([Operand.Local("%s")])
    }]
  }
  ; f2: 1.5 (0x3ff8000000000000=4609434218613702656) + 2.5 (0x4004000000000000=4612811918334230528) = 4.0 -> 4 + sh_f5(7) = 11
  let f2 = FnDecl {
    name := "@sh_f2", export_info := none, inline_hint := InlineHint.Never,
    params := [], results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.FhwBin("%fs", FhwBinOp.Add, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 4609434218613702656)), Operand.Lit(CoreType.F64, Val.Bits(64, 4612811918334230528))),
        Instr.FhwCvt("%fi", FhwCvtOp.FpToSi, CoreType.F64, Operand.Local("%fs"), CoreType.I64),
        Instr.Call(["%d"], "@sh_f5", []),
        Instr.IntBin("%s", IntBinOp.Add, CoreType.I64, Operand.Local("%fi"), Operand.Local("%d"))
      ],
      term := Term.Ret([Operand.Local("%s")])
    }]
  }
  ; f3: 3.5 (0x400c000000000000=4615063718147915776) + 4.5 (0x4012000000000000=4616752568008179712) = 8.0 -> 8 + sh_f6(9) = 17
  let f3 = FnDecl {
    name := "@sh_f3", export_info := none, inline_hint := InlineHint.Never,
    params := [], results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.FhwBin("%fs", FhwBinOp.Add, CoreType.F64, Operand.Lit(CoreType.F64, Val.Bits(64, 4615063718147915776)), Operand.Lit(CoreType.F64, Val.Bits(64, 4616752568008179712))),
        Instr.FhwCvt("%fi", FhwCvtOp.FpToSi, CoreType.F64, Operand.Local("%fs"), CoreType.I64),
        Instr.Call(["%e"], "@sh_f6", []),
        Instr.IntBin("%s", IntBinOp.Add, CoreType.I64, Operand.Local("%fi"), Operand.Local("%e"))
      ],
      term := Term.Ret([Operand.Local("%s")])
    }]
  }
  ; f4: writes 4 into @sh_bss_acc, loads *@sh_data_ptr (=10), returns 4 + 10 = 14
  let f4 = FnDecl {
    name := "@sh_f4", export_info := none, inline_hint := InlineHint.Never,
    params := [], results := [CoreType.I64],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.Addr("%bp", "@sh_bss_acc"),
        Instr.Store(CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 4)), Operand.Local("%bp"), 8),
        Instr.Load("%bv", CoreType.I64, Operand.Local("%bp"), 8),
        Instr.Addr("%dp", "@sh_data_ptr"),
        Instr.Load("%tp", CoreType.Ptr, Operand.Local("%dp"), 8),
        Instr.Load("%tv", CoreType.I64, Operand.Local("%tp"), 8),
        Instr.IntBin("%s", IntBinOp.Add, CoreType.I64, Operand.Local("%bv"), Operand.Local("%tv"))
      ],
      term := Term.Ret([Operand.Local("%s")])
    }]
  }
  let f5 = FnDecl {
    name := "@sh_f5", export_info := none, inline_hint := InlineHint.Never,
    params := [], results := [CoreType.I64],
    blocks := [Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Lit(CoreType.I64, Val.Bits(64, 7))]) }]
  }
  let f6 = FnDecl {
    name := "@sh_f6", export_info := none, inline_hint := InlineHint.Never,
    params := [], results := [CoreType.I64],
    blocks := [Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Lit(CoreType.I64, Val.Bits(64, 9))]) }]
  }
  ; Expected total: f0 = f1(10 + f3(8+9=17) = 27) + f2(4+7 = 11) = 38; f4 = 14; total = 52; 52 - 10 = 42!
  let f_main = FnDecl {
    name := "@main", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [CoreType.I32],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.Addr("%mp", "@sh_msg"),
        Instr.Call(["%nw"], "@sys_write", [Operand.Lit(CoreType.I32, Val.Bits(32, 1)), Operand.Local("%mp"), Operand.Lit(CoreType.I64, Val.Bits(64, msg_bs.length))]),
        Instr.Call(["%v0"], "@sh_f0", []),
        Instr.Call(["%v4"], "@sh_f4", []),
        Instr.IntBin("%tot", IntBinOp.Add, CoreType.I64, Operand.Local("%v0"), Operand.Local("%v4")),
        Instr.IntBin("%res", IntBinOp.Sub, CoreType.I64, Operand.Local("%tot"), Operand.Lit(CoreType.I64, Val.Bits(64, 10))),
        Instr.Conv("%rc", ConvOp.Trunc, CoreType.I64, Operand.Local("%res"), CoreType.I32)
      ],
      term := Term.Ret([Operand.Local("%rc")])
    }]
  }
  make_ir_module(CoreProgram {
    globals := [g_msg, g_ro, g_bss, g_dptr],
    fns := [f0, f1, f2, f3, f4, f5, f6, f_main],
    externs := [ext_write],
    arch_defs := []
  })
}

def chk_emit_shard(tgt : Target, k : Nat) → CompileResult {
  let base_opts = { chk_mebro_opts(tgt) with opt := OptLevel.O0, standalone_exec := true }
  compile_module(chk_sharded_prog(), ir_with_shard(base_opts, k, 4))
}

def chk_emit_x86_sh0() → CompileResult { chk_emit_shard(Target.X86_64, 0) }
def chk_emit_x86_sh1() → CompileResult { chk_emit_shard(Target.X86_64, 1) }
def chk_emit_x86_sh2() → CompileResult { chk_emit_shard(Target.X86_64, 2) }
def chk_emit_x86_sh3() → CompileResult { chk_emit_shard(Target.X86_64, 3) }
def chk_emit_a64_sh0() → CompileResult { chk_emit_shard(Target.Aarch64, 0) }
def chk_emit_a64_sh1() → CompileResult { chk_emit_shard(Target.Aarch64, 1) }
def chk_emit_a64_sh2() → CompileResult { chk_emit_shard(Target.Aarch64, 2) }
def chk_emit_a64_sh3() → CompileResult { chk_emit_shard(Target.Aarch64, 3) }

def chk_merge_4_shards(m : IrModule, base_opts : BuildOpts) → CompileResult {
  var objs : List[List[Nat]] = []
  for k in 0..4 {
    match compile_module(m, ir_with_shard(base_opts, k, 4)) {
      CompileResult.Ok(bs, _) ⇒ { objs = objs ++ [bs] }
      CompileResult.Err(e) ⇒ return CompileResult.Err(e)
    }
  }
  match elf64_merge_objs(objs) {
    Result.Err(e) ⇒ CompileResult.Err(e)
    Result.Ok(merged1) ⇒
      match elf64_merge_objs(objs) {
        Result.Err(e) ⇒ CompileResult.Err(e)
        Result.Ok(merged2) ⇒
          if merged1 == merged2 then CompileResult.Ok(merged1, ["elf64_merge_objs"])
          else CompileResult.Err("elf64_merge_objs: non-deterministic output")
      }
  }
}

def chk_emit_x86_merged() → CompileResult {
  chk_merge_4_shards(chk_sharded_prog(), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O0, standalone_exec := true })
}
def chk_emit_a64_merged() → CompileResult {
  chk_merge_4_shards(chk_sharded_prog(), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O0, standalone_exec := true })
}
def chk_emit_x86_cov_merged(tmp_dir : String) → CompileResult {
  chk_merge_4_shards(chk_cov_sys_prog(tmp_dir), ir_with_coverage({ chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1, standalone_exec := true }, true))
}
def chk_emit_a64_cov_merged(tmp_dir : String) → CompileResult {
  chk_merge_4_shards(chk_cov_sys_prog(tmp_dir), ir_with_coverage({ chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O1, standalone_exec := true }, true))
}

def chk_emit_spv() → CompileResult {
  compile_module(chk_gpu_saxpy_module(), { chk_mebro_opts(Target.SpirV) with opt := OptLevel.O1 })
}
def chk_emit_wgsl() → CompileResult {
  compile_module(chk_gpu_saxpy_module(), { chk_mebro_opts(Target.Wgsl) with opt := OptLevel.O1 })
}

; ---- Surface 3 x86_64 refinement regressions (narrow PtrToInt/IntToPtr, exact i128 UMulOvf/SMulOvf,
;      Term.Become with sret, and exact traps on DCE + trapping arithmetic) ----
def chk_s3_x86_ok_prog() → IrModule {
  let sret_ty = CoreType.Struct([
    FieldType { ty := CoreType.I64, align_override := 0 },
    FieldType { ty := CoreType.I64, align_override := 0 },
    FieldType { ty := CoreType.I64, align_override := 0 }
  ])
  let fn_callee = FnDecl {
    name := "@s3_callee", export_info := none, inline_hint := InlineHint.Default,
    params := [Param { name := "%x", ty := CoreType.I64 }],
    results := [sret_ty],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        Instr.Alloca("%p", sret_ty, 8),
        Instr.FieldPtr("%f0", sret_ty, Operand.Local("%p"), 0),
        Instr.FieldPtr("%f1", sret_ty, Operand.Local("%p"), 1),
        Instr.FieldPtr("%f2", sret_ty, Operand.Local("%p"), 2),
        Instr.IntBin("%v1", IntBinOp.Add, CoreType.I64, Operand.Local("%x"), Operand.Lit(CoreType.I64, Val.Bits(64, 10))),
        Instr.IntBin("%v2", IntBinOp.Add, CoreType.I64, Operand.Local("%x"), Operand.Lit(CoreType.I64, Val.Bits(64, 20))),
        Instr.Store(CoreType.I64, Operand.Local("%x"), Operand.Local("%f0"), 8),
        Instr.Store(CoreType.I64, Operand.Local("%v1"), Operand.Local("%f1"), 8),
        Instr.Store(CoreType.I64, Operand.Local("%v2"), Operand.Local("%f2"), 8),
        Instr.Load("%res", sret_ty, Operand.Local("%p"), 8)
      ],
      term := Term.Ret([Operand.Local("%res")])
    }]
  }
  let fn_wrap = FnDecl {
    name := "@s3_wrap", export_info := none, inline_hint := InlineHint.Default,
    params := [Param { name := "%x", ty := CoreType.I64 }],
    results := [sret_ty],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [],
      term := Term.Become("@s3_callee", [Operand.Local("%x")])
    }]
  }
  let fn_main = FnDecl {
    name := "@main", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [CoreType.I32],
    blocks := [Block {
      label := "entry", params := [], cold := false,
      instrs := [
        ; 1. Narrow PtrToInt / IntToPtr (i32, i16, i8, i1) mask & zero-extend cleanly
        Instr.Alloca("%sp", CoreType.I64, 8),
        Instr.Conv("%x32", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%sp"), CoreType.I32),
        Instr.Conv("%q32", ConvOp.IntToPtr, CoreType.I32, Operand.Local("%x32"), CoreType.Ptr),
        Instr.Conv("%q32_64", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%q32"), CoreType.I64),
        Instr.IntBin("%hi32", IntBinOp.LShr, CoreType.I64, Operand.Local("%q32_64"), Operand.Lit(CoreType.I64, Val.Bits(64, 32))),
        Instr.ICmp("%ok_p32", CmpPred.Eq, CoreType.I64, Operand.Local("%hi32"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),
        Instr.Conv("%x1", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%sp"), CoreType.I1),
        Instr.Conv("%q1", ConvOp.IntToPtr, CoreType.I1, Operand.Local("%x1"), CoreType.Ptr),
        Instr.Conv("%q1_64", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%q1"), CoreType.I64),
        Instr.ICmp("%ok_p1", CmpPred.Eq, CoreType.I64, Operand.Local("%q1_64"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),
        Instr.Conv("%x8", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%sp"), CoreType.I8),
        Instr.Conv("%q8", ConvOp.IntToPtr, CoreType.I8, Operand.Local("%x8"), CoreType.Ptr),
        Instr.Conv("%q8_64", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%q8"), CoreType.I64),
        Instr.IntBin("%hi8", IntBinOp.LShr, CoreType.I64, Operand.Local("%q8_64"), Operand.Lit(CoreType.I64, Val.Bits(64, 8))),
        Instr.ICmp("%ok_p8", CmpPred.Eq, CoreType.I64, Operand.Local("%hi8"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),
        Instr.Conv("%x16", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%sp"), CoreType.I16),
        Instr.Conv("%q16", ConvOp.IntToPtr, CoreType.I16, Operand.Local("%x16"), CoreType.Ptr),
        Instr.Conv("%q16_64", ConvOp.PtrToInt, CoreType.Ptr, Operand.Local("%q16"), CoreType.I64),
        Instr.IntBin("%hi16", IntBinOp.LShr, CoreType.I64, Operand.Local("%q16_64"), Operand.Lit(CoreType.I64, Val.Bits(64, 16))),
        Instr.ICmp("%ok_p16", CmpPred.Eq, CoreType.I64, Operand.Local("%hi16"), Operand.Lit(CoreType.I64, Val.Bits(64, 0))),

        ; 2. Exact i128 UMulOvf & SMulOvf edge cases (product AND overflow flag)
        Instr.Const("%c_m1", CoreType.I128, Val.Bits(128, 340282366920938463463374607431768211455)),
        Instr.Const("%c_min", CoreType.I128, Val.Bits(128, 170141183460469231731687303715884105728)),
        Instr.Const("%c_max", CoreType.I128, Val.Bits(128, 170141183460469231731687303715884105727)),
        Instr.Const("%c_nmax", CoreType.I128, Val.Bits(128, 170141183460469231731687303715884105729)),
        Instr.Const("%c_u64m", CoreType.I128, Val.Bits(128, 18446744073709551615)),
        Instr.Const("%c_u64p1", CoreType.I128, Val.Bits(128, 18446744073709551617)),
        Instr.Const("%c_u64p2", CoreType.I128, Val.Bits(128, 18446744073709551618)),
        Instr.Const("%c_p63", CoreType.I128, Val.Bits(128, 9223372036854775808)),
        Instr.Const("%c_p64", CoreType.I128, Val.Bits(128, 18446744073709551616)),
        Instr.Const("%c_n64", CoreType.I128, Val.Bits(128, 340282366920938463444927863358058659840)),
        Instr.Const("%c_n64m1", CoreType.I128, Val.Bits(128, 340282366920938463444927863358058659839)),
        ; umul(2^127, 2) -> (0, 1)
        Instr.IntOvf("%up1", "%uo1", OvfOp.UMulOvf, CoreType.I128, Operand.Local("%c_min"), Operand.Lit(CoreType.I128, Val.Bits(128, 2))),
        Instr.ICmp("%ok_u1a", CmpPred.Eq, CoreType.I128, Operand.Local("%up1"), Operand.Lit(CoreType.I128, Val.Bits(128, 0))),
        Instr.IntBin("%ok_u1", IntBinOp.And, CoreType.I1, Operand.Local("%ok_u1a"), Operand.Local("%uo1")),
        ; umul(2^64-1, 2^64-1) -> (2^128 - 2*2^64 + 1, 0)
        Instr.IntOvf("%up2", "%uo2", OvfOp.UMulOvf, CoreType.I128, Operand.Local("%c_u64m"), Operand.Local("%c_u64m")),
        Instr.ICmp("%ok_u2a", CmpPred.Eq, CoreType.I128, Operand.Local("%up2"), Operand.Lit(CoreType.I128, Val.Bits(128, 340282366920938463426481119284349108225))),
        Instr.ICmp("%ok_u2b", CmpPred.Eq, CoreType.I1, Operand.Local("%uo2"), Operand.Lit(CoreType.I1, Val.Bits(1, 0))),
        Instr.IntBin("%ok_u2", IntBinOp.And, CoreType.I1, Operand.Local("%ok_u2a"), Operand.Local("%ok_u2b")),
        ; umul(2^64+1, 2^64-1) -> (2^128-1, 0); umul(2^64+2, 2^64-1) -> (2^64-2, 1)
        Instr.IntOvf("%up3", "%uo3", OvfOp.UMulOvf, CoreType.I128, Operand.Local("%c_u64p1"), Operand.Local("%c_u64m")),
        Instr.ICmp("%ok_u3a", CmpPred.Eq, CoreType.I128, Operand.Local("%up3"), Operand.Local("%c_m1")),
        Instr.ICmp("%ok_u3b", CmpPred.Eq, CoreType.I1, Operand.Local("%uo3"), Operand.Lit(CoreType.I1, Val.Bits(1, 0))),
        Instr.IntBin("%ok_u3", IntBinOp.And, CoreType.I1, Operand.Local("%ok_u3a"), Operand.Local("%ok_u3b")),
        Instr.IntOvf("%up4", "%uo4", OvfOp.UMulOvf, CoreType.I128, Operand.Local("%c_u64p2"), Operand.Local("%c_u64m")),
        Instr.ICmp("%ok_u4a", CmpPred.Eq, CoreType.I128, Operand.Local("%up4"), Operand.Lit(CoreType.I128, Val.Bits(128, 18446744073709551614))),
        Instr.IntBin("%ok_u4", IntBinOp.And, CoreType.I1, Operand.Local("%ok_u4a"), Operand.Local("%uo4")),
        ; smul(-1, -1) -> (1, 0); smul(MIN, 1) -> (MIN, 0); smul(MIN, -1) -> (MIN, 1); smul(MIN, 0) -> (0, 0)
        Instr.IntOvf("%sp1", "%so1", OvfOp.SMulOvf, CoreType.I128, Operand.Local("%c_m1"), Operand.Local("%c_m1")),
        Instr.ICmp("%ok_s1a", CmpPred.Eq, CoreType.I128, Operand.Local("%sp1"), Operand.Lit(CoreType.I128, Val.Bits(128, 1))),
        Instr.ICmp("%ok_s1b", CmpPred.Eq, CoreType.I1, Operand.Local("%so1"), Operand.Lit(CoreType.I1, Val.Bits(1, 0))),
        Instr.IntBin("%ok_s1", IntBinOp.And, CoreType.I1, Operand.Local("%ok_s1a"), Operand.Local("%ok_s1b")),
        Instr.IntOvf("%sp2", "%so2", OvfOp.SMulOvf, CoreType.I128, Operand.Local("%c_min"), Operand.Lit(CoreType.I128, Val.Bits(128, 1))),
        Instr.ICmp("%ok_s2a", CmpPred.Eq, CoreType.I128, Operand.Local("%sp2"), Operand.Local("%c_min")),
        Instr.ICmp("%ok_s2b", CmpPred.Eq, CoreType.I1, Operand.Local("%so2"), Operand.Lit(CoreType.I1, Val.Bits(1, 0))),
        Instr.IntBin("%ok_s2", IntBinOp.And, CoreType.I1, Operand.Local("%ok_s2a"), Operand.Local("%ok_s2b")),
        Instr.IntOvf("%sp3", "%so3", OvfOp.SMulOvf, CoreType.I128, Operand.Local("%c_min"), Operand.Local("%c_m1")),
        Instr.ICmp("%ok_s3a", CmpPred.Eq, CoreType.I128, Operand.Local("%sp3"), Operand.Local("%c_min")),
        Instr.IntBin("%ok_s3", IntBinOp.And, CoreType.I1, Operand.Local("%ok_s3a"), Operand.Local("%so3")),
        Instr.IntOvf("%sp4", "%so4", OvfOp.SMulOvf, CoreType.I128, Operand.Local("%c_min"), Operand.Lit(CoreType.I128, Val.Bits(128, 0))),
        Instr.ICmp("%ok_s4a", CmpPred.Eq, CoreType.I128, Operand.Local("%sp4"), Operand.Lit(CoreType.I128, Val.Bits(128, 0))),
        Instr.ICmp("%ok_s4b", CmpPred.Eq, CoreType.I1, Operand.Local("%so4"), Operand.Lit(CoreType.I1, Val.Bits(1, 0))),
        Instr.IntBin("%ok_s4", IntBinOp.And, CoreType.I1, Operand.Local("%ok_s4a"), Operand.Local("%ok_s4b")),
        ; smul(-2^64, 2^63) -> (MIN, 0); smul(-2^64-1, 2^63) -> ovf=1; smul(2^63, 2^64) -> ovf=1; smul(MAX, -1) -> (-MAX, 0)
        Instr.IntOvf("%sp5", "%so5", OvfOp.SMulOvf, CoreType.I128, Operand.Local("%c_n64"), Operand.Local("%c_p63")),
        Instr.ICmp("%ok_s5a", CmpPred.Eq, CoreType.I128, Operand.Local("%sp5"), Operand.Local("%c_min")),
        Instr.ICmp("%ok_s5b", CmpPred.Eq, CoreType.I1, Operand.Local("%so5"), Operand.Lit(CoreType.I1, Val.Bits(1, 0))),
        Instr.IntBin("%ok_s5", IntBinOp.And, CoreType.I1, Operand.Local("%ok_s5a"), Operand.Local("%ok_s5b")),
        Instr.IntOvf("%sp6", "%so6", OvfOp.SMulOvf, CoreType.I128, Operand.Local("%c_n64m1"), Operand.Local("%c_p63")),
        Instr.IntOvf("%sp7", "%so7", OvfOp.SMulOvf, CoreType.I128, Operand.Local("%c_p63"), Operand.Local("%c_p64")),
        Instr.IntOvf("%sp8", "%so8", OvfOp.SMulOvf, CoreType.I128, Operand.Local("%c_max"), Operand.Local("%c_m1")),
        Instr.ICmp("%ok_s8a", CmpPred.Eq, CoreType.I128, Operand.Local("%sp8"), Operand.Local("%c_nmax")),
        Instr.ICmp("%ok_s8b", CmpPred.Eq, CoreType.I1, Operand.Local("%so8"), Operand.Lit(CoreType.I1, Val.Bits(1, 0))),
        Instr.IntBin("%ok_s8", IntBinOp.And, CoreType.I1, Operand.Local("%ok_s8a"), Operand.Local("%ok_s8b")),

        ; 3. Term.Become with sret {i64, i64, i64}
        Instr.Call(["%bs"], "@s3_wrap", [Operand.Lit(CoreType.I64, Val.Bits(64, 7))]),
        Instr.ExtractValue("%ba", sret_ty, Operand.Local("%bs"), 0),
        Instr.ExtractValue("%bb", sret_ty, Operand.Local("%bs"), 1),
        Instr.ExtractValue("%bc", sret_ty, Operand.Local("%bs"), 2),
        Instr.IntBin("%bab", IntBinOp.Add, CoreType.I64, Operand.Local("%ba"), Operand.Local("%bb")),
        Instr.IntBin("%bsum", IntBinOp.Add, CoreType.I64, Operand.Local("%bab"), Operand.Local("%bc")),
        Instr.ICmp("%ok_bec", CmpPred.Eq, CoreType.I64, Operand.Local("%bsum"), Operand.Lit(CoreType.I64, Val.Bits(64, 51))),

        ; 4. Valid non-trapping *Nuw / *Nsw / *Exact / Shl / LShrExact / AShrExact (64-bit, i8, i128)
        Instr.IntBin("%nv1", IntBinOp.AddNuw, CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 10)), Operand.Lit(CoreType.I64, Val.Bits(64, 20))),
        Instr.IntBin("%nv2", IntBinOp.SubNuw, CoreType.I64, Operand.Local("%nv1"), Operand.Lit(CoreType.I64, Val.Bits(64, 5))),
        Instr.IntBin("%nv3", IntBinOp.MulNuw, CoreType.I64, Operand.Local("%nv2"), Operand.Lit(CoreType.I64, Val.Bits(64, 4))),
        Instr.IntBin("%nv4", IntBinOp.UDivExact, CoreType.I64, Operand.Local("%nv3"), Operand.Lit(CoreType.I64, Val.Bits(64, 5))),
        Instr.IntBin("%nv5", IntBinOp.LShrExact, CoreType.I64, Operand.Local("%nv4"), Operand.Lit(CoreType.I64, Val.Bits(64, 2))),
        Instr.ICmp("%ok_nv1", CmpPred.Eq, CoreType.I64, Operand.Local("%nv5"), Operand.Lit(CoreType.I64, Val.Bits(64, 5))),
        Instr.IntBin("%ns1", IntBinOp.AShrExact, CoreType.I8, Operand.Lit(CoreType.I8, Val.Bits(8, 252)), Operand.Lit(CoreType.I8, Val.Bits(8, 2))),
        Instr.ICmp("%ok_nv2", CmpPred.Eq, CoreType.I8, Operand.Local("%ns1"), Operand.Lit(CoreType.I8, Val.Bits(8, 255))),

        ; Combine all checks -> return 42 iff every single check passes
        Instr.IntBin("%g1", IntBinOp.And, CoreType.I1, Operand.Local("%ok_p32"), Operand.Local("%ok_p1")),
        Instr.IntBin("%g2", IntBinOp.And, CoreType.I1, Operand.Local("%ok_p8"), Operand.Local("%ok_p16")),
        Instr.IntBin("%g3", IntBinOp.And, CoreType.I1, Operand.Local("%ok_u1"), Operand.Local("%ok_u2")),
        Instr.IntBin("%g4", IntBinOp.And, CoreType.I1, Operand.Local("%ok_u3"), Operand.Local("%ok_u4")),
        Instr.IntBin("%g5", IntBinOp.And, CoreType.I1, Operand.Local("%ok_s1"), Operand.Local("%ok_s2")),
        Instr.IntBin("%g6", IntBinOp.And, CoreType.I1, Operand.Local("%ok_s3"), Operand.Local("%ok_s4")),
        Instr.IntBin("%g7", IntBinOp.And, CoreType.I1, Operand.Local("%ok_s5"), Operand.Local("%so6")),
        Instr.IntBin("%g8", IntBinOp.And, CoreType.I1, Operand.Local("%so7"), Operand.Local("%ok_s8")),
        Instr.IntBin("%g9", IntBinOp.And, CoreType.I1, Operand.Local("%ok_bec"), Operand.Local("%ok_nv1")),
        Instr.IntBin("%g10", IntBinOp.And, CoreType.I1, Operand.Local("%g9"), Operand.Local("%ok_nv2")),
        Instr.IntBin("%h1", IntBinOp.And, CoreType.I1, Operand.Local("%g1"), Operand.Local("%g2")),
        Instr.IntBin("%h2", IntBinOp.And, CoreType.I1, Operand.Local("%g3"), Operand.Local("%g4")),
        Instr.IntBin("%h3", IntBinOp.And, CoreType.I1, Operand.Local("%g5"), Operand.Local("%g6")),
        Instr.IntBin("%h4", IntBinOp.And, CoreType.I1, Operand.Local("%g7"), Operand.Local("%g8")),
        Instr.IntBin("%h12", IntBinOp.And, CoreType.I1, Operand.Local("%h1"), Operand.Local("%h2")),
        Instr.IntBin("%h34", IntBinOp.And, CoreType.I1, Operand.Local("%h3"), Operand.Local("%h4")),
        Instr.IntBin("%h14", IntBinOp.And, CoreType.I1, Operand.Local("%h12"), Operand.Local("%h34")),
        Instr.IntBin("%hall", IntBinOp.And, CoreType.I1, Operand.Local("%h14"), Operand.Local("%g10")),
        Instr.Select("%ec", CoreType.I1, Operand.Local("%hall"), CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 42)), Operand.Lit(CoreType.I32, Val.Bits(32, 99)))
      ],
      term := Term.Ret([Operand.Local("%ec")])
    }]
  }
  make_ir_module(CoreProgram { globals := [], fns := [fn_callee, fn_wrap, fn_main], externs := [], arch_defs := [] })
}

def chk_emit_x86_s3_ok_o0() → CompileResult {
  compile_module(chk_s3_x86_ok_prog(), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O0, standalone_exec := true })
}
def chk_emit_x86_s3_ok_o1() → CompileResult {
  compile_module(chk_s3_x86_ok_prog(), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_x86_s3_ok_o2() → CompileResult {
  compile_module(chk_s3_x86_ok_prog(), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O2, standalone_exec := true })
}

def chk_s3_trap_prog(kind : Nat) → IrModule {
  ; Helper @id keeps operands dynamic so const_fold does not see constants; DCE must still keep the dead trapping op!
  let fn_id = FnDecl {
    name := "@id64", export_info := none, inline_hint := InlineHint.Default,
    params := [Param { name := "%x", ty := CoreType.I64 }],
    results := [CoreType.I64],
    blocks := [Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Local("%x")]) }]
  }
  let body : List[Instr] =
    if kind == 0 then [
      Instr.Call(["%z"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 0))]),
      Instr.IntBin("%dead", IntBinOp.UDiv, CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 10)), Operand.Local("%z"))
    ] else if kind == 1 then [
      Instr.Call(["%z"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 0))]),
      Instr.Conv("%np", ConvOp.IntToPtr, CoreType.I64, Operand.Local("%z"), CoreType.Ptr),
      Instr.Load("%dead", CoreType.I64, Operand.Local("%np"), 8)
    ] else if kind == 2 then [
      Instr.Call(["%a"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 18446744073709551615))]),
      Instr.IntBin("%dead", IntBinOp.AddNuw, CoreType.I64, Operand.Local("%a"), Operand.Lit(CoreType.I64, Val.Bits(64, 1)))
    ] else if kind == 3 then [
      Instr.Call(["%a"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 127))]),
      Instr.Conv("%a8", ConvOp.Trunc, CoreType.I64, Operand.Local("%a"), CoreType.I8),
      Instr.IntBin("%dead", IntBinOp.AddNsw, CoreType.I8, Operand.Local("%a8"), Operand.Lit(CoreType.I8, Val.Bits(8, 1)))
    ] else if kind == 4 then [
      Instr.Call(["%a"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 4294967296))]),
      Instr.IntBin("%dead", IntBinOp.MulNuw, CoreType.I64, Operand.Local("%a"), Operand.Local("%a"))
    ] else if kind == 5 then [
      Instr.Call(["%a"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 9223372036854775808))]),
      Instr.IntBin("%dead", IntBinOp.MulNsw, CoreType.I64, Operand.Local("%a"), Operand.Lit(CoreType.I64, Val.Bits(64, 18446744073709551615)))
    ] else if kind == 6 then [
      Instr.Call(["%s"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 64))]),
      Instr.IntBin("%dead", IntBinOp.Shl, CoreType.I64, Operand.Lit(CoreType.I64, Val.Bits(64, 7)), Operand.Local("%s"))
    ] else if kind == 7 then [
      Instr.Call(["%a"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 7))]),
      Instr.IntBin("%dead", IntBinOp.UDivExact, CoreType.I64, Operand.Local("%a"), Operand.Lit(CoreType.I64, Val.Bits(64, 3)))
    ] else if kind == 8 then [
      Instr.Call(["%a"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 5))]),
      Instr.IntBin("%dead", IntBinOp.LShrExact, CoreType.I64, Operand.Local("%a"), Operand.Lit(CoreType.I64, Val.Bits(64, 1)))
    ] else if kind == 9 then [
      Instr.Call(["%a"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 18446744073709551613))]),
      Instr.IntBin("%dead", IntBinOp.AShrExact, CoreType.I64, Operand.Local("%a"), Operand.Lit(CoreType.I64, Val.Bits(64, 1)))
    ] else if kind == 10 then [
      Instr.Call(["%a"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 2147483648))]),
      Instr.Conv("%a32", ConvOp.Trunc, CoreType.I64, Operand.Local("%a"), CoreType.I32),
      Instr.IntBin("%dead", IntBinOp.SDiv, CoreType.I32, Operand.Local("%a32"), Operand.Lit(CoreType.I32, Val.Bits(32, 4294967295)))
    ] else if kind == 11 then [
      Instr.Const("%min128", CoreType.I128, Val.Bits(128, 170141183460469231731687303715884105728)),
      Instr.Const("%m1_128", CoreType.I128, Val.Bits(128, 340282366920938463463374607431768211455)),
      Instr.IntBin("%dead", IntBinOp.MulNsw, CoreType.I128, Operand.Local("%min128"), Operand.Local("%m1_128"))
    ] else if kind == 12 then [
      Instr.Call(["%a"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 9223372036854775808))]),
      Instr.IntBin("%dead", IntBinOp.SDiv, CoreType.I64, Operand.Local("%a"), Operand.Lit(CoreType.I64, Val.Bits(64, 18446744073709551615)))
    ] else if kind == 13 then [
      Instr.Call(["%z"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 0))]),
      Instr.Conv("%z128", ConvOp.ZExt, CoreType.I64, Operand.Local("%z"), CoreType.I128),
      Instr.IntBin("%dead", IntBinOp.UDiv, CoreType.I128, Operand.Lit(CoreType.I128, Val.Bits(128, 7)), Operand.Local("%z128"))
    ] else if kind == 14 then [
      Instr.Const("%min128", CoreType.I128, Val.Bits(128, 170141183460469231731687303715884105728)),
      Instr.Const("%m1_128", CoreType.I128, Val.Bits(128, 340282366920938463463374607431768211455)),
      Instr.IntBin("%dead", IntBinOp.SDiv, CoreType.I128, Operand.Local("%min128"), Operand.Local("%m1_128"))
    ] else if kind == 15 then [
      Instr.Const("%max128", CoreType.I128, Val.Bits(128, 340282366920938463463374607431768211455)),
      Instr.IntBin("%dead", IntBinOp.AddNuw, CoreType.I128, Operand.Local("%max128"), Operand.Lit(CoreType.I128, Val.Bits(128, 1)))
    ] else if kind == 16 then [
      Instr.Call(["%z"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 0))]),
      Instr.Conv("%z128", ConvOp.ZExt, CoreType.I64, Operand.Local("%z"), CoreType.I128),
      Instr.IntBin("%dead", IntBinOp.SubNuw, CoreType.I128, Operand.Local("%z128"), Operand.Lit(CoreType.I128, Val.Bits(128, 1)))
    ] else if kind == 17 then [
      Instr.Call(["%s"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 128))]),
      Instr.Conv("%s128", ConvOp.ZExt, CoreType.I64, Operand.Local("%s"), CoreType.I128),
      Instr.IntBin("%dead", IntBinOp.Shl, CoreType.I128, Operand.Lit(CoreType.I128, Val.Bits(128, 1)), Operand.Local("%s128"))
    ] else if kind == 18 then [
      Instr.Call(["%a"], "@id64", [Operand.Lit(CoreType.I64, Val.Bits(64, 5))]),
      Instr.Conv("%a128", ConvOp.ZExt, CoreType.I64, Operand.Local("%a"), CoreType.I128),
      Instr.IntBin("%dead", IntBinOp.LShrExact, CoreType.I128, Operand.Local("%a128"), Operand.Lit(CoreType.I128, Val.Bits(128, 1)))
    ] else [
      Instr.Const("%v0", CoreType.Vec(4, CoreType.I32), Val.Agg([Val.Bits(32, 4294967295), Val.Bits(32, 0), Val.Bits(32, 0), Val.Bits(32, 0)])),
      Instr.Const("%v1", CoreType.Vec(4, CoreType.I32), Val.Agg([Val.Bits(32, 1), Val.Bits(32, 0), Val.Bits(32, 0), Val.Bits(32, 0)])),
      Instr.IntBin("%dead", IntBinOp.AddNuw, CoreType.Vec(4, CoreType.I32), Operand.Local("%v0"), Operand.Local("%v1"))
    ]
  let fn_main = FnDecl {
    name := "@main", export_info := some(ExportSpec { is_c := false, export_sym := "main" }),
    inline_hint := InlineHint.Default, params := [], results := [CoreType.I32],
    blocks := [Block { label := "entry", params := [], cold := false, instrs := body, term := Term.Ret([Operand.Lit(CoreType.I32, Val.Bits(32, 0))]) }]
  }
  make_ir_module(CoreProgram { globals := [], fns := [fn_id, fn_main], externs := [], arch_defs := [] })
}

def chk_emit_x86_s3_trap(kind : Nat) → CompileResult {
  compile_module(chk_s3_trap_prog(kind), { chk_mebro_opts(Target.X86_64) with opt := OptLevel.O2, standalone_exec := true })
}
def chk_emit_a64_s3_ok_o0() → CompileResult {
  compile_module(chk_s3_x86_ok_prog(), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O0, standalone_exec := true })
}
def chk_emit_a64_s3_ok_o1() → CompileResult {
  compile_module(chk_s3_x86_ok_prog(), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O1, standalone_exec := true })
}
def chk_emit_a64_s3_ok_o2() → CompileResult {
  compile_module(chk_s3_x86_ok_prog(), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O2, standalone_exec := true })
}
def chk_emit_a64_s3_trap(kind : Nat) → CompileResult {
  compile_module(chk_s3_trap_prog(kind), { chk_mebro_opts(Target.Aarch64) with opt := OptLevel.O2, standalone_exec := true })
}
EOF

"$LEMMY0D" -o "$TMPDIR/suite_gen.c" -h "$TMPDIR/suite_gen.h" $BACKEND_SRCS "$TMPDIR/suite.lemmy"

cat > "$TMPDIR/driver.c" <<'EOF'
#define LEMMY0D_RT_IMPL
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "suite_gen.h"

static void write_compile_ok(const char *path, LemVal res) {
  if (res.tag != LEM_ENUM || strcmp(lem_sym_str(res.v.en->var_sym), "CompileResult.Ok") != 0) {
    fprintf(stderr, "FAIL: compile failed for %s: %s\n", path,
            (res.tag == LEM_ENUM && res.v.en->nargs > 0 && res.v.en->args[0].tag == LEM_STR)
                ? res.v.en->args[0].v.str.data : "unknown");
    exit(1);
  }
  LemVal bs = res.v.en->args[0];
  FILE *f = fopen(path, "wb");
  if (!f) { perror(path); exit(1); }
  for (size_t i = 0; i < bs.v.seq->len; i++) {
    fputc((int)(lem_big_to_u64(bs.v.seq->items[i].v.big) & 0xFFu), f);
  }
  fclose(f);
}

int main(int argc, char **argv) {
  uint64_t m_opt, m_gpu, m_mdl;
  char p[512];
  if (argc < 3) return 2;

  m_opt = lem_big_to_u64(lem_fn_chk_run_opt_tests().v.big);
  printf("  opt suite mask    = 0x%lx (expected 0x3ffff)\n", (unsigned long)m_opt);
  if (m_opt != 0x3ffffu) return 10;

  m_gpu = lem_big_to_u64(lem_fn_chk_gpu_reject_suite().v.big);
  printf("  gpu/cabi mask     = 0x%lx (expected 0x7ff)\n", (unsigned long)m_gpu);
  if (m_gpu != 0x7ffu) return 11;

  m_mdl = lem_big_to_u64(lem_fn_chk_models_suite().v.big);
  printf("  models suite mask = 0x%lx (expected 0xfff)\n", (unsigned long)m_mdl);
  if (m_mdl != 0xfffu) return 12;

  snprintf(p, sizeof(p), "%s/x86_cc.o", argv[1]);      write_compile_ok(p, lem_fn_chk_emit_x86_cc());
  snprintf(p, sizeof(p), "%s/x86_ld.o", argv[1]);      write_compile_ok(p, lem_fn_chk_emit_x86_ld());
  snprintf(p, sizeof(p), "%s/x86_nocov.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_x86_nocov());
  snprintf(p, sizeof(p), "%s/x86_adv.o", argv[1]);     write_compile_ok(p, lem_fn_chk_emit_x86_adv());
  snprintf(p, sizeof(p), "%s/x86_interop.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_x86_interop(lem_mk_str(argv[2])));
  snprintf(p, sizeof(p), "%s/a64_cc.o", argv[1]);      write_compile_ok(p, lem_fn_chk_emit_a64_cc());
  snprintf(p, sizeof(p), "%s/a64_ld.o", argv[1]);      write_compile_ok(p, lem_fn_chk_emit_a64_ld());
  snprintf(p, sizeof(p), "%s/a64_nocov.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_a64_nocov());
  snprintf(p, sizeof(p), "%s/a64_adv.o", argv[1]);     write_compile_ok(p, lem_fn_chk_emit_a64_adv());
  snprintf(p, sizeof(p), "%s/x86_large.o", argv[1]);      write_compile_ok(p, lem_fn_chk_emit_x86_large());
  snprintf(p, sizeof(p), "%s/a64_large.o", argv[1]);      write_compile_ok(p, lem_fn_chk_emit_a64_large());
  snprintf(p, sizeof(p), "%s/x86_open_len.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_x86_open_trap_len());
  snprintf(p, sizeof(p), "%s/x86_open_fl3.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_x86_open_trap_fl3());
  snprintf(p, sizeof(p), "%s/x86_open_flneg.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_x86_open_trap_flneg());
  snprintf(p, sizeof(p), "%s/x86_open_mode.o", argv[1]);  write_compile_ok(p, lem_fn_chk_emit_x86_open_trap_mode());
  snprintf(p, sizeof(p), "%s/x86_s3_ok_o0.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_x86_s3_ok_o0());
  snprintf(p, sizeof(p), "%s/x86_s3_ok_o1.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_x86_s3_ok_o1());
  snprintf(p, sizeof(p), "%s/x86_s3_ok_o2.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_x86_s3_ok_o2());
  for (int tk = 0; tk < 12; tk++) {
    snprintf(p, sizeof(p), "%s/x86_s3_trap_%d.o", argv[1], tk);
    write_compile_ok(p, lem_fn_chk_emit_x86_s3_trap(lem_mk_u64((uint64_t)tk)));
  }
  snprintf(p, sizeof(p), "%s/a64_open_len.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_a64_open_trap_len());
  snprintf(p, sizeof(p), "%s/a64_open_fl3.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_a64_open_trap_fl3());
  snprintf(p, sizeof(p), "%s/a64_open_flneg.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_a64_open_trap_flneg());
  snprintf(p, sizeof(p), "%s/a64_open_mode.o", argv[1]);  write_compile_ok(p, lem_fn_chk_emit_a64_open_trap_mode());
  snprintf(p, sizeof(p), "%s/a64_s3_ok_o0.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_a64_s3_ok_o0());
  snprintf(p, sizeof(p), "%s/a64_s3_ok_o1.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_a64_s3_ok_o1());
  snprintf(p, sizeof(p), "%s/a64_s3_ok_o2.o", argv[1]);   write_compile_ok(p, lem_fn_chk_emit_a64_s3_ok_o2());
  for (int tk = 0; tk < 20; tk++) {
    snprintf(p, sizeof(p), "%s/a64_s3_trap_%d.o", argv[1], tk);
    write_compile_ok(p, lem_fn_chk_emit_a64_s3_trap(lem_mk_u64((uint64_t)tk)));
  }
  char d[512];
  snprintf(d, sizeof(d), "%s/cov_x86_ld", argv[1]); snprintf(p, sizeof(p), "%s/x86_cov_ld.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_x86_cov_ld(lem_mk_str(d)));
  snprintf(d, sizeof(d), "%s/cov_x86_cc", argv[1]); snprintf(p, sizeof(p), "%s/x86_cov_cc.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_x86_cov_cc(lem_mk_str(d)));
  snprintf(d, sizeof(d), "%s/cov_a64_ld", argv[1]); snprintf(p, sizeof(p), "%s/a64_cov_ld.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_a64_cov_ld(lem_mk_str(d)));
  snprintf(p, sizeof(p), "%s/x86_sh0.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_x86_sh0());
  snprintf(p, sizeof(p), "%s/x86_sh1.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_x86_sh1());
  snprintf(p, sizeof(p), "%s/x86_sh2.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_x86_sh2());
  snprintf(p, sizeof(p), "%s/x86_sh3.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_x86_sh3());
  snprintf(p, sizeof(p), "%s/a64_sh0.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_a64_sh0());
  snprintf(p, sizeof(p), "%s/a64_sh1.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_a64_sh1());
  snprintf(p, sizeof(p), "%s/a64_sh2.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_a64_sh2());
  snprintf(p, sizeof(p), "%s/a64_sh3.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_a64_sh3());
  snprintf(p, sizeof(p), "%s/x86_merged.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_x86_merged());
  snprintf(p, sizeof(p), "%s/a64_merged.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_a64_merged());
  snprintf(d, sizeof(d), "%s/cov_x86_mg", argv[1]); snprintf(p, sizeof(p), "%s/x86_cov_merged.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_x86_cov_merged(lem_mk_str(d)));
  snprintf(d, sizeof(d), "%s/cov_a64_mg", argv[1]); snprintf(p, sizeof(p), "%s/a64_cov_merged.o", argv[1]); write_compile_ok(p, lem_fn_chk_emit_a64_cov_merged(lem_mk_str(d)));
  snprintf(p, sizeof(p), "%s/saxpy.spv", argv[1]);     write_compile_ok(p, lem_fn_chk_emit_spv());
  snprintf(p, sizeof(p), "%s/saxpy.wgsl", argv[1]);    write_compile_ok(p, lem_fn_chk_emit_wgsl());
  return 0;
}
EOF

$CC $CFLAGS -I"$ROOT" -I"$TMPDIR" "$TMPDIR/driver.c" "$TMPDIR/suite_gen.c" -o "$TMPDIR/driver"

echo "[3/7] Running optimizer, GPU subset (§7.3), C-ABI, and machine model (§7.4) suites..."
"$TMPDIR/driver" "$TMPDIR" "$TMPDIR/io_roundtrip.bin"

echo "[4/7] Verifying X86_64 ELF64 structure, disassembly, linking, and native execution..."
readelf -h "$TMPDIR/x86_cc.o" | grep -q "Advanced Micro Devices X86-64"
readelf -S "$TMPDIR/x86_cc.o" | grep -q "\.note\.GNU-stack"
objdump -dr "$TMPDIR/x86_cc.o" > "$TMPDIR/x86_cc.dis"
if grep -q "(bad)" "$TMPDIR/x86_cc.dis"; then
  echo "FAIL: invalid x86_64 instruction in objdump output" >&2
  exit 1
fi

$CC "$TMPDIR/x86_cc.o" -o "$TMPDIR/prog_x86_cc"
set +e
OUT_CC="$("$TMPDIR/prog_x86_cc")"
RC_CC=$?
set -e
if [ "$OUT_CC" != "HELLO_X86_64" ] || [ "$RC_CC" -ne 42 ]; then
  echo "FAIL: prog_x86_cc output=[$OUT_CC] rc=$RC_CC" >&2
  exit 1
fi

ld "$TMPDIR/x86_ld.o" -o "$TMPDIR/prog_x86_ld"
set +e
OUT_LD="$("$TMPDIR/prog_x86_ld")"
RC_LD=$?
set -e
if [ "$OUT_LD" != "HELLO_X86_64" ] || [ "$RC_LD" -ne 42 ]; then
  echo "FAIL: prog_x86_ld output=[$OUT_LD] rc=$RC_LD" >&2
  exit 1
fi

cat > "$TMPDIR/c_interop.c" <<'EOF'
#include <stdint.h>
#include <stdio.h>
int64_t c_host_add7(int64_t a, int64_t b) { return a + b + 7; }
extern int64_t lemmy_c_interop(int64_t, int64_t, int64_t, int64_t, int64_t, int64_t, int64_t);
int main(void) {
  int64_t r = lemmy_c_interop(1, 2, 3, 4, 5, 6, 7);
  printf("  x86_64 C-ABI/threads/syscalls/floats/probes = %ld\n", (long)r);
  return r == 1 ? 0 : 1;
}
EOF
$CC "$TMPDIR/c_interop.c" "$TMPDIR/x86_interop.o" -o "$TMPDIR/run_interop"
"$TMPDIR/run_interop"

$CC "$TMPDIR/x86_adv.o" -o "$TMPDIR/prog_x86_adv"
set +e
"$TMPDIR/prog_x86_adv"
RC_XADV=$?
set -e
if [ "$RC_XADV" -ne 42 ]; then
  echo "FAIL: prog_x86_adv rc=$RC_XADV (expected 42)" >&2
  exit 1
fi
echo "  x86_64 adversarial regression suite (O2 cross-block/overlap/order/i128-switch/sat-cvt/exact-FMA/vec-FP): exit=42"

for tcase in len fl3 flneg mode; do
  ld "$TMPDIR/x86_open_${tcase}.o" -o "$TMPDIR/prog_x86_open_${tcase}"
  set +e
  (ulimit -c 0; "$TMPDIR/prog_x86_open_${tcase}") >/dev/null 2>&1
  RC_TRAP=$?
  set -e
  if [ "$RC_TRAP" -ne 132 ]; then
    echo "FAIL: x86_64 open trap ($tcase) rc=$RC_TRAP (expected 132 = SIGILL/ud2)" >&2
    exit 1
  fi
done
echo "  x86_64 §1.6 extern \"open\" traps (bad_open_len/bad_open_flags[3,-1]/bad_open_mode): all SIGILL(132) before NULL path read"

for s3opt in o0 o1 o2; do
  ld "$TMPDIR/x86_s3_ok_${s3opt}.o" -o "$TMPDIR/prog_x86_s3_ok_${s3opt}"
  set +e
  "$TMPDIR/prog_x86_s3_ok_${s3opt}"
  RC_S3OK=$?
  set -e
  if [ "$RC_S3OK" -ne 42 ]; then
    echo "FAIL: x86_64 Surface 3 regression (prog_x86_s3_ok_${s3opt}) rc=$RC_S3OK (expected 42)" >&2
    exit 1
  fi
done
for tk in 0 1 2 3 4 5 6 7 8 9 10 11; do
  ld "$TMPDIR/x86_s3_trap_${tk}.o" -o "$TMPDIR/prog_x86_s3_trap_${tk}"
  set +e
  (ulimit -c 0; "$TMPDIR/prog_x86_s3_trap_${tk}") >/dev/null 2>&1
  RC_S3T=$?
  set -e
  if [ "$tk" -eq 0 ]; then
    WANT_S3T=136
  elif [ "$tk" -eq 1 ]; then
    WANT_S3T=139
  else
    WANT_S3T=132
  fi
  if [ "$RC_S3T" -ne "$WANT_S3T" ]; then
    echo "FAIL: x86_64 Surface 3 trap ($tk) rc=$RC_S3T (expected $WANT_S3T)" >&2
    exit 1
  fi
done
echo "  x86_64 Surface 3 regressions (narrow PtrToInt/IntToPtr, exact i128 UMulOvf/SMulOvf, Become sret, O0/O1/O2 parity, 12 O2 traps): PASS"

ld "$TMPDIR/x86_large.o" -o "$TMPDIR/prog_x86_large"
set +e
"$TMPDIR/prog_x86_large"
RC_XLG=$?
set -e
if [ "$RC_XLG" -ne 42 ]; then
  echo "FAIL: prog_x86_large rc=$RC_XLG (expected 42)" >&2
  exit 1
fi
echo "  x86_64 1000-block/4000-instr stress test (chunked O(N) fixup patching): exit=42"

cmp "$TMPDIR/x86_ld.o" "$TMPDIR/x86_nocov.o"
if readelf -sW "$TMPDIR/x86_ld.o" | grep -q "__lemmy_cov_"; then
  echo "FAIL: coverage symbols leaked into x86_ld.o when --coverage is OFF" >&2
  exit 1
fi
objdump -dr "$TMPDIR/x86_cov_ld.o" > "$TMPDIR/x86_cov_ld.dis"
if grep -q "(bad)" "$TMPDIR/x86_cov_ld.dis"; then
  echo "FAIL: invalid x86_64 instruction in x86_cov_ld.o disassembly" >&2
  exit 1
fi
mkdir -p "$TMPDIR/cov_x86_ld" "$TMPDIR/cov_x86_cc" "$TMPDIR/cov_x86_mg"
ld "$TMPDIR/x86_cov_ld.o" -o "$TMPDIR/prog_x86_cov_ld"
set +e
"$TMPDIR/prog_x86_cov_ld"
RC_XCOV=$?
set -e
if [ "$RC_XCOV" -ne 42 ]; then
  echo "FAIL: prog_x86_cov_ld rc=$RC_XCOV (expected 42)" >&2
  exit 1
fi
$CC "$TMPDIR/x86_cov_cc.o" -o "$TMPDIR/prog_x86_cov_cc"
set +e
"$TMPDIR/prog_x86_cov_cc"
RC_XCOVC=$?
set -e
if [ "$RC_XCOVC" -ne 42 ]; then
  echo "FAIL: prog_x86_cov_cc (PIE) rc=$RC_XCOVC (expected 42)" >&2
  exit 1
fi
echo "  x86_64 --coverage + shared-map/fork/wait4/kill/alarm_ms/fs syscalls (standalone + PIE): exit=42, zero-overhead OFF parity verified"

ld "$TMPDIR/x86_sh0.o" "$TMPDIR/x86_sh1.o" "$TMPDIR/x86_sh2.o" "$TMPDIR/x86_sh3.o" -o "$TMPDIR/prog_x86_sh"
set +e
OUT_XSH="$("$TMPDIR/prog_x86_sh")"
RC_XSH=$?
set -e
if [ "$OUT_XSH" != "SHARD_OK" ] || [ "$RC_XSH" -ne 42 ]; then
  echo "FAIL: prog_x86_sh output=[$OUT_XSH] rc=$RC_XSH" >&2
  exit 1
fi
objdump -dr "$TMPDIR/x86_merged.o" > "$TMPDIR/x86_merged.dis"
if grep -q "(bad)" "$TMPDIR/x86_merged.dis"; then
  echo "FAIL: invalid x86_64 instruction in x86_merged.o disassembly" >&2
  exit 1
fi
ld "$TMPDIR/x86_merged.o" -o "$TMPDIR/prog_x86_merged"
set +e
OUT_XMG="$("$TMPDIR/prog_x86_merged")"
RC_XMG=$?
set -e
if [ "$OUT_XMG" != "SHARD_OK" ] || [ "$RC_XMG" -ne 42 ]; then
  echo "FAIL: prog_x86_merged output=[$OUT_XMG] rc=$RC_XMG" >&2
  exit 1
fi
ld "$TMPDIR/x86_cov_merged.o" -o "$TMPDIR/prog_x86_cov_merged"
set +e
"$TMPDIR/prog_x86_cov_merged"
RC_XCMG=$?
set -e
if [ "$RC_XCMG" -ne 42 ]; then
  echo "FAIL: prog_x86_cov_merged rc=$RC_XCMG (expected 42)" >&2
  exit 1
fi
echo "  x86_64 4-shard .o direct link + pure-Lemmy elf64_merge_objs (plain & --coverage): out=$OUT_XMG exit=42"

echo "[5/7] Verifying Aarch64 ELF64 structure, disassembly, and optional qemu-aarch64 execution..."
readelf -h "$TMPDIR/a64_cc.o" | grep -q "AArch64"
readelf -S "$TMPDIR/a64_cc.o" | grep -q "\.rela\.text"
readelf -r "$TMPDIR/a64_cc.o" | grep -q "R_AARCH64_CALL26"

A64_OBJDUMP=""
for cand in llvm-objdump-21 llvm-objdump aarch64-linux-gnu-objdump; do
  if command -v "$cand" >/dev/null 2>&1; then
    A64_OBJDUMP="$cand"
    break
  fi
done
if [ -n "$A64_OBJDUMP" ]; then
  "$A64_OBJDUMP" -d -r "$TMPDIR/a64_ld.o" > "$TMPDIR/a64_ld.dis"
  if grep -Eq '<unknown>|\.word|udf' "$TMPDIR/a64_ld.dis"; then
    echo "FAIL: unknown AArch64 instruction in $A64_OBJDUMP output" >&2
    exit 1
  fi
  "$A64_OBJDUMP" -d -r "$TMPDIR/a64_cov_ld.o" > "$TMPDIR/a64_cov_ld.dis"
  if grep -Eq '<unknown>|\.word|udf' "$TMPDIR/a64_cov_ld.dis"; then
    echo "FAIL: unknown AArch64 instruction in a64_cov_ld.o ($A64_OBJDUMP)" >&2
    exit 1
  fi
  "$A64_OBJDUMP" -d -r "$TMPDIR/a64_merged.o" > "$TMPDIR/a64_merged.dis"
  if grep -Eq '<unknown>|\.word|udf' "$TMPDIR/a64_merged.dis"; then
    echo "FAIL: unknown AArch64 instruction in a64_merged.o ($A64_OBJDUMP)" >&2
    exit 1
  fi
  "$A64_OBJDUMP" -d -r "$TMPDIR/a64_s3_ok_o2.o" > "$TMPDIR/a64_s3_ok_o2.dis"
  if grep -Eq '<unknown>|\.word|udf' "$TMPDIR/a64_s3_ok_o2.dis"; then
    echo "FAIL: unknown AArch64 instruction in a64_s3_ok_o2.o ($A64_OBJDUMP)" >&2
    exit 1
  fi
  echo "  AArch64 disassembly clean ($A64_OBJDUMP: plain, --coverage, merged, s3_ok_o2)"
fi

cmp "$TMPDIR/a64_ld.o" "$TMPDIR/a64_nocov.o"
if readelf -sW "$TMPDIR/a64_ld.o" | grep -q "__lemmy_cov_"; then
  echo "FAIL: coverage symbols leaked into a64_ld.o when --coverage is OFF" >&2
  exit 1
fi

LLD_BIN=""
for cand in ld.lld-21 ld.lld; do
  if command -v "$cand" >/dev/null 2>&1; then
    LLD_BIN="$cand"
    break
  fi
done
if [ -n "$LLD_BIN" ] && command -v qemu-aarch64 >/dev/null 2>&1; then
  "$LLD_BIN" -static "$TMPDIR/a64_ld.o" -o "$TMPDIR/prog_a64"
  set +e
  OUT_A64="$(qemu-aarch64 "$TMPDIR/prog_a64")"
  RC_A64=$?
  set -e
  if [ "$OUT_A64" != "HELLO_AARCH64" ] || [ "$RC_A64" -ne 42 ]; then
    echo "FAIL: qemu-aarch64 prog_a64 output=[$OUT_A64] rc=$RC_A64" >&2
    exit 1
  fi
  echo "  AArch64 static binary executed under qemu-aarch64: out=$OUT_A64 exit=$RC_A64"
  "$LLD_BIN" -static "$TMPDIR/a64_adv.o" -o "$TMPDIR/prog_a64_adv"
  set +e
  qemu-aarch64 "$TMPDIR/prog_a64_adv"
  RC_AADV=$?
  set -e
  if [ "$RC_AADV" -ne 42 ]; then
    echo "FAIL: qemu-aarch64 prog_a64_adv rc=$RC_AADV (expected 42)" >&2
    exit 1
  fi
  echo "  AArch64 adversarial regression suite under qemu-aarch64: exit=42"
  for tcase in len fl3 flneg mode; do
    "$LLD_BIN" -static "$TMPDIR/a64_open_${tcase}.o" -o "$TMPDIR/prog_a64_open_${tcase}"
    set +e
    (ulimit -c 0; qemu-aarch64 "$TMPDIR/prog_a64_open_${tcase}") >/dev/null 2>&1
    RC_TRAP=$?
    set -e
    if [ "$RC_TRAP" -ne 133 ]; then
      echo "FAIL: qemu-aarch64 open trap ($tcase) rc=$RC_TRAP (expected 133 = SIGTRAP/brk)" >&2
      exit 1
    fi
  done
  echo "  AArch64 §1.6 extern \"open\" traps under qemu-aarch64 (bad_open_len/bad_open_flags[3,-1]/bad_open_mode): all SIGTRAP(133) before NULL path read"
  for s3opt in o0 o1 o2; do
    "$LLD_BIN" -static "$TMPDIR/a64_s3_ok_${s3opt}.o" -o "$TMPDIR/prog_a64_s3_ok_${s3opt}"
    set +e
    qemu-aarch64 "$TMPDIR/prog_a64_s3_ok_${s3opt}"
    RC_A64S3=$?
    set -e
    if [ "$RC_A64S3" -ne 42 ]; then
      echo "FAIL: qemu-aarch64 AArch64 parity regression (prog_a64_s3_ok_${s3opt}) rc=$RC_A64S3 (expected 42)" >&2
      exit 1
    fi
  done
  for tk in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19; do
    "$LLD_BIN" -static "$TMPDIR/a64_s3_trap_${tk}.o" -o "$TMPDIR/prog_a64_s3_trap_${tk}"
    set +e
    (ulimit -c 0; qemu-aarch64 "$TMPDIR/prog_a64_s3_trap_${tk}") >/dev/null 2>&1
    RC_A64T=$?
    set -e
    if [ "$tk" -eq 1 ]; then
      WANT_A64T=139
    else
      WANT_A64T=133
    fi
    if [ "$RC_A64T" -ne "$WANT_A64T" ]; then
      echo "FAIL: qemu-aarch64 AArch64 trap ($tk) rc=$RC_A64T (expected $WANT_A64T)" >&2
      exit 1
    fi
  done
  echo "  AArch64 parity regressions under qemu-aarch64 (narrow PtrToInt/IntToPtr, exact i128 UMulOvf/SMulOvf, Become sret, O0/O1/O2, 20 O2 traps): PASS"
  "$LLD_BIN" -static "$TMPDIR/a64_large.o" -o "$TMPDIR/prog_a64_large"
  set +e
  qemu-aarch64 "$TMPDIR/prog_a64_large"
  RC_ALG=$?
  set -e
  if [ "$RC_ALG" -ne 42 ]; then
    echo "FAIL: qemu-aarch64 prog_a64_large rc=$RC_ALG (expected 42)" >&2
    exit 1
  fi
  echo "  AArch64 1000-block/4000-instr stress test under qemu-aarch64: exit=42"

  mkdir -p "$TMPDIR/cov_a64_ld" "$TMPDIR/cov_a64_mg"
  "$LLD_BIN" -static "$TMPDIR/a64_cov_ld.o" -o "$TMPDIR/prog_a64_cov_ld"
  set +e
  qemu-aarch64 "$TMPDIR/prog_a64_cov_ld"
  RC_ACOV=$?
  set -e
  if [ "$RC_ACOV" -ne 42 ]; then
    echo "FAIL: qemu-aarch64 prog_a64_cov_ld rc=$RC_ACOV (expected 42)" >&2
    exit 1
  fi
  echo "  AArch64 --coverage + shared-map/fork/wait4/kill/alarm_ms/fs syscalls under qemu-aarch64: exit=42, zero-overhead OFF parity verified"

  "$LLD_BIN" -static "$TMPDIR/a64_sh0.o" "$TMPDIR/a64_sh1.o" "$TMPDIR/a64_sh2.o" "$TMPDIR/a64_sh3.o" -o "$TMPDIR/prog_a64_sh"
  set +e
  OUT_ASH="$(qemu-aarch64 "$TMPDIR/prog_a64_sh")"
  RC_ASH=$?
  set -e
  if [ "$OUT_ASH" != "SHARD_OK" ] || [ "$RC_ASH" -ne 42 ]; then
    echo "FAIL: qemu-aarch64 prog_a64_sh output=[$OUT_ASH] rc=$RC_ASH" >&2
    exit 1
  fi
  "$LLD_BIN" -static "$TMPDIR/a64_merged.o" -o "$TMPDIR/prog_a64_merged"
  set +e
  OUT_AMG="$(qemu-aarch64 "$TMPDIR/prog_a64_merged")"
  RC_AMG=$?
  set -e
  if [ "$OUT_AMG" != "SHARD_OK" ] || [ "$RC_AMG" -ne 42 ]; then
    echo "FAIL: qemu-aarch64 prog_a64_merged output=[$OUT_AMG] rc=$RC_AMG" >&2
    exit 1
  fi
  "$LLD_BIN" -static "$TMPDIR/a64_cov_merged.o" -o "$TMPDIR/prog_a64_cov_merged"
  set +e
  qemu-aarch64 "$TMPDIR/prog_a64_cov_merged"
  RC_ACMG=$?
  set -e
  if [ "$RC_ACMG" -ne 42 ]; then
    echo "FAIL: qemu-aarch64 prog_a64_cov_merged rc=$RC_ACMG (expected 42)" >&2
    exit 1
  fi
  echo "  AArch64 4-shard .o direct link + pure-Lemmy elf64_merge_objs (plain & --coverage) under qemu-aarch64: out=$OUT_AMG exit=42"
fi

echo "[6/7] Verifying SPIR-V 1.3 binary structure (and spirv-val if installed)..."
python3 - "$TMPDIR/saxpy.spv" <<'PY'
import struct, sys
with open(sys.argv[1], "rb") as f:
    data = f.read()
assert len(data) >= 20 and len(data) % 4 == 0, f"bad spv length {len(data)}"
magic, ver, gen, bound, schema = struct.unpack_from("<5I", data, 0)
assert magic == 0x07230203, f"bad magic {hex(magic)}"
assert ver >= 0x00010300, f"bad version {hex(ver)}"
assert bound > 1 and schema == 0, f"bad header bound={bound} schema={schema}"
words = struct.unpack(f"<{len(data)//4}I", data)
i = 5
ops = []
while i < len(words):
    w = words[i]
    wc = w >> 16
    op = w & 0xFFFF
    assert wc >= 1 and i + wc <= len(words), f"truncated spv op at word {i}"
    ops.append(op)
    i += wc
assert 17 in ops, "missing OpCapability"
assert 14 in ops, "missing OpMemoryModel"
assert 15 in ops, "missing OpEntryPoint"
assert 16 in ops, "missing OpExecutionMode"
assert 54 in ops, "missing OpFunction"
print(f"  SPIR-V 1.3 valid ({len(data)} bytes, bound={bound}, {len(ops)} instructions)")
PY
if command -v spirv-val >/dev/null 2>&1; then
  spirv-val --target-env spv1.3 "$TMPDIR/saxpy.spv"
  echo "  spirv-val passed"
fi

echo "[7/7] Verifying WGSL UTF-8 source & 16-byte uniform packing..."
grep -q "@compute" "$TMPDIR/saxpy.wgsl"
grep -q "@workgroup_size(64, 1, 1)" "$TMPDIR/saxpy.wgsl"
grep -q "@group(0) @binding(0)" "$TMPDIR/saxpy.wgsl"
grep -q "array<vec4<u32>, 1>" "$TMPDIR/saxpy.wgsl"
echo "  WGSL output verified ($(wc -c < "$TMPDIR/saxpy.wgsl") bytes, 16-byte packed uniform present)"

echo "ALL LEMMYC BACKEND CHECKS PASSED!"
