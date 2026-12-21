/* Observe generated Core storage lookups with persistent allocations, cache
   collisions, registry relocation, dead entries, reuse and zero-byte bounds. */
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <stdint.h>
#include <stdlib.h>
#include <signal.h>
#include <sys/time.h>
#define main emitted_main
#include "../../build/_tmp_lookup.c"
#undef main

static C99Alloc *linear_lookup(uint64_t address, size_t size) {
  size_t i;
  for (i = 0; i < c99_nallocs; i++) {
    C99Alloc *a = &c99_allocs[i];
    if (a->live && address >= a->base && address - a->base <= a->size &&
        size <= a->size - (size_t)(address - a->base)) return a;
  }
  return NULL;
}

static void lookup_probe(void) {
  static uint8_t prefix[4096], buffers[2][8192], edge[32];
  const uint64_t first = UINT64_C(0x20000000), second = UINT64_C(0x30000000);
  size_t a, b, i, before, edge_a, edge_b;
  C99StackMark frame;
  uint64_t local;
  assert(c99_try_reg_alloc_at(first, buffers[0], sizeof(buffers[0]), NULL, 1, 0, &a));
  assert(c99_try_reg_alloc_at(second, buffers[1], sizeof(buffers[1]), NULL, 0, 0, &b));
  assert(c99_find_alloc(first, 8u) == &c99_allocs[a]);
  assert(c99_find_alloc(second, 8u) == &c99_allocs[b]);
  /* Relocate the registry after warming both entries. */
  before = c99_alloc_cap;
  for (i = 0; i < sizeof(prefix); i++)
    c99_reg_alloc(UINT64_C(0x10000000) + i*16u, &prefix[i], 1u, NULL, 1, 0);
  assert(c99_alloc_cap > before);
  assert(c99_find_alloc(first+16u, 8u) == &c99_allocs[a]);
  assert(c99_find_alloc(second+16u, 8u) == &c99_allocs[b]);
  /* Reuse the warmed entries with new bounds and permissions. */
  c99_allocs[a].live = 0;
  assert(!c99_find_alloc(first, 8u));
  assert(c99_try_reg_alloc_at(first, buffers[0], 16u, NULL, 0, 0, NULL));
  assert(c99_find_alloc(first, 16u) == linear_lookup(first, 16u));
  assert(!c99_find_alloc(first+16u, 1u));
  assert(!c99_find_alloc(first, 17u));
  assert(!c99_find_alloc(first, 8u)->writable);
  c99_allocs[a].live = 0;
  c99_allocs[b].live = 0;
  /* Live buffers at the end of a large registry force the uncached fallback
     to inspect the persistent prefix. Addresses collide for every offset. */
  c99_reg_alloc(first, buffers[0], sizeof(buffers[0]), NULL, 1, 0);
  c99_reg_alloc(second, buffers[1], sizeof(buffers[1]), NULL, 0, 0);
  /* Fill those reused early slots and move the two buffers to appended rows. */
  c99_allocs[a].base = UINT64_C(0x08000000);
  c99_allocs[b].base = UINT64_C(0x09000000);
  assert(c99_try_reg_alloc_at(first, buffers[0], sizeof(buffers[0]), NULL, 1, 0, &a));
  assert(c99_try_reg_alloc_at(second, buffers[1], sizeof(buffers[1]), NULL, 0, 0, &b));
  for (i = 0; i < 131072u; i++) {
    size_t offset = (i & 1023u)*8u;
    C99Alloc *x = c99_find_alloc(first+offset, 8u);
    C99Alloc *y = c99_find_alloc(second+offset, 8u);
    assert(x == &c99_allocs[a] && x->writable && x->ptr == buffers[0]);
    assert(y == &c99_allocs[b] && !y->writable && y->ptr == buffers[1]);
  }
  /* Zero-byte boundary lookups must keep registry order after a later
     adjacent allocation has been cached by a nonempty lookup. */
  assert(c99_try_reg_alloc_at(UINT64_C(0x40000000), edge, 16u, NULL, 0, 0, &edge_a));
  assert(c99_try_reg_alloc_at(UINT64_C(0x40000010), edge+16u, 16u, NULL, 1, 0, &edge_b));
  assert(c99_find_alloc(UINT64_C(0x40000010), 1u) == &c99_allocs[edge_b]);
  assert(c99_find_alloc(UINT64_C(0x40000010), 0u) == &c99_allocs[edge_a]);
  for (i = 0; i < 40u; i++) {
    uint64_t address = UINT64_C(0x40000000) + i;
    assert(c99_find_alloc(address, 0u) == linear_lookup(address, 0u));
    assert(c99_find_alloc(address, 1u) == linear_lookup(address, 1u));
    assert(c99_find_alloc(address, 17u) == linear_lookup(address, 17u));
  }
  frame = c99_stack_mark();
  local = c99_stack_alloc(8u, 8u);
  assert(c99_find_alloc(local, 8u));
  c99_stack_restore(frame);
  assert(!c99_find_alloc(local, 8u));
}

static int budget_main(int argc, char **argv) {
  if (emitted_main(argc, argv) != 42) return 1;
  lookup_probe();
  return 0;
}
#define LEM_CHECK_CPU_US 100000
#include "cpu-budget.h"
