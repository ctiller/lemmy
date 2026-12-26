/* Scalar C99 operations for checked Core, with unsigned wrapping arithmetic.
   Other types and operators retain the compiled demand implementation. */
#ifndef LEMMY0_CORE_SCALAR_H
#define LEMMY0_CORE_SCALAR_H

#ifndef C99_STUCK
#define C99_STUCK(why) do { fprintf(stderr, "STATUS: Stuck(%s)\n", (why)); exit(126); } while (0)
#endif
#ifndef C99_TRAP
#define C99_TRAP() do { fprintf(stderr, "STATUS: Trapped\n"); exit(134); } while (0)
#endif
#ifndef C99_DEADLOCK
#define C99_DEADLOCK() do { fprintf(stderr, "STATUS: Deadlocked\n"); exit(125); } while (0)
#endif

static inline uint64_t c99_scalar_mask(uint64_t width) {
  return width == 64u ? UINT64_MAX : (UINT64_C(1) << width) - 1u;
}

static inline int64_t c99_s32(uint64_t u) {
  uint64_t v = u & 0xFFFFFFFFULL;
  return (v & 0x80000000ULL) ? -(int64_t)(0x100000000ULL - v) : (int64_t)v;
}

static inline int64_t c99_s64(uint64_t u) {
  if (u <= (uint64_t)INT64_MAX) return (int64_t)u;
  return -(int64_t)(UINT64_MAX - u) - 1;
}

#ifndef LEM_PURE_NATIVE
static inline uint64_t c99_scalar_value(LemVal value) {
  return lem_big_to_u64(value.v.en->args[1].v.big);
}
#endif

#if defined(LEM_CORE_SHARDED) && !defined(LEM_CORE_SHARD_IMPL)
extern uint64_t c99_native_bin(unsigned op, uint64_t width, uint64_t x, uint64_t y);
extern uint64_t c99_native_bswap(uint64_t width, uint64_t x);
#else
C99_SHARD_FN uint64_t c99_native_bin(unsigned op, uint64_t width, uint64_t x, uint64_t y) {
  uint64_t value;
  switch (op) {
  case 0: value = x + y; break;
  case 1: value = x - y; break;
  case 2: value = x * y; break;
  case 3: value = x & y; break;
  case 4: value = x | y; break;
  case 5: value = x ^ y; break;
  case 6: case 7:
    if (!y) { C99_STUCK("int_arith_requires"); }
    value = op == 6 ? x / y : x % y;
    break;
  case 8: case 9:
    if (y >= width) { C99_STUCK("int_arith_requires"); }
    value = op == 8 ? x << y : x >> y;
    break;
  case 10: case 11: {
    uint64_t sh = y % width;
    value = op == 10 ? x << sh : x >> sh;
    break;
  }
  default: abort();
  }
  return value & c99_scalar_mask(width);
}

C99_SHARD_FN uint64_t c99_native_bswap(uint64_t width, uint64_t x) {
  switch (width) {
  case 16u:
    return ((x & UINT64_C(0x00FF)) << 8u) | ((x & UINT64_C(0xFF00)) >> 8u);
  case 32u:
    return ((x & UINT64_C(0x000000FF)) << 24u) |
           ((x & UINT64_C(0x0000FF00)) << 8u) |
           ((x & UINT64_C(0x00FF0000)) >> 8u) |
           ((x & UINT64_C(0xFF000000)) >> 24u);
  case 64u:
    return ((x & UINT64_C(0x00000000000000FF)) << 56u) |
           ((x & UINT64_C(0x000000000000FF00)) << 40u) |
           ((x & UINT64_C(0x0000000000FF0000)) << 24u) |
           ((x & UINT64_C(0x00000000FF000000)) << 8u) |
           ((x & UINT64_C(0x000000FF00000000)) >> 8u) |
           ((x & UINT64_C(0x0000FF0000000000)) >> 24u) |
           ((x & UINT64_C(0x00FF000000000000)) >> 40u) |
           ((x & UINT64_C(0xFF00000000000000)) >> 56u);
  default: abort();
  }
}
#endif

