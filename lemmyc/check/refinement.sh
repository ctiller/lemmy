#!/bin/sh
# End-to-end differential refinement suite for lemmyc (§7.4):
#   1. Static Bootstrap-Lemmy constraints (zero user forms, no field += in fuzz/),
#      `lemmyc/models.lemmy` SHA-256 content-hash freshness check, and
#      `lemmyc2 --check-demands --verify-evidence` on `models.lemmy` + `refinement.lemmy`
#   2. Build unmodified-lemmyi batch evaluator (build/lemmyi_eval),
#      differential refinement harness (build/run_refinement), and the -O0
#      semantic-bridge runner (build/run_o0_bridge, compiling verbatim-extracted
#      `ref_x86_step` and `ref_core_*` from `lemmyc/proofs/x86_o0_refinement.lemmy`)
#   3. Run all 17 pass/backend demands (including `emit_x86_64_O0_proved` asserting
#      100% `x86_o0_in_proved_subset`) + all 4 -O0 semantic-bridge harnesses
#      (`x86_o0_enc_vs_mdl` 2048, `x86_o0_ref_x86_vs_mdl` 2048,
#       `x86_o0_ref_core_vs_lemmyi` 5120, `x86_o0_translate_vs_lemmyi` 2048)
#      and emit 21 96-byte LMEV v1 kind=2 records to build/evidence/passes/<name>.lmev
#   4. Verify all 21 LMEV records with lemmyk2 (accept) and lemmyk2 --proved-only (reject)
#   5. Output-level mutation self-test (--inject-bug): assert EVERY oracle (21/21) refutes
#   6. Real-CPU MdlRecording validation (§7.4(1)): link & execute 64 diverse x86_64
#      programs (24 O1 + 20 proved-subset O0 + 20 full-ISA O0) on the host CPU,
#      assert 3-way agreement (host CPU == mdl_x86_64 == lemmyi), and validate
#      checked-in lemmyc/recordings/x86_64_host.txt + 4 tamper negative tests
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
cd "$ROOT"

CC="${CC:-cc}"
if [ -z "${LD:-}" ]; then
  if command -v ld.lld >/dev/null 2>&1; then
    LD="ld.lld"
  else
    LD="ld"
  fi
fi
LD_FAST=""
if command -v ld.lld >/dev/null 2>&1; then
  LD_FAST="-fuse-ld=lld"
fi
NJOBS="$(nproc 2>/dev/null || echo 8)"
if [ "$NJOBS" -gt 32 ]; then NJOBS=32; fi

SAMPLES_OPT="${REF_SAMPLES_OPT:-1024}"
SAMPLES_BE="${REF_SAMPLES_BE:-512}"
SAMPLES_ENC="${REF_SAMPLES_ENC:-2048}"
SAMPLES_STEP="${REF_SAMPLES_STEP:-2048}"
SAMPLES_CORE="${REF_SAMPLES_CORE:-5120}"
SAMPLES_TR="${REF_SAMPLES_TR:-2048}"

LEMMYK="${LEMMYK_BIN:-}"
if [ -z "$LEMMYK" ]; then
  if [ -x "$ROOT/build/lemmyk2" ]; then
    LEMMYK="$ROOT/build/lemmyk2"
  elif [ -x "$ROOT/build/lemmyk3" ]; then
    LEMMYK="$ROOT/build/lemmyk3"
  elif [ -x "$ROOT/build/lemmyk1" ]; then
    LEMMYK="$ROOT/build/lemmyk1"
  fi
fi

LEMMYC="${LEMMYC_BIN:-}"
if [ -z "$LEMMYC" ]; then
  if [ -x "$ROOT/build/lemmyc2" ]; then
    LEMMYC="$ROOT/build/lemmyc2"
  elif [ -x "$ROOT/build/lemmyc1" ]; then
    LEMMYC="$ROOT/build/lemmyc1"
  fi
fi

ALL_PASSES="
const_fold
copy_prop
proof_range_align_exact
proof_alias_readonly
dce
opt_O0
opt_O1
opt_O2
emit_x86_64_O0
emit_x86_64_O0_proved
emit_x86_64_O1
emit_x86_64_O2
emit_x86_64_shard
emit_aarch64
emit_spirv
emit_wgsl
lower_core
"

BRIDGE_PASSES="
x86_o0_enc_vs_mdl
x86_o0_ref_x86_vs_mdl
x86_o0_ref_core_vs_lemmyi
x86_o0_translate_vs_lemmyi
"

OPT_MUTATING_PASSES="
const_fold
copy_prop
proof_range_align_exact
proof_alias_readonly
dce
opt_O1
opt_O2
"

TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmyc-refinement.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT HUP INT TERM

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

echo "[1/6] Checking Bootstrap-Lemmy constraints, models.lemmy SHA-256 hashes, and demands..."
REF_FILES="
lemmyc/opt.lemmy
lemmyc/models.lemmy
lemmyc/refinement.lemmy
lemmyc/lemmyi_eval_main.lemmy
lemmyc/fuzz/target_refinement.lemmy
lemmyc/fuzz/run_refinement.lemmy
"
for f in $REF_FILES; do
  if grep -Eq '^[[:space:]]*form[[:space:]]+[A-Za-z_]' "$f"; then
    fail "user-defined form declaration found in $f"
  fi
  if grep -q 'lemmyd' "$f"; then
    fail "store daemon reference found in $f"
  fi
done
if grep -rnE '\.[A-Za-z0-9_]+[[:space:]]*\+=' lemmyc/fuzz/target_refinement.lemmy lemmyc/fuzz/run_refinement.lemmy >/dev/null 2>&1; then
  fail "field += found in lemmyc/fuzz/*_refinement.lemmy"
fi

# Verify embedded 63-bit SHA-256 content hashes in lemmyc/models.lemmy match actual source.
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

# Verify all demand/theorem decls in models.lemmy pass lemmyc2 --deny=sorry,fuzzed,...
# (auto-build build/lemmyc2 when invoked directly without Makefile; never silently skip).
# Full refinement.lemmy demands (including the 17 restored pass/backend `needs 🎲`
# declarations pinned by `stmt_hash`) are verified in Step 4 right after Step 3
# discharges them against unmodified `lemmyi`.
if [ -z "$LEMMYC" ] || [ ! -x "$LEMMYC" ]; then
  make -j"$NJOBS" build/lemmyc2 || fail "failed to build build/lemmyc2 for --check-demands"
  LEMMYC="$ROOT/build/lemmyc2"
fi
[ -x "$LEMMYC" ] || fail "missing executable lemmyc2 for --check-demands"
cat > "$TMPDIR/check_mdl_dmds.lemmy" <<EOF
include "$ROOT/lemmyc/ir.lemmy"
include "$ROOT/lemmyc/models.lemmy"
EOF
mdout="$("$LEMMYC" --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented "$TMPDIR/check_mdl_dmds.lemmy" 2>&1)" \
  || fail "lemmyc2 --check-demands failed on models.lemmy:\n$mdout"
m_tot="$(printf '%s\n' "$mdout" | sed -n 's/.*total=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
m_art="$(printf '%s\n' "$mdout" | sed -n 's/.*artifacts=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
[ -n "$m_tot" ] && [ "$m_tot" -gt 0 ] && [ "$m_art" = "$m_tot" ] \
  || fail "models.lemmy artifact count mismatch (artifacts=${m_art:-?} != total=${m_tot:-?}):\n$mdout"
echo "  PASS: static checks + models.lemmy SHA-256 hashes + model demands ($(printf '%s\n' "$mdout" | tail -n 1))"

echo "[2/6] Building build/lemmyi_eval, build/run_refinement, and build/run_o0_bridge..."
if [ ! -x "$ROOT/build/lemmy2" ] || [ ! -x "$ROOT/build/lemmy0-fast" ] || [ ! -f "$ROOT/build/lemmyi_min_s/.objs" ] || [ ! -f "$ROOT/build/lemmy0d_rt_fast_p1.o" ]; then
  make -j"$NJOBS" build/lemmy2 build/lemmy0-fast build/lemmyi_min_s/.objs build/lemmy0d_rt_fast_p1.o build/lemmy0d_rt_fast_p2.o build/lemmy0d_rt_fast_p3.o build/lemmy0d_rt_fast_p4.o build/lemmy0d_rt_fast_p5.o
fi
if [ -z "$LEMMYK" ] || [ ! -x "$LEMMYK" ]; then
  make -j"$NJOBS" build/lemmyk1
  LEMMYK="$ROOT/build/lemmyk1"
fi

RT_OBJS="build/lemmy0d_rt_fast_p1.o build/lemmy0d_rt_fast_p2.o build/lemmy0d_rt_fast_p3.o build/lemmy0d_rt_fast_p4.o build/lemmy0d_rt_fast_p5.o $(ls build/lemmyi_min_s/shard_*.o | tr '\n' ' ')"
REF_CFLAGS="-std=c99 -pedantic -Wall -Wextra -Werror -O1 -fno-asynchronous-unwind-tables -fno-unwind-tables -fno-ident -pipe -DLEM_FS -DLEM_FAST_MEM -DLEM_EXT_RT"

mkdir -p build/ref_ev_s build/ref_rr_s build/ref_br_s build/evidence/passes
./build/lemmy2 lemmyc/lemmyi_eval_main.lemmy -o build/lemmyi_eval.core
./build/lemmy0-fast build/lemmyi_eval.core -d build/ref_ev_s --shards=32 --build build/lemmyi_eval \
  --cc "$CC" --cflags "$REF_CFLAGS" --ldflags "$LD_FAST" --core-hdr build/lemmyi_min.h --extra-objs "$RT_OBJS" >/dev/null

./build/lemmy2 lemmyc/fuzz/run_refinement.lemmy -o build/run_refinement.core
./build/lemmy0-fast build/run_refinement.core -d build/ref_rr_s --shards=64 --build build/run_refinement \
  --cc "$CC" --cflags "$REF_CFLAGS" --ldflags "$LD_FAST" --core-hdr build/lemmyi_min.h --extra-objs "$RT_OBJS" >/dev/null

