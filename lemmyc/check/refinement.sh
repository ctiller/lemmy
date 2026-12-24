#!/bin/sh
# End-to-end differential refinement suite for lemmyc (§7.4):
#   1. Static Bootstrap-Lemmy constraints (zero user forms, no field += in fuzz/)
#   2. Build unmodified-lemmyi batch evaluator (build/lemmyi_eval) and
#      differential refinement harness (build/run_refinement)
#   3. Run all 16 pass/backend `needs 🎲` demands (exact SplitMix64 §5.4(2))
#      and emit 96-byte LMEV v1 kind=2 records to build/evidence/passes/<pass>.lmev
#   4. Verify all 16 LMEV records with lemmyk2 (accept) and lemmyk2 --proved-only (reject)
#   5. Mutation self-test (--inject-bug): assert EVERY pass oracle refutes mismatches
#   6. Real-CPU MdlRecording validation (§7.4(1)): link & execute 24 diverse x86_64
#      programs on the host CPU, assert 3-way agreement (host CPU == mdl_x86_64 == lemmyi),
#      and validate checked-in lemmyc/recordings/x86_64_host.txt + tamper negative tests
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
emit_x86_64_O1
emit_x86_64_O2
emit_x86_64_shard
emit_aarch64
emit_spirv
emit_wgsl
lower_core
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

echo "[1/6] Checking Bootstrap-Lemmy constraints on refinement files..."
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
echo "  PASS: static checks clean"

echo "[2/6] Building build/lemmyi_eval (unmodified lemmyi) and build/run_refinement..."
if [ ! -x "$ROOT/build/lemmy2" ] || [ ! -x "$ROOT/build/lemmy0-fast" ] || [ ! -f "$ROOT/build/lemmyi_min_s/.objs" ] || [ ! -f "$ROOT/build/lemmy0d_rt_fast_p1.o" ]; then
  make -j"$NJOBS" build/lemmy2 build/lemmy0-fast build/lemmyi_min_s/.objs build/lemmy0d_rt_fast_p1.o build/lemmy0d_rt_fast_p2.o build/lemmy0d_rt_fast_p3.o build/lemmy0d_rt_fast_p4.o build/lemmy0d_rt_fast_p5.o
fi
if [ -z "$LEMMYK" ] || [ ! -x "$LEMMYK" ]; then
  make -j"$NJOBS" build/lemmyk1
  LEMMYK="$ROOT/build/lemmyk1"
fi

RT_OBJS="build/lemmy0d_rt_fast_p1.o build/lemmy0d_rt_fast_p2.o build/lemmy0d_rt_fast_p3.o build/lemmy0d_rt_fast_p4.o build/lemmy0d_rt_fast_p5.o $(ls build/lemmyi_min_s/shard_*.o | tr '\n' ' ')"
REF_CFLAGS="-std=c99 -pedantic -Wall -Wextra -Werror -O1 -fno-asynchronous-unwind-tables -fno-unwind-tables -fno-ident -pipe -DLEM_FS -DLEM_FAST_MEM -DLEM_EXT_RT"

mkdir -p build/ref_ev_s build/ref_rr_s build/evidence/passes
./build/lemmy2 lemmyc/lemmyi_eval_main.lemmy -o build/lemmyi_eval.core
./build/lemmy0-fast build/lemmyi_eval.core -d build/ref_ev_s --shards=32 --build build/lemmyi_eval \
  --cc "$CC" --cflags "$REF_CFLAGS" --ldflags "$LD_FAST" --core-hdr build/lemmyi_min.h --extra-objs "$RT_OBJS" >/dev/null

./build/lemmy2 lemmyc/fuzz/run_refinement.lemmy -o build/run_refinement.core
./build/lemmy0-fast build/run_refinement.core -d build/ref_rr_s --shards=64 --build build/run_refinement \
  --cc "$CC" --cflags "$REF_CFLAGS" --ldflags "$LD_FAST" --core-hdr build/lemmyi_min.h --extra-objs "$RT_OBJS" >/dev/null
echo "  PASS: built build/lemmyi_eval and build/run_refinement (verifier: $LEMMYK)"

