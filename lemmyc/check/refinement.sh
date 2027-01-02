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
#      100% `x86_o0_in_proved_subset`) + all 6 -O0 semantic-bridge harnesses
#      (`x86_o0_enc_vs_mdl` 2048, `x86_o0_ref_x86_vs_mdl` 2048,
#       `x86_o0_ref_core_vs_lemmyi` 5120, `x86_o0_translate_vs_lemmyi` 2048,
#       `x86_o0_tr_vs_shipped` 2048: shipped proved `x86_o0_tr_translate` vs
#       shipped `x86_o0_translate_fn` (strict: zero core + Phase-7a coverage gap),
#       `x86_o0_tr_src_vs_lemmyi` 2048: verbatim proof source semantics
#       `tr_run_src` (lemmyc/proofs/x86_o0_translate.lemmy) vs unmodified lemmyi) and emit 23 96-byte LMEV v1 kind=2 records to
#      build/evidence/passes/<name>.lmev
#   4. Verify all 23 LMEV records with lemmyk2 (accept) and lemmyk2 --proved-only (reject)
#   5. Output-level mutation self-test (--inject-bug): assert EVERY oracle check (27/27) refutes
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
SAMPLES_TRV="${REF_SAMPLES_TRV:-2048}"
SAMPLES_TRS="${REF_SAMPLES_TRS:-2048}"
# REF_TR_STRICT defaults to 1 (strict: fail x86_o0_tr_vs_shipped on any coverage
# gap between proved x86_o0_tr_translate and shipped x86_o0_translate_fn).
TR_STRICT_FLAG=""
if [ "${REF_TR_STRICT:-1}" = "1" ]; then TR_STRICT_FLAG="--strict"; fi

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
x86_o0_tr_vs_shipped
x86_o0_tr_src_vs_lemmyi
"

# Bridge harnesses that finish in the emit phase (no lemmyi batch).
bridge_emit_only() {
  case "$1" in
    x86_o0_enc_vs_mdl|x86_o0_ref_x86_vs_mdl|x86_o0_tr_vs_shipped) return 0 ;;
    *) return 1 ;;
  esac
}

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

echo "[1/7] Checking Bootstrap-Lemmy constraints, models.lemmy SHA-256 hashes, and demands..."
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

# Assert exact pass-registry parity between lemmyc/models.lemmy (mdl_verified_passes)
# and lemmyc/opt.lemmy (opt_pass_catalog / opt_pass_evidence): exact order, names, and groundedness.
python3 - "$ROOT/lemmyc/models.lemmy" "$ROOT/lemmyc/opt.lemmy" <<'PY'
import re, sys
mdl_txt = open(sys.argv[1], "r", encoding="utf-8").read()
opt_txt = open(sys.argv[2], "r", encoding="utf-8").read()

m_ev = re.search(r'def opt_pass_evidence\(pass_name : String\) → PassEvidence \{(.*?)\n\}', opt_txt, re.S)
if not m_ev:
    raise SystemExit("FAIL: could not locate opt_pass_evidence in opt.lemmy")
ev_map = {}
for m in re.finditer(r'pass_name == "([^"]+)" then PassEvidence\.([A-Za-z]+)', m_ev.group(1)):
    ev_map[m.group(1)] = (m.group(2) == "Proved")

m_cat = re.search(r'def opt_pass_catalog\(\) → List\[PassInfo\] \{(.*?)\n\}', opt_txt, re.S)
if not m_cat:
    raise SystemExit("FAIL: could not locate opt_pass_catalog in opt.lemmy")
opt_passes = []
for m in re.finditer(r'PassInfo\s*\{\s*name\s*:=\s*"([^"]+)",\s*grounded\s*:=\s*pass_is_grounded\(opt_pass_evidence\("([^"]+)"\)\)\s*\}', m_cat.group(1)):
    if m.group(1) != m.group(2):
        raise SystemExit(f"FAIL: opt_pass_catalog self-mismatch: {m.group(1)} vs {m.group(2)}")
    if m.group(1) not in ev_map:
        raise SystemExit(f"FAIL: opt_pass_catalog entry {m.group(1)} missing from opt_pass_evidence")
    opt_passes.append((m.group(1), ev_map[m.group(1)]))

m_mdl = re.search(r'def mdl_verified_passes\(\) → List\[PassInfo\] \{(.*?)\n\}', mdl_txt, re.S)
if not m_mdl:
    raise SystemExit("FAIL: could not locate mdl_verified_passes in models.lemmy")
mdl_passes = []
for m in re.finditer(r'PassInfo\s*\{\s*name\s*:=\s*"([^"]+)",\s*grounded\s*:=\s*(true|false)\s*\}', m_mdl.group(1)):
    mdl_passes.append((m.group(1), m.group(2) == "true"))

if not opt_passes or mdl_passes != opt_passes:
    raise SystemExit(f"FAIL: pass registry drift!\n  mdl_verified_passes = {mdl_passes}\n  opt_pass_catalog    = {opt_passes}")
for req in ("opt_O0", "lower_pure_o0", "emit_x86_64_o0"):
    if (req, True) not in mdl_passes:
        raise SystemExit(f"FAIL: expected grounded pass {req} in both registries")
print(f"  PASS: pass registry parity ({len(mdl_passes)} passes exact match: models.lemmy == opt.lemmy)")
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

echo "[2/7] Building build/lemmyi_eval, build/run_refinement, and build/run_o0_bridge..."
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

# Verify the shipped pure trie-backed translator API is present in
# backend_x86_64_o0.lemmy, and extract verbatim the executable (non-Prop,
# non-theorem) operational semantics closure (`tr_step_out_src`, `tr_step_out_tgt`,
# `tr_src_bind_params`, `tr_tgt_bind_params`, `tr_sub64`, `tr_u64`) from
# lemmyc/proofs/x86_o0_translate.lemmy (zero hand copies).
# Decls already defined by the shipped includes are taken from the shipped code.
# tr_run_src / tr_run_tgt are deliberately not roots: they recurse via a
# succ(k) Nat pattern that lower_core / lemmy2 currently miscompile, so the
# harness iterates their one-step bodies tr_step_out_src / tr_step_out_tgt,
# which is exactly their definition (x86_o0_translate.lemmy tr_run_src).
python3 - "$ROOT/lemmyc/proofs/x86_o0_translate.lemmy" "$ROOT/build/tr_o0_extracted.lemmy" \
  "$ROOT/lemmyc/ir.lemmy" "$ROOT/lemmyc/backend_x86_64_o0.lemmy" "$ROOT/lemmyc/models.lemmy" \
  "$ROOT/lemmyc/refinement.lemmy" "$ROOT/build/ref_o0_extracted.lemmy" <<'PY'
import re, sys
src_path, out_path, shipped = sys.argv[1], sys.argv[2], sys.argv[3:]
start_re = re.compile(r"^(def|type|enum|theorem|demand|include)\s+([A-Za-z_][A-Za-z0-9_]*)?")
def top_names(path):
    names = set()
    for ln in open(path, "r", encoding="utf-8"):
        m = start_re.match(ln)
        if m and m.group(1) in ("def", "type", "enum") and m.group(2):
            names.add(m.group(2))
    return names
shipped_names = set()
for p in shipped:
    shipped_names |= top_names(p)
shipped_req = [
    "TrFn", "TrBlock", "TrInstr", "TrTerm", "TrOpnd", "TrVal", "TrTy", "TrParam",
    "TrSigTbl", "TrSsaTbl", "TrIdxTbl", "TrTransOut",
    "tr_translate_fn_ex", "tr_translate_fn", "tr_build_sigs", "tr_check_subset",
    "tr_sig_empty", "tr_sig_lookup", "tr_res_ty_opt", "tr_alloca_lookup",
    "tr_blocks_core", "x86_o0_tr_fn", "x86_o0_tr_fns", "x86_o0_tr_translate",
]
for req in shipped_req:
    if req not in shipped_names:
        raise SystemExit(f"FAIL: shipped translator decl {req} missing from shipped includes")
