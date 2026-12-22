# Watchdog self-checks fail on elapsed time outside the wall-clock timeout

`docs/spec/08-codebase-and-bootstrap.md` §8.4.4 states that the programs
wrapped by `bootstrap/check/` each have a CPU budget and a wall-clock
timeout, that "nothing else the gates run is budgeted or timed", and that
"The timeout stops a hung run and is the only time limit that fails a
check."

`lemmyi/check/bootstrap_budgets.demand` contradicts both statements:

* All seven demands enforce wall-clock elapsed-time limits
  (`observed.2 < 100000`, `200000 ≤ observed.2 < 300000`, or
  `300000 ≤ observed.2 < 500000`) independently of whether the
  `bootstrap/check/cpu-budget.h` wall-clock timeout fires. In a probe that
  inserted a 120 ms `nanosleep` into `budget-probe` mode 0 (whose wall
  timeout is 200 ms), `budget-probe 0` completed normally with `17 121136`
  without tripping the timeout, and `lemmyi/check/bootstrap_budgets.demand:8`
  still failed (`closed demand refuted`, exit 1).
* Mode 10 (`lemmyi/check/bootstrap_budgets.demand:40`) skips
  `bootstrap/check/cpu-budget.h` entirely (`if (mode == 10) for (;;) pause();`
  in `bootstrap/check/budget-probe.c`), yet is timed by the supervisor's
  300 ms monotonic `SIGKILL` deadline and the demand's 300–500 ms window.

Candidate options:

* Qualify `docs/spec/08-codebase-and-bootstrap.md` §8.4.4 to exempt the
  watchdog self-check (`lemmyi/check/bootstrap_budgets.demand` and its
  supervisor in `bootstrap/check/budget-probe.c`) from those two sentences.
* Remove the separate elapsed-time failure limits from
  `lemmyi/check/bootstrap_budgets.demand` if the wall-clock timeout is truly
  the only time limit permitted to fail a check.