#ifndef LEM_PURE_NATIVE
static inline LemVal c99_scalar_bin(unsigned op, uint64_t width, LemVal a, LemVal b) {
  return c99_bits(width, c99_native_bin(op, width, c99_scalar_value(a), c99_scalar_value(b)));
}

static inline LemVal c99_scalar_bswap(uint64_t width, LemVal a) {
  return c99_bits(width, c99_native_bswap(width, c99_scalar_value(a)));
}
#endif

static inline uint64_t c99_native_cmp(unsigned op, uint64_t width, uint64_t x, uint64_t y) {
  int result;
  if (op >= 6u) {
    uint64_t sign = UINT64_C(1) << (width - 1u);
    x ^= sign; y ^= sign; op -= 4u;
  }
  switch (op) {
  case 0: result = x == y; break;
  case 1: result = x != y; break;
  case 2: result = x < y; break;
  case 3: result = x <= y; break;
  case 4: result = x > y; break;
  case 5: result = x >= y; break;
  default: abort();
  }
  return (uint64_t)result;
}

#ifndef LEM_PURE_NATIVE
static inline LemVal c99_scalar_cmp(unsigned op, uint64_t width, LemVal a, LemVal b) {
  return c99_bits(1u, c99_native_cmp(op, width, c99_scalar_value(a), c99_scalar_value(b)));
}
#endif

#if (defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__) || \
    defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(__aarch64__)
#define C99_HOST_LE 1
#else
#define C99_HOST_LE 0
#endif

static inline uint64_t c99_native_load(uint64_t addr, uint64_t width, uint64_t align) {
  size_t size = (size_t)((width + 7u) / 8u), i;
  uint64_t value = 0;
  const uint8_t *bytes;
#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)
  if (C99_PW == 64ULL) {
    (void)align;
    bytes = (const uint8_t *)(uintptr_t)addr;
  } else
#endif
  {
    C99Alloc *allocation;
    if (align > 1u && addr % align) {
      C99_STUCK("misaligned_or_oob_load");
    }
    allocation = c99_find_alloc(addr, size);
    if (!allocation) { C99_STUCK("oob_read"); }
    bytes = allocation->ptr + (size_t)(addr - allocation->base);
  }
#if C99_HOST_LE
  (void)i;
  if (size == 8u) {
    memcpy(&value, bytes, 8u);
  } else if (size == 4u) {
    uint32_t v32;
    memcpy(&v32, bytes, 4u);
    value = (uint64_t)v32;
  } else if (size == 2u) {
    uint16_t v16;
    memcpy(&v16, bytes, 2u);
    value = (uint64_t)v16;
  } else if (size == 1u) {
    value = (uint64_t)bytes[0];
  } else {
    memcpy(&value, bytes, size);
  }
#else
  /* Fixed scalar widths avoid a byte-loop branch for every compiler word. */
  switch (size) {
  case 1: value = bytes[0]; break;
  case 2: value = (uint64_t)bytes[0] | ((uint64_t)bytes[1] << 8u); break;
  case 4:
    value = (uint64_t)bytes[0] | ((uint64_t)bytes[1] << 8u) |
      ((uint64_t)bytes[2] << 16u) | ((uint64_t)bytes[3] << 24u);
    break;
  case 8:
    value = (uint64_t)bytes[0] | ((uint64_t)bytes[1] << 8u) |
      ((uint64_t)bytes[2] << 16u) | ((uint64_t)bytes[3] << 24u) |
      ((uint64_t)bytes[4] << 32u) | ((uint64_t)bytes[5] << 40u) |
      ((uint64_t)bytes[6] << 48u) | ((uint64_t)bytes[7] << 56u);
    break;
  default:
    for (i = 0; i < size; i++) value |= (uint64_t)bytes[i] << (8u * i);
  }
#endif
  return value & c99_scalar_mask(width);
}

#ifndef LEM_PURE_NATIVE
static inline void c99_scalar_load(uint64_t addr, uint64_t width, uint64_t align, LemVal *out) {
  *out = c99_bits(width, c99_native_load(addr, width, align));
}
#endif