lines = open(src_path, "r", encoding="utf-8").read().splitlines(True)
chunks, cur = [], None
for ln in lines:
    m = start_re.match(ln)
    if m:
        if cur is not None:
            chunks.append(cur)
        cur = {"kind": m.group(1), "name": m.group(2) or "", "text": [ln]}
    elif cur is not None and not ln.startswith(";"):
        cur["text"].append(ln)
if cur is not None:
    chunks.append(cur)
decls, order = {}, []
for c in chunks:
    if c["kind"] not in ("def", "type", "enum"):
        continue
    text = "".join(c["text"]).rstrip() + "\n"
    if c["kind"] == "def":
        rm = re.search(r"→\s*([^\n{]+)", text.split("{", 1)[0])
        if rm and rm.group(1).strip().startswith("Prop"):
            continue
    if c["name"] in decls:
        raise SystemExit(f"FAIL: duplicate decl {c['name']} in {src_path}")
    decls[c["name"]] = text
    order.append(c["name"])
roots = ["tr_sub64", "tr_u64", "tr_step_out_src", "tr_step_out_tgt",
         "tr_src_bind_params", "tr_tgt_bind_params"]
tok_re = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
need, stack = set(), list(roots)
while stack:
    n = stack.pop()
    if n in need or n in shipped_names:
        continue
    if n not in decls:
        raise SystemExit(f"FAIL: tr harness root/dependency {n} not found in {src_path} or shipped includes")
    need.add(n)
    for t in set(tok_re.findall(decls[n])):
        if t in decls and t not in need:
            stack.append(t)
if not need:
    raise SystemExit("FAIL: extracted 0 operational-semantics decls from x86_o0_translate.lemmy")
body = "".join("\n" + decls[n] for n in order if n in need)
if re.search(r"\bsucc\s*\(", body):
    raise SystemExit("FAIL: extracted tr_* closure uses a succ(k) pattern (miscompiled by lower_core/lemmy2)")
hdr = "; AUTO-EXTRACTED verbatim from lemmyc/proofs/x86_o0_translate.lemmy — do not edit.\n"
open(out_path, "w", encoding="utf-8").write(hdr + body)
print(f"  extracted {len(need)} tr_* semantics decls from x86_o0_translate.lemmy")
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
include "$ROOT/build/tr_o0_extracted.lemmy"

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

