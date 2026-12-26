#!/bin/sh
# The demand checks of `make check`. No check fails on CPU time: the output
# ends with every run that went over its CPU budget, whether or not a check
# failed. The first failing step skips the rest, as a make recipe would.
set -u
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"
: > build/over-budget
status=0
step() {
  test "$status" -eq 0 || return 0
  echo "$*"
  "$@" || status=$?
}
step ./build/lemmy0-scoped --check-demands --demand-file lemmyi/check/bootstrap_lists.demand
step ./build/lemmy0-scoped --check-demands --demand-file lemmyi/check/bootstrap_equality.demand
step ./build/lemmy0-front --check-demands --demand-file lemmyi/check/bootstrap_native_frontend.demand
step ./build/lemmy0-quick --check-demands --demand-file lemmyi/check/bootstrap_core_parameters.demand
for file in bootstrap_core_flow_growth bootstrap_core_instruction_storage bootstrap_core_arch_storage; do
  step env ASAN_OPTIONS=detect_leaks=0 ./build/lemmy0-sanitized --check-demands \
    --demand-file "lemmyi/check/$file.demand"
done
step ./build/lemmy0-tables --check-demands
step sh bootstrap/check/replay-negative.sh
awk -f bootstrap/check/over-budget.awk build/over-budget
exit "$status"
