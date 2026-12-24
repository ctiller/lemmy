/* Emit unboxed scalar frames after check_program has validated the program.
   Unsupported functions keep the general emitter, connected by value adapters. */
#ifndef LEMMY0_NATIVE_EMIT_H
#define LEMMY0_NATIVE_EMIT_H

typedef struct {
  uint32_t key_plus1;
  LemVal decl;
  uint8_t sig_ok;
  uint8_t is_fn;
  uint8_t native_ok;
  uint8_t inl_kind; /* 0=none, 1=const(c0), 2=p0, 3=p0&c0, 4=p0?c0:c1, 5=p0+p1, 6=p0+c0,
                       7=load(p0[+p1*sc]+c0), 8=store(p0[+p1*sc]+c0, val), 9=memcpy, 10=memset */
  uint8_t inl_w;
  uint8_t inl_align;
  uint8_t inl_has_p1;
  uint64_t inl_c0;
  uint64_t inl_c1;
} NativeDeclSlot;

typedef struct {
  NativeDeclSlot *slots;
  size_t cap;
} NativeProgIndex;

typedef struct {
  uint32_t key_plus1;
  int index;
} NativeBlkSlot;

typedef struct {
  uint32_t key_plus1;
  uint32_t uses;
  int32_t use_blk;
  uint32_t pool_slot_plus1;
  uint32_t rem_uses;
} NativeUseSlot;

#if defined(LEM_FAST_PART) && LEM_FAST_PART != 3 && LEM_FAST_PART != 9 && LEM_FAST_PART != 11
extern const NativeDeclSlot *native_index_find(const NativeProgIndex *idx, uint32_t name);
extern void native_index_init(NativeProgIndex *idx, LemVal prog, uint64_t pw);
extern void native_index_free(NativeProgIndex *idx);
extern int native_index_is_native(const NativeProgIndex *idx, uint32_t name);
extern void emit_dfn_proto(FILE *fp, const char *storage, const char *name,
                           size_t np, size_t nr, int with_param_names);
extern void emit_native_function(FILE *fp, LemVal fn, const NativeProgIndex *idx,
                                 uint64_t pw, int sharded, int pure_native);
#else

static inline int native_lit_u64(LemVal op, uint64_t *out) {
  if (!strcmp(lem_sym_str(op.v.en->var_sym), "Operand.Lit")) {
    *out = lem_big_to_u64(op.v.en->args[1].v.en->args[1].v.big);
    return 1;
  }
  return 0;
}

static inline uint64_t native_mask_u64(unsigned w) {
  return w >= 64u ? UINT64_MAX : (UINT64_C(1) << w) - 1u;
}

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 3
static int native_signature(LemVal fn, uint64_t pw) {
  LemVal ps, rs;
  size_t i;
  if (fn.tag == LEM_UNIT) return 0;
  ps = lem_rec_get(fn, lem_intern_sym("params"));
  rs = lem_rec_get(fn, lem_intern_sym("results"));
  for (i = 0; i < ps.v.seq->len; i++)
    if (!c99_scalar_width(lem_rec_get(ps.v.seq->items[i], lem_intern_sym("ty")), pw)) return 0;
  for (i = 0; i < rs.v.seq->len; i++) if (!c99_scalar_width(rs.v.seq->items[i], pw)) return 0;
  return 1;
}

LDRV_API const NativeDeclSlot *native_index_find(const NativeProgIndex *idx, uint32_t name) {
  size_t mask, pos;
  uint32_t kp1 = name + 1u;
  if (!idx || !idx->slots || !idx->cap) return NULL;
  mask = idx->cap - 1u;
  pos = ((size_t)name * 2654435761u) & mask;
  while (idx->slots[pos].key_plus1) {
    if (idx->slots[pos].key_plus1 == kp1) return &idx->slots[pos];
    pos = (pos + 1u) & mask;
  }
  return NULL;
}

static void native_index_insert(NativeProgIndex *idx, uint32_t name, LemVal decl,
                                uint8_t sig_ok, uint8_t is_fn) {
  size_t mask = idx->cap - 1u;
  size_t pos = ((size_t)name * 2654435761u) & mask;
  uint32_t kp1 = name + 1u;
  while (idx->slots[pos].key_plus1 && idx->slots[pos].key_plus1 != kp1)
    pos = (pos + 1u) & mask;
  idx->slots[pos].key_plus1 = kp1;
  idx->slots[pos].decl = decl;
  idx->slots[pos].sig_ok = sig_ok;
  idx->slots[pos].is_fn = is_fn;
  idx->slots[pos].native_ok = 0;
}

static int native_function_body_ok(LemVal fn, const NativeProgIndex *idx, uint64_t pw) {
  LemVal blocks;
  size_t i, j;
  uint32_t sym_blocks = lem_intern_sym("blocks");
  uint32_t sym_params = lem_intern_sym("params");
  uint32_t sym_instrs = lem_intern_sym("instrs");
  uint32_t sym_term = lem_intern_sym("term");
  uint32_t sym_ty = lem_intern_sym("ty");
  for (i = 0; i < fn.v.rec->nfields; i++)
    if (fn.v.rec->fnames[i] == sym_blocks) break;
  if (i == fn.v.rec->nfields) return 0;
  blocks = fn.v.rec->fvals[i];
  for (i = 0; i < blocks.v.seq->len; i++) {
    LemVal block = blocks.v.seq->items[i];
    LemVal ps = lem_rec_get(block, sym_params);
    LemVal ins = lem_rec_get(block, sym_instrs);
    const char *term = lem_sym_str(lem_rec_get(block, sym_term).v.en->var_sym);
    if (strcmp(term, "Term.Jmp") && strcmp(term, "Term.Br") && strcmp(term, "Term.Ret") &&
        strcmp(term, "Term.Trap") && strcmp(term, "Term.Unreachable")) return 0;
    for (j = 0; j < ps.v.seq->len; j++)
      if (!c99_scalar_width(lem_rec_get(ps.v.seq->items[j], sym_ty), pw)) return 0;
    for (j = 0; j < ins.v.seq->len; j++) {
      LemVal instruction = ins.v.seq->items[j];
      const char *op = lem_sym_str(instruction.v.en->var_sym);
      LemVal *a = instruction.v.en->args;
      if (!strcmp(op, "Instr.IntBin")) {
        if (!c99_scalar_width(a[2], pw) || c99_scalar_bin_op(a[1]) < 0) return 0;
      } else if (!strcmp(op, "Instr.IntUn")) {
        unsigned w = c99_scalar_width(a[2], pw);
        if (strcmp(lem_sym_str(a[1].v.en->var_sym), "IntUnOp.Bswap") != 0 ||
            (w != 16u && w != 32u && w != 64u)) return 0;
      } else if (!strcmp(op, "Instr.ICmp")) {
        if (!c99_scalar_width(a[2], pw) || c99_scalar_cmp_op(a[1]) < 0) return 0;
      } else if (!strcmp(op, "Instr.Conv")) {
        if (!c99_scalar_width(a[2], pw) || !c99_scalar_width(a[4], pw)) return 0;
      } else if (!strcmp(op, "Instr.Select")) {
        if (c99_scalar_width(a[1], pw) != 1u || !c99_scalar_width(a[3], pw)) return 0;
      } else if (!strcmp(op, "Instr.Const") || !strcmp(op, "Instr.Load")) {
        if (!c99_scalar_width(a[1], pw)) return 0;
      } else if (!strcmp(op, "Instr.Store")) {
        if (!c99_scalar_width(a[0], pw)) return 0;
      } else if (!strcmp(op, "Instr.Call")) {
        const NativeDeclSlot *callee = native_index_find(idx, a[1].v.sym);
        if (!callee || !callee->sig_ok) return 0;
      } else if (strcmp(op, "Instr.Addr") && strcmp(op, "Instr.PtrAdd") &&
                 strcmp(op, "Instr.Alloca") && strcmp(op, "Instr.Memcpy") && strcmp(op, "Instr.Memset") &&
                 strcmp(op, "Instr.FieldPtr") && strcmp(op, "Instr.ElemPtr")) return 0;
    }
  }
  return 1;
}

typedef struct {
  uint32_t sym;
  uint8_t kind; /* 1 = p[p_idx]*sc + off, 2 = p0 + p1*sc + off */
  uint8_t p_idx;
  uint64_t sc;
  uint64_t off;
} NativeAffineVal;

static const NativeAffineVal *native_aff_find(const NativeAffineVal *avs, size_t nav,
                                              LemVal op, uint32_t sym_local) {
  size_t i;
  uint32_t sym;
  if (op.v.en->var_sym != sym_local) return NULL;
  sym = op.v.en->args[0].v.sym;
  for (i = 0; i < nav; i++) if (avs[i].sym == sym) return &avs[i];
  return NULL;
}

static int native_aff_add(const NativeAffineVal *avs, size_t nav, LemVal oa, LemVal ob,
                          uint64_t step, uint32_t sym_local, NativeAffineVal *out) {
  const NativeAffineVal *a = native_aff_find(avs, nav, oa, sym_local);
  const NativeAffineVal *b = native_aff_find(avs, nav, ob, sym_local);
  uint64_t kv = 0u;
  if (a && native_lit_u64(ob, &kv)) {
    *out = *a;
    out->off += kv * step;
    return 1;
  }
  if (a && b && a->kind == 1u && b->kind == 1u && a->p_idx == 0u && a->sc == 1u && b->p_idx == 1u) {
    out->kind = 2u;
    out->p_idx = 0u;
    out->sc = b->sc * step;
    out->off = a->off + b->off * step;
    return 1;
  }
  return 0;
}