# Extract verbatim non-Prop executable semantics (`ref_x86_step`, `ref_core_*`, `ref_mk`)
# directly from `lemmyc/proofs/x86_o0_refinement.lemmy` (zero hand-maintained copies).
python3 - "$ROOT/lemmyc/proofs/x86_o0_refinement.lemmy" "$ROOT/build/ref_o0_extracted.lemmy" <<'PY'
import re, sys
src_path, out_path = sys.argv[1], sys.argv[2]
lines = open(src_path, "r", encoding="utf-8").read().splitlines(True)
s1 = next((i for i, l in enumerate(lines) if "; 1. Pure, Total First-Order" in l), None)
s2 = next((i for i, l in enumerate(lines) if "; 2. Layer 0:" in l), None)
if s1 is None or s2 is None:
    raise SystemExit("FAIL: could not locate Section 1 / Layer 0 markers in x86_o0_refinement.lemmy")
chunk = "".join(lines[s1:s2])
chunk = re.sub(r'^def ref_star\(.*?\n\}\n', '', chunk, flags=re.M | re.S)
# Include `ref_mk` and `ref_mk_core` constructor helpers from later sections if not in Section 1
for helper in ("def ref_mk(", "def ref_mk_core("):
    if helper not in chunk:
        for i in range(s2, len(lines)):
            if lines[i].startswith(helper):
                depth = lines[i].count("{") - lines[i].count("}")
                end = i + 1
                while end < len(lines) and depth > 0:
                    depth += lines[end].count("{") - lines[end].count("}")
                    end += 1
                chunk += "\n" + "".join(lines[i:end])
                break
for req in ("def ref_x86_step(", "def ref_core_step_insn(", "def ref_core_step_insns(", "def ref_core_step_term(", "def ref_blk_at(", "def ref_mk_core(", "def ref_mk("):
    if req not in chunk:
        raise SystemExit(f"FAIL: extracted x86_o0_refinement defs missing {req}")
hdr = "; AUTO-EXTRACTED verbatim from lemmyc/proofs/x86_o0_refinement.lemmy — do not edit.\n"
open(out_path, "w", encoding="utf-8").write(hdr + chunk)
PY

cat > "$ROOT/build/run_o0_bridge.lemmy" <<EOF
; Permanent -O0 semantic-bridge differential harness (executed by lemmyc/check/refinement.sh).
; Compiles verbatim-extracted ref_x86_step and ref_core_* from x86_o0_refinement.lemmy.
include "$ROOT/lemmyc/ir.lemmy"
include "$ROOT/lemmyc/opt.lemmy"
include "$ROOT/lemmyc/elf64.lemmy"
include "$ROOT/lemmyc/backend_x86_64_o0.lemmy"
include "$ROOT/lemmyc/backend_x86_64.lemmy"
include "$ROOT/lemmyc/backend_aarch64.lemmy"
include "$ROOT/lemmyc/backend_spirv.lemmy"
include "$ROOT/lemmyc/backend_wgsl.lemmy"
include "$ROOT/lemmyc/models.lemmy"
include "$ROOT/lemmyc/evidence.lemmy"
include "$ROOT/lemmyc/kernel.lemmy"
include "$ROOT/lemmyc/refinement.lemmy"
include "$ROOT/build/ref_o0_extracted.lemmy"

def br_parse_nat(s : String) → Nat {
  let bs = String.toBytes(s)
  var acc : Nat = 0
  for b in bs {
    if b ≥ 48 ∧ b ≤ 57 { acc = acc * 10 + (b - 48) }
  }
  acc
}

def br_join_lines(lines : List[String]) → String {
  var chunks : List[String] = []
  var cur = ""
  var cnt : Nat = 0
  for ln in lines {
    cur = cur ++ ln ++ "\n"
    cnt = cnt + 1
    if cnt ≥ 32 {
      chunks = chunks ++ [cur]
      cur = ""
      cnt = 0
    }
  }
  if cnt > 0 { chunks = chunks ++ [cur] }
  var out = ""
  for c in chunks { out = out ++ c }
  out
}

def br_emit_lemmyi(tmp_dir : String, tag : String, progs : List[CoreProgram], fuel : Nat, mut jobs : List[String]) → Result[Unit, String] {
  if progs.length == 0 { return Result.Ok(()) }
  let chunk_sz : Nat = 128
  var off : Nat = 0
  var ci : Nat = 0
  let max_c = (progs.length / chunk_sz) + 2
  for _ in 0..max_c {
    if off < progs.length {
      let end_i = if off + chunk_sz < progs.length then off + chunk_sz else progs.length
      let in_p = tmp_dir ++ "/in_" ++ tag ++ "_" ++ ir_nat_to_string(ci) ++ ".lmc1"
      let out_p = tmp_dir ++ "/out_" ++ tag ++ "_" ++ ir_nat_to_string(ci) ++ ".txt"
      if ¬Fs.writeFile(in_p, ref_encode_batch(progs.slice(off, end_i), fuel, 64)) {
        return Result.Err("failed to write " ++ in_p)
      }
      jobs = jobs ++ [in_p ++ " " ++ out_p]
      off = end_i
      ci = ci + 1
    }
  }
  Result.Ok(())
}

def br_read_lemmyi(tmp_dir : String, tag : String, count : Nat) → Result[List[String], String] {
  if count == 0 { return Result.Ok([]) }
  var out : List[String] = []
  let chunk_sz : Nat = 128
  var off : Nat = 0
  var ci : Nat = 0
  let max_c = (count / chunk_sz) + 2
  for _ in 0..max_c {
    if off < count {
      let end_i = if off + chunk_sz < count then off + chunk_sz else count
      let sub_len = end_i - off
      let out_p = tmp_dir ++ "/out_" ++ tag ++ "_" ++ ir_nat_to_string(ci) ++ ".txt"
      let txt = match Fs.readFileText(out_p) {
        none ⇒ return Result.Err("failed to read " ++ out_p)
        some(t) ⇒ t
      }
      let lines = ref_split_lines(txt)
      if lines.length ≠ sub_len + 1 ∨ lines[sub_len] ≠ ("DONE " ++ ir_nat_to_string(sub_len)) {
        return Result.Err("bad lemmyi_eval output on " ++ out_p)
      }
      for k in 0..sub_len { out = out ++ [lines[k]] }
      off = end_i
      ci = ci + 1
    }
  }
  Result.Ok(out)
}

def br_write_ev(ev_dir : String, name : String, stmt : String, gen : String, seed : Nat, samples : Nat) → Result[Unit, String] {
  let bs = ref_make_fuzz_evidence(name, stmt, gen, seed, samples, samples)
  if bs.length ≠ 96 { return Result.Err("bad LMEV size for " ++ name) }
  match kernel_verify_bytes(bs, none) {
    KernelVerifyResult.KErr(_, msg) ⇒ return Result.Err("kernel_verify_bytes rejected " ++ name ++ ": " ++ msg)
    KernelVerifyResult.KOk(_) ⇒ {}
  }
  match kernel_verify_proved(bs, none) {
    KernelVerifyResult.KOk(_) ⇒ return Result.Err("kernel_verify_proved accepted fuzz " ++ name)
    KernelVerifyResult.KErr(_, _) ⇒ {}
  }
  if ¬Fs.writeFile(ev_dir ++ "/" ++ name ++ ".lmev", bs) {
    return Result.Err("failed to write " ++ name ++ ".lmev")
  }
  Result.Ok(())
}

def br_u64_to_le_bytes(v : Nat) → List[Nat] {
  x86_o0_u64_le(v mod 18446744073709551616)
}

def br_pick_non_rsp(r : Nat) → Nat {
  let x = r mod 15
  if x ≥ 4 then x + 1 else x
}

def br_pick_non_sp_bp(r : Nat) → Nat {
  let x = r mod 14
  if x ≥ 4 then x + 2 else x
}

def br_pick_mem_base(r : Nat) → Nat {
  let cands : List[Nat] = [0, 1, 2, 3, 6, 7, 8, 9, 10, 11, 14, 15]
  cands[r mod 12]
}

def br_pick_o0_cc(r : Nat) → Nat {
  let ccs : List[Nat] = [2, 3, 4, 5, 6, 7, 12, 13, 14, 15]
  ccs[r mod 10]
}

; Executable fuel-bounded runner calling verbatim ref_core_step_insns and ref_core_step_term.
def br_run_ref_core(blocks : List[X86O0Block], rbp : Nat, fuel : Nat) → RefCoreOut {
  var cur = RefCoreOut.CGoto(0, RefRegs.REmpty, RefMem.MEmpty)
  for _ in 0..fuel {
    match cur {
      RefCoreOut.CRet(vo, m) ⇒ return RefCoreOut.CRet(vo, m)
      RefCoreOut.CStuck ⇒ return RefCoreOut.CStuck
      RefCoreOut.CGoto(bi, slots, mem) ⇒ {
        match ref_blk_at(blocks, bi) {
          none ⇒ return RefCoreOut.CStuck
          some(b) ⇒ {
            let cs1 = ref_core_step_insns(ref_mk_core(slots, mem, rbp), b.insns)
            cur = ref_core_step_term(cs1, b.term)
          }
        }
      }
    }
  }
  cur
}

; Run raw emitted x86_o0_lower_fn machine code (no main shim) on mdl_x86_64_step
; until rip == mdl_ret_sentinel() and return full 64-bit rax.
def br_run_raw_rax(code : List[Nat], fuel : Nat) → Result[Nat, String] {
  let pc : Nat = 65536 ; 0x10000
  let stack_top : Nat = 2147483648 ; 0x80000000
  let init_rsp : Nat = stack_top - 8
  var regs = mdl_repeat_nat(16, 0)
  regs = mdl_list_set_nat(regs, 4, init_rsp)
  var mem = Map.empty[Nat, Nat]
  mem = mdl_mem_load_bytes(mem, pc, code)
  mem = mdl_mem_write_le(mem, init_rsp, 8, mdl_ret_sentinel())
  let tape = mdl_default_tape()
  var st = { mdl_x86_empty_state(MdlStatus.Running) with
    regs := regs, rip := pc, mem := mem,
    text_base := pc, text_end := pc + code.length,
    stack_top := stack_top, stack_limit := 65536
  }
  for _ in 0..fuel {
    if mdl_status_is_terminal(st.status) {
      match st.status {
        MdlStatus.Exited(_) ⇒ return Result.Ok(mdl_u64(st.regs[0]))
        MdlStatus.Trapped ⇒ return Result.Err("TRAPPED")
        MdlStatus.Stuck(r) ⇒ return Result.Err("STUCK:" ++ r)
        _ ⇒ {}
      }
    }
    let (_, st1) = mdl_x86_64_step(st, tape)
    st = st1
  }
  Result.Err("OUT_OF_FUEL")
}

