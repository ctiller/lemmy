/* Test the emitted program under a host-allocation bound, then exercise the
   native frame storage API with nested lifetimes and interleaved allocations. */
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <sys/time.h>

static size_t heap_calls;
static void *counted_malloc(size_t n) { heap_calls++; return malloc(n); }
static void *counted_calloc(size_t n, size_t s) { heap_calls++; return calloc(n, s); }
static void *counted_realloc(void *p, size_t n) { heap_calls++; return realloc(p, n); }
#define malloc counted_malloc
#define calloc counted_calloc
#define realloc counted_realloc
#define main emitted_main
#include "../../build/_tmp_stack.c"
#undef main

static uint8_t *bytes_at(uint64_t p, size_t n) {
  C99Alloc *a = c99_find_alloc(p, n);
  assert(a && a->writable);
  return a->ptr + (size_t)(p - a->base);
}

static void storage_probe(void) {
  C99StackMark outer = c99_stack_mark(), inner, scratch;
  uint64_t parent = c99_stack_alloc(3u, 1u), empty, child, mapped, boxed, reuse;
  uint8_t *map_raw = (uint8_t *)calloc(1u, 64u);
  void *box_raw = calloc(1u, 16u), **owned = NULL;
  size_t owned_count = 0, owned_capacity = 0, before, i;
  assert(map_raw && box_raw);
  memcpy(bytes_at(parent, 3u), "abc", 3u);
  empty = c99_stack_alloc(0u, 64u);
  assert(empty && empty % 64u == 0 && c99_find_alloc(empty, 0u));
  assert(!c99_find_alloc(empty, 1u));
  inner = c99_stack_mark();
  child = c99_stack_alloc(200000u, 4096u);
  assert(child % 4096u == 0);
  memset(bytes_at(child, 200000u), 0xA5, 200000u);
  assert(!c99_find_alloc(child, 200001u));
  assert(!c99_find_alloc(child + 200000u, 1u));
  mapped = c99_next_addr(map_raw, 64u, 1u);
  c99_reg_alloc(mapped, map_raw, 64u, map_raw, 1, 1);
  bytes_at(mapped, 64u)[63] = 42;
  boxed = c99_next_addr(box_raw, 16u, 1u);
  c99_reg_alloc(boxed, (uint8_t *)box_raw, 16u, box_raw, 1, 0);
  c99_push_alloca(&owned, &owned_count, &owned_capacity, box_raw);
  c99_free_allocas(owned, owned_count);
  assert(!c99_find_alloc(boxed, 1u));
  assert(bytes_at(child, 200000u)[199999] == 0xA5);
  c99_stack_restore(inner);
  assert(!c99_find_alloc(child, 1u));
  assert(!memcmp(bytes_at(parent, 3u), "abc", 3u));
  assert(bytes_at(mapped, 64u)[63] == 42);

  /* Grow an unused chunk, then reuse it without allocating on the host.
     Reused bytes must be initialized just as fresh emitted allocas are. */
  scratch = c99_stack_mark();
  reuse = c99_stack_alloc(400000u, 8192u);
  assert(reuse % 8192u == 0);
  memset(bytes_at(reuse, 400000u), 0xFF, 400000u);
  c99_stack_restore(scratch);
  before = heap_calls;
  for (i = 0; i < 100u; i++) {
    size_t j;
    uint8_t *p;
    scratch = c99_stack_mark();
    reuse = c99_stack_alloc(400000u, 8192u);
    p = bytes_at(reuse, 400000u);
    for (j = 0; j < 400000u; j++) assert(!p[j]);
    p[0] = 99; p[399999] = 99;
    c99_stack_restore(scratch);
  }
  assert(heap_calls == before);
  assert(!memcmp(bytes_at(parent, 3u), "abc", 3u));
  c99_stack_restore(outer);
  assert(!c99_find_alloc(parent, 1u));
  assert(bytes_at(mapped, 64u)[63] == 42);
  c99_find_alloc(mapped, 64u)->live = 0;
  free(map_raw);
}

static int budget_main(int argc, char **argv) {
  int status = emitted_main(argc, argv);
  if (status != 42 || heap_calls > 128u) return 1;
  storage_probe();
  return 0;
}

#define LEM_CHECK_CPU_US 100000
#include "cpu-budget.h"
