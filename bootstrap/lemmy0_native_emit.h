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
} NativeUseSlot;

static inline void native_use_inc(NativeUseSlot *tab, size_t cap, uint32_t sym) {
  size_t mask = cap - 1u;
  size_t pos = ((size_t)sym * 2654435761u) & mask;
  uint32_t kp1 = sym + 1u;
  while (tab[pos].key_plus1 && tab[pos].key_plus1 != kp1) pos = (pos + 1u) & mask;
  tab[pos].key_plus1 = kp1;
  tab[pos].uses++;
}

static inline uint32_t native_use_get(const NativeUseSlot *tab, size_t cap, uint32_t sym) {
  size_t mask = cap - 1u;
  size_t pos = ((size_t)sym * 2654435761u) & mask;
  uint32_t kp1 = sym + 1u;
  while (tab[pos].key_plus1) {
    if (tab[pos].key_plus1 == kp1) return tab[pos].uses;
    pos = (pos + 1u) & mask;
  }
  return 0u;
}

static inline void native_count_op(NativeUseSlot *tab, size_t cap, LemVal op, uint32_t sym_local) {
  if (op.v.en->var_sym == sym_local) native_use_inc(tab, cap, op.v.en->args[0].v.sym);
}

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

static const NativeDeclSlot *native_index_find(const NativeProgIndex *idx, uint32_t name) {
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

static void native_index_init(NativeProgIndex *idx, LemVal prog, uint64_t pw) {
  LemVal fns = lem_rec_get(prog, lem_intern_sym("fns"));
  LemVal exts = lem_rec_get(prog, lem_intern_sym("externs"));
  uint32_t sym_name = lem_intern_sym("name");
  size_t total = fns.v.seq->len + exts.v.seq->len;
  size_t cap = 32u, i;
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
}

static void native_index_free(NativeProgIndex *idx) {
  free(idx->slots);
  idx->slots = NULL;
  idx->cap = 0;
}

static int native_index_is_native(const NativeProgIndex *idx, uint32_t name) {
  const NativeDeclSlot *s = native_index_find(idx, name);
  return s ? (int)s->native_ok : 0;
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

static void native_reg(FILE *fp, LemVal name) {
  fputs("r_", fp); emit_c_ident(fp, lem_sym_str(name.v.sym));
}

static int native_lit_u64(LemVal op, uint64_t *out) {
  if (!strcmp(lem_sym_str(op.v.en->var_sym), "Operand.Lit")) {
    *out = lem_big_to_u64(op.v.en->args[1].v.en->args[1].v.big);
    return 1;
  }
  return 0;
}

static int native_same_operand(LemVal a, LemVal b) {
  if (a.v.en->var_sym != b.v.en->var_sym) return 0;
  if (!strcmp(lem_sym_str(a.v.en->var_sym), "Operand.Lit")) return 0;
  return a.v.en->args[0].v.sym == b.v.en->args[0].v.sym;
}

static void native_operand(FILE *fp, LemVal op) {
  const char *kind = lem_sym_str(op.v.en->var_sym);
  if (!strcmp(kind, "Operand.Local")) native_reg(fp, op.v.en->args[0]);
  else if (!strcmp(kind, "Operand.Sym")) {
    fputs("addr_sym_", fp); emit_c_ident(fp, lem_sym_str(op.v.en->args[0].v.sym));
  } else fprintf(fp, "%luULL", (unsigned long)lem_big_to_u64(op.v.en->args[1].v.en->args[1].v.big));
}

static uint64_t native_mask_u64(unsigned w) {
  return w >= 64u ? UINT64_MAX : (UINT64_C(1) << w) - 1u;
}

static void emit_dfn_proto(FILE *fp, const char *storage, const char *name,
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
                            LemVal target, LemVal args, int next_idx) {
  int index = native_find_blk(blocks, btab, bcap, target.v.sym);
  LemVal ps = lem_rec_get(blocks.v.seq->items[index], lem_intern_sym("params"));
  size_t i;
  if (args.v.seq->len == 1u) {
    LemVal pnm = lem_rec_get(ps.v.seq->items[0], lem_intern_sym("name"));
    LemVal a0 = args.v.seq->items[0];
    if (strcmp(lem_sym_str(a0.v.en->var_sym), "Operand.Local") != 0 || a0.v.en->args[0].v.sym != pnm.v.sym) {
      native_reg(fp, pnm);
      fputs(" = ", fp); native_operand(fp, a0); fputs(";\n", fp);
    }
  } else if (args.v.seq->len > 1u) {
    fprintf(fp, "{ uint64_t edge[%luu];\n", (unsigned long)args.v.seq->len);
    for (i = 0; i < args.v.seq->len; i++) {
      fprintf(fp, "edge[%luu] = ", (unsigned long)i); native_operand(fp, args.v.seq->items[i]); fputs(";\n", fp);
    }
    for (i = 0; i < ps.v.seq->len; i++) {
      native_reg(fp, lem_rec_get(ps.v.seq->items[i], lem_intern_sym("name")));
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
    native_reg(fp, regs[i]);
    if (zero_init) fputs("=0", fp);
  }
  fputs(";\n", fp);
  for (i = 0; i < n; i++) {
    if (native_use_get(utab, ucap, regs[i].v.sym) == 0u) {
      fputs("(void)", fp);
      native_reg(fp, regs[i]);
      fputs(";", fp);
      any_unused = 1;
    }
  }
  if (any_unused) fputs("\n", fp);
}

static void emit_native_icmp_expr(FILE *fp, LemVal *a, uint64_t pw, int wrap) {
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
    native_operand(fp, a[3]); fputs(", ", fp); native_operand(fp, a[4]); fputs(")", fp);
  } else if (cop >= 0 && cop <= 5) {
    if (wrap) fputs("(", fp);
    native_operand(fp, a[3]); fputs(cops[cop], fp); native_operand(fp, a[4]);
    if (wrap) fputs(")", fp);
  } else {
    uint64_t sign = UINT64_C(1) << (w - 1u);
    if (wrap) fputs("(", fp);
    fputs("(", fp); native_operand(fp, a[3]);
    fprintf(fp, " ^ 0x%lxULL)%s(", (unsigned long)sign, cops[cop - 4]);
    native_operand(fp, a[4]); fprintf(fp, " ^ 0x%lxULL)", (unsigned long)sign);
    if (wrap) fputs(")", fp);
  }
}

static void emit_native_function(FILE *fp, LemVal fn, const NativeProgIndex *idx,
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
  size_t bcap = 0, ucap = 32u, ndefs = np;
  size_t i, j, k;
  int has_alloca = 0;
  LemVal rbatch[32];
  size_t rbn = 0;
  uint32_t sym_local = lem_intern_sym("Operand.Local");
  uint32_t sym_intbin = lem_intern_sym("Instr.IntBin");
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
  (void)idx;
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
    for (j = 0; j < ins.v.seq->len; j++) {
      LemVal iv = ins.v.seq->items[j];
      uint32_t vs = iv.v.en->var_sym;
      LemVal *a = iv.v.en->args;
      if (vs == sym_alloca) has_alloca = 1;
      else if (vs == sym_intbin || vs == sym_icmp) {
        native_count_op(utab, ucap, a[3], sym_local);
        native_count_op(utab, ucap, a[4], sym_local);
      } else if (vs == sym_conv) {
        native_count_op(utab, ucap, a[3], sym_local);
      } else if (vs == sym_select) {
        native_count_op(utab, ucap, a[2], sym_local);
        native_count_op(utab, ucap, a[4], sym_local);
        native_count_op(utab, ucap, a[5], sym_local);
      } else if (vs == sym_ptradd) {
        native_count_op(utab, ucap, a[1], sym_local);
        native_count_op(utab, ucap, a[2], sym_local);
      } else if (vs == sym_fieldptr || vs == sym_load) {
        native_count_op(utab, ucap, a[2], sym_local);
      } else if (vs == sym_elemptr) {
        native_count_op(utab, ucap, a[2], sym_local);
        native_count_op(utab, ucap, a[3], sym_local);
      } else if (vs == sym_store) {
        native_count_op(utab, ucap, a[1], sym_local);
        native_count_op(utab, ucap, a[2], sym_local);
      } else if (vs == sym_memcpy || vs == sym_memset) {
        native_count_op(utab, ucap, a[0], sym_local);
        native_count_op(utab, ucap, a[1], sym_local);
        native_count_op(utab, ucap, a[2], sym_local);
      } else if (vs == sym_call) {
        LemVal cargs = a[2];
        for (k = 0; k < cargs.v.seq->len; k++)
          native_count_op(utab, ucap, cargs.v.seq->items[k], sym_local);
      }
    }
    if (tsym == sym_jmp) {
      int ti = native_find_blk(blocks, btab, bcap, t[0].v.sym);
      if (ti != (int)(i + 1u)) blk_used[ti] = 1;
      for (k = 0; k < t[1].v.seq->len; k++) native_count_op(utab, ucap, t[1].v.seq->items[k], sym_local);
    } else if (tsym == sym_br) {
      int ti = native_find_blk(blocks, btab, bcap, t[1].v.sym);
      int fi = native_find_blk(blocks, btab, bcap, t[3].v.sym);
      if (ti != (int)(i + 1u)) blk_used[ti] = 1;
      if (fi != (int)(i + 1u)) blk_used[fi] = 1;
      native_count_op(utab, ucap, t[0], sym_local);
      for (k = 0; k < t[2].v.seq->len; k++) native_count_op(utab, ucap, t[2].v.seq->items[k], sym_local);
      for (k = 0; k < t[4].v.seq->len; k++) native_count_op(utab, ucap, t[4].v.seq->items[k], sym_local);
    } else if (tsym == sym_ret) {
      for (k = 0; k < t[0].v.seq->len; k++) native_count_op(utab, ucap, t[0].v.seq->items[k], sym_local);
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
  emit_dfn_proto(fp, sto, nm, np, nr, 1);
  fputs(" {\n", fp);
  if (has_alloca) fputs("C99StackMark stack_mark = c99_stack_mark();\n", fp);
  for (i = 0; i < np; i++) {
    LemVal n = lem_rec_get(ps.v.seq->items[i], lem_intern_sym("name"));
    fputs("uint64_t ", fp); native_reg(fp, n); fprintf(fp, "=_p%lu;", (unsigned long)i);
    if (native_use_get(utab, ucap, n.v.sym) == 0u) {
      fputs("(void)", fp); native_reg(fp, n); fputs(";", fp);
    }
    fputs("\n", fp);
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
          rbatch[rbn++] = names.v.seq->items[k];
          if (rbn == 32u) { emit_native_reg_batch(fp, rbatch, rbn, 0, utab, ucap); rbn = 0u; }
        }
      } else {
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
      LemVal instruction = ins.v.seq->items[j];
      const char *op = lem_sym_str(instruction.v.en->var_sym);
      LemVal *a = instruction.v.en->args;
      if (!strcmp(op, "Instr.IntBin")) {
        int bop = c99_scalar_bin_op(a[1]);
        unsigned w = c99_scalar_width(a[2], pw);
        uint64_t shv = 0;
        if (bop >= 0 && bop <= 5) {
          static const char *const ops[6] = { " + ", " - ", " * ", " & ", " | ", " ^ " };
          native_reg(fp, a[0]);
          if (w == 64u) {
            fputs(" = ", fp); native_operand(fp, a[3]); fputs(ops[bop], fp); native_operand(fp, a[4]); fputs(";\n", fp);
          } else {
            fputs(" = (", fp); native_operand(fp, a[3]); fputs(ops[bop], fp); native_operand(fp, a[4]);
            fprintf(fp, ") & 0x%lxULL;\n", (unsigned long)native_mask_u64(w));
          }
        } else if ((bop == 8 || bop == 9) && native_lit_u64(a[4], &shv) && shv < (uint64_t)w) {
          native_reg(fp, a[0]);
          if (bop == 8) {
            if (w == 64u) {
              fputs(" = ", fp); native_operand(fp, a[3]); fprintf(fp, " << %luu;\n", (unsigned long)shv);
            } else {
              fputs(" = (", fp); native_operand(fp, a[3]);
              fprintf(fp, " << %luu) & 0x%lxULL;\n", (unsigned long)shv, (unsigned long)native_mask_u64(w));
            }
          } else {
            fputs(" = ", fp); native_operand(fp, a[3]); fprintf(fp, " >> %luu;\n", (unsigned long)shv);
          }
        } else {
          native_reg(fp, a[0]); fprintf(fp, " = c99_native_bin(%du, %uu, ", bop, w);
          native_operand(fp, a[3]); fputs(", ", fp); native_operand(fp, a[4]); fputs(");\n", fp);
        }
      } else if (!strcmp(op, "Instr.ICmp")) {
        native_reg(fp, a[0]);
        fputs(" = (uint64_t)", fp);
        emit_native_icmp_expr(fp, a, pw, 1);
        fputs(";\n", fp);
      } else if (!strcmp(op, "Instr.Conv")) {
        unsigned sw = c99_scalar_width(a[2], pw), dw = c99_scalar_width(a[4], pw);
        int is_sext = !strcmp(lem_sym_str(a[1].v.en->var_sym), "ConvOp.SExt");
        native_reg(fp, a[0]);
        if (is_sext && sw < dw) {
          uint64_t sbit = UINT64_C(1) << (sw - 1u);
          uint64_t smask = native_mask_u64(sw);
          fputs(" = (", fp); native_operand(fp, a[3]);
          fputs(" | ((", fp); native_operand(fp, a[3]);
          fprintf(fp, " & 0x%lxULL) ? 0x%lxULL : 0ULL))", (unsigned long)sbit, (unsigned long)(~smask));
          if (dw < 64u) fprintf(fp, " & 0x%lxULL", (unsigned long)native_mask_u64(dw));
          fputs(";\n", fp);
        } else if (dw == 64u || sw <= dw) {
          fputs(" = ", fp); native_operand(fp, a[3]); fputs(";\n", fp);
        } else {
          fputs(" = ", fp); native_operand(fp, a[3]);
          fprintf(fp, " & 0x%lxULL;\n", (unsigned long)native_mask_u64(dw));
        }
      } else if (!strcmp(op, "Instr.Select")) {
        native_reg(fp, a[0]); fputs(" = ", fp); native_operand(fp, a[2]); fputs(" ? ", fp);
        native_operand(fp, a[4]); fputs(" : ", fp); native_operand(fp, a[5]); fputs(";\n", fp);
      } else if (!strcmp(op, "Instr.Const")) {
        native_reg(fp, a[0]); fprintf(fp, " = %luULL;\n", (unsigned long)lem_big_to_u64(a[2].v.en->args[1].v.big));
      } else if (!strcmp(op, "Instr.Addr")) {
        native_reg(fp, a[0]); fputs(" = addr_sym_", fp); emit_c_ident(fp, lem_sym_str(a[1].v.sym)); fputs(";\n", fp);
      } else if (!strcmp(op, "Instr.PtrAdd")) {
        uint64_t step = lem_big_to_u64(a[3].v.big);
        native_reg(fp, a[0]);
        if (pw == 64u) {
          fputs(" = ", fp); native_operand(fp, a[1]); fputs(" + ", fp); native_operand(fp, a[2]);
          if (step != 1u) fprintf(fp, " * %luULL", (unsigned long)step);
          fputs(";\n", fp);
        } else {
          fputs(" = (", fp); native_operand(fp, a[1]); fputs(" + ", fp); native_operand(fp, a[2]);
          fprintf(fp, " * %luULL) & 0x%lxULL;\n", (unsigned long)step, (unsigned long)native_mask_u64((unsigned)pw));
        }
      } else if (!strcmp(op, "Instr.FieldPtr")) {
        LemVal field = lem_fn_struct_field_offset(lem_mk_u64(pw), a[1], a[3]);
        uint64_t offset = lem_big_to_u64(field.v.en->args[0].v.seq->items[0].v.big);
        native_reg(fp, a[0]);
        if (pw == 64u) {
          fputs(" = ", fp); native_operand(fp, a[2]);
          if (offset) fprintf(fp, " + %luULL", (unsigned long)offset);
          fputs(";\n", fp);
        } else {
          fputs(" = (", fp); native_operand(fp, a[2]);
          fprintf(fp, " + %luULL) & 0x%lxULL;\n", (unsigned long)offset, (unsigned long)native_mask_u64((unsigned)pw));
        }
      } else if (!strcmp(op, "Instr.ElemPtr")) {
        LemVal array = lem_fn_resolve_type(lem_mk_u64(pw), a[1]);
        uint64_t stride = lem_big_to_u64(lem_fn_type_stride(lem_mk_u64(pw), array.v.en->args[1]).v.big);
        native_reg(fp, a[0]);
        if (pw == 64u) {
          fputs(" = ", fp); native_operand(fp, a[2]); fputs(" + ", fp); native_operand(fp, a[3]);
          if (stride != 1u) fprintf(fp, " * %luULL", (unsigned long)stride);
          fputs(";\n", fp);
        } else {
          fputs(" = (", fp); native_operand(fp, a[2]); fputs(" + ", fp); native_operand(fp, a[3]);
          fprintf(fp, " * %luULL) & 0x%lxULL;\n", (unsigned long)stride, (unsigned long)native_mask_u64((unsigned)pw));
        }
      } else if (!strcmp(op, "Instr.Load") || !strcmp(op, "Instr.Store")) {
        int load = !strcmp(op, "Instr.Load");
        LemVal ty = a[load ? 1 : 0];
        unsigned w = c99_scalar_width(ty, pw);
        uint64_t align = lem_big_to_u64(a[3].v.big);
        if (!align) align = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(pw), ty).v.big);
        if (load) { native_reg(fp, a[0]); fputs(" = ", fp); }
        if (w == 64u || w == 32u || w == 16u || w == 8u) {
          fprintf(fp, "c99_%s%u(", load ? "ld" : "st", w);
          native_operand(fp, a[2]);
          fprintf(fp, ", %luULL", (unsigned long)align);
          if (!load) { fputs(", ", fp); native_operand(fp, a[1]); }
          fputs(");\n", fp);
        } else {
          fprintf(fp, "c99_native_%s(", load ? "load" : "store"); native_operand(fp, a[2]);
          fprintf(fp, ", %uu, %luULL", w, (unsigned long)align);
          if (!load) { fputs(", ", fp); native_operand(fp, a[1]); }
          fputs(");\n", fp);
        }
      } else if (!strcmp(op, "Instr.Alloca")) {
        uint64_t size = lem_big_to_u64(lem_fn_type_size(lem_mk_u64(pw), a[1]).v.big);
        uint64_t align = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(pw), a[1]).v.big);
        uint64_t override = lem_big_to_u64(a[2].v.big);
        if (override > align) align = override;
        native_reg(fp, a[0]);
        fprintf(fp, " = c99_stack_alloc(%luULL, %luULL);\n",
          (unsigned long)size, (unsigned long)align);
      } else if (!strcmp(op, "Instr.Memcpy") || !strcmp(op, "Instr.Memset")) {
        fputs(!strcmp(op, "Instr.Memcpy") ? "c99_native_copy(" : "c99_native_fill(", fp);
        native_operand(fp, a[0]); fputs(", ", fp);
        native_operand(fp, a[1]); fputs(", ", fp); native_operand(fp, a[2]); fputs(");\n", fp);
      } else if (!strcmp(op, "Instr.Call")) {
        const char *cnm = lem_sym_str(a[1].v.sym);
        size_t na = a[2].v.seq->len, nres = a[0].v.seq->len;
        int self = (a[1].v.sym == name.v.sym);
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
        if (nres == 1u) {
          native_reg(fp, a[0].v.seq->items[0]);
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
            native_operand(fp, a[2].v.seq->items[k]);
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
            native_reg(fp, a[0].v.seq->items[k]);
            fprintf(fp, " = _cr%lu;\n", (unsigned long)k);
          }
          fputs("}\n", fp);
        } else if (self) {
          fputs("}\n", fp);
        }
      }
    }
    if (!strcmp(tk, "Term.Jmp")) native_edge_opt(fp, blocks, btab, bcap, t[0], t[1], (int)(i + 1u));
    else if (!strcmp(tk, "Term.Br")) {
      int ti = native_find_blk(blocks, btab, bcap, t[1].v.sym);
      int fi = native_find_blk(blocks, btab, bcap, t[3].v.sym);
      int ni = (int)(i + 1u);
      LemVal *fcmp = blk_fold_cmp[i] ? ins.v.seq->items[ins.v.seq->len - 1u].v.en->args : NULL;
      if (ti == ni && t[2].v.seq->len == 0u && (fi != ni || t[4].v.seq->len > 0u)) {
        fputs("if (!", fp);
        if (fcmp) emit_native_icmp_expr(fp, fcmp, pw, 1);
        else { fputs("(", fp); native_operand(fp, t[0]); fputs(")", fp); }
        fputs(") {\n", fp);
        native_edge_opt(fp, blocks, btab, bcap, t[3], t[4], ni);
        fputs("}\n", fp);
      } else if (fi == ni && t[4].v.seq->len == 0u && (ti != ni || t[2].v.seq->len > 0u)) {
        fputs("if (", fp);
        if (fcmp) emit_native_icmp_expr(fp, fcmp, pw, 0); else native_operand(fp, t[0]);
        fputs(") {\n", fp);
        native_edge_opt(fp, blocks, btab, bcap, t[1], t[2], ni);
        fputs("}\n", fp);
      } else {
        fputs("if (", fp);
        if (fcmp) emit_native_icmp_expr(fp, fcmp, pw, 0); else native_operand(fp, t[0]);
        fputs(") {\n", fp);
        native_edge_opt(fp, blocks, btab, bcap, t[1], t[2], ni);
        fputs("} else {\n", fp);
        native_edge_opt(fp, blocks, btab, bcap, t[3], t[4], ni);
        fputs("}\n", fp);
      }
    } else if (!strcmp(tk, "Term.Ret")) {
      if (nr == 1u) {
        if (has_alloca) {
          fputs("{ uint64_t _rv = ", fp); native_operand(fp, t[0].v.seq->items[0]); fputs(";\n", fp);
          fputs("c99_stack_restore(stack_mark);\nreturn _rv; }\n", fp);
        } else {
          fputs("return ", fp); native_operand(fp, t[0].v.seq->items[0]); fputs(";\n", fp);
        }
      } else {
        for (k = 0; k < t[0].v.seq->len; k++) {
          fprintf(fp, "*_o%lu = ", (unsigned long)k); native_operand(fp, t[0].v.seq->items[k]); fputs(";\n", fp);
        }
        if (has_alloca) fputs("c99_stack_restore(stack_mark);\n", fp);
        fputs("return;\n", fp);
      }
    } else {
      int code = !strcmp(tk, "Term.Trap") ? 134 : 126;
      if (has_alloca) fputs("c99_stack_restore(stack_mark);\n", fp);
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

#endif