def br_emit_lemmyi(tmp_dir : String, tag : String, progs : List[CoreProgram], fuel : Nat, mut jobs : List[String]) → Result[Unit, String] / { Fs } {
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

def br_read_lemmyi(tmp_dir : String, tag : String, count : Nat) → Result[List[String], String] / { Fs } {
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

def br_write_ev(ev_dir : String, name : String, stmt : String, gen : String, seed : Nat, samples : Nat) → Result[Unit, String] / { Fs } {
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
        MdlStatus.StackExhausted ⇒ return Result.Err("STACK_EXHAUSTED")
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
        MdlStatus.StackExhausted ⇒ return Result.Err("STACK_EXHAUSTED")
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
  else if oi == 6 then { defc with bs := x86_o0_enc_imul_rr(d, s), want_len := 4, check_flags := false } ; ref_x86_step leaves flags don't-care (never consumed by -O0); x86_o0_enc_vs_mdl checks cf/of directly
  else if oi == 7 then { defc with bs := x86_o0_enc_and_rr(d, s), want_len := 3 }
  else if oi == 8 then { defc with bs := x86_o0_enc_or_rr(d, s), want_len := 3 }
  else if oi == 9 then { defc with bs := x86_o0_enc_xor_rr(d, s), want_len := 3 }
  else if oi == 10 then { defc with bs := x86_o0_enc_shl_cl(d), want_len := 3, check_flags := false } ; ref_x86_step leaves flags don't-care; x86_o0_enc_vs_mdl checks zf/sf/cf/of directly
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

def br_run_enc_vs_mdl(ev_dir : String, samples : Nat, inject_bug : Bool, emit_ev : Bool) → Result[String, String] / { Fs } {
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

def br_run_ref_x86_vs_mdl(ev_dir : String, samples : Nat, inject_bug : Bool, emit_ev : Bool) → Result[String, String] / { Fs } {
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

def br_run_ref_core_vs_lemmyi(phase : String, ev_dir : String, tmp_dir : String, samples : Nat, inject_bug : Bool, emit_ev : Bool, mut jobs : List[String]) → Result[String, String] / { Fs } {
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

def br_run_translate_vs_lemmyi(phase : String, ev_dir : String, tmp_dir : String, samples : Nat, inject_bug : Bool, emit_ev : Bool, mut jobs : List[String]) → Result[String, String] / { Fs } {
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

; ---------------------------------------------------------------------------
; Differential tie of lemmyc/proofs/x86_o0_translate.lemmy to the shipped code.
; tr_translate_fn / tr_build_sigs / tr_check_subset / x86_o0_tr_* are shipped
; directly in lemmyc/backend_x86_64_o0.lemmy; the operational semantics
; (tr_step_out_src / tr_step_out_tgt / tr_*_bind_params) are verbatim-extracted
; from the proof (build/tr_o0_extracted.lemmy).
; ---------------------------------------------------------------------------

def br_tr_lit64(v : Nat) → Operand {
  Operand.Lit(CoreType.I64, Val.Bits(64, v))
}

def br_tr_p64(nm : String) → Param {
  Param { name := nm, ty := CoreType.I64 }
}

def br_tr_set_entry(f : FnDecl, e2 : Block) → FnDecl {
  { f with blocks := [e2] ++ f.blocks.slice(1, f.blocks.length) }
}

; 22 negative mutation kinds, each a distinct x86_o0_translate_fn /
; x86_o0_build_sigs rejection class (asserted rejected by the shipped gate).
def br_tr_nmut() → Nat { 22 }

def br_tr_mutate(f : FnDecl, kind : Nat) → List[FnDecl] {
  let e = f.blocks[0]
  let lit1 = br_tr_lit64(1)
  let ret1 = Term.Ret([lit1])
  let kk = kind mod br_tr_nmut()
  if kk == 0 {
    return [{ f with blocks := f.blocks ++ [e] }]
  } else if kk == 1 {
    return [br_tr_set_entry(f, { e with instrs := [Instr.Const("%mdup", CoreType.I64, Val.Bits(64, 1)), Instr.Const("%mdup", CoreType.I64, Val.Bits(64, 2))] ++ e.instrs })]
  } else if kk == 2 {
    return [br_tr_set_entry(f, { e with params := [br_tr_p64("%mep")] })]
  } else if kk == 3 {
    return [{ f with blocks := f.blocks ++ [Block { label := "mna", params := [], cold := false, instrs := [Instr.Alloca("%mna", CoreType.I64, 8)], term := ret1 }] }]
  } else if kk == 4 {
    return [br_tr_set_entry(f, { e with term := Term.Jmp("no_such_label", []) })]
  } else if kk == 5 {
    return [br_tr_set_entry(f, { e with term := Term.Ret([Operand.Local("%no_such")]) })]
  } else if kk == 6 {
    return [br_tr_set_entry(f, { e with instrs := [Instr.Const("%m6a", CoreType.I64, Val.Bits(64, 1)), Instr.IntBin("%m6", IntBinOp.Add, CoreType.I32, Operand.Local("%m6a"), Operand.Local("%m6a"))] ++ e.instrs })]
  } else if kk == 7 {
    return [{ f with results := [CoreType.I64, CoreType.I64] }]
  } else if kk == 8 {
    return [br_tr_set_entry(f, { e with instrs := [Instr.Const("%m8", CoreType.I8, Val.Bits(8, 1))] ++ e.instrs })]
  } else if kk == 9 {
    return [br_tr_set_entry(f, { e with instrs := [Instr.Const("%m9a", CoreType.I64, Val.Bits(64, 7)), Instr.IntBin("%m9", IntBinOp.SRem, CoreType.I64, lit1, Operand.Local("%m9a"))] ++ e.instrs })]
  } else if kk == 10 {
    return [br_tr_set_entry(f, { e with instrs := [Instr.AtomicFence(MemOrd.SeqCst)] ++ e.instrs })]
  } else if kk == 11 {
    return [br_tr_set_entry(f, { e with term := Term.Unreachable })]
  } else if kk == 12 {
    var big : List[Instr] = []
    for i in 0..520 {
      big = big ++ [Instr.Alloca("%mbig" ++ ir_nat_to_string(i), CoreType.I64, 8)]
    }
    return [br_tr_set_entry(f, { e with instrs := big ++ e.instrs })]
  } else if kk == 13 {
    return [{ f with params := [br_tr_p64("%mx")], export_info := some(ExportSpec { is_c := false, export_sym := "main" }) }]
  } else if kk == 14 {
    return [{ f with params := [br_tr_p64("%q1"), br_tr_p64("%q2"), br_tr_p64("%q3"), br_tr_p64("%q4"), br_tr_p64("%q5"), br_tr_p64("%q6"), br_tr_p64("%q7")] }]
  } else if kk == 15 {
    return [br_tr_set_entry(f, { e with instrs := [Instr.Call([], "@no_such_fn", [])] ++ e.instrs })]
  } else if kk == 16 {
    return [br_tr_set_entry(f, { e with instrs := [Instr.Call(["%m16"], f.name, [lit1])] ++ e.instrs })]
  } else if kk == 17 {
    return [br_tr_set_entry(f, { e with instrs := [Instr.Alloca("%m17", CoreType.I64, 3)] ++ e.instrs })]
  } else if kk == 18 {
    let e18 = { e with term := Term.Jmp("m18b", []) }
    let b18 = Block { label := "m18b", params := [br_tr_p64("%m18x")], cold := false, instrs := [], term := Term.Ret([Operand.Local("%m18x")]) }
    return [{ f with blocks := [e18] ++ f.blocks.slice(1, f.blocks.length) ++ [b18] }]
  } else if kk == 19 {
    return [br_tr_set_entry(f, { e with instrs := [Instr.Alloca("%m19", CoreType.I64, 8)] ++ e.instrs, term := Term.Jmp(e.label, []) })]
  } else if kk == 20 {
    return [f, f]
  }
  [{ f with name := "@m21-x" }, { f with name := "@m21+x" }]
}

; Phase-7a widening probes: insert one dead instruction lowered by the Phase-7a
; extended translator (IntUn.Not, UMin, Select, Conv.ZExt, PtrAdd, const Shl,
; SMax) into an otherwise proved-subset fn, verifying both shipped and proved
; x86_o0_tr_translate accept them with identical X86O0Fn (zero coverage gap).
def br_tr_nprobe() → Nat { 7 }

def br_tr_probe(f : FnDecl, kind : Nat) → FnDecl {
  let e = f.blocks[0]
  let l64 = br_tr_lit64(5)
  let pk = kind mod br_tr_nprobe()
  let extra : List[Instr] =
    if pk == 0 then [Instr.IntUn("%w0", IntUnOp.Not, CoreType.I64, l64)]
    else if pk == 1 then [Instr.IntBin("%w1", IntBinOp.UMin, CoreType.I64, l64, br_tr_lit64(9))]
    else if pk == 2 then [Instr.Select("%w2", CoreType.I1, Operand.Lit(CoreType.I1, Val.Bits(1, 1)), CoreType.I64, l64, br_tr_lit64(9))]
    else if pk == 3 then [Instr.Conv("%w3", ConvOp.ZExt, CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 7)), CoreType.I64)]
    else if pk == 4 then [Instr.Alloca("%w4p", CoreType.I64, 8), Instr.PtrAdd("%w4", Operand.Local("%w4p"), br_tr_lit64(0), 1)]
    else if pk == 5 then [Instr.IntBin("%w5", IntBinOp.Shl, CoreType.I64, br_tr_lit64(1), br_tr_lit64(3))]
    else [Instr.IntBin("%w6", IntBinOp.SMax, CoreType.I32, Operand.Lit(CoreType.I32, Val.Bits(32, 3)), Operand.Lit(CoreType.I32, Val.Bits(32, 4)))]
  br_tr_set_entry(f, { e with instrs := extra ++ e.instrs })
}

type BrTrStat {
  fn_acc   : Nat
  fn_rej   : Nat
  fn_gap   : Nat
  gate_acc : Bool
  gate_gap : Bool
  gap_note : String
}

; Compare shipped x86_o0_build_sigs / x86_o0_translate_fn / x86_o0_in_proved_subset
; (on fns_s) against the proved translator tr_build_sigs / x86_o0_tr_translate /
; tr_check_subset (on shipped x86_o0_tr_fns(fns_t); fns_t == fns_s except under
; --inject-kind rej).
; HARD failures: both accept with different X86O0Fn; proved accepts what shipped
; rejects; any TrSigTbl disagreement. Under --strict (default), any coverage gap
; (shipped accepts what x86_o0_tr_translate rejects) is also fatal.
def br_tr_compare(fns_s : List[FnDecl], fns_t : List[FnDecl], m : IrModule, inj : String, k : Nat) → Result[BrTrStat, String] {
  let ks = " k=" ++ ir_nat_to_string(k)
  let tfns = x86_o0_tr_fns(fns_t)
  let ts_o0 = tr_build_sigs(tfns)
  let ts_o = if inj == "sig" ∧ k == 0 then (match ts_o0 { some(_) ⇒ some(tr_sig_empty()), none ⇒ none }) else ts_o0
  var acc : Nat = 0
  var rej : Nat = 0
  var gap : Nat = 0
  var note = ""
  match (x86_o0_build_sigs(fns_s), ts_o) {
    (Result.Err(_), none) ⇒ { rej = fns_s.length }
    (Result.Err(e), some(_)) ⇒ return Result.Err("REFUTED x86_o0_tr_vs_shipped tr_build_sigs accepts what x86_o0_build_sigs rejects (" ++ e ++ ")" ++ ks)
    (Result.Ok(_), none) ⇒ return Result.Err("REFUTED x86_o0_tr_vs_shipped x86_o0_build_sigs accepts what tr_build_sigs rejects" ++ ks)
    (Result.Ok(ss), some(ts)) ⇒ {
      if ss ≠ ts {
        return Result.Err("REFUTED x86_o0_tr_vs_shipped signature table mismatch" ++ ks)
      }
      for f in fns_s {
        let slk = tr_sig_lookup(ss, f.name)
        let tlk = tr_sig_lookup(ts, f.name)
        match slk {
          none ⇒ return Result.Err("REFUTED x86_o0_tr_vs_shipped missing signature for " ++ f.name ++ ks)
          some(_) ⇒ {}
        }
        if slk ≠ tlk {
          return Result.Err("REFUTED x86_o0_tr_vs_shipped signature mismatch for " ++ f.name ++ ks)
        }
      }
      for fi in 0..fns_s.length {
        let fs = fns_s[fi]
        let tf = tfns[fi]
        match (x86_o0_translate_fn(fs, ss), x86_o0_tr_translate(tf, ts)) {
          (Result.Err(_), none) ⇒ { rej = rej + 1 }
          (Result.Err(e), some(_)) ⇒ return Result.Err("REFUTED x86_o0_tr_vs_shipped x86_o0_tr_translate accepts " ++ fs.name ++ " which x86_o0_translate_fn rejects (" ++ e ++ ")" ++ ks)
          (Result.Ok(_), none) ⇒ {
            gap = gap + 1
            if note == "" { note = fs.name ++ (if tr_blocks_core(tf.blocks) == 1 then " (core TrFn)" else " (Phase-7a extended TrFn)") }
          }
          (Result.Ok(a), some(b0)) ⇒ {
            let b = if inj == "out" ∧ k == 0 then { b0 with frame_bytes := b0.frame_bytes + 16 } else b0
            if a ≠ b {
              return Result.Err("REFUTED x86_o0_tr_vs_shipped X86O0Fn mismatch for " ++ fs.name ++ " (frame " ++ ir_nat_to_string(a.frame_bytes) ++ " vs " ++ ir_nat_to_string(b.frame_bytes) ++ ", blocks " ++ ir_nat_to_string(a.blocks.length) ++ " vs " ++ ir_nat_to_string(b.blocks.length) ++ ")" ++ ks)
            }
            acc = acc + 1
          }
        }
      }
    }
  }
  let g_s = x86_o0_in_proved_subset(m)
  let g_t0 = tr_check_subset(m.prog.globals.length, m.prog.externs.length, m.prog.arch_defs.length, tfns) == 1
  let g_t = if inj == "gate" ∧ k == 0 then ¬g_t0 else g_t0
  if g_t ∧ ¬g_s {
    return Result.Err("REFUTED x86_o0_tr_vs_shipped tr_check_subset accepts a module x86_o0_in_proved_subset rejects" ++ ks)
  }
  if inj == "gate" ∧ k == 0 ∧ g_s ≠ g_t {
    return Result.Err("REFUTED x86_o0_tr_vs_shipped subset gate disagreement" ++ ks)
  }
  let g_core = g_t ∧ gap == 0
  Result.Ok(BrTrStat { fn_acc := acc, fn_rej := rej, fn_gap := gap, gate_acc := g_s ∧ g_core, gate_gap := g_s ∧ ¬g_core, gap_note := note })
}

; Translator agreement: verbatim proof translator vs shipped translator on
; generated proved-subset modules, full-ISA modules, and 22 negative mutation kinds.
; inject kinds: out (X86O0Fn equality), rej (rejection agreement), sig (signature
; tables), gate (subset gate).
def br_run_tr_vs_shipped(ev_dir : String, samples : Nat, inject_bug : Bool, inj_kind : String, emit_ev : Bool, strict : Bool) → Result[String, String] / { Fs } {
  let base_seed : Nat = 0x52454616
  var fn_acc : Nat = 0
  var fn_rej : Nat = 0
  var fn_gap : Nat = 0
  var gate_acc : Nat = 0
  var gate_gap : Nat = 0
  var neg_ok : Nat = 0
  var gap_note = ""
  var probe_acc : Nat = 0
  var mut_seen : List[Nat] = []
  for i in 0..br_tr_nmut() { mut_seen = mut_seen ++ [0] }
  var first_neg = true
  var first_cmp = true
  for k in 0..samples {
    let draw = ev_splitmix64(base_seed, k)
    let cls = k mod 5
    let sub = k / 5
    let empty_prog = CoreProgram { globals := [], externs := [], arch_defs := [], fns := [] }
    var fns_s : List[FnDecl] = []
    var fns_t : List[FnDecl] = []
    var m = make_ir_module(empty_prog)
    if cls == 0 {
      fns_s = [ref_gen_o0_i64_fn(draw, sub mod 5, "@o0_f")]
      fns_t = fns_s
      m = make_ir_module({ empty_prog with fns := fns_s })
    } else if cls == 1 {
      m = ref_gen_o0_prog(draw, sub mod 6)
      fns_s = m.prog.fns
      fns_t = fns_s
    } else if cls == 2 {
      m = ref_gen_core_prog(draw, sub mod 17)
      fns_s = m.prog.fns
      fns_t = fns_s
    } else if cls == 4 {
      fns_s = [br_tr_probe(ref_gen_o0_i64_fn(draw, sub mod 5, "@o0_f"), sub mod br_tr_nprobe())]
      fns_t = fns_s
      m = make_ir_module({ empty_prog with fns := fns_s })
      if x86_o0_in_proved_subset(m) { probe_acc = probe_acc + 1 }
    } else {
      let base = ref_gen_o0_i64_fn(draw, sub mod 5, "@o0_f")
      let mk = sub mod br_tr_nmut()
      fns_s = br_tr_mutate(base, mk)
      fns_t = fns_s
      m = make_ir_module({ empty_prog with fns := fns_s })
      match x86_o0_check_proved_subset(m) {
        Result.Ok(_) ⇒ return Result.Err("x86_o0_tr_vs_shipped harness error: mutation kind " ++ ir_nat_to_string(mk) ++ " was accepted by the shipped gate (k=" ++ ir_nat_to_string(k) ++ ")")
        Result.Err(_) ⇒ {}
      }
      if inject_bug ∧ inj_kind == "rej" ∧ first_neg {
        fns_t = [base]
        first_neg = false
      }
      mut_seen = mdl_list_set_nat(mut_seen, mk, mut_seen[mk] + 1)
      neg_ok = neg_ok + 1
    }
    let ik = if inject_bug ∧ first_cmp ∧ inj_kind ≠ "rej" then inj_kind else ""
    let kk = if ik ≠ "" then 0 else k + 1
    match br_tr_compare(fns_s, fns_t, m, ik, kk) {
      Result.Err(e) ⇒ return Result.Err(e)
      Result.Ok(st) ⇒ {
        if ik ≠ "" ∧ (ik ≠ "out" ∨ st.fn_acc > 0) ∧ (ik ≠ "sig" ∨ st.fn_acc + st.fn_gap > 0) {
          first_cmp = false
        }
        fn_acc = fn_acc + st.fn_acc
        fn_rej = fn_rej + st.fn_rej
        fn_gap = fn_gap + st.fn_gap
        if st.gate_acc { gate_acc = gate_acc + 1 }
        if st.gate_gap { gate_gap = gate_gap + 1 }
        if gap_note == "" ∧ st.gap_note ≠ "" { gap_note = st.gap_note ++ " at k=" ++ ir_nat_to_string(k) }
      }
    }
  }
  if inject_bug {
    return Result.Err("x86_o0_tr_vs_shipped harness error: --inject-kind " ++ inj_kind ++ " never triggered")
  }
  if fn_acc < samples / 4 ∨ fn_rej < samples / 8 ∨ gate_acc < samples / 8 {
    return Result.Err("x86_o0_tr_vs_shipped harness error: weak coverage (fn_acc=" ++ ir_nat_to_string(fn_acc) ++ " fn_rej=" ++ ir_nat_to_string(fn_rej) ++ " gate_acc=" ++ ir_nat_to_string(gate_acc) ++ ")")
  }
  for i in 0..br_tr_nmut() {
    if samples ≥ 5 * br_tr_nmut() ∧ mut_seen[i] == 0 {
      return Result.Err("x86_o0_tr_vs_shipped harness error: mutation kind " ++ ir_nat_to_string(i) ++ " never exercised")
    }
  }
  if strict ∧ (fn_gap > 0 ∨ gate_gap > 0) {
    return Result.Err("REFUTED x86_o0_tr_vs_shipped coverage gap: shipped accepts " ++ ir_nat_to_string(fn_gap) ++ " fns / " ++ ir_nat_to_string(gate_gap) ++ " modules the proved translator rejects (e.g. " ++ gap_note ++ ")")
  }
  if emit_ev {
    match br_write_ev(ev_dir, "x86_o0_tr_vs_shipped", "x86_o0_translate_fn == x86_o0_tr_translate on every input (strict zero coverage gap)", "br_tr_gen+22mut.v1", base_seed, samples) {
      Result.Err(e) ⇒ return Result.Err(e)
      Result.Ok(_) ⇒ {}
    }
  }
  Result.Ok("PASS x86_o0_tr_vs_shipped samples=" ++ ir_nat_to_string(samples) ++ " fns_identical=" ++ ir_nat_to_string(fn_acc) ++ " fns_both_rejected=" ++ ir_nat_to_string(fn_rej) ++ " mutations=" ++ ir_nat_to_string(br_tr_nmut()) ++ "x" ++ ir_nat_to_string(neg_ok) ++ " gates_agree=" ++ ir_nat_to_string(gate_acc) ++ " phase7a_probes_shipped_accepted=" ++ ir_nat_to_string(probe_acc) ++ " coverage_gap_fns=" ++ ir_nat_to_string(fn_gap) ++ " coverage_gap_modules=" ++ ir_nat_to_string(gate_gap) ++ (if gap_note ≠ "" then " gap_example=" ++ gap_note else ""))
}

def br_tr_orc_none(c : String, vs : List[Nat], mm : TrMem) → TrCallRes {
  let _ = (c, vs, mm)
  TrCallRes.CNone
}

; Iterate the verbatim one-step bodies (== tr_run_src / tr_run_tgt by definition).
def br_tr_run_src(fuel : Nat, out : TrTransOut, sigs : TrSigTbl, tf : TrFn, rbp : Nat) → Option[Nat] {
  let allocas = out.allocas
  let nssa = out.ssa.len
  let aa = fun (d : String) ⇒ match tr_alloca_lookup(allocas, nssa, d) {
    some(ps) ⇒ tr_sub64(rbp, x86_o0_slot_off(ps))
    none ⇒ 0
  }
  let rto = match tr_res_ty_opt(tf.results) {
    some(r) ⇒ r
    none ⇒ none
  }
  var cur = TrSrcOut.SOGoto(0, tr_src_bind_params(out.ssa, TrSEnv.SEEmpty, TrRegs.REmpty, tf.params, 0), TrMem.MEmpty)
  for _ in 0..fuel {
    match cur {
      TrSrcOut.SORet(vo, _) ⇒ return vo
      TrSrcOut.SOStuck ⇒ return none
      _ ⇒ { cur = tr_step_out_src(out.ssa, sigs, tf.blocks, rto, ref_eval_bin, ref_eval_cmp, aa, br_tr_orc_none, cur) }
    }
  }
  none
}

def br_tr_run_tgt(fuel : Nat, fn0 : X86O0Fn, rbp : Nat) → Option[Nat] {
  var cur = TrTgtOut.TOGoto(0, tr_tgt_bind_params(TrRegs.REmpty, TrRegs.REmpty, fn0.param_slots, 0), TrMem.MEmpty)
  for _ in 0..fuel {
    match cur {
      TrTgtOut.TORet(vo, _) ⇒ return vo
      TrTgtOut.TOStuck ⇒ return none
      _ ⇒ { cur = tr_step_out_tgt(fn0.blocks, ref_eval_bin, ref_eval_cmp, rbp, br_tr_orc_none, cur) }
    }
  }
  none
}

; Source semantics: the proof's tr_run_src (source side of tr_translate_fn_sim)
; vs unmodified lemmyi (LMC1), plus tr_run_src == tr_run_tgt on the translated
; X86O0Fn and translated X86O0Fn == shipped x86_o0_translate_fn output.
; inject kinds: lemmyi (tr_run_src vs lemmyi), tgt (tr_run_src vs tr_run_tgt).
def br_run_tr_src_vs_lemmyi(phase : String, ev_dir : String, tmp_dir : String, samples : Nat, inject_bug : Bool, inj_kind : String, emit_ev : Bool, mut jobs : List[String]) → Result[String, String] / { Fs } {
  let base_seed : Nat = 0x52454617
  let meta_p = tmp_dir ++ "/meta_tr_src.txt"
  let rbp : Nat = 2147454976
  if phase == "emit" {
    var progs : List[CoreProgram] = []
    var lines : List[String] = []
    for k in 0..samples {
      let draw = ev_splitmix64(base_seed, k)
      let kind = k mod 5
      let f = ref_gen_o0_i64_fn(draw, kind, "@o0_f")
      let tf = x86_o0_tr_fn(f)
      let ts = match tr_build_sigs([tf]) {
        some(s) ⇒ s
        none ⇒ return Result.Err("x86_o0_tr_src_vs_lemmyi: tr_build_sigs rejected k=" ++ ir_nat_to_string(k))
      }
      let out = match tr_translate_fn_ex(tf, ts) {
        some(o) ⇒ o
        none ⇒ return Result.Err("x86_o0_tr_src_vs_lemmyi: tr_translate_fn rejected generated fn k=" ++ ir_nat_to_string(k) ++ " kind=" ++ ir_nat_to_string(kind))
      }
      match x86_o0_build_sigs([f]) {
        Result.Err(e) ⇒ return Result.Err("x86_o0_tr_src_vs_lemmyi: shipped build_sigs rejected k=" ++ ir_nat_to_string(k) ++ ": " ++ e)
        Result.Ok(ss) ⇒ {
          match x86_o0_translate_fn(f, ss) {
            Result.Err(e) ⇒ return Result.Err("x86_o0_tr_src_vs_lemmyi: shipped translate rejected k=" ++ ir_nat_to_string(k) ++ ": " ++ e)
            Result.Ok(fs0) ⇒ {
              if fs0 ≠ out.fn0 {
                return Result.Err("REFUTED x86_o0_tr_src_vs_lemmyi shipped X86O0Fn != tr_translate_fn output at k=" ++ ir_nat_to_string(k))
              }
            }
          }
        }
      }
      let vs = match br_tr_run_src(5000, out, ts, tf, rbp) {
        some(v) ⇒ mdl_u64(v)
        none ⇒ return Result.Err("x86_o0_tr_src_vs_lemmyi: tr_run_src stuck/void at k=" ++ ir_nat_to_string(k) ++ " kind=" ++ ir_nat_to_string(kind))
      }
      let vt0 = match br_tr_run_tgt(5000, out.fn0, rbp) {
        some(v) ⇒ mdl_u64(v)
        none ⇒ return Result.Err("x86_o0_tr_src_vs_lemmyi: tr_run_tgt stuck/void at k=" ++ ir_nat_to_string(k))
      }
      let vt = if inject_bug ∧ inj_kind == "tgt" ∧ k == 0 then mdl_u64(vt0 + 1) else vt0
      if vs ≠ vt {
        return Result.Err("REFUTED x86_o0_tr_src_vs_lemmyi tr_run_src=" ++ ir_nat_to_string(vs) ++ " != tr_run_tgt=" ++ ir_nat_to_string(vt) ++ " at k=" ++ ir_nat_to_string(k))
      }
      let rv = if inject_bug ∧ inj_kind == "lemmyi" ∧ k == 0 then mdl_u64(ir_bit_xor(64, vs, 1)) else vs
      lines = lines ++ ["OK E" ++ ir_nat_to_string(rv mod 256) ++ " 1 1:" ++ ref_bytes_to_hex(br_u64_to_le_bytes(rv))]
      progs = progs ++ [ref_wrap_i64_fn_for_lemmyi(f, [])]
    }
    match br_emit_lemmyi(tmp_dir, "tr_src", progs, 50000, mut jobs) {
      Result.Err(e) ⇒ return Result.Err(e)
      Result.Ok(_) ⇒ {}
    }
    if ¬Fs.writeFileText(meta_p, br_join_lines(lines)) {
      return Result.Err("failed to write " ++ meta_p)
    }
    return Result.Ok("EMIT x86_o0_tr_src_vs_lemmyi samples=" ++ ir_nat_to_string(samples))
  }
  let mtxt = match Fs.readFileText(meta_p) {
    none ⇒ return Result.Err("missing meta")
    some(t) ⇒ t
  }
  let wants = ref_split_lines(mtxt)
  let gots = match br_read_lemmyi(tmp_dir, "tr_src", samples) {
    Result.Err(e) ⇒ return Result.Err(e)
    Result.Ok(g) ⇒ g
  }
  for k in 0..samples {
    if gots[k] ≠ wants[k] {
      return Result.Err("REFUTED x86_o0_tr_src_vs_lemmyi at k=" ++ ir_nat_to_string(k) ++ " tr_run_src=[" ++ wants[k] ++ "] lemmyi=[" ++ gots[k] ++ "]")
    }
  }
  if emit_ev ∧ ¬inject_bug {
    match br_write_ev(ev_dir, "x86_o0_tr_src_vs_lemmyi", "tr_run_src == tr_run_tgt == lemmyi on tr_translate_fn-accepted call-free fns", "ref_gen_o0_i64_fn.5.tr.v1", base_seed, samples) {
      Result.Err(e) ⇒ return Result.Err(e)
      Result.Ok(_) ⇒ {}
    }
  }
  Result.Ok("PASS x86_o0_tr_src_vs_lemmyi samples=" ++ ir_nat_to_string(samples) ++ " (tr_run_src == tr_run_tgt == lemmyi, shipped X86O0Fn == tr output)")
}

shell @main(args : List[String]) → Int / { Alloc, Fs } {
  var phase = "emit"
  var pass = ""
  var ev_dir = "build/evidence/passes"
  var tmp_dir = "/tmp"
  var samples : Nat = 2048
  var inject_bug = false
  var inj_kind = "out"
  var strict = false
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
      } else if a == "--inject-kind" ∧ i + 1 < args.length {
        inj_kind = args[i + 1]
        i = i + 2
      } else if a == "--strict" {
        strict = true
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
    else if pass == "x86_o0_tr_vs_shipped" then
      (if phase == "emit" then br_run_tr_vs_shipped(ev_dir, samples, inject_bug, inj_kind, emit_ev, strict) else Result.Ok(""))
    else if pass == "x86_o0_tr_src_vs_lemmyi" then
      br_run_tr_src_vs_lemmyi(phase, ev_dir, tmp_dir, samples, inject_bug, inj_kind, emit_ev, mut jobs)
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

echo "[3/7] Running differential refinement (17 passes/backends + 6 -O0 bridge harnesses)..."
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

# Run the 6 -O0 semantic-bridge harnesses in parallel (enc, ref_x86, tr_vs_shipped finish in emit phase)
bridge_samples() {
  case "$1" in
    x86_o0_enc_vs_mdl) echo "$SAMPLES_ENC" ;;
    x86_o0_ref_x86_vs_mdl) echo "$SAMPLES_STEP" ;;
    x86_o0_ref_core_vs_lemmyi) echo "$SAMPLES_CORE" ;;
    x86_o0_translate_vs_lemmyi) echo "$SAMPLES_TR" ;;
    x86_o0_tr_vs_shipped) echo "$SAMPLES_TRV" ;;
    x86_o0_tr_src_vs_lemmyi) echo "$SAMPLES_TRS" ;;
  esac
}

