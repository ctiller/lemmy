#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <sys/time.h>
#define main budget_main
#include "../../build/lemmy2-declaration-graph.c"
#undef main
#define LEM_CHECK_CPU_US 100000
#include "cpu-budget.h"
