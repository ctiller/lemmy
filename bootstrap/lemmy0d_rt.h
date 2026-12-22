/* Portable ISO C99 runtime for lemmy0d, lemmy0, and compiled .core programs. */
#ifndef LEMMY0D_RT_H
#define LEMMY0D_RT_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---- Arena allocator with checkpoint/reset ---- */

typedef struct LemSlab {
  struct LemSlab *next;
  size_t cap;
  size_t used;
  uint64_t data[1];
} LemSlab;

typedef struct LemArenaMark {
  LemSlab *slab;
  size_t used;
} LemArenaMark;

#ifdef LEMMY0D_RT_IMPL
LemSlab *lem_arena_head = NULL;
LemSlab *lem_arena_cur = NULL;
#ifdef LEM_ARENA_LIMIT
uint64_t lem_arena_limit = LEM_ARENA_LIMIT;
#else
uint64_t lem_arena_limit = 0;
#endif
#else
extern LemSlab *lem_arena_head;
extern LemSlab *lem_arena_cur;
extern uint64_t lem_arena_limit;
#endif

static LemSlab *lem_new_slab(size_t min_bytes) {
  size_t cap = 4u * 1024u * 1024u;
  LemSlab *s;
  if (min_bytes > cap) {
    cap = min_bytes + 4096u;
  }
  if (lem_arena_limit) {
    uint64_t remaining = lem_arena_limit;
    LemSlab *existing;
    for (existing = lem_arena_head; existing; existing = existing->next) {
      if (existing->cap > remaining) break;
      remaining -= existing->cap;
    }
    if (existing || cap > remaining) {
      fprintf(stderr, "lemmy0: arena limit exceeded\n");
      exit(2);
    }
  }
  s = (LemSlab *)malloc(offsetof(LemSlab, data) + cap);
  if (!s) {
    fprintf(stderr, "lemmy0: out of memory\n");
    exit(2);
  }
  s->next = NULL;
  s->cap = cap;
  s->used = 0;
  return s;
}

static inline void *lem_alloc(size_t n) {
  size_t aligned = (n + 7u) & ~(size_t)7u;
  void *p;
  if (aligned == 0) {
    aligned = 8u;
  }
  if (!lem_arena_cur) {
    lem_arena_head = lem_new_slab(aligned);
    lem_arena_cur = lem_arena_head;
  }
  while (lem_arena_cur->used + aligned > lem_arena_cur->cap) {
    if (!lem_arena_cur->next) {
      lem_arena_cur->next = lem_new_slab(aligned);
    } else if (lem_arena_cur->next->cap < aligned) {
      LemSlab *ins = lem_new_slab(aligned);
      ins->next = lem_arena_cur->next;
      lem_arena_cur->next = ins;
    }
    lem_arena_cur = lem_arena_cur->next;
    lem_arena_cur->used = 0;
  }
  p = (char *)lem_arena_cur->data + lem_arena_cur->used;
  lem_arena_cur->used += aligned;
  memset(p, 0, aligned);
  return p;
}

static inline LemArenaMark lem_arena_mark(void) {
  LemArenaMark m;
  if (!lem_arena_cur) {
    (void)lem_alloc(8u);
  }
  m.slab = lem_arena_cur;
  m.used = lem_arena_cur->used;
  return m;
}

static inline void lem_arena_reset(LemArenaMark m) {
  if (m.slab) {
    LemSlab *s = m.slab->next;
    while (s) {
      s->used = 0;
      s = s->next;
    }
    lem_arena_cur = m.slab;
    lem_arena_cur->used = m.used;
  }
}

/* ---- Symbol interning table (malloc-backed so symbols survive arena resets) ---- */

#ifdef LEMMY0D_RT_IMPL
char **lem_sym_tab = NULL;
size_t *lem_sym_len = NULL;
size_t lem_sym_cnt = 0;
size_t lem_sym_cap = 0;
uint32_t *lem_sym_index = NULL;
size_t lem_sym_index_cap = 0;
#else
extern char **lem_sym_tab;
extern size_t *lem_sym_len;
extern size_t lem_sym_cnt;
extern size_t lem_sym_cap;
extern uint32_t *lem_sym_index;
extern size_t lem_sym_index_cap;
#endif

static inline uint64_t lem_symbol_hash_n(const char *name, size_t len) {
  uint64_t hash = UINT64_C(14695981039346656037);
  size_t i;
  for (i = 0; i < len; i++) {
    hash ^= (unsigned char)name[i];
    hash *= UINT64_C(1099511628211);
  }
  return hash;
}

static inline void lem_symbol_index_grow(void) {
  size_t capacity = lem_sym_index_cap ? lem_sym_index_cap * 2u : 512u;
  size_t i;
  uint32_t *index;
  if (capacity < lem_sym_index_cap || capacity > SIZE_MAX / sizeof(*index)) {
    fprintf(stderr, "lemmy0: symbol table too large\n"); exit(2);
  }
  index = (uint32_t *)calloc(capacity, sizeof(*index));
  if (!index) { fprintf(stderr, "lemmy0: out of memory\n"); exit(2); }
  for (i = 0; i < lem_sym_cnt; i++) {
    size_t slot = (size_t)lem_symbol_hash_n(lem_sym_tab[i], lem_sym_len[i]) & (capacity - 1u);
    while (index[slot]) slot = (slot + 1u) & (capacity - 1u);
    index[slot] = (uint32_t)i + 1u;
  }
  free(lem_sym_index);
  lem_sym_index = index;
  lem_sym_index_cap = capacity;
}

static inline uint32_t lem_intern_sym_n(const char *name, size_t nlen) {
  uint64_t hash;
  size_t slot;
  char *copy;
  if (!name) { name = ""; nlen = 0u; }
  hash = lem_symbol_hash_n(name, nlen);
  if (!lem_sym_index_cap) lem_symbol_index_grow();
  slot = (size_t)hash & (lem_sym_index_cap - 1u);
  while (lem_sym_index[slot]) {
    uint32_t id = lem_sym_index[slot] - 1u;
    if (lem_sym_len[id] == nlen && (nlen == 0u || memcmp(lem_sym_tab[id], name, nlen) == 0)) {
      return id;
    }
    slot = (slot + 1u) & (lem_sym_index_cap - 1u);
  }
  if (lem_sym_cnt == UINT32_MAX) {
    fprintf(stderr, "lemmy0: symbol table too large\n"); exit(2);
  }
  if (lem_sym_cnt >= lem_sym_index_cap / 2u) {
    lem_symbol_index_grow();
    slot = (size_t)hash & (lem_sym_index_cap - 1u);
    while (lem_sym_index[slot]) slot = (slot + 1u) & (lem_sym_index_cap - 1u);
  }
  if (lem_sym_cnt == lem_sym_cap) {
    size_t ncap = lem_sym_cap ? lem_sym_cap * 2u : 256u;
    char **ntab;
    size_t *nlen_tab;
    if (ncap < lem_sym_cap || ncap > SIZE_MAX / sizeof(*ntab) || ncap > SIZE_MAX / sizeof(*nlen_tab)) {
      fprintf(stderr, "lemmy0: symbol table too large\n"); exit(2);
    }
    ntab = (char **)realloc(lem_sym_tab, ncap * sizeof(*ntab));
    if (!ntab) { fprintf(stderr, "lemmy0: out of memory\n"); exit(2); }
    lem_sym_tab = ntab;
    nlen_tab = (size_t *)realloc(lem_sym_len, ncap * sizeof(*nlen_tab));
    if (!nlen_tab) { fprintf(stderr, "lemmy0: out of memory\n"); exit(2); }
    lem_sym_len = nlen_tab;
    lem_sym_cap = ncap;
  }
  if (nlen == SIZE_MAX) { fprintf(stderr, "lemmy0: out of memory\n"); exit(2); }
  copy = (char *)malloc(nlen + 1u);
  if (!copy) { fprintf(stderr, "lemmy0: out of memory\n"); exit(2); }
  if (nlen > 0u) memcpy(copy, name, nlen);
  copy[nlen] = '\0';
  lem_sym_tab[lem_sym_cnt] = copy;
  lem_sym_len[lem_sym_cnt] = nlen;
  lem_sym_index[slot] = (uint32_t)lem_sym_cnt + 1u;
  return (uint32_t)(lem_sym_cnt++);
}

