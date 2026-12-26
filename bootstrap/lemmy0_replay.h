/* Test-only replay binary codec, lossless argv loader, and C99 runner hooks.
   Included only by the driver (LEM_REPLAY_DRIVER) and test compiles
   (LEM_TEST_ARGV / LEM_REPLAY_TEST). Production .core builds pay zero cost. */
#ifndef LEMMY0_REPLAY_H
#define LEMMY0_REPLAY_H

#include <limits.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define LEM_REPLAY_FORMAT_VER 1u
#define LEM_REPLAY_CAND_VER "replay-cand-v2"
#define LEM_REPLAY_MAX_DEPTH 128u
#define LEM_REPLAY_MAX_BYTES (64u * 1024u * 1024u)
#define LEM_REPLAY_MAX_ITEMS 1048576u
#define LEM_REPLAY_MAX_LIMBS 1024u

/* Trace record tags */
#define LEM_TR_EVENT_VAL 0x01u
#define LEM_TR_CAPTURE_ERR 0xFEu
#define LEM_TR_TERMINAL 0xFFu

/* ---- Generic bounds-checked binary buffer & reader ---- */

#if defined(LEM_REPLAY_DRIVER) || defined(LEM_REPLAY_TEST)

typedef struct LemBinBuf {
  uint8_t *data;
  size_t len;
  size_t cap;
  int err;
} LemBinBuf;

typedef struct LemBinReader {
  const uint8_t *data;
  size_t len;
  size_t pos;
  int err;
} LemBinReader;

static inline void lem_bin_buf_init(LemBinBuf *b) {
  b->data = NULL;
  b->len = 0u;
  b->cap = 0u;
  b->err = 0;
}

static inline void lem_bin_buf_free(LemBinBuf *b) {
  free(b->data);
  b->data = NULL;
  b->len = 0u;
  b->cap = 0u;
  b->err = 0;
}

static inline int lem_bin_reserve(LemBinBuf *b, size_t add) {
  size_t need, ncap;
  uint8_t *nd;
  if (b->err) return 0;
  if (add > SIZE_MAX - b->len) { b->err = 1; return 0; }
  need = b->len + add;
  if (need <= b->cap) return 1;
  ncap = b->cap ? b->cap : 256u;
  while (ncap < need) {
    if (ncap > SIZE_MAX / 2u) { ncap = need; break; }
    ncap *= 2u;
  }
  nd = (uint8_t *)realloc(b->data, ncap);
  if (!nd) { b->err = 1; return 0; }
  b->data = nd;
  b->cap = ncap;
  return 1;
}

static inline void lem_bin_put_bytes(LemBinBuf *b, const void *src, size_t n) {
  if (n == 0u) return;
  if (!lem_bin_reserve(b, n)) return;
  memcpy(b->data + b->len, src, n);
  b->len += n;
}

static inline void lem_bin_put_u8(LemBinBuf *b, uint8_t v) {
  lem_bin_put_bytes(b, &v, 1u);
}

static inline void lem_bin_put_u32(LemBinBuf *b, uint32_t v) {
  uint8_t tmp[4];
  tmp[0] = (uint8_t)(v & 0xFFu);
  tmp[1] = (uint8_t)((v >> 8u) & 0xFFu);
  tmp[2] = (uint8_t)((v >> 16u) & 0xFFu);
  tmp[3] = (uint8_t)((v >> 24u) & 0xFFu);
  lem_bin_put_bytes(b, tmp, 4u);
}

static inline void lem_bin_put_u64(LemBinBuf *b, uint64_t v) {
  lem_bin_put_u32(b, (uint32_t)(v & 0xFFFFFFFFULL));
  lem_bin_put_u32(b, (uint32_t)(v >> 32u));
}

static inline void lem_bin_put_str(LemBinBuf *b, const char *s, size_t len) {
  if (len > UINT32_MAX || len > LEM_REPLAY_MAX_BYTES) { b->err = 1; return; }
  lem_bin_put_u32(b, (uint32_t)len);
  lem_bin_put_bytes(b, s, len);
}

static inline int lem_bin_get_bytes(LemBinReader *r, void *dst, size_t n) {
  if (r->err || n > r->len - r->pos) { r->err = 1; return 0; }
  if (n > 0u) memcpy(dst, r->data + r->pos, n);
  r->pos += n;
  return 1;
}

static inline uint8_t lem_bin_get_u8(LemBinReader *r) {
  uint8_t v = 0u;
  (void)lem_bin_get_bytes(r, &v, 1u);
  return v;
}

static inline uint32_t lem_bin_get_u32(LemBinReader *r) {
  uint8_t tmp[4] = { 0, 0, 0, 0 };
  if (!lem_bin_get_bytes(r, tmp, 4u)) return 0u;
  return (uint32_t)tmp[0] | ((uint32_t)tmp[1] << 8u) |
         ((uint32_t)tmp[2] << 16u) | ((uint32_t)tmp[3] << 24u);
}

static inline uint64_t lem_bin_get_u64(LemBinReader *r) {
  uint64_t lo = (uint64_t)lem_bin_get_u32(r);
  uint64_t hi = (uint64_t)lem_bin_get_u32(r);
  return lo | (hi << 32u);
}

static inline uint8_t *lem_bin_read_whole_file(const char *path, size_t *out_len) {
  FILE *fp;
  long fsz;
  uint8_t *buf;
  size_t nread;
  *out_len = 0u;
  if (!path || !path[0]) return NULL;
  fp = fopen(path, "rb");
  if (!fp) return NULL;
  if (fseek(fp, 0L, SEEK_END) != 0) { fclose(fp); return NULL; }
  fsz = ftell(fp);
  if (fsz < 0 || (unsigned long)fsz > (unsigned long)LEM_REPLAY_MAX_BYTES) {
    fclose(fp);
    return NULL;
  }
  if (fseek(fp, 0L, SEEK_SET) != 0) { fclose(fp); return NULL; }
  buf = (uint8_t *)malloc((size_t)fsz + 1u);
  if (!buf) { fclose(fp); return NULL; }
  nread = (fsz > 0) ? fread(buf, 1u, (size_t)fsz, fp) : 0u;
  fclose(fp);
  if (nread != (size_t)fsz) { free(buf); return NULL; }
  buf[nread] = 0u;
  *out_len = nread;
  return buf;
}

static inline int lem_bin_write_whole_file(const char *path, const uint8_t *data, size_t len) {
  FILE *fp = fopen(path, "wb");
  int ok;
  if (!fp) return 0;
  ok = (len == 0u || fwrite(data, 1u, len, fp) == len);
  if (fclose(fp) != 0) ok = 0;
  return ok;
}

static inline void lem_bin_write_val(LemBinBuf *b, LemVal v, unsigned depth);