static void native_classify_inline(NativeDeclSlot *slot, const NativeProgIndex *idx, uint64_t pw) {
  LemVal fn = slot->decl;
  LemVal ps = lem_rec_get(fn, lem_intern_sym("params"));
  LemVal rs = lem_rec_get(fn, lem_intern_sym("results"));
  LemVal blocks = lem_rec_get(fn, lem_intern_sym("blocks"));
  LemVal b, ins, term;
  uint32_t sym_local = lem_intern_sym("Operand.Local");
  size_t np = ps.v.seq->len, nr = rs.v.seq->len, nins, j;
  NativeAffineVal avs[12];
  size_t nav = 0u;
  if (slot->inl_kind != 0u || blocks.v.seq->len != 1u || nr > 1u || np > 4u) return;
  b = blocks.v.seq->items[0];
  ins = lem_rec_get(b, lem_intern_sym("instrs"));
  nins = ins.v.seq->len;
  term = lem_rec_get(b, lem_intern_sym("term"));
  if (strcmp(lem_sym_str(term.v.en->var_sym), "Term.Ret") != 0 || nins > 5u) return;
  for (j = 0; j < np; j++) {
    avs[nav].sym = lem_rec_get(ps.v.seq->items[j], lem_intern_sym("name")).v.sym;
    avs[nav].kind = 1u;
    avs[nav].p_idx = (uint8_t)j;
    avs[nav].sc = 1u;
    avs[nav].off = 0u;
    nav++;
  }
  if (nr == 1u && nins == 0u) {
    LemVal rv = term.v.en->args[0].v.seq->items[0];
    uint64_t kv = 0u;
    if (np == 0u && native_lit_u64(rv, &kv)) {
      slot->inl_kind = 1u; slot->inl_c0 = kv;
    } else if (np == 1u && rv.v.en->var_sym == sym_local && rv.v.en->args[0].v.sym == avs[0].sym) {
      slot->inl_kind = 2u;
    }
    return;
  }
  if (nr == 1u && nins == 1u) {
    LemVal rv = term.v.en->args[0].v.seq->items[0];
    LemVal iv = ins.v.seq->items[0];
    const char *op = lem_sym_str(iv.v.en->var_sym);
    LemVal *a = iv.v.en->args;
    if (rv.v.en->var_sym == sym_local && rv.v.en->args[0].v.sym == a[0].v.sym) {
      if (!strcmp(op, "Instr.Conv") && np == 1u &&
          a[3].v.en->var_sym == sym_local && a[3].v.en->args[0].v.sym == avs[0].sym &&
          strcmp(lem_sym_str(a[1].v.en->var_sym), "ConvOp.SExt") != 0) {
        unsigned sw = c99_scalar_width(a[2], pw), dw = c99_scalar_width(a[4], pw);
        if (dw == 64u || sw <= dw) { slot->inl_kind = 2u; return; }
        slot->inl_kind = 3u; slot->inl_c0 = native_mask_u64(dw); return;
      }
      if (!strcmp(op, "Instr.Select") && np == 1u &&
          a[2].v.en->var_sym == sym_local && a[2].v.en->args[0].v.sym == avs[0].sym) {
        uint64_t c0 = 0u, c1 = 0u;
        if (native_lit_u64(a[4], &c0) && native_lit_u64(a[5], &c1)) {
          slot->inl_kind = 4u; slot->inl_c0 = c0; slot->inl_c1 = c1; return;
        }
      }
      if (!strcmp(op, "Instr.PtrAdd") && pw == 64u &&
          a[1].v.en->var_sym == sym_local && a[1].v.en->args[0].v.sym == avs[0].sym) {
        uint64_t step = lem_big_to_u64(a[3].v.big), imm = 0u;
        if (np == 2u && step == 1u && a[2].v.en->var_sym == sym_local && a[2].v.en->args[0].v.sym == avs[1].sym) {
          slot->inl_kind = 5u; return;
        }
        if (np == 1u && native_lit_u64(a[2], &imm)) {
          slot->inl_kind = 6u; slot->inl_c0 = imm * step; return;
        }
      }
      if (!strcmp(op, "Instr.IntBin") && c99_scalar_bin_op(a[1]) == 0 && c99_scalar_width(a[2], pw) == 64u &&
          a[3].v.en->var_sym == sym_local && a[3].v.en->args[0].v.sym == avs[0].sym) {
        uint64_t imm = 0u;
        if (np == 2u && a[4].v.en->var_sym == sym_local && a[4].v.en->args[0].v.sym == avs[1].sym) {
          slot->inl_kind = 5u; return;
        }
        if (np == 1u && native_lit_u64(a[4], &imm)) {
          slot->inl_kind = 6u; slot->inl_c0 = imm; return;
        }
      }
    }
  }
  if (nr == 0u && nins == 1u && np == 3u) {
    LemVal iv = ins.v.seq->items[0];
    const char *op = lem_sym_str(iv.v.en->var_sym);
    LemVal *a = iv.v.en->args;
    if ((!strcmp(op, "Instr.Memcpy") || !strcmp(op, "Instr.Memset")) &&
        a[0].v.en->var_sym == sym_local && a[0].v.en->args[0].v.sym == avs[0].sym &&
        a[1].v.en->var_sym == sym_local && a[1].v.en->args[0].v.sym == avs[1].sym &&
        a[2].v.en->var_sym == sym_local && a[2].v.en->args[0].v.sym == avs[2].sym) {
      slot->inl_kind = !strcmp(op, "Instr.Memcpy") ? 9u : 10u;
      return;
    }
  }
  if (pw != 64u || nins == 0u) return;
  /* Walk 1-block affine chain ending in a single scalar Load or Store. */
  for (j = 0; j < nins; j++) {
    LemVal iv = ins.v.seq->items[j];
    const char *op = lem_sym_str(iv.v.en->var_sym);
    LemVal *a = iv.v.en->args;
    int is_last = (j + 1u == nins);
    if (!is_last) {
      NativeAffineVal nv;
      if (nav >= 12u) return;
      memset(&nv, 0, sizeof(nv));
      if (!strcmp(op, "Instr.Conv") && strcmp(lem_sym_str(a[1].v.en->var_sym), "ConvOp.SExt") != 0 &&
          (c99_scalar_width(a[4], pw) == 64u || c99_scalar_width(a[2], pw) <= c99_scalar_width(a[4], pw))) {
        const NativeAffineVal *src = native_aff_find(avs, nav, a[3], sym_local);
        if (!src) return;
        nv = *src; nv.sym = a[0].v.sym; avs[nav++] = nv;
      } else if (!strcmp(op, "Instr.PtrAdd")) {
        if (!native_aff_add(avs, nav, a[1], a[2], lem_big_to_u64(a[3].v.big), sym_local, &nv)) return;
        nv.sym = a[0].v.sym; avs[nav++] = nv;
      } else if (!strcmp(op, "Instr.FieldPtr")) {
        const NativeAffineVal *src = native_aff_find(avs, nav, a[2], sym_local);
        LemVal field;
        if (!src) return;
        field = lem_fn_struct_field_offset(lem_mk_u64(pw), a[1], a[3]);
        nv = *src; nv.sym = a[0].v.sym;
        nv.off += lem_big_to_u64(field.v.en->args[0].v.seq->items[0].v.big);
        avs[nav++] = nv;
      } else if (!strcmp(op, "Instr.ElemPtr")) {
        LemVal array = lem_fn_resolve_type(lem_mk_u64(pw), a[1]);
        uint64_t stride = lem_big_to_u64(lem_fn_type_stride(lem_mk_u64(pw), array.v.en->args[1]).v.big);
        if (!native_aff_add(avs, nav, a[2], a[3], stride, sym_local, &nv)) return;
        nv.sym = a[0].v.sym; avs[nav++] = nv;
      } else if (!strcmp(op, "Instr.IntBin") && c99_scalar_width(a[2], pw) == 64u) {
        int bop = c99_scalar_bin_op(a[1]);
        uint64_t shv = 0u;
        if (bop == 0) {
          if (!native_aff_add(avs, nav, a[3], a[4], 1u, sym_local, &nv)) return;
          nv.sym = a[0].v.sym; avs[nav++] = nv;
        } else if (bop == 8 && native_lit_u64(a[4], &shv) && shv < 16u) {
          const NativeAffineVal *src = native_aff_find(avs, nav, a[3], sym_local);
          if (!src || src->kind != 1u) return;
          nv = *src; nv.sym = a[0].v.sym; nv.sc <<= shv; nv.off <<= shv; avs[nav++] = nv;
        } else return;
      } else if (!strcmp(op, "Instr.Call") && a[0].v.seq->len == 1u) {
        const NativeDeclSlot *cs = native_index_find(idx, a[1].v.sym);
        if (!cs || !cs->inl_kind) return;
        if (cs->inl_kind == 2u) {
          const NativeAffineVal *src = native_aff_find(avs, nav, a[2].v.seq->items[0], sym_local);
          if (!src) return;
          nv = *src; nv.sym = a[0].v.seq->items[0].v.sym; avs[nav++] = nv;
        } else if (cs->inl_kind == 5u) {
          if (!native_aff_add(avs, nav, a[2].v.seq->items[0], a[2].v.seq->items[1], 1u, sym_local, &nv)) return;
          nv.sym = a[0].v.seq->items[0].v.sym; avs[nav++] = nv;
        } else if (cs->inl_kind == 6u) {
          const NativeAffineVal *src = native_aff_find(avs, nav, a[2].v.seq->items[0], sym_local);
          if (!src) return;
          nv = *src; nv.sym = a[0].v.seq->items[0].v.sym; nv.off += cs->inl_c0; avs[nav++] = nv;
        } else return;
      } else {
        return;
      }
      continue;
    }
    /* Last instruction: Load, Store, or inlined Load/Store call */
    if (nr == 1u && !strcmp(op, "Instr.Load")) {
      LemVal rv = term.v.en->args[0].v.seq->items[0];
      unsigned w = c99_scalar_width(a[1], pw);
      uint64_t al = lem_big_to_u64(a[3].v.big);
      const NativeAffineVal *addr = native_aff_find(avs, nav, a[2], sym_local);
      if (!addr || (w != 64u && w != 32u && w != 16u && w != 8u)) return;
      if (rv.v.en->var_sym != sym_local || rv.v.en->args[0].v.sym != a[0].v.sym) return;
      if (!al) al = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(pw), a[1]).v.big);
      if (al > 64u) return;
      if (addr->kind == 1u && addr->p_idx == 0u && addr->sc == 1u && np == 1u) {
        slot->inl_kind = 7u; slot->inl_w = (uint8_t)w; slot->inl_align = (uint8_t)al;
        slot->inl_has_p1 = 0u; slot->inl_c0 = addr->off; slot->inl_c1 = 0u;
      } else if (addr->kind == 2u && np == 2u) {
        slot->inl_kind = 7u; slot->inl_w = (uint8_t)w; slot->inl_align = (uint8_t)al;
        slot->inl_has_p1 = 1u; slot->inl_c0 = addr->off; slot->inl_c1 = addr->sc;
      }
    } else if (nr == 1u && !strcmp(op, "Instr.Call") && a[0].v.seq->len == 1u) {
      LemVal rv = term.v.en->args[0].v.seq->items[0];
      const NativeDeclSlot *cs = native_index_find(idx, a[1].v.sym);
      if (!cs || cs->inl_kind != 7u) return;
      if (rv.v.en->var_sym != sym_local || rv.v.en->args[0].v.sym != a[0].v.seq->items[0].v.sym) return;
      if (!cs->inl_has_p1) {
        const NativeAffineVal *addr = native_aff_find(avs, nav, a[2].v.seq->items[0], sym_local);
        if (!addr) return;
        if (addr->kind == 1u && addr->p_idx == 0u && addr->sc == 1u && np == 1u) {
          slot->inl_kind = 7u; slot->inl_w = cs->inl_w; slot->inl_align = cs->inl_align;
          slot->inl_has_p1 = 0u; slot->inl_c0 = addr->off + cs->inl_c0; slot->inl_c1 = 0u;
        } else if (addr->kind == 2u && np == 2u) {
          slot->inl_kind = 7u; slot->inl_w = cs->inl_w; slot->inl_align = cs->inl_align;
          slot->inl_has_p1 = 1u; slot->inl_c0 = addr->off + cs->inl_c0; slot->inl_c1 = addr->sc;
        }
      } else {
        NativeAffineVal comp;
        if (!native_aff_add(avs, nav, a[2].v.seq->items[0], a[2].v.seq->items[1], cs->inl_c1, sym_local, &comp)) return;
        if (comp.kind == 1u && comp.p_idx == 0u && comp.sc == 1u && np == 1u) {
          slot->inl_kind = 7u; slot->inl_w = cs->inl_w; slot->inl_align = cs->inl_align;
          slot->inl_has_p1 = 0u; slot->inl_c0 = comp.off + cs->inl_c0; slot->inl_c1 = 0u;
        } else if (comp.kind == 2u && np == 2u) {
          slot->inl_kind = 7u; slot->inl_w = cs->inl_w; slot->inl_align = cs->inl_align;
          slot->inl_has_p1 = 1u; slot->inl_c0 = comp.off + cs->inl_c0; slot->inl_c1 = comp.sc;
        }
      }
    } else if (nr == 0u && !strcmp(op, "Instr.Store")) {
      unsigned w = c99_scalar_width(a[0], pw);
      uint64_t al = lem_big_to_u64(a[3].v.big);
      const NativeAffineVal *addr = native_aff_find(avs, nav, a[2], sym_local);
      if (!addr || (w != 64u && w != 32u && w != 16u && w != 8u)) return;
      if (!al) al = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(pw), a[0]).v.big);
      if (al > 64u) return;
      if (addr->kind == 1u && addr->p_idx == 0u && addr->sc == 1u && np == 2u &&
          a[1].v.en->var_sym == sym_local && a[1].v.en->args[0].v.sym == avs[1].sym) {
        slot->inl_kind = 8u; slot->inl_w = (uint8_t)w; slot->inl_align = (uint8_t)al;
        slot->inl_has_p1 = 0u; slot->inl_c0 = addr->off; slot->inl_c1 = 0u;
      } else if (addr->kind == 2u && np == 3u &&
                 a[1].v.en->var_sym == sym_local && a[1].v.en->args[0].v.sym == avs[2].sym) {
        slot->inl_kind = 8u; slot->inl_w = (uint8_t)w; slot->inl_align = (uint8_t)al;
        slot->inl_has_p1 = 1u; slot->inl_c0 = addr->off; slot->inl_c1 = addr->sc;
      }
    }
  }
}