static inline uint32_t lem_intern_sym(const char *name) {
  return lem_intern_sym_n(name, strlen(name));
}

static inline int lem_sym_cmp_id(uint32_t a, uint32_t b) {
  const char *sa, *sb;
  size_t la, lb, mn;
  int c;
  if (a == b) return 0;
  sa = (a < lem_sym_cnt) ? lem_sym_tab[a] : "?";
  la = (a < lem_sym_cnt) ? lem_sym_len[a] : 1u;
  sb = (b < lem_sym_cnt) ? lem_sym_tab[b] : "?";
  lb = (b < lem_sym_cnt) ? lem_sym_len[b] : 1u;
  mn = (la < lb) ? la : lb;
  c = (mn > 0u) ? memcmp(sa, sb, mn) : 0;
  if (c != 0) return (c < 0) ? -1 : 1;
  if (la != lb) return (la < lb) ? -1 : 1;
  return 0;
}

static inline const char *lem_sym_str(uint32_t id) {
  return (id < lem_sym_cnt) ? lem_sym_tab[id] : "?";
}

/* ---- Arbitrary-precision signed integer LemBig (base 2^32) ---- */

typedef struct LemBig {
  int sign;       /* 0 for zero, +1 for >0, -1 for <0 */
  size_t len;     /* number of uint32_t limbs, 0 when sign == 0 */
  uint32_t *limbs;/* little-endian base 2^32 limbs */
} LemBig;

static inline LemBig *lem_big_norm(LemBig *b) {
  while (b->len > 0 && b->limbs[b->len - 1u] == 0u) {
    b->len--;
  }
  if (b->len == 0) {
    b->sign = 0;
  }
  return b;
}

static inline LemBig *lem_big_zero(void) {
  LemBig *b = (LemBig *)lem_alloc(sizeof(LemBig));
  b->sign = 0;
  b->len = 0;
  b->limbs = NULL;
  return b;
}

static inline LemBig *lem_big_from_u64(uint64_t v) {
  LemBig *b;
  if (v == 0u) {
    return lem_big_zero();
  }
  b = (LemBig *)lem_alloc(sizeof(LemBig));
  b->sign = 1;
  b->limbs = (uint32_t *)lem_alloc(2u * sizeof(uint32_t));
  b->limbs[0] = (uint32_t)(v & 0xFFFFFFFFu);
  b->limbs[1] = (uint32_t)(v >> 32);
  b->len = (b->limbs[1] != 0u) ? 2u : 1u;
  return b;
}

static inline LemBig *lem_big_from_i64(int64_t v) {
  uint64_t mag;
  LemBig *b;
  if (v == 0) {
    return lem_big_zero();
  }
  if (v < 0) {
    mag = (uint64_t)(-(v + 1)) + 1u;
    b = lem_big_from_u64(mag);
    b->sign = -1;
    return b;
  }
  return lem_big_from_u64((uint64_t)v);
}

static inline uint64_t lem_big_to_u64(const LemBig *b) {
  uint64_t lo, hi;
  if (!b || b->sign <= 0 || b->len == 0) {
    return 0u;
  }
  lo = (uint64_t)b->limbs[0];
  hi = (b->len > 1u) ? (uint64_t)b->limbs[1] : 0u;
  return lo | (hi << 32);
}

static inline int64_t lem_big_to_i64(const LemBig *b) {
  uint64_t mag;
  if (!b || b->sign == 0 || b->len == 0) {
    return 0;
  }
  mag = (uint64_t)b->limbs[0] | (((b->len > 1u) ? (uint64_t)b->limbs[1] : 0u) << 32);
  if (b->sign < 0) {
    if (mag >= ((uint64_t)1u << 63)) {
      return (int64_t)((uint64_t)1u << 63);
    }
    return -(int64_t)mag;
  }
  return (int64_t)mag;
}

static inline int lem_big_ucmp(const LemBig *a, const LemBig *b) {
  size_t i;
  if (a->len != b->len) {
    return (a->len < b->len) ? -1 : 1;
  }
  for (i = a->len; i > 0; i--) {
    uint32_t la = a->limbs[i - 1u];
    uint32_t lb = b->limbs[i - 1u];
    if (la != lb) {
      return (la < lb) ? -1 : 1;
    }
  }
  return 0;
}

static inline int lem_big_cmp(const LemBig *a, const LemBig *b) {
  int uc;
  if (a->sign != b->sign) {
    return (a->sign < b->sign) ? -1 : 1;
  }
  if (a->sign == 0) {
    return 0;
  }
  uc = lem_big_ucmp(a, b);
  return (a->sign > 0) ? uc : -uc;
}

static inline LemBig *lem_big_uadd(const LemBig *a, const LemBig *b, int sign) {
  size_t mx = (a->len > b->len) ? a->len : b->len;
  LemBig *r = (LemBig *)lem_alloc(sizeof(LemBig));
  uint64_t carry = 0u;
  size_t i;
  if (mx == 0) {
    return lem_big_zero();
  }
  r->sign = sign;
  r->len = mx + 1u;
  r->limbs = (uint32_t *)lem_alloc(r->len * sizeof(uint32_t));
  for (i = 0; i < mx; i++) {
    uint64_t av = (i < a->len) ? (uint64_t)a->limbs[i] : 0u;
    uint64_t bv = (i < b->len) ? (uint64_t)b->limbs[i] : 0u;
    uint64_t s = av + bv + carry;
    r->limbs[i] = (uint32_t)(s & 0xFFFFFFFFu);
    carry = s >> 32;
  }
  r->limbs[mx] = (uint32_t)carry;
  return lem_big_norm(r);
}

/* Assumes |a| >= |b| */
static inline LemBig *lem_big_usub(const LemBig *a, const LemBig *b, int sign) {
  LemBig *r = (LemBig *)lem_alloc(sizeof(LemBig));
  int64_t borrow = 0;
  size_t i;
  r->sign = sign;
  r->len = a->len;
  r->limbs = (uint32_t *)lem_alloc(a->len * sizeof(uint32_t));
  for (i = 0; i < a->len; i++) {
    int64_t av = (int64_t)a->limbs[i];
    int64_t bv = (i < b->len) ? (int64_t)b->limbs[i] : 0;
    int64_t d = av - bv - borrow;
    if (d < 0) {
      d += ((int64_t)1 << 32);
      borrow = 1;
    } else {
      borrow = 0;
    }
    r->limbs[i] = (uint32_t)d;
  }
  return lem_big_norm(r);
}

static inline LemBig *lem_big_neg(const LemBig *a) {
  LemBig *r;
  if (a->sign == 0) {
    return lem_big_zero();
  }
  r = (LemBig *)lem_alloc(sizeof(LemBig));
  r->sign = -a->sign;
  r->len = a->len;
  r->limbs = a->limbs;
  return r;
}

static inline LemBig *lem_big_abs(const LemBig *a) {
  LemBig *r;
  if (a->sign >= 0) {
    return (LemBig *)a;
  }
  r = (LemBig *)lem_alloc(sizeof(LemBig));
  r->sign = 1;
  r->len = a->len;
  r->limbs = a->limbs;
  return r;
}

static inline LemBig *lem_big_add(const LemBig *a, const LemBig *b) {
  int uc;
  if (a->sign == 0) return (LemBig *)b;
  if (b->sign == 0) return (LemBig *)a;
  if (a->sign == b->sign) {
    return lem_big_uadd(a, b, a->sign);
  }
  uc = lem_big_ucmp(a, b);
  if (uc == 0) return lem_big_zero();
  if (uc > 0) return lem_big_usub(a, b, a->sign);
  return lem_big_usub(b, a, b->sign);
}

static inline LemBig *lem_big_sub(const LemBig *a, const LemBig *b) {
  return lem_big_add(a, lem_big_neg(b));
}

static inline LemBig *lem_big_mul(const LemBig *a, const LemBig *b) {
  LemBig *r;
  size_t i, j;
  if (a->sign == 0 || b->sign == 0) {
    return lem_big_zero();
  }
  r = (LemBig *)lem_alloc(sizeof(LemBig));
  r->sign = (a->sign == b->sign) ? 1 : -1;
  r->len = a->len + b->len;
  r->limbs = (uint32_t *)lem_alloc(r->len * sizeof(uint32_t));
  for (i = 0; i < a->len; i++) {
    uint64_t carry = 0u;
    uint64_t av = (uint64_t)a->limbs[i];
    for (j = 0; j < b->len; j++) {
      uint64_t cur = (uint64_t)r->limbs[i + j] + av * (uint64_t)b->limbs[j] + carry;
      r->limbs[i + j] = (uint32_t)(cur & 0xFFFFFFFFu);
      carry = cur >> 32;
    }
    r->limbs[i + b->len] = (uint32_t)((uint64_t)r->limbs[i + b->len] + carry);
  }
  return lem_big_norm(r);
}