static inline void lem_bin_write_set_nodes(LemBinBuf *b, const LemSetNode *n, unsigned depth) {
  if (!n || b->err) return;
  lem_bin_write_set_nodes(b, n->left, depth);
  lem_bin_write_val(b, n->key, depth + 1u);
  lem_bin_write_set_nodes(b, n->right, depth);
}

static inline void lem_bin_write_map_nodes(LemBinBuf *b, const LemMapData *n, unsigned depth) {
  if (!n || b->err) return;
  lem_bin_write_map_nodes(b, n->left, depth);
  lem_bin_write_val(b, n->key, depth + 1u);
  lem_bin_write_val(b, n->val, depth + 1u);
  lem_bin_write_map_nodes(b, n->right, depth);
}

static inline void lem_bin_write_val(LemBinBuf *b, LemVal v, unsigned depth) {
  size_t i;
  if (b->err) return;
  if (depth > LEM_REPLAY_MAX_DEPTH) { b->err = 1; return; }
  lem_bin_put_u8(b, (uint8_t)v.tag);
  switch (v.tag) {
    case LEM_UNIT:
      break;
    case LEM_BOOL:
      lem_bin_put_u8(b, v.v.b ? 1u : 0u);
      break;
    case LEM_INT: {
      const LemBig *bg = v.v.big;
      uint8_t sg = (bg->sign < 0) ? 2u : (bg->sign > 0 ? 1u : 0u);
      if (bg->len > LEM_REPLAY_MAX_LIMBS) { b->err = 1; return; }
      lem_bin_put_u8(b, sg);
      lem_bin_put_u32(b, (uint32_t)bg->len);
      for (i = 0u; i < bg->len; i++) lem_bin_put_u32(b, bg->limbs[i]);
      break;
    }
    case LEM_SYM: {
      const char *s = lem_sym_str(v.v.sym);
      size_t sl = (v.v.sym < lem_sym_cnt) ? lem_sym_len[v.v.sym] : strlen(s);
      lem_bin_put_str(b, s, sl);
      break;
    }
    case LEM_STR:
      lem_bin_put_str(b, v.v.str.data ? v.v.str.data : "", v.v.str.len);
      break;
    case LEM_TUPLE:
    case LEM_LIST:
      if (v.v.seq->len > LEM_REPLAY_MAX_ITEMS) { b->err = 1; return; }
      lem_bin_put_u32(b, (uint32_t)v.v.seq->len);
      for (i = 0u; i < v.v.seq->len; i++) {
        lem_bin_write_val(b, v.v.seq->items[i], depth + 1u);
      }
      break;
    case LEM_SET: {
      uint32_t cnt = v.v.set ? v.v.set->size : 0u;
      if (cnt > LEM_REPLAY_MAX_ITEMS) { b->err = 1; return; }
      lem_bin_put_u32(b, cnt);
      lem_bin_write_set_nodes(b, v.v.set, depth);
      break;
    }
    case LEM_MAP: {
      uint32_t cnt = v.v.map ? v.v.map->size : 0u;
      if (cnt > LEM_REPLAY_MAX_ITEMS) { b->err = 1; return; }
      lem_bin_put_u32(b, cnt);
      lem_bin_write_map_nodes(b, v.v.map, depth);
      break;
    }
    case LEM_REC: {
      const LemRecData *rd = v.v.rec;
      const char *tn = lem_sym_str(rd->type_sym);
      size_t tl = (rd->type_sym < lem_sym_cnt) ? lem_sym_len[rd->type_sym] : strlen(tn);
      if (rd->nfields > LEM_REPLAY_MAX_ITEMS) { b->err = 1; return; }
      lem_bin_put_str(b, tn, tl);
      lem_bin_put_u32(b, (uint32_t)rd->nfields);
      for (i = 0u; i < rd->nfields; i++) {
        const char *fn = lem_sym_str(rd->fnames[i]);
        size_t fl = (rd->fnames[i] < lem_sym_cnt) ? lem_sym_len[rd->fnames[i]] : strlen(fn);
        lem_bin_put_str(b, fn, fl);
        lem_bin_write_val(b, rd->fvals[i], depth + 1u);
      }
      break;
    }
    case LEM_ENUM: {
      const LemEnumData *ed = v.v.en;
      const char *vn = lem_sym_str(ed->var_sym);
      size_t vl = (ed->var_sym < lem_sym_cnt) ? lem_sym_len[ed->var_sym] : strlen(vn);
      if (ed->nargs > LEM_REPLAY_MAX_ITEMS) { b->err = 1; return; }
      lem_bin_put_str(b, vn, vl);
      lem_bin_put_u32(b, (uint32_t)ed->nargs);
      for (i = 0u; i < ed->nargs; i++) {
        lem_bin_write_val(b, ed->args[i], depth + 1u);
      }
      break;
    }
    default:
      b->err = 1;
      break;
  }
}

static inline uint32_t lem_bin_read_sym(LemBinReader *r) {
  uint32_t len = lem_bin_get_u32(r);
  const char *p;
  if (r->err || len > LEM_REPLAY_MAX_BYTES || (size_t)len > r->len - r->pos) {
    r->err = 1;
    return 0u;
  }
  p = (const char *)(r->data + r->pos);
  r->pos += (size_t)len;
  return lem_intern_sym_n(p, (size_t)len);
}