LDRV_API void native_index_init(NativeProgIndex *idx, LemVal prog, uint64_t pw) {
  LemVal fns = lem_rec_get(prog, lem_intern_sym("fns"));
  LemVal exts = lem_rec_get(prog, lem_intern_sym("externs"));
  uint32_t sym_name = lem_intern_sym("name");
  size_t total = fns.v.seq->len + exts.v.seq->len;
  size_t cap = 32u, i, pass;
  while (cap < total * 2u + 8u) cap *= 2u;
  idx->slots = (NativeDeclSlot *)calloc(cap, sizeof(NativeDeclSlot));
  if (!idx->slots) { fprintf(stderr, "lemmy0: out of memory indexing native functions\n"); exit(2); }
  idx->cap = cap;
  for (i = 0; i < exts.v.seq->len; i++) {
    LemVal e = exts.v.seq->items[i];
    native_index_insert(idx, lem_rec_get(e, sym_name).v.sym, e, (uint8_t)native_signature(e, pw), 0);
  }
  for (i = 0; i < fns.v.seq->len; i++) {
    LemVal f = fns.v.seq->items[i];
    native_index_insert(idx, lem_rec_get(f, sym_name).v.sym, f, (uint8_t)native_signature(f, pw), 1);
  }
  for (i = 0; i < cap; i++) {
    if (idx->slots[i].key_plus1 && idx->slots[i].is_fn && idx->slots[i].sig_ok) {
      idx->slots[i].native_ok = (uint8_t)native_function_body_ok(idx->slots[i].decl, idx, pw);
    }
  }
  for (pass = 0u; pass < 3u; pass++) {
    for (i = 0; i < cap; i++) {
      if (idx->slots[i].key_plus1 && idx->slots[i].native_ok && !idx->slots[i].inl_kind) {
        native_classify_inline(&idx->slots[i], idx, pw);
      }
    }
  }
}

LDRV_API void native_index_free(NativeProgIndex *idx) {
  free(idx->slots);
  idx->slots = NULL;
  idx->cap = 0;
}

LDRV_API int native_index_is_native(const NativeProgIndex *idx, uint32_t name) {
  const NativeDeclSlot *s = native_index_find(idx, name);
  return s ? (int)s->native_ok : 0;
}

LDRV_API void emit_dfn_proto(FILE *fp, const char *storage, const char *name,
                           size_t np, size_t nr, int with_param_names) {
  size_t i;
  fputs(storage, fp);
  fputs(nr == 1u ? "uint64_t dfn_" : "void dfn_", fp);
  emit_c_ident(fp, name);
  fputs("(", fp);
  if (np == 0u && nr <= 1u) {
    fputs("void", fp);
  } else {
    size_t emitted = 0u;
    for (i = 0; i < np; i++) {
      if (emitted++) fputs(", ", fp);
      if (with_param_names) fprintf(fp, "uint64_t _p%lu", (unsigned long)i);
      else fputs("uint64_t", fp);
    }
    if (nr >= 2u) {
      for (i = 0; i < nr; i++) {
        if (emitted++) fputs(", ", fp);
        if (with_param_names) fprintf(fp, "uint64_t *_o%lu", (unsigned long)i);
        else fputs("uint64_t *", fp);
      }
    }
  }
  fputs(")", fp);
}
#else
extern const NativeDeclSlot *native_index_find(const NativeProgIndex *idx, uint32_t name);
extern void emit_dfn_proto(FILE *fp, const char *storage, const char *name,
                           size_t np, size_t nr, int with_param_names);
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 3 */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 9 || LEM_FAST_PART == 11
static inline const NativeUseSlot *native_use_cfind(const NativeUseSlot *tab, size_t cap, uint32_t sym) {
  size_t mask = cap - 1u;
  size_t pos = ((size_t)sym * 2654435761u) & mask;
  uint32_t kp1 = sym + 1u;
  while (tab[pos].key_plus1) {
    if (tab[pos].key_plus1 == kp1) return &tab[pos];
    pos = (pos + 1u) & mask;
  }
  return NULL;
}

static inline uint32_t native_use_get(const NativeUseSlot *tab, size_t cap, uint32_t sym) {
  const NativeUseSlot *s = native_use_cfind(tab, cap, sym);
  return s ? s->uses : 0u;
}

static inline void native_reg(FILE *fp, LemVal name, const NativeUseSlot *utab, size_t ucap) {
  if (utab) {
    const NativeUseSlot *s = native_use_cfind(utab, ucap, name.v.sym);
    if (s && s->pool_slot_plus1 > 0u) {
      fprintf(fp, "_t%u", (unsigned)(s->pool_slot_plus1 - 1u));
      return;
    }
  }
  fputs("r_", fp); emit_c_ident(fp, lem_sym_str(name.v.sym));
}

static inline int native_same_operand(LemVal a, LemVal b) {
  if (a.v.en->var_sym != b.v.en->var_sym) return 0;
  if (!strcmp(lem_sym_str(a.v.en->var_sym), "Operand.Lit")) return 0;
  return a.v.en->args[0].v.sym == b.v.en->args[0].v.sym;
}

static inline void native_operand(FILE *fp, LemVal op, const NativeUseSlot *utab, size_t ucap) {
  const char *kind = lem_sym_str(op.v.en->var_sym);
  if (!strcmp(kind, "Operand.Local")) native_reg(fp, op.v.en->args[0], utab, ucap);
  else if (!strcmp(kind, "Operand.Sym")) {
    fputs("addr_sym_", fp); emit_c_ident(fp, lem_sym_str(op.v.en->args[0].v.sym));
  } else fprintf(fp, "%luULL", (unsigned long)lem_big_to_u64(op.v.en->args[1].v.en->args[1].v.big));
}
#endif

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 11
static void emit_native_aff_addr(FILE *fp, const NativeDeclSlot *cslot, LemVal *args,
                                 const NativeUseSlot *utab, size_t ucap) {
  native_operand(fp, args[0], utab, ucap);
  if (cslot->inl_has_p1) {
    uint64_t kv = 0u;
    if (native_lit_u64(args[1], &kv)) {
      uint64_t tot = kv * cslot->inl_c1 + cslot->inl_c0;
      if (tot) fprintf(fp, " + %luULL", (unsigned long)tot);
    } else {
      fputs(" + ", fp);
      native_operand(fp, args[1], utab, ucap);
      if (cslot->inl_c1 != 1u) fprintf(fp, " * %luULL", (unsigned long)cslot->inl_c1);
      if (cslot->inl_c0) fprintf(fp, " + %luULL", (unsigned long)cslot->inl_c0);
    }
  } else if (cslot->inl_c0) {
    fprintf(fp, " + %luULL", (unsigned long)cslot->inl_c0);
  }
}

