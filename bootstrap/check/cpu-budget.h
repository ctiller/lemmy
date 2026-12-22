/* Included after the program's main has been renamed to budget_main.
   The program runs in a child whose wall timer stops it with exit 124; no
   other time limit applies. LEM_CHECK_CPU_US is a budget: however the child
   ends, if it and the processes it waited for used more CPU, its parent
   appends "<cpu us> <budget us> <command>" to build/over-budget, which
   `make check` lists when it ends. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef LEM_CHECK_WALL_US
#define LEM_CHECK_WALL_US 2000000
#endif

static void budget_wall_expired(int signal_number) {
  (void)signal_number;
  _Exit(124);
}

static int budget_timed(int argc, char **argv) {
  sigset_t wall_signal;
  struct itimerval wall = {{0, 0},
    {LEM_CHECK_WALL_US / 1000000, LEM_CHECK_WALL_US % 1000000}};
  if (signal(SIGALRM, budget_wall_expired) == SIG_ERR ||
      sigemptyset(&wall_signal) != 0 ||
      sigaddset(&wall_signal, SIGALRM) != 0 ||
      sigprocmask(SIG_UNBLOCK, &wall_signal, NULL) != 0 ||
      setitimer(ITIMER_REAL, &wall, NULL) != 0) return 125;
  /* Leave the timer armed through exit-time stdio flushing. */
  return budget_main(argc, argv);
}

/* CPU time of the children this process has waited for, and of theirs. */
static int budget_children_us(unsigned long *us) {
  struct rusage used;
  if (getrusage(RUSAGE_CHILDREN, &used) != 0) return -1;
  *us = (unsigned long)(used.ru_utime.tv_sec + used.ru_stime.tv_sec) * 1000000ul +
        (unsigned long)(used.ru_utime.tv_usec + used.ru_stime.tv_usec);
  return 0;
}

static void budget_report(int argc, char **argv, unsigned long us) {
  FILE *report;
  int i;
  if (us <= (unsigned long)(LEM_CHECK_CPU_US)) return;
  report = fopen("build/over-budget", "a");
  if (!report) return;
  fprintf(report, "%lu %lu", us, (unsigned long)(LEM_CHECK_CPU_US));
  for (i = 0; i < argc; i++) {
    const char *p;
    fputc(' ', report);
    for (p = argv[i]; *p; p++)
      fputc(((unsigned char)*p < 0x20u || *p == 0x7f) ? '?' : *p, report);
  }
  fputc('\n', report);
  fclose(report);
}

int main(int argc, char **argv) {
  unsigned long before, after;
  pid_t child, waited;
  int status;
  /* A shell that ran other commands may have become this process by exec:
     count only the child started here. An inherited SIG_IGN would reap that
     child before waitpid sees it. */
  if (budget_children_us(&before) != 0 ||
      signal(SIGCHLD, SIG_DFL) == SIG_ERR || (child = fork()) < 0) return 125;
  if (child == 0) exit(budget_timed(argc, argv));
  do { waited = waitpid(child, &status, 0); } while (waited < 0 && errno == EINTR);
  if (waited != child) return 125;
  if (budget_children_us(&after) == 0) budget_report(argc, argv, after - before);
  return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}
