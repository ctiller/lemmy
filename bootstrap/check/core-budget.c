/* Exercise the actual seed's parser, validator, and C99 emitter under budget. */
#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <sys/time.h>
#define main budget_main
#include "../lemmy0_driver.c"
#undef main
#define LEM_CHECK_CPU_US 250000
#include "cpu-budget.h"