for bp in $BRIDGE_PASSES; do
  pdir="$MAIN_TMP/p_${bp}"
  mkdir -p "$pdir"
  extra=""
  if [ "$bp" = "x86_o0_tr_vs_shipped" ]; then extra="$TR_STRICT_FLAG"; fi
  ./build/run_o0_bridge --phase emit --pass "$bp" $extra \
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
  if bridge_emit_only "$bp"; then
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
tr_gap="$(sed -n 's/.*coverage_gap_fns=\([0-9][0-9]*\).*/\1/p' "$MAIN_TMP/p_x86_o0_tr_vs_shipped/emit.log" | tail -n 1)"
tr_mod_gap="$(sed -n 's/.*coverage_gap_modules=\([0-9][0-9]*\).*/\1/p' "$MAIN_TMP/p_x86_o0_tr_vs_shipped/emit.log" | tail -n 1)"
[ -n "$tr_gap" ] && [ -n "$tr_mod_gap" ] || fail "x86_o0_tr_vs_shipped did not report coverage_gap_fns / coverage_gap_modules"
if [ "$tr_gap" -gt 0 ] || [ "$tr_mod_gap" -gt 0 ]; then
  if [ "${REF_TR_STRICT:-1}" = "1" ]; then
    fail "x86_o0_tr_vs_shipped reported non-zero coverage gap (fns=$tr_gap modules=$tr_mod_gap)"
  fi
  echo "  WARNING: shipped x86_o0_translate_fn accepted $tr_gap fns / $tr_mod_gap modules that x86_o0_tr_translate rejects (REF_TR_STRICT=0)"