static inline LemVal lem_bin_read_val(LemBinReader *r, unsigned depth) {
  uint8_t tag;
  size_t i;
  if (r->err || depth > LEM_REPLAY_MAX_DEPTH) {
    r->err = 1;
    return lem_mk_unit();
  }
  tag = lem_bin_get_u8(r);
  if (r->err) return lem_mk_unit();
  switch ((LemTag)tag) {
    case LEM_UNIT:
      return lem_mk_unit();
    case LEM_BOOL: {
      uint8_t bv = lem_bin_get_u8(r);
      if (r->err || bv > 1u) { r->err = 1; return lem_mk_unit(); }
      return lem_mk_bool((int)bv);
    }
    case LEM_INT: {
      uint8_t sg = lem_bin_get_u8(r);
      uint32_t nlimbs = lem_bin_get_u32(r);
      LemBig *bg;
      if (r->err || sg > 2u || nlimbs > LEM_REPLAY_MAX_LIMBS) {
        r->err = 1;
        return lem_mk_unit();
      }
      if (sg == 0u) {
        if (nlimbs != 0u) { r->err = 1; return lem_mk_unit(); }
        return lem_mk_big(lem_big_zero());
      }
      bg = (LemBig *)lem_alloc(sizeof(LemBig));
      bg->sign = (sg == 2u) ? -1 : 1;
      bg->len = (size_t)nlimbs;
      bg->limbs = (nlimbs > 0u) ? (uint32_t *)lem_alloc((size_t)nlimbs * sizeof(uint32_t)) : NULL;
      for (i = 0u; i < (size_t)nlimbs; i++) bg->limbs[i] = lem_bin_get_u32(r);
      if (r->err) return lem_mk_unit();
      return lem_mk_big(lem_big_norm(bg));
    }
    case LEM_SYM:
      return lem_mk_sym_id(lem_bin_read_sym(r));
    case LEM_STR: {
      uint32_t len = lem_bin_get_u32(r);
      const char *p;
      if (r->err || len > LEM_REPLAY_MAX_BYTES || (size_t)len > r->len - r->pos) {
        r->err = 1;
        return lem_mk_unit();
      }
      p = (const char *)(r->data + r->pos);
      r->pos += (size_t)len;
      return lem_mk_str_n(p, (size_t)len);
    }
    case LEM_TUPLE:
    case LEM_LIST: {
      uint32_t len = lem_bin_get_u32(r);
      LemVal *items;
      if (r->err || len > LEM_REPLAY_MAX_ITEMS) { r->err = 1; return lem_mk_unit(); }
      items = (len > 0u) ? (LemVal *)lem_alloc((size_t)len * sizeof(LemVal)) : NULL;
      for (i = 0u; i < (size_t)len; i++) {
        items[i] = lem_bin_read_val(r, depth + 1u);
        if (r->err) return lem_mk_unit();
      }
      return ((LemTag)tag == LEM_TUPLE) ? lem_mk_tuple((size_t)len, items)
                                        : lem_mk_list((size_t)len, items);
    }
    case LEM_SET: {
      uint32_t cnt = lem_bin_get_u32(r);
      LemVal s = lem_set_empty();
      if (r->err || cnt > LEM_REPLAY_MAX_ITEMS) { r->err = 1; return lem_mk_unit(); }
      for (i = 0u; i < (size_t)cnt; i++) {
        LemVal k = lem_bin_read_val(r, depth + 1u);
        if (r->err) return lem_mk_unit();
        s = lem_set_insert(s, k);
      }
      return s;
    }
    case LEM_MAP: {
      uint32_t cnt = lem_bin_get_u32(r);
      LemVal m = lem_map_empty();
      if (r->err || cnt > LEM_REPLAY_MAX_ITEMS) { r->err = 1; return lem_mk_unit(); }
      for (i = 0u; i < (size_t)cnt; i++) {
        LemVal k = lem_bin_read_val(r, depth + 1u);
        LemVal val = lem_bin_read_val(r, depth + 1u);
        if (r->err) return lem_mk_unit();
        m = lem_map_insert(m, k, val);
      }
      return m;
    }
    case LEM_REC: {
      uint32_t tsym = lem_bin_read_sym(r);
      uint32_t nf = lem_bin_get_u32(r);
      uint32_t *fnames;
      LemVal *fvals;
      if (r->err || nf > LEM_REPLAY_MAX_ITEMS) { r->err = 1; return lem_mk_unit(); }
      fnames = (nf > 0u) ? (uint32_t *)lem_alloc((size_t)nf * sizeof(uint32_t)) : NULL;
      fvals = (nf > 0u) ? (LemVal *)lem_alloc((size_t)nf * sizeof(LemVal)) : NULL;
      for (i = 0u; i < (size_t)nf; i++) {
        fnames[i] = lem_bin_read_sym(r);
        fvals[i] = lem_bin_read_val(r, depth + 1u);
        if (r->err) return lem_mk_unit();
      }
      return lem_mk_rec(tsym, (size_t)nf, fnames, fvals);
    }
    case LEM_ENUM: {
      uint32_t vsym = lem_bin_read_sym(r);
      uint32_t na = lem_bin_get_u32(r);
      LemVal *args;
      if (r->err || na > LEM_REPLAY_MAX_ITEMS) { r->err = 1; return lem_mk_unit(); }
      args = (na > 0u) ? (LemVal *)lem_alloc((size_t)na * sizeof(LemVal)) : NULL;
      for (i = 0u; i < (size_t)na; i++) {
        args[i] = lem_bin_read_val(r, depth + 1u);
        if (r->err) return lem_mk_unit();
      }
      return lem_mk_enum(vsym, (size_t)na, args);
    }
    default:
      r->err = 1;
      return lem_mk_unit();
  }
}

/* ---- Single-thread atomic-cell span tracking (test-only) ---- */

typedef struct LemAtomicSpan {
  uint64_t base;
  uint64_t width;
} LemAtomicSpan;

typedef struct LemAtomicSpanSet {
  LemAtomicSpan *items;
  size_t len;
  size_t cap;
} LemAtomicSpanSet;

static inline void lem_atomic_spans_free(LemAtomicSpanSet *s) {
  free(s->items);
  s->items = NULL;
  s->len = 0u;
  s->cap = 0u;
}

static inline int lem_atomic_spans_check_plain_write(const LemAtomicSpanSet *s,
                                                     uint64_t addr, size_t sz) {
  uint64_t alast;
  size_t i;
  if (sz == 0u || s->len == 0u) return 1;
  if ((uint64_t)(sz - 1u) > UINT64_MAX - addr) return 1;
  alast = addr + (uint64_t)(sz - 1u);
  for (i = 0u; i < s->len; i++) {
    uint64_t ca = s->items[i].base;
    uint64_t clast = ca + (s->items[i].width - 1ULL);
    if (!(alast < ca || clast < addr)) {
      if (!(addr <= ca && clast <= alast)) return 0;
    }
  }
  return 1;
}

static inline void lem_atomic_spans_drop_range(LemAtomicSpanSet *s,
                                               uint64_t addr, size_t sz) {
  uint64_t alast;
  size_t i = 0u;
  if (sz == 0u || s->len == 0u) return;
  alast = ((uint64_t)(sz - 1u) > UINT64_MAX - addr)
      ? UINT64_MAX : (addr + (uint64_t)(sz - 1u));
  while (i < s->len) {
    uint64_t ca = s->items[i].base;
    uint64_t clast = ca + (s->items[i].width - 1ULL);
    if (!(alast < ca || clast < addr)) {
      s->items[i] = s->items[--s->len];
    } else {
      i++;
    }
  }
}

static inline int lem_atomic_spans_access(LemAtomicSpanSet *s,
                                          uint64_t addr, size_t width) {
  uint64_t alast;
  size_t i;
  if (width == 0u || (uint64_t)(width - 1u) > UINT64_MAX - addr) return 0;
  alast = addr + (uint64_t)(width - 1u);
  for (i = 0u; i < s->len; i++) {
    uint64_t ca = s->items[i].base;
    uint64_t cw = s->items[i].width;
    uint64_t clast = ca + (cw - 1ULL);
    if (!(alast < ca || clast < addr)) {
      return (ca == addr && cw == (uint64_t)width) ? 1 : 0;
    }
  }
  if (s->len == s->cap) {
    size_t nc = s->cap ? s->cap * 2u : 16u;
    LemAtomicSpan *ni;
    if (nc > LEM_REPLAY_MAX_ITEMS) return -1;
    ni = (LemAtomicSpan *)realloc(s->items, nc * sizeof(LemAtomicSpan));
    if (!ni) return -1;
    s->items = ni;
    s->cap = nc;
  }
  s->items[s->len].base = addr;
  s->items[s->len].width = (uint64_t)width;
  s->len++;
  return 1;
}