LDRV_API void emit_native_icmp_expr(FILE *fp, LemVal *a, uint64_t pw, int wrap,
                                    const NativeUseSlot *utab, size_t ucap) {
  int cop = c99_scalar_cmp_op(a[1]);
  unsigned w = c99_scalar_width(a[2], pw);
  static const char *const cops[6] = { " == ", " != ", " < ", " <= ", " > ", " >= " };
  uint64_t lv = 0, rv = 0;
  int ll = native_lit_u64(a[3], &lv), rl = native_lit_u64(a[4], &rv);
  int use_helper = native_same_operand(a[3], a[4]);
  if (!use_helper && cop >= 2 && cop <= 5) {
    if ((ll && (lv == 0ULL || lv == UINT64_MAX)) ||
        (rl && (rv == 0ULL || rv == UINT64_MAX))) use_helper = 1;
  } else if (!use_helper && cop >= 6) {
    uint64_t sign = UINT64_C(1) << (w - 1u);
    if ((ll && ((lv ^ sign) == 0ULL || (lv ^ sign) == UINT64_MAX)) ||
        (rl && ((rv ^ sign) == 0ULL || (rv ^ sign) == UINT64_MAX))) use_helper = 1;
  }
  if (use_helper) {
    fprintf(fp, "c99_native_cmp(%du, %uu, ", cop, w);
    native_operand(fp, a[3], utab, ucap); fputs(", ", fp); native_operand(fp, a[4], utab, ucap); fputs(")", fp);
  } else if (cop >= 0 && cop <= 5) {
    if (wrap) fputs("(", fp);
    native_operand(fp, a[3], utab, ucap); fputs(cops[cop], fp); native_operand(fp, a[4], utab, ucap);
    if (wrap) fputs(")", fp);
  } else {
    uint64_t sign = UINT64_C(1) << (w - 1u);
    if (wrap) fputs("(", fp);
    fputs("(", fp); native_operand(fp, a[3], utab, ucap);
    fprintf(fp, " ^ 0x%lxULL)%s(", (unsigned long)sign, cops[cop - 4]);
    native_operand(fp, a[4], utab, ucap); fprintf(fp, " ^ 0x%lxULL)", (unsigned long)sign);
    if (wrap) fputs(")", fp);
  }
}