; Run a standalone_exec := false ELF64 on mdl_x86_64_step until exit (note: C-ABI
; main shim masks rax & 255) and return the exit byte.
def br_run_elf_exit(obj : List[Nat], fuel : Nat) → Result[Nat, String] {
  let tape = mdl_default_tape()
  var st = mdl_x86_64_init(obj, [], tape)
  for _ in 0..fuel {
    if mdl_status_is_terminal(st.status) {
      match st.status {
        MdlStatus.Exited(c) ⇒ return Result.Ok(c)
        MdlStatus.Trapped ⇒ return Result.Err("TRAPPED")
        MdlStatus.Stuck(r) ⇒ return Result.Err("STUCK:" ++ r)
        _ ⇒ {}
      }
    }
    let (_, st1) = mdl_x86_64_step(st, tape)
    st = st1
  }
  Result.Err("OUT_OF_FUEL")
}

; Build one of the 41 x86_o0_enc_* cases (returns bytes, expected len, check_flags, check_mode,
; dst_reg, off_rbp, exp_rip, exp_trapped).
type BrEncCase {
  bs          : List[Nat]
  want_len    : Nat
  check_flags : Bool
  is_ud2      : Bool
  off_rbp     : Nat
  is_push     : Bool
  is_pop      : Bool
  is_call     : Bool
  is_ret      : Bool
  is_mem_st   : Bool
  mem_base    : Nat
}

def br_mk_enc_case(draw : Nat, op_idx : Nat, all_cc : Bool) → BrEncCase {
  let d = br_pick_non_sp_bp(ev_splitmix64(draw, 1))
  let s = br_pick_non_sp_bp(ev_splitmix64(draw, 2))
  let r_any = ev_splitmix64(draw, 3) mod 16
  let base = br_pick_mem_base(ev_splitmix64(draw, 4))
  let imm32_u = ref_edge_val(32, ev_splitmix64(draw, 5))
  let imm32_z = ir_s_val(32, imm32_u)
  let imm64 = ref_edge_val(64, ev_splitmix64(draw, 6))
  let off_rbp = 8 * (1 + (ev_splitmix64(draw, 7) mod 64))
  let rsp_imm = 8 * (1 + (ev_splitmix64(draw, 8) mod 32))
  let rel_raw = ev_splitmix64(draw, 9) mod 1024
  let rel_z : Int = if (ev_splitmix64(draw, 10) mod 2) == 0 then Int.ofNat(rel_raw) else 0 - Int.ofNat(rel_raw)
  let rel_u = x86_o0_i32_to_u32(rel_z)
  let cc = if all_cc then ev_splitmix64(draw, 11) mod 16 else br_pick_o0_cc(ev_splitmix64(draw, 11))
  let defc = BrEncCase {
    bs := [], want_len := 0, check_flags := true, is_ud2 := false, off_rbp := off_rbp,
    is_push := false, is_pop := false, is_call := false, is_ret := false, is_mem_st := false, mem_base := base
  }
  let oi = op_idx mod 41
  if oi == 0 then { defc with bs := x86_o0_enc_mov_rr(d, s), want_len := 3 }
  else if oi == 1 then { defc with bs := x86_o0_enc_mov_ri32_u(d, imm32_u), want_len := 7 }
  else if oi == 2 then { defc with bs := x86_o0_enc_mov_ri32(d, imm32_z), want_len := 7 }
  else if oi == 3 then { defc with bs := x86_o0_enc_mov_ri64(d, imm64), want_len := 10 }
  else if oi == 4 then { defc with bs := x86_o0_enc_add_rr(d, s), want_len := 3 }
  else if oi == 5 then { defc with bs := x86_o0_enc_sub_rr(d, s), want_len := 3 }
  else if oi == 6 then { defc with bs := x86_o0_enc_imul_rr(d, s), want_len := 4, check_flags := false }
  else if oi == 7 then { defc with bs := x86_o0_enc_and_rr(d, s), want_len := 3 }
  else if oi == 8 then { defc with bs := x86_o0_enc_or_rr(d, s), want_len := 3 }
  else if oi == 9 then { defc with bs := x86_o0_enc_xor_rr(d, s), want_len := 3 }
  else if oi == 10 then { defc with bs := x86_o0_enc_shl_cl(d), want_len := 3, check_flags := false }
  else if oi == 11 then { defc with bs := x86_o0_enc_shr_cl(d), want_len := 3, check_flags := false }
  else if oi == 12 then { defc with bs := x86_o0_enc_sar_cl(d), want_len := 3, check_flags := false }
  else if oi == 13 then { defc with bs := x86_o0_enc_movsxd_rr(d, s), want_len := 3 }
  else if oi == 14 then { defc with bs := x86_o0_enc_cmp_rr(d, s), want_len := 3 }
  else if oi == 15 then { defc with bs := x86_o0_enc_test_rr(d, s), want_len := 3 }
  else if oi == 16 then { defc with bs := x86_o0_enc_setcc(cc, d), want_len := 4 }
  else if oi == 17 then { defc with bs := x86_o0_enc_movzx_r64_r8(d, s), want_len := 4 }
  else if oi == 18 then { defc with bs := x86_o0_enc_load_rbp_neg(d, off_rbp), want_len := 7 }
  else if oi == 19 then { defc with bs := x86_o0_enc_store_rbp_neg(off_rbp, s), want_len := 7 }
  else if oi == 20 then { defc with bs := x86_o0_enc_lea_rbp_neg(d, off_rbp), want_len := 7 }
  else if oi == 21 then { defc with bs := x86_o0_enc_load_mem64(d, base), want_len := 3 }
  else if oi == 22 then { defc with bs := x86_o0_enc_store_mem64(base, s), want_len := 3, is_mem_st := true }
  else if oi == 23 then { defc with bs := x86_o0_enc_load_mem32(d, base), want_len := 3 }
  else if oi == 24 then { defc with bs := x86_o0_enc_store_mem32(base, s), want_len := 3, is_mem_st := true }
  else if oi == 25 then { defc with bs := x86_o0_enc_load_mem8z(d, base), want_len := 4 }
  else if oi == 26 then { defc with bs := x86_o0_enc_store_mem8(base, s), want_len := 3, is_mem_st := true }
  else if oi == 27 then { defc with bs := x86_o0_enc_push(r_any), want_len := if r_any < 8 then 1 else 2, is_push := true }
  else if oi == 28 then { defc with bs := x86_o0_enc_pop(d), want_len := if d < 8 then 1 else 2, is_pop := true }
  else if oi == 29 then { defc with bs := x86_o0_enc_sub_rsp_i32(rsp_imm), want_len := 7 }
  else if oi == 30 then { defc with bs := x86_o0_enc_add_rsp_i32(rsp_imm), want_len := 7 }
  else if oi == 31 then { defc with bs := x86_o0_enc_mov_rbp_rsp(), want_len := 3 }
  else if oi == 32 then { defc with bs := x86_o0_enc_mov_rsp_rbp(), want_len := 3 }
  else if oi == 33 then { defc with bs := x86_o0_enc_ret(), want_len := 1, is_ret := true }
  else if oi == 34 then { defc with bs := x86_o0_enc_jmp_u32(rel_u), want_len := 5 }
  else if oi == 35 then { defc with bs := x86_o0_enc_jmp_rel32(rel_z), want_len := 5 }
  else if oi == 36 then { defc with bs := x86_o0_enc_jcc_u32(cc, rel_u), want_len := 6 }
  else if oi == 37 then { defc with bs := x86_o0_enc_jcc_rel32(cc, rel_z), want_len := 6 }
  else if oi == 38 then { defc with bs := x86_o0_enc_call_u32(rel_u), want_len := 5, is_call := true }
  else if oi == 39 then { defc with bs := x86_o0_enc_call_rel32(rel_z), want_len := 5, is_call := true }
  else { defc with bs := x86_o0_enc_ud2(), want_len := 2, is_ud2 := true }
}

def br_init_states(draw : Nat, ec : BrEncCase) → (MdlX86State × RefX86 × Nat × Nat × Nat) {
  let pc : Nat = 65536 ; 0x10000
  let rsp : Nat = 2147450880 ; 0x7FFF8000
  let rbp : Nat = 2147454976 ; 0x7FFF9000
  let data_ptr : Nat = 1048576 ; 0x100000
  var mregs = mdl_repeat_nat(16, 0)
  var rregs = RefRegs.REmpty
  for r in 0..16 {
    let v =
      if r == 4 then rsp
      else if r == 5 then rbp
      else if r == ec.mem_base ∧ (ec.is_mem_st ∨ (ec.bs.length ≥ 3 ∧ (ec.bs[1] == 139 ∨ (ec.bs[1] == 15 ∧ ec.bs[2] == 182)))) then data_ptr
      else ref_edge_val(64, ev_splitmix64(draw, 20 + r))
    mregs = mdl_list_set_nat(mregs, r, v)
    rregs = ref_rset(rregs, r, v)
  }
  let zf = (ev_splitmix64(draw, 40) mod 2) == 1
  let sf = (ev_splitmix64(draw, 41) mod 2) == 1
  let cf = (ev_splitmix64(draw, 42) mod 2) == 1
  let of = (ev_splitmix64(draw, 43) mod 2) == 1
  var mmem = Map.empty[Nat, Nat]
  var rmem = RefMem.MEmpty
  mmem = mdl_mem_load_bytes(mmem, pc, ec.bs)
  rmem = ref_mwrite_bytes(rmem, pc, ec.bs)
  ; Seed data_ptr, rbp - off_rbp, and [rsp] (with non-sentinel return addr)
  let dv = ref_edge_val(64, ev_splitmix64(draw, 44))
  let sv = ref_edge_val(64, ev_splitmix64(draw, 45))
  let ret_a = 131072 + (ev_splitmix64(draw, 46) mod 4096) ; 0x20000..0x20FFF
  mmem = mdl_mem_write_le(mmem, data_ptr, 8, dv)
  rmem = ref_mwrite8(rmem, data_ptr, dv)
  mmem = mdl_mem_write_le(mmem, rbp - ec.off_rbp, 8, sv)
  rmem = ref_mwrite8(rmem, rbp - ec.off_rbp, sv)
  mmem = mdl_mem_write_le(mmem, rsp, 8, ret_a)
  rmem = ref_mwrite8(rmem, rsp, ret_a)
  let mst = { mdl_x86_empty_state(MdlStatus.Running) with
    regs := mregs, rip := pc, zf := zf, sf := sf, cf := cf, of := of, mem := mmem
  }
  let rst = ref_mk(rregs, pc, RefFlags {
    zf := if zf then 1 else 0, sf := if sf then 1 else 0,
    cf := if cf then 1 else 0, of := if of then 1 else 0
  }, rmem)
  (mst, rst, pc, data_ptr, rbp)
}