#endif /* LEM_REPLAY_DRIVER || LEM_REPLAY_TEST */

/* ---- Driver-side binary file codecs ---- */

#ifdef LEM_REPLAY_DRIVER

static inline int lem_replay_write_args_file(const char *path, LemVal lv_args) {
  LemBinBuf b;
  size_t i, j;
  int ok;
  lem_bin_buf_init(&b);
  lem_bin_put_bytes(&b, "LMAR", 4u);
  if (lv_args.v.seq->len > LEM_REPLAY_MAX_ITEMS) { lem_bin_buf_free(&b); return 0; }
  lem_bin_put_u32(&b, (uint32_t)lv_args.v.seq->len);
  for (i = 0u; i < lv_args.v.seq->len; i++) {
    LemVal bs = lv_args.v.seq->items[i];
    if (bs.v.seq->len > LEM_REPLAY_MAX_BYTES) { lem_bin_buf_free(&b); return 0; }
    lem_bin_put_u32(&b, (uint32_t)bs.v.seq->len);
    for (j = 0u; j < bs.v.seq->len; j++) {
      uint64_t bv = lem_big_to_u64(bs.v.seq->items[j].v.big);
      lem_bin_put_u8(&b, (uint8_t)(bv & 0xFFu));
    }
  }
  ok = (!b.err && lem_bin_write_whole_file(path, b.data, b.len));
  lem_bin_buf_free(&b);
  return ok;
}

static inline int lem_replay_write_resp_file(const char *path, LemVal lv_resps) {
  LemBinBuf b;
  size_t i;
  int ok;
  lem_bin_buf_init(&b);
  lem_bin_put_bytes(&b, "LMRP", 4u);
  lem_bin_put_u32(&b, LEM_REPLAY_FORMAT_VER);
  if (lv_resps.v.seq->len > LEM_REPLAY_MAX_ITEMS) { lem_bin_buf_free(&b); return 0; }
  lem_bin_put_u32(&b, (uint32_t)lv_resps.v.seq->len);
  for (i = 0u; i < lv_resps.v.seq->len; i++) {
    lem_bin_write_val(&b, lv_resps.v.seq->items[i], 0u);
  }
  ok = (!b.err && lem_bin_write_whole_file(path, b.data, b.len));
  lem_bin_buf_free(&b);
  return ok;
}

static inline int lem_replay_read_trace_file(const char *path, LemVal *events_out, LemVal *status_out,
                                      char *err_out, size_t err_cap) {
  size_t flen = 0u;
  uint8_t *buf = lem_bin_read_whole_file(path, &flen);
  LemBinReader r;
  uint8_t hdr[4];
  uint32_t ver;
  LemVal *evs = NULL;
  size_t nevs = 0u, cap = 0u;
  int saw_term = 0;

  *events_out = lem_mk_list(0u, NULL);
  *status_out = lem_mk_enum(lem_intern_sym("Status.Running"), 0u, NULL);
  if (err_cap > 0u) err_out[0] = '\0';
  if (!buf) {
    snprintf(err_out, err_cap, "missing_trace_file");
    return 0;
  }
  r.data = buf;
  r.len = flen;
  r.pos = 0u;
  r.err = 0;
  if (!lem_bin_get_bytes(&r, hdr, 4u) || memcmp(hdr, "LMTR", 4u) != 0) {
    free(buf);
    snprintf(err_out, err_cap, "bad_trace_magic");
    return 0;
  }
  ver = lem_bin_get_u32(&r);
  if (r.err || ver != LEM_REPLAY_FORMAT_VER) {
    free(buf);
    snprintf(err_out, err_cap, "bad_trace_version");
    return 0;
  }
  while (r.pos < r.len) {
    uint8_t tag = lem_bin_get_u8(&r);
    if (r.err) break;
    if (tag == LEM_TR_EVENT_VAL) {
      LemVal ev = lem_bin_read_val(&r, 0u);
      if (r.err) break;
      if (nevs == cap) {
        size_t ncap = cap ? cap * 2u : 16u;
        LemVal *ne;
        if (ncap > LEM_REPLAY_MAX_ITEMS) { r.err = 1; break; }
        ne = (LemVal *)realloc(evs, ncap * sizeof(LemVal));
        if (!ne) { r.err = 1; break; }
        evs = ne;
        cap = ncap;
      }
      evs[nevs++] = ev;
    } else if (tag == LEM_TR_CAPTURE_ERR) {
      uint32_t mlen = lem_bin_get_u32(&r);
      if (r.err || mlen > 4096u || (size_t)mlen > r.len - r.pos) {
        snprintf(err_out, err_cap, "corrupt_capture_error");
      } else {
        size_t cp = ((size_t)mlen < err_cap - 1u) ? (size_t)mlen : (err_cap - 1u);
        memcpy(err_out, r.data + r.pos, cp);
        err_out[cp] = '\0';
      }
      *events_out = lem_mk_list(nevs, evs);
      free(evs);
      free(buf);
      return 0;
    } else if (tag == LEM_TR_TERMINAL) {
      LemVal st = lem_bin_read_val(&r, 0u);
      if (r.err) break;
      *status_out = st;
      saw_term = 1;
      break;
    } else {
      snprintf(err_out, err_cap, "unknown_trace_record");
      *events_out = lem_mk_list(nevs, evs);
      free(evs);
      free(buf);
      return 0;
    }
  }
  *events_out = lem_mk_list(nevs, evs);
  free(evs);
  if (r.err || !saw_term || r.pos != r.len) {
    if (err_out[0] == '\0') {
      snprintf(err_out, err_cap, saw_term ? "trailing_trace_bytes" : "incomplete_trace");
    }
    free(buf);
    return 0;
  }
  free(buf);
  return 1;
}

typedef struct LemReplayFailureRecord {
  uint32_t format_ver;
  char cand_ver[64];
  char file[512];
  int32_t line;
  uint64_t seed;
  uint64_t draw;
  char runner[64];
  int has_capture_err;
  char capture_err[512];
  uint64_t attempts;
  uint64_t steps;
  LemVal input;
  LemVal observed;
  LemVal candidates;
  LemVal result;
} LemReplayFailureRecord;

