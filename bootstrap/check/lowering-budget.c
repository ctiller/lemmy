/* The observer measures CPU consumed by the actual lowerer. A separate wall
   timeout catches blocked I/O without charging shared-host scheduling to it. */
#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <sys/time.h>
#define main lower_main
#include "../../build/lemmy1.c"
#undef main

static void budget_exceeded(int signal_number) {
  (void)signal_number;
  _Exit(124);
}

int main(int argc, char **argv) {
  struct itimerval budget = {{0, 0}, {0, 100000}};
  struct itimerval stopped = {{0, 0}, {0, 0}};
  int status;
  if (signal(SIGPROF, budget_exceeded) == SIG_ERR ||
      setitimer(ITIMER_PROF, &budget, NULL) != 0) return 125;
  status = lower_main(argc, argv);
  if (setitimer(ITIMER_PROF, &stopped, NULL) != 0) return 125;
  return status;
}