def br_run_enc_vs_mdl(ev_dir : String, samples : Nat, inject_bug : Bool, emit_ev : Bool) → Result[String, String] {
  let base_seed : Nat = 0x52454612
  let tape = mdl_default_tape()
  for k in 0..samples {
    let draw = ev_splitmix64(base_seed, k)
    let oi = k mod 41
    let ec0 = br_mk_enc_case(draw, oi, true)
    let ec = if inject_bug ∧ k == 0 then { ec0 with bs := [15, 11] } else ec0
    if ec.bs.length ≠ ec.want_len {
      return Result.Err("REFUTED x86_o0_enc_vs_mdl len mismatch at k=" ++ ir_nat_to_string(k) ++ " oi=" ++ ir_nat_to_string(oi))
    }
    let (mst0, _, pc, data_ptr, rbp) = br_init_states(draw, ec)
    let (_, mst1) = mdl_x86_64_step(mst0, tape)
    if ec.is_ud2 {
      if mst1.status ≠ MdlStatus.Trapped {
        return Result.Err("REFUTED x86_o0_enc_vs_mdl ud2 did not trap at k=" ++ ir_nat_to_string(k))
      }
    } else {
      if mst1.status ≠ MdlStatus.Running {
        return Result.Err("REFUTED x86_o0_enc_vs_mdl non-running status at k=" ++ ir_nat_to_string(k) ++ " oi=" ++ ir_nat_to_string(oi))
      }
      if oi == 6 {
        ; imul r64, r64: check product + cf/of overflow flags
        let d = br_pick_non_sp_bp(ev_splitmix64(draw, 1))
        let s = br_pick_non_sp_bp(ev_splitmix64(draw, 2))
        let prod = ir_s_val(64, mst0.regs[d]) * ir_s_val(64, mst0.regs[s])
        let res = ir_wrap_bits(64, prod)
        let ovf = ir_s_val(64, res) ≠ prod
        if mst1.regs[d] ≠ res ∨ mst1.cf ≠ ovf ∨ mst1.of ≠ ovf ∨ mst1.rip ≠ pc + 4 {
          return Result.Err("REFUTED x86_o0_enc_vs_mdl imul mismatch at k=" ++ ir_nat_to_string(k))
        }
      } else if oi == 10 ∨ oi == 11 ∨ oi == 12 {
        ; shl/shr/sar cl: check shift value and flags when cnt != 0
        let d = br_pick_non_sp_bp(ev_splitmix64(draw, 1))
        let cnt = mst0.regs[1] mod 64
        let v = mst0.regs[d]
        let (exp_v, exp_st) = mdl_x86_shift(mst0, if oi == 10 then 4 else if oi == 11 then 5 else 7, 64, v, cnt)
        if mst1.regs[d] ≠ exp_v ∨ mst1.zf ≠ exp_st.zf ∨ mst1.sf ≠ exp_st.sf ∨ mst1.cf ≠ exp_st.cf ∨ mst1.of ≠ exp_st.of ∨ mst1.rip ≠ pc + 3 {
          return Result.Err("REFUTED x86_o0_enc_vs_mdl shift mismatch at k=" ++ ir_nat_to_string(k))
        }
      } else if oi == 16 {
        ; setcc across all 16 cc codes (0..15)
        let d = br_pick_non_sp_bp(ev_splitmix64(draw, 1))
        let cc = ev_splitmix64(draw, 11) mod 16
        let bit_v : Nat = if mdl_x86_cond(mst0, cc) then 1 else 0
        let want = (mst0.regs[d] / 256) * 256 + bit_v
        if mst1.regs[d] ≠ want ∨ mst1.rip ≠ pc + 4 {
          return Result.Err("REFUTED x86_o0_enc_vs_mdl setcc mismatch at k=" ++ ir_nat_to_string(k) ++ " cc=" ++ ir_nat_to_string(cc))
        }
      } else if oi == 36 ∨ oi == 37 {
        ; jcc across all 16 cc codes (0..15)
        let cc = ev_splitmix64(draw, 11) mod 16
        let rel_raw = ev_splitmix64(draw, 9) mod 1024
        let rel_z : Int = if (ev_splitmix64(draw, 10) mod 2) == 0 then Int.ofNat(rel_raw) else 0 - Int.ofNat(rel_raw)
        let want_rip = if mdl_x86_cond(mst0, cc) then ir_wrap_bits(64, Int.ofNat(pc + 6) + rel_z) else pc + 6
        if mst1.rip ≠ want_rip {
          return Result.Err("REFUTED x86_o0_enc_vs_mdl jcc mismatch at k=" ++ ir_nat_to_string(k) ++ " cc=" ++ ir_nat_to_string(cc))
        }
      } else if ¬ec.is_ret ∧ ¬ec.is_call ∧ oi ≠ 34 ∧ oi ≠ 35 {
        if mst1.rip ≠ pc + ec.want_len {
          return Result.Err("REFUTED x86_o0_enc_vs_mdl rip mismatch at k=" ++ ir_nat_to_string(k) ++ " oi=" ++ ir_nat_to_string(oi))
        }
      }
      let _ = (data_ptr, rbp)
    }
  }
  if emit_ev ∧ ¬inject_bug {
    match br_write_ev(ev_dir, "x86_o0_enc_vs_mdl", "mdl_x86_64_step decodes & executes every x86_o0_enc_*", "br_mk_enc_case.41.v1", base_seed, samples) {
      Result.Err(e) ⇒ return Result.Err(e)
      Result.Ok(_) ⇒ {}
    }
  }
  Result.Ok("PASS x86_o0_enc_vs_mdl samples=" ++ ir_nat_to_string(samples) ++ " encoders=41")
}

def br_run_ref_x86_vs_mdl(ev_dir : String, samples : Nat, inject_bug : Bool, emit_ev : Bool) → Result[String, String] {
  let base_seed : Nat = 0x52454613
  let tape = mdl_default_tape()
  for k in 0..samples {
    let draw = ev_splitmix64(base_seed, k)
    let oi = k mod 41
    ; Use the 10 emitted O0 condition codes (ref_cond maps unused cc in {0,1,8,9,10,11} to 15)
    let ec = br_mk_enc_case(draw, oi, false)
    let (mst0, rst0, _, data_ptr, rbp) = br_init_states(draw, ec)
    let (_, mst1) = mdl_x86_64_step(mst0, tape)
    let rst1_raw = ref_x86_step(rst0)
    let rst1 = if inject_bug ∧ k == 0 then { rst1_raw with rip := rst1_raw.rip + 1 } else rst1_raw
    let st_ok = match (mst1.status, rst1.status) {
      (MdlStatus.Running, RefStatus.RRunning) ⇒ true
      (MdlStatus.Trapped, RefStatus.RTrapped) ⇒ true
      (MdlStatus.Stuck(_), RefStatus.RStuck) ⇒ true
      _ ⇒ false
    }
    if ¬st_ok {
      return Result.Err("REFUTED x86_o0_ref_x86_vs_mdl status mismatch at k=" ++ ir_nat_to_string(k) ++ " oi=" ++ ir_nat_to_string(oi))
    }
    if mst1.rip ≠ rst1.rip {
      return Result.Err("REFUTED x86_o0_ref_x86_vs_mdl rip mismatch at k=" ++ ir_nat_to_string(k) ++ " oi=" ++ ir_nat_to_string(oi) ++ " mdl=" ++ ir_nat_to_string(mst1.rip) ++ " ref=" ++ ir_nat_to_string(rst1.rip))
    }
    for r in 0..16 {
      let mv = mdl_u64(mst1.regs[r])
      let rv = mdl_u64(ref_rget(rst1.regs, r))
      if mv ≠ rv {
        return Result.Err("REFUTED x86_o0_ref_x86_vs_mdl reg " ++ ir_nat_to_string(r) ++ " mismatch at k=" ++ ir_nat_to_string(k) ++ " oi=" ++ ir_nat_to_string(oi))
      }
    }
    if ec.check_flags {
      let zf_r = rst1.flags.zf == 1
      let sf_r = rst1.flags.sf == 1
      let cf_r = rst1.flags.cf == 1
      let of_r = rst1.flags.of == 1
      if mst1.zf ≠ zf_r ∨ mst1.sf ≠ sf_r ∨ mst1.cf ≠ cf_r ∨ mst1.of ≠ of_r {
        return Result.Err("REFUTED x86_o0_ref_x86_vs_mdl flags mismatch at k=" ++ ir_nat_to_string(k) ++ " oi=" ++ ir_nat_to_string(oi))
      }
    }
    ; Compare touched memory regions: data_ptr, rbp - off_rbp, rsp0 - 8, rsp0
    let rsp0 = mst0.regs[4]
    if mdl_mem_read_le(mst1.mem, data_ptr, 8) ≠ ref_mread8(rst1.mem, data_ptr) {
      return Result.Err("REFUTED x86_o0_ref_x86_vs_mdl data_ptr mem mismatch at k=" ++ ir_nat_to_string(k) ++ " oi=" ++ ir_nat_to_string(oi))
    }
    if mdl_mem_read_le(mst1.mem, rbp - ec.off_rbp, 8) ≠ ref_mread8(rst1.mem, rbp - ec.off_rbp) {
      return Result.Err("REFUTED x86_o0_ref_x86_vs_mdl frame mem mismatch at k=" ++ ir_nat_to_string(k) ++ " oi=" ++ ir_nat_to_string(oi))
    }
    if mdl_mem_read_le(mst1.mem, rsp0 - 8, 8) ≠ ref_mread8(rst1.mem, rsp0 - 8) {
      return Result.Err("REFUTED x86_o0_ref_x86_vs_mdl push mem mismatch at k=" ++ ir_nat_to_string(k) ++ " oi=" ++ ir_nat_to_string(oi))
    }
  }
  if emit_ev ∧ ¬inject_bug {
    match br_write_ev(ev_dir, "x86_o0_ref_x86_vs_mdl", "ref_x86_step == mdl_x86_64_step on all 41 -O0 encoders", "br_mk_enc_case.41.o0cc.v1", base_seed, samples) {
      Result.Err(e) ⇒ return Result.Err(e)
      Result.Ok(_) ⇒ {}
    }
  }
  Result.Ok("PASS x86_o0_ref_x86_vs_mdl samples=" ++ ir_nat_to_string(samples) ++ " encoders=41")
}

