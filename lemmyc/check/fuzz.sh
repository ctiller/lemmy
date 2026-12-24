#!/bin/sh
# End-to-end verification suite for the native coverage-guided mutation fuzzer:
# 1. Static Bootstrap-Lemmy & neutrality checks on lemmyc/fuzz.lemmy and lemmyc/fuzz/
# 2. Deterministic zero-crash corpus replay across all committed seeds (lemmyc/fuzz/corpus/*)
# 3. Live coverage-guided campaign on target_demo proving branch-ladder climbing ("LEMMY!"),
#    corpus growth on disk, SIGSEGV capture, and greedy minimization to exact 6-byte "LEMMY!"
# 4. Timeout detection & saving verification (--timeout-ms -> timeout_<hash16>)
# 5. Reusable `lemmyc --fuzz <file.lemmy>` CLI entrypoint verification
# 6. Live mutation smoke campaigns on target_lemmyk, target_frontend, and target_pipeline
#    verifying coverage growth, saved corpus examples, and zero crashes/timeouts.
set -eu

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

LD="${LD:-ld}"
LEMMYC="${LEMMYC_BIN:-}"
if [ -z "$LEMMYC" ]; then
  if [ -x "./build/lemmyc2" ]; then
    LEMMYC="./build/lemmyc2"
  elif [ -x "./build/lemmyc3" ]; then
    LEMMYC="./build/lemmyc3"
  elif [ -x "./build/lemmyc1" ]; then
    LEMMYC="./build/lemmyc1"
  else
    echo "FAIL: no lemmyc binary found (build build/lemmyc2 first, or set LEMMYC_BIN)" >&2
    exit 1
  fi
fi

TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/lemmyc-fuzz-check.XXXXXX")"
trap 'rm -rf "$TMPDIR"' EXIT HUP INT TERM

mkdir -p build/fuzz

echo "[1/7] Checking Bootstrap-Lemmy constraints on lemmyc/fuzz.lemmy and lemmyc/fuzz/..."
if grep -rnE '^[[:space:]]*form[[:space:]]+[A-Za-z_]' lemmyc/fuzz.lemmy lemmyc/fuzz/*.lemmy >/dev/null 2>&1; then
  echo "FAIL: user-defined form declaration found in fuzzer sources" >&2
  exit 1
fi
if grep -rnE '\.[A-Za-z0-9_]+[[:space:]]*\+=' lemmyc/fuzz.lemmy lemmyc/fuzz/*.lemmy >/dev/null 2>&1; then
  echo "FAIL: field += found in fuzzer sources (Bootstrap-Lemmy restriction)" >&2
  exit 1
fi
if grep -rn 'lemmyd' lemmyc/fuzz.lemmy lemmyc/fuzz/*.lemmy >/dev/null 2>&1; then
  echo "FAIL: store daemon reference found in fuzzer sources" >&2
  exit 1
fi
echo "PASS: static checks clean"

compile_harness() {
  name="$1"
  src="$2"
  out_o="$TMPDIR/fuzz_${name}.o"
  out_bin="build/fuzz/fuzz_${name}"
  "$LEMMYC" --target=x86_64 --trust=mebro --standalone --coverage "$src" -o "$out_o"
  "$LD" -static "$out_o" -o "$out_bin"
}

echo "[2/7] Building coverage-instrumented native fuzz harnesses with $LEMMYC..."
compile_harness demo     lemmyc/fuzz/run_demo.lemmy     &
pid_demo=$!
compile_harness lemmyk   lemmyc/fuzz/run_lemmyk.lemmy   &
pid_lemmyk=$!
compile_harness frontend lemmyc/fuzz/run_frontend.lemmy &
pid_fe=$!
compile_harness pipeline lemmyc/fuzz/run_pipeline.lemmy &
pid_pipe=$!

wait "$pid_demo"
wait "$pid_lemmyk"
wait "$pid_fe"
wait "$pid_pipe"
echo "PASS: all 4 native coverage-instrumented fuzz harnesses built"

parse_metric() {
  line="$1"
  key="$2"
  printf '%s\n' "$line" | sed -n "s/.*${key}=\([0-9][0-9]*\).*/\1/p" | tail -n 1
}