static inline int lem_replay_write_fail_file(const char *path, const LemReplayFailureRecord *rec) {
  LemBinBuf b;
  int ok;
  lem_bin_buf_init(&b);
  lem_bin_put_bytes(&b, "LMFR", 4u);
  lem_bin_put_u32(&b, rec->format_ver);
  lem_bin_put_str(&b, rec->cand_ver, strlen(rec->cand_ver));
  lem_bin_put_str(&b, rec->file, strlen(rec->file));
  lem_bin_put_u32(&b, (uint32_t)rec->line);
  lem_bin_put_u64(&b, rec->seed);
  lem_bin_put_u64(&b, rec->draw);
  lem_bin_put_str(&b, rec->runner, strlen(rec->runner));
  lem_bin_put_u8(&b, rec->has_capture_err ? 1u : 0u);
  lem_bin_put_str(&b, rec->capture_err, strlen(rec->capture_err));
  lem_bin_put_u64(&b, rec->attempts);
  lem_bin_put_u64(&b, rec->steps);
  lem_bin_write_val(&b, rec->input, 0u);
  lem_bin_write_val(&b, rec->observed, 0u);
  lem_bin_write_val(&b, rec->candidates, 0u);
  lem_bin_write_val(&b, rec->result, 0u);
  ok = (!b.err && lem_bin_write_whole_file(path, b.data, b.len));
  lem_bin_buf_free(&b);
  return ok;
}

static inline int lem_bin_get_cstr(LemBinReader *r, char *dst, size_t cap) {
  uint32_t len = lem_bin_get_u32(r);
  size_t cp;
  if (r->err || len > LEM_REPLAY_MAX_BYTES || (size_t)len > r->len - r->pos) {
    r->err = 1;
    return 0;
  }
  if (cap > 0u) {
    cp = ((size_t)len < cap - 1u) ? (size_t)len : (cap - 1u);
    if (cp > 0u) memcpy(dst, r->data + r->pos, cp);
    dst[cp] = '\0';
  }
  r->pos += (size_t)len;
  return 1;
}

static inline int lem_replay_read_fail_file(const char *path, LemReplayFailureRecord *rec) {
  size_t flen = 0u;
  uint8_t *buf = lem_bin_read_whole_file(path, &flen);
  LemBinReader r;
  uint8_t hdr[4];
  memset(rec, 0, sizeof(*rec));
  if (!buf) return 0;
  r.data = buf;
  r.len = flen;
  r.pos = 0u;
  r.err = 0;
  if (!lem_bin_get_bytes(&r, hdr, 4u) || memcmp(hdr, "LMFR", 4u) != 0) {
    free(buf);
    return 0;
  }
  rec->format_ver = lem_bin_get_u32(&r);
  if (r.err || rec->format_ver != LEM_REPLAY_FORMAT_VER) {
    free(buf);
    return 0;
  }
  (void)lem_bin_get_cstr(&r, rec->cand_ver, sizeof(rec->cand_ver));
  (void)lem_bin_get_cstr(&r, rec->file, sizeof(rec->file));
  rec->line = (int32_t)lem_bin_get_u32(&r);
  rec->seed = lem_bin_get_u64(&r);
  rec->draw = lem_bin_get_u64(&r);
  (void)lem_bin_get_cstr(&r, rec->runner, sizeof(rec->runner));
  rec->has_capture_err = (lem_bin_get_u8(&r) != 0u);
  (void)lem_bin_get_cstr(&r, rec->capture_err, sizeof(rec->capture_err));
  rec->attempts = lem_bin_get_u64(&r);
  rec->steps = lem_bin_get_u64(&r);
  rec->input = lem_bin_read_val(&r, 0u);
  rec->observed = lem_bin_read_val(&r, 0u);
  rec->candidates = lem_bin_read_val(&r, 0u);
  rec->result = lem_bin_read_val(&r, 0u);
  free(buf);
  return (!r.err && r.pos == r.len);
}

#endif /* LEM_REPLAY_DRIVER */

/* ---- Child-side lossless binary argv loader (LEM_TEST_ARGV / LEM_REPLAY_TEST) ---- */

#if defined(LEM_TEST_ARGV) || defined(LEM_REPLAY_TEST)

static inline int c99_test_read_u32_fp(FILE *fp, uint32_t *out) {
  uint8_t tmp[4];
  if (fread(tmp, 1u, 4u, fp) != 4u) return 0;
  *out = (uint32_t)tmp[0] | ((uint32_t)tmp[1] << 8u) |
         ((uint32_t)tmp[2] << 16u) | ((uint32_t)tmp[3] << 24u);
  return 1;
}

static inline int c99_test_load_argv_file(const char *path, uint64_t *argc_out, uint64_t *argv_out) {
  FILE *fp = fopen(path, "rb");
  uint8_t magic[4];
  uint32_t nargs = 0u, ai;
  size_t pb = (size_t)(C99_PW / 8ULL), bi;
  uint8_t *av_raw, *av_ptr;
  uint64_t av_vb;
  if (!fp) return 0;
  if (fread(magic, 1u, 4u, fp) != 4u || memcmp(magic, "LMAR", 4u) != 0 ||
      !c99_test_read_u32_fp(fp, &nargs) || nargs > LEM_REPLAY_MAX_ITEMS) {
    fclose(fp);
    return 0;
  }
  av_raw = (uint8_t *)calloc(1u, ((size_t)nargs + 1u) * pb + 16u);
  if (!av_raw) { fclose(fp); return 0; }
  av_ptr = (uint8_t *)(((uintptr_t)av_raw + 7u) & ~(uintptr_t)7u);
  av_vb = c99_next_addr((const void *)av_ptr, ((size_t)nargs + 1u) * pb, pb);
  if (!av_vb) { free(av_raw); fclose(fp); return 0; }
  c99_reg_alloc(av_vb, av_ptr, ((size_t)nargs + 1u) * pb, NULL, 0, 0);
  for (ai = 0u; ai < nargs; ai++) {
    uint32_t alen = 0u;
    uint8_t *abuf;
    uint64_t svb;
    if (!c99_test_read_u32_fp(fp, &alen) || alen > LEM_REPLAY_MAX_BYTES) {
      fclose(fp);
      return 0;
    }
    abuf = (uint8_t *)calloc(1u, (size_t)alen + 1u);
    if (!abuf) { fclose(fp); return 0; }
    if (alen > 0u && fread(abuf, 1u, (size_t)alen, fp) != (size_t)alen) {
      free(abuf);
      fclose(fp);
      return 0;
    }
    abuf[alen] = 0u;
    svb = c99_next_addr((const void *)abuf, (size_t)alen + 1u, 1u);
    if (!svb) { free(abuf); fclose(fp); return 0; }
    c99_reg_alloc(svb, abuf, (size_t)alen + 1u, NULL, 0, 0);
    for (bi = 0u; bi < pb; bi++) {
      av_ptr[(size_t)ai * pb + bi] = (uint8_t)((svb >> (bi * 8u)) & 0xFFULL);
    }
  }
  fclose(fp);
  *argc_out = (C99_PW == 32ULL) ? ((uint64_t)nargs & 0xFFFFFFFFULL) : (uint64_t)nargs;
  *argv_out = av_vb;
  return 1;
}

