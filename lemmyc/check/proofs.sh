#!/bin/sh
# Formal-proof verification and negative-tamper regression suite for `lemmyc/proofs/`.
# Checks:
#   1. Bootstrap-Lemmy hygiene (zero user `form`s, zero `axiom`s, zero `sorry`s)
#   2. `lemmyc2 --check-demands --verify-evidence --deny=sorry,fuzzed,checked,trap,unimplemented`
#      on all `lemmyc/proofs/*.lemmy` (requiring `wp_adequacy.lemmy`, `opt_refinement.lemmy`,
#      `lower_pure_o0.lemmy`, `x86_o0_e2e_memsafe.lemmy`, `x86_o0_e2e_link_elf.lemmy`,
#      `x86_o0_e2e_tr_link.lemmy`, `x86_o0_core_to_tr.lemmy`, and `x86_o0_refinement.lemmy`),
#      asserting 0 weak/sorry/refuted obligations and `artifacts == proved == total > 0`
#   3. Standalone `lemmyk2 --proved-only` checks (valid `LMEV v1` kind=1 accepted with
#      `--stmt-hash` and `--content-hash`; tampered bytes, wrong hash, disallowed custom
#      `Axiom`, malformed input, and kind=2 fuzz records rejected; all persisted
#      `.lemmy/evidence/*` and `build/evidence/proofs/*.lmev` accepted; all
#      `build/evidence/passes/*.lmev` fuzz records rejected; plus real exported
#      `LMEV v1 kind=1` artifacts for every `lemmyc/proofs/*.lemmy` module + 1-byte
#      tamper rejection, auto-building `build/run_refinement` if absent or stale)
#   4. Negative tamper checks on copied `wp_adequacy.lemmy` (9 checks)
#   5. Negative tamper checks on copied `opt_refinement.lemmy` + `opt.lemmy` (4 checks)
#   6. Negative tamper checks on copied `x86_o0_refinement.lemmy` + `backend_x86_64_o0.lemmy`
#      (7 checks: encoder bytes, `ref_x86_step` transition, core op, theorem goals, `sorry`)
#   7. Negative tamper checks on copied `lower_pure_o0.lemmy` + `lower_core.lemmy`,
#      `x86_o0_e2e_memsafe.lemmy`, `x86_o0_e2e_link_elf.lemmy`,
#      `x86_o0_e2e_tr_link.lemmy`, `x86_o0_core_to_tr.lemmy` +
#      `backend_x86_64_o0.lemmy`, and `x86_o0_mdl_step.lemmy` + `models.lemmy`
#      (18 sequential checks)
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
cd "$ROOT"

LEMMYC="${LEMMYC_BIN:-$ROOT/build/lemmyc2}"
LEMMYK="${LEMMYK_BIN:-$ROOT/build/lemmyk2}"

case "$LEMMYC" in /*) ;; *) LEMMYC="$ROOT/$LEMMYC" ;; esac
case "$LEMMYK" in /*) ;; *) LEMMYK="$ROOT/$LEMMYK" ;; esac

[ -x "$LEMMYC" ] || { echo "FAIL: missing executable $LEMMYC" >&2; exit 1; }
[ -x "$LEMMYK" ] || { echo "FAIL: missing executable $LEMMYK" >&2; exit 1; }

DENY="--deny=sorry,fuzzed,checked,trap,unimplemented"
WP_FILE="$ROOT/lemmyc/proofs/wp_adequacy.lemmy"
OPT_FILE="$ROOT/lemmyc/proofs/opt_refinement.lemmy"
LP_FILE="$ROOT/lemmyc/proofs/lower_pure_o0.lemmy"
E2E_MEM_FILE="$ROOT/lemmyc/proofs/x86_o0_e2e_memsafe.lemmy"
E2E_ELF_FILE="$ROOT/lemmyc/proofs/x86_o0_e2e_link_elf.lemmy"
E2E_TR_LINK_FILE="$ROOT/lemmyc/proofs/x86_o0_e2e_tr_link.lemmy"
CT_FILE="$ROOT/lemmyc/proofs/x86_o0_core_to_tr.lemmy"
O0_FILE="$ROOT/lemmyc/proofs/x86_o0_refinement.lemmy"

[ -f "$WP_FILE" ]          || { echo "FAIL: missing proof module $WP_FILE" >&2; exit 1; }
[ -f "$OPT_FILE" ]         || { echo "FAIL: missing proof module $OPT_FILE" >&2; exit 1; }
[ -f "$LP_FILE" ]          || { echo "FAIL: missing proof module $LP_FILE" >&2; exit 1; }
[ -f "$E2E_MEM_FILE" ]     || { echo "FAIL: missing proof module $E2E_MEM_FILE" >&2; exit 1; }
[ -f "$E2E_ELF_FILE" ]     || { echo "FAIL: missing proof module $E2E_ELF_FILE" >&2; exit 1; }
[ -f "$E2E_TR_LINK_FILE" ] || { echo "FAIL: missing proof module $E2E_TR_LINK_FILE" >&2; exit 1; }
[ -f "$CT_FILE" ]          || { echo "FAIL: missing proof module $CT_FILE" >&2; exit 1; }
[ -f "$O0_FILE" ]          || { echo "FAIL: missing proof module $O0_FILE" >&2; exit 1; }

TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmyc-proofs-check.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT HUP INT TERM

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

echo "[1/7] Checking Bootstrap-Lemmy hygiene and zero sorry/axiom in lemmyc/proofs/..."

for f in "$ROOT"/lemmyc/proofs/*.lemmy; do
  [ -f "$f" ] || continue
  # Strip `;` line comments before scanning declarations/keywords
  stripped="$TMPDIR/$(basename "$f").stripped"
  sed 's/;.*$//' "$f" > "$stripped"
  if grep -En '^[[:space:]]*form[[:space:]]' "$stripped" >&2; then
    fail "$f contains a user-defined form declaration"
  fi
  if grep -En '^[[:space:]]*axiom[[:space:]]' "$stripped" >&2; then
    fail "$f contains an axiom declaration"
  fi
  if grep -En '\bsorry\b' "$stripped" >&2; then
    fail "$f contains sorry"
  fi
done
echo "  PASS: hygiene clean (0 forms, 0 axioms, 0 sorry)"

echo "[2/7] Verifying all proof modules with lemmyc2 --check-demands --verify-evidence..."

verify_proof_file() {
  file="$1"
  base="$(basename "$file")"
  set +e
  out="$("$LEMMYC" --check-demands --verify-evidence "$DENY" "$file" 2>&1)"
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    fail "$base failed (rc=$rc):\n$out"
  fi
  if printf '%s\n' "$out" | grep -qiE '\b(refuted|sorry=[1-9]|fuzzed=[1-9]|checked=[1-9])\b'; then
    fail "$base reported weak/refuted/sorry obligations:\n$out"
  fi
  printf '%s\n' "$out" | grep -q 'fuzzed=0 checked=0 sorry=0' \
    || fail "$base missing zero weak/sorry summary:\n$out"
  tot="$(printf '%s\n' "$out" | sed -n 's/.*total=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
  prv="$(printf '%s\n' "$out" | sed -n 's/.*proved=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
  art="$(printf '%s\n' "$out" | sed -n 's/.*artifacts=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
  ver="$(printf '%s\n' "$out" | sed -n 's/.*evidence verified: \([0-9][0-9]*\) artifacts ok.*/\1/p' | tail -n 1)"
  [ -n "$tot" ] && [ "$tot" -gt 0 ] || fail "$base reported total<=0:\n$out"
  [ "$prv" = "$tot" ] || fail "$base proved=$prv != total=$tot:\n$out"
  [ "$art" = "$tot" ] || fail "$base artifacts=$art != total=$tot:\n$out"
  [ "$ver" = "$tot" ] || fail "$base evidence verified=$ver != total=$tot:\n$out"
  echo "  PASS: $base ($prv/$tot proved, $art/$tot artifacts verified, 0 weak/sorry)"
}