echo "[3/7] Deterministic corpus replay across all committed seed corpora..."
for tgt in demo lemmyk frontend pipeline; do
  log="$TMPDIR/replay_${tgt}.log"
  if ! "build/fuzz/fuzz_${tgt}" --replay --seed-dir "lemmyc/fuzz/corpus/${tgt}" \
       --corpus "$TMPDIR/empty_${tgt}" --crashes "$TMPDIR/crashes_${tgt}" 2>"$log"; then
    echo "FAIL: corpus replay failed for ${tgt}" >&2
    cat "$log" >&2
    exit 1
  fi
  rep_line="$(grep 'REPLAY ' "$log" | tail -n 1)"
  edges="$(parse_metric "$rep_line" edges)"
  crashes="$(parse_metric "$rep_line" crashes)"
  timeouts="$(parse_metric "$rep_line" timeouts)"
  if [ -z "$edges" ] || [ "$edges" -le 0 ]; then
    echo "FAIL: ${tgt} replay reported 0 edges (coverage instrumentation inactive?)" >&2
    cat "$log" >&2
    exit 1
  fi
  if [ "${crashes:-1}" -ne 0 ] || [ "${timeouts:-1}" -ne 0 ]; then
    echo "FAIL: ${tgt} replay hit crash=${crashes} timeout=${timeouts}" >&2
    cat "$log" >&2
    exit 1
  fi
  echo "  PASS replay ${tgt}: ${rep_line}"
done

echo "[4/7] Live coverage-guided fuzz campaign on target_demo (6-byte \"LEMMY!\" ladder + minimization)..."
rm -rf build/fuzz/demo/corpus build/fuzz/demo/crashes
demo_log="$TMPDIR/live_demo.log"
"build/fuzz/fuzz_demo" \
  --seed-dir lemmyc/fuzz/corpus/demo \
  --corpus build/fuzz/demo/corpus \
  --crashes build/fuzz/demo/crashes \
  --runs 12000 \
  --seed 1 \
  --max-len 64 \
  --timeout-ms 500 \
  --stop-on-crash \
  2>"$demo_log"

init_line="$(grep 'INIT ' "$demo_log" | tail -n 1)"
done_line="$(grep 'DONE ' "$demo_log" | tail -n 1)"
init_edges="$(parse_metric "$init_line" edges)"
done_edges="$(parse_metric "$done_line" edges)"
done_new="$(parse_metric "$done_line" new)"
done_crashes="$(parse_metric "$done_line" crashes)"

echo "  ${init_line}"
echo "  ${done_line}"

if [ -z "$init_edges" ] || [ -z "$done_edges" ] || [ "$done_edges" -le "$init_edges" ]; then
  echo "FAIL: target_demo edge count did not strictly increase (${init_edges} -> ${done_edges})" >&2
  cat "$demo_log" >&2
  exit 1
fi
saved_demo_corpus="$(ls -1 build/fuzz/demo/corpus/id_* 2>/dev/null | wc -l | tr -d ' ')"
if [ "${done_new:-0}" -le 0 ] || [ "$saved_demo_corpus" -le 0 ]; then
  echo "FAIL: target_demo saved no coverage-increasing corpus examples (new=${done_new}, files=${saved_demo_corpus})" >&2
  cat "$demo_log" >&2
  exit 1
fi
if [ "${done_crashes:-0}" -le 0 ]; then
  echo "FAIL: target_demo failed to climb the 6-byte magic guard and catch the crash" >&2
  cat "$demo_log" >&2
  exit 1
fi
crash_file="$(ls -1 build/fuzz/demo/crashes/crash_sig* 2>/dev/null | head -n 1)"
if [ -z "$crash_file" ] || [ ! -f "$crash_file" ]; then
  echo "FAIL: expected crash_sig* reproducer in build/fuzz/demo/crashes/" >&2
  ls -la build/fuzz/demo/crashes/ >&2 || true
  exit 1
fi
crash_bytes="$(cat "$crash_file")"
crash_len="$(wc -c < "$crash_file" | tr -d ' ')"
if [ "$crash_len" -ne 6 ] || [ "$crash_bytes" != "LEMMY!" ]; then
  echo "FAIL: minimized reproducer expected 6-byte 'LEMMY!', got len=${crash_len} content='${crash_bytes}'" >&2
  exit 1