def br_run_ref_core_vs_lemmyi(phase : String, ev_dir : String, tmp_dir : String, samples : Nat, inject_bug : Bool, emit_ev : Bool, mut jobs : List[String]) → Result[String, String] {
  let base_seed : Nat = 0x52454614
  let meta_p = tmp_dir ++ "/meta_ref_core.txt"
  if phase == "emit" {
    var progs : List[CoreProgram] = []
    var lines : List[String] = []
    for k in 0..samples {
      let draw = ev_splitmix64(base_seed, k)
      let kind = k mod 5
      let f = ref_gen_o0_i64_fn(draw, kind, "@o0_f")
      let sigs = match x86_o0_build_sigs([f]) {
        Result.Err(e) ⇒ return Result.Err("build_sigs err k=" ++ ir_nat_to_string(k) ++ ": " ++ e)
        Result.Ok(s) ⇒ s
      }
      let fn0 = match x86_o0_translate_fn(f, sigs) {
        Result.Err(e) ⇒ return Result.Err("translate err k=" ++ ir_nat_to_string(k) ++ ": " ++ e)
        Result.Ok(x) ⇒ x
      }
      let rbp : Nat = 2147454976
      let out = br_run_ref_core(fn0.blocks, rbp, 5000)
      let rv0 = match out {
        RefCoreOut.CRet(some(v), _) ⇒ mdl_u64(v)
        _ ⇒ return Result.Err("ref_core non-CRet at k=" ++ ir_nat_to_string(k) ++ " kind=" ++ ir_nat_to_string(kind))
      }
      let rv = if inject_bug ∧ k == 0 then mdl_u64(ir_bit_xor(64, rv0, 1)) else rv0
      let want = "OK E" ++ ir_nat_to_string(rv mod 256) ++ " 1 1:" ++ ref_bytes_to_hex(br_u64_to_le_bytes(rv))
      lines = lines ++ [want]
      progs = progs ++ [ref_wrap_i64_fn_for_lemmyi(f, [])]
    }
    match br_emit_lemmyi(tmp_dir, "ref_core", progs, 50000, mut jobs) {
      Result.Err(e) ⇒ return Result.Err(e)
      Result.Ok(_) ⇒ {}
    }
    if ¬Fs.writeFileText(meta_p, br_join_lines(lines)) {
      return Result.Err("failed to write " ++ meta_p)
    }
    return Result.Ok("EMIT x86_o0_ref_core_vs_lemmyi samples=" ++ ir_nat_to_string(samples))
  }
  let mtxt = match Fs.readFileText(meta_p) { none ⇒ return Result.Err("missing meta"), some(t) ⇒ t }
  let wants = ref_split_lines(mtxt)
  let gots = match br_read_lemmyi(tmp_dir, "ref_core", samples) { Result.Err(e) ⇒ return Result.Err(e), Result.Ok(g) ⇒ g }
  for k in 0..samples {
    if gots[k] ≠ wants[k] {
      return Result.Err("REFUTED x86_o0_ref_core_vs_lemmyi at k=" ++ ir_nat_to_string(k) ++ " ref=[" ++ wants[k] ++ "] lemmyi=[" ++ gots[k] ++ "]")
    }
  }
  if emit_ev ∧ ¬inject_bug {
    match br_write_ev(ev_dir, "x86_o0_ref_core_vs_lemmyi", "ref_core_* == lemmyi (full 64-bit via LMC1)", "ref_gen_o0_i64_fn.5.v1", base_seed, samples) {
      Result.Err(e) ⇒ return Result.Err(e)
      Result.Ok(_) ⇒ {}
    }
  }
  Result.Ok("PASS x86_o0_ref_core_vs_lemmyi samples=" ++ ir_nat_to_string(samples))
}

def br_check_translate_negatives() → Result[Unit, String] {
  ; 1. >6 params rejected
  let f7 = FnDecl {
    name := "@f7", export_info := none, inline_hint := InlineHint.Default,
    params := [
      Param { name := "%a", ty := CoreType.I64 }, Param { name := "%b", ty := CoreType.I64 },
      Param { name := "%c", ty := CoreType.I64 }, Param { name := "%d", ty := CoreType.I64 },
      Param { name := "%e", ty := CoreType.I64 }, Param { name := "%f", ty := CoreType.I64 },
      Param { name := "%g", ty := CoreType.I64 }
    ],
    results := [CoreType.I64],
    blocks := [Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Ret([Operand.Local("%a")]) }]
  }
  if x86_o0_in_proved_subset(make_ir_module(CoreProgram { globals := [], externs := [], arch_defs := [], fns := [f7] })) {
    return Result.Err("neg: >6 params accepted")
  }
  ; 2. branch to entry block with alloca rejected
  let f_be = ref_main_fn([Block {
    label := "entry", params := [], cold := false,
    instrs := [Instr.Alloca("%p", CoreType.I32, 4)],
    term := Term.Jmp("entry", [])
  }])
  if x86_o0_in_proved_subset(make_ir_module(CoreProgram { globals := [], externs := [], arch_defs := [], fns := [f_be] })) {
    return Result.Err("neg: branch-to-entry with alloca accepted")
  }
  ; 3. duplicate SSA name rejected
  let f_dup = ref_main_fn([Block {
    label := "entry", params := [], cold := false,
    instrs := [Instr.Const("%x", CoreType.I32, Val.Bits(32, 1)), Instr.Const("%x", CoreType.I32, Val.Bits(32, 2))],
    term := Term.Ret([Operand.Local("%x")])
  }])
  if x86_o0_in_proved_subset(make_ir_module(CoreProgram { globals := [], externs := [], arch_defs := [], fns := [f_dup] })) {
    return Result.Err("neg: duplicate SSA accepted")
  }
  ; 4. duplicate block label rejected
  let f_dl = ref_main_fn([
    Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Ret([ref_lit(32, CoreType.I32, 0)]) },
    Block { label := "entry", params := [], cold := false, instrs := [], term := Term.Ret([ref_lit(32, CoreType.I32, 1)]) }
  ])
  if x86_o0_in_proved_subset(make_ir_module(CoreProgram { globals := [], externs := [], arch_defs := [], fns := [f_dl] })) {
    return Result.Err("neg: duplicate block label accepted")
  }
  ; 5. frame > 4096 bytes rejected (300 allocas = 600 slots = 4800 bytes)
  var big_ins : List[Instr] = []
  for i in 0..300 {
    big_ins = big_ins ++ [Instr.Alloca("%q" ++ ir_nat_to_string(i), CoreType.I64, 8)]
  }
  let f_big = ref_main_fn([Block { label := "entry", params := [], cold := false, instrs := big_ins, term := Term.Ret([ref_lit(32, CoreType.I32, 0)]) }])
  if x86_o0_in_proved_subset(make_ir_module(CoreProgram { globals := [], externs := [], arch_defs := [], fns := [f_big] })) {
    return Result.Err("neg: frame > 4096 accepted")
  }
  Result.Ok(())
}