static inline int lem_big_get_bit(const LemBig *a, size_t bit_idx) {
  size_t limb_i = bit_idx / 32u;
  size_t bit_o = bit_idx % 32u;
  if (limb_i >= a->len) return 0;
  return (int)((a->limbs[limb_i] >> bit_o) & 1u);
}

static inline void lem_big_shl1_in_place(LemBig *a, int low_bit) {
  uint64_t carry = (uint64_t)(low_bit & 1);
  size_t i;
  for (i = 0; i < a->len; i++) {
    uint64_t cur = (((uint64_t)a->limbs[i]) << 1) | carry;
    a->limbs[i] = (uint32_t)(cur & 0xFFFFFFFFu);
    carry = cur >> 32;
  }
  if (carry) {
    uint32_t *nl = (uint32_t *)lem_alloc((a->len + 1u) * sizeof(uint32_t));
    if (a->len > 0) {
      memcpy(nl, a->limbs, a->len * sizeof(uint32_t));
    }
    nl[a->len] = (uint32_t)carry;
    a->limbs = nl;
    a->len += 1u;
    a->sign = 1;
  } else if (a->len > 0 && a->limbs[0] != 0u) {
    a->sign = 1;
  }
}

static inline void lem_big_udiv_rem(const LemBig *a, const LemBig *b, LemBig **q_out, LemBig **r_out) {
  LemBig *q, *rem;
  size_t total_bits, bi;
  if (b->sign == 0) {
    if (q_out) *q_out = lem_big_zero();
    if (r_out) *r_out = lem_big_zero();
    return;
  }
  if (a->sign == 0 || lem_big_ucmp(a, b) < 0) {
    if (q_out) *q_out = lem_big_zero();
    if (r_out) *r_out = lem_big_abs(a);
    return;
  }
  q = (LemBig *)lem_alloc(sizeof(LemBig));
  q->sign = 1;
  q->len = a->len;
  q->limbs = (uint32_t *)lem_alloc(a->len * sizeof(uint32_t));

  rem = (LemBig *)lem_alloc(sizeof(LemBig));
  rem->sign = 0;
  rem->len = 0;
  rem->limbs = NULL;

  total_bits = a->len * 32u;
  for (bi = total_bits; bi > 0; bi--) {
    int bit = lem_big_get_bit(a, bi - 1u);
    if (rem->len == 0 && bit == 1) {
      rem->len = 1u;
      rem->limbs = (uint32_t *)lem_alloc(sizeof(uint32_t));
      rem->limbs[0] = 1u;
      rem->sign = 1;
    } else if (rem->len > 0) {
      lem_big_shl1_in_place(rem, bit);
    }
    if (rem->sign > 0 && lem_big_ucmp(rem, b) >= 0) {
      size_t qi = (bi - 1u) / 32u;
      size_t qo = (bi - 1u) % 32u;
      rem = lem_big_usub(rem, b, 1);
      q->limbs[qi] |= ((uint32_t)1u << qo);
    }
  }
  q = lem_big_norm(q);
  rem = lem_big_norm(rem);
  if (q_out) *q_out = q;
  if (r_out) *r_out = rem;
}

static inline LemBig *lem_big_div(const LemBig *a, const LemBig *b) {
  LemBig *q = NULL;
  if (b->sign == 0 || a->sign == 0) return lem_big_zero();
  lem_big_udiv_rem(a, b, &q, NULL);
  if (q->sign != 0 && a->sign != b->sign) {
    q->sign = -1;
  }
  return q;
}

static inline LemBig *lem_big_mod(const LemBig *a, const LemBig *b) {
  LemBig *r = NULL;
  if (b->sign == 0 || a->sign == 0) return lem_big_zero();
  lem_big_udiv_rem(a, b, NULL, &r);
  if (r->sign != 0 && a->sign < 0) {
    r->sign = -1;
  }
  return r;
}

static inline LemBig *lem_big_from_str(const char *s) {
  int neg = 0;
  int base = 10;
  LemBig *acc;
  LemBig *b_mul;
  const char *digits;
  uint64_t small = 0;
  if (*s == '-') {
    neg = 1;
    s++;
  }
  if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
    base = 16;
    s += 2;
  }
  digits = s;
  while (*s) {
    unsigned char c = (unsigned char)*s++;
    uint64_t d;
    if (c == '_') continue;
    if (c >= '0' && c <= '9') d = c - '0';
    else if (c >= 'a' && c <= 'f') d = 10u + c - 'a';
    else if (c >= 'A' && c <= 'F') d = 10u + c - 'A';
    else break;
    if (small > (UINT64_MAX - d) / (uint64_t)base) goto wide;
    small = small * (uint64_t)base + d;
  }
  acc = lem_big_from_u64(small);
  if (neg && acc->sign) acc->sign = -1;
  return acc;
wide:
  s = digits;
  acc = lem_big_zero();
  b_mul = lem_big_from_u64((uint64_t)base);
  while (*s) {
    uint64_t d = 0;
    char c = *s++;
    if (c == '_') continue;
    if (c >= '0' && c <= '9') d = (uint64_t)(c - '0');
    else if (c >= 'a' && c <= 'f') d = (uint64_t)(10 + (c - 'a'));
    else if (c >= 'A' && c <= 'F') d = (uint64_t)(10 + (c - 'A'));
    else break;
    acc = lem_big_add(lem_big_mul(acc, b_mul), lem_big_from_u64(d));
  }
  if (neg && acc->sign != 0) {
    acc->sign = -1;
  }
  return acc;
}

/* ---- Two-limb portable C99 i128 helpers for compiled .core programs ---- */

typedef struct lem_u128 {
  uint64_t lo;
  uint64_t hi;
} lem_u128;

static inline lem_u128 lem_u128_make(uint64_t lo, uint64_t hi) {
  lem_u128 r;
  r.lo = lo;
  r.hi = hi;
  return r;
}

static inline lem_u128 lem_u128_add(lem_u128 a, lem_u128 b) {
  lem_u128 r;
  r.lo = a.lo + b.lo;
  r.hi = a.hi + b.hi + ((r.lo < a.lo) ? 1u : 0u);
  return r;
}

static inline lem_u128 lem_u128_sub(lem_u128 a, lem_u128 b) {
  lem_u128 r;
  r.lo = a.lo - b.lo;
  r.hi = a.hi - b.hi - ((a.lo < b.lo) ? 1u : 0u);
  return r;
}

static inline lem_u128 lem_u128_and(lem_u128 a, lem_u128 b) {
  return lem_u128_make(a.lo & b.lo, a.hi & b.hi);
}

static inline lem_u128 lem_u128_or(lem_u128 a, lem_u128 b) {
  return lem_u128_make(a.lo | b.lo, a.hi | b.hi);
}

static inline lem_u128 lem_u128_xor(lem_u128 a, lem_u128 b) {
  return lem_u128_make(a.lo ^ b.lo, a.hi ^ b.hi);
}

static inline lem_u128 lem_u128_not(lem_u128 a) {
  return lem_u128_make(~a.lo, ~a.hi);
}

static inline lem_u128 lem_u128_shl(lem_u128 a, unsigned sh) {
  sh &= 127u;
  if (sh == 0u) return a;
  if (sh >= 64u) return lem_u128_make(0u, a.lo << (sh - 64u));
  return lem_u128_make(a.lo << sh, (a.hi << sh) | (a.lo >> (64u - sh)));
}

static inline lem_u128 lem_u128_lshr(lem_u128 a, unsigned sh) {
  sh &= 127u;
  if (sh == 0u) return a;
  if (sh >= 64u) return lem_u128_make(a.hi >> (sh - 64u), 0u);
  return lem_u128_make((a.lo >> sh) | (a.hi << (64u - sh)), a.hi >> sh);
}

