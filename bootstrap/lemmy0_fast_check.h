/* Fast O(N log N) + O(B * E / 64) CoreProgram well-formedness checker.
   Refines lemmyi/layout.demand:check_program by delegating every type,
   alignment, layout, C-ABI, instruction, terminator, and arch-op rule to the
   compiled lemmyi_gen spec functions, while replacing the quadratic
   all_distinct recursion and cubic dominator fixpoint with hash tables,
   BFS reachability, bitset dominators, and per-function arena resets. */
#ifndef LEMMY0_FAST_CHECK_H
#define LEMMY0_FAST_CHECK_H

typedef struct {
  uint32_t sym;
  int32_t blk;
  int32_t pos;
  uint8_t used;
} FcSymSlot;

typedef struct {
  FcSymSlot *slots;
  size_t mask;
  size_t count;
} FcSymTable;

static int fc_symtab_init(FcSymTable *t, size_t expected) {
  size_t cap = 16u;
  while (cap < expected * 2u + 8u) {
    if (cap > SIZE_MAX / 2u / sizeof(FcSymSlot)) return 0;
    cap *= 2u;
  }
  t->slots = (FcSymSlot *)calloc(cap, sizeof(FcSymSlot));
  if (!t->slots) return 0;
  t->mask = cap - 1u;
  t->count = 0u;
  return 1;
}

static void fc_symtab_free(FcSymTable *t) {
  free(t->slots);
  t->slots = NULL;
  t->mask = 0u;
  t->count = 0u;
}

static size_t fc_sym_hash(uint32_t s) {
  uint64_t x = (uint64_t)s * UINT64_C(0x9E3779B97F4A7C15);
  return (size_t)(x ^ (x >> 32));
}

static int fc_symtab_grow(FcSymTable *t) {
  size_t old_cap = t->mask + 1u;
  size_t new_cap, new_mask, i;
  FcSymSlot *ns;
  if (old_cap > SIZE_MAX / 2u / sizeof(FcSymSlot)) return 0;
  new_cap = old_cap * 2u;
  ns = (FcSymSlot *)calloc(new_cap, sizeof(FcSymSlot));
  if (!ns) return 0;
  new_mask = new_cap - 1u;
  for (i = 0; i < old_cap; i++) {
    if (t->slots[i].used) {
      size_t idx = fc_sym_hash(t->slots[i].sym) & new_mask;
      while (ns[idx].used) idx = (idx + 1u) & new_mask;
      ns[idx] = t->slots[i];
    }
  }
  free(t->slots);
  t->slots = ns;
  t->mask = new_mask;
  return 1;
}

/* Returns 1 if inserted fresh, 0 if duplicate already exists or OOM. */
static int fc_symtab_insert(FcSymTable *t, uint32_t sym, int32_t blk, int32_t pos) {
  size_t idx;
  if ((t->count + 1u) * 2u > t->mask + 1u) {
    if (!fc_symtab_grow(t)) return 0;
  }
  idx = fc_sym_hash(sym) & t->mask;
  for (;;) {
    if (!t->slots[idx].used) {
      t->slots[idx].sym = sym;
      t->slots[idx].blk = blk;
      t->slots[idx].pos = pos;
      t->slots[idx].used = 1u;
      t->count++;
      return 1;
    }
    if (t->slots[idx].sym == sym) return 0;
    idx = (idx + 1u) & t->mask;
  }
}

static const FcSymSlot *fc_symtab_find(const FcSymTable *t, uint32_t sym) {
  size_t idx = fc_sym_hash(sym) & t->mask;
  for (;;) {
    if (!t->slots[idx].used) return NULL;
    if (t->slots[idx].sym == sym) return &t->slots[idx];
    idx = (idx + 1u) & t->mask;
  }
}

typedef struct {
  size_t *items;
  size_t len;
  size_t cap;
} FcIdxVec;

static int fc_vec_push(FcIdxVec *v, size_t val) {
  if (v->len == v->cap) {
    size_t ncap = v->cap ? v->cap * 2u : 4u;
    size_t *ni = (size_t *)realloc(v->items, ncap * sizeof(size_t));
    if (!ni) return 0;
    v->items = ni;
    v->cap = ncap;
  }
  v->items[v->len++] = val;
  return 1;
}