def br_run_translate_vs_lemmyi(phase : String, ev_dir : String, tmp_dir : String, samples : Nat, inject_bug : Bool, emit_ev : Bool, mut jobs : List[String]) → Result[String, String] {
  let base_seed : Nat = 0x52454615
  let meta_p = tmp_dir ++ "/meta_translate.txt"
  if phase == "emit" {
    match br_check_translate_negatives() {
      Result.Err(e) ⇒ return Result.Err("REFUTED x86_o0_translate_vs_lemmyi " ++ e)
      Result.Ok(_) ⇒ {}
    }
    var progs : List[CoreProgram] = []
    var lines : List[String] = []
    let opts_bare = { default_build_opts(Target.X86_64) with opt := OptLevel.O0, trust := TrustMode.Mebro, standalone_exec := false }
    let opts_sa = { opts_bare with standalone_exec := true }
    let tape = mdl_default_tape()
    for k in 0..samples {
      let draw = ev_splitmix64(base_seed, k)
      if (k mod 2) == 0 {
        ; 4-way check: FnDecl (lemmyi, 64-bit) == X86O0Fn (ref_core, 64-bit)
        ; == raw x86_o0_lower_fn bytes (mdl_x86_64, 64-bit) == compile_module ELF64 exit byte
        let f = ref_gen_o0_i64_fn(draw, (k / 2) mod 5, "@main")
        let f_exp = { f with export_info := some(ExportSpec { is_c := false, export_sym := "main" }) }
        let m = make_ir_module(CoreProgram { globals := [], externs := [], arch_defs := [], fns := [f_exp] })
        if ¬x86_o0_in_proved_subset(m) { return Result.Err("translate even k=" ++ ir_nat_to_string(k) ++ " not in subset") }
        let sigs = match x86_o0_build_sigs([f_exp]) { Result.Err(e) ⇒ return Result.Err(e), Result.Ok(s) ⇒ s }
        let fn0 = match x86_o0_translate_fn(f_exp, sigs) { Result.Err(e) ⇒ return Result.Err(e), Result.Ok(x) ⇒ x }
        if fn0.blocks.length ≠ f_exp.blocks.length ∨ fn0.frame_bytes > 4096 {
          return Result.Err("REFUTED x86_o0_translate_vs_lemmyi structural mismatch k=" ++ ir_nat_to_string(k))
        }
        let rv_core = match br_run_ref_core(fn0.blocks, 2147454976, 5000) {
          RefCoreOut.CRet(some(v), _) ⇒ mdl_u64(v)
          _ ⇒ return Result.Err("translate ref_core stuck k=" ++ ir_nat_to_string(k))
        }
        let emitted = x86_o0_lower_fn(fn0)
        if emitted.relocs.length ≠ 0 {
          return Result.Err("REFUTED x86_o0_translate_vs_lemmyi unexpected relocs in call-free fn k=" ++ ir_nat_to_string(k))
        }
        let raw_code = if inject_bug ∧ k == 0 then [15, 11] else emitted.bytes
        let rax_s = match br_run_raw_rax(raw_code, 50000) {
          Result.Err(e) ⇒ "RAW_" ++ e
          Result.Ok(rv_raw) ⇒
            if rv_raw ≠ rv_core then "RAW_NE_CORE:" ++ ir_nat_to_string(rv_raw) ++ "!=" ++ ir_nat_to_string(rv_core)
            else {
              let obj0 = match compile_module(m, opts_bare) { CompileResult.Err(e) ⇒ return Result.Err(e), CompileResult.Ok(b, _) ⇒ b }
              match br_run_elf_exit(obj0, 50000) {
                Result.Err(e) ⇒ "ELF_" ++ e
                Result.Ok(ec) ⇒
                  if ec ≠ (rv_core mod 256) then "ELF_EC_NE:" ++ ir_nat_to_string(ec) ++ "!=" ++ ir_nat_to_string(rv_core mod 256)
                  else "OK E" ++ ir_nat_to_string(rv_core mod 256) ++ " 1 1:" ++ ref_bytes_to_hex(br_u64_to_le_bytes(rv_core))
              }
            }
        }
        lines = lines ++ [rax_s]
        let f_call = { f with name := "@o0_f", export_info := none }
        progs = progs ++ [ref_wrap_i64_fn_for_lemmyi(f_call, [])]
      } else {
        ; Multi-fn standalone proved-subset check: FnDecl (lemmyi) == O0 ELF64 (mdl_x86_64)
        let m = ref_gen_o0_prog(draw, (k / 2) mod 6)
        if ¬x86_o0_in_proved_subset(m) { return Result.Err("translate odd k=" ++ ir_nat_to_string(k) ++ " not in subset") }
        let obj0 = match compile_module(m, opts_sa) { CompileResult.Err(e) ⇒ return Result.Err(e), CompileResult.Ok(b, _) ⇒ b }
        let obj = if inject_bug ∧ k == 0 then ref_mutate_elf_entry(obj0, false) else obj0
        lines = lines ++ [ref_mdl_trace_to_canon(mdl_x86_64_run(obj, [], tape, 100000))]
        progs = progs ++ [m.prog]
      }
    }
    match br_emit_lemmyi(tmp_dir, "translate", progs, 50000, mut jobs) {
      Result.Err(e) ⇒ return Result.Err(e)
      Result.Ok(_) ⇒ {}
    }
    if ¬Fs.writeFileText(meta_p, br_join_lines(lines)) {
      return Result.Err("failed to write " ++ meta_p)
    }
    return Result.Ok("EMIT x86_o0_translate_vs_lemmyi samples=" ++ ir_nat_to_string(samples))
  }
  let mtxt = match Fs.readFileText(meta_p) { none ⇒ return Result.Err("missing meta"), some(t) ⇒ t }
  let wants = ref_split_lines(mtxt)
  let gots = match br_read_lemmyi(tmp_dir, "translate", samples) { Result.Err(e) ⇒ return Result.Err(e), Result.Ok(g) ⇒ g }
  for k in 0..samples {
    if gots[k] ≠ wants[k] {
      return Result.Err("REFUTED x86_o0_translate_vs_lemmyi at k=" ++ ir_nat_to_string(k) ++ " got=[" ++ wants[k] ++ "] lemmyi=[" ++ gots[k] ++ "]")
    }
  }
  if emit_ev ∧ ¬inject_bug {
    match br_write_ev(ev_dir, "x86_o0_translate_vs_lemmyi", "x86_o0_translate_fn preserves semantics (FnDecl == X86O0Fn == ELF64)", "ref_gen_o0_i64_fn+prog.v1", base_seed, samples) {
      Result.Err(e) ⇒ return Result.Err(e)
      Result.Ok(_) ⇒ {}
    }
  }
  Result.Ok("PASS x86_o0_translate_vs_lemmyi samples=" ++ ir_nat_to_string(samples) ++ " negatives=5")
}

shell @main(args : List[String]) → Int / { Alloc } {
  var phase = "emit"
  var pass = ""
  var ev_dir = "build/evidence/passes"
  var tmp_dir = "/tmp"
  var samples : Nat = 2048
  var inject_bug = false
  var emit_ev = true
  var i : Nat = 1
  for _ in 0..args.length {
    if i < args.length {
      let a = args[i]
      if a == "--phase" ∧ i + 1 < args.length {
        phase = args[i + 1]
        i = i + 2
      } else if a == "--pass" ∧ i + 1 < args.length {
        pass = args[i + 1]
        i = i + 2
      } else if a == "--ev-dir" ∧ i + 1 < args.length {
        ev_dir = args[i + 1]
        i = i + 2
      } else if a == "--tmp-dir" ∧ i + 1 < args.length {
        tmp_dir = args[i + 1]
        i = i + 2
      } else if a == "--samples" ∧ i + 1 < args.length {
        samples = br_parse_nat(args[i + 1])
        i = i + 2
      } else if a == "--inject-bug" {
        inject_bug = true
        i = i + 1
      } else if a == "--no-emit-ev" {
        emit_ev = false
        i = i + 1
      } else {
        Fs.eprint("unknown arg: " ++ a ++ "\n")
        return 2
      }
    }
  }
  var jobs : List[String] = []
  let res =
    if pass == "x86_o0_enc_vs_mdl" then
      (if phase == "emit" then br_run_enc_vs_mdl(ev_dir, samples, inject_bug, emit_ev) else Result.Ok(""))
    else if pass == "x86_o0_ref_x86_vs_mdl" then
      (if phase == "emit" then br_run_ref_x86_vs_mdl(ev_dir, samples, inject_bug, emit_ev) else Result.Ok(""))
    else if pass == "x86_o0_ref_core_vs_lemmyi" then
      br_run_ref_core_vs_lemmyi(phase, ev_dir, tmp_dir, samples, inject_bug, emit_ev, mut jobs)
    else if pass == "x86_o0_translate_vs_lemmyi" then
      br_run_translate_vs_lemmyi(phase, ev_dir, tmp_dir, samples, inject_bug, emit_ev, mut jobs)
    else Result.Err("unknown bridge pass: " ++ pass)
  if phase == "emit" {
    let _ = Fs.writeFileText(tmp_dir ++ "/batch_list.txt", br_join_lines(jobs))
  }
  match res {
    Result.Ok(msg) ⇒ {
      if msg ≠ "" { Fs.print(msg ++ "\n") }
      0
    }
    Result.Err(e) ⇒ {
      Fs.eprint("FAIL: " ++ e ++ "\n")
      1
    }
  }
}
EOF

./build/lemmy2 build/run_o0_bridge.lemmy -o build/run_o0_bridge.core
./build/lemmy0-fast build/run_o0_bridge.core -d build/ref_br_s --shards=48 --build build/run_o0_bridge \
  --cc "$CC" --cflags "$REF_CFLAGS" --ldflags "$LD_FAST" --core-hdr build/lemmyi_min.h --extra-objs "$RT_OBJS" >/dev/null
echo "  PASS: built build/lemmyi_eval, build/run_refinement, and build/run_o0_bridge (verifier: $LEMMYK)"

echo "[3/6] Running differential refinement (17 passes/backends + 4 -O0 bridge harnesses)..."
MAIN_TMP="$TMPDIR/main"
mkdir -p "$MAIN_TMP"
rm -f build/evidence/passes/*.lmev

# Emit per-pass batches + run machine models in parallel across all 17 passes
pids=""
for p in $ALL_PASSES; do
  pdir="$MAIN_TMP/p_${p}"
  mkdir -p "$pdir"
  ./build/run_refinement --run-all --phase emit --pass "$p" \
    --ev-dir build/evidence/passes --tmp-dir "$pdir" \
    --samples-opt "$SAMPLES_OPT" --samples-be "$SAMPLES_BE" >"$pdir/emit.log" 2>&1 &
  pids="$pids $p:$!"
done

# Run the 4 -O0 semantic-bridge harnesses in parallel (enc & ref_x86 finish in emit phase)
bridge_samples() {
  case "$1" in
    x86_o0_enc_vs_mdl) echo "$SAMPLES_ENC" ;;
    x86_o0_ref_x86_vs_mdl) echo "$SAMPLES_STEP" ;;
    x86_o0_ref_core_vs_lemmyi) echo "$SAMPLES_CORE" ;;
    x86_o0_translate_vs_lemmyi) echo "$SAMPLES_TR" ;;
  esac
}

for bp in $BRIDGE_PASSES; do
  pdir="$MAIN_TMP/p_${bp}"
  mkdir -p "$pdir"
  ./build/run_o0_bridge --phase emit --pass "$bp" \
    --ev-dir build/evidence/passes --tmp-dir "$pdir" \
    --samples "$(bridge_samples "$bp")" >"$pdir/emit.log" 2>&1 &
  pids="$pids $bp:$!"
done

for pair in $pids; do
  p="${pair%%:*}"
  pid="${pair#*:}"
  if ! wait "$pid"; then
    cat "$MAIN_TMP/p_${p}/emit.log" >&2
    fail "emit phase failed for $p"
  fi
done

cat "$MAIN_TMP"/p_*/batch_list.txt > "$MAIN_TMP/all_batches.txt"
nbatches="$(wc -l < "$MAIN_TMP/all_batches.txt" | tr -d ' ')"
if [ "$nbatches" -gt 0 ]; then
  xargs -P "$NJOBS" -n 2 ./build/lemmyi_eval < "$MAIN_TMP/all_batches.txt"
fi

