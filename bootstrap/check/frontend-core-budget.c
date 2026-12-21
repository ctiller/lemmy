#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <sys/time.h>
#define LEM_NATIVE_LEXER
#define LEM_NATIVE_FRONTEND
#define main budget_main
#include "../lemmy0_driver.c"
#undef main
#define LEM_CHECK_CPU_US 100000
#include "cpu-budget.h"