fi
echo "  PASS target_demo: edges ${init_edges}->${done_edges}, saved ${saved_demo_corpus} corpus examples, minimized crash $(basename "$crash_file")='LEMMY!'"

echo "[5/7] Verifying timeout detection (--timeout-ms) and reusable 'lemmyc --fuzz' CLI..."
cat > "$TMPDIR/target_timeout.lemmy" <<'EOF'
def fuzz_target(data : List[Nat]) → Int {
  if data.length ≥ 1 ∧ data[0] == 84 {
    var acc : Nat = 0
    for i in 0 .. 1000000000 {
      acc = acc + (i mod 7)
    }
    if acc == 999999999 { return 1 }
  }
  0
}
EOF
mkdir -p "$TMPDIR/tmo_seeds"
printf 'T' > "$TMPDIR/tmo_seeds/hang_seed"
tmo_log="$TMPDIR/tmo.log"
"$LEMMYC" --trust=mebro --fuzz "$TMPDIR/target_timeout.lemmy" \
  --seed-dir "$TMPDIR/tmo_seeds" \
  --corpus "$TMPDIR/tmo_corpus" \
  --crashes "$TMPDIR/tmo_crashes" \
  --runs 1 \
  --seed 1 \
  --timeout-ms 80 \
  2>"$tmo_log"
tmo_file="$(ls -1 "$TMPDIR/tmo_crashes"/timeout_* 2>/dev/null | head -n 1)"
if [ -z "$tmo_file" ] || [ ! -f "$tmo_file" ]; then
  echo "FAIL: timeout reproducer not caught/saved via lemmyc --fuzz" >&2
  cat "$tmo_log" >&2
  exit 1
fi
echo "  PASS timeout caught & saved: $(basename "$tmo_file") (len=$(wc -c < "$tmo_file" | tr -d ' '))"

cli_fuzz_log="$TMPDIR/cli_fuzz_demo.log"
"$LEMMYC" --trust=mebro --fuzz lemmyc/fuzz/target_demo.lemmy \
  --seed-dir lemmyc/fuzz/corpus/demo \
  --corpus "$TMPDIR/cli_demo_corpus" \
  --crashes "$TMPDIR/cli_demo_crashes" \
  --runs 12000 \
  --seed 7 \
  --max-len 64 \
  --timeout-ms 500 \
  --stop-on-crash \
  2>"$cli_fuzz_log"
cli_crash="$(ls -1 "$TMPDIR/cli_demo_crashes"/crash_sig* 2>/dev/null | head -n 1)"
if [ -z "$cli_crash" ] || [ "$(cat "$cli_crash")" != "LEMMY!" ]; then
  echo "FAIL: lemmyc --fuzz target_demo.lemmy failed to catch minimized 'LEMMY!'" >&2
  cat "$cli_fuzz_log" >&2
  exit 1
fi
echo "  PASS lemmyc --fuzz CLI end-to-end: $(grep 'DONE ' "$cli_fuzz_log" | tail -n 1)"

cat > "$TMPDIR/target_bytes_api.lemmy" <<'EOF'
def fuzz_target(data : Bytes) → Int {
  if data.length ≥ 3 {
    if data[0] == 79 {
      if data[1] == 75 {
        if data[2] == 33 {
          let _ = mem_load_u8(1)
          return 1
        }
      }
    }
  }
  0
}
EOF
bytes_log="$TMPDIR/bytes_api.log"
"$LEMMYC" --trust=mebro --fuzz "$TMPDIR/target_bytes_api.lemmy" \
  --corpus "$TMPDIR/bytes_corpus" \
  --crashes "$TMPDIR/bytes_crashes" \
  --runs 5000 \
  --seed 1 \
  --max-len 16 \
  --stop-on-crash \
  2>"$bytes_log"
bytes_crash="$(ls -1 "$TMPDIR/bytes_crashes"/crash_sig* 2>/dev/null | head -n 1)"
if [ -z "$bytes_crash" ] || [ "$(cat "$bytes_crash")" != "OK!" ]; then
  echo "FAIL: lemmyc --fuzz Bytes-typed target failed to catch minimized 'OK!'" >&2
  cat "$bytes_log" >&2
  exit 1