static inline lem_u128 lem_u128_ashr(lem_u128 a, unsigned sh) {
  uint64_t sign_fill = (a.hi >> 63) ? ~(uint64_t)0u : 0u;
  sh &= 127u;
  if (sh == 0u) return a;
  if (sh >= 64u) {
    unsigned s = sh - 64u;
    uint64_t lo = (s == 0u) ? a.hi : ((a.hi >> s) | (sign_fill << (64u - s)));
    return lem_u128_make(lo, sign_fill);
  }
  return lem_u128_make((a.lo >> sh) | (a.hi << (64u - sh)),
                       (a.hi >> sh) | (sign_fill << (64u - sh)));
}

static inline lem_u128 lem_u128_mul(lem_u128 a, lem_u128 b) {
  uint64_t a0 = a.lo & 0xFFFFFFFFu, a1 = a.lo >> 32;
  uint64_t b0 = b.lo & 0xFFFFFFFFu, b1 = b.lo >> 32;
  uint64_t p00 = a0 * b0;
  uint64_t p01 = a0 * b1;
  uint64_t p10 = a1 * b0;
  uint64_t p11 = a1 * b1;
  uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFu) + (p10 & 0xFFFFFFFFu);
  uint64_t lo = (p00 & 0xFFFFFFFFu) | (mid << 32);
  uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + a.lo * b.hi + a.hi * b.lo;
  return lem_u128_make(lo, hi);
}

static inline int lem_u128_eq(lem_u128 a, lem_u128 b) {
  return a.lo == b.lo && a.hi == b.hi;
}

static inline int lem_u128_ult(lem_u128 a, lem_u128 b) {
  return (a.hi != b.hi) ? (a.hi < b.hi) : (a.lo < b.lo);
}

static inline int lem_u128_slt(lem_u128 a, lem_u128 b) {
  int sa = (int)(a.hi >> 63);
  int sb = (int)(b.hi >> 63);
  if (sa != sb) return sa > sb;
  return lem_u128_ult(a, b);
}

static inline void lem_u128_udivrem(lem_u128 a, lem_u128 b, lem_u128 *q_out, lem_u128 *r_out) {
  lem_u128 q = lem_u128_make(0u, 0u);
  lem_u128 r = lem_u128_make(0u, 0u);
  int i;
  for (i = 127; i >= 0; i--) {
    uint64_t bit = (i >= 64) ? ((a.hi >> (i - 64)) & 1u) : ((a.lo >> i) & 1u);
    r = lem_u128_shl(r, 1u);
    r.lo |= bit;
    if (!lem_u128_ult(r, b)) {
      r = lem_u128_sub(r, b);
      if (i >= 64) q.hi |= ((uint64_t)1u << (i - 64));
      else q.lo |= ((uint64_t)1u << i);
    }
  }
  if (q_out) *q_out = q;
  if (r_out) *r_out = r;
}

/* ---- Tagged LemVal representation for lemmyi demand files ---- */

typedef enum LemTag {
  LEM_UNIT = 0,
  LEM_BOOL,
  LEM_INT,
  LEM_SYM,
  LEM_STR,
  LEM_TUPLE,
  LEM_LIST,
  LEM_SET,
  LEM_MAP,
  LEM_REC,
  LEM_ENUM,
  LEM_CLOS
} LemTag;

typedef struct LemVal LemVal;
typedef struct LemSeq LemSeq;
typedef struct LemSetNode LemSetNode;
typedef struct LemMapNode LemMapData;
typedef struct LemRecData LemRecData;
typedef struct LemEnumData LemEnumData;
typedef struct LemClosData LemClosData;

struct LemVal {
  LemTag tag;
  union {
    int b;
    LemBig *big;
    uint32_t sym;
    struct {
      size_t len;
      const char *data;
    } str;
    LemSeq *seq;
    LemSetNode *set;
    LemMapData *map;
    LemRecData *rec;
    LemEnumData *en;
    LemClosData *clos;
  } v;
};

struct LemSeq {
  size_t len;
  size_t append_capacity;
  LemVal *items;
};

struct LemSetNode {
  LemVal key;
  struct LemSetNode *left;
  struct LemSetNode *right;
  uint32_t height;
  uint32_t size;
};

struct LemMapNode {
  LemVal key;
  LemVal val;
  struct LemMapNode *left;
  struct LemMapNode *right;
  uint32_t height;
  uint32_t size;
};

struct LemRecData {
  uint32_t type_sym;
  size_t nfields;
  uint32_t *fnames;
  LemVal *fvals;
};

struct LemEnumData {
  uint32_t var_sym;
  size_t nargs;
  LemVal *args;
};

struct LemClosData {
  LemVal (*fn)(LemVal *env, size_t nargs, const LemVal *args);
  size_t nenv;
  LemVal *env;
};

static inline LemVal lem_mk_unit(void) {
  LemVal r;
  memset(&r, 0, sizeof(r));
  r.tag = LEM_UNIT;
  return r;
}

static inline LemVal lem_mk_bool(int b) {
  LemVal r;
  memset(&r, 0, sizeof(r));
  r.tag = LEM_BOOL;
  r.v.b = b ? 1 : 0;
  return r;
}

static inline LemVal lem_mk_big(LemBig *big) {
  LemVal r;
  memset(&r, 0, sizeof(r));
  r.tag = LEM_INT;
  r.v.big = big;
  return r;
}

static inline LemVal lem_mk_u64(uint64_t u) {
  return lem_mk_big(lem_big_from_u64(u));
}

static inline LemVal lem_mk_i64(int64_t i) {
  return lem_mk_big(lem_big_from_i64(i));
}

static inline LemVal lem_mk_int_str(const char *s) {
  return lem_mk_big(lem_big_from_str(s));
}

static inline LemVal lem_mk_sym_n(const char *s, size_t len) {
  LemVal r;
  memset(&r, 0, sizeof(r));
  r.tag = LEM_SYM;
  r.v.sym = lem_intern_sym_n(s, len);
  return r;
}

static inline LemVal lem_mk_sym(const char *s) {
  return lem_mk_sym_n(s, strlen(s));
}

static inline LemVal lem_sym_of_str(LemVal s) {
  return lem_mk_sym_n(s.v.str.data ? s.v.str.data : "", s.v.str.len);
}

static inline LemVal lem_mk_sym_id(uint32_t id) {
  LemVal r;
  memset(&r, 0, sizeof(r));
  r.tag = LEM_SYM;
  r.v.sym = id;
  return r;
}

static inline LemVal lem_mk_str_n(const char *s, size_t len) {
  LemVal r;
  char *buf = (char *)lem_alloc(len + 1u);
  if (len > 0) memcpy(buf, s, len);
  buf[len] = '\0';
  memset(&r, 0, sizeof(r));
  r.tag = LEM_STR;
  r.v.str.len = len;
  r.v.str.data = buf;
  return r;
}

static inline LemVal lem_mk_str(const char *s) {
  return lem_mk_str_n(s, strlen(s));
}

static inline LemVal lem_mk_seq(LemTag tag, size_t len, const LemVal *items);
static inline LemVal lem_mk_list(size_t len, const LemVal *items);
static inline LemVal lem_mk_u64(uint64_t u);

static inline LemVal lem_str_to_bytes(LemVal s) {
  size_t n = s.v.str.len, i;
  LemVal *items = (n > 0) ? (LemVal *)lem_alloc(n * sizeof(LemVal)) : NULL;
  for (i = 0; i < n; i++) items[i] = lem_mk_u64((uint64_t)(unsigned char)s.v.str.data[i]);
  return lem_mk_list(n, items);
}

static inline LemVal lem_str_from_bytes(LemVal bs) {
  size_t n = bs.v.seq->len, i;
  char *buf = (char *)lem_alloc(n + 1u);
  for (i = 0; i < n; i++) buf[i] = (char)(unsigned char)lem_big_to_u64(bs.v.seq->items[i].v.big);
  buf[n] = '\0';
  return lem_mk_str_n(buf, n);
}

static inline LemVal lem_mk_seq(LemTag tag, size_t len, const LemVal *items) {
  LemVal r;
  LemSeq *sq = (LemSeq *)lem_alloc(sizeof(LemSeq));
  sq->len = len;
  sq->append_capacity = len;
  if (len > 0) {
    sq->items = (LemVal *)lem_alloc(len * sizeof(LemVal));
    if (items) {
      memcpy(sq->items, items, len * sizeof(LemVal));
    }
  } else {
    sq->items = NULL;
  }
  memset(&r, 0, sizeof(r));
  r.tag = tag;
  r.v.seq = sq;
  return r;
}