LDRV_API void emit_native_instr(FILE *fp, LemVal instruction, uint32_t fn_sym,
                                const NativeProgIndex *idx, uint64_t pw,
                                const NativeUseSlot *utab, size_t ucap,
                                size_t blk_i, size_t ins_j,
                                const size_t *loc_alloca_j, size_t n_loc_alloca) {
  const char *op = lem_sym_str(instruction.v.en->var_sym);
  LemVal *a = instruction.v.en->args;
  size_t k;
  if (!strcmp(op, "Instr.IntBin")) {
    int bop = c99_scalar_bin_op(a[1]);
    unsigned w = c99_scalar_width(a[2], pw);
    uint64_t shv = 0;
    if (bop >= 0 && bop <= 5) {
      static const char *const ops[6] = { " + ", " - ", " * ", " & ", " | ", " ^ " };
      native_reg(fp, a[0], utab, ucap);
      if (w == 64u) {
        fputs(" = ", fp); native_operand(fp, a[3], utab, ucap); fputs(ops[bop], fp); native_operand(fp, a[4], utab, ucap); fputs(";\n", fp);
      } else {
        fputs(" = (", fp); native_operand(fp, a[3], utab, ucap); fputs(ops[bop], fp); native_operand(fp, a[4], utab, ucap);
        fprintf(fp, ") & 0x%lxULL;\n", (unsigned long)native_mask_u64(w));
      }
    } else if (((bop == 8 || bop == 9) && native_lit_u64(a[4], &shv) && shv < (uint64_t)w) ||
               ((bop == 10 || bop == 11) && native_lit_u64(a[4], &shv))) {
      uint64_t eff = (bop >= 10) ? (shv % (uint64_t)w) : shv;
      native_reg(fp, a[0], utab, ucap);
      if (bop == 8 || bop == 10) {
        if (w == 64u) {
          fputs(" = ", fp); native_operand(fp, a[3], utab, ucap); fprintf(fp, " << %luu;\n", (unsigned long)eff);
        } else {
          fputs(" = (", fp); native_operand(fp, a[3], utab, ucap);
          fprintf(fp, " << %luu) & 0x%lxULL;\n", (unsigned long)eff, (unsigned long)native_mask_u64(w));
        }
      } else {
        fputs(" = ", fp); native_operand(fp, a[3], utab, ucap); fprintf(fp, " >> %luu;\n", (unsigned long)eff);
      }
    } else {
      native_reg(fp, a[0], utab, ucap); fprintf(fp, " = c99_native_bin(%du, %uu, ", bop, w);
      native_operand(fp, a[3], utab, ucap); fputs(", ", fp); native_operand(fp, a[4], utab, ucap); fputs(");\n", fp);
    }
  } else if (!strcmp(op, "Instr.IntUn")) {
    unsigned w = c99_scalar_width(a[2], pw);
    native_reg(fp, a[0], utab, ucap);
    fprintf(fp, " = c99_native_bswap(%uu, ", w);
    native_operand(fp, a[3], utab, ucap);
    fputs(");\n", fp);
  } else if (!strcmp(op, "Instr.ICmp")) {
    native_reg(fp, a[0], utab, ucap);
    fputs(" = (uint64_t)", fp);
    emit_native_icmp_expr(fp, a, pw, 1, utab, ucap);
    fputs(";\n", fp);
  } else if (!strcmp(op, "Instr.Conv")) {
    unsigned sw = c99_scalar_width(a[2], pw), dw = c99_scalar_width(a[4], pw);
    int is_sext = !strcmp(lem_sym_str(a[1].v.en->var_sym), "ConvOp.SExt");
    native_reg(fp, a[0], utab, ucap);
    if (is_sext && sw < dw) {
      uint64_t sbit = UINT64_C(1) << (sw - 1u);
      uint64_t smask = native_mask_u64(sw);
      fputs(" = (", fp); native_operand(fp, a[3], utab, ucap);
      fputs(" | ((", fp); native_operand(fp, a[3], utab, ucap);
      fprintf(fp, " & 0x%lxULL) ? 0x%lxULL : 0ULL))", (unsigned long)sbit, (unsigned long)(~smask));
      if (dw < 64u) fprintf(fp, " & 0x%lxULL", (unsigned long)native_mask_u64(dw));
      fputs(";\n", fp);
    } else if (dw == 64u || sw <= dw) {
      fputs(" = ", fp); native_operand(fp, a[3], utab, ucap); fputs(";\n", fp);
    } else {
      fputs(" = ", fp); native_operand(fp, a[3], utab, ucap);
      fprintf(fp, " & 0x%lxULL;\n", (unsigned long)native_mask_u64(dw));
    }
  } else if (!strcmp(op, "Instr.Select")) {
    native_reg(fp, a[0], utab, ucap); fputs(" = ", fp); native_operand(fp, a[2], utab, ucap); fputs(" ? ", fp);
    native_operand(fp, a[4], utab, ucap); fputs(" : ", fp); native_operand(fp, a[5], utab, ucap); fputs(";\n", fp);
  } else if (!strcmp(op, "Instr.Const")) {
    native_reg(fp, a[0], utab, ucap); fprintf(fp, " = %luULL;\n", (unsigned long)lem_big_to_u64(a[2].v.en->args[1].v.big));
  } else if (!strcmp(op, "Instr.Addr")) {
    native_reg(fp, a[0], utab, ucap); fputs(" = addr_sym_", fp); emit_c_ident(fp, lem_sym_str(a[1].v.sym)); fputs(";\n", fp);
  } else if (!strcmp(op, "Instr.PtrAdd")) {
    uint64_t step = lem_big_to_u64(a[3].v.big);
    native_reg(fp, a[0], utab, ucap);
    if (pw == 64u) {
      fputs(" = ", fp); native_operand(fp, a[1], utab, ucap); fputs(" + ", fp); native_operand(fp, a[2], utab, ucap);
      if (step != 1u) fprintf(fp, " * %luULL", (unsigned long)step);
      fputs(";\n", fp);
    } else {
      fputs(" = (", fp); native_operand(fp, a[1], utab, ucap); fputs(" + ", fp); native_operand(fp, a[2], utab, ucap);
      fprintf(fp, " * %luULL) & 0x%lxULL;\n", (unsigned long)step, (unsigned long)native_mask_u64((unsigned)pw));
    }
  } else if (!strcmp(op, "Instr.FieldPtr")) {
    LemVal field = lem_fn_struct_field_offset(lem_mk_u64(pw), a[1], a[3]);
    uint64_t offset = lem_big_to_u64(field.v.en->args[0].v.seq->items[0].v.big);
    native_reg(fp, a[0], utab, ucap);
    if (pw == 64u) {
      fputs(" = ", fp); native_operand(fp, a[2], utab, ucap);
      if (offset) fprintf(fp, " + %luULL", (unsigned long)offset);
      fputs(";\n", fp);
    } else {
      fputs(" = (", fp); native_operand(fp, a[2], utab, ucap);
      fprintf(fp, " + %luULL) & 0x%lxULL;\n", (unsigned long)offset, (unsigned long)native_mask_u64((unsigned)pw));
    }
  } else if (!strcmp(op, "Instr.ElemPtr")) {
    LemVal array = lem_fn_resolve_type(lem_mk_u64(pw), a[1]);
    uint64_t stride = lem_big_to_u64(lem_fn_type_stride(lem_mk_u64(pw), array.v.en->args[1]).v.big);
    native_reg(fp, a[0], utab, ucap);
    if (pw == 64u) {
      fputs(" = ", fp); native_operand(fp, a[2], utab, ucap); fputs(" + ", fp); native_operand(fp, a[3], utab, ucap);
      if (stride != 1u) fprintf(fp, " * %luULL", (unsigned long)stride);
      fputs(";\n", fp);
    } else {
      fputs(" = (", fp); native_operand(fp, a[2], utab, ucap); fputs(" + ", fp); native_operand(fp, a[3], utab, ucap);
      fprintf(fp, " * %luULL) & 0x%lxULL;\n", (unsigned long)stride, (unsigned long)native_mask_u64((unsigned)pw));
    }
  } else if (!strcmp(op, "Instr.Load") || !strcmp(op, "Instr.Store")) {
    int load = !strcmp(op, "Instr.Load");
    LemVal ty = a[load ? 1 : 0];
    unsigned w = c99_scalar_width(ty, pw);
    uint64_t align = lem_big_to_u64(a[3].v.big);
    if (!align) align = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(pw), ty).v.big);
    if (load) { native_reg(fp, a[0], utab, ucap); fputs(" = ", fp); }
    if (w == 64u || w == 32u || w == 16u || w == 8u) {
      fprintf(fp, "c99_%s%u(", load ? "ld" : "st", w);
      native_operand(fp, a[2], utab, ucap);
      fprintf(fp, ", %luULL", (unsigned long)align);
      if (!load) { fputs(", ", fp); native_operand(fp, a[1], utab, ucap); }
      fputs(");\n", fp);
    } else {
      fprintf(fp, "c99_native_%s(", load ? "load" : "store"); native_operand(fp, a[2], utab, ucap);
      fprintf(fp, ", %uu, %luULL", w, (unsigned long)align);
      if (!load) { fputs(", ", fp); native_operand(fp, a[1], utab, ucap); }
      fputs(");\n", fp);
    }
  } else if (!strcmp(op, "Instr.Alloca")) {
    uint64_t size = lem_big_to_u64(lem_fn_type_size(lem_mk_u64(pw), a[1]).v.big);
    uint64_t align = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(pw), a[1]).v.big);
    uint64_t override = lem_big_to_u64(a[2].v.big);
    size_t lidx = SIZE_MAX;
    if (override > align) align = override;
    if (blk_i == 0u) {
      for (k = 0; k < n_loc_alloca; k++) if (loc_alloca_j[k] == ins_j) { lidx = k; break; }
    }
    native_reg(fp, a[0], utab, ucap);
    if (lidx != SIZE_MAX) {
      fprintf(fp, " = C99_LALLOC(_la%lu, %luULL, %luULL);\n",
        (unsigned long)lidx, (unsigned long)size, (unsigned long)align);
    } else {
      fprintf(fp, " = c99_stack_alloc(%luULL, %luULL);\n",
        (unsigned long)size, (unsigned long)align);
    }
  } else if (!strcmp(op, "Instr.Memcpy") || !strcmp(op, "Instr.Memset")) {
    fputs(!strcmp(op, "Instr.Memcpy") ? "c99_native_copy(" : "c99_native_fill(", fp);
    native_operand(fp, a[0], utab, ucap); fputs(", ", fp);
    native_operand(fp, a[1], utab, ucap); fputs(", ", fp); native_operand(fp, a[2], utab, ucap); fputs(");\n", fp);
  } else if (!strcmp(op, "Instr.Call")) {
    const char *cnm = lem_sym_str(a[1].v.sym);
    size_t na = a[2].v.seq->len, nres = a[0].v.seq->len;
    const NativeDeclSlot *cslot = idx ? native_index_find(idx, a[1].v.sym) : NULL;
    int self = (a[1].v.sym == fn_sym);
    if (cslot && cslot->inl_kind != 0u && !self) {
      if (cslot->inl_kind <= 7u && nres == 1u) {
        int used = native_use_get(utab, ucap, a[0].v.seq->items[0].v.sym) > 0u;
        if (!used && cslot->inl_kind < 7u) {
          for (k = 0; k < na; k++) {
            fputs("(void)(", fp); native_operand(fp, a[2].v.seq->items[k], utab, ucap); fputs(");\n", fp);
          }
          return;
        }
        if (used) { native_reg(fp, a[0].v.seq->items[0], utab, ucap); fputs(" = ", fp); }
        else fputs("(void)", fp);
        if (cslot->inl_kind == 1u) {
          fprintf(fp, "%luULL;\n", (unsigned long)cslot->inl_c0);
        } else if (cslot->inl_kind == 2u) {
          native_operand(fp, a[2].v.seq->items[0], utab, ucap); fputs(";\n", fp);
        } else if (cslot->inl_kind == 3u) {
          native_operand(fp, a[2].v.seq->items[0], utab, ucap);
          fprintf(fp, " & 0x%lxULL;\n", (unsigned long)cslot->inl_c0);
        } else if (cslot->inl_kind == 4u) {
          native_operand(fp, a[2].v.seq->items[0], utab, ucap);
          fprintf(fp, " ? %luULL : %luULL;\n", (unsigned long)cslot->inl_c0, (unsigned long)cslot->inl_c1);
        } else if (cslot->inl_kind == 5u) {
          native_operand(fp, a[2].v.seq->items[0], utab, ucap); fputs(" + ", fp);
          native_operand(fp, a[2].v.seq->items[1], utab, ucap); fputs(";\n", fp);
        } else if (cslot->inl_kind == 6u) {
          native_operand(fp, a[2].v.seq->items[0], utab, ucap);
          fprintf(fp, " + %luULL;\n", (unsigned long)cslot->inl_c0);
        } else {
          fprintf(fp, "c99_ld%u(", (unsigned)cslot->inl_w);
          emit_native_aff_addr(fp, cslot, a[2].v.seq->items, utab, ucap);
          fprintf(fp, ", %uULL);\n", (unsigned)cslot->inl_align);
        }
        return;
      } else if (cslot->inl_kind == 8u && nres == 0u) {
        fprintf(fp, "c99_st%u(", (unsigned)cslot->inl_w);
        emit_native_aff_addr(fp, cslot, a[2].v.seq->items, utab, ucap);
        fprintf(fp, ", %uULL, ", (unsigned)cslot->inl_align);
        native_operand(fp, a[2].v.seq->items[cslot->inl_has_p1 ? 2u : 1u], utab, ucap);
        fputs(");\n", fp);
        return;
      } else if ((cslot->inl_kind == 9u || cslot->inl_kind == 10u) && nres == 0u) {
        fputs(cslot->inl_kind == 9u ? "c99_native_copy(" : "c99_native_fill(", fp);
        native_operand(fp, a[2].v.seq->items[0], utab, ucap); fputs(", ", fp);
        native_operand(fp, a[2].v.seq->items[1], utab, ucap); fputs(", ", fp);
        native_operand(fp, a[2].v.seq->items[2], utab, ucap); fputs(");\n", fp);
        return;
      }
    }
    if (self) {
      size_t pi;
      fputs("{ ", fp);
      fputs(nres == 1u ? "uint64_t" : "void", fp);
      fputs(" (*volatile _rec)(", fp);
      if (na == 0u && nres <= 1u) fputs("void", fp);
      else {
        size_t em = 0u;
        for (pi = 0; pi < na; pi++) { if (em++) fputs(", ", fp); fputs("uint64_t", fp); }
        if (nres >= 2u) for (pi = 0; pi < nres; pi++) { if (em++) fputs(", ", fp); fputs("uint64_t *", fp); }
      }
      fputs(") = dfn_", fp); emit_c_ident(fp, cnm); fputs(";\n", fp);
    }
    if (nres >= 2u) {
      if (!self) fputs("{ ", fp);
      fputs("uint64_t ", fp);
      for (k = 0; k < nres; k++) {
        if (k) fputs(", ", fp);
        fprintf(fp, "_cr%lu = 0", (unsigned long)k);
      }
      fputs(";\n", fp);
    }
    if (nres == 1u && native_use_get(utab, ucap, a[0].v.seq->items[0].v.sym) > 0u) {
      native_reg(fp, a[0].v.seq->items[0], utab, ucap);
      fputs(" = ", fp);
    }
    if (self) {
      fputs("_rec(", fp);
    } else {
      fputs("dfn_", fp); emit_c_ident(fp, cnm); fputs("(", fp);
    }
    {
      size_t em = 0u;
      for (k = 0; k < na; k++) {
        if (em++) fputs(", ", fp);
        native_operand(fp, a[2].v.seq->items[k], utab, ucap);
      }
      if (nres >= 2u) {
        for (k = 0; k < nres; k++) {
          if (em++) fputs(", ", fp);
          fprintf(fp, "&_cr%lu", (unsigned long)k);
        }
      }
    }
    fputs(");\n", fp);
    if (nres >= 2u) {
      for (k = 0; k < nres; k++) {
        if (native_use_get(utab, ucap, a[0].v.seq->items[k].v.sym) > 0u) {
          native_reg(fp, a[0].v.seq->items[k], utab, ucap);
          fprintf(fp, " = _cr%lu;\n", (unsigned long)k);
        }
      }
      fputs("}\n", fp);
    } else if (self) {
      fputs("}\n", fp);
    }
  }
}
#elif LEM_FAST_PART == 9
extern void emit_native_icmp_expr(FILE *fp, LemVal *a, uint64_t pw, int wrap,
                                  const NativeUseSlot *utab, size_t ucap);
extern void emit_native_instr(FILE *fp, LemVal instruction, uint32_t fn_sym,
                              const NativeProgIndex *idx, uint64_t pw,
                              const NativeUseSlot *utab, size_t ucap,
                              size_t blk_i, size_t ins_j,
                              const size_t *loc_alloca_j, size_t n_loc_alloca);
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 11 */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 9
static inline NativeUseSlot *native_use_find(NativeUseSlot *tab, size_t cap, uint32_t sym) {
  size_t mask = cap - 1u;
  size_t pos = ((size_t)sym * 2654435761u) & mask;
  uint32_t kp1 = sym + 1u;
  while (tab[pos].key_plus1) {
    if (tab[pos].key_plus1 == kp1) return &tab[pos];
    pos = (pos + 1u) & mask;
  }
  return NULL;
}

static inline void native_use_inc(NativeUseSlot *tab, size_t cap, uint32_t sym, int32_t blk) {
  size_t mask = cap - 1u;
  size_t pos = ((size_t)sym * 2654435761u) & mask;
  uint32_t kp1 = sym + 1u;
  while (tab[pos].key_plus1 && tab[pos].key_plus1 != kp1) pos = (pos + 1u) & mask;
  if (!tab[pos].key_plus1) {
    tab[pos].key_plus1 = kp1;
    tab[pos].use_blk = blk;
  } else if (tab[pos].use_blk != blk) {
    tab[pos].use_blk = -2;
  }
  tab[pos].uses++;
}

static inline void native_count_op(NativeUseSlot *tab, size_t cap, LemVal op, uint32_t sym_local, int32_t blk) {
  if (op.v.en->var_sym == sym_local) native_use_inc(tab, cap, op.v.en->args[0].v.sym, blk);
}