echo "[3/6] Running differential refinement fuzzing (opt=$SAMPLES_OPT, backend=$SAMPLES_BE)..."
MAIN_TMP="$TMPDIR/main"
mkdir -p "$MAIN_TMP"
rm -f build/evidence/passes/*.lmev

# Emit per-pass batches + run machine models in parallel across all 16 passes
pids=""
for p in $ALL_PASSES; do
  pdir="$MAIN_TMP/p_${p}"
  mkdir -p "$pdir"
  ./build/run_refinement --run-all --phase emit --pass "$p" \
    --ev-dir build/evidence/passes --tmp-dir "$pdir" \
    --samples-opt "$SAMPLES_OPT" --samples-be "$SAMPLES_BE" >"$pdir/emit.log" 2>&1 &
  pids="$pids $p:$!"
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
xargs -P "$NJOBS" -n 2 ./build/lemmyi_eval < "$MAIN_TMP/all_batches.txt"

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
[ "$check_fail" -eq 0 ] || fail "one or more differential refinement passes refuted"

# Verify every mutating optimizer pass actually transformed >0 programs and opt_O0 changed 0
for p in $OPT_MUTATING_PASSES; do
  chg="$(sed -n 's/.*changed=\([0-9][0-9]*\).*/\1/p' "$MAIN_TMP/p_${p}/check.log" | tail -n 1)"
  if [ -z "$chg" ] || [ "$chg" -le 0 ]; then
    fail "$p reported changed=${chg:-0} (pass never fired on generated inputs)"
  fi
done
o0_chg="$(sed -n 's/.*changed=\([0-9][0-9]*\).*/\1/p' "$MAIN_TMP/p_opt_O0/check.log" | tail -n 1)"
[ "${o0_chg:-1}" -eq 0 ] || fail "opt_O0 reported changed=$o0_chg (expected 0)"
echo "  PASS: all 16 passes matched lemmyi + machine models ($nbatches lemmyi batches)"

echo "[4/6] Verifying all 16 LMEV v1 kind=2 fuzz evidence records with $(basename "$LEMMYK")..."
ev_count=0
for p in $ALL_PASSES; do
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
echo "  PASS: $ev_count/16 LMEV v1 kind=2 records (96B each) accepted by $(basename "$LEMMYK") and rejected by --proved-only"

echo "[5/6] Running mutation self-test (--inject-bug) across all 16 passes..."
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
  if [ "$mrc" -eq 0 ]; then
    fail "mutation self-test FAILED: $p oracle did NOT refute injected bug! ($mout)"
  fi
  if ! printf '%s\n' "$mout" | grep -q 'REFUTED'; then
    fail "mutation self-test FAILED: $p returned error without REFUTED: $mout"
  fi
  mut_ok=$((mut_ok + 1))
done
echo "  PASS: $mut_ok/16 pass oracles refuted injected bugs"

echo "[6/6] Validating real-CPU MdlRecordings (§7.4(1))..."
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

    # Parse canon: "OK E<rc> <nwrites> [<fd>:<hex> ...]"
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

# Negative tamper checks: flipped exit code and stale model_hash=0 must both fail
python3 - lemmyc/recordings/x86_64_host.txt "$REC_TMP/bad_ec.txt" "$REC_TMP/bad_hash.txt" <<'PY'
import sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    lines = f.read().splitlines()
bad_ec, bad_hash = list(lines), list(lines)
for i, ln in enumerate(lines):
    if ln and not ln.startswith("#"):
        cols = ln.split()
        c_ec = list(cols); c_ec[5] = str((int(cols[5]) ^ 1) & 0xff)
        bad_ec[i] = " ".join(c_ec)
        c_h = list(cols); c_h[2] = "0"
        bad_hash[i] = " ".join(c_h)
        break
with open(sys.argv[2], "w", encoding="utf-8") as f: f.write("\n".join(bad_ec) + "\n")
with open(sys.argv[3], "w", encoding="utf-8") as f: f.write("\n".join(bad_hash) + "\n")
PY
if ./build/run_refinement --verify-recordings --rec-file "$REC_TMP/bad_ec.txt" >/dev/null 2>&1; then
  fail "verify-recordings unexpectedly accepted tampered exit code"
fi
if ./build/run_refinement --verify-recordings --rec-file "$REC_TMP/bad_hash.txt" >/dev/null 2>&1; then
  fail "verify-recordings unexpectedly accepted stale model_hash=0"
fi
echo "  PASS: recording tamper checks rejected flipped exit code and stale model_hash=0"
echo "ALL LEMMYC REFINEMENT CHECKS PASSED!"
