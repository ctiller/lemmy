/* Compact a single-threaded generated frame at block boundaries. Only erased
   Core values (Bits/Agg), plus uninitialized register sentinels, are roots.
   C stack frames and mapped/stack byte allocations have separate lifetimes. */
#ifndef LEMMY0_CORE_GC_H
#define LEMMY0_CORE_GC_H

#include "bootstrap/lemmy0d_rt.h"

typedef struct LemCoreSaved {
  int kind; /* 0: uninitialized, 1: Bits, 2: Agg */
  uint64_t width;
  uint32_t limbs[4];
  size_t count;
  struct LemCoreSaved *items;
} LemCoreSaved;

static void *lem_core_malloc(size_t n) {
  void *p = malloc(n ? n : 1u);
  if (!p) {
    fprintf(stderr, "lemmy0: out of memory saving Core registers\n");
    exit(2);
  }
  return p;
}

static void lem_core_save(LemCoreSaved *out, LemVal v) {
  size_t i;
  memset(out, 0, sizeof(*out));
  if (v.tag == LEM_UNIT) return;
  if (v.tag == LEM_ENUM &&
      v.v.en->var_sym == lem_intern_sym("Val.Bits")) {
    LemBig *bits = v.v.en->args[1].v.big;
    out->kind = 1;
    out->width = lem_big_to_u64(v.v.en->args[0].v.big);
    if (bits->len > 4u || bits->sign < 0) abort();
    for (i = 0; i < bits->len; i++) out->limbs[i] = bits->limbs[i];
  } else if (v.tag == LEM_ENUM &&
             v.v.en->var_sym == lem_intern_sym("Val.Agg")) {
    LemSeq *seq = v.v.en->args[0].v.seq;
    out->kind = 2;
    out->count = seq->len;
    out->items = (LemCoreSaved *)lem_core_malloc(seq->len * sizeof(*out->items));
    for (i = 0; i < seq->len; i++) lem_core_save(&out->items[i], seq->items[i]);
  } else {
    /* This is an emitter invariant, not a source-program failure. */
    abort();
  }
}

static LemVal lem_core_restore(LemCoreSaved *saved) {
  size_t i;
  if (saved->kind == 1) {
    LemBig *bits = (LemBig *)lem_alloc(sizeof(*bits));
    LemVal args[2];
    bits->sign = 1;
    bits->len = 4u;
    bits->limbs = (uint32_t *)lem_alloc(sizeof(saved->limbs));
    memcpy(bits->limbs, saved->limbs, sizeof(saved->limbs));
    args[0] = lem_mk_u64(saved->width);
    args[1] = lem_mk_big(lem_big_norm(bits));
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2u, args);
  }
  if (saved->kind == 2) {
    LemVal *items = (LemVal *)lem_alloc(saved->count * sizeof(*items));
    LemVal seq;
    for (i = 0; i < saved->count; i++) items[i] = lem_core_restore(&saved->items[i]);
    free(saved->items);
    seq = lem_mk_list(saved->count, items);
    return lem_mk_enum(lem_intern_sym("Val.Agg"), 1u, &seq);
  }
  return lem_mk_unit();
}

static inline void lem_core_collect(LemArenaMark mark, size_t count, LemVal **roots) {
  size_t i;
  LemCoreSaved *saved = (LemCoreSaved *)lem_core_malloc(count * sizeof(*saved));
  for (i = 0; i < count; i++) lem_core_save(&saved[i], *roots[i]);
  lem_arena_reset(mark);
  for (i = 0; i < count; i++) *roots[i] = lem_core_restore(&saved[i]);
  free(saved);
}

#endif