verify_proof_file "$OPT_FILE"
verify_proof_file "$WP_FILE"
verify_proof_file "$LP_FILE"
verify_proof_file "$E2E_MEM_FILE"
verify_proof_file "$E2E_ELF_FILE"
verify_proof_file "$E2E_TR_LINK_FILE"
# Guard against vacuous wp_safe/wp_compose wrappers and assert key shipped-code bridge theorems.
for e2e_f in "$E2E_MEM_FILE" "$E2E_ELF_FILE" "$E2E_TR_LINK_FILE"; do
  if grep -v '^[[:space:]]*;' "$e2e_f" | grep -Eq '\b(wp_safe|wp_compose)\b'; then
    fail "$e2e_f contains forbidden vacuous wp_safe/wp_compose symbol in code"
  fi
done
for pair in \
  "$E2E_MEM_FILE:e2e_shipped_verifier_implies_mem_safe_fuel" \
  "$E2E_ELF_FILE:le_e2e_shipped_elf_o0_start_fuel" \
  "$E2E_ELF_FILE:wit_e2e_shipped_elf64_2fn_exit42" \
  "$E2E_TR_LINK_FILE:tl_src_prog_refines_x86_core" \
  "$ROOT/lemmyc/proofs/x86_o0_mdl_step.lemmy:sem_ref_step_matches_mdl_step" \
  "$ROOT/lemmyc/proofs/x86_o0_mdl_step.lemmy:sem_w_mdl_fn42_exits_42" \
  "$ROOT/lemmyc/proofs/x86_o0_lemmyi_ops.lemmy:lo_bin_o0_all_eq" \
  "$ROOT/lemmyc/proofs/x86_o0_lemmyi_ops.lemmy:lo_ashr64_eq"
do
  pf="${pair%%:*}"
  thm="${pair#*:}"
  grep -Eq "^theorem[[:space:]]+${thm}([[:space:]:(]|$)" "$pf" \
    || fail "$pf missing required theorem $thm"
done
for req_thm in \
  ct_lp_fieldptr_off_universal \
  ct_lp_elemptr_stride_universal \
  ct_core_to_tr_exec_fn \
  ct_pipeline_low_opt_tr_full \
  ct_verify_ir_mod_mem_safe_to_parts \
  ct_verify_ir_mod_mem_safe_extracts \
  ct_w1_low_opt_mem_safe \
  ct_w2_low_opt_mem_safe \
  ct_w4_low_opt_mem_safe \
  ct_neg_shape_rejections \
  ct_neg_memsafe_null_load \
  ct_neg_memsafe_uaf_ret
do
  grep -Eq "^theorem[[:space:]]+${req_thm}([[:space:]:(]|$)" "$CT_FILE" \
    || fail "$CT_FILE missing required theorem $req_thm"
