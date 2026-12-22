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

static void native_operand(FILE *fp, LemVal op) {
  const char *kind = lem_sym_str(op.v.en->var_sym);
  if (!strcmp(kind, "Operand.Local")) native_reg(fp, op.v.en->args[0]);
  else if (!strcmp(kind, "Operand.Sym")) {
    fputs("addr_sym_", fp); emit_c_ident(fp, lem_sym_str(op.v.en->args[0].v.sym));
  } else fprintf(fp, "%luULL", (unsigned long)lem_big_to_u64(op.v.en->args[1].v.en->args[1].v.big));
}

static void native_edge(FILE *fp, LemVal blocks, const NativeBlkSlot *btab, size_t bcap,
                        LemVal target, LemVal args) {
  int index = native_find_blk(blocks, btab, bcap, target.v.sym);
  LemVal ps = lem_rec_get(blocks.v.seq->items[index], lem_intern_sym("params"));
  size_t i;
  if (args.v.seq->len) {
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
  fprintf(fp, "goto block_%d;\n", index);
}

static void emit_native_function(FILE *fp, LemVal fn, const NativeProgIndex *idx, uint64_t pw) {
  LemVal name = lem_rec_get(fn, lem_intern_sym("name"));
  LemVal ps = lem_rec_get(fn, lem_intern_sym("params"));
  LemVal rs = lem_rec_get(fn, lem_intern_sym("results"));
  LemVal blocks = lem_rec_get(fn, lem_intern_sym("blocks"));
  NativeBlkSlot *btab = NULL;
  size_t bcap = 0;
  size_t i, j, k;
  int has_alloca = 0;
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
    LemVal ins = lem_rec_get(blocks.v.seq->items[i], lem_intern_sym("instrs"));
    for (j = 0; j < ins.v.seq->len; j++)
      if (!strcmp(lem_sym_str(ins.v.seq->items[j].v.en->var_sym), "Instr.Alloca"))
        has_alloca = 1;
  }
  fputs("static void nfn_", fp); emit_c_ident(fp, lem_sym_str(name.v.sym));
  fputs("(const uint64_t *args, uint64_t *rets) {\n(void)args; (void)rets;\n", fp);
  if (has_alloca) fputs("C99StackMark stack_mark = c99_stack_mark();\n", fp);
  for (i = 0; i < ps.v.seq->len; i++) {
    LemVal n = lem_rec_get(ps.v.seq->items[i], lem_intern_sym("name"));
    fputs("uint64_t ", fp); native_reg(fp, n); fprintf(fp, " = args[%luu]; (void)", (unsigned long)i);
    native_reg(fp, n); fputs(";\n", fp);
  }
  for (i = 0; i < blocks.v.seq->len; i++) {
    LemVal b = blocks.v.seq->items[i], bps = lem_rec_get(b, lem_intern_sym("params"));
    LemVal ins = lem_rec_get(b, lem_intern_sym("instrs"));
    for (j = 0; j < bps.v.seq->len; j++) {
      LemVal n = lem_rec_get(bps.v.seq->items[j], lem_intern_sym("name"));
      fputs("uint64_t ", fp); native_reg(fp, n); fputs(" = 0; (void)", fp); native_reg(fp, n); fputs(";\n", fp);
    }
    for (j = 0; j < ins.v.seq->len; j++) {
      LemVal names = lem_fn_instr_def_names(ins.v.seq->items[j]);
      for (k = 0; k < names.v.seq->len; k++) {
        fputs("uint64_t ", fp); native_reg(fp, names.v.seq->items[k]); fputs(" = 0; (void)", fp);
        native_reg(fp, names.v.seq->items[k]); fputs(";\n", fp);
      }
    }
  }
  /* References keep valid unreachable blocks free of C unused-label warnings. */
  for (i = 0; i < blocks.v.seq->len; i++) fprintf(fp, "if (0) goto block_%lu;\n", (unsigned long)i);
  fputs("goto block_0;\n", fp);
  for (i = 0; i < blocks.v.seq->len; i++) {
    LemVal block = blocks.v.seq->items[i], ins = lem_rec_get(block, lem_intern_sym("instrs"));
    LemVal term = lem_rec_get(block, lem_intern_sym("term"));
    const char *tk = lem_sym_str(term.v.en->var_sym);
    LemVal *t = term.v.en->args;
    fprintf(fp, "block_%lu:;\n", (unsigned long)i);
    for (j = 0; j < ins.v.seq->len; j++) {
      LemVal instruction = ins.v.seq->items[j];
      const char *op = lem_sym_str(instruction.v.en->var_sym);
      LemVal *a = instruction.v.en->args;
      if (!strcmp(op, "Instr.IntBin") || !strcmp(op, "Instr.ICmp")) {
        int cmp = !strcmp(op, "Instr.ICmp");
        native_reg(fp, a[0]); fprintf(fp, " = c99_native_%s(%du, %uu, ", cmp ? "cmp" : "bin",
          cmp ? c99_scalar_cmp_op(a[1]) : c99_scalar_bin_op(a[1]), c99_scalar_width(a[2], pw));
        native_operand(fp, a[3]); fputs(", ", fp); native_operand(fp, a[4]); fputs(");\n", fp);
      } else if (!strcmp(op, "Instr.Conv")) {
        unsigned sw = c99_scalar_width(a[2], pw), dw = c99_scalar_width(a[4], pw);
        native_reg(fp, a[0]); fputs(" = (", fp); native_operand(fp, a[3]);
        if (!strcmp(lem_sym_str(a[1].v.en->var_sym), "ConvOp.SExt") && sw < dw) {
          fputs(" | ((", fp); native_operand(fp, a[3]);
          fprintf(fp, " & (UINT64_C(1) << %uu)) ? ~c99_scalar_mask(%uu) : 0u)", sw - 1u, sw);
        }
        fprintf(fp, ") & c99_scalar_mask(%uu);\n", dw);
      } else if (!strcmp(op, "Instr.Select")) {
        native_reg(fp, a[0]); fputs(" = ", fp); native_operand(fp, a[2]); fputs(" ? ", fp);
        native_operand(fp, a[4]); fputs(" : ", fp); native_operand(fp, a[5]); fputs(";\n", fp);
      } else if (!strcmp(op, "Instr.Const")) {
        native_reg(fp, a[0]); fprintf(fp, " = %luULL;\n", (unsigned long)lem_big_to_u64(a[2].v.en->args[1].v.big));
      } else if (!strcmp(op, "Instr.Addr")) {
        native_reg(fp, a[0]); fputs(" = addr_sym_", fp); emit_c_ident(fp, lem_sym_str(a[1].v.sym)); fputs(";\n", fp);
      } else if (!strcmp(op, "Instr.PtrAdd")) {
        native_reg(fp, a[0]); fputs(" = (", fp); native_operand(fp, a[1]); fputs(" + ", fp); native_operand(fp, a[2]);
        fprintf(fp, " * %luULL) & c99_scalar_mask(C99_PW);\n", (unsigned long)lem_big_to_u64(a[3].v.big));
      } else if (!strcmp(op, "Instr.FieldPtr")) {
        LemVal field = lem_fn_struct_field_offset(lem_mk_u64(pw), a[1], a[3]);
        uint64_t offset = lem_big_to_u64(field.v.en->args[0].v.seq->items[0].v.big);
        native_reg(fp, a[0]); fputs(" = (", fp); native_operand(fp, a[2]);
        fprintf(fp, " + %luULL) & c99_scalar_mask(C99_PW);\n", (unsigned long)offset);
      } else if (!strcmp(op, "Instr.ElemPtr")) {
        LemVal array = lem_fn_resolve_type(lem_mk_u64(pw), a[1]);
        uint64_t stride = lem_big_to_u64(lem_fn_type_stride(lem_mk_u64(pw), array.v.en->args[1]).v.big);
        native_reg(fp, a[0]); fputs(" = (", fp); native_operand(fp, a[2]); fputs(" + ", fp);
        native_operand(fp, a[3]);
        fprintf(fp, " * %luULL) & c99_scalar_mask(C99_PW);\n", (unsigned long)stride);
      } else if (!strcmp(op, "Instr.Load") || !strcmp(op, "Instr.Store")) {
        int load = !strcmp(op, "Instr.Load");
        LemVal ty = a[load ? 1 : 0];
        uint64_t align = lem_big_to_u64(a[3].v.big);
        if (!align) align = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(pw), ty).v.big);
        if (load) { native_reg(fp, a[0]); fputs(" = ", fp); }
        fprintf(fp, "c99_native_%s(", load ? "load" : "store"); native_operand(fp, a[2]);
        fprintf(fp, ", %uu, %luULL", c99_scalar_width(ty, pw), (unsigned long)align);
        if (!load) { fputs(", ", fp); native_operand(fp, a[1]); }
        fputs(");\n", fp);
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
        const NativeDeclSlot *callee = native_index_find(idx, a[1].v.sym);
        LemVal cps = lem_rec_get(callee->decl, lem_intern_sym("params"));
        int direct = (int)callee->native_ok;
        size_t na = a[2].v.seq->len, nr = a[0].v.seq->len;
        fprintf(fp, "{ %s ca[%luu] = {0}, cr[%luu] = {0}; (void)ca; (void)cr;\n", direct ? "uint64_t" : "LemVal",
          (unsigned long)(na ? na : 1u), (unsigned long)(nr ? nr : 1u));
        if (!direct) fputs("LemArenaMark mark = lem_arena_mark();\n", fp);
        for (k = 0; k < na; k++) {
          fprintf(fp, "ca[%luu] = ", (unsigned long)k);
          if (!direct) fprintf(fp, "c99_bits(%uu, ", c99_scalar_width(lem_rec_get(cps.v.seq->items[k], lem_intern_sym("ty")), pw));
          native_operand(fp, a[2].v.seq->items[k]); fputs(direct ? ";\n" : ");\n", fp);
        }
        /* Core permits nontermination. Keep an explicit self-call from being
           rejected by a host's infinite-recursion warning under -Werror. The
           volatile local preserves the exact callee without a compiler pragma. */
        if (a[1].v.sym == name.v.sym) {
          fputs("void (*volatile recurse)(const uint64_t *, uint64_t *) = nfn_", fp);
          emit_c_ident(fp, lem_sym_str(name.v.sym));
          fputs(";\nrecurse(ca, cr);\n", fp);
        } else {
          fputs(direct ? "nfn_" : "cfn_", fp); emit_c_ident(fp, lem_sym_str(a[1].v.sym)); fputs("(ca, cr);\n", fp);
        }
        for (k = 0; k < nr; k++) {
          native_reg(fp, a[0].v.seq->items[k]);
          fprintf(fp, direct ? " = cr[%luu];\n" : " = c99_scalar_value(cr[%luu]);\n", (unsigned long)k);
        }
        if (!direct) fputs("lem_arena_reset(mark);\n", fp);
        fputs("}\n", fp);
      }
    }
    if (!strcmp(tk, "Term.Jmp")) native_edge(fp, blocks, btab, bcap, t[0], t[1]);
    else if (!strcmp(tk, "Term.Br")) {
      fputs("if (", fp); native_operand(fp, t[0]); fputs(") {\n", fp); native_edge(fp, blocks, btab, bcap, t[1], t[2]);
      fputs("} else {\n", fp); native_edge(fp, blocks, btab, bcap, t[3], t[4]); fputs("}\n", fp);
    } else if (!strcmp(tk, "Term.Ret")) {
      for (k = 0; k < t[0].v.seq->len; k++) {
        fprintf(fp, "rets[%luu] = ", (unsigned long)k); native_operand(fp, t[0].v.seq->items[k]); fputs(";\n", fp);
      }
      if (has_alloca) fputs("c99_stack_restore(stack_mark);\n", fp);
      fputs("return;\n", fp);
    } else {
      if (has_alloca) fputs("c99_stack_restore(stack_mark);\n", fp);
      fprintf(fp, "fprintf(stderr, \"STATUS: %s\\n\"); exit(%d);\n",
        !strcmp(tk, "Term.Trap") ? "Trapped" : "Stuck(unreachable)", !strcmp(tk, "Term.Trap") ? 134 : 126);
    }
  }
  free(btab);
  fputs("}\nstatic void cfn_", fp); emit_c_ident(fp, lem_sym_str(name.v.sym));
  fprintf(fp, "(const LemVal *args, LemVal *rets) {\nuint64_t a[%luu] = {0}, r[%luu] = {0}; (void)args; (void)rets;\n",
    (unsigned long)(ps.v.seq->len ? ps.v.seq->len : 1u), (unsigned long)(rs.v.seq->len ? rs.v.seq->len : 1u));
  for (i = 0; i < ps.v.seq->len; i++) fprintf(fp, "a[%luu] = c99_scalar_value(args[%luu]);\n", (unsigned long)i, (unsigned long)i);
  fputs("nfn_", fp); emit_c_ident(fp, lem_sym_str(name.v.sym)); fputs("(a, r);\n", fp);
  for (i = 0; i < rs.v.seq->len; i++) fprintf(fp, "rets[%luu] = c99_bits(%uu, r[%luu]);\n", (unsigned long)i,
    c99_scalar_width(rs.v.seq->items[i], pw), (unsigned long)i);
  fputs("}\n", fp);
}

#endif
