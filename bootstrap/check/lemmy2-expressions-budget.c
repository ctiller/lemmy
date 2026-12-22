#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <sys/time.h>
#define main budget_main
#include "../../build/lemmy2-expressions.c"
#undef main
#define LEM_CHECK_CPU_US 500000
#define LEM_CHECK_WALL_US 900000
#include "cpu-budget.h"