fi
echo "  PASS: all 17 passes + 6 -O0 bridge harnesses matched ($nbatches lemmyi batches)"

echo "[4/7] Verifying all 23 LMEV v1 kind=2 records and lemmyc2 --check-demands..."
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
echo "  PASS: $ev_count/23 LMEV v1 kind=2 records (96B each) accepted by $(basename "$LEMMYK") and rejected by --proved-only"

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

echo "[5/7] Running output-level mutation self-test (--inject-bug) across all 27 oracle checks..."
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
# Bridge oracle checks as <pass>:<inject-kind> ("-" = the pass's single default injection).
# Emit-phase checks refute during emit; the others refute after the lemmyi batch.
BRIDGE_MUT_EMIT="x86_o0_enc_vs_mdl:- x86_o0_ref_x86_vs_mdl:- x86_o0_tr_vs_shipped:out x86_o0_tr_vs_shipped:rej x86_o0_tr_vs_shipped:sig x86_o0_tr_vs_shipped:gate x86_o0_tr_src_vs_lemmyi:tgt"
BRIDGE_MUT_CHECK="x86_o0_ref_core_vs_lemmyi:- x86_o0_translate_vs_lemmyi:- x86_o0_tr_src_vs_lemmyi:lemmyi"
bridge_mut_args() {
  if [ "${1#*:}" = "-" ]; then echo "--inject-bug"; else echo "--inject-bug --inject-kind ${1#*:}"; fi
}
for bk in $BRIDGE_MUT_CHECK; do
  bp="${bk%%:*}"
  mdir="$MUT_TMP/b_$(printf '%s' "$bk" | tr ':' '_')"
  mkdir -p "$mdir"
  ./build/run_o0_bridge --phase emit --pass "$bp" $(bridge_mut_args "$bk") --no-emit-ev \
    --ev-dir "$mdir" --tmp-dir "$mdir" --samples 8 >"$mdir/emit.log" 2>&1 \
    || fail "mutation emit failed for $bk"