static inline void c99_native_store(uint64_t addr, uint64_t width, uint64_t align, uint64_t value) {
  size_t size = (size_t)((width + 7u) / 8u), i;
  uint64_t bits = value & c99_scalar_mask(width);
  uint8_t *bytes;
#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)
  if (C99_PW == 64ULL) {
    (void)align;
    bytes = (uint8_t *)(uintptr_t)addr;
  } else
#endif
  {
    C99Alloc *allocation;
    if (align > 1u && addr % align) {
      C99_STUCK("misaligned_or_oob_store");
    }
    allocation = c99_find_alloc(addr, size);
    if (!allocation) { C99_STUCK("oob_write"); }
    if (!allocation->writable) { C99_STUCK("readonly_write"); }
#ifdef LEM_REPLAY_TEST
    c99_replay_atomic_plain_write(addr, size);
#endif
    bytes = allocation->ptr + (size_t)(addr - allocation->base);
  }
#if C99_HOST_LE
  (void)i;
  if (size == 8u) {
    memcpy(bytes, &bits, 8u);
  } else if (size == 4u) {
    uint32_t v32 = (uint32_t)bits;
    memcpy(bytes, &v32, 4u);
  } else if (size == 2u) {
    uint16_t v16 = (uint16_t)bits;
    memcpy(bytes, &v16, 2u);
  } else if (size == 1u) {
    bytes[0] = (uint8_t)bits;
  } else {
    memcpy(bytes, &bits, size);
  }
#else
  switch (size) {
  case 8:
    bytes[7] = (uint8_t)(bits >> 56u); bytes[6] = (uint8_t)(bits >> 48u);
    bytes[5] = (uint8_t)(bits >> 40u); bytes[4] = (uint8_t)(bits >> 32u);
    /* fall through */
  case 4:
    bytes[3] = (uint8_t)(bits >> 24u); bytes[2] = (uint8_t)(bits >> 16u);
    /* fall through */
  case 2:
    bytes[1] = (uint8_t)(bits >> 8u);
    /* fall through */
  case 1:
    bytes[0] = (uint8_t)bits;
    break;
  default:
    for (i = 0; i < size; i++) bytes[i] = (uint8_t)(bits >> (8u * i));
  }
#endif
}

#ifndef LEM_PURE_NATIVE
static inline void c99_scalar_store(uint64_t addr, uint64_t width, uint64_t align, LemVal value) {
  c99_native_store(addr, width, align, c99_scalar_value(value));
}
#endif

static inline void c99_native_copy(uint64_t dst, uint64_t src, uint64_t count) {
  size_t n = (size_t)count;
  if (!count) return;
#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)
  if (C99_PW == 64ULL) {
    memcpy((void *)(uintptr_t)dst, (const void *)(uintptr_t)src, n);
    return;
  }
#endif
  {
    C99Alloc *from, *to;
    if (count != n || dst + count < dst || src + count < src ||
        !(dst + count <= src || src + count <= dst)) {
      C99_STUCK("memcpy_overlap_or_oob");
    }
    from = c99_find_alloc(src, n);
    to = c99_find_alloc(dst, n);
    if (!from) { C99_STUCK("oob_read"); }
    if (!to) { C99_STUCK("oob_write"); }
    if (!to->writable) { C99_STUCK("readonly_write"); }
#ifdef LEM_REPLAY_TEST
    c99_replay_atomic_plain_write(dst, n);
#endif
    memcpy(to->ptr + (size_t)(dst - to->base), from->ptr + (size_t)(src - from->base), n);
  }
}

static inline void c99_native_fill(uint64_t dst, uint64_t byte, uint64_t count) {
  size_t n = (size_t)count;
  if (!count) return;
#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)
  if (C99_PW == 64ULL) {
    memset((void *)(uintptr_t)dst, (int)(byte & 255u), n);
    return;
  }
#endif
  {
    C99Alloc *to;
    if (count != n || dst + count < dst || !(to = c99_find_alloc(dst, n))) {
      C99_STUCK("oob_write");
    }
    if (!to->writable) { C99_STUCK("readonly_write"); }
#ifdef LEM_REPLAY_TEST
    c99_replay_atomic_plain_write(dst, n);
#endif
    memset(to->ptr + (size_t)(dst - to->base), (int)(byte & 255u), n);
  }
}