static inline LemVal lem_mk_tuple(size_t len, const LemVal *items) {
  return lem_mk_seq(LEM_TUPLE, len, items);
}

static inline LemVal lem_mk_list(size_t len, const LemVal *items) {
  return lem_mk_seq(LEM_LIST, len, items);
}

static inline LemVal lem_mk_enum(uint32_t var_sym, size_t nargs, const LemVal *args) {
  LemVal r;
  LemEnumData *ed = (LemEnumData *)lem_alloc(sizeof(LemEnumData));
  ed->var_sym = var_sym;
  ed->nargs = nargs;
  if (nargs > 0) {
    ed->args = (LemVal *)lem_alloc(nargs * sizeof(LemVal));
    memcpy(ed->args, args, nargs * sizeof(LemVal));
  } else {
    ed->args = NULL;
  }
  memset(&r, 0, sizeof(r));
  r.tag = LEM_ENUM;
  r.v.en = ed;
  return r;
}

static inline LemVal lem_mk_rec(uint32_t type_sym, size_t nf, const uint32_t *fnames, const LemVal *fvals) {
  LemVal r;
  LemRecData *rd = (LemRecData *)lem_alloc(sizeof(LemRecData));
  rd->type_sym = type_sym;
  rd->nfields = nf;
  if (nf > 0) {
    rd->fnames = (uint32_t *)lem_alloc(nf * sizeof(uint32_t));
    rd->fvals = (LemVal *)lem_alloc(nf * sizeof(LemVal));
    memcpy(rd->fnames, fnames, nf * sizeof(uint32_t));
    memcpy(rd->fvals, fvals, nf * sizeof(LemVal));
  }
  memset(&r, 0, sizeof(r));
  r.tag = LEM_REC;
  r.v.rec = rd;
  return r;
}

static inline LemVal lem_rec_get(LemVal r, uint32_t fname) {
  size_t i;
  if (r.tag == LEM_REC && r.v.rec) {
    for (i = 0; i < r.v.rec->nfields; i++) {
      if (r.v.rec->fnames[i] == fname) {
        return r.v.rec->fvals[i];
      }
    }
  }
  fprintf(stderr, "lemmy0: missing field .%s on record (tag=%d)\n", lem_sym_str(fname), (int)r.tag);
  exit(2);
}

static inline LemVal lem_rec_with(LemVal base, size_t nf, const uint32_t *fnames, const LemVal *fvals) {
  LemRecData *old_r;
  uint32_t *nf_names;
  LemVal *nf_vals;
  size_t i, j;
  if (base.tag != LEM_REC || !base.v.rec) {
    fprintf(stderr, "lemmy0: record 'with' on non-record\n");
    exit(2);
  }
  old_r = base.v.rec;
  nf_names = (uint32_t *)lem_alloc(old_r->nfields * sizeof(uint32_t));
  nf_vals = (LemVal *)lem_alloc(old_r->nfields * sizeof(LemVal));
  memcpy(nf_names, old_r->fnames, old_r->nfields * sizeof(uint32_t));
  memcpy(nf_vals, old_r->fvals, old_r->nfields * sizeof(LemVal));
  for (j = 0; j < nf; j++) {
    for (i = 0; i < old_r->nfields; i++) {
      if (nf_names[i] == fnames[j]) {
        nf_vals[i] = fvals[j];
        break;
      }
    }
  }
  return lem_mk_rec(old_r->type_sym, old_r->nfields, nf_names, nf_vals);
}

static inline void lem_rec_set_field_mut(LemVal *target, uint32_t fname, LemVal val) {
  if (!target || target->tag != LEM_REC || !target->v.rec) {
    fprintf(stderr, "lemmy0: mut field assignment on non-record\n");
    exit(2);
  }
  *target = lem_rec_with(*target, 1u, &fname, &val);
}

static inline LemVal lem_tuple_proj(LemVal t, size_t one_based_idx) {
  if (t.tag != LEM_TUPLE || !t.v.seq || one_based_idx == 0 || one_based_idx > t.v.seq->len) {
    fprintf(stderr, "lemmy0: bad tuple projection .%lu\n", (unsigned long)one_based_idx);
    exit(2);
  }
  return t.v.seq->items[one_based_idx - 1u];
}

static inline LemVal lem_mk_clos(
  LemVal (*fn)(LemVal *env, size_t nargs, const LemVal *args),
  size_t nenv,
  const LemVal *env
) {
  LemVal r;
  LemClosData *cd = (LemClosData *)lem_alloc(sizeof(LemClosData));
  cd->fn = fn;
  cd->nenv = nenv;
  if (nenv > 0) {
    cd->env = (LemVal *)lem_alloc(nenv * sizeof(LemVal));
    memcpy(cd->env, env, nenv * sizeof(LemVal));
  } else {
    cd->env = NULL;
  }
  memset(&r, 0, sizeof(r));
  r.tag = LEM_CLOS;
  r.v.clos = cd;
  return r;
}

static inline LemVal lem_call_clos(LemVal c, size_t nargs, const LemVal *args) {
  if (c.tag != LEM_CLOS || !c.v.clos || !c.v.clos->fn) {
    fprintf(stderr, "lemmy0: call on non-closure\n");
    exit(2);
  }
  return c.v.clos->fn(c.v.clos->env, nargs, args);
}

/* ---- Total structural ordering & equality on LemVal ---- */

/* Shared immutable storage is equal without walking its descendants. Separate
   representations still compare structurally, including map and set keys. */
static inline int lem_val_cmp(LemVal a, LemVal b);

static inline int lem_set_cmp_nodes(const LemSetNode *a, const LemSetNode *b) {
  const LemSetNode *sa[64], *sb[64];
  size_t ta = 0, tb = 0;
  const LemSetNode *ca = a, *cb = b;
  for (;;) {
    while (ca) { sa[ta++] = ca; ca = ca->left; }
    while (cb) { sb[tb++] = cb; cb = cb->left; }
    if (ta == 0 && tb == 0) return 0;
    if (ta == 0) return -1;
    if (tb == 0) return 1;
    {
      const LemSetNode *na = sa[--ta];
      const LemSetNode *nb = sb[--tb];
      int c = lem_val_cmp(na->key, nb->key);
      if (c != 0) return c;
      ca = na->right;
      cb = nb->right;
    }
  }
}

static inline int lem_map_cmp_nodes(const LemMapData *a, const LemMapData *b) {
  const LemMapData *sa[64], *sb[64];
  size_t ta = 0, tb = 0;
  const LemMapData *ca = a, *cb = b;
  for (;;) {
    while (ca) { sa[ta++] = ca; ca = ca->left; }
    while (cb) { sb[tb++] = cb; cb = cb->left; }
    if (ta == 0 && tb == 0) return 0;
    if (ta == 0) return -1;
    if (tb == 0) return 1;
    {
      const LemMapData *na = sa[--ta];
      const LemMapData *nb = sb[--tb];
      int c = lem_val_cmp(na->key, nb->key);
      if (c != 0) return c;
      c = lem_val_cmp(na->val, nb->val);
      if (c != 0) return c;
      ca = na->right;
      cb = nb->right;
    }
  }
}