static inline void native_release_op(NativeUseSlot *tab, size_t cap, LemVal op, uint32_t sym_local,
                                     uint32_t *free_slots, uint32_t *nfree) {
  if (op.v.en->var_sym == sym_local) {
    NativeUseSlot *s = native_use_find(tab, cap, op.v.en->args[0].v.sym);
    if (s && s->pool_slot_plus1 > 0u && s->rem_uses > 0u) {
      if (--s->rem_uses == 0u) free_slots[(*nfree)++] = s->pool_slot_plus1 - 1u;
    }
  }
}

static int native_find_blk(LemVal blocks, const NativeBlkSlot *btab, size_t bcap, uint32_t lbl) {
  if (btab && bcap) {
    size_t mask = bcap - 1u;
    size_t pos = ((size_t)lbl * 2654435761u) & mask;
    uint32_t kp1 = lbl + 1u;
    while (btab[pos].key_plus1) {
      if (btab[pos].key_plus1 == kp1) return btab[pos].index;
      pos = (pos + 1u) & mask;
    }
    return 0;
  }
  return find_blk_index(blocks, lbl);
}

#ifndef LEM_FAST_DRIVER
static void emit_dfn_boxed_adapter(FILE *fp, const char *storage, LemVal decl, uint64_t pw) {
  const char *nm = lem_sym_str(lem_rec_get(decl, lem_intern_sym("name")).v.sym);
  LemVal ps = lem_rec_get(decl, lem_intern_sym("params"));
  LemVal rs = lem_rec_get(decl, lem_intern_sym("results"));
  size_t np = ps.v.seq->len, nr = rs.v.seq->len, i;
  emit_dfn_proto(fp, storage, nm, np, nr, 1);
  fprintf(fp, " {\n  LemVal ca[%luu] = {0}, cr[%luu] = {0}; LemArenaMark mark = lem_arena_mark();\n",
          (unsigned long)(np ? np : 1u), (unsigned long)(nr ? nr : 1u));
  if (nr == 1u) fputs("  uint64_t _ret;\n", fp);
  fputs("  (void)ca; (void)cr;\n", fp);
  for (i = 0; i < np; i++) {
    unsigned w = c99_scalar_width(lem_rec_get(ps.v.seq->items[i], lem_intern_sym("ty")), pw);
    fprintf(fp, "  ca[%luu] = c99_bits(%uu, _p%lu);\n", (unsigned long)i, w, (unsigned long)i);
  }
  fputs("  cfn_", fp); emit_c_ident(fp, nm); fputs("(ca, cr);\n", fp);
  if (nr == 1u) {
    fputs("  _ret = c99_scalar_value(cr[0u]);\n  lem_arena_reset(mark);\n  return _ret;\n}\n", fp);
  } else {
    for (i = 0; i < nr; i++)
      fprintf(fp, "  *_o%lu = c99_scalar_value(cr[%luu]);\n", (unsigned long)i, (unsigned long)i);
    fputs("  lem_arena_reset(mark);\n}\n", fp);
  }
}
#endif /* !LEM_FAST_DRIVER */

static void native_edge_opt(FILE *fp, LemVal blocks, const NativeBlkSlot *btab, size_t bcap,
                            LemVal target, LemVal args, int next_idx,
                            const NativeUseSlot *utab, size_t ucap) {
  int index = native_find_blk(blocks, btab, bcap, target.v.sym);
  LemVal ps = lem_rec_get(blocks.v.seq->items[index], lem_intern_sym("params"));
  size_t i;
  if (args.v.seq->len == 1u) {
    LemVal pnm = lem_rec_get(ps.v.seq->items[0], lem_intern_sym("name"));
    LemVal a0 = args.v.seq->items[0];
    if (strcmp(lem_sym_str(a0.v.en->var_sym), "Operand.Local") != 0 || a0.v.en->args[0].v.sym != pnm.v.sym) {
      native_reg(fp, pnm, NULL, 0u);
      fputs(" = ", fp); native_operand(fp, a0, utab, ucap); fputs(";\n", fp);
    }
  } else if (args.v.seq->len > 1u) {
    fprintf(fp, "{ uint64_t edge[%luu];\n", (unsigned long)args.v.seq->len);
    for (i = 0; i < args.v.seq->len; i++) {
      fprintf(fp, "edge[%luu] = ", (unsigned long)i); native_operand(fp, args.v.seq->items[i], utab, ucap); fputs(";\n", fp);
    }
    for (i = 0; i < ps.v.seq->len; i++) {
      native_reg(fp, lem_rec_get(ps.v.seq->items[i], lem_intern_sym("name")), NULL, 0u);
      fprintf(fp, " = edge[%luu];\n", (unsigned long)i);
    }
    fputs("}\n", fp);
  }
  if (index != next_idx) fprintf(fp, "goto block_%d;\n", index);
}

static void emit_native_reg_batch(FILE *fp, const LemVal *regs, size_t n, int zero_init,
                                  const NativeUseSlot *utab, size_t ucap) {
  size_t i;
  int any_unused = 0;
  if (!n) return;
  fputs("uint64_t ", fp);
  for (i = 0; i < n; i++) {
    if (i) fputs(",", fp);
    native_reg(fp, regs[i], NULL, 0u);
    if (zero_init) fputs("=0", fp);
  }
  fputs(";\n", fp);
  for (i = 0; i < n; i++) {
    if (native_use_get(utab, ucap, regs[i].v.sym) == 0u) {
      fputs("(void)", fp);
      native_reg(fp, regs[i], NULL, 0u);
      fputs(";", fp);
      any_unused = 1;
    }
  }
  if (any_unused) fputs("\n", fp);
}

