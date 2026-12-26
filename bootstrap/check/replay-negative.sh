#!/bin/sh
# Negative checks for single-thread differential replay:
# 1. Deliberate witness-search exhaustion (0 candidates) fails CI as inconclusive,
#    saves a replayable failure record outside .lemmy/evidence, and replays offline
#    without a new draw or rerunning either runner.
# 2. Mutating captured descriptor 99 -> 98 independently on host and C99 fails as
#    inconclusive (no witness found) and replays offline as Inconclusive.
# 3. Mutating captured write count 2 -> 1 (with 2 bytes) independently on host and
#    C99 fails as refuted (contradicts every tape) and replays offline as Refuted.
# 4. Combining a refuted capture on one runner with an inconclusive capture on the
#    other gives Refuted precedence in both directions (exit 1, no [INCONCLUSIVE]).
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"

BIN="${LEMMY0_BIN:-./build/lemmy0-tables}"
DEMAND="lemmyi/check/c99_refinement.demand"

if ! grep -q '@observe_host' "$DEMAND"; then
  echo "replay-negative: replay contract missing from $DEMAND" >&2
  exit 1
fi

TMPDIR="build/_tmp_replay_neg_$$"
mkdir -p "$TMPDIR"
cleanup() {
  rm -rf "$TMPDIR"
}
trap cleanup EXIT

FD99_LINE=$(awk '/^demand /{d=NR} /%f\(99,/{print d; exit}' "$DEMAND")
if [ -z "$FD99_LINE" ]; then
  echo "replay-negative: could not locate fd 99 demand in $DEMAND" >&2
  exit 1
fi

check_case() {
  name="$1"
  expect_rc="$2"
  expect_tag="$3"
  expect_runner="$4"
  expect_replayed="$5"
  shift 5

  cdir="$TMPDIR/$name"
  mkdir -p "$cdir"
  outf="$cdir/out.txt"
  errf="$cdir/err.txt"

  set +e
  LEM_REPLAY_FAIL_DIR="$cdir" "$BIN" "$@" >"$outf" 2>"$errf"
  rc=$?
  set -e

  if [ "$rc" -ne "$expect_rc" ]; then
    echo "replay-negative[$name]: expected exit $expect_rc, got $rc" >&2
    cat "$outf" >&2
    cat "$errf" >&2
    exit 1
  fi
  if ! grep -q "$expect_tag" "$errf"; then
    echo "replay-negative[$name]: missing '$expect_tag' in stderr" >&2
    cat "$errf" >&2
    exit 1
  fi
  if [ "$expect_rc" -eq 2 ] && grep -q 'refuted' "$errf"; then
    echo "replay-negative[$name]: inconclusive case wrongly reported refuted" >&2
    cat "$errf" >&2
    exit 1
  fi
  if [ "$expect_rc" -eq 1 ] && grep -q '\[INCONCLUSIVE\]' "$errf" "$outf"; then
    echo "replay-negative[$name]: refuted case wrongly reported inconclusive" >&2
    cat "$outf" >&2
    cat "$errf" >&2
    exit 1
  fi
  if [ -n "$expect_runner" ] && ! grep -q "runner=$expect_runner" "$errf"; then
    echo "replay-negative[$name]: missing runner=$expect_runner in stderr" >&2
    cat "$errf" >&2
    exit 1
  fi

  art=""
  art_count=0
  for f in "$cdir"/*.lmfr; do
    if [ -f "$f" ]; then
      art="$f"
      art_count=$((art_count + 1))
    fi
  done
  if [ "$art_count" -ne 1 ]; then
    echo "replay-negative[$name]: expected 1 saved failure artifact, found $art_count" >&2
    exit 1
  fi

  # Offline replay of the saved failure record (no new draw, zero runner calls)
  repf="$cdir/replay.txt"
  "$BIN" --replay-saved "$art" >"$repf"
  if ! grep -q "saved=$expect_replayed replayed=$expect_replayed runner_calls=0" "$repf"; then
    echo "replay-negative[$name]: offline replay did not reproduce $expect_replayed with runner_calls=0" >&2
    cat "$repf" >&2
    exit 1
  fi
  if [ "$name" = "exhaustion_0" ] && ! grep -q "candidates=0" "$repf"; then
    echo "replay-negative[$name]: exhaustion record should have candidates=0" >&2
    cat "$repf" >&2
    exit 1
  fi
  echo "  [PASS] replay-negative: $name (exit=$rc, offline=$expect_replayed)"
}

echo "Running replay negative checks..."
check_case "exhaustion_0" 2 '\[INCONCLUSIVE\]' "host" "Inconclusive" \
  --check-demands --demand-file "$DEMAND" --demand-line "$FD99_LINE" --samples 1 \
  --replay-attempts-override=0

check_case "host_fd_99_to_98" 2 '\[INCONCLUSIVE\]' "host" "Inconclusive" \
  --check-demands --demand-file "$DEMAND" --demand-line "$FD99_LINE" --samples 1 \
  --replay-mutate-host-fd 99:98

check_case "c99_fd_99_to_98" 2 '\[INCONCLUSIVE\]' "c99" "Inconclusive" \
  --check-demands --demand-file "$DEMAND" --demand-line "$FD99_LINE" --samples 1 \
  --replay-mutate-c99-fd 99:98

check_case "host_write_rc_2_to_1" 1 '\[REFUTED\]' "host" "Refuted" \
  --check-demands --demand-file "$DEMAND" --demand-line "$FD99_LINE" --samples 1 \
  --replay-mutate-host-write-rc 99:2:1

check_case "c99_write_rc_2_to_1" 1 '\[REFUTED\]' "c99" "Refuted" \
  --check-demands --demand-file "$DEMAND" --demand-line "$FD99_LINE" --samples 1 \
  --replay-mutate-c99-write-rc 99:2:1

check_case "mixed_host_refuted_c99_inc" 1 '\[REFUTED\]' "host" "Refuted" \
  --check-demands --demand-file "$DEMAND" --demand-line "$FD99_LINE" --samples 1 \
  --replay-mutate-host-write-rc 99:2:1 --replay-mutate-c99-fd 99:98

check_case "mixed_c99_refuted_host_inc" 1 '\[REFUTED\]' "c99" "Refuted" \
  --check-demands --demand-file "$DEMAND" --demand-line "$FD99_LINE" --samples 1 \
  --replay-mutate-c99-write-rc 99:2:1 --replay-mutate-host-fd 99:98

echo "All 7 replay negative checks passed."
