/* Included after the program's main has been renamed to budget_main. */
#ifndef LEM_CHECK_WALL_US
#define LEM_CHECK_WALL_US 2000000
#endif

static void budget_exceeded(int signal_number) {
  (void)signal_number;
  _Exit(124);
}

int main(int argc, char **argv) {
  sigset_t watched;
  struct itimerval budget = {{0, 0},
    {LEM_CHECK_CPU_US / 1000000, LEM_CHECK_CPU_US % 1000000}};
  struct itimerval wall = {{0, 0},
    {LEM_CHECK_WALL_US / 1000000, LEM_CHECK_WALL_US % 1000000}};
  if (signal(SIGPROF, budget_exceeded) == SIG_ERR ||
      signal(SIGALRM, budget_exceeded) == SIG_ERR ||
      sigemptyset(&watched) != 0 ||
      sigaddset(&watched, SIGPROF) != 0 ||
      sigaddset(&watched, SIGALRM) != 0 ||
      sigprocmask(SIG_UNBLOCK, &watched, NULL) != 0 ||
      setitimer(ITIMER_PROF, &budget, NULL) != 0 ||
      setitimer(ITIMER_REAL, &wall, NULL) != 0) return 125;
  /* Leave both timers armed through exit-time stdio flushing. */
  return budget_main(argc, argv);
}