#endif /* LEM_TEST_ARGV || LEM_REPLAY_TEST */

/* ---- Child-side C99 replay runtime (LEM_REPLAY_TEST only) ---- */

#ifdef LEM_REPLAY_TEST

static FILE *c99_replay_trace_fp = NULL;
static uint8_t *c99_replay_resp_buf = NULL;
static size_t c99_replay_resp_len = 0u;
static size_t c99_replay_resp_pos = 0u;
static uint32_t c99_replay_resp_count = 0u;
static uint32_t c99_replay_resp_idx = 0u;
static uint64_t c99_replay_clock = 0u;
static int c99_replay_mut_fd_on = 0;
static int64_t c99_replay_mut_fd_from = 0;
static int64_t c99_replay_mut_fd_to = 0;
static int c99_replay_mut_wrc_on = 0;
static int64_t c99_replay_mut_wrc_fd = 0;
static int64_t c99_replay_mut_wrc_from = 0;
static int64_t c99_replay_mut_wrc_to = 0;

static inline void c99_replay_capture_error(const char *msg) {
  if (c99_replay_trace_fp) {
    LemBinBuf b;
    lem_bin_buf_init(&b);
    lem_bin_put_u8(&b, LEM_TR_CAPTURE_ERR);
    lem_bin_put_str(&b, msg ? msg : "capture_error", msg ? strlen(msg) : 13u);
    if (!b.err && b.len > 0u) (void)fwrite(b.data, 1u, b.len, c99_replay_trace_fp);
    lem_bin_buf_free(&b);
    fflush(c99_replay_trace_fp);
    fclose(c99_replay_trace_fp);
    c99_replay_trace_fp = NULL;
  }
  exit(124);
}

static inline void c99_replay_init(void) {
  const char *rpath = getenv("LEM_REPLAY_RESP_FILE");
  const char *tpath = getenv("LEM_REPLAY_TRACE_FILE");
  LemBinReader r;
  uint8_t hdr[4];
  uint32_t ver;
  if (!tpath || !tpath[0]) exit(124);
  c99_replay_trace_fp = fopen(tpath, "wb");
  if (!c99_replay_trace_fp) exit(124);
  {
    LemBinBuf b;
    lem_bin_buf_init(&b);
    lem_bin_put_bytes(&b, "LMTR", 4u);
    lem_bin_put_u32(&b, LEM_REPLAY_FORMAT_VER);
    if (b.err || fwrite(b.data, 1u, b.len, c99_replay_trace_fp) != b.len) {
      lem_bin_buf_free(&b);
      exit(124);
    }
    lem_bin_buf_free(&b);
  }
  if (!rpath || !rpath[0]) c99_replay_capture_error("missing_resp_file");
  c99_replay_resp_buf = lem_bin_read_whole_file(rpath, &c99_replay_resp_len);
  if (!c99_replay_resp_buf) c99_replay_capture_error("unreadable_resp_file");
  r.data = c99_replay_resp_buf;
  r.len = c99_replay_resp_len;
  r.pos = 0u;
  r.err = 0;
  if (!lem_bin_get_bytes(&r, hdr, 4u) || memcmp(hdr, "LMRP", 4u) != 0) {
    c99_replay_capture_error("bad_resp_magic");
  }
  ver = lem_bin_get_u32(&r);
  c99_replay_resp_count = lem_bin_get_u32(&r);
  if (r.err || ver != LEM_REPLAY_FORMAT_VER || c99_replay_resp_count > LEM_REPLAY_MAX_ITEMS) {
    c99_replay_capture_error("bad_resp_header");
  }
  c99_replay_resp_pos = r.pos;
  c99_replay_resp_idx = 0u;
  c99_replay_clock = 0u;
  {
    const char *mfd = getenv("LEM_REPLAY_MUTATE_FD");
    const char *mwrc = getenv("LEM_REPLAY_MUTATE_WRITE_RC");
    if (mfd && mfd[0]) {
      long a = 0, b = 0;
      if (sscanf(mfd, "%ld:%ld", &a, &b) == 2) {
        c99_replay_mut_fd_on = 1;
        c99_replay_mut_fd_from = (int64_t)a;
        c99_replay_mut_fd_to = (int64_t)b;
      }
    }
    if (mwrc && mwrc[0]) {
      long f = 0, a = 0, b = 0;
      if (sscanf(mwrc, "%ld:%ld:%ld", &f, &a, &b) == 3) {
        c99_replay_mut_wrc_on = 1;
        c99_replay_mut_wrc_fd = (int64_t)f;
        c99_replay_mut_wrc_from = (int64_t)a;
        c99_replay_mut_wrc_to = (int64_t)b;
      }
    }
  }
}

static inline void c99_replay_emit_event(LemVal ev) {
  LemBinBuf b;
  if (!c99_replay_trace_fp) c99_replay_capture_error("trace_not_open");
  lem_bin_buf_init(&b);
  lem_bin_put_u8(&b, LEM_TR_EVENT_VAL);
  lem_bin_write_val(&b, ev, 0u);
  if (b.err || fwrite(b.data, 1u, b.len, c99_replay_trace_fp) != b.len) {
    lem_bin_buf_free(&b);
    c99_replay_capture_error("trace_write_failed");
  }
  lem_bin_buf_free(&b);
}

static inline void c99_replay_finish_status(LemVal st) {
  LemBinBuf b;
  if (!c99_replay_trace_fp) exit(124);
  lem_bin_buf_init(&b);
  lem_bin_put_u8(&b, LEM_TR_TERMINAL);
  lem_bin_write_val(&b, st, 0u);
  if (b.err || fwrite(b.data, 1u, b.len, c99_replay_trace_fp) != b.len) {
    lem_bin_buf_free(&b);
    exit(124);
  }
  lem_bin_buf_free(&b);
  fflush(c99_replay_trace_fp);
  fclose(c99_replay_trace_fp);
  c99_replay_trace_fp = NULL;
  exit(0);
}

static inline void c99_replay_finish_exited(uint64_t code) {
  LemVal c = lem_mk_u64(code & 0xFFULL);
  c99_replay_finish_status(lem_mk_enum(lem_intern_sym("Status.Exited"), 1u, &c));
}

static inline void c99_replay_finish_trapped(void) {
  c99_replay_finish_status(lem_mk_enum(lem_intern_sym("Status.Trapped"), 0u, NULL));
}