static inline int lem_val_cmp(LemVal a, LemVal b) {
  size_t i, mn;
  int c;
  if (a.tag != b.tag) {
    return ((int)a.tag < (int)b.tag) ? -1 : 1;
  }
  switch (a.tag) {
    case LEM_UNIT:
      return 0;
    case LEM_BOOL:
      return (a.v.b == b.v.b) ? 0 : (a.v.b < b.v.b ? -1 : 1);
    case LEM_INT:
      if (a.v.big == b.v.big) return 0;
      return lem_big_cmp(a.v.big, b.v.big);
    case LEM_SYM:
      return lem_sym_cmp_id(a.v.sym, b.v.sym);
    case LEM_STR:
      mn = (a.v.str.len < b.v.str.len) ? a.v.str.len : b.v.str.len;
      c = (mn > 0) ? memcmp(a.v.str.data, b.v.str.data, mn) : 0;
      if (c != 0) return (c < 0) ? -1 : 1;
      if (a.v.str.len != b.v.str.len) return (a.v.str.len < b.v.str.len) ? -1 : 1;
      return 0;
    case LEM_TUPLE:
    case LEM_LIST:
      if (a.v.seq == b.v.seq) return 0;
      mn = (a.v.seq->len < b.v.seq->len) ? a.v.seq->len : b.v.seq->len;
      for (i = 0; i < mn; i++) {
        c = lem_val_cmp(a.v.seq->items[i], b.v.seq->items[i]);
        if (c != 0) return c;
      }
      if (a.v.seq->len != b.v.seq->len) return (a.v.seq->len < b.v.seq->len) ? -1 : 1;
      return 0;
    case LEM_SET:
      if (a.v.set == b.v.set) return 0;
      return lem_set_cmp_nodes(a.v.set, b.v.set);
    case LEM_MAP:
      if (a.v.map == b.v.map) return 0;
      return lem_map_cmp_nodes(a.v.map, b.v.map);
    case LEM_REC:
      if (a.v.rec == b.v.rec) return 0;
      if (a.v.rec->type_sym != b.v.rec->type_sym) {
        return lem_sym_cmp_id(a.v.rec->type_sym, b.v.rec->type_sym);
      }
      for (i = 0; i < a.v.rec->nfields; i++) {
        LemVal bv = lem_rec_get(b, a.v.rec->fnames[i]);
        c = lem_val_cmp(a.v.rec->fvals[i], bv);
        if (c != 0) return c;
      }
      return 0;
    case LEM_ENUM:
      if (a.v.en == b.v.en) return 0;
      if (a.v.en->var_sym != b.v.en->var_sym) {
        return lem_sym_cmp_id(a.v.en->var_sym, b.v.en->var_sym);
      }
      mn = (a.v.en->nargs < b.v.en->nargs) ? a.v.en->nargs : b.v.en->nargs;
      for (i = 0; i < mn; i++) {
        c = lem_val_cmp(a.v.en->args[i], b.v.en->args[i]);
        if (c != 0) return c;
      }
      if (a.v.en->nargs != b.v.en->nargs) return (a.v.en->nargs < b.v.en->nargs) ? -1 : 1;
      return 0;
    case LEM_CLOS:
      return (a.v.clos == b.v.clos) ? 0 : ((a.v.clos < b.v.clos) ? -1 : 1);
  }
  return 0;
}

static inline int lem_val_eq(LemVal a, LemVal b) {
  if (a.tag != b.tag) return 0;
  if (a.tag == LEM_SYM) return a.v.sym == b.v.sym;
  if (a.tag == LEM_LIST || a.tag == LEM_TUPLE) {
    if (a.v.seq == b.v.seq) return 1;
    if (a.v.seq->len != b.v.seq->len) return 0;
  } else if (a.tag == LEM_SET) {
    uint32_t sa, sb;
    if (a.v.set == b.v.set) return 1;
    sa = a.v.set ? a.v.set->size : 0u;
    sb = b.v.set ? b.v.set->size : 0u;
    if (sa != sb) return 0;
  } else if (a.tag == LEM_MAP) {
    uint32_t sa, sb;
    if (a.v.map == b.v.map) return 1;
    sa = a.v.map ? a.v.map->size : 0u;
    sb = b.v.map ? b.v.map->size : 0u;
    if (sa != sb) return 0;
  }
  return lem_val_cmp(a, b) == 0;
}

/* ---- Arithmetic & List/Set/Map built-in operations ---- */

static inline LemVal lem_int_add(LemVal a, LemVal b) {
  return lem_mk_big(lem_big_add(a.v.big, b.v.big));
}

static inline LemVal lem_int_sub(LemVal a, LemVal b) {
  return lem_mk_big(lem_big_sub(a.v.big, b.v.big));
}

static inline LemVal lem_int_mul(LemVal a, LemVal b) {
  return lem_mk_big(lem_big_mul(a.v.big, b.v.big));
}

static inline LemVal lem_int_div(LemVal a, LemVal b) {
  return lem_mk_big(lem_big_div(a.v.big, b.v.big));
}

static inline LemVal lem_int_mod(LemVal a, LemVal b) {
  return lem_mk_big(lem_big_mod(a.v.big, b.v.big));
}

static inline LemVal lem_int_neg(LemVal a) {
  return lem_mk_big(lem_big_neg(a.v.big));
}

static inline LemVal lem_int_of_nat(LemVal a) {
  return a;
}

static inline LemVal lem_int_nat_abs(LemVal a) {
  return lem_mk_big(lem_big_abs(a.v.big));
}

static inline LemVal lem_list_len(LemVal xs) {
  if (xs.tag == LEM_STR) {
    return lem_mk_u64((uint64_t)xs.v.str.len);
  }
  return lem_mk_u64((uint64_t)xs.v.seq->len);
}

static inline LemVal lem_list_idx(LemVal xs, LemVal idx) {
  size_t i = (size_t)lem_big_to_u64(idx.v.big);
  if (xs.tag != LEM_LIST || !xs.v.seq || i >= xs.v.seq->len) {
    fprintf(stderr, "lemmy0: list index %lu out of bounds (len=%lu)\n",
            (unsigned long)i, (unsigned long)((xs.tag == LEM_LIST && xs.v.seq) ? xs.v.seq->len : 0));
    exit(2);
  }
  return xs.v.seq->items[i];
}

static inline LemVal lem_list_cons(LemVal h, LemVal t) {
  size_t n = t.v.seq->len;
  LemVal r = lem_mk_list(n + 1u, NULL);
  r.v.seq->items[0] = h;
  if (n > 0) {
    memcpy(r.v.seq->items + 1, t.v.seq->items, n * sizeof(LemVal));
  }
  return r;
}

static inline LemVal lem_concat(LemVal a, LemVal b) {
  if (a.tag == LEM_STR && b.tag == LEM_STR) {
    size_t na = a.v.str.len, nb = b.v.str.len;
    char *buf = (char *)lem_alloc(na + nb + 1u);
    if (na > 0) memcpy(buf, a.v.str.data, na);
    if (nb > 0) memcpy(buf + na, b.v.str.data, nb);
    return lem_mk_str_n(buf, na + nb);
  }
  {
    size_t na = a.v.seq->len, nb = b.v.seq->len, capacity;
    LemVal r;
    /* The empty list is an identity. Returning the existing header preserves
       value semantics: any later append transfers its spare capacity once. */
    if (na == 0u) return b;
    if (nb == 0u) return a;
    r = lem_mk_list(0u, NULL);
    if (nb > SIZE_MAX / sizeof(LemVal) || na > SIZE_MAX / sizeof(LemVal) - nb) {
      fprintf(stderr, "lemmy0: list too large\n"); exit(2);
    }
    if (na + nb <= a.v.seq->append_capacity) {
      /* Only the newest header may append to this buffer. Older aliases keep
         their original length and elements, but lose append permission. */
      r.v.seq->items = a.v.seq->items;
      r.v.seq->append_capacity = a.v.seq->append_capacity;
      a.v.seq->append_capacity = 0u;
    } else {
      capacity = na + nb;
      if (capacity < 8u) capacity = 8u;
      else if (capacity <= SIZE_MAX / sizeof(LemVal) / 2u) capacity *= 2u;
      r.v.seq->items = (LemVal *)lem_alloc(capacity * sizeof(LemVal));
      r.v.seq->append_capacity = capacity;
      if (na) memcpy(r.v.seq->items, a.v.seq->items, na * sizeof(LemVal));
    }
    r.v.seq->len = na + nb;
    if (nb) memmove(r.v.seq->items + na, b.v.seq->items, nb * sizeof(LemVal));
    return r;
  }
}

static inline LemVal lem_list_slice(LemVal xs, LemVal lo_v, LemVal hi_v) {
  size_t n = xs.v.seq->len;
  size_t lo = (size_t)lem_big_to_u64(lo_v.v.big);
  size_t hi = (size_t)lem_big_to_u64(hi_v.v.big);
  if (lo > n) lo = n;
  if (hi > n) hi = n;
  if (hi <= lo) return lem_mk_list(0u, NULL);
  xs.v.seq->append_capacity = 0u;
  {
    LemVal r;
    LemSeq *sq = (LemSeq *)lem_alloc(sizeof(LemSeq));
    sq->len = hi - lo;
    sq->append_capacity = 0u;
    sq->items = xs.v.seq->items + lo;
    memset(&r, 0, sizeof(r));
    r.tag = LEM_LIST;
    r.v.seq = sq;
    return r;
  }
}

