/* Allocation metadata for generated Core. Entries describe live byte storage;
   the registry and each frame's ownership list grow independently of the
   value arena. Dead entries can be reused after unmap or frame destruction. */
#ifndef LEMMY0_CORE_ALLOC_H
#define LEMMY0_CORE_ALLOC_H

typedef struct {
  uint64_t base;
  uint8_t *ptr;
  size_t size;
  void *raw;
  int writable, is_mapped, live;
} C99Alloc;

static C99Alloc *c99_allocs;
static size_t c99_nallocs, c99_alloc_cap;
static uint64_t c99_vbase32 = 0x10000ULL;

static inline void *c99_try_grow(void *old, size_t *capacity, size_t item_size) {
  size_t next = *capacity ? *capacity * 2u : 32u;
  void *p;
  if (next < *capacity || next > SIZE_MAX / item_size) return NULL;
  p = realloc(old, next * item_size);
  if (!p) return NULL;
  *capacity = next;
  return p;
}

static inline void *c99_grow(void *old, size_t *capacity, size_t item_size) {
  void *p = c99_try_grow(old, capacity, item_size);
  if (!p) {
    fprintf(stderr, "lemmy0: out of memory tracking Core allocations\n");
    exit(2);
  }
  return p;
}

static inline uint64_t c99_next_addr(const void *aligned_p, size_t sz, size_t al) {
  if (C99_PW == 32ULL) {
    uint64_t mal = al > 8u ? (uint64_t)al : 8ULL;
    uint64_t vb;
    if (mal > 0x100000000ULL) return 0;
    vb = (c99_vbase32 + mal - 1ULL) & ~(mal - 1ULL);
    if (vb >= 0x100000000ULL || (uint64_t)sz > 0x100000000ULL - vb) return 0;
    c99_vbase32 = vb + (sz ? (uint64_t)sz : 1ULL) + 64ULL;
    return vb;
  }
  return (uint64_t)(uintptr_t)aligned_p;
}

static inline int c99_try_reg_alloc(uint64_t base, uint8_t *ptr, size_t size,
                                  void *raw, int wr, int mapped) {
  size_t i;
  if (!base || !ptr) return 0;
  for (i = 0; i < c99_nallocs; i++) if (!c99_allocs[i].live) break;
  if (i == c99_nallocs) {
    if (c99_nallocs == c99_alloc_cap) {
      C99Alloc *grown = (C99Alloc *)c99_try_grow(c99_allocs, &c99_alloc_cap, sizeof(*c99_allocs));
      if (!grown) return 0;
      c99_allocs = grown;
    }
    c99_nallocs++;
  }
  c99_allocs[i].base = base;
  c99_allocs[i].ptr = ptr;
  c99_allocs[i].size = size;
  c99_allocs[i].raw = raw;
  c99_allocs[i].writable = wr;
  c99_allocs[i].is_mapped = mapped;
  c99_allocs[i].live = 1;
  return 1;
}

static inline void c99_reg_alloc(uint64_t base, uint8_t *ptr, size_t size,
                                 void *raw, int wr, int mapped) {
  if (!c99_try_reg_alloc(base, ptr, size, raw, wr, mapped)) {
    fprintf(stderr, "lemmy0: cannot allocate Core storage\n");
    exit(2);
  }
}

#ifndef LEM_PTHREADS
/* Cache one-based registry indices: registry growth may move the array.
   Each hit rechecks the current entry, including after frame exit or unmap.
   Zero-byte lookups retain registry order at adjacent allocation boundaries.
   The pthread runtime keeps its existing synchronized registry path. */
static size_t c99_hot_allocs[128];
#endif

static inline C99Alloc *c99_find_alloc(uint64_t addr, size_t sz) {
  size_t i;
#ifndef LEM_PTHREADS
  size_t slot = (size_t)(((addr >> 3) ^ (addr >> 10)) & 127u);
  size_t cached = c99_hot_allocs[slot];
  if (sz && cached && cached <= c99_nallocs) {
    C99Alloc *a = &c99_allocs[cached - 1u];
    if (a->live && addr >= a->base && addr - a->base <= a->size &&
        sz <= a->size - (size_t)(addr - a->base)) return a;
  }
#endif
  for (i = 0; i < c99_nallocs; i++) {
    C99Alloc *a = &c99_allocs[i];
    if (a->live && addr >= a->base && addr - a->base <= a->size &&
        sz <= a->size - (size_t)(addr - a->base)) {
#ifndef LEM_PTHREADS
      if (sz) c99_hot_allocs[slot] = i + 1u;
#endif
      return a;
    }
  }
  return NULL;
}

static inline void c99_push_alloca(void ***items, size_t *count, size_t *capacity,
                                   void *raw) {
  if (*count == *capacity)
    *items = (void **)c99_grow(*items, capacity, sizeof(**items));
  (*items)[(*count)++] = raw;
}

static inline void c99_free_allocas(void **items, size_t count) {
  size_t i, j;
  for (i = 0; i < count; i++) {
    for (j = 0; j < c99_nallocs; j++)
      if (c99_allocs[j].live && c99_allocs[j].raw == items[i]) c99_allocs[j].live = 0;
    free(items[i]);
  }
  free(items);
}

#endif
