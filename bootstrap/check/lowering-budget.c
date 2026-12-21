/* CPU time measures the actual lowerer; a separate wall timeout catches I/O. */
#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <sys/time.h>
#define main budget_main
#include "../../build/lemmy1.c"
#undef main
#define LEM_CHECK_CPU_US 100000
#include "cpu-budget.h"