static inline void c99_replay_finish_deadlocked(void) {
  c99_replay_finish_status(lem_mk_enum(lem_intern_sym("Status.Deadlocked"), 0u, NULL));
}

static inline void c99_replay_finish_stuck(const char *why) {
  LemVal r = lem_mk_str(why ? why : "stuck");
  c99_replay_finish_status(lem_mk_enum(lem_intern_sym("Status.Stuck"), 1u, &r));
}

#define C99_STUCK(why) do { c99_replay_finish_stuck((why)); exit(126); } while (0)
#define C99_TRAP() do { c99_replay_finish_trapped(); exit(134); } while (0)
#define C99_DEADLOCK() do { c99_replay_finish_deadlocked(); exit(125); } while (0)

static uint64_t *c99_replay_code_addrs = NULL;
static size_t c99_replay_ncode_addrs = 0u;
static size_t c99_replay_code_cap = 0u;
static LemAtomicSpanSet c99_replay_atomic_spans = { NULL, 0u, 0u };

static inline void c99_replay_reg_code(uint64_t addr) {
  if (addr == 0ULL) return;
  if (c99_replay_ncode_addrs == c99_replay_code_cap) {
    size_t nc = c99_replay_code_cap ? c99_replay_code_cap * 2u : 16u;
    uint64_t *na;
    if (nc > LEM_REPLAY_MAX_ITEMS) c99_replay_capture_error("oom_code_addrs");
    na = (uint64_t *)realloc(c99_replay_code_addrs, nc * sizeof(uint64_t));
    if (!na) c99_replay_capture_error("oom_code_addrs");
    c99_replay_code_addrs = na;
    c99_replay_code_cap = nc;
  }
  c99_replay_code_addrs[c99_replay_ncode_addrs++] = addr;
}

static inline void c99_replay_atomic_drop_range(uint64_t base, size_t sz) {
  lem_atomic_spans_drop_range(&c99_replay_atomic_spans, base, sz);
}

static inline void c99_replay_atomic_check_plain_write(uint64_t addr, size_t sz) {
  if (!lem_atomic_spans_check_plain_write(&c99_replay_atomic_spans, addr, sz)) {
    C99_STUCK("partial_atomic_overwrite");
  }
}

static inline void c99_replay_atomic_commit_prefix(uint64_t addr, size_t sz) {
  lem_atomic_spans_drop_range(&c99_replay_atomic_spans, addr, sz);
}

static inline void c99_replay_atomic_plain_write(uint64_t addr, size_t sz) {
  c99_replay_atomic_check_plain_write(addr, sz);
  lem_atomic_spans_drop_range(&c99_replay_atomic_spans, addr, sz);
}

static inline void c99_replay_atomic_access(uint64_t addr, size_t width) {
  int r = lem_atomic_spans_access(&c99_replay_atomic_spans, addr, width);
  if (r < 0) c99_replay_capture_error("oom_atomic_spans");
  if (r == 0) { C99_STUCK("data_race"); }
}

static inline int c99_check_mmio(uint64_t addr, size_t sz) {
  size_t i;
  uint64_t addr_last;
  if (addr < 1ULL) return 0;
  if (sz > 0u && (uint64_t)(sz - 1u) > UINT64_MAX - addr) return 0;
  if (C99_PW == 32ULL && (addr > 0x100000000ULL || (uint64_t)sz > 0x100000000ULL - addr)) return 0;
  if (sz == 0u) return 1;
  addr_last = addr + (uint64_t)(sz - 1u);
  for (i = 0u; i < c99_nallocs; i++) {
    if (c99_allocs[i].live && c99_allocs[i].size > 0u) {
      uint64_t b = c99_allocs[i].base;
      uint64_t b_last = b + (uint64_t)(c99_allocs[i].size - 1u);
      if (!(addr_last < b || b_last < addr)) return 0;
    }
  }
  for (i = 0u; i < c99_replay_ncode_addrs; i++) {
    uint64_t b = c99_replay_code_addrs[i];
    if (!(addr_last < b || b < addr)) return 0;
  }
  return 1;
}

static inline LemVal c99_replay_bytes_list(const uint8_t *p, size_t n) {
  LemVal *items = (n > 0u) ? (LemVal *)lem_alloc(n * sizeof(LemVal)) : NULL;
  size_t i;
  for (i = 0u; i < n; i++) items[i] = lem_mk_u64((uint64_t)p[i]);
  return lem_mk_list(n, items);
}

#ifdef LEM_HAS_REPLAY_CONTRACT
static inline LemVal c99_replay_take_resp(LemVal req) {
  LemBinReader r;
  LemVal resp;
  if (c99_replay_resp_idx >= c99_replay_resp_count) {
    c99_replay_capture_error("missing_response");
  }
  r.data = c99_replay_resp_buf;
  r.len = c99_replay_resp_len;
  r.pos = c99_replay_resp_pos;
  r.err = 0;
  resp = lem_bin_read_val(&r, 0u);
  if (r.err) c99_replay_capture_error("corrupt_response");
  c99_replay_resp_pos = r.pos;
  c99_replay_resp_idx++;
  if (!lem_fn_replay_response_ok(lem_mk_u64(C99_PW), req, resp, lem_mk_u64(c99_replay_clock)).v.b) {
    c99_replay_capture_error("invalid_response");
  }
  if (strcmp(lem_sym_str(req.v.en->var_sym), "ReplayRequest.Builtin") == 0 &&
      strcmp(req.v.en->args[0].v.str.data, "clock_ns") == 0) {
    c99_replay_clock = lem_big_to_u64(lem_rec_get(resp, lem_intern_sym("clock_ns")).v.big);
  }
  return resp;
}

static inline LemVal c99_replay_req_builtin(const char *sym) {
  LemVal s = lem_mk_str(sym);
  return lem_mk_enum(lem_intern_sym("ReplayRequest.Builtin"), 1u, &s);
}

static inline LemVal c99_replay_req_mmio(LemVal ty) {
  return lem_mk_enum(lem_intern_sym("ReplayRequest.Mmio"), 1u, &ty);
}

static inline LemVal c99_replay_req_foreign(LemVal rtys) {
  return lem_mk_enum(lem_intern_sym("ReplayRequest.Foreign"), 1u, &rtys);
}

static inline void c99_replay_emit_io_load(uint64_t addr, LemVal ty, LemVal val) {
  LemVal a[3];
  a[0] = lem_mk_u64(addr);
  a[1] = ty;
  a[2] = val;
  c99_replay_emit_event(lem_mk_enum(lem_intern_sym("Event.IoLoad"), 3u, a));
}

static inline void c99_replay_emit_io_store(uint64_t addr, LemVal ty, LemVal val) {
  LemVal a[3];
  a[0] = lem_mk_u64(addr);
  a[1] = ty;
  a[2] = val;
  c99_replay_emit_event(lem_mk_enum(lem_intern_sym("Event.IoStore"), 3u, a));
}