# Check results & emit 96-byte LMEV v1 kind=2 evidence records
check_fail=0
for p in $ALL_PASSES; do
  pdir="$MAIN_TMP/p_${p}"
  if out="$(./build/run_refinement --run-all --phase check --pass "$p" \
      --ev-dir build/evidence/passes --tmp-dir "$pdir" \
      --samples-opt "$SAMPLES_OPT" --samples-be "$SAMPLES_BE" 2>&1)"; then
    echo "  $out"
    printf '%s\n' "$out" > "$pdir/check.log"
  else
    echo "  $out" >&2
    check_fail=1
  fi
done

for bp in $BRIDGE_PASSES; do
  pdir="$MAIN_TMP/p_${bp}"
  if [ "$bp" = "x86_o0_enc_vs_mdl" ] || [ "$bp" = "x86_o0_ref_x86_vs_mdl" ]; then
    echo "  $(cat "$pdir/emit.log")"
  else
    if out="$(./build/run_o0_bridge --phase check --pass "$bp" \
        --ev-dir build/evidence/passes --tmp-dir "$pdir" \
        --samples "$(bridge_samples "$bp")" 2>&1)"; then
      echo "  $out"
    else
      echo "  $out" >&2
      check_fail=1
    fi
  fi
done
[ "$check_fail" -eq 0 ] || fail "one or more differential refinement harnesses refuted"

# Verify every mutating optimizer pass actually transformed >0 programs and opt_O0 changed 0
for p in $OPT_MUTATING_PASSES; do
  chg="$(sed -n 's/.*changed=\([0-9][0-9]*\).*/\1/p' "$MAIN_TMP/p_${p}/check.log" | tail -n 1)"
  if [ -z "$chg" ] || [ "$chg" -le 0 ]; then
    fail "$p reported changed=${chg:-0} (pass never fired on generated inputs)"
  fi
done
o0_chg="$(sed -n 's/.*changed=\([0-9][0-9]*\).*/\1/p' "$MAIN_TMP/p_opt_O0/check.log" | tail -n 1)"
[ "${o0_chg:-1}" -eq 0 ] || fail "opt_O0 reported changed=$o0_chg (expected 0)"
o0_prv="$(sed -n 's/.*proved_subset=\([0-9][0-9]*\).*/\1/p' "$MAIN_TMP/p_emit_x86_64_O0_proved/check.log" | tail -n 1)"
[ "${o0_prv:-0}" -eq "$SAMPLES_BE" ] || fail "emit_x86_64_O0_proved reported proved_subset=${o0_prv:-0} != $SAMPLES_BE"
echo "  PASS: all 17 passes + 4 -O0 bridge harnesses matched ($nbatches lemmyi batches)"

echo "[4/6] Verifying all 21 LMEV v1 kind=2 records and lemmyc2 --check-demands..."
ev_count=0
for p in $ALL_PASSES $BRIDGE_PASSES; do
  evf="build/evidence/passes/${p}.lmev"
  [ -f "$evf" ] || fail "missing evidence file $evf"
  sz="$(wc -c < "$evf" | tr -d ' ')"
  [ "$sz" -eq 96 ] || fail "$evf has size $sz bytes (expected 96)"
  if ! "$LEMMYK" "$evf" >/dev/null 2>&1; then
    fail "$LEMMYK rejected valid fuzz evidence $evf"
  fi
  if "$LEMMYK" --proved-only "$evf" >/dev/null 2>&1; then
    fail "$LEMMYK --proved-only unexpectedly accepted fuzz evidence $evf"
  fi
  ev_count=$((ev_count + 1))
done
echo "  PASS: $ev_count/21 LMEV v1 kind=2 records (96B each) accepted by $(basename "$LEMMYK") and rejected by --proved-only"

# Bind the 17 verified pass/backend records to the exact elaborated stmt_hash of
# each restored `demand ... needs 🎲` in lemmyc/refinement.lemmy, then verify ALL
# models.lemmy + refinement.lemmy demands under lemmyc2 --fuzz-evidence-dir.
cat > "$TMPDIR/check_ref_dmds.lemmy" <<EOF
include "$ROOT/lemmyc/ir.lemmy"
include "$ROOT/lemmyc/opt.lemmy"
include "$ROOT/lemmyc/elf64.lemmy"
include "$ROOT/lemmyc/backend_x86_64_o0.lemmy"
include "$ROOT/lemmyc/backend_x86_64.lemmy"
include "$ROOT/lemmyc/backend_aarch64.lemmy"
include "$ROOT/lemmyc/backend_spirv.lemmy"
include "$ROOT/lemmyc/backend_wgsl.lemmy"
include "$ROOT/lemmyc/models.lemmy"
include "$ROOT/lemmyc/evidence.lemmy"
include "$ROOT/lemmyc/refinement.lemmy"
EOF
FUZZ_DIR="build/evidence/fuzz"
rm -rf "$FUZZ_DIR"
mkdir -p "$FUZZ_DIR"
efout="$(./build/run_refinement --emit-demand-fuzz --rec-file "$TMPDIR/check_ref_dmds.lemmy" --ev-dir build/evidence/passes --out-dir "$FUZZ_DIR" 2>&1)" \
  || fail "emit-demand-fuzz failed:\n$efout"
echo "  $efout"
d_count=0
first_df=""
while IFS=' ' read -r pname st_hex _rest; do
  [ -n "$pname" ] || continue
  df="$FUZZ_DIR/${st_hex}.lmev"
  [ -f "$df" ] || fail "missing demand fuzz record $df ($pname)"
  "$LEMMYK" --stmt-hash "$st_hex" "$df" >/dev/null 2>&1 \
    || fail "$LEMMYK rejected demand fuzz record $df ($pname)"
  if "$LEMMYK" --proved-only "$df" >/dev/null 2>&1; then
    fail "$LEMMYK --proved-only unexpectedly accepted demand fuzz record $df ($pname)"
  fi
  if [ -z "$first_df" ]; then first_df="${st_hex}.lmev"; fi
  d_count=$((d_count + 1))
done < "$FUZZ_DIR/manifest.txt"
[ "$d_count" -eq 17 ] || fail "expected 17 demand fuzz records in manifest, got $d_count"

dout="$("$LEMMYC" --check-demands --verify-evidence --deny=sorry --fuzz-evidence-dir "$FUZZ_DIR" "$TMPDIR/check_ref_dmds.lemmy" 2>&1)" \
  || fail "lemmyc2 --check-demands --fuzz-evidence-dir failed:\n$dout"
d_tot="$(printf '%s\n' "$dout" | sed -n 's/.*total=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
d_art="$(printf '%s\n' "$dout" | sed -n 's/.*artifacts=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
d_ver="$(printf '%s\n' "$dout" | sed -n 's/.*evidence verified: \([0-9][0-9]*\) artifacts ok.*/\1/p' | tail -n 1)"
d_fuz="$(printf '%s\n' "$dout" | sed -n 's/.*fuzzed=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
printf '%s\n' "$dout" | grep -q 'checked=0 sorry=0' \
  || fail "models+refinement demands reported checked/sorry > 0:\n$dout"
[ -n "$d_tot" ] && [ "$d_tot" -gt 0 ] && [ "$d_art" = "$d_tot" ] && [ "$d_ver" = "$d_tot" ] \
  || fail "models+refinement artifact count mismatch (verified=${d_ver:-?} artifacts=${d_art:-?} != total=${d_tot:-?}):\n$dout"
[ "${d_fuz:-0}" -ge 24 ] \
  || fail "expected >= 24 fuzzed demands (17 pass/backend + 7 pure helpers), got ${d_fuz:-0}:\n$dout"
echo "  PASS: lemmyc2 verified all models+refinement demands ($(printf '%s\n' "$dout" | tail -n 1))"

# Negative fail-closed checks on --fuzz-evidence-dir (must never upgrade or silently accept):
# 1. Missing --fuzz-evidence-dir -> fail with E_FUZZ_UNDECIDABLE
set +e
n_noflag="$("$LEMMYC" --check-demands --verify-evidence --deny=sorry "$TMPDIR/check_ref_dmds.lemmy" 2>&1)"
nrc=$?
set -e
if [ "$nrc" -eq 0 ] || ! printf '%s\n' "$n_noflag" | grep -q 'E_FUZZ_UNDECIDABLE'; then
  fail "expected E_FUZZ_UNDECIDABLE without --fuzz-evidence-dir (rc=$nrc): $n_noflag"
fi
# 2. --deny=sorry,fuzzed -> must reject the 24 Fuzzed demands (never upgraded to Proved)
if "$LEMMYC" --check-demands --verify-evidence --deny=sorry,fuzzed --fuzz-evidence-dir "$FUZZ_DIR" "$TMPDIR/check_ref_dmds.lemmy" >/dev/null 2>&1; then
  fail "--deny=fuzzed unexpectedly accepted external LMEV kind=2 records"
