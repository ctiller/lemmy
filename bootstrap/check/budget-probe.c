/* Exercise the shared watchdog with short limits, independently reaping a
   stalled child so a missing timer refutes a demand instead of hanging it. */
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int probe_mode;
static long probe_wall_us;

static int budget_main(int argc, char **argv) {
  int fds[2];
  char bytes[4096] = {0};
  (void)argc; (void)argv;
  if (probe_mode == 0) return 17;
  if (probe_mode == 1) {
    volatile unsigned count = 0;
    for (;;) count++;
  }
  if (pipe(fds) != 0) return 125;
  if (probe_mode == 2) {
    /* Keep the writer open: this read cannot return EOF. */
    return read(fds[0], bytes, 1) < 0 ? 126 : 127;
  }
  if (probe_mode == 3) {
    /* Keep the reader open: writing eventually blocks rather than SIGPIPE. */
    for (;;) if (write(fds[1], bytes, sizeof(bytes)) < 0) return 126;
  }
  /* Fill the pipe, then buffer one byte until exit-time stdio flushing. */
  if (fcntl(fds[1], F_SETFL, O_NONBLOCK) < 0) return 125;
  while (write(fds[1], bytes, sizeof(bytes)) > 0) { }
  if (errno != EAGAIN && errno != EWOULDBLOCK) return 125;
  if (fcntl(fds[1], F_SETFL, 0) < 0 || dup2(fds[1], STDOUT_FILENO) < 0 ||
      setvbuf(stdout, NULL, _IOFBF, 4096) != 0 || fputc('x', stdout) == EOF)
    return 125;
  return 17;
}

/* The CPU loop spends twenty times this budget and must not be stopped. */
#define LEM_CHECK_CPU_US 10000
#define LEM_CHECK_WALL_US probe_wall_us
#define main guarded_main
#include "cpu-budget.h"
#undef main

int main(int argc, char **argv) {
  struct timespec start, end;
  struct timespec tick = {0, 1000000};
  sigset_t blocked;
  pid_t child, waited;
  int status, stalled = 0;
  long elapsed, mode;
  char *tail;
  if (argc != 2) return 2;
  mode = strtol(argv[1], &tail, 10);
  if (*tail || mode < 0 || mode > 10) return 2;
  probe_mode = (int)(mode % 5);
  /* Modes 5..9 repeat the workloads with both timer signals inherited
     blocked. Mode 10 deliberately skips the child watchdog to test reaping. */
  if (mode >= 5 && (sigemptyset(&blocked) != 0 ||
      sigaddset(&blocked, SIGALRM) != 0 || sigaddset(&blocked, SIGPROF) != 0 ||
      sigprocmask(SIG_BLOCK, &blocked, NULL) != 0)) return 2;
  /* The CPU loop must run until its 200 ms wall limit: CPU time stops nothing.
     Blocking probes use 10 ms so testing that wall limit stays inexpensive. */
  probe_wall_us = probe_mode < 2 ? 200000 : 10000;
  if (clock_gettime(CLOCK_MONOTONIC, &start) != 0) return 2;
  child = fork();
  if (child < 0) return 2;
  /* The watchdog runs its program in a child of its own. One process group,
     set from both sides of the fork, lets the supervisor kill them together. */
  (void)setpgid(child, child);
  if (child == 0) {
    if (mode == 10) for (;;) pause();
    exit(guarded_main(argc, argv));
  }
  /* This test supervisor uses a monotonic deadline, independently of the
     signal mechanism under test. Its 1 ms tick is absent from real adapters. */
  for (;;) {
    waited = waitpid(child, &status, WNOHANG);
    if (waited < 0 && errno != EINTR) return 2;
    if (clock_gettime(CLOCK_MONOTONIC, &end) != 0) {
      (void)kill(-child, SIGKILL);
      while (waitpid(child, &status, 0) < 0 && errno == EINTR) { }
      return 2;
    }
    elapsed = (end.tv_sec - start.tv_sec) * 1000000L +
              (end.tv_nsec - start.tv_nsec) / 1000L;
    if (waited == child) break;
    if (elapsed >= 300000) {
      if (kill(-child, SIGKILL) != 0) return 2;
      do { waited = waitpid(child, &status, 0); } while (waited < 0 && errno == EINTR);
      if (waited != child) return 2;
      stalled = 1;
      break;
    }
    if (nanosleep(&tick, NULL) < 0 && errno != EINTR) {
      (void)kill(-child, SIGKILL);
      while (waitpid(child, &status, 0) < 0 && errno == EINTR) { }
      return 2;
    }
  }
  if (clock_gettime(CLOCK_MONOTONIC, &end) != 0) return 2;
  elapsed = (end.tv_sec - start.tv_sec) * 1000000L +
            (end.tv_nsec - start.tv_nsec) / 1000L;
  printf("%d %ld\n", stalled && WIFSIGNALED(status) && WTERMSIG(status) == SIGKILL ? -2 :
         WIFEXITED(status) ? WEXITSTATUS(status) :
         WIFSIGNALED(status) ? 128 + WTERMSIG(status) : -1, elapsed);
  return 0;
}