fi
echo "  PASS lemmyc --fuzz Bytes API: $(grep 'DONE ' "$bytes_log" | tail -n 1)"

echo "[6/7] Verifying fast --in-process mode on target_lemmyk..."
inproc_log="$TMPDIR/inproc_lemmyk.log"
"build/fuzz/fuzz_lemmyk" \
  --in-process \
  --seed-dir lemmyc/fuzz/corpus/lemmyk \
  --corpus "$TMPDIR/inproc_corpus" \
  --crashes "$TMPDIR/inproc_crashes" \
  --runs 100 \
  --seed 3 \
  --max-len 512 \
  2>"$inproc_log"
inproc_done="$(grep 'DONE ' "$inproc_log" | tail -n 1)"
inproc_crashes="$(parse_metric "$inproc_done" crashes)"
if [ "${inproc_crashes:-1}" -ne 0 ]; then
  echo "FAIL: --in-process lemmyk hit unexpected crash" >&2
  cat "$inproc_log" >&2
  exit 1
fi
echo "  PASS --in-process: ${inproc_done}"

echo "[7/7] Live coverage-guided fuzz smoke campaigns on lemmyk, frontend, and pipeline..."
run_smoke() {
  tgt="$1"
  runs="$2"
  time_s="$3"
  max_len="$4"
  tmo_ms="$5"
  rm -rf "build/fuzz/${tgt}/corpus" "build/fuzz/${tgt}/crashes"
  slog="$TMPDIR/smoke_${tgt}.log"
  "build/fuzz/fuzz_${tgt}" \
    --seed-dir "lemmyc/fuzz/corpus/${tgt}" \
    --corpus "build/fuzz/${tgt}/corpus" \
    --crashes "build/fuzz/${tgt}/crashes" \
    --runs "$runs" \
    --time "$time_s" \
    --seed 42 \
    --max-len "$max_len" \
    --timeout-ms "$tmo_ms" \
    2>"$slog"
  s_init="$(grep 'INIT ' "$slog" | tail -n 1)"
  s_done="$(grep 'DONE ' "$slog" | tail -n 1)"
  e0="$(parse_metric "$s_init" edges)"
  e1="$(parse_metric "$s_done" edges)"
  b0="$(parse_metric "$s_init" buckets)"
  b1="$(parse_metric "$s_done" buckets)"
  nw="$(parse_metric "$s_done" new)"
  cr="$(parse_metric "$s_done" crashes)"
  to="$(parse_metric "$s_done" timeouts)"
  nfiles="$(ls -1 "build/fuzz/${tgt}/corpus"/id_* 2>/dev/null | wc -l | tr -d ' ')"
  echo "  ${tgt}: edges ${e0}->${e1}, buckets ${b0}->${b1}, new=${nw} (files=${nfiles}), crashes=${cr}, timeouts=${to}"
  if [ "${cr:-1}" -ne 0 ] || [ "${to:-1}" -ne 0 ]; then
    echo "FAIL: ${tgt} smoke fuzz uncovered crash=${cr} timeout=${to}! Check build/fuzz/${tgt}/crashes/" >&2
    ls -la "build/fuzz/${tgt}/crashes/" >&2 || true
    cat "$slog" >&2
    exit 1
  fi
  if [ "${e1:-0}" -le "${e0:-0}" ] && [ "${b1:-0}" -le "${b0:-0}" ]; then
    echo "FAIL: ${tgt} smoke fuzz did not grow edges or buckets (${e0}->${e1}, ${b0}->${b1})" >&2
    cat "$slog" >&2
    exit 1
  fi
  if [ "${nw:-0}" -le 0 ] || [ "$nfiles" -le 0 ]; then
    echo "FAIL: ${tgt} smoke fuzz saved no new examples to build/fuzz/${tgt}/corpus/" >&2
    cat "$slog" >&2
    exit 1
  fi
}

run_smoke lemmyk   250 4 512  1000
run_smoke frontend 120 4 1024 1500
run_smoke pipeline 60  5 1024 2000

echo "ALL NATIVE FUZZER CHECKS PASSED!"