static inline LemVal lem_list_range(LemVal n_v) {
  size_t n = (size_t)lem_big_to_u64(n_v.v.big);
  LemVal r = lem_mk_list(n, NULL);
  size_t i;
  for (i = 0; i < n; i++) {
    r.v.seq->items[i] = lem_mk_u64((uint64_t)i);
  }
  return r;
}

static inline LemVal lem_list_range2(LemVal lo_v, LemVal hi_v) {
  int64_t lo = lem_big_to_i64(lo_v.v.big);
  int64_t hi = lem_big_to_i64(hi_v.v.big);
  size_t n, i;
  LemVal r;
  if (hi <= lo) return lem_mk_list(0u, NULL);
  n = (size_t)(hi - lo);
  r = lem_mk_list(n, NULL);
  for (i = 0; i < n; i++) {
    r.v.seq->items[i] = lem_mk_i64(lo + (int64_t)i);
  }
  return r;
}

static inline LemVal lem_list_map(LemVal xs, LemVal fn) {
  size_t n = xs.v.seq->len, i;
  LemVal r = lem_mk_list(n, NULL);
  for (i = 0; i < n; i++) {
    r.v.seq->items[i] = lem_call_clos(fn, 1u, &xs.v.seq->items[i]);
  }
  return r;
}

static inline LemVal lem_list_foldl(LemVal xs, LemVal fn, LemVal init) {
  size_t n = xs.v.seq->len, i;
  LemVal acc = init;
  for (i = 0; i < n; i++) {
    LemVal args[2];
    args[0] = acc;
    args[1] = xs.v.seq->items[i];
    acc = lem_call_clos(fn, 2u, args);
  }
  return acc;
}

static inline LemVal lem_list_filter(LemVal xs, LemVal fn) {
  size_t n = xs.v.seq->len, i, cnt = 0;
  LemVal *tmp = (n > 0) ? (LemVal *)lem_alloc(n * sizeof(LemVal)) : NULL;
  for (i = 0; i < n; i++) {
    LemVal keep = lem_call_clos(fn, 1u, &xs.v.seq->items[i]);
    if (keep.v.b) {
      tmp[cnt++] = xs.v.seq->items[i];
    }
  }
  return lem_mk_list(cnt, tmp);
}

static inline LemVal lem_list_all(LemVal xs, LemVal fn) {
  size_t n = xs.v.seq->len, i;
  for (i = 0; i < n; i++) {
    LemVal ok = lem_call_clos(fn, 1u, &xs.v.seq->items[i]);
    if (!ok.v.b) return lem_mk_bool(0);
  }
  return lem_mk_bool(1);
}

static inline LemVal lem_list_any(LemVal xs, LemVal fn) {
  size_t n = xs.v.seq->len, i;
  for (i = 0; i < n; i++) {
    LemVal ok = lem_call_clos(fn, 1u, &xs.v.seq->items[i]);
    if (ok.v.b) return lem_mk_bool(1);
  }
  return lem_mk_bool(0);
}

static inline int lem_in_bool(LemVal elem, LemVal coll) {
  size_t i;
  if (coll.tag == LEM_SET) {
    const LemSetNode *cur = coll.v.set;
    while (cur) {
      int c = lem_val_cmp(elem, cur->key);
      if (c == 0) return 1;
      cur = (c < 0) ? cur->left : cur->right;
    }
    return 0;
  }
  if (coll.tag == LEM_LIST) {
    for (i = 0; i < coll.v.seq->len; i++) {
      if (lem_val_eq(elem, coll.v.seq->items[i])) return 1;
    }
  }
  return 0;
}

static inline uint32_t lem_set_h(const LemSetNode *n) {
  return n ? n->height : 0u;
}

static inline uint32_t lem_set_sz(const LemSetNode *n) {
  return n ? n->size : 0u;
}

static inline LemSetNode *lem_set_mk(LemVal k, LemSetNode *l, LemSetNode *r) {
  LemSetNode *n = (LemSetNode *)lem_alloc(sizeof(LemSetNode));
  uint32_t hl = lem_set_h(l), hr = lem_set_h(r);
  n->key = k;
  n->left = l;
  n->right = r;
  n->height = 1u + (hl > hr ? hl : hr);
  n->size = 1u + lem_set_sz(l) + lem_set_sz(r);
  return n;
}

static inline LemSetNode *lem_set_balance(LemVal k, LemSetNode *l, LemSetNode *r) {
  uint32_t hl = lem_set_h(l), hr = lem_set_h(r);
  if (hl > hr + 1u) {
    if (lem_set_h(l->left) >= lem_set_h(l->right)) {
      return lem_set_mk(l->key, l->left, lem_set_mk(k, l->right, r));
    } else {
      LemSetNode *lr = l->right;
      return lem_set_mk(lr->key, lem_set_mk(l->key, l->left, lr->left),
                        lem_set_mk(k, lr->right, r));
    }
  }
  if (hr > hl + 1u) {
    if (lem_set_h(r->right) >= lem_set_h(r->left)) {
      return lem_set_mk(r->key, lem_set_mk(k, l, r->left), r->right);
    } else {
      LemSetNode *rl = r->left;
      return lem_set_mk(rl->key, lem_set_mk(k, l, rl->left),
                        lem_set_mk(r->key, rl->right, r->right));
    }
  }
  return lem_set_mk(k, l, r);
}

static inline LemSetNode *lem_set_node_insert(LemSetNode *n, LemVal k, int *inserted) {
  int c;
  if (!n) {
    *inserted = 1;
    return lem_set_mk(k, NULL, NULL);
  }
  c = lem_val_cmp(k, n->key);
  if (c == 0) {
    *inserted = 0;
    return n;
  }
  if (c < 0) {
    LemSetNode *nl = lem_set_node_insert(n->left, k, inserted);
    if (!*inserted) return n;
    return lem_set_balance(n->key, nl, n->right);
  } else {
    LemSetNode *nr = lem_set_node_insert(n->right, k, inserted);
    if (!*inserted) return n;
    return lem_set_balance(n->key, n->left, nr);
  }
}

static inline LemSetNode *lem_set_from_sorted(const LemVal *items, size_t lo, size_t hi) {
  size_t mid;
  if (lo >= hi) return NULL;
  mid = lo + (hi - lo) / 2u;
  return lem_set_mk(items[mid],
                    lem_set_from_sorted(items, lo, mid),
                    lem_set_from_sorted(items, mid + 1u, hi));
}

static inline LemVal lem_mk_set_node(LemSetNode *root) {
  LemVal r;
  memset(&r, 0, sizeof(r));
  r.tag = LEM_SET;
  r.v.set = root;
  return r;
}

static inline LemVal lem_set_empty(void) {
  return lem_mk_set_node(NULL);
}

static inline LemVal lem_set_insert(LemVal s, LemVal x) {
  int inserted = 0;
  LemSetNode *nr = lem_set_node_insert(s.v.set, x, &inserted);
  if (!inserted) return s;
  return lem_mk_set_node(nr);
}

static inline LemVal lem_set_singleton(LemVal x) {
  return lem_mk_set_node(lem_set_mk(x, NULL, NULL));
}

static inline LemVal lem_set_of_list(LemVal xs) {
  size_t i;
  LemSetNode *root = NULL;
  for (i = 0; i < xs.v.seq->len; i++) {
    int inserted = 0;
    root = lem_set_node_insert(root, xs.v.seq->items[i], &inserted);
  }
  return lem_mk_set_node(root);
}

static inline LemVal lem_set_union(LemVal a, LemVal b) {
  LemSetNode *dst, *src;
  const LemSetNode *stk[64];
  size_t top = 0;
  if (a.v.set == b.v.set) return a;
  if (!a.v.set) return b;
  if (!b.v.set) return a;
  if (a.v.set->size >= b.v.set->size) {
    dst = a.v.set;
    src = b.v.set;
  } else {
    dst = b.v.set;
    src = a.v.set;
  }
  stk[top++] = src;
  while (top > 0) {
    const LemSetNode *cur = stk[--top];
    int inserted = 0;
    dst = lem_set_node_insert(dst, cur->key, &inserted);
    if (cur->right) stk[top++] = cur->right;
    if (cur->left) stk[top++] = cur->left;
  }
  return lem_mk_set_node(dst);
}

