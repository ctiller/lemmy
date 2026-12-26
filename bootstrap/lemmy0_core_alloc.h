/* Allocation metadata for generated Core. Entries describe live byte storage;
   the registry and each frame's ownership list grow independently of the
   value arena. Dead entries can be reused after unmap or frame destruction. */
#ifndef LEMMY0_CORE_ALLOC_H
#define LEMMY0_CORE_ALLOC_H

#ifdef LEM_CORE_SHARDED
#ifdef LEM_CORE_SHARD_IMPL
#define C99_GLOBAL
#define C99_GLOBAL_INIT(v) = v
#define C99_SHARD_FN
#else
#define C99_GLOBAL extern
#define C99_GLOBAL_INIT(v)
#endif
#else
#define C99_GLOBAL static
#define C99_GLOBAL_INIT(v) = v
#define C99_SHARD_FN static inline
#endif

typedef struct {
  uint64_t base;
  uint8_t *ptr;
  size_t size;
  void *raw;
  int writable, is_mapped, live;
} C99Alloc;

C99_GLOBAL C99Alloc *c99_allocs;
C99_GLOBAL size_t c99_nallocs, c99_alloc_cap;
C99_GLOBAL size_t c99_alloc_free_min;
C99_GLOBAL uint64_t c99_vbase32 C99_GLOBAL_INIT(0x10000ULL);

#ifdef LEM_REPLAY_TEST
static inline void c99_replay_atomic_drop_range(uint64_t base, size_t sz);
#endif

static inline void c99_unreg_alloc(size_t idx) {
#ifdef LEM_REPLAY_TEST
  if (c99_allocs[idx].live && c99_allocs[idx].size > 0u) {
    c99_replay_atomic_drop_range(c99_allocs[idx].base, c99_allocs[idx].size);
  }
#endif
  c99_allocs[idx].live = 0;
  if (idx < c99_alloc_free_min) c99_alloc_free_min = idx;
}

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

#ifndef LEM_PTHREADS
/* Cache one-based registry indices: registry growth may move the array.
   Each hit rechecks the current entry, including after frame exit or unmap.
   Zero-byte lookups retain registry order at adjacent allocation boundaries.
   The last hit covers adjacent field accesses; a 2-way 4 KiB page cache
   covers large heap/mapped slabs; an 8B word cache covers sub-page stack
   allocas; a small range cache catches alternating colliding buffers.
   The pthread runtime keeps its existing synchronized registry path. */
C99_GLOBAL uint32_t c99_page_allocs[4096][2];
C99_GLOBAL uint32_t c99_hot_allocs[2048];
C99_GLOBAL size_t c99_last_alloc;
C99_GLOBAL size_t c99_recent_allocs[16], c99_recent_next;
static inline size_t c99_page_slot(uint64_t addr) {
  return (size_t)(((addr >> 12) ^ (addr >> 24)) & 4095u);
}
static inline size_t c99_hot_slot(uint64_t addr) {
  return (size_t)(((addr >> 3) ^ (addr >> 13)) & 2047u);
}
static inline void c99_page_cache_put(size_t pslot, size_t idx1) {
  if (idx1 <= UINT32_MAX) {
    uint32_t v = (uint32_t)idx1;
    if (c99_page_allocs[pslot][0] != v) {
      c99_page_allocs[pslot][1] = c99_page_allocs[pslot][0];
      c99_page_allocs[pslot][0] = v;
    }
  }
}
#endif

static inline int c99_try_reg_alloc_from(uint64_t base, uint8_t *ptr, size_t size,
                                         void *raw, int wr, int mapped,
                                         size_t start, size_t *index) {
  size_t i;
  if (!base || !ptr) return 0;
#ifdef LEM_FAST_MEM
  if (start < c99_alloc_free_min) start = c99_alloc_free_min;
#endif
  for (i = start; i < c99_nallocs; i++) if (!c99_allocs[i].live) break;
  if (i == c99_nallocs) {
    if (c99_nallocs == c99_alloc_cap) {
      C99Alloc *grown = (C99Alloc *)c99_try_grow(c99_allocs, &c99_alloc_cap, sizeof(*c99_allocs));
      if (!grown) return 0;
      c99_allocs = grown;
    }
    c99_nallocs++;
  }
#ifdef LEM_FAST_MEM
  if (start <= c99_alloc_free_min) c99_alloc_free_min = i + 1u;
#endif
  c99_allocs[i].base = base;
  c99_allocs[i].ptr = ptr;
  c99_allocs[i].size = size;
  c99_allocs[i].raw = raw;
  c99_allocs[i].writable = wr;
  c99_allocs[i].is_mapped = mapped;
  c99_allocs[i].live = 1;
#ifndef LEM_PTHREADS
  if (size) {
    size_t idx1 = i + 1u;
    c99_page_cache_put(c99_page_slot(base), idx1);
    if (idx1 <= UINT32_MAX) c99_hot_allocs[c99_hot_slot(base)] = (uint32_t)idx1;
    c99_last_alloc = idx1;
    if (mapped) c99_recent_allocs[c99_recent_next++ & 15u] = idx1;
  }
#endif
  if (index) *index = i;
  return 1;
}