#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS) && C99_HOST_LE
static inline uint64_t c99_ld64(uint64_t a, uint64_t al) {
  if (C99_PW == 64ULL) { uint64_t v; (void)al; memcpy(&v, (const void *)(uintptr_t)a, 8u); return v; }
  return c99_native_load(a, 64u, al);
}
static inline uint64_t c99_ld32(uint64_t a, uint64_t al) {
  if (C99_PW == 64ULL) { uint32_t v; (void)al; memcpy(&v, (const void *)(uintptr_t)a, 4u); return (uint64_t)v; }
  return c99_native_load(a, 32u, al);
}
static inline uint64_t c99_ld16(uint64_t a, uint64_t al) {
  if (C99_PW == 64ULL) { uint16_t v; (void)al; memcpy(&v, (const void *)(uintptr_t)a, 2u); return (uint64_t)v; }
  return c99_native_load(a, 16u, al);
}
static inline uint64_t c99_ld8(uint64_t a, uint64_t al) {
  if (C99_PW == 64ULL) { (void)al; return (uint64_t)*(const uint8_t *)(uintptr_t)a; }
  return c99_native_load(a, 8u, al);
}
static inline void c99_st64(uint64_t a, uint64_t al, uint64_t v) {
  if (C99_PW == 64ULL) { (void)al; memcpy((void *)(uintptr_t)a, &v, 8u); return; }
  c99_native_store(a, 64u, al, v);
}
static inline void c99_st32(uint64_t a, uint64_t al, uint64_t v) {
  if (C99_PW == 64ULL) { uint32_t x = (uint32_t)v; (void)al; memcpy((void *)(uintptr_t)a, &x, 4u); return; }
  c99_native_store(a, 32u, al, v);
}
static inline void c99_st16(uint64_t a, uint64_t al, uint64_t v) {
  if (C99_PW == 64ULL) { uint16_t x = (uint16_t)v; (void)al; memcpy((void *)(uintptr_t)a, &x, 2u); return; }
  c99_native_store(a, 16u, al, v);
}
static inline void c99_st8(uint64_t a, uint64_t al, uint64_t v) {
  if (C99_PW == 64ULL) { (void)al; *(uint8_t *)(uintptr_t)a = (uint8_t)v; return; }
  c99_native_store(a, 8u, al, v);
}
#else
static inline uint64_t c99_ld64(uint64_t a, uint64_t al) { return c99_native_load(a, 64u, al); }
static inline uint64_t c99_ld32(uint64_t a, uint64_t al) { return c99_native_load(a, 32u, al); }
static inline uint64_t c99_ld16(uint64_t a, uint64_t al) { return c99_native_load(a, 16u, al); }
static inline uint64_t c99_ld8(uint64_t a, uint64_t al)  { return c99_native_load(a, 8u, al); }
static inline void c99_st64(uint64_t a, uint64_t al, uint64_t v) { c99_native_store(a, 64u, al, v); }
static inline void c99_st32(uint64_t a, uint64_t al, uint64_t v) { c99_native_store(a, 32u, al, v); }
static inline void c99_st16(uint64_t a, uint64_t al, uint64_t v) { c99_native_store(a, 16u, al, v); }
static inline void c99_st8(uint64_t a, uint64_t al, uint64_t v)  { c99_native_store(a, 8u, al, v); }
#endif

#if defined(LEM_PURE_NATIVE) && defined(LEM_CORE_SHARD_IMPL)
uint64_t c99_native_load_fn(uint64_t a, uint64_t w, uint64_t al) { return c99_native_load(a, w, al); }
void c99_native_store_fn(uint64_t a, uint64_t w, uint64_t al, uint64_t v) { c99_native_store(a, w, al, v); }
void c99_native_copy_fn(uint64_t d, uint64_t s, uint64_t n) { c99_native_copy(d, s, n); }
void c99_native_fill_fn(uint64_t d, uint64_t b, uint64_t n) { c99_native_fill(d, b, n); }
#endif

#endif