done
cat "$MUT_TMP"/p_*/batch_list.txt "$MUT_TMP"/b_*/batch_list.txt > "$MUT_TMP/all_batches.txt"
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
for bk in $BRIDGE_MUT_EMIT $BRIDGE_MUT_CHECK; do
  bp="${bk%%:*}"
  mdir="$MUT_TMP/b_$(printf '%s' "$bk" | tr ':' '_')"
  mkdir -p "$mdir"
  bphase="check"
  case " $BRIDGE_MUT_EMIT " in *" $bk "*) bphase="emit" ;; esac
  set +e
  mout="$(./build/run_o0_bridge --phase "$bphase" --pass "$bp" $(bridge_mut_args "$bk") --no-emit-ev \
    --ev-dir "$mdir" --tmp-dir "$mdir" --samples 8 2>&1)"
  mrc=$?
  set -e
  if [ "$mrc" -eq 0 ] || ! printf '%s\n' "$mout" | grep -q 'REFUTED'; then
    fail "mutation self-test FAILED for $bk (rc=$mrc): $mout"
  fi
  mut_ok=$((mut_ok + 1))
done
[ "$mut_ok" -eq 27 ] || fail "expected 27 refuted oracle checks, got $mut_ok"
echo "  PASS: $mut_ok/27 pass/bridge oracle checks refuted output-level injected bugs"

echo "[6/7] Validating real-CPU MdlRecordings (§7.4(1), 64 fixtures)..."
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
    "# Kinds: 0..17 = O1, 100..105 = O0 proved-subset (backend_x86_64_o0), 200..206 = O0 targeted full-ISA, 207..224 = O0 full-ISA.",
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

echo "[7/7] Full-pipeline differential checks (check -> lower_core -> opt_O2 --facts=proved vs lemmy0-tables --rc11 & host x86_64)..."
O2_TMP="$TMPDIR/o2_proved"
mkdir -p "$O2_TMP" build/ref_o2_s
cat > "$ROOT/build/run_o2_proved_diff.lemmy" <<EOF
; Full-pipeline check -> prover -> lower_core -> opt_O2 --facts=proved differential harness.
include "$ROOT/lemmyc/fuzz/target_refinement.lemmy"

def o2d_parse_nat(s : String) → Nat {
  let bs = String.toBytes(s)
  var acc : Nat = 0
  for b in bs {
    if b ≥ 48 ∧ b ≤ 57 { acc = acc * 10 + (b - 48) }
  }
  acc
}

def o2d_fn_by_name(prog : CoreProgram, nm : String) → Option[FnDecl] {
  for f in prog.fns {
    if f.name == nm { return some(f) }
  }
  none
}

def o2d_blk_by_label(f : FnDecl, lbl : String) → Option[Block] {
  for b in f.blocks {
    if b.label == lbl { return some(b) }
  }
  none
}