static inline int c99_try_reg_alloc_at(uint64_t base, uint8_t *ptr, size_t size,
                                     void *raw, int wr, int mapped,
                                     size_t *index) {
  return c99_try_reg_alloc_from(base, ptr, size, raw, wr, mapped, 0u, index);
}

static inline int c99_try_reg_alloc(uint64_t base, uint8_t *ptr, size_t size,
                                  void *raw, int wr, int mapped) {
  return c99_try_reg_alloc_at(base, ptr, size, raw, wr, mapped, NULL);
}

static inline void c99_reg_alloc(uint64_t base, uint8_t *ptr, size_t size,
                                 void *raw, int wr, int mapped) {
  if (!c99_try_reg_alloc(base, ptr, size, raw, wr, mapped)) {
    fprintf(stderr, "lemmy0: cannot allocate Core storage\n");
    exit(2);
  }
}

static inline C99Alloc *c99_find_alloc(uint64_t addr, size_t sz) {
  size_t i;
#ifndef LEM_PTHREADS
  if (sz) {
    size_t pslot, hslot, cached;
    if (c99_last_alloc && c99_last_alloc <= c99_nallocs) {
      C99Alloc *a = &c99_allocs[c99_last_alloc - 1u];
      if (a->live && addr >= a->base && addr - a->base <= a->size &&
          sz <= a->size - (size_t)(addr - a->base)) return a;
    }
    pslot = c99_page_slot(addr);
    cached = (size_t)c99_page_allocs[pslot][0];
    if (cached && cached <= c99_nallocs) {
      C99Alloc *a = &c99_allocs[cached - 1u];
      if (a->live && addr >= a->base && addr - a->base <= a->size &&
          sz <= a->size - (size_t)(addr - a->base)) {
        c99_last_alloc = cached;
        return a;
      }
    }
    cached = (size_t)c99_page_allocs[pslot][1];
    if (cached && cached <= c99_nallocs) {
      C99Alloc *a = &c99_allocs[cached - 1u];
      if (a->live && addr >= a->base && addr - a->base <= a->size &&
          sz <= a->size - (size_t)(addr - a->base)) {
        c99_page_allocs[pslot][1] = c99_page_allocs[pslot][0];
        c99_page_allocs[pslot][0] = (uint32_t)cached;
        c99_last_alloc = cached;
        return a;
      }
    }
    hslot = c99_hot_slot(addr);
    cached = (size_t)c99_hot_allocs[hslot];
    if (cached && cached <= c99_nallocs) {
      C99Alloc *a = &c99_allocs[cached - 1u];
      if (a->live && addr >= a->base && addr - a->base <= a->size &&
          sz <= a->size - (size_t)(addr - a->base)) {
        c99_last_alloc = cached;
        return a;
      }
    }
    for (i = 0; i < 16u; i++) {
      size_t recent = c99_recent_allocs[i];
      if (recent && recent <= c99_nallocs) {
        C99Alloc *a = &c99_allocs[recent - 1u];
        if (a->live && addr >= a->base && addr - a->base <= a->size &&
            sz <= a->size - (size_t)(addr - a->base)) {
          c99_page_cache_put(pslot, recent);
          if (recent <= UINT32_MAX) c99_hot_allocs[hslot] = (uint32_t)recent;
          c99_last_alloc = recent;
          return a;
        }
      }
    }
    for (i = c99_nallocs; i > 0u; i--) {
      C99Alloc *a = &c99_allocs[i - 1u];
      if (a->live && addr >= a->base && addr - a->base <= a->size &&
          sz <= a->size - (size_t)(addr - a->base)) {
        c99_page_cache_put(pslot, i);
        if (i <= UINT32_MAX) c99_hot_allocs[hslot] = (uint32_t)i;
        c99_last_alloc = i;
        c99_recent_allocs[c99_recent_next++ & 15u] = i;
        return a;
      }
    }
    return NULL;
  }
#endif
  for (i = 0; i < c99_nallocs; i++) {
    C99Alloc *a = &c99_allocs[i];
    if (a->live && addr >= a->base && addr - a->base <= a->size &&
        sz <= a->size - (size_t)(addr - a->base)) {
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
#ifdef LEM_REPLAY_TEST
      if (c99_allocs[j].live && c99_allocs[j].raw == items[i]) c99_unreg_alloc(j);
#else
      if (c99_allocs[j].live && c99_allocs[j].raw == items[i]) c99_allocs[j].live = 0;
#endif
    free(items[i]);
  }
  free(items);
}

#ifndef LEM_PTHREADS
/* Native scalar frames nest synchronously. Their allocas share reusable byte
   chunks and an ownership stack, independent of boxed-value arena collection.
   Registry entries remain separate allocations: adjacency never widens bounds.
   A mark restores both storage and liveness, including after nested calls. */
typedef struct C99StackChunk {
  struct C99StackChunk *next;
  uint8_t *data;
  size_t capacity, used;
} C99StackChunk;

typedef struct {
  C99StackChunk *chunk;
  size_t used, entries;
} C99StackMark;

C99_GLOBAL C99StackChunk *c99_stack_chunks, *c99_stack_current;
C99_GLOBAL size_t *c99_stack_entries;
C99_GLOBAL size_t c99_stack_count, c99_stack_capacity;
C99_GLOBAL size_t c99_stack_free_min;

static inline C99StackMark c99_stack_mark(void) {
  C99StackMark mark;
  mark.chunk = c99_stack_current;
  mark.used = mark.chunk ? mark.chunk->used : 0u;
  mark.entries = c99_stack_count;
  return mark;
}

static inline void c99_stack_restore(C99StackMark mark) {
#if defined(LEM_FAST_MEM)
  if (C99_PW == 64ULL) {
    c99_stack_current = mark.chunk;
    if (mark.chunk) mark.chunk->used = mark.used;
    return;
  }
#endif
  while (c99_stack_count > mark.entries) {
    size_t idx = c99_stack_entries[--c99_stack_count];
    c99_unreg_alloc(idx);
    if (idx < c99_stack_free_min) c99_stack_free_min = idx;
  }
  c99_stack_current = mark.chunk;
  if (mark.chunk) mark.chunk->used = mark.used;
}

#if defined(LEM_CORE_SHARDED) && !defined(LEM_CORE_SHARD_IMPL)
extern uint64_t c99_stack_alloc(uint64_t size, uint64_t align);
#else
C99_SHARD_FN uint64_t c99_stack_alloc(uint64_t size, uint64_t align) {
  C99StackChunk *chunk = c99_stack_current;
  size_t bytes, needed, padding = 0, index;
  uint8_t *ptr;
  uint64_t base;
  if (size > SIZE_MAX || !align || align > SIZE_MAX ||
      (align & (align - 1u))) goto failure;
  bytes = size ? (size_t)size : 1u;
  if (bytes > SIZE_MAX - ((size_t)align - 1u)) goto failure;
  needed = bytes + (size_t)align - 1u;
  if (chunk)
    padding = (size_t)(-(uintptr_t)(chunk->data + chunk->used) &
                       (uintptr_t)(align - 1u));
  if (!chunk || padding > chunk->capacity - chunk->used ||
      bytes > chunk->capacity - chunk->used - padding) {
    C99StackChunk **next = chunk ? &chunk->next : &c99_stack_chunks;
    if (!*next) {
      *next = (C99StackChunk *)calloc(1u, sizeof(**next));
      if (!*next) goto failure;
    }
    chunk = *next;
    if (chunk->capacity < needed) {
      size_t capacity = chunk->capacity ? chunk->capacity : 65536u;
      uint8_t *grown;
      while (capacity < needed) {
        if (capacity > SIZE_MAX / 2u) { capacity = needed; break; }
        capacity *= 2u;
      }
      grown = (uint8_t *)realloc(chunk->data, capacity);
      if (!grown) goto failure;
      chunk->data = grown;
      chunk->capacity = capacity;
    }
    chunk->used = 0;
    c99_stack_current = chunk;
    padding = (size_t)(-(uintptr_t)chunk->data & (uintptr_t)(align - 1u));
  }
  ptr = chunk->data + chunk->used + padding;
  chunk->used += padding + bytes;
  memset(ptr, 0, (size_t)size);
#if defined(LEM_FAST_MEM)
  if (C99_PW == 64ULL) {
    (void)index; (void)base;
    return (uint64_t)(uintptr_t)ptr;
  }
#endif
  base = c99_next_addr(ptr, (size_t)size, (size_t)align);
  if (!c99_try_reg_alloc_from(base, ptr, (size_t)size, NULL, 1, 0,
                              c99_stack_free_min, &index))
    goto failure;
  c99_stack_free_min = index + 1u;
  if (c99_stack_count == c99_stack_capacity)
    c99_stack_entries = (size_t *)c99_grow(c99_stack_entries,
      &c99_stack_capacity, sizeof(*c99_stack_entries));
  c99_stack_entries[c99_stack_count++] = index;
  return base;
failure:
  fprintf(stderr, "lemmy0: cannot allocate Core stack storage\n");
  exit(2);
}
#endif

#if defined(LEM_PURE_NATIVE) && defined(LEM_CORE_SHARD_IMPL)
uint64_t c99_next_addr_fn(const void *p, size_t sz, size_t al) { return c99_next_addr(p, sz, al); }
void c99_reg_alloc_fn(uint64_t base, uint8_t *ptr, size_t size, void *raw, int writable, int is_mapped) {
  c99_reg_alloc(base, ptr, size, raw, writable, is_mapped);
}
C99StackMark c99_stack_mark_fn(void) { return c99_stack_mark(); }
void c99_stack_restore_fn(C99StackMark m) { c99_stack_restore(m); }
#endif
#endif

#endif