static int fc_check_operand_avail(const FcSymTable *locals,
                                  const uint8_t *reach,
                                  const uint64_t *doms,
                                  size_t words,
                                  size_t bi,
                                  int32_t pc,
                                  LemVal op,
                                  uint32_t sym_op_local) {
  if (op.tag != LEM_ENUM || !op.v.en || op.v.en->var_sym != sym_op_local) {
    return 1;
  }
  {
    uint32_t nm = op.v.en->args[0].v.sym;
    const FcSymSlot *def = fc_symtab_find(locals, nm);
    if (!def) return 0;
    if (def->blk == -1) return 1;
    if (def->blk == (int32_t)bi) return def->pos < pc;
    if (!reach[bi]) return 0;
    if (!reach[(size_t)def->blk]) return 0;
    {
      size_t db = (size_t)def->blk;
      return (doms[bi * words + (db >> 6)] & ((uint64_t)1u << (db & 63u))) != 0u;
    }
  }
}

static int fc_check_fn_dominance_and_ssa(LemVal f) {
  uint32_t sym_blocks = lem_intern_sym("blocks");
  uint32_t sym_params = lem_intern_sym("params");
  uint32_t sym_label = lem_intern_sym("label");
  uint32_t sym_name = lem_intern_sym("name");
  uint32_t sym_instrs = lem_intern_sym("instrs");
  uint32_t sym_term = lem_intern_sym("term");
  uint32_t sym_op_local = lem_intern_sym("Operand.Local");
  LemVal blocks = lem_rec_get(f, sym_blocks);
  LemVal fparams = lem_rec_get(f, sym_params);
  size_t nb = blocks.v.seq->len;
  size_t bi, i, total_locals = fparams.v.seq->len;
  FcSymTable lbl_tab, local_tab;
  FcIdxVec *succs = NULL, *preds = NULL;
  uint8_t *reach = NULL;
  size_t *queue = NULL;
  uint64_t *doms = NULL, *reach_bits = NULL, *tmp_dom = NULL;
  size_t words = 0;
  int ok = 0;

  if (nb == 0u) return 0;
  if (lem_rec_get(blocks.v.seq->items[0], sym_params).v.seq->len != 0u) return 0;

  for (bi = 0; bi < nb; bi++) {
    LemVal b = blocks.v.seq->items[bi];
    total_locals += lem_rec_get(b, sym_params).v.seq->len;
    total_locals += lem_rec_get(b, sym_instrs).v.seq->len * 2u;
  }

  memset(&lbl_tab, 0, sizeof(lbl_tab));
  memset(&local_tab, 0, sizeof(local_tab));
  if (!fc_symtab_init(&lbl_tab, nb)) goto cleanup;
  if (!fc_symtab_init(&local_tab, total_locals)) goto cleanup;

  for (bi = 0; bi < nb; bi++) {
    uint32_t lsym = lem_rec_get(blocks.v.seq->items[bi], sym_label).v.sym;
    if (!fc_symtab_insert(&lbl_tab, lsym, (int32_t)bi, 0)) goto cleanup;
  }

  for (i = 0; i < fparams.v.seq->len; i++) {
    uint32_t nsym = lem_rec_get(fparams.v.seq->items[i], sym_name).v.sym;
    if (!fc_symtab_insert(&local_tab, nsym, -1, -1)) goto cleanup;
  }

  for (bi = 0; bi < nb; bi++) {
    LemVal b = blocks.v.seq->items[bi];
    LemVal bparams = lem_rec_get(b, sym_params);
    LemVal instrs = lem_rec_get(b, sym_instrs);
    for (i = 0; i < bparams.v.seq->len; i++) {
      uint32_t nsym = lem_rec_get(bparams.v.seq->items[i], sym_name).v.sym;
      if (!fc_symtab_insert(&local_tab, nsym, (int32_t)bi, -1)) goto cleanup;
    }
    for (i = 0; i < instrs.v.seq->len; i++) {
      LemVal defs = lem_fn_instr_def_names(instrs.v.seq->items[i]);
      size_t k;
      for (k = 0; k < defs.v.seq->len; k++) {
        uint32_t dsym = defs.v.seq->items[k].v.sym;
        if (!fc_symtab_insert(&local_tab, dsym, (int32_t)bi, (int32_t)i)) goto cleanup;
      }
    }
  }

  succs = (FcIdxVec *)calloc(nb, sizeof(FcIdxVec));
  preds = (FcIdxVec *)calloc(nb, sizeof(FcIdxVec));
  reach = (uint8_t *)calloc(nb, sizeof(uint8_t));
  queue = (size_t *)malloc(nb * sizeof(size_t));
  if (!succs || !preds || !reach || !queue) goto cleanup;

  for (bi = 0; bi < nb; bi++) {
    LemVal b = blocks.v.seq->items[bi];
    LemVal sl = lem_fn_term_succs(lem_rec_get(b, sym_term));
    for (i = 0; i < sl.v.seq->len; i++) {
      const FcSymSlot *dst = fc_symtab_find(&lbl_tab, sl.v.seq->items[i].v.sym);
      size_t target;
      if (!dst) goto cleanup;
      target = (size_t)dst->blk;
      if (!fc_vec_push(&succs[bi], target)) goto cleanup;
      if (!fc_vec_push(&preds[target], bi)) goto cleanup;
    }
  }

  /* BFS reachability from entry block 0 */
  {
    size_t qh = 0, qt = 0;
    reach[0] = 1u;
    queue[qt++] = 0u;
    while (qh < qt) {
      size_t cur = queue[qh++];
      for (i = 0; i < succs[cur].len; i++) {
        size_t nxt = succs[cur].items[i];
        if (!reach[nxt]) {
          reach[nxt] = 1u;
          queue[qt++] = nxt;
        }
      }
    }
  }

  /* Bitset dominator fixpoint (equivalent to compute_doms in layout.demand) */
  words = (nb + 63u) / 64u;
  doms = (uint64_t *)calloc(nb * words, sizeof(uint64_t));
  reach_bits = (uint64_t *)calloc(words, sizeof(uint64_t));
  tmp_dom = (uint64_t *)malloc(words * sizeof(uint64_t));
  if (!doms || !reach_bits || !tmp_dom) goto cleanup;

  for (bi = 0; bi < nb; bi++) {
    if (reach[bi]) reach_bits[bi >> 6] |= ((uint64_t)1u << (bi & 63u));
  }
  doms[0] = 1u;
  for (bi = 1u; bi < nb; bi++) {
    if (reach[bi]) {
      memcpy(doms + bi * words, reach_bits, words * sizeof(uint64_t));
    } else {
      doms[bi * words + (bi >> 6)] = ((uint64_t)1u << (bi & 63u));
    }
  }

  for (;;) {
    int changed = 0;
    for (bi = 1u; bi < nb; bi++) {
      int has_pred = 0;
      size_t w;
      if (!reach[bi]) continue;
      for (i = 0; i < preds[bi].len; i++) {
        size_t p = preds[bi].items[i];
        if (!reach[p]) continue;
        if (!has_pred) {
          memcpy(tmp_dom, doms + p * words, words * sizeof(uint64_t));
          has_pred = 1;
        } else {
          for (w = 0; w < words; w++) {
            tmp_dom[w] &= doms[p * words + w];
          }
        }
      }
      if (!has_pred) memset(tmp_dom, 0, words * sizeof(uint64_t));
      tmp_dom[bi >> 6] |= ((uint64_t)1u << (bi & 63u));
      for (w = 0; w < words; w++) {
        if (doms[bi * words + w] != tmp_dom[w]) {
          doms[bi * words + w] = tmp_dom[w];
          changed = 1;
        }
      }
    }
    if (!changed) break;
  }

  /* Verify every SSA local use in every block (reachable and unreachable) */
  for (bi = 0; bi < nb; bi++) {
    LemVal b = blocks.v.seq->items[bi];
    LemVal instrs = lem_rec_get(b, sym_instrs);
    LemVal tuses = lem_fn_term_uses(lem_rec_get(b, sym_term));
    for (i = 0; i < instrs.v.seq->len; i++) {
      LemVal iuses = lem_fn_instr_uses(instrs.v.seq->items[i]);
      size_t k;
      for (k = 0; k < iuses.v.seq->len; k++) {
        if (!fc_check_operand_avail(&local_tab, reach, doms, words, bi, (int32_t)i,
                                    iuses.v.seq->items[k], sym_op_local)) {
          goto cleanup;
        }
      }
    }
    for (i = 0; i < tuses.v.seq->len; i++) {
      if (!fc_check_operand_avail(&local_tab, reach, doms, words, bi,
                                  (int32_t)instrs.v.seq->len,
                                  tuses.v.seq->items[i], sym_op_local)) {
        goto cleanup;
      }
    }
  }

  ok = 1;

cleanup:
  free(tmp_dom);
  free(reach_bits);
  free(doms);
  free(queue);
  free(reach);
  if (succs) {
    for (bi = 0; bi < nb; bi++) free(succs[bi].items);
    free(succs);
  }
  if (preds) {
    for (bi = 0; bi < nb; bi++) free(preds[bi].items);
    free(preds);
  }
  fc_symtab_free(&local_tab);
  fc_symtab_free(&lbl_tab);
  return ok;
}