shell @main(args : List[String]) → Int / { Alloc, Fs } {
  let out_dir = if args.length ≥ 2 then args[1] else "/tmp"
  let samples = if args.length ≥ 3 then o2d_parse_nat(args[2]) else 25

  ; 1. Runtime pass registry parity check (models.lemmy vs opt.lemmy)
  if ¬ref_pass_registries_match() {
    Fs.eprint("FAIL: ref_pass_registries_match() returned false\n")
    return 1
  }
  for p in opt_pass_catalog() {
    if mdl_pass_is_grounded(p.name) ≠ opt_pass_is_grounded(p.name) {
      Fs.eprint("FAIL: groundedness mismatch for pass " ++ p.name ++ "\n")
      return 1
    }
  }

  let strict_deny = CliDenyFlags {
    deny_unimplemented := true,
    deny_sorry         := true,
    deny_checked       := true,
    deny_trap          := true,
    deny_fuzzed        := true
  }
  let opts_o0 = { default_build_opts(Target.X86_64) with opt := OptLevel.O0, trust := TrustMode.Mebro, facts := FactsMode.Proved }
  let opts_o2 = { default_build_opts(Target.X86_64) with opt := OptLevel.O2, trust := TrustMode.Mebro, facts := FactsMode.Proved }

  var manifest = ""
  let base_seed : Nat = 0x52454630
  for i in 0 .. samples {
    let draw = ev_splitmix64(base_seed, i)
    let kind = i mod 5
    let (src, exp_rc, tag) = ref_gen_full_o2_proved_prog(draw, kind)
    let pfx = out_dir ++ "/case_" ++ ir_nat_to_string(i)
    if ¬Fs.writeFileText(pfx ++ ".lemmy", src) {
      Fs.eprint("FAIL: could not write " ++ pfx ++ ".lemmy\n")
      return 1
    }
    let af = match parse_file("o2_diff.lemmy", src) {
      Result.Err(ds) ⇒ {
        Fs.eprint("FAIL parse case " ++ ir_nat_to_string(i) ++ ": " ++ cli_format_diags(ds) ++ "\n")
        return 1
      }
      Result.Ok(f)   ⇒ f
    }
    let efs = match frm_expand_files([af]) {
      Result.Err(ds)     ⇒ {
        Fs.eprint("FAIL forms case " ++ ir_nat_to_string(i) ++ ": " ++ cli_format_diags(ds) ++ "\n")
        return 1
      }
      Result.Ok((fs, _)) ⇒ fs
    }
    let cp = match chk_program_for_target(efs, 64, false) {
      Result.Err(ds) ⇒ {
        Fs.eprint("FAIL check case " ++ ir_nat_to_string(i) ++ ": " ++ cli_format_diags(ds) ++ "\n")
        return 1
      }
      Result.Ok(c)   ⇒ c
    }
    let rep = match prv_verify_program(cp, strict_deny) {
      Result.Err(ds) ⇒ {
        Fs.eprint("FAIL prove case " ++ ir_nat_to_string(i) ++ ": " ++ cli_format_diags(ds) ++ "\n")
        return 1
      }
      Result.Ok(r)   ⇒ r
    }
    let lowered = match low_program_to_core_opts(cp, rep.obl_states, opts_o0, compile_module, false) {
      Result.Err(ds) ⇒ {
        Fs.eprint("FAIL lower case " ++ ir_nat_to_string(i) ++ ": " ++ cli_format_diags(ds) ++ "\n")
        return 1
      }
      Result.Ok(lr)  ⇒ lr
    }
    let pm = lowered.module.proofs
    let opt_res = match optimize_module(lowered.module, opts_o2) {
      OptOutcome.Err(e) ⇒ {
        Fs.eprint("FAIL opt_O2 case " ++ ir_nat_to_string(i) ++ ": " ++ e ++ "\n")
        return 1
      }
      OptOutcome.Ok(r)  ⇒ r
    }

    ; Structural soundness + non-vacuity checks on remapped ProofMeta and O2 IR
    if kind == 0 {
      var has_ro_at_1 = false
      for ro in pm.readonly {
        if ro.fn_name == "@test_ro" ∧ ro.call_block == "body" {
          if ro.call_idx == 1 { has_ro_at_1 = true }
          if ro.call_idx == 4 {
            Fs.eprint("FAIL case " ++ ir_nat_to_string(i) ++ ": unremapped ReadOnlyFact collided at call_idx=4\n")
            return 1
          }
        }
      }
      if ¬has_ro_at_1 {
        Fs.eprint("FAIL case " ++ ir_nat_to_string(i) ++ ": missing remapped ReadOnlyFact at body idx=1\n")
        return 1
      }
      match o2d_fn_by_name(opt_res.module.prog, "@test_ro") {
        some(tf) ⇒ match o2d_blk_by_label(tf, "body") {
          some(tb) ⇒ {
            var n_loads : Nat = 0
            var has_b_load = false
            for ins in tb.instrs {
              match ins {
                Instr.Load(d, _, _, _) ⇒ {
                  n_loads = n_loads + 1
                  if d == "%b" { has_b_load = true }
                }
                _ ⇒ { }
              }
            }
            if ¬has_b_load ∨ n_loads ≠ 2 {
              Fs.eprint("FAIL case " ++ ir_nat_to_string(i) ++ ": expected 2 loads (%a and %b, with %a2 eliminated) in @test_ro.body, got " ++ ir_nat_to_string(n_loads) ++ "\n")
              return 1
            }
          }
          none ⇒ {
            Fs.eprint("FAIL: missing @test_ro.body\n")
            return 1
          }
        }
        none ⇒ {
          Fs.eprint("FAIL: missing @test_ro\n")
          return 1
        }
      }
    } else if kind == 1 {
      var has_ex_at_0 = false
      for ef in pm.exacts {
        if ef.fn_name == "@test_exact" ∧ ef.block_label == "entry" {
          if ef.instr_idx == 0 { has_ex_at_0 = true }
          if ef.instr_idx == 3 {
            Fs.eprint("FAIL case " ++ ir_nat_to_string(i) ++ ": unremapped ExactFact collided at instr_idx=3\n")
            return 1
          }
        }
      }
      if ¬has_ex_at_0 {
        Fs.eprint("FAIL case " ++ ir_nat_to_string(i) ++ ": missing remapped ExactFact at entry idx=0\n")
        return 1
      }
      match o2d_fn_by_name(opt_res.module.prog, "@test_exact") {
        some(tf) ⇒ match o2d_blk_by_label(tf, "entry") {
          some(tb) ⇒ {
            var q1_exact = false
            var q2_plain = false
            for ins in tb.instrs {
              match ins {
                Instr.IntBin("%q1", IntBinOp.UDivExact, _, _, _) ⇒ { q1_exact = true }
                Instr.IntBin("%q2", IntBinOp.UDiv, _, _, _)      ⇒ { q2_plain = true }
                Instr.IntBin("%q2", IntBinOp.UDivExact, _, _, _) ⇒ {
                  Fs.eprint("FAIL case " ++ ir_nat_to_string(i) ++ ": non-exact %q2 erroneously upgraded to UDivExact\n")
                  return 1
                }
                _ ⇒ { }
              }
            }
            if ¬q1_exact ∨ ¬q2_plain {
              Fs.eprint("FAIL case " ++ ir_nat_to_string(i) ++ ": unexpected udiv states in @test_exact.entry\n")
              return 1
            }
          }
          none ⇒ {
            Fs.eprint("FAIL: missing @test_exact.entry\n")
            return 1
          }
        }
        none ⇒ {
          Fs.eprint("FAIL: missing @test_exact\n")
          return 1
        }
      }
    } else if kind == 2 ∨ kind == 3 {
      for rf in pm.ranges {
        if rf.fn_name == "@test_entry_range" ∧ rf.ssa_name == "%x" {
          Fs.eprint("FAIL case " ++ ir_nat_to_string(i) ++ ": post-call assert/have erroneously hoisted RangeFact on %x\n")
          return 1
        }
      }
    } else {
      var has_a_range = false
      for rf in pm.ranges {
        if rf.fn_name == "@test_mixed" ∧ rf.ssa_name == "%a" { has_a_range = true }
        if rf.fn_name == "@test_mixed" ∧ rf.ssa_name == "%x" {
          Fs.eprint("FAIL case " ++ ir_nat_to_string(i) ++ ": post-call assert in @test_mixed erroneously hoisted RangeFact on %x\n")
          return 1
        }
      }
      if ¬has_a_range {
        Fs.eprint("FAIL case " ++ ir_nat_to_string(i) ++ ": pure-prefix assert in @test_mixed did not record RangeFact on %a\n")
        return 1
      }
    }

    let o0_base = if kind == 0 then {
      let v1 = 10 + (ev_splitmix64(draw, 0) mod 80)
      let main_ro = ref_main_fn([Block {
        label := "entry", params := [], cold := false,
        instrs := [
          Instr.Alloca("%p", CoreType.I64, 8),
          Instr.Store(CoreType.I64, ref_lit(64, CoreType.I64, v1), Operand.Local("%p"), 8),
          Instr.Call(["%r"], "@test_ro", [Operand.Local("%p")])
        ],
        term := Term.Ret([Operand.Local("%r")])
      }])
      { lowered.module.prog with fns := lowered.module.prog.fns ++ [main_ro] }
    } else lowered.module.prog
    let o2_base = if kind == 0 then {
      let v1 = 10 + (ev_splitmix64(draw, 0) mod 80)
      let main_ro = ref_main_fn([Block {
        label := "entry", params := [], cold := false,
        instrs := [
          Instr.Alloca("%p", CoreType.I64, 8),
          Instr.Store(CoreType.I64, ref_lit(64, CoreType.I64, v1), Operand.Local("%p"), 8),
          Instr.Call(["%r"], "@test_ro", [Operand.Local("%p")])
        ],
        term := Term.Ret([Operand.Local("%r")])
      }])
      { opt_res.module.prog with fns := opt_res.module.prog.fns ++ [main_ro] }
    } else opt_res.module.prog
    if kind == 0 {
      let opts_sa = { opts_o2 with standalone_exec := true }
      let mod_with_main = { lowered.module with prog := o0_base }
      match compile_module(mod_with_main, opts_sa) {
        CompileResult.Err(e) ⇒ {
          Fs.eprint("FAIL compile kind=0 case " ++ ir_nat_to_string(i) ++ ": " ++ e ++ "\n")
          return 1
        }
        CompileResult.Ok(bs, _) ⇒ {
          if ¬Fs.writeFile(pfx ++ ".o", bs) {
            Fs.eprint("FAIL: could not write " ++ pfx ++ ".o\n")
            return 1
          }
        }
      }
    }
    let o0_clean = ref_tree_shake_prog(ref_strip_hl_init_for_small_int(o0_base))
    let o2_clean = ref_tree_shake_prog(ref_strip_hl_init_for_small_int(o2_base))
    if ¬Fs.writeFileText(pfx ++ "_o0.core", low_emit_core_text(64, o0_clean)) {
      Fs.eprint("FAIL: could not write " ++ pfx ++ "_o0.core\n")
      return 1
    }
    if ¬Fs.writeFileText(pfx ++ "_o2.core", low_emit_core_text(64, o2_clean)) {
      Fs.eprint("FAIL: could not write " ++ pfx ++ "_o2.core\n")
      return 1
    }
    manifest = manifest ++ ir_nat_to_string(i) ++ " " ++ tag ++ " " ++ ir_nat_to_string(exp_rc) ++ "\n"
  }
  if ¬Fs.writeFileText(out_dir ++ "/manifest.txt", manifest) {
    Fs.eprint("FAIL: could not write manifest\n")
    return 1
  }
  Fs.print("PASS o2_proved_diff_gen cases=" ++ ir_nat_to_string(samples) ++ " pass_registry_parity=ok\n")
  0
}
EOF
./build/lemmy2 build/run_o2_proved_diff.lemmy -o build/run_o2_proved_diff.core
./build/lemmy0-fast build/run_o2_proved_diff.core -d build/ref_o2_s --shards=64 --build build/run_o2_proved_diff \
  --cc "$CC" --cflags "$REF_CFLAGS" --ldflags "$LD_FAST" --core-hdr build/lemmyi_min.h --extra-objs "$RT_OBJS" >/dev/null