static inline void c99_replay_emit_sys_read(int64_t fd, int64_t rc, const uint8_t *bs, size_t n) {
  LemVal a[3];
  a[0] = lem_mk_i64(fd);
  a[1] = lem_mk_i64(rc);
  a[2] = c99_replay_bytes_list(bs, n);
  c99_replay_emit_event(lem_mk_enum(lem_intern_sym("Event.SysRead"), 3u, a));
}

static inline void c99_replay_emit_sys_write(int64_t fd, const uint8_t *bs, size_t n, int64_t rc) {
  LemVal a[3];
  int64_t eff_fd = fd;
  int64_t eff_rc = rc;
  if (c99_replay_mut_fd_on && eff_fd == c99_replay_mut_fd_from) eff_fd = c99_replay_mut_fd_to;
  if (c99_replay_mut_wrc_on && fd == c99_replay_mut_wrc_fd && eff_rc == c99_replay_mut_wrc_from) {
    eff_rc = c99_replay_mut_wrc_to;
  }
  a[0] = lem_mk_i64(eff_fd);
  a[1] = c99_replay_bytes_list(bs, n);
  a[2] = lem_mk_i64(eff_rc);
  c99_replay_emit_event(lem_mk_enum(lem_intern_sym("Event.SysWrite"), 3u, a));
}

static inline void c99_replay_emit_sys_open(const uint8_t *path, size_t n, int64_t fl, int64_t md, int64_t rc) {
  LemVal a[4];
  a[0] = c99_replay_bytes_list(path, n);
  a[1] = lem_mk_i64(fl);
  a[2] = lem_mk_i64(md);
  a[3] = lem_mk_i64(rc);
  c99_replay_emit_event(lem_mk_enum(lem_intern_sym("Event.SysOpen"), 4u, a));
}

static inline void c99_replay_emit_sys_close(int64_t fd, int64_t rc) {
  LemVal a[2];
  a[0] = lem_mk_i64(fd);
  a[1] = lem_mk_i64(rc);
  c99_replay_emit_event(lem_mk_enum(lem_intern_sym("Event.SysClose"), 2u, a));
}

static inline void c99_replay_emit_sys_clock(uint64_t ns) {
  LemVal a[1];
  a[0] = lem_mk_u64(ns);
  c99_replay_emit_event(lem_mk_enum(lem_intern_sym("Event.SysClock"), 1u, a));
}

static inline void c99_replay_emit_sys_exit(uint64_t code) {
  LemVal a[1];
  a[0] = lem_mk_u64(code & 0xFFULL);
  c99_replay_emit_event(lem_mk_enum(lem_intern_sym("Event.SysExit"), 1u, a));
}

static inline void c99_replay_foreign_call(const char *ext_sym, size_t np, const LemVal *args,
                                    size_t nr, const LemVal *rtys, LemVal *rets_out) {
  LemVal rty_list = lem_mk_list(nr, rtys);
  LemVal resp = c99_replay_take_resp(c99_replay_req_foreign(rty_list));
  LemVal fretts = lem_rec_get(resp, lem_intern_sym("foreign_rets"));
  LemVal fwrites = lem_rec_get(resp, lem_intern_sym("foreign_writes"));
  LemVal pw_v = lem_mk_u64(C99_PW);
  LemVal *rvals = (nr > 0u) ? (LemVal *)lem_alloc(nr * sizeof(LemVal)) : NULL;
  LemVal *norm_ws = (fwrites.v.seq->len > 0u)
      ? (LemVal *)lem_alloc(fwrites.v.seq->len * sizeof(LemVal)) : NULL;
  size_t i, j;
  for (i = 0u; i < nr; i++) {
    if (i < fretts.v.seq->len) {
      rvals[i] = lem_fn_coerce_or_zero_val(pw_v, rtys[i], fretts.v.seq->items[i]);
    } else {
      rvals[i] = lem_fn_zero_val_of_type(pw_v, rtys[i]);
    }
  }
  for (i = 0u; i < fwrites.v.seq->len; i++) {
    LemVal fw = fwrites.v.seq->items[i];
    LemVal addr_v = lem_rec_get(fw, lem_intern_sym("addr"));
    LemVal bs_v = lem_rec_get(fw, lem_intern_sym("bytes"));
    size_t nb = bs_v.v.seq->len;
    LemVal *mbs = (nb > 0u) ? (LemVal *)lem_alloc(nb * sizeof(LemVal)) : NULL;
    uint32_t fn[2];
    LemVal fv[2];
    for (j = 0u; j < nb; j++) {
      mbs[j] = lem_mk_u64(lem_big_to_u64(bs_v.v.seq->items[j].v.big) & 0xFFULL);
    }
    fn[0] = lem_intern_sym("addr");
    fv[0] = addr_v;
    fn[1] = lem_intern_sym("bytes");
    fv[1] = lem_mk_list(nb, mbs);
    norm_ws[i] = lem_mk_rec(lem_intern_sym("ForeignWrite"), 2u, fn, fv);
    if (nb > 0u) {
      uint64_t wa;
      C99Alloc *al;
      if (addr_v.v.big->sign < 0 || addr_v.v.big->len > 2u) C99_STUCK("oob_write");
      wa = lem_big_to_u64(addr_v.v.big);
      if ((uint64_t)(nb - 1u) > UINT64_MAX - wa) C99_STUCK("oob_write");
      if (C99_PW == 32ULL && (wa > 0x100000000ULL || (uint64_t)nb > 0x100000000ULL - wa)) {
        C99_STUCK("oob_write");
      }
      al = c99_find_alloc(wa, nb);
      if (!al) C99_STUCK("oob_write");
      if (!al->writable) C99_STUCK("readonly_write");
      c99_replay_atomic_plain_write(wa, nb);
      for (j = 0u; j < nb; j++) {
        al->ptr[(size_t)(wa - al->base) + j] = (uint8_t)lem_big_to_u64(mbs[j].v.big);
      }
    }
  }
  {
    LemVal ev_args[4];
    ev_args[0] = lem_mk_str(ext_sym);
    ev_args[1] = lem_mk_list(np, args);
    ev_args[2] = lem_mk_list(nr, rvals);
    ev_args[3] = lem_mk_list(fwrites.v.seq->len, norm_ws);
    c99_replay_emit_event(lem_mk_enum(lem_intern_sym("Event.ForeignCall"), 4u, ev_args));
  }
  for (i = 0u; i < nr; i++) rets_out[i] = rvals[i];
}
#endif /* LEM_HAS_REPLAY_CONTRACT */

#endif /* LEM_REPLAY_TEST */

#endif /* LEMMY0_REPLAY_H */