done
verify_proof_file "$CT_FILE"
# Verify any additional lemmyc/proofs/*.lemmy modules (e.g. wp_*, x86_o0_*) before the heaviest file.
for f in "$ROOT"/lemmyc/proofs/*.lemmy; do
  [ -f "$f" ] || continue
  case "$(basename "$f")" in
    opt_refinement.lemmy|wp_adequacy.lemmy|lower_pure_o0.lemmy|x86_o0_e2e_memsafe.lemmy|x86_o0_e2e_link_elf.lemmy|x86_o0_e2e_tr_link.lemmy|x86_o0_core_to_tr.lemmy|x86_o0_refinement.lemmy) continue ;;
    *) verify_proof_file "$f" ;;
  esac
done
verify_proof_file "$O0_FILE"

echo "[3/7] Running standalone lemmyk2 --proved-only checks..."

python3 - "$LEMMYK" "$TMPDIR" <<'PY'
import hashlib, os, struct, subprocess, sys

lemmyk, tmp = sys.argv[1], sys.argv[2]

def u8(x): return struct.pack("<B", x)
def u32(x): return struct.pack("<I", x)
def u64(x): return struct.pack("<Q", x)
def bstr(s):
    b = s.encode("utf-8")
    return u32(len(b)) + b
def sha256(b): return hashlib.sha256(b).digest()

# Minimal LMEV v1 kind=1: id_prop : ∀ (P : Prop) (p : P), P
def encode_id_prop(extra_axiom=False):
    strings = ["P", "p", "id_prop"]
    if extra_axiom:
        strings.append("Evil.ax")
    levels = [(0,)]  # 0: Zero
    exprs = [
        (2, 0),        # 0: Sort 0 (Prop)
        (0, 0),        # 1: BVar 0
        (0, 1),        # 2: BVar 1
        (6, 1, 0, 1, 2),  # 3: ForallE p : BVar 0, BVar 1
        (6, 0, 0, 0, 3),  # 4: ForallE P : Prop, ...
        (5, 1, 0, 1, 1),  # 5: Lam p : BVar 0, BVar 0
        (5, 0, 0, 0, 5),  # 6: Lam P : Prop, ...
    ]
    h_l0 = sha256(b"LML0")
    h_prop = sha256(b"LME2" + h_l0)
    h_b0 = sha256(b"LME0" + u32(0))
    h_b1 = sha256(b"LME0" + u32(1))
    h_e3 = sha256(b"LME6" + h_b0 + h_b1)
    h_e4 = sha256(b"LME6" + h_prop + h_e3)
    stmt_hash = sha256(b"LMSTMTv1" + u32(0) + h_e4)

    out = bytearray(b"LMEV\x01\x01\x00\x00")
    out += u32(len(strings))
    for s in strings:
        out += bstr(s)
    out += u32(len(levels))
    for lv in levels:
        out += u8(lv[0])
    out += u32(len(exprs))
    for ex in exprs:
        out += u8(ex[0])
        if ex[0] in (0, 2):
            out += u32(ex[1])
        else:
            out += u32(ex[1]) + u8(ex[2]) + u32(ex[3]) + u32(ex[4])
    ndecls = 2 if extra_axiom else 1
    out += u32(ndecls)
    if extra_axiom:
        # tag=0 Axiom, name="Evil.ax" (3), lparams=[], ty=Prop (0), is_unsafe=0
        out += u8(0) + u32(3) + u32(0) + u32(0) + u8(0)
    # tag=2 Theorem, name="id_prop" (2), lparams=[], ty=4, val=6
    out += u8(2) + u32(2) + u32(0) + u32(4) + u32(6)
    out += u32(2) + u32(4) + stmt_hash
    return bytes(out), stmt_hash

def run_k(label, data, expect_ok, args=()):
    p = os.path.join(tmp, f"k_{label}.lmev")
    with open(p, "wb") as f:
        f.write(data)
    r = subprocess.run([lemmyk, *args, p], capture_output=True, text=True)
    if expect_ok and r.returncode != 0:
        raise SystemExit(f"FAIL: lemmyk2 {label} expected ok, got rc={r.returncode}: {r.stderr}")
    if not expect_ok and r.returncode == 0:
        raise SystemExit(f"FAIL: lemmyk2 {label} unexpectedly accepted: {r.stdout}")
    return r.stdout

good, sh = encode_id_prop(False)
ch = sha256(good)
out = run_k("good_proved_only", good, True, ["--proved-only", "--stmt-hash", sh.hex(), "--content-hash", ch.hex()])
if not out.startswith(f"proved {sh.hex()}"):
    raise SystemExit(f"FAIL: unexpected lemmyk2 stdout: {out!r}")

bad_bit = bytearray(good)
bad_bit[len(bad_bit) - 50] ^= 0x01
run_k("tampered_cic", bytes(bad_bit), False, ["--proved-only"])

wrong_sh = bytes([sh[0] ^ 0xFF]) + sh[1:]
run_k("wrong_stmt_hash", good, False, ["--proved-only", "--stmt-hash", wrong_sh.hex()])

wrong_ch = bytes([ch[0] ^ 0xFF]) + ch[1:]
run_k("wrong_content_hash", good, False, ["--proved-only", "--content-hash", wrong_ch.hex()])

evil_ax, _ = encode_id_prop(True)
run_k("disallowed_axiom", evil_ax, False, ["--proved-only"])

gen_h = sha256(b"lemmy.gen.Arbitrary.v1")
fuzz = b"LMEV\x01\x02\x00\x00" + sh + gen_h + u64(1) + u64(1024) + u64(1024)
run_k("fuzz_default_ok", fuzz, True)
run_k("fuzz_proved_only_reject", fuzz, False, ["--proved-only"])

run_k("garbage_reject", b"not-lmev", False, ["--proved-only"])
print("  PASS: lemmyk2 --proved-only checks (8/8: valid CIC, tamper, stmt/content hash mismatch, axiom, fuzz accept/reject, garbage)")
PY

check_proved_dir() {
  dir="$1"
  label="$2"
  [ -d "$dir" ] || return 0
  ev_count=0
  for blob in "$dir"/*; do
    [ -f "$blob" ] || continue
    "$LEMMYK" --proved-only "$blob" >/dev/null 2>&1 \
      || fail "lemmyk2 --proved-only rejected persisted artifact $blob"
    ev_count=$((ev_count + 1))
  done
  if [ "$ev_count" -gt 0 ]; then
    echo "  PASS: $ev_count $label artifacts verified by lemmyk2 --proved-only"
  fi
}

check_proved_dir "$ROOT/.lemmy/evidence" "persisted .lemmy/evidence/*"
check_proved_dir "$ROOT/build/evidence/proofs" "build/evidence/proofs/*"

if [ -d "$ROOT/build/evidence/passes" ]; then
  fuzz_cnt=0
  for blob in "$ROOT"/build/evidence/passes/*.lmev; do
    [ -f "$blob" ] || continue
    if "$LEMMYK" --proved-only "$blob" >/dev/null 2>&1; then
      fail "lemmyk2 --proved-only unexpectedly accepted fuzz record $blob"
    fi
    "$LEMMYK" "$blob" >/dev/null 2>&1 \
      || fail "lemmyk2 rejected valid fuzz record $blob"
    fuzz_cnt=$((fuzz_cnt + 1))
  done
  if [ "$fuzz_cnt" -gt 0 ]; then
    echo "  PASS: $fuzz_cnt build/evidence/passes/*.lmev fuzz records accepted normally and rejected by lemmyk2 --proved-only"
  fi
fi

# Export real LMEV v1 kind=1 blobs for every lemmyc/proofs/*.lemmy module and
# verify every blob with standalone lemmyk2 --proved-only (plus 1-byte tamper
# rejection). Auto-build build/run_refinement if absent or stale so fresh runs
# (e.g. after `make clean`) never silently skip standalone blob verification.
RR_BIN="$ROOT/build/run_refinement"
RR_SRC="$ROOT/lemmyc/fuzz/run_refinement.lemmy"
grep -q -- '--dump-evidence' "$RR_SRC" \
  || fail "$RR_SRC is missing --dump-evidence support"
need_rr="$(python3 - "$RR_BIN" "$ROOT/lemmyc" "$RR_SRC" <<'PY'
import glob, os, sys
rr, ldir, rsrc = sys.argv[1], sys.argv[2], sys.argv[3]
if not (os.path.isfile(rr) and os.access(rr, os.X_OK)):
    print("1"); raise SystemExit(0)
rt = os.path.getmtime(rr)
srcs = [rsrc] + glob.glob(os.path.join(ldir, "*.lemmy"))
print("1" if any(os.path.getmtime(s) > rt for s in srcs) else "0")
PY
)"
if [ "$need_rr" = "1" ]; then
  echo "  building build/run_refinement for --dump-evidence..."
  CC="${CC:-cc}"
  LD_FAST=""
  if command -v ld.lld >/dev/null 2>&1; then LD_FAST="-fuse-ld=lld"; fi
  NJOBS="$(nproc 2>/dev/null || echo 8)"
  if [ "$NJOBS" -gt 32 ]; then NJOBS=32; fi
  if [ ! -x "$ROOT/build/lemmy2" ] || [ ! -x "$ROOT/build/lemmy0-fast" ] \
     || [ ! -f "$ROOT/build/lemmyi_min_s/.objs" ] || [ ! -f "$ROOT/build/lemmyi_min.h" ] \
     || [ ! -f "$ROOT/build/lemmy0d_rt_fast_p1.o" ] || [ ! -f "$ROOT/build/lemmy0d_rt_fast_p5.o" ]; then
    make -j"$NJOBS" build/lemmy2 build/lemmy0-fast build/lemmyi_min_s/.objs \
      build/lemmy0d_rt_fast_p1.o build/lemmy0d_rt_fast_p2.o build/lemmy0d_rt_fast_p3.o \
      build/lemmy0d_rt_fast_p4.o build/lemmy0d_rt_fast_p5.o \
      || fail "failed to build prerequisites for build/run_refinement"
  fi
  RT_OBJS="build/lemmy0d_rt_fast_p1.o build/lemmy0d_rt_fast_p2.o build/lemmy0d_rt_fast_p3.o build/lemmy0d_rt_fast_p4.o build/lemmy0d_rt_fast_p5.o $(ls build/lemmyi_min_s/shard_*.o | tr '\n' ' ')"
  REF_CFLAGS="-std=c99 -pedantic -Wall -Wextra -Werror -O1 -fno-asynchronous-unwind-tables -fno-unwind-tables -fno-ident -pipe -DLEM_FS -DLEM_FAST_MEM -DLEM_EXT_RT"
  mkdir -p build/ref_rr_s
  "$ROOT/build/lemmy2" "$RR_SRC" -o build/run_refinement.core \
    || fail "lemmy2 failed compiling $RR_SRC"
  "$ROOT/build/lemmy0-fast" build/run_refinement.core -d build/ref_rr_s --shards=64 --build "$RR_BIN" \
    --cc "$CC" --cflags "$REF_CFLAGS" --ldflags "$LD_FAST" --core-hdr build/lemmyi_min.h --extra-objs "$RT_OBJS" >/dev/null \
    || fail "lemmy0-fast failed building $RR_BIN"
fi
[ -x "$RR_BIN" ] || fail "missing executable $RR_BIN for --dump-evidence"
seen_lp=0
seen_e2e_mem=0
seen_e2e_elf=0
seen_e2e_tr_link=0
seen_core_to_tr=0
seen_mdl_step=0
for pf in "$ROOT"/lemmyc/proofs/*.lemmy; do
  [ -f "$pf" ] || continue
  pbase="$(basename "$pf" .lemmy)"
  case "$pbase" in
    lower_pure_o0) seen_lp=1 ;;
    x86_o0_e2e_memsafe) seen_e2e_mem=1 ;;
    x86_o0_e2e_link_elf) seen_e2e_elf=1 ;;
    x86_o0_e2e_tr_link) seen_e2e_tr_link=1 ;;
    x86_o0_core_to_tr) seen_core_to_tr=1 ;;
    x86_o0_mdl_step) seen_mdl_step=1 ;;
  esac
  ddir="$TMPDIR/dump_${pbase}"
  mkdir -p "$ddir"
  "$RR_BIN" --dump-evidence --out-dir "$ddir" --rec-file "$pf" >/dev/null
  dcnt="$(python3 - "$LEMMYK" "$ddir" "$pbase" <<'PY'
import concurrent.futures, os, subprocess, sys
lemmyk, ddir, pbase = sys.argv[1], sys.argv[2], sys.argv[3]
rows = [ln.strip().split() for ln in open(os.path.join(ddir, "manifest.txt"), encoding="utf-8") if ln.strip()]
if not rows:
    raise SystemExit(f"FAIL: dump-evidence emitted 0 artifacts for {pbase}")
def check_one(row):
    bname, st_hex, ch_hex = row
    bp = os.path.join(ddir, bname)
    if not os.path.isfile(bp):
        return f"missing {bp}"
    r = subprocess.run([lemmyk, "--proved-only", "--stmt-hash", st_hex, "--content-hash", ch_hex, bp],
                       capture_output=True, text=True)
    if r.returncode != 0:
        return f"{bname} rc={r.returncode}: {r.stderr.strip()[:200]}"
    return None
with concurrent.futures.ThreadPoolExecutor(max_workers=16) as ex:
    for err in ex.map(check_one, rows):
        if err:
            raise SystemExit(f"FAIL: standalone lemmyk2 --proved-only rejected real artifact {pbase}/{err}")
first_bp = os.path.join(ddir, rows[0][0])
tamp = bytearray(open(first_bp, "rb").read())
tamp[-1] ^= 0x01
tp = os.path.join(ddir, "tampered.lmev")
open(tp, "wb").write(tamp)
rt = subprocess.run([lemmyk, "--proved-only", tp], capture_output=True, text=True)
if rt.returncode == 0:
    raise SystemExit(f"FAIL: standalone lemmyk2 --proved-only unexpectedly accepted tampered real artifact from {pbase}")
print(len(rows))
PY
)"
  rm -rf "$ddir"
  echo "  PASS: $dcnt/$dcnt real $pbase LMEV v1 kind=1 blobs verified by standalone lemmyk2 --proved-only (+1-byte tamper rejected)"
done
[ "$seen_lp" -eq 1 ]          || fail "standalone lemmyk2 loop missed lower_pure_o0.lemmy"
[ "$seen_e2e_mem" -eq 1 ]     || fail "standalone lemmyk2 loop missed x86_o0_e2e_memsafe.lemmy"
[ "$seen_e2e_elf" -eq 1 ]     || fail "standalone lemmyk2 loop missed x86_o0_e2e_link_elf.lemmy"
[ "$seen_e2e_tr_link" -eq 1 ] || fail "standalone lemmyk2 loop missed x86_o0_e2e_tr_link.lemmy"
[ "$seen_core_to_tr" -eq 1 ]  || fail "standalone lemmyk2 loop missed x86_o0_core_to_tr.lemmy"
[ "$seen_mdl_step" -eq 1 ]    || fail "standalone lemmyk2 loop missed x86_o0_mdl_step.lemmy"

echo "[4/7] Running negative tamper checks on copied wp_adequacy.lemmy..."

python3 - "$LEMMYC" "$WP_FILE" "$TMPDIR" <<'PY'
import os, re, subprocess, sys

lemmyk_c, wp_file, tmp = sys.argv[1], sys.argv[2], sys.argv[3]
deny = "--deny=sorry,fuzzed,checked,trap,unimplemented"
src = open(wp_file, "r", encoding="utf-8").read()

def run_reject(label, mutated):
    if mutated == src:
        raise SystemExit(f"FAIL: tamper '{label}' did not modify source")
    p = os.path.join(tmp, f"tamper_{label}.lemmy")
    with open(p, "w", encoding="utf-8") as f:
        f.write(mutated)
    r = subprocess.run([lemmyk_c, "--check-demands", "--verify-evidence", deny, p],
                       capture_output=True, text=True)
    if r.returncode == 0:
        raise SystemExit(f"FAIL: tamper '{label}' was unexpectedly ACCEPTED:\n{r.stdout}\n{r.stderr}")
    if r.returncode not in (7, 8):
        raise SystemExit(f"FAIL: tamper '{label}' expected checker/prover exit 7 or 8, got {r.returncode}:\n{r.stderr}")

def mutate_theorem(name, old_pat, repl):
    m = re.search(rf"(theorem\s+{re.escape(name)}\b.*?\n\}})", src, re.S)
    if not m:
        raise SystemExit(f"FAIL: could not locate theorem {name} in {wp_file}")
    blk = m.group(1)
    nblk, n = re.subn(old_pat, repl, blk, count=1)
    if n != 1:
        raise SystemExit(f"FAIL: tamper pattern {old_pat!r} did not match theorem {name}")
    return src[:m.start(1)] + nblk + src[m.end(1):]

# 1. Mutate conclusion of wp_ret to False
run_reject("false_concl", mutate_theorem("wp_ret", r": wp\([^\n]+?\)\nby \{", ": False\nby {"))

# 2. Remove divisor-nonzero guard from wp_udiv
run_reject("udiv_drop_nz", mutate_theorem("wp_udiv", r"b\s*≠\s*0\s*→\s*", ""))

# 3. Remove shift-width guard from wp_shl
run_reject("shl_drop_bound", mutate_theorem("wp_shl", r"s\s*<\s*64\s*→\s*", ""))

# 4. Mutate pts_to precondition to pts_uninit in wp_load_excl
run_reject("load_uninit", mutate_theorem("wp_load_excl", r"Assert\.PtsTo\(Ptr\.Mk\(a,\s*o\),\s*v\)", "Assert.PtsUninit(Ptr.Mk(a, o))"))

# 5. Mutate pts_to precondition to pts_ro in wp_store_excl
run_reject("store_ro", mutate_theorem("wp_store_excl", r"Assert\.PtsTo\(Ptr\.Mk\(a,\s*o\),\s*v\)", "Assert.PtsRo(Ptr.Mk(a, o), v)"))

# 6. Mutate pts_to precondition to pts_freed in wp_free (double-free)
run_reject("free_freed", mutate_theorem("wp_free", r"Assert\.PtsTo\(Ptr\.Mk\(a,\s*o\),\s*v\)", "Assert.PtsFreed(Ptr.Mk(a, o))"))

# 7. Inject a sorry theorem
run_reject("inject_sorry", src + '\ntheorem tamper_sorry() : 0 == 1 by { sorry("tamper") }\n')

# 8. Standalone unguarded udiv / uninit load / false conclusion with `by { auto }`
run_reject("auto_false", src + '\ntheorem tamper_auto_false() : False by { auto }\n')
run_reject("auto_udiv", src + '\ntheorem tamper_auto_udiv(fuel : Nat, a : Nat, b : Nat, hx : Ptr → Cell, qx : Nat → (Ptr → Cell) → Prop) : qx(a / b, hx) → wp(fuel, Expr.UDiv(Atom.Lit(a), Atom.Lit(b)), hx, qx) by { auto }\n')

print("  PASS: 9/9 wp_adequacy negative tamper checks rejected by lemmyc2 --verify-evidence")
PY

echo "[5/7] Running negative tamper checks on copied opt_refinement.lemmy + opt.lemmy..."

python3 - "$LEMMYC" "$ROOT" "$TMPDIR" <<'PY'
import os, shutil, subprocess, sys

lemmy_c, root, tmp = sys.argv[1], sys.argv[2], sys.argv[3]
deny = "--deny=sorry,fuzzed,checked,trap,unimplemented"
opt_src = open(os.path.join(root, "lemmyc", "opt.lemmy"), "r", encoding="utf-8").read()
prf_src = open(os.path.join(root, "lemmyc", "proofs", "opt_refinement.lemmy"), "r", encoding="utf-8").read()

def run_case(label, new_opt, new_prf):
    if new_opt == opt_src and new_prf == prf_src:
        raise SystemExit(f"FAIL: opt tamper '{label}' did not modify source")
    cdir = os.path.join(tmp, f"opt_case_{label}")
    os.makedirs(os.path.join(cdir, "proofs"))
    for dep in ("ir.lemmy", "backend_spirv.lemmy", "backend_wgsl.lemmy"):
        os.symlink(os.path.join(root, "lemmyc", dep), os.path.join(cdir, dep))
    with open(os.path.join(cdir, "opt.lemmy"), "w", encoding="utf-8") as f:
        f.write(new_opt)
    p = os.path.join(cdir, "proofs", "opt_refinement.lemmy")
    with open(p, "w", encoding="utf-8") as f:
        f.write(new_prf)
    r = subprocess.run([lemmy_c, "--check-demands", "--verify-evidence", deny, p],
                       capture_output=True, text=True)
    if r.returncode == 0:
        raise SystemExit(f"FAIL: opt tamper '{label}' was unexpectedly ACCEPTED:\n{r.stdout}\n{r.stderr}")
    if r.returncode not in (7, 8):
        raise SystemExit(f"FAIL: opt tamper '{label}' expected exit 7 or 8, got {r.returncode}:\n{r.stderr}")

# 1. Mutate opt_schedule_ids(OptLevel.O0) to be non-empty in shipped opt.lemmy
run_case("o0_sched_nonempty",
         opt_src.replace("OptLevel.O0 ⇒ []", "OptLevel.O0 ⇒ [OptPassId.Dce]", 1),
         prf_src)

# 2. Mutate opt_icmp_eq_refl goal from 1 to 0
run_case("icmp_eq_goal",
         opt_src,
         prf_src.replace("opt_eval_icmp(bw, CmpPred.Eq, a, a) == 1",
                         "opt_eval_icmp(bw, CmpPred.Eq, a, a) == 0", 1))

# 3. Mutate pass_is_grounded(PassEvidence.Proved) goal to false
run_case("pass_grounded_goal",
         opt_src,
         prf_src.replace("pass_is_grounded(PassEvidence.Proved) == true",
                         "pass_is_grounded(PassEvidence.Proved) == false", 1))

# 4. Inject sorry into opt_refinement.lemmy
run_case("inject_sorry",
         opt_src,
         prf_src + '\ntheorem tamper_opt_sorry() : 0 == 1 by { sorry("tamper") }\n')

print("  PASS: 4/4 opt_refinement negative tamper checks rejected by lemmyc2 --verify-evidence")
PY

echo "[6/7] Running negative tamper checks on copied x86_o0_refinement.lemmy + backend_x86_64_o0.lemmy..."

python3 - "$LEMMYC" "$ROOT" "$TMPDIR" <<'PY'
import concurrent.futures, os, re, subprocess, sys

lemmy_c, root, tmp = sys.argv[1], sys.argv[2], sys.argv[3]
deny = "--deny=sorry,fuzzed,checked,trap,unimplemented"
be_src = open(os.path.join(root, "lemmyc", "backend_x86_64_o0.lemmy"), "r", encoding="utf-8").read()
o0_src = open(os.path.join(root, "lemmyc", "proofs", "x86_o0_refinement.lemmy"), "r", encoding="utf-8").read()

def replace_once(text, old, new, label):
    if old not in text:
        raise SystemExit(f"FAIL: tamper '{label}' pattern not found: {old!r}")
    return text.replace(old, new, 1)

def run_case(item):
    label, new_be, new_o0 = item
    if new_be == be_src and new_o0 == o0_src:
        return (label, -1, "did not modify source")
    cdir = os.path.join(tmp, f"o0_case_{label}")
    os.makedirs(os.path.join(cdir, "proofs"))
    os.symlink(os.path.join(root, "lemmyc", "ir.lemmy"), os.path.join(cdir, "ir.lemmy"))
    with open(os.path.join(cdir, "backend_x86_64_o0.lemmy"), "w", encoding="utf-8") as f:
        f.write(new_be)
    p = os.path.join(cdir, "proofs", "x86_o0_refinement.lemmy")
    with open(p, "w", encoding="utf-8") as f:
        f.write(new_o0)
    r = subprocess.run([lemmy_c, "--check-demands", "--verify-evidence", deny, p],
                       capture_output=True, text=True)
    if r.returncode == 0:
        return (label, 0, f"unexpectedly ACCEPTED: {r.stdout}\n{r.stderr}")
    if r.returncode not in (7, 8):
        return (label, r.returncode, f"expected exit 7 or 8, got {r.returncode}: {r.stderr[:400]}")
    first = (r.stderr.strip().splitlines()[0] if r.stderr.strip() else "")
    return (label, r.returncode, first)

# Place sorry right before Layer 0 so tamper runs on the full file fail cleanly without
# waiting for all 921 valid proofs first.
layer0_marker = "; 2. Layer 0:"
sorry_o0 = replace_once(
    o0_src,
    layer0_marker,
    'theorem tamper_o0_sorry() : 0 == 1 by { sorry("tamper") }\n\n' + layer0_marker,
    "o0_inject_sorry",
)

cases = [
    # 1. Encoder byte mutation: `ret` opcode 0xC3 (195) -> 0xC2 (194) in shipped backend_x86_64_o0.lemmy
    ("o0_enc_ret_byte",
     replace_once(be_src, "def x86_o0_enc_ret() → List[Nat] { [195] }",
                          "def x86_o0_enc_ret() → List[Nat] { [194] }", "o0_enc_ret_byte"),
     o0_src),
    # 2. Encoder opcode mutation: `add r64, r64` opcode 1 -> 41 (`sub`) in shipped backend_x86_64_o0.lemmy
    ("o0_enc_add_opcode",
     replace_once(be_src, "[x86_rex(true, src, 0, dst), 1, x86_modrm(3, src, dst)]",
                          "[x86_rex(true, src, 0, dst), 41, x86_modrm(3, src, dst)]", "o0_enc_add_opcode"),
     o0_src),
    # 3. `ref_x86_step` transition mutation: ADD `rip` increment 3 -> 4
    ("o0_step_add_ip",
     be_src,
     replace_once(o0_src,
                  "{ st with regs := ref_rset(st.regs, rm, ref_add64(a, b)), flags := ref_flags_add(a, b), rip := st.rip + 3 }",
                  "{ st with regs := ref_rset(st.regs, rm, ref_add64(a, b)), flags := ref_flags_add(a, b), rip := st.rip + 4 }",
                  "o0_step_add_ip")),
    # 4. Core IR op mutation: `ref_eval_bin_raw` BAdd -> ref_sub64
    ("o0_core_badd_op",
     be_src,
     replace_once(o0_src,
                  "X86O0BinOp.BAdd ⇒ ref_add64(a, b)",
                  "X86O0BinOp.BAdd ⇒ ref_sub64(a, b)",
                  "o0_core_badd_op")),
    # 5. Theorem goal mutation: `l1_enc_ret` rsp pop increment 8 -> 16
    ("o0_goal_l1_ret_rsp",
     be_src,
     replace_once(o0_src,
                  "ref_add64(ref_rget(rs, 4), 8)), ref_mread8",
                  "ref_add64(ref_rget(rs, 4), 16)), ref_mread8",
                  "o0_goal_l1_ret_rsp")),
    # 6. Theorem goal mutation: `l1_enc_ud2` terminal status RTrapped -> RRunning
    ("o0_goal_l1_ud2_status",
     be_src,
     replace_once(o0_src,
                  "theorem l1_enc_ud2(rs : RefRegs, pc : Nat, fl : RefFlags, m : RefMem, hca : ref_code_at(m, pc, x86_o0_enc_ud2())) : ref_x86_step(ref_mk(rs, pc, fl, m)) == RefX86 { regs := rs, rip := pc, flags := fl, mem := m, status := RefStatus.RTrapped }",
                  "theorem l1_enc_ud2(rs : RefRegs, pc : Nat, fl : RefFlags, m : RefMem, hca : ref_code_at(m, pc, x86_o0_enc_ud2())) : ref_x86_step(ref_mk(rs, pc, fl, m)) == RefX86 { regs := rs, rip := pc, flags := fl, mem := m, status := RefStatus.RRunning }",
                  "o0_goal_l1_ud2_status")),
    # 7. Injected sorry theorem
    ("o0_inject_sorry", be_src, sorry_o0),
]

# Bound concurrency by available memory to avoid OOM when checking full 11k-line file.
avail_gb = 16
try:
    with open("/proc/meminfo", "r", encoding="utf-8") as f:
        for ln in f:
            if ln.startswith("MemAvailable:"):
                avail_gb = int(ln.split()[1]) // (1024 * 1024)
                break
except OSError:
    pass
workers = 2 if avail_gb >= 128 else 1
if os.environ.get("PROOFS_TAMPER_JOBS"):
    workers = max(1, int(os.environ["PROOFS_TAMPER_JOBS"]))

failures = []
with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
    for label, rc, msg in ex.map(run_case, cases):
        if rc not in (7, 8):
            failures.append(f"{label}: {msg}")
        else:
            print(f"    rejected {label} (rc={rc}): {msg[:110]}")

if failures:
    raise SystemExit("FAIL: x86_o0_refinement tamper failure(s):\n" + "\n".join(failures))
print(f"  PASS: {len(cases)}/{len(cases)} x86_o0_refinement negative tamper checks rejected by lemmyc2 --verify-evidence")
PY

echo "[7/7] Running sequential negative tamper checks on lower_pure_o0, x86_o0_e2e_memsafe, x86_o0_e2e_link_elf, x86_o0_e2e_tr_link, and x86_o0_core_to_tr..."

python3 - "$LEMMYC" "$ROOT" "$TMPDIR" <<'PY'
import glob, os, subprocess, sys

lemmy_c, root, tmp = sys.argv[1], sys.argv[2], sys.argv[3]
deny = "--deny=sorry,fuzzed,checked,trap,unimplemented"
lc_src = open(os.path.join(root, "lemmyc", "lower_core.lemmy"), "r", encoding="utf-8").read()
bo_src = open(os.path.join(root, "lemmyc", "backend_x86_64_o0.lemmy"), "r", encoding="utf-8").read()
md_src = open(os.path.join(root, "lemmyc", "models.lemmy"), "r", encoding="utf-8").read()
lp_src = open(os.path.join(root, "lemmyc", "proofs", "lower_pure_o0.lemmy"), "r", encoding="utf-8").read()
em_src = open(os.path.join(root, "lemmyc", "proofs", "x86_o0_e2e_memsafe.lemmy"), "r", encoding="utf-8").read()
el_src = open(os.path.join(root, "lemmyc", "proofs", "x86_o0_e2e_link_elf.lemmy"), "r", encoding="utf-8").read()
et_src = open(os.path.join(root, "lemmyc", "proofs", "x86_o0_e2e_tr_link.lemmy"), "r", encoding="utf-8").read()
ct_src = open(os.path.join(root, "lemmyc", "proofs", "x86_o0_core_to_tr.lemmy"), "r", encoding="utf-8").read()
ms_src = open(os.path.join(root, "lemmyc", "proofs", "x86_o0_mdl_step.lemmy"), "r", encoding="utf-8").read()

def replace_once(text, old, new, label):
    if old not in text:
        raise SystemExit(f"FAIL: tamper '{label}' pattern not found: {old!r}")
    return text.replace(old, new, 1)

def make_sandbox(label, overrides):
    cdir = os.path.join(tmp, f"e2e_tamper_{label}")
    pdir = os.path.join(cdir, "proofs")
    os.makedirs(pdir)
    for src_p in glob.glob(os.path.join(root, "lemmyc", "*.lemmy")):
        bn = os.path.basename(src_p)
        if bn not in overrides:
            os.symlink(src_p, os.path.join(cdir, bn))
    for src_p in glob.glob(os.path.join(root, "lemmyc", "proofs", "*.lemmy")):
        bn = "proofs/" + os.path.basename(src_p)
        if bn not in overrides:
            os.symlink(src_p, os.path.join(cdir, bn))
    for rel, content in overrides.items():
        with open(os.path.join(cdir, rel), "w", encoding="utf-8") as f:
            f.write(content)
    return cdir

def run_reject(label, target_rel, overrides):
    cdir = make_sandbox(label, overrides)
    target = os.path.join(cdir, target_rel)
    r = subprocess.run([lemmy_c, "--check-demands", "--verify-evidence", deny, target],
                       capture_output=True, text=True)
    if r.returncode == 0:
        raise SystemExit(f"FAIL: e2e tamper '{label}' unexpectedly ACCEPTED:\n{r.stdout}\n{r.stderr}")
    if r.returncode not in (7, 8):
        raise SystemExit(f"FAIL: e2e tamper '{label}' expected exit 7 or 8, got {r.returncode}:\n{r.stderr[:400]}")
    first = (r.stderr.strip().splitlines()[0] if r.stderr.strip() else "")
    print(f"    rejected {label} (rc={r.returncode}): {first[:110]}")

cases = [
    ("lp_inject_sorry", "proofs/lower_pure_o0.lemmy", {
        "proofs/lower_pure_o0.lemmy": replace_once(
            lp_src,
            "theorem lp_bool_dec(",
            'theorem tamper_lp_sorry() : 0 == 1 by { sorry("tamper") }\n\ntheorem lp_bool_dec(',
            "lp_inject_sorry"),
    }),
    ("lp_goal_mutation", "proofs/lower_pure_o0.lemmy", {
        "proofs/lower_pure_o0.lemmy": replace_once(
            lp_src,
            "theorem lp_bool_dec(b : Bool) : (b == true) ∨ (b == false) by {",
            "theorem lp_bool_dec(b : Bool) : (b == true) ∧ (b == false) by {",
            "lp_goal_mutation"),
    }),
    ("lp_lower_core_fieldptr", "proofs/lower_pure_o0.lemmy", {
        "lower_core.lemmy": replace_once(
            lc_src,
            "LowPureInstr.FieldPtr(dst, sty, base, fidx) ⇒\n      some(Instr.FieldPtr(\n        dst,\n        low_pure_lower_ty(sty),\n        low_pure_lower_opnd(w, LowPureScalar.Ptr, base),\n        fidx\n      ))",
            "LowPureInstr.FieldPtr(dst, sty, base, fidx) ⇒\n      some(Instr.FieldPtr(\n        dst,\n        low_pure_lower_ty(sty),\n        low_pure_lower_opnd(w, LowPureScalar.Ptr, base),\n        fidx + 1\n      ))",
            "lp_lower_core_fieldptr"),
    }),
    ("e2e_memsafe_inject_sorry", "proofs/x86_o0_e2e_memsafe.lemmy", {
        "proofs/x86_o0_e2e_memsafe.lemmy": replace_once(
            em_src,
            "theorem e2e_cell_tag_eq(",
            'theorem tamper_e2e_mem_sorry() : 0 == 1 by { sorry("tamper") }\n\ntheorem e2e_cell_tag_eq(',
            "e2e_memsafe_inject_sorry"),
    }),
    ("e2e_memsafe_goal_mutation", "proofs/x86_o0_e2e_memsafe.lemmy", {
        "proofs/x86_o0_e2e_memsafe.lemmy": replace_once(
            em_src,
            "theorem e2e_absent_ne_init(w : Bool, b : Nat, e : CfgCell.Absent == CfgCell.Init(w, b)) : False by {",
            "theorem e2e_absent_ne_init(w : Bool, b : Nat) : False by {",
            "e2e_memsafe_goal_mutation"),
    }),
    ("e2e_memsafe_backend_o0_ptr_ok", "proofs/x86_o0_e2e_memsafe.lemmy", {
        "backend_x86_64_o0.lemmy": replace_once(
            bo_src,
            "def x86_o0_ms_ptr_ok(lo : Nat, phi_base : Nat, abs : X86O0MsAbs, ty : X86O0Ty, ptr_op : X86O0Opnd) → Bool {\n  match ptr_op {\n    X86O0Opnd.Imm(_) ⇒ false",
            "def x86_o0_ms_ptr_ok(lo : Nat, phi_base : Nat, abs : X86O0MsAbs, ty : X86O0Ty, ptr_op : X86O0Opnd) → Bool {\n  match ptr_op {\n    X86O0Opnd.Imm(_) ⇒ true",
            "e2e_memsafe_backend_o0_ptr_ok"),
    }),
    ("e2e_link_elf_inject_sorry", "proofs/x86_o0_e2e_link_elf.lemmy", {
        "proofs/x86_o0_e2e_link_elf.lemmy": replace_once(
            el_src,
            "theorem le_el_ref_mem_id(",
            'theorem tamper_e2e_elf_sorry() : 0 == 1 by { sorry("tamper") }\n\ntheorem le_el_ref_mem_id(',
            "e2e_link_elf_inject_sorry"),
    }),
    ("e2e_link_elf_goal_mutation", "proofs/x86_o0_e2e_link_elf.lemmy", {
        "proofs/x86_o0_e2e_link_elf.lemmy": replace_once(
            el_src,
            "ElMem.Empty, 42, RefMem.MEmpty)",
            "ElMem.Empty, 43, RefMem.MEmpty)",
            "e2e_link_elf_goal_mutation"),
    }),
    ("e2e_tr_link_inject_sorry", "proofs/x86_o0_e2e_tr_link.lemmy", {
        "proofs/x86_o0_e2e_tr_link.lemmy": replace_once(
            et_src,
            "theorem tl_z_ne_1(",
            'theorem tamper_e2e_tr_link_sorry() : 0 == 1 by { sorry("tamper") }\n\ntheorem tl_z_ne_1(',
            "e2e_tr_link_inject_sorry"),
    }),
    ("e2e_tr_link_goal_mutation", "proofs/x86_o0_e2e_tr_link.lemmy", {
        "proofs/x86_o0_e2e_tr_link.lemmy": replace_once(
            et_src,
            "theorem wit_e2e_tr_link_phase7a_select_42 : tr_check_subset(0, 0, 0, tl_w2_fns()) == 1 ∧ tl_build_prog(tl_w2_fns(), 4096) == some(tl_w2_prog()) ∧ tl_src_prog_eval(tl_w2_fns(), tl_w2_sigs(), 2, 1, \"@g\", [], 16384, TrMem.MEmpty) == TrCallRes.COkVal(42, TrMem.MEmpty) ∧ ∃ (xm0 : RefMem), ∃ (rs1 : RefRegs), ∃ (fl1 : RefFlags), ∃ (xm1 : RefMem), tl_link_prog_fold(tl_w2_prog(), tl_w2_prog(), ref_mwrite8(RefMem.MEmpty, 16392, 8000)) == some(xm0) ∧ l4_prog_loaded(tl_w2_prog(), xm0) ∧ ref_star(ref_mk(l4_wit_rs0(16384, 32768), 4096, l4_wit_fl0(), xm0), ref_mk(rs1, 8000, fl1, xm1)) ∧ ref_rget(rs1, 0) == 42",
            "theorem wit_e2e_tr_link_phase7a_select_42 : tr_check_subset(0, 0, 0, tl_w2_fns()) == 1 ∧ tl_build_prog(tl_w2_fns(), 4096) == some(tl_w2_prog()) ∧ tl_src_prog_eval(tl_w2_fns(), tl_w2_sigs(), 2, 1, \"@g\", [], 16384, TrMem.MEmpty) == TrCallRes.COkVal(42, TrMem.MEmpty) ∧ ∃ (xm0 : RefMem), ∃ (rs1 : RefRegs), ∃ (fl1 : RefFlags), ∃ (xm1 : RefMem), tl_link_prog_fold(tl_w2_prog(), tl_w2_prog(), ref_mwrite8(RefMem.MEmpty, 16392, 8000)) == some(xm0) ∧ l4_prog_loaded(tl_w2_prog(), xm0) ∧ ref_star(ref_mk(l4_wit_rs0(16384, 32768), 4096, l4_wit_fl0(), xm0), ref_mk(rs1, 8000, fl1, xm1)) ∧ ref_rget(rs1, 0) == 43",
            "e2e_tr_link_goal_mutation"),
    }),
    ("core_to_tr_inject_sorry", "proofs/x86_o0_core_to_tr.lemmy", {
        "proofs/x86_o0_core_to_tr.lemmy": replace_once(
            ct_src,
            "theorem ct_bool_dec(",
            'theorem tamper_ct_sorry() : 0 == 1 by { sorry("tamper") }\n\ntheorem ct_bool_dec(',
            "core_to_tr_inject_sorry"),
    }),
    ("core_to_tr_goal_mutation", "proofs/x86_o0_core_to_tr.lemmy", {
        "proofs/x86_o0_core_to_tr.lemmy": replace_once(
            ct_src,
            "theorem ct_w1_low_opt_mem_safe : (match low_lower_pure_ssa_mod(64, ct_w1_lp_mod()) { none ⇒ false, some(m) ⇒ x86_o0_verify_ir_mod_mem_safe(opt_run_o0_module(m)) }) == true by {",
            "theorem ct_w1_low_opt_mem_safe : (match low_lower_pure_ssa_mod(64, ct_w1_lp_mod()) { none ⇒ false, some(m) ⇒ x86_o0_verify_ir_mod_mem_safe(opt_run_o0_module(m)) }) == false by {",
            "core_to_tr_goal_mutation"),
    }),
    ("core_to_tr_backend_tr_ty", "proofs/x86_o0_core_to_tr.lemmy", {
        "backend_x86_64_o0.lemmy": replace_once(
            bo_src,
            "CoreType.I32                ⇒ TrTy.I32",
            "CoreType.I32                ⇒ TrTy.I64",
            "core_to_tr_backend_tr_ty"),
    }),
    ("core_to_tr_backend_fieldptr_off", "proofs/x86_o0_core_to_tr.lemmy", {
        "backend_x86_64_o0.lemmy": replace_once(
            bo_src,
            "CoreType.Struct(fs)       ⇒ if fidx < fs.length then some(ir_field_offset(64, sty, fidx)) else none",
            "CoreType.Struct(fs)       ⇒ if fidx < fs.length then some(ir_field_offset(64, sty, fidx) + 1) else none",
            "core_to_tr_backend_fieldptr_off"),
    }),
    ("core_to_tr_backend_verify_ir_ms", "proofs/x86_o0_core_to_tr.lemmy", {
        "backend_x86_64_o0.lemmy": replace_once(
            bo_src,
            "def x86_o0_verify_ir_mod_mem_safe(m : IrModule) → Bool {\n  let prog = m.prog\n  match prog.globals {\n    _ :: _ ⇒ false",
            "def x86_o0_verify_ir_mod_mem_safe(m : IrModule) → Bool {\n  let prog = m.prog\n  match prog.globals {\n    _ :: _ ⇒ true",
            "core_to_tr_backend_verify_ir_ms"),
    }),
    ("mdl_step_shipped_exit_code", "proofs/x86_o0_mdl_step.lemmy", {
        "models.lemmy": replace_once(
            md_src,
            "  else if st.rip == mdl_ret_sentinel() then\n    let code = mdl_x86_reg64(st, 0) mod 256",
            "  else if st.rip == mdl_ret_sentinel() then\n    let code = (mdl_x86_reg64(st, 0) + 1) mod 256",
            "mdl_step_shipped_exit_code"),
    }),
    ("mdl_step_shipped_ret_exit", "proofs/x86_o0_mdl_step.lemmy", {
        "models.lemmy": replace_once(
            md_src,
            "    if ret_addr == mdl_ret_sentinel() then\n      let code = mdl_x86_reg64(st1, 0) mod 256",
            "    if ret_addr == mdl_ret_sentinel() then\n      let code = (mdl_x86_reg64(st1, 0) + 1) mod 256",
            "mdl_step_shipped_ret_exit"),
    }),
    ("mdl_step_goal_mutation", "proofs/x86_o0_mdl_step.lemmy", {
        "proofs/x86_o0_mdl_step.lemmy": replace_once(
            ms_src,
            "theorem sem_w_mdl_fn42_11_exits_42()\n  : sem_mdl_run_trace(11, sem_w_ms0(), mdl_default_tape()) ==\n    MdlTrace { events := [MdlEvent.SyscallExit(42)], status := MdlStatus.Exited(42) }",
            "theorem sem_w_mdl_fn42_11_exits_42()\n  : sem_mdl_run_trace(11, sem_w_ms0(), mdl_default_tape()) ==\n    MdlTrace { events := [MdlEvent.SyscallExit(42)], status := MdlStatus.Exited(43) }",
            "mdl_step_goal_mutation"),
    }),
]

for label, target_rel, overrides in cases:
    run_reject(label, target_rel, overrides)

print(f"  PASS: {len(cases)}/{len(cases)} lower_pure_o0 + x86_o0_e2e + x86_o0_core_to_tr + x86_o0_mdl_step negative tamper checks rejected by lemmyc2 --verify-evidence")
PY

echo "ALL_PROOF_CHECKS_PASSED"