fi
# 3. Missing one record file -> fail with E_FUZZ_UNDECIDABLE
FNEG="$TMPDIR/fuzz_neg"
mkdir -p "$FNEG/missing" "$FNEG/bad_seed" "$FNEG/bad_byte"
cp "$FUZZ_DIR"/*.lmev "$FNEG/missing/"
rm -f "$FNEG/missing/$first_df"
set +e
n_miss="$("$LEMMYC" --check-demands --verify-evidence --deny=sorry --fuzz-evidence-dir "$FNEG/missing" "$TMPDIR/check_ref_dmds.lemmy" 2>&1)"
nrc=$?
set -e
if [ "$nrc" -eq 0 ] || ! printf '%s\n' "$n_miss" | grep -q 'E_FUZZ_UNDECIDABLE'; then
  fail "expected E_FUZZ_UNDECIDABLE with missing $first_df (rc=$nrc)"
fi
# 4. Wrong seed (flip bit in byte 72) and 5. Tampered stmt_hash byte (flip bit in byte 8)
cp "$FUZZ_DIR"/*.lmev "$FNEG/bad_seed/"
cp "$FUZZ_DIR"/*.lmev "$FNEG/bad_byte/"
python3 - "$FNEG/bad_seed/$first_df" "$FNEG/bad_byte/$first_df" <<'PY'
import sys
for path, off in ((sys.argv[1], 72), (sys.argv[2], 8)):
    b = bytearray(open(path, "rb").read())
    b[off] ^= 0x01
    open(path, "wb").write(b)
PY
for kind in bad_seed bad_byte; do
  set +e
  nout="$("$LEMMYC" --check-demands --verify-evidence --deny=sorry --fuzz-evidence-dir "$FNEG/$kind" "$TMPDIR/check_ref_dmds.lemmy" 2>&1)"
  nrc=$?
  set -e
  if [ "$nrc" -eq 0 ] || ! printf '%s\n' "$nout" | grep -q 'E_FUZZ_UNDECIDABLE'; then
    fail "expected E_FUZZ_UNDECIDABLE on $kind $first_df (rc=$nrc)"
  fi
done
echo "  PASS: --fuzz-evidence-dir fail-closed checks (5/5: missing flag, --deny=fuzzed, missing file, wrong seed, tampered byte)"

echo "[5/6] Running output-level mutation self-test (--inject-bug) across all 21 oracles..."
MUT_TMP="$TMPDIR/mut"
mkdir -p "$MUT_TMP"
pids=""
for p in $ALL_PASSES; do
  mdir="$MUT_TMP/p_${p}"
  mkdir -p "$mdir"
  ./build/run_refinement --run-all --phase emit --pass "$p" --inject-bug "$p" --no-emit-ev \
    --ev-dir "$mdir" --tmp-dir "$mdir" --samples-opt 4 --samples-be 4 >"$mdir/emit.log" 2>&1 &
  pids="$pids $p:$!"
done
for pair in $pids; do
  p="${pair%%:*}"
  pid="${pair#*:}"
  wait "$pid" || fail "mutation emit failed for $p"
done
for bp in x86_o0_ref_core_vs_lemmyi x86_o0_translate_vs_lemmyi; do
  mdir="$MUT_TMP/p_${bp}"
  mkdir -p "$mdir"
  ./build/run_o0_bridge --phase emit --pass "$bp" --inject-bug --no-emit-ev \
    --ev-dir "$mdir" --tmp-dir "$mdir" --samples 4 >"$mdir/emit.log" 2>&1 \
    || fail "mutation emit failed for $bp"
done
cat "$MUT_TMP"/p_*/batch_list.txt > "$MUT_TMP/all_batches.txt"
xargs -P "$NJOBS" -n 2 ./build/lemmyi_eval < "$MUT_TMP/all_batches.txt"

mut_ok=0
for p in $ALL_PASSES; do
  mdir="$MUT_TMP/p_${p}"
  set +e
  mout="$(./build/run_refinement --run-all --phase check --pass "$p" --inject-bug "$p" --no-emit-ev \
    --ev-dir "$mdir" --tmp-dir "$mdir" --samples-opt 4 --samples-be 4 2>&1)"
  mrc=$?
  set -e
  if [ "$mrc" -eq 0 ] || ! printf '%s\n' "$mout" | grep -q 'REFUTED'; then
    fail "mutation self-test FAILED for $p (rc=$mrc): $mout"
  fi
  mut_ok=$((mut_ok + 1))
done
for bp in $BRIDGE_PASSES; do
  mdir="$MUT_TMP/p_${bp}"
  mkdir -p "$mdir"
  bphase="check"
  if [ "$bp" = "x86_o0_enc_vs_mdl" ] || [ "$bp" = "x86_o0_ref_x86_vs_mdl" ]; then
    bphase="emit"
  fi
  set +e
  mout="$(./build/run_o0_bridge --phase "$bphase" --pass "$bp" --inject-bug --no-emit-ev \
    --ev-dir "$mdir" --tmp-dir "$mdir" --samples 4 2>&1)"
  mrc=$?
  set -e
  if [ "$mrc" -eq 0 ] || ! printf '%s\n' "$mout" | grep -q 'REFUTED'; then
    fail "mutation self-test FAILED for $bp (rc=$mrc): $mout"
  fi
  mut_ok=$((mut_ok + 1))
done
echo "  PASS: $mut_ok/21 pass/bridge oracles refuted output-level injected bugs"

echo "[6/6] Validating real-CPU MdlRecordings (§7.4(1), 64 fixtures)..."
REC_TMP="$TMPDIR/recs"
mkdir -p "$REC_TMP/objs" "$REC_TMP/work"
./build/run_refinement --emit-recordings --phase emit --out-dir "$REC_TMP/objs" --tmp-dir "$REC_TMP/work" >/dev/null
xargs -P "$NJOBS" -n 2 ./build/lemmyi_eval < "$REC_TMP/work/batch_list.txt"
./build/run_refinement --emit-recordings --phase check --out-dir "$REC_TMP/objs" --tmp-dir "$REC_TMP/work" >/dev/null

ARCH="$(uname -m)"
if [ "$ARCH" = "x86_64" ]; then
  python3 - "$LD" "$REC_TMP/objs" "$REC_TMP/captured.txt" <<'PY'
import os, subprocess, sys

ld_bin, obj_dir, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
manifest = os.path.join(obj_dir, "manifest.txt")
with open(manifest, "r", encoding="utf-8") as f:
    lines = [l.strip() for l in f if l.strip()]

hdr = lines[0]
mhash = hdr.split("model_hash=")[1].split()[0]
dev = "x86_64-linux-host"
out_lines = [
    "# Checked-in real-CPU x86_64 MdlRecording fixtures (docs/spec/07-targets-and-models.md §7.4(1))",
    "# Single-threaded execution validated 3-way: host x86_64 CPU == mdl_x86_64_run == lemmyi.",
    "# Note: mdl_x86_64_step is sequential single-threaded (not multi-core x86-TSO).",
    "# Kinds: 0..11 = O1, 100..105 = O0 proved-subset (backend_x86_64_o0), 200..206 = O0 targeted full-ISA, 207..218 = O0 full-ISA.",
    "# Columns: idx device_id model_hash kind seed exit_code stdout_hex_or_dash",
]
count = 0
for idx, ln in enumerate(lines[1:]):
    obj_name, kind, seed, canon = ln.split("|", 3)
    obj_p = os.path.join(obj_dir, obj_name)
    exe_p = os.path.join(obj_dir, f"exe_{idx}")
    subprocess.run([ld_bin, "-static", obj_p, "-o", exe_p], check=True)
    res = subprocess.run([exe_p], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=5)
    got_rc = res.returncode & 0xff
    got_hex = res.stdout.hex() if res.stdout else "-"

    parts = canon.split()
    assert parts[0] == "OK" and parts[1].startswith("E"), f"bad canon: {canon}"
    mdl_rc = int(parts[1][1:]) & 0xff
    nw = int(parts[2])
    mdl_stdout = ""
    for w in parts[3:3 + nw]:
        fd_s, hx = w.split(":", 1)
        if fd_s == "1":
            mdl_stdout += hx
    mdl_hex = mdl_stdout if mdl_stdout else "-"
    if got_rc != mdl_rc or got_hex != mdl_hex:
        print(f"MISMATCH idx={idx} kind={kind} seed={seed}: host=({got_rc},{got_hex}) mdl=({mdl_rc},{mdl_hex})", file=sys.stderr)
        sys.exit(1)
    out_lines.append(f"{idx} {dev} {mhash} {kind} {seed} {got_rc} {got_hex}")
    count += 1

with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(out_lines) + "\n")
print(f"  PASS: {count}/{count} real x86_64 host executions matched mdl_x86_64_run and lemmyi (3-way)")
PY
  if [ "${REF_UPDATE_RECORDINGS:-0}" = "1" ]; then
    mkdir -p lemmyc/recordings
    cp "$REC_TMP/captured.txt" lemmyc/recordings/x86_64_host.txt
    echo "  UPDATED: lemmyc/recordings/x86_64_host.txt"
  fi
else
  echo "  SKIP: live x86_64 execution on non-x86_64 host ($ARCH); verifying checked-in fixture only"
fi

[ -f "lemmyc/recordings/x86_64_host.txt" ] || fail "missing lemmyc/recordings/x86_64_host.txt"
vout="$(./build/run_refinement --verify-recordings --rec-file lemmyc/recordings/x86_64_host.txt 2>&1)" \
  || fail "mdl_validate_recording failed on lemmyc/recordings/x86_64_host.txt: $vout"
echo "  $vout"

# Negative tamper checks: flipped exit code, flipped stdout byte, stale model_hash=0, truncated fixture
python3 - lemmyc/recordings/x86_64_host.txt "$REC_TMP/bad_ec.txt" "$REC_TMP/bad_out.txt" "$REC_TMP/bad_hash.txt" "$REC_TMP/bad_trunc.txt" <<'PY'
import sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    lines = f.read().splitlines()
bad_ec, bad_out, bad_hash = list(lines), list(lines), list(lines)
bad_trunc = []
done_ec = done_out = False
for i, ln in enumerate(lines):
    if len(bad_trunc) < 12:
        bad_trunc.append(ln)
    if ln and not ln.startswith("#"):
        cols = ln.split()
        if not done_ec:
            c_ec = list(cols); c_ec[5] = str((int(cols[5]) ^ 1) & 0xff)
            bad_ec[i] = " ".join(c_ec)
            c_h = list(cols); c_h[2] = "0"
            bad_hash[i] = " ".join(c_h)
            done_ec = True
        if not done_out and cols[6] != "-":
            hx = cols[6]
            nb = (int(hx[:2], 16) ^ 1) & 0xff
            c_o = list(cols); c_o[6] = f"{nb:02x}" + hx[2:]
            bad_out[i] = " ".join(c_o)
            done_out = True
assert done_ec and done_out
for p, data in ((sys.argv[2], bad_ec), (sys.argv[3], bad_out), (sys.argv[4], bad_hash), (sys.argv[5], bad_trunc)):
    with open(p, "w", encoding="utf-8") as f:
        f.write("\n".join(data) + "\n")
PY
for tf in bad_ec.txt bad_out.txt bad_hash.txt bad_trunc.txt; do
  if ./build/run_refinement --verify-recordings --rec-file "$REC_TMP/$tf" >/dev/null 2>&1; then
    fail "verify-recordings unexpectedly accepted tampered fixture $tf"
  fi
done
echo "  PASS: recording tamper checks rejected flipped exit code, flipped stdout, stale model_hash=0, and truncated file"
echo "ALL LEMMYC REFINEMENT CHECKS PASSED!"