o2d_out="$(./build/run_o2_proved_diff "$O2_TMP" 25 2>&1)" \
  || fail "run_o2_proved_diff failed:\n$o2d_out"
echo "  $o2d_out"

LEMMY0_TABLES="$ROOT/build/lemmy0-tables"
if [ ! -x "$LEMMY0_TABLES" ]; then
  make -j"$NJOBS" build/lemmy0-tables >/dev/null || fail "failed to build build/lemmy0-tables"
fi

o2_checked=0
while IFS=' ' read -r cid ctag cexp; do
  [ -n "$cid" ] || continue
  cpfx="$O2_TMP/case_${cid}"
  set +e
  "$LEMMY0_TABLES" --rc11 "${cpfx}_o0.core" >/dev/null 2>&1
  rc_o0=$?
  "$LEMMY0_TABLES" --rc11 "${cpfx}_o2.core" >/dev/null 2>&1
  rc_o2=$?
  set -e
  [ "$rc_o0" -eq "$cexp" ] || fail "full-pipeline O0 lemmy0-tables --rc11 mismatch on case $cid ($ctag): got=$rc_o0 want=$cexp"
  [ "$rc_o2" -eq "$cexp" ] || fail "full-pipeline O2 --facts=proved lemmy0-tables --rc11 mismatch on case $cid ($ctag): got=$rc_o2 want=$cexp"
  if [ "$ARCH" = "x86_64" ]; then
    if [ "$ctag" != "readonly_remap" ]; then
      "$LEMMYC" --target=x86_64 --opt=O2 --facts=proved --trust=mebro --standalone "${cpfx}.lemmy" -o "${cpfx}.o" >/dev/null 2>&1 \
        || fail "full-pipeline x86_64 O2 --facts=proved compile failed on case $cid ($ctag)"
    fi
    "$LD" -static -o "${cpfx}.bin" "${cpfx}.o" \
      || fail "full-pipeline x86_64 link failed on case $cid ($ctag)"
    set +e
    "${cpfx}.bin" >/dev/null 2>&1
    rc_nat=$?
    set -e
    [ "$rc_nat" -eq "$cexp" ] || fail "full-pipeline x86_64 O2 --facts=proved exit mismatch on case $cid ($ctag): got=$rc_nat want=$cexp"
  fi
  o2_checked=$((o2_checked + 1))
done < "$O2_TMP/manifest.txt"
[ "$o2_checked" -eq 25 ] || fail "expected 25 full-pipeline O2 --facts=proved cases, got $o2_checked"

# Exact diverging @guard5 reproducer on live x86_64 (-O2 --facts=proved):
# non-5 input must diverge cleanly (timeout rc=124), never fold 77 or crash SIGILL (132).
if [ "$ARCH" = "x86_64" ]; then
  for g_arg in 5 1; do
    cat > "$O2_TMP/guard5_${g_arg}.lemmy" <<EOF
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
  %rc = call @f(${g_arg})
  ret(%rc)
}
EOF
    "$LEMMYC" --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented "$O2_TMP/guard5_${g_arg}.lemmy" >/dev/null 2>&1 \
      || fail "guard5_${g_arg} check-demands failed"
    "$LEMMYC" --target=x86_64 --opt=O2 --facts=proved --trust=mebro --standalone "$O2_TMP/guard5_${g_arg}.lemmy" -o "$O2_TMP/guard5_${g_arg}.o" >/dev/null 2>&1 \
      || fail "guard5_${g_arg} O2 --facts=proved compile failed"
    "$LD" -static -o "$O2_TMP/guard5_${g_arg}.bin" "$O2_TMP/guard5_${g_arg}.o" \
      || fail "guard5_${g_arg} link failed"
    set +e
    timeout 0.5 "$O2_TMP/guard5_${g_arg}.bin" >/dev/null 2>&1
    g_rc=$?
    set -e
    if [ "$g_arg" -eq 5 ]; then
      [ "$g_rc" -eq 77 ] || fail "guard5(5) exited $g_rc, want 77"
    else
      [ "$g_rc" -eq 124 ] || fail "guard5(1) exited $g_rc, want timeout 124 (not folded 77 or SIGILL 132)"
    fi
  done
fi
echo "  PASS: $o2_checked/25 full-pipeline O2 --facts=proved cases matched 3-way (lemmy0-tables O0 == O2 == live x86_64) + diverging @guard5"
echo "ALL LEMMYC REFINEMENT CHECKS PASSED!"
