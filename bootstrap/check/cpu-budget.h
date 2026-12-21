/* Included after the program's main has been renamed to budget_main. */
static void budget_exceeded(int signal_number) {
  (void)signal_number;
  _Exit(124);
}

int main(int argc, char **argv) {
  struct itimerval budget = {{0, 0}, {0, LEM_CHECK_CPU_US}};
  struct itimerval stopped = {{0, 0}, {0, 0}};
  int status;
  if (signal(SIGPROF, budget_exceeded) == SIG_ERR ||
      setitimer(ITIMER_PROF, &budget, NULL) != 0) return 125;
  status = budget_main(argc, argv);
  if (setitimer(ITIMER_PROF, &stopped, NULL) != 0) return 125;
  return status;
}