static LemVal lem_fast_check_program(LemVal tcfg, LemVal prog) {
  uint32_t sym_ptr_width = lem_intern_sym("ptr_width");
  uint32_t sym_globals = lem_intern_sym("globals");
  uint32_t sym_fns = lem_intern_sym("fns");
  uint32_t sym_externs = lem_intern_sym("externs");
  uint32_t sym_arch_defs = lem_intern_sym("arch_defs");
  uint32_t sym_name = lem_intern_sym("name");
  uint32_t sym_export_info = lem_intern_sym("export_info");
  uint32_t sym_export_sym = lem_intern_sym("export_sym");
  uint32_t sym_is_c = lem_intern_sym("is_c");
  uint32_t sym_is_def = lem_intern_sym("is_def");
  uint32_t sym_params = lem_intern_sym("params");
  uint32_t sym_results = lem_intern_sym("results");
  uint32_t sym_ty = lem_intern_sym("ty");
  uint32_t sym_align_opt = lem_intern_sym("align_opt");
  uint32_t sym_init_val = lem_intern_sym("init_val");
  uint32_t sym_sym_refs = lem_intern_sym("sym_refs");
  uint32_t sym_blocks = lem_intern_sym("blocks");
  uint32_t sym_label = lem_intern_sym("label");
  uint32_t sym_instrs = lem_intern_sym("instrs");
  uint32_t sym_term = lem_intern_sym("term");
  uint32_t sym_arch_target = lem_intern_sym("arch_target");
  uint32_t sym_feature = lem_intern_sym("feature");
  uint32_t sym_op_name = lem_intern_sym("op_name");
  uint32_t sym_param_tys = lem_intern_sym("param_tys");
  uint32_t sym_res_ty = lem_intern_sym("res_ty");
  uint32_t sym_body = lem_intern_sym("body");
  uint32_t sym_some = lem_intern_sym("some");
  uint32_t sym_core_ptr = lem_intern_sym("CoreType.Ptr");
  uint32_t sym_core_fnptr = lem_intern_sym("CoreType.FnPtr");
  uint32_t sym_fnsig = lem_intern_sym("FnSig");
  uint32_t sym_callind = lem_intern_sym("Instr.CallInd");
  uint32_t sym_archop = lem_intern_sym("Instr.ArchOp");

  LemVal lv_w = lem_rec_get(tcfg, sym_ptr_width);
  LemVal globals = lem_rec_get(prog, sym_globals);
  LemVal fns = lem_rec_get(prog, sym_fns);
  LemVal externs = lem_rec_get(prog, sym_externs);
  LemVal arch_defs = lem_rec_get(prog, sym_arch_defs);
  size_t ng = globals.v.seq->len;
  size_t nf = fns.v.seq->len;
  size_t ne = externs.v.seq->len;
  size_t na = arch_defs.v.seq->len;
  size_t i, j, main_cnt = 0u;
  FcSymTable sym_tab;
  LemVal export_set = lem_set_empty();
  LemVal arch_set = lem_set_empty();
  LemVal sym_tys = lem_map_empty();
  LemVal sym_sigs = lem_map_empty();
  LemVal ptr_ty = lem_mk_enum(sym_core_ptr, 0u, NULL);
  LemVal zero_val = lem_mk_u64(0u);
  uint32_t fnsig_fnames[4];

  fnsig_fnames[0] = sym_is_c;
  fnsig_fnames[1] = sym_is_def;
  fnsig_fnames[2] = sym_params;
  fnsig_fnames[3] = sym_results;

  /* 1. Symbol distinctness, export symbol distinctness, unique non-C "main" */
  if (!fc_symtab_init(&sym_tab, ng + nf + ne)) return lem_mk_bool(0);
  for (i = 0; i < ng; i++) {
    uint32_t nm = lem_rec_get(globals.v.seq->items[i], sym_name).v.sym;
    if (!fc_symtab_insert(&sym_tab, nm, 0, 0)) { fc_symtab_free(&sym_tab); return lem_mk_bool(0); }
  }
  for (i = 0; i < nf; i++) {
    LemVal f = fns.v.seq->items[i];
    LemVal ei = lem_rec_get(f, sym_export_info);
    uint32_t nm = lem_rec_get(f, sym_name).v.sym;
    if (!fc_symtab_insert(&sym_tab, nm, 0, 0)) { fc_symtab_free(&sym_tab); return lem_mk_bool(0); }
    if (ei.tag == LEM_ENUM && ei.v.en && ei.v.en->var_sym == sym_some) {
      LemVal es = ei.v.en->args[0];
      LemVal esym = lem_rec_get(es, sym_export_sym);
      int is_c = lem_rec_get(es, sym_is_c).v.b;
      if (lem_in_bool(esym, export_set)) { fc_symtab_free(&sym_tab); return lem_mk_bool(0); }
      export_set = lem_set_insert(export_set, esym);
      if (!is_c && esym.v.str.len == 4u && memcmp(esym.v.str.data, "main", 4u) == 0) {
        main_cnt++;
      }
    }
  }
  for (i = 0; i < ne; i++) {
    uint32_t nm = lem_rec_get(externs.v.seq->items[i], sym_name).v.sym;
    if (!fc_symtab_insert(&sym_tab, nm, 0, 0)) { fc_symtab_free(&sym_tab); return lem_mk_bool(0); }
  }
  fc_symtab_free(&sym_tab);
  if (main_cnt != 1u) return lem_mk_bool(0);

  /* 2. arch_defs_ok */
  for (i = 0; i < na; i++) {
    LemVal ad = arch_defs.v.seq->items[i];
    LemVal key_items[3];
    LemVal key, ptys, rty, bty_opt;
    key_items[0] = lem_rec_get(ad, sym_arch_target);
    key_items[1] = lem_rec_get(ad, sym_feature);
    key_items[2] = lem_rec_get(ad, sym_op_name);
    key = lem_mk_tuple(3u, key_items);
    if (lem_in_bool(key, arch_set)) return lem_mk_bool(0);
    arch_set = lem_set_insert(arch_set, key);
    ptys = lem_rec_get(ad, sym_param_tys);
    for (j = 0; j < ptys.v.seq->len; j++) {
      if (!lem_fn_check_type_target(tcfg, ptys.v.seq->items[j]).v.b) return lem_mk_bool(0);
    }
    rty = lem_rec_get(ad, sym_res_ty);
    if (!lem_fn_check_type_target(tcfg, rty).v.b) return lem_mk_bool(0);
    bty_opt = lem_fn_arch_expr_type(lv_w, ptys, lem_rec_get(ad, sym_body));
    if (bty_opt.tag != LEM_ENUM || !bty_opt.v.en || bty_opt.v.en->var_sym != sym_some) {
      return lem_mk_bool(0);
    }
    if (!lem_fn_type_eq(lv_w, bty_opt.v.en->args[0], rty).v.b) return lem_mk_bool(0);
  }

  /* 3. Build sym_tys and sym_sigs */
  for (i = 0; i < ng; i++) {
    sym_tys = lem_map_insert(sym_tys, lem_rec_get(globals.v.seq->items[i], sym_name), ptr_ty);
  }
  for (i = 0; i < nf; i++) {
    LemVal f = fns.v.seq->items[i];
    LemVal fnm = lem_rec_get(f, sym_name);
    LemVal ei = lem_rec_get(f, sym_export_info);
    int is_c = (ei.tag == LEM_ENUM && ei.v.en && ei.v.en->var_sym == sym_some)
                   ? lem_rec_get(ei.v.en->args[0], sym_is_c).v.b : 0;
    LemVal fparams = lem_rec_get(f, sym_params);
    LemVal results = lem_rec_get(f, sym_results);
    LemVal ptys = lem_mk_list(fparams.v.seq->len, NULL);
    LemVal fnptr_args[3], sig_vals[4];
    for (j = 0; j < fparams.v.seq->len; j++) {
      ptys.v.seq->items[j] = lem_rec_get(fparams.v.seq->items[j], sym_ty);
    }
    fnptr_args[0] = lem_mk_bool(is_c);
    fnptr_args[1] = ptys;
    fnptr_args[2] = results;
    sym_tys = lem_map_insert(sym_tys, fnm, lem_mk_enum(sym_core_fnptr, 3u, fnptr_args));
    sig_vals[0] = lem_mk_bool(is_c);
    sig_vals[1] = lem_mk_bool(1);
    sig_vals[2] = ptys;
    sig_vals[3] = results;
    sym_sigs = lem_map_insert(sym_sigs, fnm, lem_mk_rec(sym_fnsig, 4u, fnsig_fnames, sig_vals));
  }
  for (i = 0; i < ne; i++) {
    LemVal e = externs.v.seq->items[i];
    LemVal enm = lem_rec_get(e, sym_name);
    LemVal is_c_v = lem_rec_get(e, sym_is_c);
    LemVal eparams = lem_rec_get(e, sym_params);
    LemVal results = lem_rec_get(e, sym_results);
    LemVal ptys = lem_mk_list(eparams.v.seq->len, NULL);
    LemVal fnptr_args[3], sig_vals[4];
    for (j = 0; j < eparams.v.seq->len; j++) {
      ptys.v.seq->items[j] = lem_rec_get(eparams.v.seq->items[j], sym_ty);
    }
    fnptr_args[0] = is_c_v;
    fnptr_args[1] = ptys;
    fnptr_args[2] = results;
    sym_tys = lem_map_insert(sym_tys, enm, lem_mk_enum(sym_core_fnptr, 3u, fnptr_args));
    sig_vals[0] = is_c_v;
    sig_vals[1] = lem_mk_bool(0);
    sig_vals[2] = ptys;
    sig_vals[3] = results;
    sym_sigs = lem_map_insert(sym_sigs, enm, lem_mk_rec(sym_fnsig, 4u, fnsig_fnames, sig_vals));
  }

  /* 4. globals_ok */
  for (i = 0; i < ng; i++) {
    LemArenaMark gm = lem_arena_mark();
    LemVal g = globals.v.seq->items[i];
    LemVal gty = lem_rec_get(g, sym_ty);
    LemVal srefs = lem_rec_get(g, sym_sym_refs);
    LemVal off_set = lem_set_empty();
    if (!lem_fn_check_type_target(tcfg, gty).v.b ||
        !lem_fn_check_align_attr(lem_fn_type_align(lv_w, gty), lem_rec_get(g, sym_align_opt)).v.b ||
        !lem_fn_valid_val(lv_w, gty, lem_rec_get(g, sym_init_val)).v.b) {
      lem_arena_reset(gm);
      return lem_mk_bool(0);
    }
    for (j = 0; j < srefs.v.seq->len; j++) {
      LemVal sr = srefs.v.seq->items[j];
      LemVal off = lem_tuple_proj(sr, 1u);
      LemVal rsym = lem_tuple_proj(sr, 2u);
      if (lem_in_bool(off, off_set)) { lem_arena_reset(gm); return lem_mk_bool(0); }
      off_set = lem_set_insert(off_set, off);
      if (!lem_fn_valid_sym_ref_at_offset(lv_w, sym_tys, gty, zero_val, off, rsym).v.b) {
        lem_arena_reset(gm);
        return lem_mk_bool(0);
      }
    }
    lem_arena_reset(gm);
  }

  /* 5. externs_ok */
  for (i = 0; i < ne; i++) {
    LemArenaMark em = lem_arena_mark();
    LemVal e = externs.v.seq->items[i];
    LemVal eparams = lem_rec_get(e, sym_params);
    LemVal results = lem_rec_get(e, sym_results);
    int is_c = lem_rec_get(e, sym_is_c).v.b;
    LemVal ptys = lem_mk_list(eparams.v.seq->len, NULL);
    for (j = 0; j < eparams.v.seq->len; j++) {
      LemVal t = lem_rec_get(eparams.v.seq->items[j], sym_ty);
      ptys.v.seq->items[j] = t;
      if (!lem_fn_check_type_target(tcfg, t).v.b) { lem_arena_reset(em); return lem_mk_bool(0); }
    }
    for (j = 0; j < results.v.seq->len; j++) {
      if (!lem_fn_check_type_target(tcfg, results.v.seq->items[j]).v.b) {
        lem_arena_reset(em);
        return lem_mk_bool(0);
      }
    }
    if (is_c && !lem_fn_check_c_abi_sig(tcfg, ptys, results).v.b) {
      lem_arena_reset(em);
      return lem_mk_bool(0);
    }
    if (!lem_fn_check_builtin_extern_sig(lv_w, e).v.b) {
      lem_arena_reset(em);
      return lem_mk_bool(0);
    }
    lem_arena_reset(em);
  }

  /* 6. fns_ok (per-function arena checkpoint keeps peak RAM O(1) across functions) */
  for (i = 0; i < nf; i++) {
    LemArenaMark fm = lem_arena_mark();
    LemVal f = fns.v.seq->items[i];
    LemVal fparams = lem_rec_get(f, sym_params);
    LemVal results = lem_rec_get(f, sym_results);
    LemVal ei = lem_rec_get(f, sym_export_info);
    int is_c = (ei.tag == LEM_ENUM && ei.v.en && ei.v.en->var_sym == sym_some)
                   ? lem_rec_get(ei.v.en->args[0], sym_is_c).v.b : 0;
    LemVal ptys = lem_mk_list(fparams.v.seq->len, NULL);
    LemVal blocks = lem_rec_get(f, sym_blocks);
    LemVal local_tys = lem_map_empty();
    LemVal blk_param_tys = lem_map_empty();
    size_t bi, k;

    for (j = 0; j < fparams.v.seq->len; j++) {
      LemVal p = fparams.v.seq->items[j];
      LemVal t = lem_rec_get(p, sym_ty);
      ptys.v.seq->items[j] = t;
      if (!lem_fn_check_type_target(tcfg, t).v.b) { lem_arena_reset(fm); return lem_mk_bool(0); }
      local_tys = lem_map_insert(local_tys, lem_rec_get(p, sym_name), t);
    }
    for (j = 0; j < results.v.seq->len; j++) {
      if (!lem_fn_check_type_target(tcfg, results.v.seq->items[j]).v.b) {
        lem_arena_reset(fm);
        return lem_mk_bool(0);
      }
    }
    if (is_c && !lem_fn_check_c_abi_sig(tcfg, ptys, results).v.b) {
      lem_arena_reset(fm);
      return lem_mk_bool(0);
    }
    if (!lem_fn_check_main_export_sig(lv_w, f).v.b) {
      lem_arena_reset(fm);
      return lem_mk_bool(0);
    }
    if (!fc_check_fn_dominance_and_ssa(f)) {
      lem_arena_reset(fm);
      return lem_mk_bool(0);
    }

    /* Build local_tys and blk_param_tys */
    for (bi = 0; bi < blocks.v.seq->len; bi++) {
      LemVal b = blocks.v.seq->items[bi];
      LemVal bparams = lem_rec_get(b, sym_params);
      LemVal bptys = lem_mk_list(bparams.v.seq->len, NULL);
      for (j = 0; j < bparams.v.seq->len; j++) {
        LemVal p = bparams.v.seq->items[j];
        LemVal t = lem_rec_get(p, sym_ty);
        bptys.v.seq->items[j] = t;
        local_tys = lem_map_insert(local_tys, lem_rec_get(p, sym_name), t);
      }
      blk_param_tys = lem_map_insert(blk_param_tys, lem_rec_get(b, sym_label), bptys);
    }
    for (bi = 0; bi < blocks.v.seq->len; bi++) {
      LemVal instrs = lem_rec_get(blocks.v.seq->items[bi], sym_instrs);
      for (j = 0; j < instrs.v.seq->len; j++) {
        LemVal dopt = lem_fn_instr_defs_typed(lv_w, sym_tys, sym_sigs, instrs.v.seq->items[j]);
        if (dopt.tag != LEM_ENUM || !dopt.v.en || dopt.v.en->var_sym != sym_some) {
          lem_arena_reset(fm);
          return lem_mk_bool(0);
        }
        {
          LemVal ds = dopt.v.en->args[0];
          for (k = 0; k < ds.v.seq->len; k++) {
            LemVal pr = ds.v.seq->items[k];
            local_tys = lem_map_insert(local_tys, lem_tuple_proj(pr, 1u), lem_tuple_proj(pr, 2u));
          }
        }
      }
    }

    /* Check block param targets, instruction types, and terminator types */
    for (bi = 0; bi < blocks.v.seq->len; bi++) {
      LemVal b = blocks.v.seq->items[bi];
      LemVal bparams = lem_rec_get(b, sym_params);
      LemVal instrs = lem_rec_get(b, sym_instrs);
      for (j = 0; j < bparams.v.seq->len; j++) {
        if (!lem_fn_check_type_target(tcfg, lem_rec_get(bparams.v.seq->items[j], sym_ty)).v.b) {
          lem_arena_reset(fm);
          return lem_mk_bool(0);
        }
      }
      for (j = 0; j < instrs.v.seq->len; j++) {
        LemVal ins = instrs.v.seq->items[j];
        if (!lem_fn_check_instr_typed(lv_w, sym_tys, sym_sigs, local_tys, ins).v.b) {
          lem_arena_reset(fm);
          return lem_mk_bool(0);
        }
        if (ins.tag == LEM_ENUM && ins.v.en) {
          if (ins.v.en->var_sym == sym_callind) {
            if (ins.v.en->args[1].v.b &&
                !lem_fn_check_c_abi_sig(tcfg, ins.v.en->args[2], ins.v.en->args[3]).v.b) {
              lem_arena_reset(fm);
              return lem_mk_bool(0);
            }
          } else if (ins.v.en->var_sym == sym_archop) {
            LemVal adot = lem_fn_find_arch_op_def(arch_defs,
                                                  ins.v.en->args[1],
                                                  ins.v.en->args[2],
                                                  ins.v.en->args[3]);
            if (adot.tag != LEM_ENUM || !adot.v.en || adot.v.en->var_sym != sym_some) {
              lem_arena_reset(fm);
              return lem_mk_bool(0);
            }
            {
              LemVal ad = adot.v.en->args[0];
              if (!lem_fn_types_eq(lv_w, lem_rec_get(ad, sym_param_tys), ins.v.en->args[4]).v.b ||
                  !lem_fn_type_eq(lv_w, lem_rec_get(ad, sym_res_ty), ins.v.en->args[5]).v.b) {
                lem_arena_reset(fm);
                return lem_mk_bool(0);
              }
            }
          }
        }
      }
      if (!lem_fn_check_term_typed(lv_w, sym_tys, sym_sigs, local_tys,
                                   blk_param_tys, results, lem_rec_get(b, sym_term)).v.b) {
        lem_arena_reset(fm);
        return lem_mk_bool(0);
      }
    }
    lem_arena_reset(fm);
  }

  return lem_mk_bool(1);
}

#endif /* LEMMY0_FAST_CHECK_H */