LDRV_API void emit_native_function(FILE *fp, LemVal fn, const NativeProgIndex *idx,
                                   uint64_t pw, int sharded, int pure_native) {
  const char *sto = sharded ? "" : "static ";
  LemVal name = lem_rec_get(fn, lem_intern_sym("name"));
  const char *nm = lem_sym_str(name.v.sym);
  LemVal ps = lem_rec_get(fn, lem_intern_sym("params"));
  LemVal rs = lem_rec_get(fn, lem_intern_sym("results"));
  LemVal blocks = lem_rec_get(fn, lem_intern_sym("blocks"));
  size_t np = ps.v.seq->len, nr = rs.v.seq->len;
  NativeBlkSlot *btab = NULL;
  NativeUseSlot *utab = NULL;
  uint8_t *blk_used = NULL, *blk_fold_cmp = NULL;
  uint32_t *free_slots = NULL;
  uint32_t max_pool = 0u;
  size_t bcap = 0, ucap = 32u, ndefs = np;
  size_t i, j, k;
  int has_dyn_alloca = 0;
  size_t n_loc_alloca = 0u, loc_alloca_bytes = 0u;
  size_t loc_alloca_j[16], loc_alloca_words[16];
  LemVal rbatch[32];
  size_t rbn = 0;
  uint32_t sym_local = lem_intern_sym("Operand.Local");
  uint32_t sym_intbin = lem_intern_sym("Instr.IntBin");
  uint32_t sym_intun = lem_intern_sym("Instr.IntUn");
  uint32_t sym_icmp = lem_intern_sym("Instr.ICmp");
  uint32_t sym_conv = lem_intern_sym("Instr.Conv");
  uint32_t sym_select = lem_intern_sym("Instr.Select");
  uint32_t sym_ptradd = lem_intern_sym("Instr.PtrAdd");
  uint32_t sym_fieldptr = lem_intern_sym("Instr.FieldPtr");
  uint32_t sym_elemptr = lem_intern_sym("Instr.ElemPtr");
  uint32_t sym_load = lem_intern_sym("Instr.Load");
  uint32_t sym_store = lem_intern_sym("Instr.Store");
  uint32_t sym_alloca = lem_intern_sym("Instr.Alloca");
  uint32_t sym_memcpy = lem_intern_sym("Instr.Memcpy");
  uint32_t sym_memset = lem_intern_sym("Instr.Memset");
  uint32_t sym_call = lem_intern_sym("Instr.Call");
  uint32_t sym_jmp = lem_intern_sym("Term.Jmp");
  uint32_t sym_br = lem_intern_sym("Term.Br");
  uint32_t sym_ret = lem_intern_sym("Term.Ret");
  if (blocks.v.seq->len > 16u) {
    uint32_t sym_label = lem_intern_sym("label");
    bcap = 32u;
    while (bcap < blocks.v.seq->len * 2u + 8u) bcap *= 2u;
    btab = (NativeBlkSlot *)calloc(bcap, sizeof(NativeBlkSlot));
    if (!btab) { fprintf(stderr, "lemmy0: out of memory indexing blocks\n"); exit(2); }
    for (i = 0; i < blocks.v.seq->len; i++) {
      uint32_t lbl = lem_rec_get(blocks.v.seq->items[i], sym_label).v.sym;
      size_t pos = ((size_t)lbl * 2654435761u) & (bcap - 1u);
      while (btab[pos].key_plus1) pos = (pos + 1u) & (bcap - 1u);
      btab[pos].key_plus1 = lbl + 1u;
      btab[pos].index = (int)i;
    }
  }
  for (i = 0; i < blocks.v.seq->len; i++) {
    LemVal b = blocks.v.seq->items[i];
    ndefs += lem_rec_get(b, lem_intern_sym("params")).v.seq->len +
             lem_rec_get(b, lem_intern_sym("instrs")).v.seq->len;
  }
  while (ucap < ndefs * 2u + 16u) ucap *= 2u;
  utab = (NativeUseSlot *)calloc(ucap, sizeof(NativeUseSlot));
  blk_used = (uint8_t *)calloc(blocks.v.seq->len ? blocks.v.seq->len : 1u, 1u);
  blk_fold_cmp = (uint8_t *)calloc(blocks.v.seq->len ? blocks.v.seq->len : 1u, 1u);
  if (!utab || !blk_used || !blk_fold_cmp) exit(2);
  for (i = 0; i < blocks.v.seq->len; i++) {
    LemVal block = blocks.v.seq->items[i];
    LemVal ins = lem_rec_get(block, lem_intern_sym("instrs"));
    LemVal term = lem_rec_get(block, lem_intern_sym("term"));
    uint32_t tsym = term.v.en->var_sym;
    LemVal *t = term.v.en->args;
    int32_t bi = (int32_t)i;
    for (j = 0; j < ins.v.seq->len; j++) {
      LemVal iv = ins.v.seq->items[j];
      uint32_t vs = iv.v.en->var_sym;
      LemVal *a = iv.v.en->args;
      if (vs == sym_alloca) {
        if (i > 0u) has_dyn_alloca = 1;
      } else if (vs == sym_intbin || vs == sym_icmp) {
        native_count_op(utab, ucap, a[3], sym_local, bi);
        native_count_op(utab, ucap, a[4], sym_local, bi);
      } else if (vs == sym_conv || vs == sym_intun) {
        native_count_op(utab, ucap, a[3], sym_local, bi);
      } else if (vs == sym_select) {
        native_count_op(utab, ucap, a[2], sym_local, bi);
        native_count_op(utab, ucap, a[4], sym_local, bi);
        native_count_op(utab, ucap, a[5], sym_local, bi);
      } else if (vs == sym_ptradd) {
        native_count_op(utab, ucap, a[1], sym_local, bi);
        native_count_op(utab, ucap, a[2], sym_local, bi);
      } else if (vs == sym_fieldptr || vs == sym_load) {
        native_count_op(utab, ucap, a[2], sym_local, bi);
      } else if (vs == sym_elemptr) {
        native_count_op(utab, ucap, a[2], sym_local, bi);
        native_count_op(utab, ucap, a[3], sym_local, bi);
      } else if (vs == sym_store) {
        native_count_op(utab, ucap, a[1], sym_local, bi);
        native_count_op(utab, ucap, a[2], sym_local, bi);
      } else if (vs == sym_memcpy || vs == sym_memset) {
        native_count_op(utab, ucap, a[0], sym_local, bi);
        native_count_op(utab, ucap, a[1], sym_local, bi);
        native_count_op(utab, ucap, a[2], sym_local, bi);
      } else if (vs == sym_call) {
        LemVal cargs = a[2];
        for (k = 0; k < cargs.v.seq->len; k++)
          native_count_op(utab, ucap, cargs.v.seq->items[k], sym_local, bi);
      }
    }
    if (tsym == sym_jmp) {
      int ti = native_find_blk(blocks, btab, bcap, t[0].v.sym);
      if (ti != (int)(i + 1u)) blk_used[ti] = 1;
      for (k = 0; k < t[1].v.seq->len; k++) native_count_op(utab, ucap, t[1].v.seq->items[k], sym_local, bi);
    } else if (tsym == sym_br) {
      int ti = native_find_blk(blocks, btab, bcap, t[1].v.sym);
      int fi = native_find_blk(blocks, btab, bcap, t[3].v.sym);
      if (ti != (int)(i + 1u)) blk_used[ti] = 1;
      if (fi != (int)(i + 1u)) blk_used[fi] = 1;
      native_count_op(utab, ucap, t[0], sym_local, bi);
      for (k = 0; k < t[2].v.seq->len; k++) native_count_op(utab, ucap, t[2].v.seq->items[k], sym_local, bi);
      for (k = 0; k < t[4].v.seq->len; k++) native_count_op(utab, ucap, t[4].v.seq->items[k], sym_local, bi);
    } else if (tsym == sym_ret) {
      for (k = 0; k < t[0].v.seq->len; k++) native_count_op(utab, ucap, t[0].v.seq->items[k], sym_local, bi);
    }
  }
  for (i = 0; i < blocks.v.seq->len; i++) {
    LemVal block = blocks.v.seq->items[i];
    LemVal ins = lem_rec_get(block, lem_intern_sym("instrs"));
    LemVal term = lem_rec_get(block, lem_intern_sym("term"));
    if (term.v.en->var_sym == sym_br && ins.v.seq->len >= 1u) {
      LemVal cond = term.v.en->args[0];
      LemVal last = ins.v.seq->items[ins.v.seq->len - 1u];
      if (cond.v.en->var_sym == sym_local && last.v.en->var_sym == sym_icmp &&
          last.v.en->args[0].v.sym == cond.v.en->args[0].v.sym &&
          native_use_get(utab, ucap, cond.v.en->args[0].v.sym) == 1u) {
        blk_fold_cmp[i] = 1u;
      }
    }
  }
  /* Pool block-local instruction temporaries into _t0.._t(K-1) with live-range reuse. */
  free_slots = (uint32_t *)malloc((ndefs + 16u) * sizeof(uint32_t));
  if (!free_slots) exit(2);
  for (i = 0; i < blocks.v.seq->len; i++) {
    LemVal block = blocks.v.seq->items[i];
    LemVal ins = lem_rec_get(block, lem_intern_sym("instrs"));
    size_t nins = ins.v.seq->len - (blk_fold_cmp[i] ? 1u : 0u);
    uint32_t next_slot = 0u, nfree = 0u;
    int32_t bi = (int32_t)i;
    for (j = 0; j < nins; j++) {
      LemVal iv = ins.v.seq->items[j];
      uint32_t vs = iv.v.en->var_sym;
      LemVal *a = iv.v.en->args;
      if (vs != sym_store && vs != sym_memcpy && vs != sym_memset) {
        if (vs == sym_call) {
          LemVal names = a[0];
          for (k = 0; k < names.v.seq->len; k++) {
            NativeUseSlot *s = native_use_find(utab, ucap, names.v.seq->items[k].v.sym);
            if (s && s->uses > 0u && s->use_blk == bi) {
              uint32_t sl = (nfree > 0u) ? free_slots[--nfree] : next_slot++;
              if (sl + 1u > max_pool) max_pool = sl + 1u;
              s->pool_slot_plus1 = sl + 1u;
              s->rem_uses = s->uses;
            }
          }
        } else {
          NativeUseSlot *s = native_use_find(utab, ucap, a[0].v.sym);
          if (s && s->uses > 0u && s->use_blk == bi) {
            uint32_t sl = (nfree > 0u) ? free_slots[--nfree] : next_slot++;
            if (sl + 1u > max_pool) max_pool = sl + 1u;
            s->pool_slot_plus1 = sl + 1u;
            s->rem_uses = s->uses;
          }
        }
      }
      if (vs == sym_intbin || vs == sym_icmp) {
        native_release_op(utab, ucap, a[3], sym_local, free_slots, &nfree);
        native_release_op(utab, ucap, a[4], sym_local, free_slots, &nfree);
      } else if (vs == sym_conv || vs == sym_intun) {
        native_release_op(utab, ucap, a[3], sym_local, free_slots, &nfree);
      } else if (vs == sym_select) {
        native_release_op(utab, ucap, a[2], sym_local, free_slots, &nfree);
        native_release_op(utab, ucap, a[4], sym_local, free_slots, &nfree);
        native_release_op(utab, ucap, a[5], sym_local, free_slots, &nfree);
      } else if (vs == sym_ptradd) {
        native_release_op(utab, ucap, a[1], sym_local, free_slots, &nfree);
        native_release_op(utab, ucap, a[2], sym_local, free_slots, &nfree);
      } else if (vs == sym_fieldptr || vs == sym_load) {
        native_release_op(utab, ucap, a[2], sym_local, free_slots, &nfree);
      } else if (vs == sym_elemptr) {
        native_release_op(utab, ucap, a[2], sym_local, free_slots, &nfree);
        native_release_op(utab, ucap, a[3], sym_local, free_slots, &nfree);
      } else if (vs == sym_store) {
        native_release_op(utab, ucap, a[1], sym_local, free_slots, &nfree);
        native_release_op(utab, ucap, a[2], sym_local, free_slots, &nfree);
      } else if (vs == sym_memcpy || vs == sym_memset) {
        native_release_op(utab, ucap, a[0], sym_local, free_slots, &nfree);
        native_release_op(utab, ucap, a[1], sym_local, free_slots, &nfree);
        native_release_op(utab, ucap, a[2], sym_local, free_slots, &nfree);
      } else if (vs == sym_call) {
        LemVal cargs = a[2];
        for (k = 0; k < cargs.v.seq->len; k++)
          native_release_op(utab, ucap, cargs.v.seq->items[k], sym_local, free_slots, &nfree);
      }
    }
  }
  free(free_slots);
  /* Classify entry-block allocas: small fixed-size ones use C stack under LEM_FAST_MEM. */
  if (blocks.v.seq->len > 0u) {
    LemVal ins0 = lem_rec_get(blocks.v.seq->items[0], lem_intern_sym("instrs"));
    for (j = 0; j < ins0.v.seq->len; j++) {
      LemVal iv = ins0.v.seq->items[j];
      if (iv.v.en->var_sym == sym_alloca) {
        LemVal *a = iv.v.en->args;
        uint64_t sz = lem_big_to_u64(lem_fn_type_size(lem_mk_u64(pw), a[1]).v.big);
        uint64_t al = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(pw), a[1]).v.big);
        uint64_t ov = lem_big_to_u64(a[2].v.big);
        size_t nw = sz ? (size_t)((sz + 7u) / 8u) : 1u;
        if (ov > al) al = ov;
        if (pure_native && !blk_used[0] && sz <= 64u && al <= 8u &&
            n_loc_alloca < 16u && loc_alloca_bytes + nw * 8u <= 256u) {
          loc_alloca_j[n_loc_alloca] = j;
          loc_alloca_words[n_loc_alloca] = nw;
          loc_alloca_bytes += nw * 8u;
          n_loc_alloca++;
        } else {
          has_dyn_alloca = 1;
        }
      }
    }
  }
  emit_dfn_proto(fp, sto, nm, np, nr, 1);
  fputs(" {\n", fp);
  if (has_dyn_alloca) fputs("C99StackMark stack_mark = c99_stack_mark();\n", fp);
  else if (n_loc_alloca > 0u) fputs("C99_LMARK_DECL\n", fp);
  for (k = 0; k < n_loc_alloca; k++) {
    fprintf(fp, "uint64_t _la%lu[%luu] = {0};\n", (unsigned long)k, (unsigned long)loc_alloca_words[k]);
  }
  for (i = 0; i < np; i++) {
    LemVal n = lem_rec_get(ps.v.seq->items[i], lem_intern_sym("name"));
    fputs("uint64_t ", fp); native_reg(fp, n, NULL, 0u); fprintf(fp, "=_p%lu;", (unsigned long)i);
    if (native_use_get(utab, ucap, n.v.sym) == 0u) {
      fputs("(void)", fp); native_reg(fp, n, NULL, 0u); fputs(";", fp);
    }
    fputs("\n", fp);
  }
  for (i = 0; i < (size_t)max_pool; i += 32u) {
    size_t end = (i + 32u < (size_t)max_pool) ? (i + 32u) : (size_t)max_pool;
    fputs("uint64_t ", fp);
    for (j = i; j < end; j++) {
      if (j > i) fputs(",", fp);
      fprintf(fp, "_t%lu", (unsigned long)j);
    }
    fputs(";\n", fp);
  }
  for (i = 0; i < blocks.v.seq->len; i++) {
    LemVal b = blocks.v.seq->items[i], bps = lem_rec_get(b, lem_intern_sym("params"));
    for (j = 0; j < bps.v.seq->len; j++) {
      rbatch[rbn++] = lem_rec_get(bps.v.seq->items[j], lem_intern_sym("name"));
      if (rbn == 32u) { emit_native_reg_batch(fp, rbatch, rbn, 1, utab, ucap); rbn = 0u; }
    }
  }
  emit_native_reg_batch(fp, rbatch, rbn, 1, utab, ucap);
  rbn = 0u;
  for (i = 0; i < blocks.v.seq->len; i++) {
    LemVal b = blocks.v.seq->items[i], ins = lem_rec_get(b, lem_intern_sym("instrs"));
    size_t nins = ins.v.seq->len - (blk_fold_cmp[i] ? 1u : 0u);
    for (j = 0; j < nins; j++) {
      LemVal iv = ins.v.seq->items[j];
      uint32_t vs = iv.v.en->var_sym;
      if (vs == sym_store || vs == sym_memcpy || vs == sym_memset) continue;
      if (vs == sym_call) {
        LemVal names = iv.v.en->args[0];
        for (k = 0; k < names.v.seq->len; k++) {
          const NativeUseSlot *s = native_use_cfind(utab, ucap, names.v.seq->items[k].v.sym);
          if (!s || s->uses == 0u || s->pool_slot_plus1 > 0u) continue;
          rbatch[rbn++] = names.v.seq->items[k];
          if (rbn == 32u) { emit_native_reg_batch(fp, rbatch, rbn, 0, utab, ucap); rbn = 0u; }
        }
      } else {
        const NativeUseSlot *s = native_use_cfind(utab, ucap, iv.v.en->args[0].v.sym);
        if (s && s->pool_slot_plus1 > 0u) continue;
        rbatch[rbn++] = iv.v.en->args[0];
        if (rbn == 32u) { emit_native_reg_batch(fp, rbatch, rbn, 0, utab, ucap); rbn = 0u; }
      }
    }
  }
  emit_native_reg_batch(fp, rbatch, rbn, 0, utab, ucap);
  for (i = 0; i < blocks.v.seq->len; i++) {
    LemVal block = blocks.v.seq->items[i], ins = lem_rec_get(block, lem_intern_sym("instrs"));
    LemVal term = lem_rec_get(block, lem_intern_sym("term"));
    const char *tk = lem_sym_str(term.v.en->var_sym);
    LemVal *t = term.v.en->args;
    size_t nins = ins.v.seq->len - (blk_fold_cmp[i] ? 1u : 0u);
    if (blk_used[i]) fprintf(fp, "block_%lu:;\n", (unsigned long)i);
    for (j = 0; j < nins; j++) {
      emit_native_instr(fp, ins.v.seq->items[j], name.v.sym, idx, pw, utab, ucap,
                        i, j, loc_alloca_j, n_loc_alloca);
    }
    if (!strcmp(tk, "Term.Jmp")) native_edge_opt(fp, blocks, btab, bcap, t[0], t[1], (int)(i + 1u), utab, ucap);
    else if (!strcmp(tk, "Term.Br")) {
      int ti = native_find_blk(blocks, btab, bcap, t[1].v.sym);
      int fi = native_find_blk(blocks, btab, bcap, t[3].v.sym);
      int ni = (int)(i + 1u);
      LemVal *fcmp = blk_fold_cmp[i] ? ins.v.seq->items[ins.v.seq->len - 1u].v.en->args : NULL;
      if (ti == ni && t[2].v.seq->len == 0u && (fi != ni || t[4].v.seq->len > 0u)) {
        fputs("if (!", fp);
        if (fcmp) emit_native_icmp_expr(fp, fcmp, pw, 1, utab, ucap);
        else { fputs("(", fp); native_operand(fp, t[0], utab, ucap); fputs(")", fp); }
        fputs(") {\n", fp);
        native_edge_opt(fp, blocks, btab, bcap, t[3], t[4], ni, utab, ucap);
        fputs("}\n", fp);
      } else if (fi == ni && t[4].v.seq->len == 0u && (ti != ni || t[2].v.seq->len > 0u)) {
        fputs("if (", fp);
        if (fcmp) emit_native_icmp_expr(fp, fcmp, pw, 0, utab, ucap); else native_operand(fp, t[0], utab, ucap);
        fputs(") {\n", fp);
        native_edge_opt(fp, blocks, btab, bcap, t[1], t[2], ni, utab, ucap);
        fputs("}\n", fp);
      } else {
        fputs("if (", fp);
        if (fcmp) emit_native_icmp_expr(fp, fcmp, pw, 0, utab, ucap); else native_operand(fp, t[0], utab, ucap);
        fputs(") {\n", fp);
        native_edge_opt(fp, blocks, btab, bcap, t[1], t[2], ni, utab, ucap);
        fputs("} else {\n", fp);
        native_edge_opt(fp, blocks, btab, bcap, t[3], t[4], ni, utab, ucap);
        fputs("}\n", fp);
      }
    } else if (!strcmp(tk, "Term.Ret")) {
      if (nr == 1u) {
        if (has_dyn_alloca) {
          fputs("{ uint64_t _rv = ", fp); native_operand(fp, t[0].v.seq->items[0], utab, ucap); fputs(";\n", fp);
          fputs("c99_stack_restore(stack_mark);\nreturn _rv; }\n", fp);
        } else if (n_loc_alloca > 0u) {
          fputs("C99_LRET1(", fp); native_operand(fp, t[0].v.seq->items[0], utab, ucap); fputs(");\n", fp);
        } else {
          fputs("return ", fp); native_operand(fp, t[0].v.seq->items[0], utab, ucap); fputs(";\n", fp);
        }
      } else {
        for (k = 0; k < t[0].v.seq->len; k++) {
          fprintf(fp, "*_o%lu = ", (unsigned long)k); native_operand(fp, t[0].v.seq->items[k], utab, ucap); fputs(";\n", fp);
        }
        if (has_dyn_alloca) fputs("c99_stack_restore(stack_mark);\n", fp);
        else if (n_loc_alloca > 0u) fputs("C99_LRESTORE_STMT\n", fp);
        fputs("return;\n", fp);
      }
    } else {
      int code = !strcmp(tk, "Term.Trap") ? 134 : 126;
      if (has_dyn_alloca) fputs("c99_stack_restore(stack_mark);\n", fp);
      else if (n_loc_alloca > 0u) fputs("C99_LRESTORE_STMT\n", fp);
      if (pure_native) {
        fprintf(fp, "c99_trap(%d);\n", code);
      } else {
        fprintf(fp, "fprintf(stderr, \"STATUS: %s\\n\"); exit(%d);\n",
          code == 134 ? "Trapped" : "Stuck(unreachable)", code);
      }
      if (nr == 1u) fputs("return 0ULL;\n", fp);
    }
  }
  free(btab);
  free(utab);
  free(blk_used);
  free(blk_fold_cmp);
  fputs("}\n", fp);
  if (pure_native) return;
  if (!sharded) {
    fputs("#ifdef LEM_CORE_EMBEDDED\nstatic inline void nfn_", fp); emit_c_ident(fp, nm);
    fputs("(const uint64_t *args, uint64_t *rets) {\n  (void)args; (void)rets;\n  ", fp);
    if (nr == 1u) fputs("rets[0u] = ", fp);
    fputs("dfn_", fp); emit_c_ident(fp, nm); fputs("(", fp);
    {
      size_t em = 0u;
      for (i = 0; i < np; i++) {
        if (em++) fputs(", ", fp);
        fprintf(fp, "args[%luu]", (unsigned long)i);
      }
      if (nr >= 2u) {
        for (i = 0; i < nr; i++) {
          if (em++) fputs(", ", fp);
          fprintf(fp, "&rets[%luu]", (unsigned long)i);
        }
      }
    }
    fputs(");\n}\n#endif\n", fp);
  }
  fprintf(fp, "%svoid cfn_", sto); emit_c_ident(fp, nm);
  fputs("(const LemVal *args, LemVal *rets) {\n  (void)args; (void)rets;\n", fp);
  if (nr == 1u) {
    fprintf(fp, "  rets[0u] = c99_bits(%uu, dfn_", c99_scalar_width(rs.v.seq->items[0], pw));
    emit_c_ident(fp, nm); fputs("(", fp);
    for (i = 0; i < np; i++) {
      if (i) fputs(", ", fp);
      fprintf(fp, "c99_scalar_value(args[%luu])", (unsigned long)i);
    }
    fputs("));\n}\n", fp);
  } else if (nr == 0u) {
    fputs("  dfn_", fp); emit_c_ident(fp, nm); fputs("(", fp);
    for (i = 0; i < np; i++) {
      if (i) fputs(", ", fp);
      fprintf(fp, "c99_scalar_value(args[%luu])", (unsigned long)i);
    }
    fputs(");\n}\n", fp);
  } else {
    fputs("  uint64_t ", fp);
    for (i = 0; i < nr; i++) { if (i) fputs(", ", fp); fprintf(fp, "_r%lu = 0", (unsigned long)i); }
    fputs(";\n  dfn_", fp); emit_c_ident(fp, nm); fputs("(", fp);
    {
      size_t em = 0u;
      for (i = 0; i < np; i++) {
        if (em++) fputs(", ", fp);
        fprintf(fp, "c99_scalar_value(args[%luu])", (unsigned long)i);
      }
      for (i = 0; i < nr; i++) {
        if (em++) fputs(", ", fp);
        fprintf(fp, "&_r%lu", (unsigned long)i);
      }
    }
    fputs(");\n", fp);
    for (i = 0; i < nr; i++) {
      fprintf(fp, "  rets[%luu] = c99_bits(%uu, _r%lu);\n", (unsigned long)i,
              c99_scalar_width(rs.v.seq->items[i], pw), (unsigned long)i);
    }
    fputs("}\n", fp);
  }
}
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 9 */

#endif /* !LEM_FAST_PART || LEM_FAST_PART == 3 || LEM_FAST_PART == 9 || LEM_FAST_PART == 11 */
#endif