static inline LemVal lem_set_intersect(LemVal a, LemVal b) {
  const LemSetNode *sa[64], *sb[64];
  const LemSetNode *ca, *cb;
  size_t ta = 0, tb = 0, cnt = 0, cap;
  LemVal *tmp;
  if (a.v.set == b.v.set) return a;
  if (!a.v.set || !b.v.set) return lem_set_empty();
  cap = (a.v.set->size < b.v.set->size) ? a.v.set->size : b.v.set->size;
  tmp = (LemVal *)lem_alloc(cap * sizeof(LemVal));
  ca = a.v.set;
  cb = b.v.set;
  for (;;) {
    while (ca) { sa[ta++] = ca; ca = ca->left; }
    while (cb) { sb[tb++] = cb; cb = cb->left; }
    if (ta == 0 || tb == 0) break;
    {
      const LemSetNode *na = sa[ta - 1u];
      const LemSetNode *nb = sb[tb - 1u];
      int c = lem_val_cmp(na->key, nb->key);
      if (c == 0) {
        tmp[cnt++] = na->key;
        ta--;
        tb--;
        ca = na->right;
        cb = nb->right;
      } else if (c < 0) {
        ta--;
        ca = na->right;
      } else {
        tb--;
        cb = nb->right;
      }
    }
  }
  return lem_mk_set_node(lem_set_from_sorted(tmp, 0u, cnt));
}

static inline uint32_t lem_map_h(const LemMapData *n) {
  return n ? n->height : 0u;
}

static inline uint32_t lem_map_sz(const LemMapData *n) {
  return n ? n->size : 0u;
}

static inline LemMapData *lem_map_mk(LemVal k, LemVal v, LemMapData *l, LemMapData *r) {
  LemMapData *n = (LemMapData *)lem_alloc(sizeof(LemMapData));
  uint32_t hl = lem_map_h(l), hr = lem_map_h(r);
  n->key = k;
  n->val = v;
  n->left = l;
  n->right = r;
  n->height = 1u + (hl > hr ? hl : hr);
  n->size = 1u + lem_map_sz(l) + lem_map_sz(r);
  return n;
}

static inline LemMapData *lem_map_balance(LemVal k, LemVal v, LemMapData *l, LemMapData *r) {
  uint32_t hl = lem_map_h(l), hr = lem_map_h(r);
  if (hl > hr + 1u) {
    if (lem_map_h(l->left) >= lem_map_h(l->right)) {
      return lem_map_mk(l->key, l->val, l->left, lem_map_mk(k, v, l->right, r));
    } else {
      LemMapData *lr = l->right;
      return lem_map_mk(lr->key, lr->val, lem_map_mk(l->key, l->val, l->left, lr->left),
                        lem_map_mk(k, v, lr->right, r));
    }
  }
  if (hr > hl + 1u) {
    if (lem_map_h(r->right) >= lem_map_h(r->left)) {
      return lem_map_mk(r->key, r->val, lem_map_mk(k, v, l, r->left), r->right);
    } else {
      LemMapData *rl = r->left;
      return lem_map_mk(rl->key, rl->val, lem_map_mk(k, v, l, rl->left),
                        lem_map_mk(r->key, r->val, rl->right, r->right));
    }
  }
  return lem_map_mk(k, v, l, r);
}

static inline LemMapData *lem_map_node_insert(LemMapData *n, LemVal k, LemVal v) {
  int c;
  if (!n) return lem_map_mk(k, v, NULL, NULL);
  c = lem_val_cmp(k, n->key);
  if (c == 0) return lem_map_mk(k, v, n->left, n->right);
  if (c < 0) return lem_map_balance(n->key, n->val, lem_map_node_insert(n->left, k, v), n->right);
  return lem_map_balance(n->key, n->val, n->left, lem_map_node_insert(n->right, k, v));
}

static inline LemMapData *lem_map_node_remove_min(LemMapData *n, LemVal *out_k, LemVal *out_v) {
  if (!n->left) {
    *out_k = n->key;
    *out_v = n->val;
    return n->right;
  }
  return lem_map_balance(n->key, n->val, lem_map_node_remove_min(n->left, out_k, out_v), n->right);
}

static inline LemMapData *lem_map_node_remove(LemMapData *n, LemVal k, int *removed) {
  int c;
  if (!n) {
    *removed = 0;
    return NULL;
  }
  c = lem_val_cmp(k, n->key);
  if (c < 0) {
    LemMapData *nl = lem_map_node_remove(n->left, k, removed);
    if (!*removed) return n;
    return lem_map_balance(n->key, n->val, nl, n->right);
  }
  if (c > 0) {
    LemMapData *nr = lem_map_node_remove(n->right, k, removed);
    if (!*removed) return n;
    return lem_map_balance(n->key, n->val, n->left, nr);
  }
  *removed = 1;
  if (!n->left) return n->right;
  if (!n->right) return n->left;
  {
    LemVal mk, mv;
    LemMapData *nr = lem_map_node_remove_min(n->right, &mk, &mv);
    return lem_map_balance(mk, mv, n->left, nr);
  }
}

static inline LemVal lem_mk_map_node(LemMapData *root) {
  LemVal r;
  memset(&r, 0, sizeof(r));
  r.tag = LEM_MAP;
  r.v.map = root;
  return r;
}

static inline LemVal lem_map_empty(void) {
  return lem_mk_map_node(NULL);
}

static inline LemVal lem_mk_none(void) {
  return lem_mk_enum(lem_intern_sym("none"), 0u, NULL);
}

static inline LemVal lem_mk_some(LemVal v) {
  return lem_mk_enum(lem_intern_sym("some"), 1u, &v);
}

static inline LemVal lem_map_lookup(LemVal m, LemVal k) {
  const LemMapData *cur = m.v.map;
  while (cur) {
    int c = lem_val_cmp(k, cur->key);
    if (c == 0) return lem_mk_some(cur->val);
    cur = (c < 0) ? cur->left : cur->right;
  }
  return lem_mk_none();
}

static inline LemVal lem_map_contains(LemVal m, LemVal k) {
  const LemMapData *cur = m.v.map;
  while (cur) {
    int c = lem_val_cmp(k, cur->key);
    if (c == 0) return lem_mk_bool(1);
    cur = (c < 0) ? cur->left : cur->right;
  }
  return lem_mk_bool(0);
}

static inline LemVal lem_map_insert(LemVal m, LemVal k, LemVal v) {
  return lem_mk_map_node(lem_map_node_insert(m.v.map, k, v));
}

static inline LemVal lem_map_remove(LemVal m, LemVal k) {
  int removed = 0;
  LemMapData *nr = lem_map_node_remove(m.v.map, k, &removed);
  if (!removed) return m;
  return lem_mk_map_node(nr);
}

/* ---- Lexical capability handler frame stack ---- */

typedef LemVal (*LemHandlerDispatchFn)(LemVal *state, uint32_t method_sym, size_t nargs, const LemVal *args);

typedef struct LemHandlerFrame {
  uint32_t cap_sym;
  LemVal *state;
  LemHandlerDispatchFn dispatch;
  struct LemHandlerFrame *prev;
} LemHandlerFrame;

#ifdef LEMMY0D_RT_IMPL
LemHandlerFrame *lem_handler_top = NULL;
#else
extern LemHandlerFrame *lem_handler_top;
#endif

static inline LemVal lem_cap_call(uint32_t cap_sym, uint32_t method_sym, size_t nargs, const LemVal *args) {
  LemHandlerFrame *f = lem_handler_top;
  while (f) {
    if (f->cap_sym == cap_sym) {
      return f->dispatch(f->state, method_sym, nargs, args);
    }
    f = f->prev;
  }
  fprintf(stderr, "lemmy0: unhandled capability call %s.%s\n",
          lem_sym_str(cap_sym), lem_sym_str(method_sym));
  exit(2);
}

/* ---- Demand assertion table entry for --check-demands ---- */

typedef struct LemDemandProp {
  const char *file;
  int line;
  int is_exists;
  size_t nvars;
  const char *const *var_names;
  const char *const *var_types;
  int (*eval_guard)(const LemVal *vars);
  int (*eval_body)(const LemVal *vars);
} LemDemandProp;

#endif /* LEMMY0D_RT_H */
