/* Portable ISO C99 driver for lemmy0:
   1. --check-demands : property-tests all demand assertions in lemmyi demand files
   2. --rc11 / --host : executes .core directly through compiled lemmyi (@CoreMem.Rc11 / @CoreMem.HostC99)
   3. <in.core> -o <out.c> : compiles .core to portable ISO C99 */

#if defined(__unix__) || defined(__APPLE__)
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#include <sys/types.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#endif

#ifndef LEM_EXT_RT
#define LEMMY0D_RT_IMPL
#endif
#include "bootstrap/lemmy0d_rt.h"
#ifdef LEM_FAST_DRIVER
#ifdef LEM_FAST_NO_GEN_HDR
LemVal lem_fn_check_program(LemVal, LemVal);
LemVal lem_fn_resolve_type(LemVal, LemVal);
LemVal lem_fn_type_size(LemVal, LemVal);
LemVal lem_fn_type_align(LemVal, LemVal);
LemVal lem_fn_type_stride(LemVal, LemVal);
LemVal lem_fn_struct_layout_walk(LemVal, LemVal, LemVal, LemVal);
LemVal lem_fn_packed_offsets_walk(LemVal, LemVal, LemVal, LemVal);
LemVal lem_fn_struct_field_offset(LemVal, LemVal, LemVal);
LemVal lem_fn_encode_zero(LemVal, LemVal, LemVal);
LemVal lem_fn_decode_val(LemVal, LemVal, LemVal);
LemVal lem_fn_instr_def_names(LemVal);
LemVal lem_fn_scalar_bit_width(LemVal, LemVal);
LemVal lem_fn_is_int_scalar(LemVal, LemVal);
LemVal lem_fn_pow2(LemVal);
LemVal lem_fn_wrap_bits(LemVal, LemVal);
LemVal lem_fn_s_min(LemVal);
LemVal lem_fn_s_val(LemVal, LemVal);
LemVal lem_fn_agg_elem_type(LemVal, LemVal, LemVal);
LemVal lem_fn_types_eq(LemVal, LemVal, LemVal);
#else
#include "build/lemmyi_min.h"
#endif
#else
#include "build/lemmyi_gen.h"
#endif
#ifdef LEM_CORE_TABLES
#include "bootstrap/lemmy0_native_core.h"
#endif

#ifdef LEM_NATIVE_LEXER
void lem_native_lexer_init(void);
LemVal lem_native_lexer(const char *source, size_t length);
#endif

#ifdef LEM_NATIVE_FRONTEND
LemVal lem_native_frontend(const char *source, size_t length, int *accepted);
#endif

#include <ctype.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef LEM_FAST_DRIVER
#define LEM_REPLAY_DRIVER
#include "bootstrap/lemmy0_replay.h"
#endif

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 5
static inline LemVal driver_zero_val_of_type(LemVal w, LemVal ty) {
#ifdef LEM_FAST_DRIVER
  size_t sz = (size_t)lem_big_to_u64(lem_fn_type_size(w, ty).v.big), i;
  LemVal bs = lem_mk_list(sz, NULL);
  LemVal z = lem_mk_u64(0u);
  for (i = 0; i < sz; i++) bs.v.seq->items[i] = z;
  return lem_fn_decode_val(w, ty, bs);
#else
  return lem_fn_zero_val_of_type(w, ty);
#endif
}
#endif

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 8
static inline LemVal driver_check_program(LemVal tcfg, LemVal prog) {
#ifdef LEM_FAST_DRIVER
  return lem_fn_check_program(tcfg, prog);
#else
  return lem_demand_fn_check_program(tcfg, prog);
#endif
}
#endif

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 5 || LEM_FAST_PART == 6
static inline LemVal mk_rec_pairs(const char *tname, size_t n, const char *const *fns, const LemVal *fvs) {
  uint32_t *ids = (uint32_t *)lem_alloc(n * sizeof(uint32_t));
  size_t i;
  for (i = 0; i < n; i++) ids[i] = lem_intern_sym(fns[i]);
  return lem_mk_rec(lem_intern_sym(tname), n, ids, fvs);
}
#endif

#ifdef LEM_FAST_PART
#define LDRV_API
#else
#define LDRV_API static
#endif

#ifndef LEM_FAST_DRIVER
static LemVal gen_core_program(uint64_t pw);
static LemVal gen_core_program_family(uint64_t pw, unsigned fam);
static int emit_core_to_c99_ex(const char *out_path, LemVal tcfg, LemVal prog, int test_mode);
static int c99_emit_test_mode = 0;

/* Out-of-band inconclusive abort & replay harness state */
static jmp_buf replay_inconclusive_jmp;
static int replay_inconclusive_active = 0;
static int replay_inconclusive_tripped = 0;
static char replay_inconclusive_msg[512];
static char replay_inconclusive_artifact[512];
static const char *replay_cur_file = "<unknown>";
static int replay_cur_line = 0;
static uint64_t replay_cur_seed = 0u;
static uint64_t replay_cur_draw = 0u;
static int replay_attempts_override_set = 0;
static uint64_t replay_attempts_override = 0u;
static int replay_mut_host_fd_on = 0;
static int64_t replay_mut_host_fd_from = 0;
static int64_t replay_mut_host_fd_to = 0;
static int replay_mut_host_wrc_on = 0;
static int64_t replay_mut_host_wrc_fd = 0;
static int64_t replay_mut_host_wrc_from = 0;
static int64_t replay_mut_host_wrc_to = 0;
static int replay_mut_c99_fd_on = 0;
static int64_t replay_mut_c99_fd_from = 0;
static int64_t replay_mut_c99_fd_to = 0;
static int replay_mut_c99_wrc_on = 0;
static int64_t replay_mut_c99_wrc_fd = 0;
static int64_t replay_mut_c99_wrc_from = 0;
static int64_t replay_mut_c99_wrc_to = 0;

static void replay_demand_begin(const LemDemandProp *dp, uint64_t seed, uint64_t draw) {
  replay_cur_file = (dp && dp->file) ? dp->file : "<unknown>";
  replay_cur_line = dp ? dp->line : 0;
  replay_cur_seed = seed;
  replay_cur_draw = draw;
  replay_inconclusive_tripped = 0;
  replay_inconclusive_msg[0] = '\0';
  replay_inconclusive_artifact[0] = '\0';
}

static void replay_demand_end(void) {
  replay_inconclusive_active = 0;
}

#ifdef LEM_HAS_REPLAY_CONTRACT
static LemVal gen_replay_input(size_t draw_idx);
static int run_replay_saved(const char *path);
#endif

/* ---- SplitMix64 PRNG and typed generators for --check-demands ---- */

static uint64_t rng_state = 0x9E3779B97F4A7C15ULL;

static uint64_t rng_next(void) {
  uint64_t z = (rng_state += 0x9E3779B97F4A7C15ULL);
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
  return z ^ (z >> 31);
}

static uint64_t rng_range(uint64_t mod) {
  return (mod == 0) ? 0 : (rng_next() % mod);
}

static LemVal gen_symbol(void) {
  static const char *const syms[] = { "a", "b", "c", "x", "y", "g0", "f0", "entry" };
  return lem_mk_sym(syms[rng_range(8)]);
}

static LemVal gen_core_type(int depth, int float_only) {
  if (float_only) {
    uint64_t r = rng_range(4);
    LemVal base = (r & 1u) ? lem_mk_enum(lem_intern_sym("CoreType.F64"), 0, NULL)
                           : lem_mk_enum(lem_intern_sym("CoreType.F32"), 0, NULL);
    if (r >= 2u) {
      LemVal args[2];
      args[0] = lem_mk_u64((rng_range(2) == 0) ? 2u : 4u);
      args[1] = base;
      return lem_mk_enum(lem_intern_sym("CoreType.Vec"), 2, args);
    }
    return base;
  }
  if (depth <= 0 || rng_range(3) != 0) {
    static const char *const sc[] = {
      "CoreType.I1", "CoreType.I8", "CoreType.I16", "CoreType.I32",
      "CoreType.I64", "CoreType.I128", "CoreType.IPtr", "CoreType.F32",
      "CoreType.F64", "CoreType.Ptr"
    };
    return lem_mk_enum(lem_intern_sym(sc[rng_range(10)]), 0, NULL);
  }
  switch (rng_range(4)) {
    case 0: { /* Vec */
      static const char *const ve[] = {
        "CoreType.I8", "CoreType.I32", "CoreType.I64", "CoreType.F32", "CoreType.Ptr"
      };
      LemVal args[2];
      args[0] = lem_mk_u64((rng_range(2) == 0) ? 2u : 4u);
      args[1] = lem_mk_enum(lem_intern_sym(ve[rng_range(5)]), 0, NULL);
      return lem_mk_enum(lem_intern_sym("CoreType.Vec"), 2, args);
    }
    case 1: { /* Struct */
      size_t nf = (size_t)(1u + rng_range(3)), i;
      LemVal *fs = (LemVal *)lem_alloc(nf * sizeof(LemVal));
      static const char *const fn[2] = { "ty", "align_override" };
      for (i = 0; i < nf; i++) {
        LemVal fv[2];
        fv[0] = gen_core_type(depth - 1, 0);
        fv[1] = lem_mk_u64(0);
        fs[i] = mk_rec_pairs("FieldType", 2, fn, fv);
      }
      {
        LemVal lst = lem_mk_list(nf, fs);
        return lem_mk_enum(lem_intern_sym("CoreType.Struct"), 1, &lst);
      }
    }
    case 2: { /* PackedStruct */
      size_t nf = (size_t)(1u + rng_range(3)), i;
      LemVal *fs = (LemVal *)lem_alloc(nf * sizeof(LemVal));
      for (i = 0; i < nf; i++) fs[i] = gen_core_type(depth - 1, 0);
      {
        LemVal lst = lem_mk_list(nf, fs);
        return lem_mk_enum(lem_intern_sym("CoreType.PackedStruct"), 1, &lst);
      }
    }
    default: { /* Array */
      LemVal args[2];
      args[0] = lem_mk_u64(1u + rng_range(3));
      args[1] = gen_core_type(depth - 1, 0);
      return lem_mk_enum(lem_intern_sym("CoreType.Array"), 2, args);
    }
  }
}

static LemVal gen_val_for_type(uint64_t w, LemVal ty) {
  LemVal rty = lem_fn_resolve_type(lem_mk_u64(w), ty);
  const char *vn = lem_sym_str(rty.v.en->var_sym);
  if (strcmp(vn, "CoreType.I1") == 0) {
    LemVal a[2]; a[0] = lem_mk_u64(1); a[1] = lem_mk_u64(rng_range(2));
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, a);
  }
  if (strcmp(vn, "CoreType.I8") == 0 || strcmp(vn, "CoreType.I16") == 0 ||
      strcmp(vn, "CoreType.I32") == 0 || strcmp(vn, "CoreType.I64") == 0 ||
      strcmp(vn, "CoreType.F32") == 0 || strcmp(vn, "CoreType.F64") == 0 ||
      strcmp(vn, "CoreType.Ptr") == 0 || strcmp(vn, "CoreType.FnPtr") == 0) {
    uint64_t bw = w;
    uint64_t mask;
    LemVal a[2];
    if (strcmp(vn, "CoreType.I8") == 0) bw = 8;
    else if (strcmp(vn, "CoreType.I16") == 0) bw = 16;
    else if (strcmp(vn, "CoreType.I32") == 0 || strcmp(vn, "CoreType.F32") == 0) bw = 32;
    else if (strcmp(vn, "CoreType.I64") == 0 || strcmp(vn, "CoreType.F64") == 0) bw = 64;
    mask = (bw == 64) ? ~(uint64_t)0u : (((uint64_t)1u << bw) - 1u);
    a[0] = lem_mk_u64(bw);
    a[1] = lem_mk_u64(rng_next() & mask);
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, a);
  }
  if (strcmp(vn, "CoreType.I128") == 0) {
    LemBig *lo = lem_big_from_u64(rng_next());
    LemBig *hi = lem_big_from_u64(rng_next());
    LemBig *sh = lem_fn_pow2(lem_mk_u64(64)).v.big;
    LemVal a[2];
    a[0] = lem_mk_u64(128);
    a[1] = lem_mk_big(lem_big_add(lem_big_mul(hi, sh), lo));
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, a);
  }
  if (strcmp(vn, "CoreType.Vec") == 0 || strcmp(vn, "CoreType.Array") == 0) {
    size_t n = (size_t)lem_big_to_u64(rty.v.en->args[0].v.big), i;
    LemVal ety = rty.v.en->args[1];
    LemVal *es = (LemVal *)lem_alloc(n * sizeof(LemVal));
    LemVal lst;
    for (i = 0; i < n; i++) es[i] = gen_val_for_type(w, ety);
    lst = lem_mk_list(n, es);
    return lem_mk_enum(lem_intern_sym("Val.Agg"), 1, &lst);
  }
  if (strcmp(vn, "CoreType.Struct") == 0) {
    LemVal flist = rty.v.en->args[0];
    size_t n = flist.v.seq->len, i;
    LemVal *es = (LemVal *)lem_alloc(n * sizeof(LemVal));
    LemVal lst;
    for (i = 0; i < n; i++) {
      LemVal fty = lem_rec_get(flist.v.seq->items[i], lem_intern_sym("ty"));
      es[i] = gen_val_for_type(w, fty);
    }
    lst = lem_mk_list(n, es);
    return lem_mk_enum(lem_intern_sym("Val.Agg"), 1, &lst);
  }
  if (strcmp(vn, "CoreType.PackedStruct") == 0) {
    LemVal flist = rty.v.en->args[0];
    size_t n = flist.v.seq->len, i;
    LemVal *es = (LemVal *)lem_alloc(n * sizeof(LemVal));
    LemVal lst;
    for (i = 0; i < n; i++) es[i] = gen_val_for_type(w, flist.v.seq->items[i]);
    lst = lem_mk_list(n, es);
    return lem_mk_enum(lem_intern_sym("Val.Agg"), 1, &lst);
  }
  {
    LemVal a[2]; a[0] = lem_mk_u64(32); a[1] = lem_mk_u64(0);
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, a);
  }
}

static LemVal gen_tok(int allow_nl_anc) {
  static const char *const fn[3] = { "kind", "text", "line" };
  LemVal fv[3];
  uint64_t pick = rng_range(allow_nl_anc ? 16 : 12);
  const char *s = "x";
  const char *k = "TokKind.Ident";
  switch (pick) {
    case 0: k = "TokKind.Ident"; s = "entry"; break;
    case 1: k = "TokKind.Ident"; s = "with"; break;
    case 2: k = "TokKind.Ident"; s = "requires"; break;
    case 3: k = "TokKind.SsaName"; s = "%x"; break;
    case 4: k = "TokKind.OpOrPunct"; s = ":"; break;
    case 5: k = "TokKind.OpOrPunct"; s = "+"; break;
    case 6: k = "TokKind.OpOrPunct"; s = "=="; break;
    case 7: k = "TokKind.Delim"; s = "("; break;
    case 8: k = "TokKind.Delim"; s = ")"; break;
    case 9: k = "TokKind.Delim"; s = "["; break;
    case 10: k = "TokKind.Delim"; s = "]"; break;
    case 11: k = "TokKind.Delim"; s = (rng_range(2) == 0) ? "\xE2\x9F\xA6" : "\xE2\x9F\xA7"; break;
    case 12: k = "TokKind.Delim"; s = "{"; break;
    case 13: k = "TokKind.Delim"; s = "}"; break;
    case 14: k = "TokKind.Anchor"; s = "docs/SPEC.md#1-purpose"; break;
    default: k = "TokKind.Newline"; s = "\n"; break;
  }
  fv[0] = lem_mk_enum(lem_intern_sym(k), 0, NULL);
  {
    size_t n = strlen(s), i;
    LemVal *bs = (LemVal *)lem_alloc(n * sizeof(LemVal));
    for (i = 0; i < n; i++) bs[i] = lem_mk_u64((unsigned char)s[i]);
    fv[1] = lem_mk_list(n, bs);
  }
  fv[2] = lem_mk_u64(1u + rng_range(6));
  return mk_rec_pairs("Tok", 3, fn, fv);
}

static LemVal mk_fn_decl_sample(int make_bad_dead_cycle) {
  static const char *const p_fn[2] = { "name", "ty" };
  static const char *const b_fn[5] = { "label", "params", "cold", "instrs", "term" };
  static const char *const f_fn[6] = { "name", "export_info", "inline_hint", "params", "results", "blocks" };
  LemVal i64_ty = lem_mk_enum(lem_intern_sym("CoreType.I64"), 0, NULL);
  LemVal i1_ty = lem_mk_enum(lem_intern_sym("CoreType.I1"), 0, NULL);
  LemVal p0_fv[2];
  LemVal blks[5];
  LemVal f_fv[6];

  p0_fv[0] = lem_mk_sym("p0");
  p0_fv[1] = i64_ty;

  if (make_bad_dead_cycle) {
    LemVal op_p0 = lem_mk_sym("p0");
    LemVal loc_p0 = lem_mk_enum(lem_intern_sym("Operand.Local"), 1, &op_p0);
    LemVal ret_vals = lem_mk_list(1, &loc_p0);
    LemVal bfv[5];
    LemVal sym_a = lem_mk_sym("a"), sym_b = lem_mk_sym("b");
    LemVal op_a = lem_mk_enum(lem_intern_sym("Operand.Local"), 1, &sym_a);
    LemVal op_b = lem_mk_enum(lem_intern_sym("Operand.Local"), 1, &sym_b);
    LemVal add_op = lem_mk_enum(lem_intern_sym("IntBinOp.Add"), 0, NULL);
    LemVal ins1_a[5], ins2_a[5], jmp1_a[2], jmp2_a[2], b1_fv[5], b2_fv[5];
    LemVal ins1, ins2, p0_rec;

    bfv[0] = lem_mk_sym("entry"); bfv[1] = lem_mk_list(0, NULL); bfv[2] = lem_mk_bool(0);
    bfv[3] = lem_mk_list(0, NULL); bfv[4] = lem_mk_enum(lem_intern_sym("Term.Ret"), 1, &ret_vals);
    blks[0] = mk_rec_pairs("Block", 5, b_fn, bfv);

    ins1_a[0] = sym_a; ins1_a[1] = add_op; ins1_a[2] = i64_ty; ins1_a[3] = op_b; ins1_a[4] = op_b;
    ins1 = lem_mk_enum(lem_intern_sym("Instr.IntBin"), 5, ins1_a);
    jmp1_a[0] = lem_mk_sym("dead2"); jmp1_a[1] = lem_mk_list(0, NULL);
    b1_fv[0] = lem_mk_sym("dead1"); b1_fv[1] = lem_mk_list(0, NULL); b1_fv[2] = lem_mk_bool(0);
    b1_fv[3] = lem_mk_list(1, &ins1); b1_fv[4] = lem_mk_enum(lem_intern_sym("Term.Jmp"), 2, jmp1_a);
    blks[1] = mk_rec_pairs("Block", 5, b_fn, b1_fv);

    ins2_a[0] = sym_b; ins2_a[1] = add_op; ins2_a[2] = i64_ty; ins2_a[3] = op_a; ins2_a[4] = op_a;
    ins2 = lem_mk_enum(lem_intern_sym("Instr.IntBin"), 5, ins2_a);
    jmp2_a[0] = lem_mk_sym("dead1"); jmp2_a[1] = lem_mk_list(0, NULL);
    b2_fv[0] = lem_mk_sym("dead2"); b2_fv[1] = lem_mk_list(0, NULL); b2_fv[2] = lem_mk_bool(0);
    b2_fv[3] = lem_mk_list(1, &ins2); b2_fv[4] = lem_mk_enum(lem_intern_sym("Term.Jmp"), 2, jmp2_a);
    blks[2] = mk_rec_pairs("Block", 5, b_fn, b2_fv);

    p0_rec = mk_rec_pairs("Param", 2, p_fn, p0_fv);
    f_fv[0] = lem_mk_sym("test_fn"); f_fv[1] = lem_mk_none();
    f_fv[2] = lem_mk_enum(lem_intern_sym("InlineHint.Default"), 0, NULL);
    f_fv[3] = lem_mk_list(1, &p0_rec); f_fv[4] = lem_mk_list(1, &i64_ty);
    f_fv[5] = lem_mk_list(3u, blks);
    return mk_rec_pairs("FnDecl", 6, f_fn, f_fv);
  }

  /* Generate diverse well-formed CFG topologies via parse_core */
  {
    char src[1536];
    unsigned long k = (unsigned long)(1u + rng_range(50));
    LemVal parsed, prog;
    switch (rng_range(6)) {
      case 0: /* Diamond CFG with merge block parameter */
        snprintf(src, sizeof(src),
          "fn @f(%%x : i64) → (i64) {\n"
          "entry:\n"
          "  %%c = icmp ugt i64 %%x, %lu\n"
          "  br %%c, left, right\n"
          "left:\n"
          "  %%a = add i64 %%x, 1\n"
          "  jmp merge(%%a)\n"
          "right:\n"
          "  %%b = sub i64 %%x, 1\n"
          "  jmp merge(%%b)\n"
          "merge(%%m : i64):\n"
          "  ret(%%m)\n"
          "}\n", k);
        break;
      case 1: /* Natural loop with back-edge and loop-carried block params */
        snprintf(src, sizeof(src),
          "fn @f(%%n : i64) → (i64) {\n"
          "entry:\n"
          "  jmp hdr(%%n, 0)\n"
          "hdr(%%i : i64, %%acc : i64):\n"
          "  %%z = icmp eq i64 %%i, 0\n"
          "  br %%z, exit, body\n"
          "body:\n"
          "  %%i1 = sub i64 %%i, 1\n"
          "  %%a1 = add i64 %%acc, %%i\n"
          "  jmp hdr(%%i1, %%a1)\n"
          "exit:\n"
          "  ret(%%acc)\n"
          "}\n");
        break;
      case 2: /* Multi-way switch + unreachable self-contained block */
        snprintf(src, sizeof(src),
          "fn @f(%%x : i32) → (i32) {\n"
          "entry:\n"
          "  switch i32 %%x, default dflt, [0: c0, 1: c1]\n"
          "c0:\n"
          "  ret(10)\n"
          "c1:\n"
          "  %%y = add i32 %%x, %lu\n"
          "  ret(%%y)\n"
          "dflt:\n"
          "  ret(%%x)\n"
          "dead(%%u : i32):\n"
          "  %%u2 = mul i32 %%u, 2\n"
          "  ret(%%u2)\n"
          "}\n", k);
        break;
      case 3: /* Dominator chain entry -> b1 -> b2 -> b3 using defs from entry & b1 */
        snprintf(src, sizeof(src),
          "fn @f(%%x : i64, %%y : i64) → (i64) {\n"
          "entry:\n"
          "  %%s0 = add i64 %%x, %%y\n"
          "  jmp b1\n"
          "b1:\n"
          "  %%s1 = mul i64 %%s0, %lu\n"
          "  jmp b2\n"
          "b2:\n"
          "  %%s2 = xor i64 %%s0, %%s1\n"
          "  ret(%%s2)\n"
          "}\n", k);
        break;
      case 4: /* Tail-recursive become with branch */
        snprintf(src, sizeof(src),
          "fn @f(%%x : i64) → (i64) {\n"
          "entry:\n"
          "  %%done = icmp ule i64 %%x, 1\n"
          "  br %%done, base, step\n"
          "step:\n"
          "  %%nx = sub i64 %%x, 1\n"
          "  become @f(%%nx)\n"
          "base:\n"
          "  ret(%%x)\n"
          "}\n");
        break;
      default: /* Multi-return CFG with unreachable diamond */
        snprintf(src, sizeof(src),
          "fn @f(%%x : i64) → (i64, i1) {\n"
          "entry:\n"
          "  %%r, %%ov = uadd.ovf i64 %%x, %lu\n"
          "  ret(%%r, %%ov)\n"
          "dead_e:\n"
          "  %%dc = icmp eq i64 %%x, 0\n"
          "  br %%dc, dl, dr\n"
          "dl:\n"
          "  ret(0, true)\n"
          "dr:\n"
          "  ret(1, false)\n"
          "}\n", k);
        break;
    }
    (void)i1_ty;
    parsed = lem_demand_fn_parse_core(lem_mk_u64(64u), lem_mk_str(src));
    prog = parsed.v.en->args[0];
    return lem_rec_get(prog, lem_intern_sym("fns")).v.seq->items[0];
  }
}

static LemVal gen_atomic_cell(void) {
  static const char *const st_fn[2] = { "tid", "step_no" };
  static const char *const m_fn[6] = { "ts", "bytes", "rel_view", "write_stamp", "updated_by_rmw", "from_rmw" };
  static const char *const c_fn[5] = { "width", "base_a", "init_readers", "atomic_readers", "history" };
  uint64_t width = (rng_range(2) == 0) ? 4u : 8u;
  uint64_t base_a = (2u + rng_range(8)) * width;
  size_t nmsg = (size_t)(1u + rng_range(3)), i;
  LemVal *msgs = (LemVal *)lem_alloc(nmsg * sizeof(LemVal));
  LemVal init_rs, atom_rs;
  int prev_rmw = 0;

  for (i = 0; i < nmsg; i++) {
    LemVal qts = lem_fn_mk_qts(lem_mk_u64((uint64_t)(i + 1u)), lem_mk_u64(1u));
    LemVal st_fv[2], m_fv[6];
    LemVal *bs = (LemVal *)lem_alloc(width * sizeof(LemVal));
    size_t bi;
    int upd_rmw = (i + 1u < nmsg && rng_range(2) == 0) ? 1 : 0;
    for (bi = 0; bi < width; bi++) bs[bi] = lem_mk_u64(rng_range(256));
    st_fv[0] = lem_mk_u64(rng_range(3));
    st_fv[1] = lem_mk_u64(1u + i);
    m_fv[0] = qts;
    m_fv[1] = lem_mk_list((size_t)width, bs);
    m_fv[2] = lem_fn_view_bump_ts(
                lem_fn_view_bump_step(lem_fn_empty_view(), mk_rec_pairs("Stamp", 2, st_fn, st_fv)),
                lem_mk_u64(base_a), qts);
    m_fv[3] = mk_rec_pairs("Stamp", 2, st_fn, st_fv);
    m_fv[4] = lem_mk_bool(upd_rmw);
    m_fv[5] = lem_mk_bool(prev_rmw ? 1 : (int)rng_range(2));
    msgs[i] = mk_rec_pairs("AtomicMsg", 6, m_fn, m_fv);
    prev_rmw = upd_rmw;
  }

  if (rng_range(2) == 0) {
    LemVal st_fv[2];
    LemVal s;
    st_fv[0] = lem_mk_u64(1); st_fv[1] = lem_mk_u64(2);
    s = mk_rec_pairs("Stamp", 2, st_fn, st_fv);
    init_rs = lem_mk_list(1, &s);
  } else {
    init_rs = lem_mk_list(0, NULL);
  }
  if (rng_range(2) == 0) {
    LemVal st_fv[2];
    LemVal s;
    st_fv[0] = lem_mk_u64(2); st_fv[1] = lem_mk_u64(3);
    s = mk_rec_pairs("Stamp", 2, st_fn, st_fv);
    atom_rs = lem_mk_list(1, &s);
  } else {
    atom_rs = lem_mk_list(0, NULL);
  }

  {
    LemVal cfv[5];
    cfv[0] = lem_mk_u64(width);
    cfv[1] = lem_mk_u64(base_a);
    cfv[2] = init_rs;
    cfv[3] = atom_rs;
    cfv[4] = lem_mk_list(nmsg, msgs);
    return mk_rec_pairs("AtomicCellData", 5, c_fn, cfv);
  }
}

static LemVal gen_terminal_config(void) {
  static const char *const tc_fn[6] = {
    "target", "ptr_width", "features", "allow_denorm_flush", "spirv_int64", "spirv_float64"
  };
  static const char *const cp_fn[4] = { "globals", "fns", "externs", "arch_defs" };
  static const char *const ex_fn[8] = {
    "tcfg", "prog", "sym_addrs", "addr_to_sym", "main_exit_code", "next_tid", "threads", "status"
  };
  static const char *const cf_fn[3] = { "exec", "mem", "status" };
  LemVal tc_fv[6], cp_fv[4], ex_fv[8], cf_fv[3];
  LemVal st;

  switch (rng_range(4)) {
    case 0: { LemVal c = lem_mk_u64(rng_range(256)); st = lem_mk_enum(lem_intern_sym("Status.Exited"), 1, &c); break; }
    case 1: st = lem_mk_enum(lem_intern_sym("Status.Trapped"), 0, NULL); break;
    case 2: st = lem_mk_enum(lem_intern_sym("Status.Deadlocked"), 0, NULL); break;
    default: { LemVal r = lem_mk_str("test"); st = lem_mk_enum(lem_intern_sym("Status.Stuck"), 1, &r); break; }
  }

  tc_fv[0] = lem_mk_enum(lem_intern_sym("Target.X86_64"), 0, NULL);
  tc_fv[1] = lem_mk_u64(64);
  tc_fv[2] = lem_set_empty();
  tc_fv[3] = lem_mk_bool(0);
  tc_fv[4] = lem_mk_bool(1);
  tc_fv[5] = lem_mk_bool(1);

  cp_fv[0] = lem_mk_list(0, NULL);
  cp_fv[1] = lem_mk_list(0, NULL);
  cp_fv[2] = lem_mk_list(0, NULL);
  cp_fv[3] = lem_mk_list(0, NULL);

  ex_fv[0] = mk_rec_pairs("TargetConfig", 6, tc_fn, tc_fv);
  ex_fv[1] = mk_rec_pairs("CoreProgram", 4, cp_fn, cp_fv);
  ex_fv[2] = lem_map_empty();
  ex_fv[3] = lem_map_empty();
  ex_fv[4] = lem_mk_none();
  ex_fv[5] = lem_mk_u64(1);
  ex_fv[6] = lem_map_empty();
  ex_fv[7] = st;

  cf_fv[0] = mk_rec_pairs("ExecState", 8, ex_fn, ex_fv);
  cf_fv[1] = lem_fn_empty_rc11_mem();
  cf_fv[2] = st;
  return mk_rec_pairs("Config", 3, cf_fn, cf_fv);
}

static void gen_prop_sample(const LemDemandProp *dp, LemVal *vars, size_t draw_idx) {
  size_t i;
  uint64_t cur_w = (rng_range(2) == 0) ? 64u : 32u;
  (void)draw_idx;
  LemVal last_ty = lem_mk_enum(lem_intern_sym("CoreType.I32"), 0, NULL);
  int has_ty = 0;
  LemVal last_cell;
  int has_cell = 0;
  LemVal last_row;
  int has_row = 0;

  /* Check if this demand involves float types or sym_refs */
  int want_float = 0;
  int want_sym_ref = 0;
  for (i = 0; i < dp->nvars; i++) {
    if (strcmp(dp->var_names[i], "cand") == 0 || strcmp(dp->var_names[i], "flt_ty") == 0) want_float = 1;
    if (strcmp(dp->var_names[i], "sym_tys") == 0) want_sym_ref = 1;
  }

  for (i = 0; i < dp->nvars; i++) {
    const char *vn = dp->var_names[i];
    const char *vt = dp->var_types[i];

    if (strcmp(vn, "w") == 0) {
      vars[i] = lem_mk_u64(cur_w);
    } else if (strcmp(vt, "Bool") == 0) {
      vars[i] = lem_mk_bool((int)rng_range(2));
    } else if (strcmp(vt, "Symbol") == 0) {
      if (want_sym_ref) vars[i] = lem_mk_sym("g0");
      else vars[i] = gen_symbol();
    } else if (strcmp(vt, "String") == 0) {
      if (has_row && rng_range(2) == 0) {
        vars[i] = lem_rec_get(last_row, lem_intern_sym("text"));
      } else {
        static const char *const ss[] = {
          "", "alpha", "note text", "!due",
          "export \"main\" fn @main() → (i32) {\nentry:\n  %x = add i32 40, 2\n  ret(%x)\n}\n",
          "global @g : iptr mut = 7\nexport \"main\" fn @main() → (i32) {\nentry:\n  %p = addr @g\n  %v = load iptr, %p\n  %b = trunc iptr %v to i8\n  %r = zext i8 %b to i32\n  ret(%r)\n}\n",
          "export \"main\" fn @main() → (i32) {\nentry:\n  %p = alloca { i8, ptr }\n  %q = fieldptr { i8, ptr }, %p, 1\n  store ptr null, %q\n  ret(0)\n}\n",
          "export \"main\" fn @main() → (i32) {\nentry:\n  %x = add %a, %b\n  ret(%x)\n}\n",
          "global @bad : f32 const = 0f32:123\n"
        };
        const char *pick = ss[rng_range(9)];
        if (pick[0] != '\0' && rng_range(3) == 0) {
          char mbuf[512];
          size_t sl = strlen(pick);
          if (sl < sizeof(mbuf)) {
            memcpy(mbuf, pick, sl + 1u);
            mbuf[(size_t)rng_range((uint64_t)sl)] = (char)(33u + rng_range(90u));
            vars[i] = lem_mk_str(mbuf);
          } else {
            vars[i] = lem_mk_str(pick);
          }
        } else {
          vars[i] = lem_mk_str(pick);
        }
      }
    } else if (strcmp(vt, "DeclKind") == 0) {
      static const char *const dks[] = {
        "DeclKind.Demand", "DeclKind.Def", "DeclKind.Instance", "DeclKind.Proof",
        "DeclKind.DemandProp", "DeclKind.FormUse"
      };
      vars[i] = lem_mk_enum(lem_intern_sym((strcmp(vn, "nk") == 0) ? dks[rng_range(4)] : dks[rng_range(6)]), 0, NULL);
    } else if (strcmp(vt, "List[List[Nat]]") == 0) {
      /* CLI argv byte vectors, including embedded NUL, apostrophe, empty, and high bytes */
      size_t ac = (size_t)rng_range(4), ai;
      LemVal *av;
      if (draw_idx == 0u || draw_idx == 1u) {
        static const uint8_t s0[2] = { 0u, 97u };
        static const uint8_t s1[2] = { 39u, 98u };
        static const uint8_t s2[3] = { 39u, 0u, 255u };
        LemVal aitems[3];
        LemVal *b0 = (LemVal *)lem_alloc(2u * sizeof(LemVal));
        LemVal *b1 = (LemVal *)lem_alloc(2u * sizeof(LemVal));
        LemVal *b2 = (LemVal *)lem_alloc(3u * sizeof(LemVal));
        b0[0] = lem_mk_u64(s0[0]); b0[1] = lem_mk_u64(s0[1]);
        b1[0] = lem_mk_u64(s1[0]); b1[1] = lem_mk_u64(s1[1]);
        b2[0] = lem_mk_u64(s2[0]); b2[1] = lem_mk_u64(s2[1]); b2[2] = lem_mk_u64(s2[2]);
        aitems[0] = lem_mk_list(2u, b0);
        aitems[1] = (draw_idx == 0u) ? lem_mk_list(2u, b1) : lem_mk_list(0u, NULL);
        aitems[2] = lem_mk_list(3u, b2);
        vars[i] = lem_mk_list(3u, aitems);
      } else {
        av = (ac > 0) ? (LemVal *)lem_alloc(ac * sizeof(LemVal)) : NULL;
        for (ai = 0; ai < ac; ai++) {
          size_t alen = (size_t)rng_range(6), bi;
          LemVal *bs = (alen > 0) ? (LemVal *)lem_alloc(alen * sizeof(LemVal)) : NULL;
          for (bi = 0; bi < alen; bi++) {
            uint64_t r = rng_range(16);
            if (r == 0u) bs[bi] = lem_mk_u64(0u);
            else if (r == 1u) bs[bi] = lem_mk_u64(39u);
            else if (r == 2u) bs[bi] = lem_mk_u64(128u + rng_range(128));
            else bs[bi] = lem_mk_u64(97u + rng_range(26));
          }
          av[ai] = lem_mk_list(alen, bs);
        }
        vars[i] = lem_mk_list(ac, av);
      }
    } else if (strcmp(vt, "List[SourceItem]") == 0) {
      static const char *const si_fn[8] = {
        "file", "ord", "kind", "sym_opt", "id_hash", "pres_hash", "sem_bytes", "pres_bytes"
      };
      static const char *const dks[] = {
        "DeclKind.Demand", "DeclKind.Def", "DeclKind.Instance", "DeclKind.Proof",
        "DeclKind.DemandProp", "DeclKind.FormUse"
      };
      size_t n = (size_t)rng_range(5), k;
      LemVal *its = (n > 0) ? (LemVal *)lem_alloc(n * sizeof(LemVal)) : NULL;
      for (k = 0; k < n; k++) {
        uint64_t kd = rng_range(6);
        LemVal fv[8], b1[2], b2[2];
        fv[0] = lem_mk_str((k & 1u) ? "lemmyi/check/grammar.demand" : "src/doc.lemmy");
        fv[1] = lem_mk_u64((uint64_t)k);
        fv[2] = lem_mk_enum(lem_intern_sym(dks[kd]), 0, NULL);
        fv[3] = (kd == 0u || kd == 1u || kd == 3u || (kd == 2u && rng_range(2) == 0))
                  ? lem_mk_some(gen_symbol()) : lem_mk_none();
        fv[4] = lem_mk_u64(100u + (uint64_t)k);
        fv[5] = lem_mk_u64(200u + (uint64_t)k);
        b1[0] = lem_mk_u64(10u + (uint64_t)k); b1[1] = lem_mk_u64(20u + (uint64_t)k);
        b2[0] = lem_mk_u64(30u + (uint64_t)k); b2[1] = lem_mk_u64(40u + (uint64_t)k);
        fv[6] = lem_mk_list(2u, b1);
        fv[7] = lem_mk_list(2u, b2);
        its[k] = mk_rec_pairs("SourceItem", 8, si_fn, fv);
      }
      vars[i] = lem_mk_list(n, its);
    } else if (strcmp(vt, "NoteRow") == 0) {
      static const char *const nr_fn[5] = { "file", "ord", "site", "text", "reviewed_hash" };
      LemVal nfv[5];
      nfv[0] = lem_mk_str((rng_range(2) == 0) ? "src/doc.lemmy" : "lemmyi/check/store.demand");
      nfv[1] = lem_mk_u64(rng_range(4));
      nfv[2] = lem_mk_u64(rng_range(4));
      nfv[3] = lem_mk_str("invariant holds");
      nfv[4] = lem_mk_u64(10u + rng_range(4));
      vars[i] = mk_rec_pairs("NoteRow", 5, nr_fn, nfv);
      last_row = vars[i];
      has_row = 1;
    } else if (strcmp(vt, "CoreType") == 0) {
      if (want_sym_ref) {
        /* Generate Ptr or Struct containing Ptr so valid_sym_ref_at_offset hits true frequently */
        LemVal pty = lem_mk_enum(lem_intern_sym("CoreType.Ptr"), 0, NULL);
        if (rng_range(2) == 0) {
          vars[i] = pty;
        } else {
          static const char *const fn[2] = { "ty", "align_override" };
          LemVal f0[2], f1[2], fs[2], lst;
          f0[0] = lem_mk_enum(lem_intern_sym("CoreType.I64"), 0, NULL); f0[1] = lem_mk_u64(0);
          f1[0] = pty; f1[1] = lem_mk_u64(0);
          fs[0] = mk_rec_pairs("FieldType", 2, fn, f0);
          fs[1] = mk_rec_pairs("FieldType", 2, fn, f1);
          lst = lem_mk_list(2, fs);
          vars[i] = lem_mk_enum(lem_intern_sym("CoreType.Struct"), 1, &lst);
        }
      } else {
        vars[i] = gen_core_type(2, want_float);
      }
      last_ty = vars[i];
      has_ty = 1;
    } else if (strcmp(vt, "Val") == 0) {
      if (strcmp(vn, "cand") == 0 && rng_range(2) == 0) {
        /* Deliberately mismatched Val to exercise fallback branch of eval_fhw_fast_result */
        LemVal a[2]; a[0] = lem_mk_u64(8); a[1] = lem_mk_u64(7);
        vars[i] = lem_mk_enum(lem_intern_sym("Val.Bits"), 2, a);
      } else if (has_ty) {
        vars[i] = gen_val_for_type(cur_w, last_ty);
      } else {
        LemVal a[2]; a[0] = lem_mk_u64(32); a[1] = lem_mk_u64(rng_range(100));
        vars[i] = lem_mk_enum(lem_intern_sym("Val.Bits"), 2, a);
      }
    } else if (strcmp(vt, "List[Nat]") == 0) {
      size_t len = (size_t)rng_range(12), k;
      LemVal *bs = (len > 0) ? (LemVal *)lem_alloc(len * sizeof(LemVal)) : NULL;
      for (k = 0; k < len; k++) bs[k] = lem_mk_u64(32u + rng_range(95));
      vars[i] = lem_mk_list(len, bs);
    } else if (strcmp(vt, "Tok") == 0) {
      vars[i] = gen_tok(0);
    } else if (strcmp(vt, "List[Tok]") == 0) {
      size_t len = (size_t)rng_range(8), k;
      LemVal *ts = (len > 0) ? (LemVal *)lem_alloc(len * sizeof(LemVal)) : NULL;
      for (k = 0; k < len; k++) ts[k] = gen_tok(1);
      vars[i] = lem_mk_list(len, ts);
    } else if (strcmp(vt, "Map[Symbol, CoreType]") == 0) {
      vars[i] = lem_map_insert(lem_map_empty(), lem_mk_sym("g0"),
                               lem_mk_enum(lem_intern_sym("CoreType.Ptr"), 0, NULL));
    } else if (strcmp(vt, "FnDecl") == 0) {
      vars[i] = mk_fn_decl_sample(0);
    } else if (strcmp(vt, "CoreProgram") == 0) {
      vars[i] = gen_core_program(cur_w);
#ifdef LEM_HAS_REPLAY_CONTRACT
    } else if (strcmp(vt, "ReplayInput") == 0) {
      vars[i] = gen_replay_input(draw_idx);
#endif
    } else if (strcmp(vt, "AtomicCellData") == 0) {
      vars[i] = gen_atomic_cell();
      last_cell = vars[i];
      has_cell = 1;
    } else if (strcmp(vt, "View") == 0) {
      if (has_cell && rng_range(2) == 0) {
        vars[i] = lem_fn_atomic_cell_hist_view(last_cell);
      } else {
        vars[i] = lem_fn_empty_view();
      }
    } else if (strcmp(vt, "Config") == 0) {
      vars[i] = gen_terminal_config();
    } else if (strcmp(vt, "OracleChoice") == 0) {
      vars[i] = lem_fn_default_sc_oracle();
    } else { /* Nat */
      if (has_cell && strcmp(vn, "addr") == 0) {
        uint64_t ba = lem_big_to_u64(lem_rec_get(last_cell, lem_intern_sym("base_a")).v.big);
        vars[i] = lem_mk_u64(ba + ((rng_range(2) == 0) ? 0u : 1u));
      } else if (has_cell && strcmp(vn, "sz") == 0) {
        uint64_t cw = lem_big_to_u64(lem_rec_get(last_cell, lem_intern_sym("width")).v.big);
        uint64_t ba = lem_big_to_u64(lem_rec_get(last_cell, lem_intern_sym("base_a")).v.big);
        uint64_t ad = (i > 0) ? lem_big_to_u64(vars[i - 1u].v.big) : ba;
        uint64_t rem = (ba + cw > ad) ? (ba + cw - ad) : 1u;
        vars[i] = lem_mk_u64((rng_range(2) == 0) ? rem : 1u);
      } else if (has_cell && (strcmp(vn, "i") == 0 || strcmp(vn, "j") == 0)) {
        size_t hlen = lem_rec_get(last_cell, lem_intern_sym("history")).v.seq->len;
        if (hlen < 2u) vars[i] = lem_mk_u64(0);
        else if (strcmp(vn, "i") == 0) vars[i] = lem_mk_u64(rng_range(hlen - 1u));
        else {
          uint64_t iv = lem_big_to_u64(vars[i - 1u].v.big);
          vars[i] = lem_mk_u64(iv + 1u + rng_range(hlen - iv - 1u));
        }
      } else if (want_sym_ref && strcmp(vn, "off") == 0) {
        vars[i] = lem_mk_u64((rng_range(2) == 0) ? 0u : 8u);
      } else if (has_row && strcmp(vn, "new_h") == 0) {
        vars[i] = lem_mk_u64(10u + rng_range(4));
      } else if (strncmp(vn, "cf_", 3) == 0) {
        vars[i] = lem_mk_u64(rng_range(3));
      } else {
        vars[i] = lem_mk_u64(rng_range(16));
      }
    }
  }
}

/* A budgeted program that runs over its CPU budget appends a line to this
   file (bootstrap/check/cpu-budget.h). "@ n file:line" then names the demand
   that ran the n lines before it, for the list that ends `make check`. */
#define LEM_OVER_BUDGET "build/over-budget"

static long over_budget_size(void) {
  FILE *fp = fopen(LEM_OVER_BUDGET, "rb");
  long size = 0;
  if (!fp) return 0;
  if (fseek(fp, 0L, SEEK_END) == 0) size = ftell(fp);
  fclose(fp);
  return size > 0 ? size : 0;
}

static void over_budget_name(long before, const LemDemandProp *dp) {
  FILE *fp = fopen(LEM_OVER_BUDGET, "rb");
  unsigned long runs = 0;
  int byte, line_start = 1;
  if (!fp) return;
  if (fseek(fp, before, SEEK_SET) == 0) {
    while ((byte = fgetc(fp)) != EOF) {
      if (line_start && byte != '@') runs++;
      line_start = byte == '\n';
    }
  }
  fclose(fp);
  if (!runs) return;
  fp = fopen(LEM_OVER_BUDGET, "ab");
  if (!fp) return;
  fprintf(fp, "@ %lu %s:%d\n", runs, dp->file, dp->line);
  fclose(fp);
}

/* Returns: 0 = false/guard-skip, 1 = true, 2 = inconclusive (out-of-band abort). */
static int eval_demand_guarded(const LemDemandProp *dp, const LemVal *vars,
                               uint64_t seed_before, uint64_t draw_num, int *guard_matched) {
  int res = 0;
  *guard_matched = 0;
  replay_demand_begin(dp, seed_before, draw_num);
  if (setjmp(replay_inconclusive_jmp) != 0) {
    replay_demand_end();
    return 2;
  }
  replay_inconclusive_active = 1;
  if (!dp->eval_guard || dp->eval_guard(vars)) {
    *guard_matched = 1;
    res = dp->eval_body(vars) ? 1 : 0;
  } else {
    res = 1;
  }
  replay_demand_end();
  if (replay_inconclusive_tripped) return 2;
  return res;
}

static int check_demand(const LemDemandProp *dp, size_t target_samples) {
  LemArenaMark mark = lem_arena_mark();
  if (dp->nvars == 0) {
    int gm = 0;
    int r = eval_demand_guarded(dp, NULL, rng_state, 0u, &gm);
    lem_arena_reset(mark);
    if (r == 2) {
      fprintf(stderr, "[INCONCLUSIVE] %s:%d: %s (artifact=%s)\n",
              dp->file, dp->line, replay_inconclusive_msg, replay_inconclusive_artifact);
      return 2;
    }
    if (!r) {
      fprintf(stderr, "[FAIL] %s:%d: closed demand refuted\n", dp->file, dp->line);
      return 1;
    }
    printf("  [PASS] %s:%d (closed)\n", dp->file, dp->line);
  } else if (dp->is_exists) {
    size_t tries, found = 0;
    for (tries = 0; tries < target_samples * 16u; tries++) {
      LemVal vars[16];
      uint64_t seed_before = rng_state;
      int gm = 0, r;
      gen_prop_sample(dp, vars, tries);
      r = eval_demand_guarded(dp, vars, seed_before, (uint64_t)tries, &gm);
      lem_arena_reset(mark);
      if (r == 2) {
        fprintf(stderr, "[INCONCLUSIVE] %s:%d: %s (artifact=%s)\n",
                dp->file, dp->line, replay_inconclusive_msg, replay_inconclusive_artifact);
        return 2;
      }
      if (gm && r == 1) {
        found = 1;
        break;
      }
    }
    if (!found) {
      fprintf(stderr, "[FAIL] %s:%d: existential demand witness not found\n", dp->file, dp->line);
      return 1;
    }
    printf("  [PASS] %s:%d (witness verified)\n", dp->file, dp->line);
  } else {
    size_t valid = 0, tries = 0, max_tries = target_samples * 64u;
    while (valid < target_samples && tries < max_tries) {
      LemVal vars[16];
      uint64_t seed_before = rng_state;
      size_t draw_i = tries;
      int gm = 0, r;
      tries++;
      gen_prop_sample(dp, vars, draw_i);
      r = eval_demand_guarded(dp, vars, seed_before, (uint64_t)draw_i, &gm);
      lem_arena_reset(mark);
      if (r == 2) {
        fprintf(stderr, "[INCONCLUSIVE] %s:%d: %s (artifact=%s)\n",
                dp->file, dp->line, replay_inconclusive_msg, replay_inconclusive_artifact);
        return 2;
      }
      if (gm) {
        valid++;
        if (r == 0) {
          fprintf(stderr, "[FAIL] %s:%d: universal demand refuted on sample %lu\n",
                  dp->file, dp->line, (unsigned long)valid);
          return 1;
        }
      }
    }
    if (valid == 0) {
      fprintf(stderr, "[FAIL] %s:%d: vacuous universal guard (0/%lu samples matched)\n",
              dp->file, dp->line, (unsigned long)tries);
      return 1;
    }
    printf("  [PASS] %s:%d (%lu/%lu samples)\n",
           dp->file, dp->line, (unsigned long)valid, (unsigned long)target_samples);
  }
  return 0;
}

static int run_check_demands(size_t target_samples, const char *file, int demand_line) {
  size_t i, checked = 0;
  printf("Checking %lu demanded properties across lemmyi...\n", (unsigned long)lem_ndemand_props);
  for (i = 0; i < lem_ndemand_props; i++) {
    const LemDemandProp *dp = &lem_demand_props[i];
    long reported;
    int failed;
    if (file && strcmp(dp->file, file)) continue;
    if (demand_line > 0 && dp->line != demand_line) continue;
    checked++;
    reported = over_budget_size();
    failed = check_demand(dp, target_samples);
    over_budget_name(reported, dp);
    if (failed) return failed;
  }

  if (!checked) { fprintf(stderr, "No demands matched the requested file.\n"); return 1; }
  printf("All %lu selected demanded properties checked.\n", (unsigned long)checked);
  return 0;
}
#endif /* !LEM_FAST_DRIVER */

/* ---- .core Lexer & Parser (docs/spec/01-core.md §1.1–§1.4) ---- */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 1 || LEM_FAST_PART == 2 || LEM_FAST_PART == 5 || LEM_FAST_PART == 6
typedef enum CTokKind {
  CT_EOF = 0,
  CT_IDENT,
  CT_SSA,
  CT_SYM,
  CT_INT,
  CT_FLOAT,
  CT_STR,
  CT_PUNCT,
  CT_NL
} CTokKind;

typedef struct CTok {
  CTokKind kind;
  char *text;
  size_t length;
  int line;
#ifdef LEM_CORE_TABLES
  size_t dense_begin, dense_end;
#endif
} CTok;

#ifdef LEM_CORE_TABLES
typedef struct CoreInitFrame CoreInitFrame;
typedef struct CoreArchFrame CoreArchFrame;
#endif

typedef struct SigEntry {
  const char *sym;
  LemVal *param_tys;
  size_t nparams;
} SigEntry;

typedef struct SigIndex {
  const SigEntry *sigs;
  size_t count;
  size_t *slots; /* 1-based index into sigs */
  size_t cap;
} SigIndex;

typedef struct CoreLex {
  CTok *toks;
  size_t len;
  size_t cap;
  size_t pos;
  char *text_arena;
  size_t text_len;
  size_t text_cap;
  SigIndex fsig_idx;
  SigIndex bsig_idx;
  const char *file;
  int trap_errors;
  jmp_buf err_jmp;
#ifdef LEM_CORE_TABLES
  LemNativeCoreTables native;
  size_t *dense_tokens, *dense_ends;
  LemVal *type_values;
  CoreInitFrame *init_frames;
  size_t init_capacity;
  CoreArchFrame *arch_frames;
  size_t arch_capacity;
#endif
} CoreLex;

#define CORE_APPEND(items, count, value) do { \
  (items) = core_grow((items), (count), sizeof(*(items))); \
  (items)[(count)++] = (value); \
} while (0)

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 1
static size_t sig_hash_str(const char *s) {
  size_t h = 1469598103934665603ULL;
  while (*s) { h ^= (unsigned char)*s++; h *= 1099511628211ULL; }
  return h;
}

static void sig_index_free(SigIndex *idx) {
  free(idx->slots);
  idx->slots = NULL;
  idx->sigs = NULL;
  idx->count = 0;
  idx->cap = 0;
}

LDRV_API void sig_index_build(SigIndex *idx, const SigEntry *sigs, size_t count) {
  size_t i, cap = 32u;
  sig_index_free(idx);
  idx->sigs = sigs;
  idx->count = count;
  if (count <= 8u) return;
  while (cap < count * 2u + 8u) cap *= 2u;
  idx->slots = (size_t *)calloc(cap, sizeof(size_t));
  if (!idx->slots) exit(2);
  idx->cap = cap;
  for (i = 0; i < count; i++) {
    size_t pos = sig_hash_str(sigs[i].sym) & (cap - 1u);
    while (idx->slots[pos] && strcmp(sigs[idx->slots[pos] - 1u].sym, sigs[i].sym) != 0)
      pos = (pos + 1u) & (cap - 1u);
    /* Preserve last-duplicate-wins semantics. */
    idx->slots[pos] = i + 1u;
  }
}

LDRV_API const SigEntry *sig_index_find(const SigIndex *idx, const SigEntry *sigs,
                                      size_t count, const char *name) {
  if (idx && idx->sigs == sigs && idx->count == count && idx->slots && idx->cap) {
    size_t mask = idx->cap - 1u;
    size_t pos = sig_hash_str(name) & mask;
    while (idx->slots[pos]) {
      size_t k = idx->slots[pos] - 1u;
      if (strcmp(sigs[k].sym, name) == 0) return &sigs[k];
      pos = (pos + 1u) & mask;
    }
    return NULL;
  }
  {
    const SigEntry *found = NULL;
    size_t i;
    for (i = 0; i < count; i++) if (strcmp(sigs[i].sym, name) == 0) found = &sigs[i];
    return found;
  }
}

#ifdef LEM_CORE_TABLES
static void core_table_types(CoreLex *cl);
#endif

LDRV_API void free_core_lex(CoreLex *cl) {
  free(cl->text_arena);
  free(cl->toks);
  sig_index_free(&cl->fsig_idx);
  sig_index_free(&cl->bsig_idx);
#ifdef LEM_CORE_TABLES
  free(cl->native.storage);
  memset(&cl->native, 0, sizeof(cl->native));
#endif
  cl->text_arena = NULL;
  cl->text_len = 0;
  cl->text_cap = 0;
  cl->toks = NULL;
  cl->len = 0;
  cl->cap = 0;
}

static void cl_reserve_text(CoreLex *cl, size_t need) {
  if (cl->text_len + need <= cl->text_cap) return;
  {
    size_t nc = cl->text_cap ? cl->text_cap : 4096u;
    uintptr_t old_addr = (uintptr_t)cl->text_arena;
    char *nb;
    while (nc < cl->text_len + need) nc *= 2u;
    nb = (char *)realloc(cl->text_arena, nc);
    if (!nb) exit(2);
    if (old_addr && (uintptr_t)nb != old_addr) {
      size_t k;
      for (k = 0; k < cl->len; k++) {
        cl->toks[k].text = nb + (size_t)((uintptr_t)cl->toks[k].text - old_addr);
      }
    }
    cl->text_arena = nb;
    cl->text_cap = nc;
  }
}

static char *cl_alloc_text(CoreLex *cl, const char *s, size_t n) {
  char *cp;
  cl_reserve_text(cl, n + 1u);
  cp = cl->text_arena + cl->text_len;
  if (n > 0) memcpy(cp, s, n);
  cp[n] = '\0';
  cl->text_len += n + 1u;
  return cp;
}

static void cl_push(CoreLex *cl, CTokKind k, const char *s, size_t n, int line) {
  char *cp;
  if (cl->len == cl->cap) {
    size_t nc = cl->cap ? cl->cap * 2u : 512u;
    CTok *nt = (CTok *)realloc(cl->toks, nc * sizeof(CTok));
    if (!nt) exit(2);
    cl->toks = nt;
    cl->cap = nc;
  }
  cp = cl_alloc_text(cl, s, n);
  cl->toks[cl->len].kind = k;
  cl->toks[cl->len].text = cp;
  cl->toks[cl->len].length = n;
  cl->toks[cl->len].line = line;
  cl->len++;
}

#ifndef LEM_FAST_DRIVER
/* Token-input counterpart of accepts_grammar in lemmyi/grammar.demand.
   Keep grammar closure, fuel, start position, and complete-input acceptance;
   all recognition still runs through the compiled normative evaluator. */
#ifndef LEM_NATIVE_FRONTEND
static int core_tokens_accepted(LemVal toks) {
  LemVal prods = lem_fn_lemmy_grammar(), pmap = lem_map_empty();
  LemVal start = lem_mk_sym("core_program"), rule, fuel, ends;
  size_t i;
  if (!lem_fn_check_grammar_closed(prods).v.b) return 0;
  for (i = 0; i < prods.v.seq->len; i++) {
    LemVal p = prods.v.seq->items[i];
    pmap = lem_map_insert(pmap, lem_rec_get(p, lem_intern_sym("name")),
                         lem_rec_get(p, lem_intern_sym("rhs")));
  }
  rule = lem_mk_enum(lem_intern_sym("RuleExpr.Ref"), 1u, &start);
  fuel = lem_int_add(lem_int_mul(lem_list_len(toks), lem_mk_u64(16)), lem_mk_u64(128));
  ends = lem_fn_eval_rule(fuel, pmap, rule, toks, lem_fn_skip_nls(toks, lem_mk_u64(0)));
  for (i = 0; i < ends.v.seq->len; i++)
    if (lem_val_eq(lem_fn_skip_nls(toks, ends.v.seq->items[i]), lem_list_len(toks))) return 1;
  return 0;
}

#endif

/* The demand lexer owns token spelling and string decoding. This adapter only
   packs dotted opcodes and signed literals for the existing Core AST reader. */
static LemVal bootstrap_source_tokens(const char *src, size_t n) {
#ifdef LEM_NATIVE_LEXER
  return lem_native_lexer(src, n);
#else
  LemVal bytes = lem_mk_list(n, NULL);
  size_t i;
  for (i = 0; i < n; i++) bytes.v.seq->items[i] = lem_mk_u64((unsigned char)src[i]);
  return lem_fn_lex_lemmy(bytes);
#endif
}

LemVal lem_demand_fn_bootstrap_source_tokens(LemVal source) {
  return bootstrap_source_tokens(source.v.str.data, source.v.str.len);
}

static LemVal bootstrap_core_frontend(const char *src, size_t n, int *accepted) {
#ifdef LEM_NATIVE_FRONTEND
  return lem_native_frontend(src, n, accepted);
#else
  LemVal parsed = bootstrap_source_tokens(src, n);
  *accepted = 0;
  if (strcmp(lem_sym_str(parsed.v.en->var_sym), "some") == 0) {
    LemVal toks = lem_fn_filter_effective_newlines(parsed.v.en->args[0]);
    *accepted = core_tokens_accepted(toks);
    return lem_mk_some(toks);
  }
  return parsed;
#endif
}

LemVal lem_demand_fn_bootstrap_core_frontend(LemVal source) {
  int accepted;
  LemVal result[2];
  result[0] = bootstrap_core_frontend(source.v.str.data, source.v.str.len, &accepted);
  result[1] = lem_mk_bool(accepted);
  return lem_mk_tuple(2u, result);
}
#endif /* !LEM_FAST_DRIVER */

#ifdef LEM_FAST_DRIVER
static int fast_is_ident_start(unsigned char c) {
  return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_';
}
static int fast_is_ident_cont(unsigned char c) {
  return fast_is_ident_start(c) || (c >= '0' && c <= '9') || c == '\'';
}
static int fast_is_hex(unsigned char c) {
  return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}
static unsigned fast_hex_val(unsigned char c) {
  if (c >= '0' && c <= '9') return (unsigned)(c - '0');
  if (c >= 'A' && c <= 'F') return (unsigned)(c - 'A' + 10);
  return (unsigned)(c - 'a' + 10);
}

static void lex_core_fast_buf(const char *src, size_t n, const char *label, CoreLex *cl) {
  size_t i = 0, out;
  int line = 1, pdepth = 0, bdepth = 0;
  cl->file = label;
  cl_reserve_text(cl, n * 2u + 1024u);
  while (i < n) {
    unsigned char b = (unsigned char)src[i];
    if (b == ' ' || b == '\t' || b == '\r') { i++; continue; }
    if (b == '\n') {
      if (pdepth == 0 && bdepth == 0 &&
          (cl->len == 0 || cl->toks[cl->len - 1u].kind != CT_NL)) {
        cl_push(cl, CT_NL, "\n", 1u, line);
      }
      line++;
      i++;
      continue;
    }
    if (b == ';') {
      while (i < n && src[i] != '\n') i++;
      continue;
    }
    /* Anchor U+2693 = E2 9A 93 */
    if (b == 0xE2u && i + 2u < n && (unsigned char)src[i + 1u] == 0x9Au && (unsigned char)src[i + 2u] == 0x93u) {
      i += 3u;
      while (i < n) {
        unsigned char c = (unsigned char)src[i];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
            c == '_' || c == '-' || c == '.' || c == '/' || c == '#' || c == '@') i++;
        else break;
      }
      continue;
    }
    /* UTF-8 arrow U+2192 = E2 86 92 */
    if (b == 0xE2u && i + 2u < n && (unsigned char)src[i + 1u] == 0x86u && (unsigned char)src[i + 2u] == 0x92u) {
      cl_push(cl, CT_PUNCT, src + i, 3u, line);
      i += 3u;
      continue;
    }
    /* UTF-8 multiply U+00D7 = C3 97 */
    if (b == 0xC3u && i + 1u < n && (unsigned char)src[i + 1u] == 0x97u) {
      cl_push(cl, CT_PUNCT, src + i, 2u, line);
      i += 2u;
      continue;
    }
    if (b == '"') {
      if (i + 3u <= n && src[i + 1u] == '"' && src[i + 2u] == '"') {
        size_t s0, k, slen;
        int tline = line;
        i += 3u;
        if (i < n && src[i] == '\n') { i++; line++; }
        s0 = i;
        k = i;
        while (k + 3u <= n && !(src[k] == '"' && src[k + 1u] == '"' && src[k + 2u] == '"')) {
          if (src[k] == '\n') line++;
          k++;
        }
        if (k + 3u > n) {
          if (cl->trap_errors) longjmp(cl->err_jmp, 1);
          fprintf(stderr, "%s:%d: unterminated triple string\n", label, tline);
          exit(1);
        }
        slen = k - s0;
        cl_push(cl, CT_STR, src + s0, slen, tline);
        i = k + 3u;
        continue;
      }
      {
        size_t start = cl->text_len;
        size_t slen = 0;
        i++;
        while (i < n && src[i] != '"') {
          unsigned char ch = (unsigned char)src[i];
          if (ch == '\n') {
            if (cl->trap_errors) longjmp(cl->err_jmp, 1);
            fprintf(stderr, "%s:%d: unterminated string\n", label, line);
            exit(1);
          }
          if (ch == '\\') {
            if (i + 1u >= n) {
              if (cl->trap_errors) longjmp(cl->err_jmp, 1);
              fprintf(stderr, "%s:%d: invalid escape\n", label, line);
              exit(1);
            }
            i++;
            ch = (unsigned char)src[i];
            if (ch == 'n') ch = '\n';
            else if (ch == 't') ch = '\t';
            else if (ch == '"') ch = '"';
            else if (ch == '\\') ch = '\\';
            else if (ch == 'x' && i + 2u < n && fast_is_hex((unsigned char)src[i + 1u]) &&
                     fast_is_hex((unsigned char)src[i + 2u])) {
              ch = (unsigned char)((fast_hex_val((unsigned char)src[i + 1u]) << 4) |
                                   fast_hex_val((unsigned char)src[i + 2u]));
              i += 2u;
            } else {
              if (cl->trap_errors) longjmp(cl->err_jmp, 1);
              fprintf(stderr, "%s:%d: invalid escape\n", label, line);
              exit(1);
            }
          }
          cl_reserve_text(cl, 2u);
          cl->text_arena[cl->text_len++] = (char)ch;
          slen++;
          i++;
        }
        if (i >= n || src[i] != '"') {
          if (cl->trap_errors) longjmp(cl->err_jmp, 1);
          fprintf(stderr, "%s:%d: unterminated string\n", label, line);
          exit(1);
        }
        i++;
        cl_reserve_text(cl, 1u);
        cl->text_arena[cl->text_len++] = '\0';
        if (cl->len == cl->cap) {
          size_t nc = cl->cap ? cl->cap * 2u : 512u;
          CTok *nt = (CTok *)realloc(cl->toks, nc * sizeof(CTok));
          if (!nt) exit(2);
          cl->toks = nt;
          cl->cap = nc;
        }
        cl->toks[cl->len].kind = CT_STR;
        cl->toks[cl->len].text = cl->text_arena + start;
        cl->toks[cl->len].length = slen;
        cl->toks[cl->len].line = line;
        cl->len++;
        continue;
      }
    }
    if (b == '(') { pdepth++; cl_push(cl, CT_PUNCT, "(", 1u, line); i++; continue; }
    if (b == ')') { if (pdepth > 0) pdepth--; cl_push(cl, CT_PUNCT, ")", 1u, line); i++; continue; }
    if (b == '[') { bdepth++; cl_push(cl, CT_PUNCT, "[", 1u, line); i++; continue; }
    if (b == ']') { if (bdepth > 0) bdepth--; cl_push(cl, CT_PUNCT, "]", 1u, line); i++; continue; }
    if (b == '{' || b == '}') { cl_push(cl, CT_PUNCT, src + i, 1u, line); i++; continue; }
    if (b == '%' && i + 1u < n && fast_is_ident_start((unsigned char)src[i + 1u])) {
      size_t j = i + 2u;
      while (j < n && fast_is_ident_cont((unsigned char)src[j])) j++;
      cl_push(cl, CT_SSA, src + i + 1u, j - (i + 1u), line);
      i = j;
      continue;
    }
    if (b == '@' && i + 1u < n && fast_is_ident_start((unsigned char)src[i + 1u])) {
      if (i + 6u <= n && memcmp(src + i, "@align", 6u) == 0 &&
          (i + 6u == n || !fast_is_ident_cont((unsigned char)src[i + 6u]))) {
        cl_push(cl, CT_PUNCT, "@align", 6u, line); i += 6u; continue;
      }
      if (i + 7u <= n && memcmp(src + i, "@inline", 7u) == 0 &&
          (i + 7u == n || !fast_is_ident_cont((unsigned char)src[i + 7u]))) {
        cl_push(cl, CT_PUNCT, "@inline", 7u, line); i += 7u; continue;
      }
      if (i + 5u <= n && memcmp(src + i, "@cold", 5u) == 0 &&
          (i + 5u == n || !fast_is_ident_cont((unsigned char)src[i + 5u]))) {
        cl_push(cl, CT_PUNCT, "@cold", 5u, line); i += 5u; continue;
      }
      {
        size_t j = i + 2u;
        while (j < n) {
          if (fast_is_ident_cont((unsigned char)src[j])) j++;
          else if (src[j] == '.' && j + 1u < n && fast_is_ident_start((unsigned char)src[j + 1u])) j += 2u;
          else break;
        }
        cl_push(cl, CT_SYM, src + i + 1u, j - (i + 1u), line);
        i = j;
        continue;
      }
    }
    if (b >= '0' && b <= '9') {
      if (i + 5u <= n && (memcmp(src + i, "0f32:", 5u) == 0 || memcmp(src + i, "0f64:", 5u) == 0)) {
        size_t j = i + 5u;
        while (j < n && fast_is_hex((unsigned char)src[j])) j++;
        cl_push(cl, CT_FLOAT, src + i, j - i, line);
        i = j;
        continue;
      }
      if (b == '0' && i + 1u < n && (src[i + 1u] == 'x' || src[i + 1u] == 'X')) {
        size_t j = i + 2u;
        while (j < n && (fast_is_hex((unsigned char)src[j]) || src[j] == '_')) j++;
        cl_push(cl, CT_INT, src + i, j - i, line);
        i = j;
        continue;
      }
      {
        size_t j = i + 1u;
        while (j < n && ((src[j] >= '0' && src[j] <= '9') || src[j] == '_')) j++;
        if (j + 1u < n && src[j] == '.' && src[j + 1u] >= '0' && src[j + 1u] <= '9') {
          j += 2u;
          while (j < n && ((src[j] >= '0' && src[j] <= '9') || src[j] == '_')) j++;
          if (j < n && (src[j] == 'e' || src[j] == 'E')) {
            j++;
            if (j < n && (src[j] == '+' || src[j] == '-')) j++;
            while (j < n && src[j] >= '0' && src[j] <= '9') j++;
          }
          cl_push(cl, CT_FLOAT, src + i, j - i, line);
        } else {
          cl_push(cl, CT_INT, src + i, j - i, line);
        }
        i = j;
        continue;
      }
    }
    if (fast_is_ident_start(b)) {
      size_t j = i + 1u;
      while (j < n && fast_is_ident_cont((unsigned char)src[j])) j++;
      cl_push(cl, CT_IDENT, src + i, j - i, line);
      i = j;
      continue;
    }
    /* Single-byte operator/punctuation */
    cl_push(cl, CT_PUNCT, src + i, 1u, line);
    i++;
  }
  /* Pack dotted opcodes (e.g. fhw.add, atomic.load) and signed literals (-N) */
  out = 0;
  for (i = 0; i < cl->len; i++) {
    if (cl->toks[i].kind == CT_IDENT && i + 2u < cl->len &&
        cl->toks[i + 1u].kind == CT_PUNCT && cl->toks[i + 1u].length == 1u &&
        cl->toks[i + 1u].text[0] == '.' && cl->toks[i + 2u].kind == CT_IDENT) {
      size_t end_i = i + 2u, total_len = cl->toks[i].length + 1u + cl->toks[i + 2u].length;
      size_t k, pos_w = 0;
      char *joined;
      int ln = cl->toks[i].line;
      while (end_i + 2u < cl->len && cl->toks[end_i + 1u].kind == CT_PUNCT &&
             cl->toks[end_i + 1u].length == 1u && cl->toks[end_i + 1u].text[0] == '.' &&
             cl->toks[end_i + 2u].kind == CT_IDENT) {
        end_i += 2u;
        total_len += 1u + cl->toks[end_i].length;
      }
      cl_reserve_text(cl, total_len + 1u);
      joined = cl->text_arena + cl->text_len;
      for (k = i; k <= end_i; k += 2u) {
        if (k > i) joined[pos_w++] = '.';
        memcpy(joined + pos_w, cl->toks[k].text, cl->toks[k].length);
        pos_w += cl->toks[k].length;
      }
      joined[pos_w] = '\0';
      cl->text_len += total_len + 1u;
      cl->toks[out].kind = CT_IDENT;
      cl->toks[out].text = joined;
      cl->toks[out].length = total_len;
      cl->toks[out].line = ln;
      out++;
      i = end_i;
    } else if (cl->toks[i].kind == CT_PUNCT && cl->toks[i].length == 1u &&
               cl->toks[i].text[0] == '-' && i + 1u < cl->len &&
               (cl->toks[i + 1u].kind == CT_INT || cl->toks[i + 1u].kind == CT_FLOAT)) {
      size_t nlen = cl->toks[i + 1u].length;
      CTokKind nk = cl->toks[i + 1u].kind;
      int ln = cl->toks[i].line;
      char *joined;
      cl_reserve_text(cl, nlen + 2u);
      joined = cl->text_arena + cl->text_len;
      joined[0] = '-';
      memcpy(joined + 1u, cl->toks[i + 1u].text, nlen + 1u);
      cl->text_len += nlen + 2u;
      cl->toks[out].kind = nk;
      cl->toks[out].text = joined;
      cl->toks[out].length = nlen + 1u;
      cl->toks[out].line = ln;
      out++;
      i++;
    } else {
      cl->toks[out++] = cl->toks[i];
    }
  }
  cl->len = out;
}
#endif /* LEM_FAST_DRIVER */

LDRV_API void lex_core_buf(const char *src, size_t n, const char *label, CoreLex *cl) {
#ifdef LEM_FAST_DRIVER
  lex_core_fast_buf(src, n, label, cl);
#elif defined(LEM_CORE_TABLES)
  int accepted = 0;
  LemNativeFlatTokens flat;
  size_t i, out, dense = 0;
  cl->file = label;
  if (!lem_native_core_frontend_flat(src, n, &accepted, &cl->native, &flat)) {
    if (cl->trap_errors) longjmp(cl->err_jmp, 1);
    fprintf(stderr, "%s: invalid token spelling\n", label);
    exit(1);
  }
  if (!accepted) {
    free(flat.tags); free(flat.text); free(flat.spans);
    if (cl->trap_errors) longjmp(cl->err_jmp, 1);
    fprintf(stderr, "lemmy0: syntax rejected by lemmyi grammar in %s\n", label);
    exit(1);
  }
  cl_reserve_text(cl, flat.text_cap + flat.count + 1024u);
  for (i = 0; i < flat.count; i++) {
    uint8_t tag = flat.tags[i];
    uint64_t line = lem_native_table_word((const uint8_t *)flat.spans, i * 5u + 2u);
    uint64_t offset = lem_native_table_word((const uint8_t *)flat.spans, i * 5u + 3u);
    uint64_t size = lem_native_table_word((const uint8_t *)flat.spans, i * 5u + 4u);
    size_t skip = 0;
    CTokKind ck = CT_PUNCT;
    if (tag == 11u) continue; /* TokKind.Anchor */
    if (offset > flat.text_cap || size > flat.text_cap - offset) {
      free(flat.tags); free(flat.text); free(flat.spans);
      fprintf(stderr, "lemmy0: invalid native lexer span\n");
      exit(2);
    }
    if (tag == 0u) ck = CT_IDENT;
    else if (tag == 1u) { ck = CT_SSA; skip = 1u; }
    else if (tag == 2u) { ck = CT_SYM; skip = 1u; }
    else if (tag == 6u) ck = CT_INT;
    else if (tag == 7u) ck = CT_FLOAT;
    else if (tag == 8u) ck = CT_STR;
    else if (tag == 12u) ck = CT_NL;
    cl_push(cl, ck, (const char *)(flat.text + (size_t)offset + skip),
            (size_t)size - skip, (int)line);
    cl->toks[cl->len - 1u].dense_begin = dense;
    if (ck != CT_NL) dense++;
    cl->toks[cl->len - 1u].dense_end = dense;
  }
  free(flat.tags); free(flat.text); free(flat.spans);
  out = 0;
  for (i = 0; i < cl->len; i++) {
    if (cl->toks[i].kind == CT_IDENT && i + 2u < cl->len &&
        cl->toks[i + 1u].kind == CT_PUNCT && cl->toks[i + 1u].length == 1u &&
        cl->toks[i + 1u].text[0] == '.' && cl->toks[i + 2u].kind == CT_IDENT) {
      size_t end_i = i + 2u, total_len = cl->toks[i].length + 1u + cl->toks[i + 2u].length;
      size_t k, pos_w = 0;
      char *joined;
      int ln = cl->toks[i].line;
      size_t db = cl->toks[i].dense_begin, de;
      while (end_i + 2u < cl->len && cl->toks[end_i + 1u].kind == CT_PUNCT &&
             cl->toks[end_i + 1u].length == 1u && cl->toks[end_i + 1u].text[0] == '.' &&
             cl->toks[end_i + 2u].kind == CT_IDENT) {
        end_i += 2u;
        total_len += 1u + cl->toks[end_i].length;
      }
      de = cl->toks[end_i].dense_end;
      cl_reserve_text(cl, total_len + 1u);
      joined = cl->text_arena + cl->text_len;
      for (k = i; k <= end_i; k += 2u) {
        if (k > i) joined[pos_w++] = '.';
        memcpy(joined + pos_w, cl->toks[k].text, cl->toks[k].length);
        pos_w += cl->toks[k].length;
      }
      joined[pos_w] = '\0';
      cl->text_len += total_len + 1u;
      cl->toks[out].kind = CT_IDENT;
      cl->toks[out].text = joined;
      cl->toks[out].length = total_len;
      cl->toks[out].line = ln;
      cl->toks[out].dense_begin = db;
      cl->toks[out].dense_end = de;
      out++;
      i = end_i;
    } else if (cl->toks[i].kind == CT_PUNCT && cl->toks[i].length == 1u &&
               cl->toks[i].text[0] == '-' && i + 1u < cl->len &&
               (cl->toks[i + 1u].kind == CT_INT || cl->toks[i + 1u].kind == CT_FLOAT)) {
      size_t nlen = cl->toks[i + 1u].length;
      CTokKind nk = cl->toks[i + 1u].kind;
      int ln = cl->toks[i].line;
      size_t db = cl->toks[i].dense_begin, de = cl->toks[i + 1u].dense_end;
      char *joined;
      cl_reserve_text(cl, nlen + 2u);
      joined = cl->text_arena + cl->text_len;
      joined[0] = '-';
      memcpy(joined + 1u, cl->toks[i + 1u].text, nlen + 1u);
      cl->text_len += nlen + 2u;
      cl->toks[out].kind = nk;
      cl->toks[out].text = joined;
      cl->toks[out].length = nlen + 1u;
      cl->toks[out].line = ln;
      cl->toks[out].dense_begin = db;
      cl->toks[out].dense_end = de;
      out++;
      i++;
    } else {
      cl->toks[out++] = cl->toks[i];
    }
  }
  cl->len = out;
  core_table_types(cl);
#else
  LemArenaMark mark = lem_arena_mark();
  int accepted;
  LemVal parsed, toks;
  size_t i, out;
  parsed = bootstrap_core_frontend(src, n, &accepted);
  cl->file = label;
  if (strcmp(lem_sym_str(parsed.v.en->var_sym), "some") != 0) {
    lem_arena_reset(mark);
    if (cl->trap_errors) longjmp(cl->err_jmp, 1);
    fprintf(stderr, "%s: invalid token spelling\n", label);
    exit(1);
  }
  toks = parsed.v.en->args[0];
  if (!accepted) {
    lem_arena_reset(mark);
    if (cl->trap_errors) longjmp(cl->err_jmp, 1);
    fprintf(stderr, "lemmy0: syntax rejected by lemmyi grammar in %s\n", label);
    exit(1);
  }
  cl_reserve_text(cl, n * 2u + 1024u);
  for (i = 0; i < toks.v.seq->len; i++) {
    LemVal t = toks.v.seq->items[i];
    LemVal kind = lem_rec_get(t, lem_intern_sym("kind"));
    LemVal text = lem_rec_get(t, lem_intern_sym("text"));
    const char *name = lem_sym_str(kind.v.en->var_sym);
    size_t j, skip = 0, len = text.v.seq->len;
    int line = (int)lem_big_to_u64(lem_rec_get(t, lem_intern_sym("line")).v.big);
    CTokKind ck = CT_PUNCT;
    char *spelling;
    if (strcmp(name, "TokKind.Anchor") == 0) continue;
    if (strcmp(name, "TokKind.Ident") == 0) ck = CT_IDENT;
    else if (strcmp(name, "TokKind.SsaName") == 0) { ck = CT_SSA; skip = 1; }
    else if (strcmp(name, "TokKind.SymName") == 0) { ck = CT_SYM; skip = 1; }
    else if (strcmp(name, "TokKind.IntLit") == 0) ck = CT_INT;
    else if (strcmp(name, "TokKind.FloatLit") == 0) ck = CT_FLOAT;
    else if (strcmp(name, "TokKind.StrLit") == 0) ck = CT_STR;
    else if (strcmp(name, "TokKind.Newline") == 0) ck = CT_NL;
    spelling = (char *)malloc(len + 1u);
    if (!spelling) exit(2);
    for (j = skip; j < len; j++) spelling[j - skip] = (char)lem_big_to_u64(text.v.seq->items[j].v.big);
    cl_push(cl, ck, spelling, len - skip, line);
    free(spelling);
  }
  lem_arena_reset(mark);
  out = 0;
  for (i = 0; i < cl->len; i++) {
    if (cl->toks[i].kind == CT_IDENT && i + 2u < cl->len &&
        cl->toks[i + 1u].kind == CT_PUNCT && cl->toks[i + 1u].length == 1u &&
        cl->toks[i + 1u].text[0] == '.' && cl->toks[i + 2u].kind == CT_IDENT) {
      size_t end_i = i + 2u, total_len = cl->toks[i].length + 1u + cl->toks[i + 2u].length;
      size_t k, pos_w = 0;
      char *joined;
      int ln = cl->toks[i].line;
      while (end_i + 2u < cl->len && cl->toks[end_i + 1u].kind == CT_PUNCT &&
             cl->toks[end_i + 1u].length == 1u && cl->toks[end_i + 1u].text[0] == '.' &&
             cl->toks[end_i + 2u].kind == CT_IDENT) {
        end_i += 2u;
        total_len += 1u + cl->toks[end_i].length;
      }
      cl_reserve_text(cl, total_len + 1u);
      joined = cl->text_arena + cl->text_len;
      for (k = i; k <= end_i; k += 2u) {
        if (k > i) joined[pos_w++] = '.';
        memcpy(joined + pos_w, cl->toks[k].text, cl->toks[k].length);
        pos_w += cl->toks[k].length;
      }
      joined[pos_w] = '\0';
      cl->text_len += total_len + 1u;
      cl->toks[out].kind = CT_IDENT;
      cl->toks[out].text = joined;
      cl->toks[out].length = total_len;
      cl->toks[out].line = ln;
      out++;
      i = end_i;
    } else if (cl->toks[i].kind == CT_PUNCT && cl->toks[i].length == 1u &&
               cl->toks[i].text[0] == '-' && i + 1u < cl->len &&
               (cl->toks[i + 1u].kind == CT_INT || cl->toks[i + 1u].kind == CT_FLOAT)) {
      size_t nlen = cl->toks[i + 1u].length;
      CTokKind nk = cl->toks[i + 1u].kind;
      int ln = cl->toks[i].line;
      char *joined;
      cl_reserve_text(cl, nlen + 2u);
      joined = cl->text_arena + cl->text_len;
      joined[0] = '-';
      memcpy(joined + 1u, cl->toks[i + 1u].text, nlen + 1u);
      cl->text_len += nlen + 2u;
      cl->toks[out].kind = nk;
      cl->toks[out].text = joined;
      cl->toks[out].length = nlen + 1u;
      cl->toks[out].line = ln;
      out++;
      i++;
    } else {
      cl->toks[out++] = cl->toks[i];
    }
  }
  cl->len = out;
#endif
}

LDRV_API void lex_core_file(const char *path, CoreLex *cl) {
  FILE *fp = fopen(path, "rb");
  char *src;
  long fsz;
  size_t n;
  memset(cl, 0, sizeof(*cl));
  if (!fp) {
    fprintf(stderr, "lemmy0: cannot open %s\n", path);
    exit(1);
  }
  fseek(fp, 0, SEEK_END);
  fsz = ftell(fp);
  fseek(fp, 0, SEEK_SET);
  src = (char *)malloc((size_t)fsz + 1u);
  if (!src) exit(2);
  n = fread(src, 1u, (size_t)fsz, fp);
  fclose(fp);
  lex_core_buf(src, n, path, cl);
  free(src);
}
#else
extern void sig_index_build(SigIndex *idx, const SigEntry *sigs, size_t count);
extern const SigEntry *sig_index_find(const SigIndex *idx, const SigEntry *sigs, size_t count, const char *name);
extern void free_core_lex(CoreLex *cl);
extern void lex_core_buf(const char *src, size_t n, const char *label, CoreLex *cl);
extern void lex_core_file(const char *path, CoreLex *cl);
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 1 */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 5
static CTok cl_eof = { .kind = CT_EOF, .text = "" };

LDRV_API const CTok *cl_cur(const CoreLex *cl) {
  return (cl->pos < cl->len) ? &cl->toks[cl->pos] : &cl_eof;
}

LDRV_API void cl_skip_nl(CoreLex *cl) {
  while (cl->pos < cl->len && cl->toks[cl->pos].kind == CT_NL) cl->pos++;
}

LDRV_API void cl_err(CoreLex *cl, const char *msg) {
  const CTok *t = cl_cur(cl);
  if (cl->trap_errors) {
    longjmp(cl->err_jmp, 1);
  }
  fprintf(stderr, "%s:%d: .core parse error near '%s': %s\n", cl->file, t->line, t->text, msg);
  exit(1);
}

#ifndef LEM_CORE_TABLES
LDRV_API int cl_is(const CoreLex *cl, const char *s) {
  const CTok *t = cl_cur(cl);
  return t->kind != CT_EOF && t->kind != CT_STR && t->kind != CT_SSA &&
         t->kind != CT_SYM && strcmp(t->text, s) == 0;
}

LDRV_API int cl_eat(CoreLex *cl, const char *s) {
  if (cl_is(cl, s)) { cl->pos++; return 1; }
  return 0;
}

LDRV_API void cl_expect(CoreLex *cl, const char *s) {
  if (!cl_eat(cl, s)) {
    char m[128];
    snprintf(m, sizeof(m), "expected '%s'", s);
    cl_err(cl, m);
  }
}
#endif

/* Geometric arena vectors for source-length parameter and operand lists. */
LDRV_API void *core_grow(void *items, size_t count, size_t item_size) {
  size_t capacity;
  void *grown;
  if (!count && items) return items;
  if (count && (count < 16u || (count & (count - 1u)))) return items;
  if (count > SIZE_MAX / 2u / item_size) {
    fprintf(stderr, "lemmy0: source list too large\n"); exit(1);
  }
  capacity = count ? count * 2u : 16u;
  grown = lem_alloc(capacity * item_size);
  memset(grown, 0, capacity * item_size);
  if (count) memcpy(grown, items, count * item_size);
  return grown;
}

#ifdef LEM_CORE_TABLES
/* Convert indexed nodes to the existing validator ABI. Syntax, child links,
   alignment positions and ABI markers are supplied by compiled Lemmy.
   Children have larger IDs: a reverse pass builds values without recursion. */
static LemVal core_type_list(CoreLex *cl, size_t first, size_t stop, int fields) {
  size_t id, n = 0, at = 0;
  LemVal list;
  for (id = first; id != stop; id = (size_t)lem_native_type_field(&cl->native, id, 2u)) n++;
  list = lem_mk_list(n, NULL);
  for (id = first; id != stop; id = (size_t)lem_native_type_field(&cl->native, id, 2u)) {
    LemVal value = cl->type_values[id];
    if (fields) {
      static const char *const names[2] = { "ty", "align_override" };
      size_t align = (size_t)lem_native_type_field(&cl->native, id, 4u);
      LemVal pair[2];
      pair[0] = value;
      pair[1] = align == cl->native.count ? lem_mk_u64(0) :
        lem_mk_int_str(cl->toks[cl->dense_tokens[align]].text);
      value = mk_rec_pairs("FieldType", 2, names, pair);
    }
    list.v.seq->items[at++] = value;
  }
  return list;
}

static void core_table_types(CoreLex *cl) {
  static const char *const names[] = {
    "", "CoreType.I1", "CoreType.I8", "CoreType.I16", "CoreType.I32",
    "CoreType.I64", "CoreType.I128", "CoreType.IPtr", "CoreType.F32",
    "CoreType.F64", "CoreType.Ptr", "CoreType.Array", "CoreType.Vec",
    "CoreType.Struct", "CoreType.PackedStruct", "CoreType.FnPtr"
  };
  size_t count = cl->native.count, i, id;
  cl->dense_tokens = lem_alloc((count + 1u) * sizeof(size_t));
  cl->dense_ends = lem_alloc((count + 1u) * sizeof(size_t));
  cl->type_values = lem_alloc((count + 1u) * sizeof(LemVal));
  for (i = 0; i < cl->len; i++) {
    const CTok *t = &cl->toks[i];
    if (t->kind == CT_NL) continue;
    for (id = t->dense_begin; id < t->dense_end; id++) cl->dense_tokens[id] = i;
    cl->dense_ends[t->dense_end] = i + 1u;
  }
  for (id = count; id > 0;) {
    unsigned tag = cl->native.type_tags[--id];
    size_t row[7], field;
    LemVal args[3];
    size_t nargs = 0;
    if (!tag) continue;
    for (field = 0; field < 7u; field++)
      row[field] = (size_t)lem_native_type_field(&cl->native, id, field);
    if (tag == 11u || tag == 12u) {
      args[0] = lem_mk_int_str(cl->toks[cl->dense_tokens[row[3]]].text);
      args[1] = cl->type_values[row[1]];
      nargs = 2;
    } else if (tag == 13u || tag == 14u) {
      args[0] = core_type_list(cl, (size_t)row[1], count, tag == 13u);
      nargs = 1;
    } else if (tag == 15u) {
      args[0] = lem_mk_bool(row[6] != count);
      args[1] = core_type_list(cl, (size_t)row[1], (size_t)row[5], 0);
      args[2] = core_type_list(cl, (size_t)row[5], count, 0);
      nargs = 3;
    }
    cl->type_values[id] = lem_mk_enum(lem_intern_sym(names[tag]), nargs, args);
  }
}

#else
LDRV_API LemVal parse_core_type(CoreLex *cl) {
  const CTok *t = cl_cur(cl);
  if (cl_eat(cl, "i1")) return lem_mk_enum(lem_intern_sym("CoreType.I1"), 0, NULL);
  if (cl_eat(cl, "i8")) return lem_mk_enum(lem_intern_sym("CoreType.I8"), 0, NULL);
  if (cl_eat(cl, "i16")) return lem_mk_enum(lem_intern_sym("CoreType.I16"), 0, NULL);
  if (cl_eat(cl, "i32")) return lem_mk_enum(lem_intern_sym("CoreType.I32"), 0, NULL);
  if (cl_eat(cl, "i64")) return lem_mk_enum(lem_intern_sym("CoreType.I64"), 0, NULL);
  if (cl_eat(cl, "i128")) return lem_mk_enum(lem_intern_sym("CoreType.I128"), 0, NULL);
  if (cl_eat(cl, "iptr")) return lem_mk_enum(lem_intern_sym("CoreType.IPtr"), 0, NULL);
  if (cl_eat(cl, "f32")) return lem_mk_enum(lem_intern_sym("CoreType.F32"), 0, NULL);
  if (cl_eat(cl, "f64")) return lem_mk_enum(lem_intern_sym("CoreType.F64"), 0, NULL);
  if (cl_eat(cl, "ptr")) return lem_mk_enum(lem_intern_sym("CoreType.Ptr"), 0, NULL);
  if (cl_eat(cl, "fnptr")) {
    int is_c = 0;
    LemVal *ps = NULL, *rs = NULL, args[3];
    size_t np = 0, nr = 0;
    if (cl_cur(cl)->kind == CT_STR && strcmp(cl_cur(cl)->text, "C") == 0) {
      is_c = 1;
      cl->pos++;
    }
    cl_expect(cl, "(");
    while (!cl_is(cl, ")") && cl_cur(cl)->kind != CT_EOF) {
      CORE_APPEND(ps, np, parse_core_type(cl));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, ")");
    cl_expect(cl, "→");
    cl_expect(cl, "(");
    while (!cl_is(cl, ")") && cl_cur(cl)->kind != CT_EOF) {
      CORE_APPEND(rs, nr, parse_core_type(cl));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, ")");
    args[0] = lem_mk_bool(is_c);
    args[1] = lem_mk_list(np, ps);
    args[2] = lem_mk_list(nr, rs);
    return lem_mk_enum(lem_intern_sym("CoreType.FnPtr"), 3, args);
  }
  if (cl_eat(cl, "⟨")) {
    LemVal args[2];
    if (cl_cur(cl)->kind != CT_INT) cl_err(cl, "expected lane count");
    args[0] = lem_mk_int_str(cl_cur(cl)->text);
    cl->pos++;
    cl_expect(cl, "×");
    args[1] = parse_core_type(cl);
    cl_expect(cl, "⟩");
    return lem_mk_enum(lem_intern_sym("CoreType.Vec"), 2, args);
  }
  if (cl_eat(cl, "[")) {
    LemVal args[2];
    if (cl_cur(cl)->kind != CT_INT) cl_err(cl, "expected array length");
    args[0] = lem_mk_int_str(cl_cur(cl)->text);
    cl->pos++;
    cl_expect(cl, "×");
    args[1] = parse_core_type(cl);
    cl_expect(cl, "]");
    return lem_mk_enum(lem_intern_sym("CoreType.Array"), 2, args);
  }
  if (cl_eat(cl, "packed")) {
    LemVal *fs = NULL, lst;
    size_t nf = 0;
    cl_expect(cl, "{");
    while (!cl_is(cl, "}") && cl_cur(cl)->kind != CT_EOF) {
      CORE_APPEND(fs, nf, parse_core_type(cl));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, "}");
    lst = lem_mk_list(nf, fs);
    return lem_mk_enum(lem_intern_sym("CoreType.PackedStruct"), 1, &lst);
  }
  if (cl_eat(cl, "{")) {
    static const char *const fn[2] = { "ty", "align_override" };
    LemVal *fs = NULL, lst;
    size_t nf = 0;
    while (!cl_is(cl, "}") && cl_cur(cl)->kind != CT_EOF) {
      LemVal fv[2];
      fv[0] = parse_core_type(cl);
      fv[1] = lem_mk_u64(0);
      if (cl_eat(cl, "@align")) {
        cl_expect(cl, "(");
        fv[1] = lem_mk_int_str(cl_cur(cl)->text);
        cl->pos++;
        cl_expect(cl, ")");
      }
      CORE_APPEND(fs, nf, mk_rec_pairs("FieldType", 2, fn, fv));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, "}");
    lst = lem_mk_list(nf, fs);
    return lem_mk_enum(lem_intern_sym("CoreType.Struct"), 1, &lst);
  }
  (void)t;
  cl_err(cl, "expected Core IR type");
  return lem_mk_unit();
}

#endif

#ifndef LEM_CORE_TABLES
LDRV_API LemVal parse_vector_type(CoreLex *cl) {
  LemVal ty = parse_core_type(cl);
  if (strcmp(lem_sym_str(ty.v.en->var_sym), "CoreType.Vec") != 0)
    cl_err(cl, "expected vector type");
  return ty;
}

#endif

/* These annotations are absent from the compact Bitpack/Bitunpack AST.
   Check them before discarding them; SSA operands do not carry source types. */
LDRV_API LemVal bit_vector_lanes(CoreLex *cl, LemVal type) {
  if (strcmp(lem_sym_str(type.v.en->var_sym), "CoreType.Vec") != 0 ||
      strcmp(lem_sym_str(type.v.en->args[1].v.en->var_sym), "CoreType.I1") != 0)
    cl_err(cl, "expected vector of i1");
  return type.v.en->args[0];
}

LDRV_API LemVal bitunpack_lanes(CoreLex *cl, uint64_t width, LemVal source, LemVal dest) {
  LemVal lanes = bit_vector_lanes(cl, dest);
  LemVal bits = lem_fn_scalar_bit_width(lem_mk_u64(width), source);
  if (!lem_fn_is_int_scalar(lem_mk_u64(width), source).v.b ||
      !lem_val_eq(bits, lem_mk_some(lanes)))
    cl_err(cl, "bitunpack source width differs from destination lane count");
  return lanes;
}

LDRV_API LemVal make_int_val_checked(CoreLex *cl, uint64_t w, LemVal ty, const char *lit_str) {
  const char *vn = lem_sym_str(ty.v.en->var_sym);
  uint64_t bw = 0;
  LemVal args[2];

  if (strcmp(vn, "CoreType.IPtr") == 0) bw = w;
  else if (strcmp(vn, "CoreType.I64") == 0) bw = 64;
  else if (strcmp(vn, "CoreType.I32") == 0) bw = 32;
  else if (strcmp(vn, "CoreType.I8") == 0) bw = 8;
  else if (strcmp(vn, "CoreType.I16") == 0) bw = 16;
  else if (strcmp(vn, "CoreType.I1") == 0) bw = 1;
  else if (strcmp(vn, "CoreType.I128") == 0) bw = 128;
  else {
    LemVal rty = lem_fn_resolve_type(lem_mk_u64(w), ty);
    vn = lem_sym_str(rty.v.en->var_sym);
    if (strcmp(vn, "CoreType.I1") == 0) bw = 1;
    else if (strcmp(vn, "CoreType.I8") == 0) bw = 8;
    else if (strcmp(vn, "CoreType.I16") == 0) bw = 16;
    else if (strcmp(vn, "CoreType.I32") == 0) bw = 32;
    else if (strcmp(vn, "CoreType.I64") == 0) bw = 64;
    else if (strcmp(vn, "CoreType.I128") == 0) bw = 128;
    else cl_err(cl, "integer literal requires integer type");
  }

  /* Fast exact C99 uint64_t path for bw <= 64 (avoids BigInt pow2/wrap_bits per literal). */
  if (bw <= 64u && lit_str[0] != '\0') {
    int neg = (lit_str[0] == '-');
    const char *p = neg ? (lit_str + 1) : lit_str;
    int base = (p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) ? 16 : 10;
    if (base == 16) p += 2;
    if (p[0] >= '0' && p[0] <= 'z') {
      char *end = NULL;
      unsigned long long mag;
      errno = 0;
      mag = strtoull(p, &end, base);
      if (errno == 0 && end && *end == '\0') {
        uint64_t m = (uint64_t)mag;
        if (bw == 1u) {
          if ((!neg && m <= 1u) || (neg && m == 0u)) {
            args[0] = lem_mk_u64(1u);
            args[1] = lem_mk_u64(m);
            return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
          }
        } else if (!neg) {
          if (bw == 64u || m < (UINT64_C(1) << bw)) {
            args[0] = lem_mk_u64(bw);
            args[1] = lem_mk_u64(m);
            return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
          }
        } else {
          uint64_t smin_mag = UINT64_C(1) << (bw - 1u);
          if (m <= smin_mag) {
            uint64_t uval = (m == 0u) ? 0ULL
              : (bw == 64u ? (uint64_t)(0ULL - m)
                           : (((UINT64_C(1) << bw) - m) & ((UINT64_C(1) << bw) - 1u)));
            args[0] = lem_mk_u64(bw);
            args[1] = lem_mk_u64(uval);
            return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
          }
        }
      }
    }
  }

  {
    LemBig *z = lem_big_from_str(lit_str);
    /* §1.3 rule 3: i1 literal in {0, 1}; for N >= 8, -2^(N-1) <= lit < 2^N */
    if (bw == 1) {
      if (lem_big_cmp(z, lem_big_zero()) < 0 || lem_big_cmp(z, lem_big_from_u64(1)) > 0) {
        args[0] = lem_mk_u64(1);
        args[1] = lem_mk_u64(2);
        return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
      }
    } else {
      LemBig *lo = lem_fn_s_min(lem_mk_u64(bw)).v.big;
      LemBig *hi = lem_fn_pow2(lem_mk_u64(bw)).v.big;
      if (lem_big_cmp(z, lo) < 0 || lem_big_cmp(z, hi) >= 0) {
        args[0] = lem_mk_u64(bw);
        args[1] = lem_mk_big(hi); /* invalid uval == 2^bw -> check_program returns false! */
        return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
      }
    }
    args[0] = lem_mk_u64(bw);
    args[1] = lem_fn_wrap_bits(lem_mk_u64(bw), lem_mk_big(z));
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
  }
}

LDRV_API LemVal make_float_val(CoreLex *cl, uint64_t w, LemVal ty, const char *lit_str) {
  LemVal rty = lem_fn_resolve_type(lem_mk_u64(w), ty);
  const char *vn = lem_sym_str(rty.v.en->var_sym);
  LemVal args[2];
  if (strncmp(lit_str, "0f32:", 5) == 0) {
    uint32_t bits = (uint32_t)strtoul(lit_str + 5, NULL, 16);
    args[0] = lem_mk_u64(32);
    args[1] = lem_mk_u64((uint64_t)bits);
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
  }
  if (strncmp(lit_str, "0f64:", 5) == 0) {
    uint64_t bits = (uint64_t)strtoull(lit_str + 5, NULL, 16);
    args[0] = lem_mk_u64(64);
    args[1] = lem_mk_u64(bits);
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
  }
  if (strcmp(vn, "CoreType.F32") == 0) {
    float fv = strtof(lit_str, NULL);
    uint32_t bits = 0;
    memcpy(&bits, &fv, sizeof(bits));
    args[0] = lem_mk_u64(32);
    args[1] = lem_mk_u64((uint64_t)bits);
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
  }
  if (strcmp(vn, "CoreType.F64") == 0) {
    double dv = strtod(lit_str, NULL);
    uint64_t bits = 0;
    memcpy(&bits, &dv, sizeof(bits));
    args[0] = lem_mk_u64(64);
    args[1] = lem_mk_u64(bits);
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
  }
  cl_err(cl, "float literal requires f32 or f64 type");
  return lem_mk_unit();
}

#ifdef LEM_CORE_TABLES
/* Expected types and relocation offsets flow down the indexed tree; values
   flow back up. This stack is reused by every initializer in the source.
   Delimiters, children, literal positions and endpoints come from Lemmy. */
struct CoreInitFrame {
  LemVal type, fields, offsets, values;
  size_t child, index;
  uint64_t offset, stride;
  int ordinary;
};

static void core_init_child(const CoreInitFrame *frame, LemVal *ty, uint64_t *offset) {
  *ty = frame->type;
  *offset = frame->offset + frame->index * frame->stride;
  if (frame->index < frame->fields.v.seq->len) {
    LemVal field = frame->fields.v.seq->items[frame->index];
    *ty = frame->ordinary ? lem_rec_get(field, lem_intern_sym("ty")) : field;
  }
  if (frame->index < frame->offsets.v.seq->len) {
    *offset = frame->offset + lem_big_to_u64(frame->offsets.v.seq->items[frame->index].v.big);
  }
}

LDRV_API LemVal parse_init_val(CoreLex *cl, uint64_t w, LemVal ty, int allow_sym,
                             uint64_t cur_off, LemVal **sym_refs, size_t *nsym_refs) {
  size_t id, after, depth = 0, count = cl->native.count;
  if (cl_cur(cl)->kind == CT_EOF || cl_cur(cl)->kind == CT_NL)
    cl_err(cl, "expected initializer constant");
  id = cl_cur(cl)->dense_begin;
  if (!cl->native.init_tags[id]) cl_err(cl, "expected initializer constant");
  after = cl->dense_ends[lem_native_init_field(&cl->native, id, 0u)];
  if (!allow_sym && !lem_native_init_field(&cl->native, id, 4u))
    cl_err(cl, "@sym not allowed in const_init (use addr @sym)");
  for (;;) {
    unsigned tag = cl->native.init_tags[id];
    LemVal value;
    cl->pos = cl->dense_tokens[id];
    if (tag >= 11u) {
      CoreInitFrame frame;
      LemVal rty = ty;
      const char *name = lem_sym_str(rty.v.en->var_sym);
      size_t child, n = 0;
      int relocations = !lem_native_init_field(&cl->native, id, 4u);
      frame.type = ty;
      frame.fields = lem_mk_list(0u, NULL);
      frame.offsets = frame.fields;
      frame.offset = cur_off;
      frame.stride = 0;
      frame.index = 0;
      frame.ordinary = strcmp(name, "CoreType.Struct") == 0;
      if (tag == 11u && (frame.ordinary || strcmp(name, "CoreType.PackedStruct") == 0)) {
        frame.fields = rty.v.en->args[0];
        if (relocations) {
          LemVal layout = frame.ordinary
            ? lem_fn_struct_layout_walk(lem_mk_u64(w), frame.fields, lem_mk_u64(0), frame.offsets)
            : lem_fn_packed_offsets_walk(lem_mk_u64(w), frame.fields, lem_mk_u64(0), frame.offsets);
          frame.offsets = lem_tuple_proj(layout, 1);
        }
      } else if (tag == 12u || tag == 13u) {
        const char *expected = tag == 12u ? "CoreType.Array" : "CoreType.Vec";
        if (strcmp(name, expected) == 0) frame.type = rty.v.en->args[1];
        if (relocations) frame.stride = lem_big_to_u64((tag == 12u
          ? lem_fn_type_stride(lem_mk_u64(w), frame.type)
          : lem_fn_type_size(lem_mk_u64(w), frame.type)).v.big);
      }
      frame.child = (size_t)lem_native_init_field(&cl->native, id, 1u);
      for (child = frame.child; child != count;
           child = (size_t)lem_native_init_field(&cl->native, child, 2u)) n++;
      frame.values = lem_mk_list(n, NULL);
      if (depth == cl->init_capacity) {
        size_t capacity = cl->init_capacity ? cl->init_capacity * 2u : 16u;
        CoreInitFrame *grown;
        if (capacity < cl->init_capacity || capacity > SIZE_MAX / sizeof(*grown))
          cl_err(cl, "initializer stack too large");
        grown = lem_alloc(capacity * sizeof(*grown));
        if (depth) memcpy(grown, cl->init_frames, depth * sizeof(*grown));
        cl->init_frames = grown;
        cl->init_capacity = capacity;
      }
      cl->init_frames[depth++] = frame;
      id = frame.child;
      core_init_child(&frame, &ty, &cur_off);
      continue;
    }
    if (tag == 1u) value = lem_fn_zero_val_of_type(lem_mk_u64(w), ty);
    else if (tag >= 2u && tag <= 4u) {
      LemVal args[2];
      args[0] = lem_mk_u64(tag == 2u ? w : 1u);
      args[1] = lem_mk_u64(tag == 3u ? 1u : 0u);
      value = lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
    } else {
      size_t literal = (size_t)lem_native_init_field(&cl->native, id, 3u);
      const CTok *token = &cl->toks[cl->dense_tokens[literal]];
      if (tag == 5u || tag == 6u) value = make_int_val_checked(cl, w, ty, token->text);
      else if (tag == 7u || tag == 8u) value = make_float_val(cl, w, ty, token->text);
      else if (tag == 9u) {
        size_t i;
        LemVal list = lem_mk_list(token->length, NULL);
        for (i = 0; i < token->length; i++) {
          LemVal args[2];
          args[0] = lem_mk_u64(8);
          args[1] = lem_mk_u64((unsigned char)token->text[i]);
          list.v.seq->items[i] = lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
        }
        value = lem_mk_enum(lem_intern_sym("Val.Agg"), 1, &list);
      } else {
        LemVal pair[2], args[2];
        if (tag != 10u || !allow_sym) cl_err(cl, "expected initializer constant");
        pair[0] = lem_mk_u64(cur_off);
        pair[1] = lem_mk_sym(token->text);
        CORE_APPEND(*sym_refs, *nsym_refs, lem_mk_tuple(2, pair));
        args[0] = lem_mk_u64(w);
        args[1] = lem_mk_u64(0);
        value = lem_mk_enum(lem_intern_sym("Val.Bits"), 2, args);
      }
    }
    while (depth) {
      CoreInitFrame *frame = &cl->init_frames[depth - 1u];
      frame->values.v.seq->items[frame->index++] = value;
      frame->child = (size_t)lem_native_init_field(&cl->native, frame->child, 2u);
      if (frame->child != count) {
        id = frame->child;
        core_init_child(frame, &ty, &cur_off);
        break;
      }
      value = lem_mk_enum(lem_intern_sym("Val.Agg"), 1, &frame->values);
      depth--;
    }
    if (!depth) {
      cl->pos = after;
      return value;
    }
  }
}
#else
LDRV_API LemVal parse_init_val(CoreLex *cl, uint64_t w, LemVal ty, int allow_sym,
                             uint64_t cur_off, LemVal **sym_refs, size_t *nsym_refs) {
  const CTok *t = cl_cur(cl);
  LemVal rty = lem_fn_resolve_type(lem_mk_u64(w), ty);
  const char *vn = lem_sym_str(rty.v.en->var_sym);

  if (cl_eat(cl, "zero")) {
    return driver_zero_val_of_type(lem_mk_u64(w), ty);
  }
  if (cl_eat(cl, "null")) {
    LemVal a[2]; a[0] = lem_mk_u64(w); a[1] = lem_mk_u64(0);
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, a);
  }
  if (cl_eat(cl, "true")) {
    LemVal a[2]; a[0] = lem_mk_u64(1); a[1] = lem_mk_u64(1);
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, a);
  }
  if (cl_eat(cl, "false")) {
    LemVal a[2]; a[0] = lem_mk_u64(1); a[1] = lem_mk_u64(0);
    return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, a);
  }
  if (t->kind == CT_SYM) {
    if (!allow_sym) cl_err(cl, "@sym not allowed in const_init (use addr @sym)");
    {
      LemVal pr[2];
      pr[0] = lem_mk_u64(cur_off);
      pr[1] = lem_mk_sym(t->text);
      CORE_APPEND(*sym_refs, *nsym_refs, lem_mk_tuple(2, pr));
    }
    cl->pos++;
    {
      LemVal a[2]; a[0] = lem_mk_u64(w); a[1] = lem_mk_u64(0);
      return lem_mk_enum(lem_intern_sym("Val.Bits"), 2, a);
    }
  }
  if (t->kind == CT_INT) {
    const char *s = t->text;
    cl->pos++;
    return make_int_val_checked(cl, w, ty, s);
  }
  if (t->kind == CT_FLOAT) {
    const char *s = t->text;
    cl->pos++;
    return make_float_val(cl, w, ty, s);
  }
  if (t->kind == CT_STR) {
    size_t n = t->length, i;
    LemVal *es = (LemVal *)lem_alloc((n + 1u) * sizeof(LemVal));
    LemVal lst, v8 = lem_mk_u64(8);
    uint32_t sym_vb = lem_intern_sym("Val.Bits");
    for (i = 0; i < n; i++) {
      LemVal a[2]; a[0] = v8; a[1] = lem_mk_u64((unsigned char)t->text[i]);
      es[i] = lem_mk_enum(sym_vb, 2, a);
    }
    cl->pos++;
    lst = lem_mk_list(n, es);
    return lem_mk_enum(lem_intern_sym("Val.Agg"), 1, &lst);
  }
  if (cl_eat(cl, "{")) {
    LemVal *es = NULL, lst, fields = lem_mk_list(0u, NULL), offsets = fields;
    size_t ne = 0;
    int ordinary = strcmp(vn, "CoreType.Struct") == 0;
    int packed = strcmp(vn, "CoreType.PackedStruct") == 0;
    if (ordinary || packed) {
      LemVal layout;
      fields = rty.v.en->args[0];
      /* Layout belongs to this initializer, not to each individual field. */
      layout = ordinary
        ? lem_fn_struct_layout_walk(lem_mk_u64(w), fields, lem_mk_u64(0), offsets)
        : lem_fn_packed_offsets_walk(lem_mk_u64(w), fields, lem_mk_u64(0), offsets);
      offsets = lem_tuple_proj(layout, 1);
    }
    while (!cl_is(cl, "}") && cl_cur(cl)->kind != CT_EOF) {
      LemVal fty = ty;
      uint64_t foff = 0;
      if (ne < fields.v.seq->len && ne < offsets.v.seq->len) {
        foff = lem_big_to_u64(offsets.v.seq->items[ne].v.big);
        fty = ordinary ? lem_rec_get(fields.v.seq->items[ne], lem_intern_sym("ty"))
                       : fields.v.seq->items[ne];
      }
      {
        LemVal value = parse_init_val(cl, w, fty, allow_sym, cur_off + foff, sym_refs, nsym_refs);
        CORE_APPEND(es, ne, value);
      }
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, "}");
    lst = lem_mk_list(ne, es);
    return lem_mk_enum(lem_intern_sym("Val.Agg"), 1, &lst);
  }
  if (cl_eat(cl, "[")) {
    LemVal *es = NULL, lst;
    size_t ne = 0;
    LemVal ety = (strcmp(vn, "CoreType.Array") == 0) ? rty.v.en->args[1] : ty;
    uint64_t strd = lem_big_to_u64(lem_fn_type_stride(lem_mk_u64(w), ety).v.big);
    while (!cl_is(cl, "]") && cl_cur(cl)->kind != CT_EOF) {
      LemVal value = parse_init_val(cl, w, ety, allow_sym, cur_off + ne * strd, sym_refs, nsym_refs);
      CORE_APPEND(es, ne, value);
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, "]");
    lst = lem_mk_list(ne, es);
    return lem_mk_enum(lem_intern_sym("Val.Agg"), 1, &lst);
  }
  if (cl_eat(cl, "⟨")) {
    LemVal *es = NULL, lst;
    size_t ne = 0;
    LemVal ety = (strcmp(vn, "CoreType.Vec") == 0) ? rty.v.en->args[1] : ty;
    uint64_t esz = lem_big_to_u64(lem_fn_type_size(lem_mk_u64(w), ety).v.big);
    while (!cl_is(cl, "⟩") && cl_cur(cl)->kind != CT_EOF) {
      LemVal value = parse_init_val(cl, w, ety, allow_sym, cur_off + ne * esz, sym_refs, nsym_refs);
      CORE_APPEND(es, ne, value);
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, "⟩");
    lst = lem_mk_list(ne, es);
    return lem_mk_enum(lem_intern_sym("Val.Agg"), 1, &lst);
  }
  cl_err(cl, "expected initializer constant");
  return lem_mk_unit();
}
#endif

LDRV_API LemVal parse_operand(CoreLex *cl, uint64_t w, LemVal expected_ty) {
  const CTok *t = cl_cur(cl);
  if (t->kind == CT_SSA) {
    LemVal s = lem_mk_sym(t->text);
    cl->pos++;
    return lem_mk_enum(lem_intern_sym("Operand.Local"), 1, &s);
  }
  if (t->kind == CT_SYM) {
    LemVal s = lem_mk_sym(t->text);
    cl->pos++;
    return lem_mk_enum(lem_intern_sym("Operand.Sym"), 1, &s);
  }
  {
    LemVal a[2];
    a[0] = expected_ty;
    a[1] = parse_init_val(cl, w, expected_ty, 0, 0, NULL, NULL);
    return lem_mk_enum(lem_intern_sym("Operand.Lit"), 2, a);
  }
}

#ifndef LEM_CORE_TABLES
LDRV_API LemVal parse_mem_ord(CoreLex *cl) {
  if (cl_eat(cl, "relaxed")) return lem_mk_enum(lem_intern_sym("MemOrd.Relaxed"), 0, NULL);
  if (cl_eat(cl, "acquire")) return lem_mk_enum(lem_intern_sym("MemOrd.Acquire"), 0, NULL);
  if (cl_eat(cl, "release")) return lem_mk_enum(lem_intern_sym("MemOrd.Release"), 0, NULL);
  if (cl_eat(cl, "acq_rel")) return lem_mk_enum(lem_intern_sym("MemOrd.AcqRel"), 0, NULL);
  if (cl_eat(cl, "seq_cst")) return lem_mk_enum(lem_intern_sym("MemOrd.SeqCst"), 0, NULL);
  cl_err(cl, "expected memory ordering");
  return lem_mk_unit();
}

LDRV_API LemVal parse_opt_align(CoreLex *cl) {
  if (cl_eat(cl, ",")) {
    cl_expect(cl, "align");
    if (cl_cur(cl)->kind != CT_INT) cl_err(cl, "expected alignment integer");
    {
      LemVal a = lem_mk_int_str(cl_cur(cl)->text);
      cl->pos++;
      return a;
    }
  }
  return lem_mk_u64(0);
}

#endif

LDRV_API const char *map_int_bin_op(const char *op) {
  static const struct { const char *k; const char *v; } tab[] = {
    {"add", "IntBinOp.Add"}, {"sub", "IntBinOp.Sub"}, {"mul", "IntBinOp.Mul"},
    {"add.nuw", "IntBinOp.AddNuw"}, {"sub.nuw", "IntBinOp.SubNuw"}, {"mul.nuw", "IntBinOp.MulNuw"},
    {"add.nsw", "IntBinOp.AddNsw"}, {"sub.nsw", "IntBinOp.SubNsw"}, {"mul.nsw", "IntBinOp.MulNsw"},
    {"uadd.sat", "IntBinOp.UAddSat"}, {"usub.sat", "IntBinOp.USubSat"},
    {"sadd.sat", "IntBinOp.SAddSat"}, {"ssub.sat", "IntBinOp.SSubSat"},
    {"udiv", "IntBinOp.UDiv"}, {"udiv.exact", "IntBinOp.UDivExact"}, {"urem", "IntBinOp.URem"},
    {"sdiv", "IntBinOp.SDiv"}, {"sdiv.exact", "IntBinOp.SDivExact"}, {"srem", "IntBinOp.SRem"},
    {"umin", "IntBinOp.UMin"}, {"umax", "IntBinOp.UMax"}, {"smin", "IntBinOp.SMin"}, {"smax", "IntBinOp.SMax"},
    {"and", "IntBinOp.And"}, {"or", "IntBinOp.Or"}, {"xor", "IntBinOp.Xor"},
    {"shl", "IntBinOp.Shl"}, {"lshr", "IntBinOp.LShr"}, {"lshr.exact", "IntBinOp.LShrExact"},
    {"ashr", "IntBinOp.AShr"}, {"ashr.exact", "IntBinOp.AShrExact"},
    {"shl.mask", "IntBinOp.ShlMask"}, {"lshr.mask", "IntBinOp.LShrMask"}, {"ashr.mask", "IntBinOp.AShrMask"},
    {NULL, NULL}
  };
  int i;
  for (i = 0; tab[i].k; i++) if (strcmp(op, tab[i].k) == 0) return tab[i].v;
  return NULL;
}

LDRV_API const char *map_int_un_op(const char *op) {
  static const struct { const char *k; const char *v; } tab[] = {
    {"not", "IntUnOp.Not"}, {"ctpop", "IntUnOp.Ctpop"}, {"clz", "IntUnOp.Clz"},
    {"ctz", "IntUnOp.Ctz"}, {"bswap", "IntUnOp.Bswap"}, {"bitreverse", "IntUnOp.Bitreverse"},
    {NULL, NULL}
  };
  int i;
  for (i = 0; tab[i].k; i++) if (strcmp(op, tab[i].k) == 0) return tab[i].v;
  return NULL;
}

LDRV_API const char *map_ovf_op(const char *op) {
  static const struct { const char *k; const char *v; } tab[] = {
    {"uadd.ovf", "OvfOp.UAddOvf"}, {"usub.ovf", "OvfOp.USubOvf"}, {"umul.ovf", "OvfOp.UMulOvf"},
    {"sadd.ovf", "OvfOp.SAddOvf"}, {"ssub.ovf", "OvfOp.SSubOvf"}, {"smul.ovf", "OvfOp.SMulOvf"},
    {NULL, NULL}
  };
  int i;
  for (i = 0; tab[i].k; i++) if (strcmp(op, tab[i].k) == 0) return tab[i].v;
  return NULL;
}

LDRV_API const char *map_cmp_pred(const char *p) {
  static const struct { const char *k; const char *v; } tab[] = {
    {"eq", "CmpPred.Eq"}, {"ne", "CmpPred.Ne"}, {"ult", "CmpPred.Ult"}, {"ule", "CmpPred.Ule"},
    {"ugt", "CmpPred.Ugt"}, {"uge", "CmpPred.Uge"}, {"slt", "CmpPred.Slt"}, {"sle", "CmpPred.Sle"},
    {"sgt", "CmpPred.Sgt"}, {"sge", "CmpPred.Sge"}, {NULL, NULL}
  };
  int i;
  for (i = 0; tab[i].k; i++) if (strcmp(p, tab[i].k) == 0) return tab[i].v;
  return NULL;
}

LDRV_API const char *map_conv_op(const char *op) {
  static const struct { const char *k; const char *v; } tab[] = {
    {"trunc", "ConvOp.Trunc"}, {"zext", "ConvOp.ZExt"}, {"sext", "ConvOp.SExt"},
    {"bitcast", "ConvOp.Bitcast"}, {"ptrtoint", "ConvOp.PtrToInt"}, {"inttoptr", "ConvOp.IntToPtr"},
    {NULL, NULL}
  };
  int i;
  for (i = 0; tab[i].k; i++) if (strcmp(op, tab[i].k) == 0) return tab[i].v;
  return NULL;
}
#else
extern const CTok *cl_cur(const CoreLex *cl);
extern void cl_skip_nl(CoreLex *cl);
extern void cl_err(CoreLex *cl, const char *msg);
extern int cl_is(const CoreLex *cl, const char *s);
extern int cl_eat(CoreLex *cl, const char *s);
extern void cl_expect(CoreLex *cl, const char *s);
extern void *core_grow(void *items, size_t count, size_t item_size);
extern LemVal parse_core_type(CoreLex *cl);
extern LemVal parse_vector_type(CoreLex *cl);
extern LemVal bit_vector_lanes(CoreLex *cl, LemVal type);
extern LemVal bitunpack_lanes(CoreLex *cl, uint64_t width, LemVal source, LemVal dest);
extern LemVal make_int_val_checked(CoreLex *cl, uint64_t w, LemVal ty, const char *lit_str);
extern LemVal make_float_val(CoreLex *cl, uint64_t w, LemVal ty, const char *lit_str);
extern LemVal parse_init_val(CoreLex *cl, uint64_t w, LemVal ty, int allow_sym,
                             uint64_t cur_off, LemVal **sym_refs, size_t *nsym_refs);
extern LemVal parse_operand(CoreLex *cl, uint64_t w, LemVal expected_ty);
extern LemVal parse_mem_ord(CoreLex *cl);
extern LemVal parse_opt_align(CoreLex *cl);
extern const char *map_int_bin_op(const char *op);
extern const char *map_int_un_op(const char *op);
extern const char *map_ovf_op(const char *op);
extern const char *map_cmp_pred(const char *p);
extern const char *map_conv_op(const char *op);
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 5 */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 2

#ifndef LEM_CORE_TABLES
LDRV_API int is_term_kw(const char *s) {
  return strcmp(s, "jmp") == 0 || strcmp(s, "br") == 0 || strcmp(s, "switch") == 0 ||
         strcmp(s, "ret") == 0 || strcmp(s, "become") == 0 ||
         strcmp(s, "trap") == 0 || strcmp(s, "unreachable") == 0;
}

LDRV_API LemVal parse_instr(CoreLex *cl, uint64_t w, const SigEntry *sigs, size_t nsigs) {
  LemVal *dsts = core_grow(NULL, 0, sizeof(LemVal));
  size_t ndsts = 0;
  const char *op;
  const char *mapped;
  LemVal ptr_ty = lem_mk_enum(lem_intern_sym("CoreType.Ptr"), 0, NULL);
  LemVal iptr_ty = lem_mk_enum(lem_intern_sym("CoreType.IPtr"), 0, NULL);
  LemVal i32_ty = lem_mk_enum(lem_intern_sym("CoreType.I32"), 0, NULL);
  LemVal i64_ty = lem_mk_enum(lem_intern_sym("CoreType.I64"), 0, NULL);
  LemVal i8_ty = lem_mk_enum(lem_intern_sym("CoreType.I8"), 0, NULL);
  LemVal i1_ty = lem_mk_enum(lem_intern_sym("CoreType.I1"), 0, NULL);

  if (cl_cur(cl)->kind == CT_SSA) {
    while (cl_cur(cl)->kind == CT_SSA) {
      CORE_APPEND(dsts, ndsts, lem_mk_sym(cl_cur(cl)->text));
      cl->pos++;
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, "=");
  }

  if (cl_cur(cl)->kind != CT_IDENT) cl_err(cl, "expected instruction mnemonic");
  op = cl_cur(cl)->text;
  cl->pos++;

  if ((mapped = map_int_bin_op(op)) != NULL) {
    LemVal a[5];
    a[0] = dsts[0];
    a[1] = lem_mk_enum(lem_intern_sym(mapped), 0, NULL);
    a[2] = parse_core_type(cl);
    a[3] = parse_operand(cl, w, a[2]);
    cl_expect(cl, ",");
    a[4] = parse_operand(cl, w, a[2]);
    return lem_mk_enum(lem_intern_sym("Instr.IntBin"), 5, a);
  }
  if ((mapped = map_int_un_op(op)) != NULL) {
    LemVal a[4];
    a[0] = dsts[0];
    a[1] = lem_mk_enum(lem_intern_sym(mapped), 0, NULL);
    a[2] = parse_core_type(cl);
    a[3] = parse_operand(cl, w, a[2]);
    return lem_mk_enum(lem_intern_sym("Instr.IntUn"), 4, a);
  }
  if ((mapped = map_ovf_op(op)) != NULL) {
    LemVal a[6];
    a[0] = dsts[0];
    a[1] = dsts[1];
    a[2] = lem_mk_enum(lem_intern_sym(mapped), 0, NULL);
    a[3] = parse_core_type(cl);
    a[4] = parse_operand(cl, w, a[3]);
    cl_expect(cl, ",");
    a[5] = parse_operand(cl, w, a[3]);
    return lem_mk_enum(lem_intern_sym("Instr.IntOvf"), 6, a);
  }
  if (strcmp(op, "icmp") == 0) {
    const char *pm = map_cmp_pred(cl_cur(cl)->text);
    LemVal a[5];
    if (!pm) cl_err(cl, "expected icmp predicate");
    cl->pos++;
    a[0] = dsts[0];
    a[1] = lem_mk_enum(lem_intern_sym(pm), 0, NULL);
    a[2] = parse_core_type(cl);
    a[3] = parse_operand(cl, w, a[2]);
    cl_expect(cl, ",");
    a[4] = parse_operand(cl, w, a[2]);
    return lem_mk_enum(lem_intern_sym("Instr.ICmp"), 5, a);
  }
  if ((mapped = map_conv_op(op)) != NULL) {
    LemVal a[5];
    a[0] = dsts[0];
    a[1] = lem_mk_enum(lem_intern_sym(mapped), 0, NULL);
    a[2] = parse_core_type(cl);
    a[3] = parse_operand(cl, w, a[2]);
    cl_expect(cl, "to");
    a[4] = parse_core_type(cl);
    return lem_mk_enum(lem_intern_sym("Instr.Conv"), 5, a);
  }
  if (strcmp(op, "bitpack") == 0) {
    LemVal vty = parse_vector_type(cl);
    LemVal a[3];
    LemVal lanes = bit_vector_lanes(cl, vty);
    a[0] = dsts[0];
    a[1] = lanes;
    a[2] = parse_operand(cl, w, vty);
    return lem_mk_enum(lem_intern_sym("Instr.Bitpack"), 3, a);
  }
  if (strcmp(op, "bitunpack") == 0) {
    LemVal sty = parse_core_type(cl);
    LemVal op_a = parse_operand(cl, w, sty);
    LemVal dty, a[3];
    cl_expect(cl, "to");
    dty = parse_vector_type(cl);
    a[0] = dsts[0];
    a[1] = bitunpack_lanes(cl, w, sty, dty);
    a[2] = op_a;
    return lem_mk_enum(lem_intern_sym("Instr.Bitunpack"), 3, a);
  }
  if (strcmp(op, "select") == 0) {
    LemVal a[6];
    a[0] = dsts[0];
    a[1] = parse_core_type(cl);
    a[2] = parse_operand(cl, w, a[1]);
    cl_expect(cl, ",");
    a[3] = parse_core_type(cl);
    a[4] = parse_operand(cl, w, a[3]);
    cl_expect(cl, ",");
    a[5] = parse_operand(cl, w, a[3]);
    return lem_mk_enum(lem_intern_sym("Instr.Select"), 6, a);
  }
  if (strcmp(op, "const") == 0) {
    LemVal a[3];
    a[0] = dsts[0];
    a[1] = parse_core_type(cl);
    a[2] = parse_init_val(cl, w, a[1], 0, 0, NULL, NULL);
    return lem_mk_enum(lem_intern_sym("Instr.Const"), 3, a);
  }
  if (strcmp(op, "addr") == 0) {
    LemVal a[2];
    if (cl_cur(cl)->kind != CT_SYM) cl_err(cl, "expected @sym after addr");
    a[0] = dsts[0];
    a[1] = lem_mk_sym(cl_cur(cl)->text);
    cl->pos++;
    return lem_mk_enum(lem_intern_sym("Instr.Addr"), 2, a);
  }
  if (strcmp(op, "ptradd") == 0) {
    LemVal a[4];
    a[0] = dsts[0];
    a[1] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, iptr_ty);
    a[3] = lem_mk_u64(1);
    if (cl_eat(cl, ",")) {
      cl_expect(cl, "scale");
      a[3] = lem_mk_int_str(cl_cur(cl)->text);
      cl->pos++;
    }
    return lem_mk_enum(lem_intern_sym("Instr.PtrAdd"), 4, a);
  }
  if (strcmp(op, "fieldptr") == 0) {
    LemVal a[4];
    a[0] = dsts[0];
    a[1] = parse_core_type(cl);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[3] = lem_mk_int_str(cl_cur(cl)->text);
    cl->pos++;
    return lem_mk_enum(lem_intern_sym("Instr.FieldPtr"), 4, a);
  }
  if (strcmp(op, "elemptr") == 0) {
    LemVal a[4];
    a[0] = dsts[0];
    a[1] = parse_core_type(cl);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[3] = parse_operand(cl, w, iptr_ty);
    return lem_mk_enum(lem_intern_sym("Instr.ElemPtr"), 4, a);
  }
  if (strcmp(op, "extractvalue") == 0) {
    LemVal a[4];
    a[0] = dsts[0];
    a[1] = parse_core_type(cl);
    (void)cl_eat(cl, ",");
    a[2] = parse_operand(cl, w, a[1]);
    cl_expect(cl, ",");
    a[3] = lem_mk_int_str(cl_cur(cl)->text);
    cl->pos++;
    return lem_mk_enum(lem_intern_sym("Instr.ExtractValue"), 4, a);
  }
  if (strcmp(op, "insertvalue") == 0) {
    LemVal a[5], op_agg, idx_v, fty = i64_ty;
    a[0] = dsts[0];
    a[1] = parse_core_type(cl);
    (void)cl_eat(cl, ",");
    op_agg = parse_operand(cl, w, a[1]);
    cl_expect(cl, ",");
    /* Peek index after `,` to type literal element if needed */
    {
      size_t sv = cl->pos;
      /* skip 1 operand token/group to find `, idx` */
      int d = 0;
      while (sv < cl->len) {
        const char *tx = cl->toks[sv].text;
        if (strcmp(tx, "{") == 0 || strcmp(tx, "[") == 0 || strcmp(tx, "⟨") == 0 || strcmp(tx, "(") == 0) d++;
        else if (strcmp(tx, "}") == 0 || strcmp(tx, "]") == 0 || strcmp(tx, "⟩") == 0 || strcmp(tx, ")") == 0) d--;
        else if (d == 0 && strcmp(tx, ",") == 0 && sv + 1u < cl->len && cl->toks[sv + 1u].kind == CT_INT) {
          LemVal eo = lem_fn_agg_elem_type(lem_mk_u64(w), a[1], lem_mk_int_str(cl->toks[sv + 1u].text));
          if (strcmp(lem_sym_str(eo.v.en->var_sym), "some") == 0) fty = eo.v.en->args[0];
          break;
        }
        sv++;
      }
    }
    a[2] = op_agg;
    a[3] = parse_operand(cl, w, fty);
    cl_expect(cl, ",");
    idx_v = lem_mk_int_str(cl_cur(cl)->text);
    cl->pos++;
    a[4] = idx_v;
    return lem_mk_enum(lem_intern_sym("Instr.InsertValue"), 5, a);
  }
  if (strcmp(op, "splat") == 0) {
    LemVal vty = parse_vector_type(cl);
    LemVal a[4];
    a[0] = dsts[0];
    a[1] = vty.v.en->args[0];
    a[2] = vty.v.en->args[1];
    a[3] = parse_operand(cl, w, a[2]);
    return lem_mk_enum(lem_intern_sym("Instr.Splat"), 4, a);
  }
  if (strcmp(op, "extractelement") == 0) {
    LemVal vty = parse_vector_type(cl);
    LemVal a[4];
    a[0] = dsts[0];
    a[1] = vty;
    a[2] = parse_operand(cl, w, vty);
    cl_expect(cl, ",");
    a[3] = parse_operand(cl, w, i32_ty);
    return lem_mk_enum(lem_intern_sym("Instr.ExtractElement"), 4, a);
  }
  if (strcmp(op, "insertelement") == 0) {
    LemVal vty = parse_vector_type(cl);
    LemVal a[5];
    a[0] = dsts[0];
    a[1] = vty;
    a[2] = parse_operand(cl, w, vty);
    cl_expect(cl, ",");
    a[3] = parse_operand(cl, w, vty.v.en->args[1]);
    cl_expect(cl, ",");
    a[4] = parse_operand(cl, w, i32_ty);
    return lem_mk_enum(lem_intern_sym("Instr.InsertElement"), 5, a);
  }
  if (strcmp(op, "shuffle") == 0) {
    LemVal vty = parse_vector_type(cl);
    LemVal a[5], *masks = NULL;
    size_t nm = 0;
    a[0] = dsts[0];
    a[1] = vty;
    a[2] = parse_operand(cl, w, vty);
    cl_expect(cl, ",");
    a[3] = parse_operand(cl, w, vty);
    cl_expect(cl, ",");
    if (!cl_eat(cl, "⟨")) cl_expect(cl, "[");
    while (!cl_is(cl, "⟩") && !cl_is(cl, "]") && cl_cur(cl)->kind != CT_EOF) {
      CORE_APPEND(masks, nm, lem_mk_int_str(cl_cur(cl)->text));
      cl->pos++;
      if (!cl_eat(cl, ",")) break;
    }
    if (!cl_eat(cl, "⟩")) cl_expect(cl, "]");
    a[4] = lem_mk_list(nm, masks);
    return lem_mk_enum(lem_intern_sym("Instr.Shuffle"), 5, a);
  }
  if (strncmp(op, "reduce.", 7) == 0) {
    const char *sub = op + 7;
    const char *rop = "ReduceOp.Add";
    LemVal vty, a[4];
    if (strcmp(sub, "add") == 0) rop = "ReduceOp.Add";
    else if (strcmp(sub, "and") == 0) rop = "ReduceOp.And";
    else if (strcmp(sub, "or") == 0) rop = "ReduceOp.Or";
    else if (strcmp(sub, "xor") == 0) rop = "ReduceOp.Xor";
    else if (strcmp(sub, "umin") == 0) rop = "ReduceOp.UMin";
    else if (strcmp(sub, "umax") == 0) rop = "ReduceOp.UMax";
    else if (strcmp(sub, "smin") == 0) rop = "ReduceOp.SMin";
    else if (strcmp(sub, "smax") == 0) rop = "ReduceOp.SMax";
    else cl_err(cl, "unknown reduce op");
    vty = parse_vector_type(cl);
    a[0] = dsts[0];
    a[1] = lem_mk_enum(lem_intern_sym(rop), 0, NULL);
    a[2] = vty;
    a[3] = parse_operand(cl, w, vty);
    return lem_mk_enum(lem_intern_sym("Instr.Reduce"), 4, a);
  }
  if (strcmp(op, "alloca") == 0) {
    LemVal a[3];
    a[0] = dsts[0];
    a[1] = parse_core_type(cl);
    a[2] = parse_opt_align(cl);
    return lem_mk_enum(lem_intern_sym("Instr.Alloca"), 3, a);
  }
  if (strcmp(op, "load") == 0) {
    LemVal a[4];
    a[0] = dsts[0];
    a[1] = parse_core_type(cl);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, ptr_ty);
    a[3] = parse_opt_align(cl);
    return lem_mk_enum(lem_intern_sym("Instr.Load"), 4, a);
  }
  if (strcmp(op, "store") == 0) {
    LemVal a[4];
    a[0] = parse_core_type(cl);
    a[1] = parse_operand(cl, w, a[0]);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, ptr_ty);
    a[3] = parse_opt_align(cl);
    return lem_mk_enum(lem_intern_sym("Instr.Store"), 4, a);
  }
  if (strcmp(op, "prefetch") == 0) {
    LemVal a[3];
    a[0] = cl_eat(cl, "write") ? lem_mk_enum(lem_intern_sym("PrefetchRw.Write"), 0, NULL)
                               : (cl_expect(cl, "read"), lem_mk_enum(lem_intern_sym("PrefetchRw.Read"), 0, NULL));
    if (cl_eat(cl, "L1")) a[1] = lem_mk_enum(lem_intern_sym("PrefetchLvl.L1"), 0, NULL);
    else if (cl_eat(cl, "L2")) a[1] = lem_mk_enum(lem_intern_sym("PrefetchLvl.L2"), 0, NULL);
    else if (cl_eat(cl, "L3")) a[1] = lem_mk_enum(lem_intern_sym("PrefetchLvl.L3"), 0, NULL);
    else { cl_expect(cl, "stream"); a[1] = lem_mk_enum(lem_intern_sym("PrefetchLvl.Stream"), 0, NULL); }
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, ptr_ty);
    return lem_mk_enum(lem_intern_sym("Instr.Prefetch"), 3, a);
  }
  if (strcmp(op, "load.io") == 0) {
    LemVal a[3];
    a[0] = dsts[0];
    a[1] = parse_core_type(cl);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, ptr_ty);
    return lem_mk_enum(lem_intern_sym("Instr.LoadIo"), 3, a);
  }
  if (strcmp(op, "store.io") == 0) {
    LemVal a[3];
    a[0] = parse_core_type(cl);
    a[1] = parse_operand(cl, w, a[0]);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, ptr_ty);
    return lem_mk_enum(lem_intern_sym("Instr.StoreIo"), 3, a);
  }
  if (strcmp(op, "load.mask") == 0) {
    LemVal a[6], mty, mva[2];
    a[0] = dsts[0];
    a[1] = parse_vector_type(cl);
    mva[0] = a[1].v.en->args[0]; mva[1] = i1_ty;
    mty = lem_mk_enum(lem_intern_sym("CoreType.Vec"), 2, mva);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[3] = parse_operand(cl, w, mty);
    cl_expect(cl, ",");
    a[4] = parse_operand(cl, w, a[1]);
    a[5] = parse_opt_align(cl);
    return lem_mk_enum(lem_intern_sym("Instr.LoadMask"), 6, a);
  }
  if (strcmp(op, "store.mask") == 0) {
    LemVal a[5], mty, mva[2];
    a[0] = parse_vector_type(cl);
    mva[0] = a[0].v.en->args[0]; mva[1] = i1_ty;
    mty = lem_mk_enum(lem_intern_sym("CoreType.Vec"), 2, mva);
    a[1] = parse_operand(cl, w, a[0]);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[3] = parse_operand(cl, w, mty);
    a[4] = parse_opt_align(cl);
    return lem_mk_enum(lem_intern_sym("Instr.StoreMask"), 5, a);
  }
  if (strcmp(op, "gather") == 0) {
    LemVal a[6], pty, mty, va[2];
    a[0] = dsts[0];
    a[1] = parse_vector_type(cl);
    va[0] = a[1].v.en->args[0]; va[1] = ptr_ty;
    pty = lem_mk_enum(lem_intern_sym("CoreType.Vec"), 2, va);
    va[1] = i1_ty;
    mty = lem_mk_enum(lem_intern_sym("CoreType.Vec"), 2, va);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, pty);
    cl_expect(cl, ",");
    a[3] = parse_operand(cl, w, mty);
    cl_expect(cl, ",");
    a[4] = parse_operand(cl, w, a[1]);
    a[5] = parse_opt_align(cl);
    return lem_mk_enum(lem_intern_sym("Instr.Gather"), 6, a);
  }
  if (strcmp(op, "scatter") == 0) {
    LemVal a[5], pty, mty, va[2];
    a[0] = parse_vector_type(cl);
    va[0] = a[0].v.en->args[0]; va[1] = ptr_ty;
    pty = lem_mk_enum(lem_intern_sym("CoreType.Vec"), 2, va);
    va[1] = i1_ty;
    mty = lem_mk_enum(lem_intern_sym("CoreType.Vec"), 2, va);
    a[1] = parse_operand(cl, w, a[0]);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, pty);
    cl_expect(cl, ",");
    a[3] = parse_operand(cl, w, mty);
    a[4] = parse_opt_align(cl);
    return lem_mk_enum(lem_intern_sym("Instr.Scatter"), 5, a);
  }
  if (strcmp(op, "memcpy") == 0) {
    LemVal a[3];
    a[0] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[1] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, iptr_ty);
    return lem_mk_enum(lem_intern_sym("Instr.Memcpy"), 3, a);
  }
  if (strcmp(op, "memset") == 0) {
    LemVal a[3];
    a[0] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[1] = parse_operand(cl, w, i8_ty);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, iptr_ty);
    return lem_mk_enum(lem_intern_sym("Instr.Memset"), 3, a);
  }
  if (strcmp(op, "atomic.load") == 0) {
    LemVal a[4];
    a[0] = dsts[0];
    a[1] = parse_mem_ord(cl);
    a[2] = parse_core_type(cl);
    cl_expect(cl, ",");
    a[3] = parse_operand(cl, w, ptr_ty);
    return lem_mk_enum(lem_intern_sym("Instr.AtomicLoad"), 4, a);
  }
  if (strcmp(op, "atomic.store") == 0) {
    LemVal a[4];
    a[0] = parse_mem_ord(cl);
    a[1] = parse_core_type(cl);
    a[2] = parse_operand(cl, w, a[1]);
    cl_expect(cl, ",");
    a[3] = parse_operand(cl, w, ptr_ty);
    return lem_mk_enum(lem_intern_sym("Instr.AtomicStore"), 4, a);
  }
  if (strcmp(op, "atomic.rmw") == 0 || strncmp(op, "atomic.rmw.", 11) == 0) {
    LemVal ord = parse_mem_ord(cl);
    const char *rop_s = (strncmp(op, "atomic.rmw.", 11) == 0) ? (op + 11) : cl_cur(cl)->text;
    const char *rm = "RmwOp.Add";
    LemVal a[6];
    if (strcmp(op, "atomic.rmw") == 0) cl->pos++;
    if (strcmp(rop_s, "xchg") == 0) rm = "RmwOp.Xchg";
    else if (strcmp(rop_s, "add") == 0) rm = "RmwOp.Add";
    else if (strcmp(rop_s, "sub") == 0) rm = "RmwOp.Sub";
    else if (strcmp(rop_s, "and") == 0) rm = "RmwOp.And";
    else if (strcmp(rop_s, "nand") == 0) rm = "RmwOp.Nand";
    else if (strcmp(rop_s, "or") == 0) rm = "RmwOp.Or";
    else if (strcmp(rop_s, "xor") == 0) rm = "RmwOp.Xor";
    else if (strcmp(rop_s, "umin") == 0) rm = "RmwOp.UMin";
    else if (strcmp(rop_s, "umax") == 0) rm = "RmwOp.UMax";
    else if (strcmp(rop_s, "smin") == 0) rm = "RmwOp.SMin";
    else if (strcmp(rop_s, "smax") == 0) rm = "RmwOp.SMax";
    else cl_err(cl, "unknown atomic.rmw op");
    a[0] = dsts[0];
    a[1] = ord;
    a[2] = lem_mk_enum(lem_intern_sym(rm), 0, NULL);
    a[3] = parse_core_type(cl);
    cl_expect(cl, ",");
    a[4] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[5] = parse_operand(cl, w, a[3]);
    return lem_mk_enum(lem_intern_sym("Instr.AtomicRmw"), 6, a);
  }
  if (strcmp(op, "atomic.cmpxchg") == 0) {
    LemVal a[8];
    a[0] = dsts[0];
    a[1] = dsts[1];
    a[2] = parse_mem_ord(cl);
    a[3] = parse_mem_ord(cl);
    a[4] = parse_core_type(cl);
    cl_expect(cl, ",");
    a[5] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[6] = parse_operand(cl, w, a[4]);
    cl_expect(cl, ",");
    a[7] = parse_operand(cl, w, a[4]);
    return lem_mk_enum(lem_intern_sym("Instr.AtomicCmpxchg"), 8, a);
  }
  if (strcmp(op, "atomic.fence") == 0) {
    LemVal ord = parse_mem_ord(cl);
    return lem_mk_enum(lem_intern_sym("Instr.AtomicFence"), 1, &ord);
  }
  if (strncmp(op, "fhw.fast.", 9) == 0) {
    const char *sub = op + 9;
    if (strcmp(sub, "reduce.add") == 0) {
      LemVal a[3];
      a[0] = dsts[0];
      a[1] = parse_vector_type(cl);
      a[2] = parse_operand(cl, w, a[1]);
      return lem_mk_enum(lem_intern_sym("Instr.FhwFastReduceAdd"), 3, a);
    }
    {
      static const struct { const char *k; const char *v; } fb[] = {
        {"add", "FhwFastBinOp.Add"}, {"sub", "FhwFastBinOp.Sub"}, {"mul", "FhwFastBinOp.Mul"},
        {"div", "FhwFastBinOp.Div"}, {"rem", "FhwFastBinOp.Rem"}, {"min", "FhwFastBinOp.Min"},
        {"max", "FhwFastBinOp.Max"}, {NULL, NULL}
      };
      static const struct { const char *k; const char *v; } fu[] = {
        {"sqrt", "FhwFastUnOp.Sqrt"}, {"rcp", "FhwFastUnOp.Rcp"}, {"rsqrt", "FhwFastUnOp.Rsqrt"},
        {"sin", "FhwFastUnOp.Sin"}, {"cos", "FhwFastUnOp.Cos"}, {"exp2", "FhwFastUnOp.Exp2"},
        {"log2", "FhwFastUnOp.Log2"}, {NULL, NULL}
      };
      int i;
      for (i = 0; fb[i].k; i++) {
        if (strcmp(sub, fb[i].k) == 0) {
          LemVal a[5];
          a[0] = dsts[0];
          a[1] = lem_mk_enum(lem_intern_sym(fb[i].v), 0, NULL);
          a[2] = parse_core_type(cl);
          a[3] = parse_operand(cl, w, a[2]);
          cl_expect(cl, ",");
          a[4] = parse_operand(cl, w, a[2]);
          return lem_mk_enum(lem_intern_sym("Instr.FhwFastBin"), 5, a);
        }
      }
      for (i = 0; fu[i].k; i++) {
        if (strcmp(sub, fu[i].k) == 0) {
          LemVal a[4];
          a[0] = dsts[0];
          a[1] = lem_mk_enum(lem_intern_sym(fu[i].v), 0, NULL);
          a[2] = parse_core_type(cl);
          a[3] = parse_operand(cl, w, a[2]);
          return lem_mk_enum(lem_intern_sym("Instr.FhwFastUn"), 4, a);
        }
      }
    }
    cl_err(cl, "unknown fhw.fast op");
  }
  if (strncmp(op, "fhw.", 4) == 0) {
    const char *sub = op + 4;
    if (strcmp(sub, "fma") == 0) {
      LemVal a[5];
      a[0] = dsts[0];
      a[1] = parse_core_type(cl);
      a[2] = parse_operand(cl, w, a[1]);
      cl_expect(cl, ",");
      a[3] = parse_operand(cl, w, a[1]);
      cl_expect(cl, ",");
      a[4] = parse_operand(cl, w, a[1]);
      return lem_mk_enum(lem_intern_sym("Instr.FhwFma"), 5, a);
    }
    if (strcmp(sub, "cmp") == 0) {
      static const struct { const char *k; const char *v; } fp[] = {
        {"oeq", "FCmpPred.Oeq"}, {"one", "FCmpPred.One"}, {"olt", "FCmpPred.Olt"}, {"ole", "FCmpPred.Ole"},
        {"ogt", "FCmpPred.Ogt"}, {"oge", "FCmpPred.Oge"}, {"ord", "FCmpPred.Ord"}, {"uno", "FCmpPred.Uno"},
        {"ueq", "FCmpPred.Ueq"}, {"une", "FCmpPred.Une"}, {"ult", "FCmpPred.Ult"}, {"ule", "FCmpPred.Ule"},
        {"ugt", "FCmpPred.Ugt"}, {"uge", "FCmpPred.Uge"}, {NULL, NULL}
      };
      int i;
      const char *pn = NULL;
      LemVal a[5];
      for (i = 0; fp[i].k; i++) if (strcmp(cl_cur(cl)->text, fp[i].k) == 0) pn = fp[i].v;
      if (!pn) cl_err(cl, "expected fhw.cmp predicate");
      cl->pos++;
      a[0] = dsts[0];
      a[1] = lem_mk_enum(lem_intern_sym(pn), 0, NULL);
      a[2] = parse_core_type(cl);
      a[3] = parse_operand(cl, w, a[2]);
      cl_expect(cl, ",");
      a[4] = parse_operand(cl, w, a[2]);
      return lem_mk_enum(lem_intern_sym("Instr.FhwCmp"), 5, a);
    }
    if (strcmp(sub, "reduce.add.seq") == 0) {
      LemVal vty = parse_vector_type(cl);
      LemVal a[4];
      a[0] = dsts[0];
      a[1] = vty;
      a[2] = parse_operand(cl, w, vty.v.en->args[1]);
      cl_expect(cl, ",");
      a[3] = parse_operand(cl, w, vty);
      return lem_mk_enum(lem_intern_sym("Instr.FhwReduceSeq"), 4, a);
    }
    if (strcmp(sub, "reduce.add.tree") == 0) {
      LemVal vty = parse_vector_type(cl);
      LemVal a[3];
      a[0] = dsts[0];
      a[1] = vty;
      a[2] = parse_operand(cl, w, vty);
      return lem_mk_enum(lem_intern_sym("Instr.FhwReduceTree"), 3, a);
    }
    {
      static const struct { const char *k; const char *v; } fb[] = {
        {"add", "FhwBinOp.Add"}, {"sub", "FhwBinOp.Sub"}, {"mul", "FhwBinOp.Mul"},
        {"div", "FhwBinOp.Div"}, {"rem", "FhwBinOp.Rem"}, {"min", "FhwBinOp.Min"},
        {"max", "FhwBinOp.Max"}, {NULL, NULL}
      };
      static const struct { const char *k; const char *v; } fu[] = {
        {"neg", "FhwUnOp.Neg"}, {"abs", "FhwUnOp.Abs"}, {"sqrt", "FhwUnOp.Sqrt"}, {NULL, NULL}
      };
      static const struct { const char *k; const char *v; } fc[] = {
        {"fptrunc", "FhwCvtOp.FpTrunc"}, {"fpext", "FhwCvtOp.FpExt"},
        {"uitofp", "FhwCvtOp.UiToFp"}, {"sitofp", "FhwCvtOp.SiToFp"},
        {"fptoui", "FhwCvtOp.FpToUi"}, {"fptosi", "FhwCvtOp.FpToSi"},
        {"fptoui.sat", "FhwCvtOp.FpToUiSat"}, {"fptosi.sat", "FhwCvtOp.FpToSiSat"},
        {NULL, NULL}
      };
      int i;
      for (i = 0; fb[i].k; i++) {
        if (strcmp(sub, fb[i].k) == 0) {
          LemVal a[5];
          a[0] = dsts[0];
          a[1] = lem_mk_enum(lem_intern_sym(fb[i].v), 0, NULL);
          a[2] = parse_core_type(cl);
          a[3] = parse_operand(cl, w, a[2]);
          cl_expect(cl, ",");
          a[4] = parse_operand(cl, w, a[2]);
          return lem_mk_enum(lem_intern_sym("Instr.FhwBin"), 5, a);
        }
      }
      for (i = 0; fu[i].k; i++) {
        if (strcmp(sub, fu[i].k) == 0) {
          LemVal a[4];
          a[0] = dsts[0];
          a[1] = lem_mk_enum(lem_intern_sym(fu[i].v), 0, NULL);
          a[2] = parse_core_type(cl);
          a[3] = parse_operand(cl, w, a[2]);
          return lem_mk_enum(lem_intern_sym("Instr.FhwUn"), 4, a);
        }
      }
      for (i = 0; fc[i].k; i++) {
        if (strcmp(sub, fc[i].k) == 0) {
          LemVal a[5];
          a[0] = dsts[0];
          a[1] = lem_mk_enum(lem_intern_sym(fc[i].v), 0, NULL);
          a[2] = parse_core_type(cl);
          a[3] = parse_operand(cl, w, a[2]);
          cl_expect(cl, "to");
          a[4] = parse_core_type(cl);
          return lem_mk_enum(lem_intern_sym("Instr.FhwCvt"), 5, a);
        }
      }
    }
    cl_err(cl, "unknown fhw op");
  }
  if (strncmp(op, "arch.", 5) == 0) {
    /* arch.<target>.<feature>.<op> (T1, ...) -> R (args) */
    char *copy = lem_alloc(strlen(op + 5) + 1u);
    char *p1, *p2, *p3;
    const char *tenum = "Target.X86_64";
    LemVal *ptys = NULL, *args = NULL, rty, ia[7];
    size_t npt = 0, na = 0;
    strcpy(copy, op + 5);
    p1 = copy;
    p2 = strchr(p1, '.');
    if (!p2) cl_err(cl, "expected arch.<target>.<feature>.<op>");
    *p2++ = '\0';
    p3 = strchr(p2, '.');
    if (!p3) cl_err(cl, "expected arch.<target>.<feature>.<op>");
    *p3++ = '\0';
    if (strcmp(p1, "x86_64") == 0) tenum = "Target.X86_64";
    else if (strcmp(p1, "aarch64") == 0) tenum = "Target.Aarch64";
    else if (strcmp(p1, "spirv") == 0) tenum = "Target.SpirV";
    else if (strcmp(p1, "wgsl") == 0) tenum = "Target.Wgsl";
    else cl_err(cl, "unknown architecture target");
    cl_expect(cl, "(");
    while (!cl_is(cl, ")") && cl_cur(cl)->kind != CT_EOF) {
      CORE_APPEND(ptys, npt, parse_core_type(cl));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, ")");
    cl_expect(cl, "→");
    rty = parse_core_type(cl);
    cl_expect(cl, "(");
    while (!cl_is(cl, ")") && cl_cur(cl)->kind != CT_EOF) {
      LemVal et = (na < npt) ? ptys[na] : i64_ty;
      CORE_APPEND(args, na, parse_operand(cl, w, et));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, ")");
    ia[0] = dsts[0];
    ia[1] = lem_mk_enum(lem_intern_sym(tenum), 0, NULL);
    ia[2] = lem_mk_sym(p2);
    ia[3] = lem_mk_sym(p3);
    ia[4] = lem_mk_list(npt, ptys);
    ia[5] = rty;
    ia[6] = lem_mk_list(na, args);
    return lem_mk_enum(lem_intern_sym("Instr.ArchOp"), 7, ia);
  }
  if (strcmp(op, "thread.spawn") == 0) {
    LemVal a[3];
    a[0] = dsts[0];
    a[1] = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, ",");
    a[2] = parse_operand(cl, w, ptr_ty);
    return lem_mk_enum(lem_intern_sym("Instr.ThreadSpawn"), 3, a);
  }
  if (strcmp(op, "thread.join") == 0) {
    LemVal a[2];
    a[0] = dsts[0];
    a[1] = parse_operand(cl, w, i64_ty);
    return lem_mk_enum(lem_intern_sym("Instr.ThreadJoin"), 2, a);
  }
  if (strcmp(op, "call") == 0) {
    const char *callee;
    const SigEntry *se = NULL;
    LemVal *args = NULL, ia[3];
    size_t na = 0;
    if (cl_cur(cl)->kind != CT_SYM) cl_err(cl, "expected @callee after call");
    callee = cl_cur(cl)->text;
    cl->pos++;
    se = sig_index_find(&cl->fsig_idx, sigs, nsigs, callee);
    cl_expect(cl, "(");
    while (!cl_is(cl, ")") && cl_cur(cl)->kind != CT_EOF) {
      LemVal et = (se && na < se->nparams) ? se->param_tys[na] : i64_ty;
      CORE_APPEND(args, na, parse_operand(cl, w, et));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, ")");
    ia[0] = lem_mk_list(ndsts, dsts);
    ia[1] = lem_mk_sym(callee);
    ia[2] = lem_mk_list(na, args);
    return lem_mk_enum(lem_intern_sym("Instr.Call"), 3, ia);
  }
  if (strcmp(op, "call.ind") == 0) {
    int is_c = 0;
    LemVal *ptys = NULL, *rtys = NULL, *args = NULL, fn_op, ia[6];
    size_t np = 0, nr = 0, na = 0;
    if (cl_cur(cl)->kind == CT_STR && strcmp(cl_cur(cl)->text, "C") == 0) {
      is_c = 1;
      cl->pos++;
    }
    cl_expect(cl, "(");
    while (!cl_is(cl, ")") && cl_cur(cl)->kind != CT_EOF) {
      CORE_APPEND(ptys, np, parse_core_type(cl));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, ")");
    cl_expect(cl, "→");
    cl_expect(cl, "(");
    while (!cl_is(cl, ")") && cl_cur(cl)->kind != CT_EOF) {
      CORE_APPEND(rtys, nr, parse_core_type(cl));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, ")");
    fn_op = parse_operand(cl, w, ptr_ty);
    cl_expect(cl, "(");
    while (!cl_is(cl, ")") && cl_cur(cl)->kind != CT_EOF) {
      LemVal et = (na < np) ? ptys[na] : i64_ty;
      CORE_APPEND(args, na, parse_operand(cl, w, et));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, ")");
    ia[0] = lem_mk_list(ndsts, dsts);
    ia[1] = lem_mk_bool(is_c);
    ia[2] = lem_mk_list(np, ptys);
    ia[3] = lem_mk_list(nr, rtys);
    ia[4] = fn_op;
    ia[5] = lem_mk_list(na, args);
    return lem_mk_enum(lem_intern_sym("Instr.CallInd"), 6, ia);
  }

  cl_err(cl, "unknown .core instruction");
  return lem_mk_unit();
}
#endif
#else
#ifndef LEM_CORE_TABLES
extern int is_term_kw(const char *s);
extern LemVal parse_instr(CoreLex *cl, uint64_t w, const SigEntry *sigs, size_t nsigs);
#endif
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 2 */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 6
#ifndef LEM_CORE_TABLES
static void parse_edge(CoreLex *cl, uint64_t w, const SigEntry *bsigs, size_t nbsigs,
                       LemVal *lbl_out, LemVal *args_out) {
  const char *lbl;
  const SigEntry *se = NULL;
  LemVal *args = NULL;
  size_t na = 0;
  LemVal i64_ty = lem_mk_enum(lem_intern_sym("CoreType.I64"), 0, NULL);
  if (cl_cur(cl)->kind != CT_IDENT) cl_err(cl, "expected target block label");
  lbl = cl_cur(cl)->text;
  *lbl_out = lem_mk_sym(lbl);
  cl->pos++;
  se = sig_index_find(&cl->bsig_idx, bsigs, nbsigs, lbl);
  if (cl_eat(cl, "(")) {
    while (!cl_is(cl, ")") && cl_cur(cl)->kind != CT_EOF) {
      LemVal et = (se && na < se->nparams) ? se->param_tys[na] : i64_ty;
      CORE_APPEND(args, na, parse_operand(cl, w, et));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, ")");
  }
  *args_out = lem_mk_list(na, args);
}

#endif

#ifndef LEM_CORE_TABLES
#ifndef LEM_FAST_DRIVER
static LemVal parse_arch_expr(CoreLex *cl, uint64_t w, const char *const *pnames, size_t np) {
  const CTok *t = cl_cur(cl);
  if (t->kind == CT_SSA) {
    size_t i;
    cl->pos++;
    for (i = 0; i < np; i++) {
      if (strcmp(pnames[i], t->text) == 0) {
        LemVal iv = lem_mk_u64((uint64_t)i);
        return lem_mk_enum(lem_intern_sym("ArchExpr.Arg"), 1, &iv);
      }
    }
    cl_err(cl, "unknown arch_def parameter");
  }
  if (cl_eat(cl, "(")) {
    LemVal r = parse_arch_expr(cl, w, pnames, np);
    cl_expect(cl, ")");
    return r;
  }
  if (cl_eat(cl, "⟨")) {
    LemVal *elems = NULL;
    size_t ne = 0;
    LemVal lst;
    while (!cl_is(cl, "⟩") && cl_cur(cl)->kind != CT_EOF) {
      CORE_APPEND(elems, ne, parse_arch_expr(cl, w, pnames, np));
      if (!cl_eat(cl, ",")) break;
    }
    cl_expect(cl, "⟩");
    lst = lem_mk_list(ne, elems);
    return lem_mk_enum(lem_intern_sym("ArchExpr.VecPack"), 1, &lst);
  }
  if (t->kind == CT_IDENT) {
    const char *op = t->text;
    const char *ib = map_int_bin_op(op);
    const char *iu = map_int_un_op(op);
    const char *cv = map_conv_op(op);
    cl->pos++;
    if (strcmp(op, "const") == 0) {
      LemVal a[2];
      a[0] = parse_core_type(cl);
      a[1] = parse_init_val(cl, w, a[0], 0, 0, NULL, NULL);
      return lem_mk_enum(lem_intern_sym("ArchExpr.ConstVal"), 2, a);
    }
    if (ib) {
      LemVal a[4];
      a[0] = lem_mk_enum(lem_intern_sym(ib), 0, NULL);
      a[1] = parse_core_type(cl);
      a[2] = parse_arch_expr(cl, w, pnames, np);
      cl_expect(cl, ",");
      a[3] = parse_arch_expr(cl, w, pnames, np);
      return lem_mk_enum(lem_intern_sym("ArchExpr.IntBin"), 4, a);
    }
    if (iu) {
      LemVal a[3];
      a[0] = lem_mk_enum(lem_intern_sym(iu), 0, NULL);
      a[1] = parse_core_type(cl);
      a[2] = parse_arch_expr(cl, w, pnames, np);
      return lem_mk_enum(lem_intern_sym("ArchExpr.IntUn"), 3, a);
    }
    if (strcmp(op, "icmp") == 0) {
      const char *pm = map_cmp_pred(cl_cur(cl)->text);
      LemVal a[4];
      if (!pm) cl_err(cl, "expected icmp predicate in arch_def");
      cl->pos++;
      a[0] = lem_mk_enum(lem_intern_sym(pm), 0, NULL);
      a[1] = parse_core_type(cl);
      a[2] = parse_arch_expr(cl, w, pnames, np);
      cl_expect(cl, ",");
      a[3] = parse_arch_expr(cl, w, pnames, np);
      return lem_mk_enum(lem_intern_sym("ArchExpr.ICmp"), 4, a);
    }
    if (cv) {
      LemVal a[4];
      a[0] = lem_mk_enum(lem_intern_sym(cv), 0, NULL);
      a[1] = parse_core_type(cl);
      a[2] = parse_arch_expr(cl, w, pnames, np);
      cl_expect(cl, "to");
      a[3] = parse_core_type(cl);
      return lem_mk_enum(lem_intern_sym("ArchExpr.Conv"), 4, a);
    }
    if (strcmp(op, "select") == 0) {
      LemVal a[3];
      (void)parse_core_type(cl);
      a[0] = parse_arch_expr(cl, w, pnames, np);
      cl_expect(cl, ",");
      (void)parse_core_type(cl);
      a[1] = parse_arch_expr(cl, w, pnames, np);
      cl_expect(cl, ",");
      a[2] = parse_arch_expr(cl, w, pnames, np);
      return lem_mk_enum(lem_intern_sym("ArchExpr.Select"), 3, a);
    }
    if (strcmp(op, "extractelement") == 0) {
      LemVal a[2];
      (void)parse_core_type(cl);
      a[0] = parse_arch_expr(cl, w, pnames, np);
      cl_expect(cl, ",");
      a[1] = parse_arch_expr(cl, w, pnames, np);
      return lem_mk_enum(lem_intern_sym("ArchExpr.ExtractElem"), 2, a);
    }
    if (strncmp(op, "reduce.", 7) == 0) {
      const char *sub = op + 7;
      const char *rop = NULL;
      LemVal a[3];
      if (strcmp(sub, "add") == 0) rop = "ReduceOp.Add";
      else if (strcmp(sub, "and") == 0) rop = "ReduceOp.And";
      else if (strcmp(sub, "or") == 0) rop = "ReduceOp.Or";
      else if (strcmp(sub, "xor") == 0) rop = "ReduceOp.Xor";
      else if (strcmp(sub, "umin") == 0) rop = "ReduceOp.UMin";
      else if (strcmp(sub, "umax") == 0) rop = "ReduceOp.UMax";
      else if (strcmp(sub, "smin") == 0) rop = "ReduceOp.SMin";
      else if (strcmp(sub, "smax") == 0) rop = "ReduceOp.SMax";
      else cl_err(cl, "unsupported reduce op in arch_def");
      a[0] = lem_mk_enum(lem_intern_sym(rop), 0, NULL);
      a[1] = parse_core_type(cl);
      a[2] = parse_arch_expr(cl, w, pnames, np);
      return lem_mk_enum(lem_intern_sym("ArchExpr.Reduce"), 3, a);
    }
    if (strcmp(op, "fhw.fma") == 0) {
      LemVal a[4];
      a[0] = parse_core_type(cl);
      a[1] = parse_arch_expr(cl, w, pnames, np);
      cl_expect(cl, ",");
      a[2] = parse_arch_expr(cl, w, pnames, np);
      cl_expect(cl, ",");
      a[3] = parse_arch_expr(cl, w, pnames, np);
      return lem_mk_enum(lem_intern_sym("ArchExpr.FhwFma"), 4, a);
    }
    if (strncmp(op, "fhw.", 4) == 0) {
      const char *sub = op + 4;
      const char *fb = NULL;
      LemVal a[4];
      if (strcmp(sub, "add") == 0) fb = "FhwBinOp.Add";
      else if (strcmp(sub, "sub") == 0) fb = "FhwBinOp.Sub";
      else if (strcmp(sub, "mul") == 0) fb = "FhwBinOp.Mul";
      else if (strcmp(sub, "div") == 0) fb = "FhwBinOp.Div";
      else if (strcmp(sub, "rem") == 0) fb = "FhwBinOp.Rem";
      else if (strcmp(sub, "min") == 0) fb = "FhwBinOp.Min";
      else if (strcmp(sub, "max") == 0) fb = "FhwBinOp.Max";
      if (fb) {
        a[0] = lem_mk_enum(lem_intern_sym(fb), 0, NULL);
        a[1] = parse_core_type(cl);
        a[2] = parse_arch_expr(cl, w, pnames, np);
        cl_expect(cl, ",");
        a[3] = parse_arch_expr(cl, w, pnames, np);
        return lem_mk_enum(lem_intern_sym("ArchExpr.FhwBin"), 4, a);
      }
    }
  }
  cl_err(cl, "unsupported arch_def expression");
  return lem_mk_unit();
}
#endif

#else
/* Header values are copied into the AST arena before the native snapshot dies.
   Only compiled Lemmy decides declaration boundaries and signature structure. */
typedef struct {
  const char *symbol;
  LemVal *param_types, *params, *results;
  size_t nparams, nresults;
  LemVal export_info, inline_hint;
  int cold;
} CoreSignature;

static const CTok *core_token(CoreLex *cl, size_t id) {
  return &cl->toks[cl->dense_tokens[id]];
}

static LemVal core_string(CoreLex *cl, size_t id) {
  const CTok *token = core_token(cl, id);
  return lem_mk_str_n(token->text, token->length);
}

static void core_parameter(CoreLex *cl, CoreSignature *sig, size_t binder, size_t type) {
  static const char *const names[2] = { "name", "ty" };
  LemVal fields[2];
  const char *name = core_token(cl, binder)->text;
  fields[0] = lem_mk_sym(name);
  fields[1] = cl->type_values[type];
  sig->param_types = core_grow(sig->param_types, sig->nparams, sizeof(*sig->param_types));
  sig->param_types[sig->nparams] = fields[1];
  CORE_APPEND(sig->params, sig->nparams, mk_rec_pairs("Param", 2, names, fields));
}

static CoreSignature core_header(CoreLex *cl, size_t body) {
  CoreSignature sig;
  size_t id, end = lem_native_body_field(&cl->native, body, 6u);
  size_t binder = cl->native.count, lists = 0;
  int is_c = 0;
  memset(&sig, 0, sizeof(sig));
  sig.export_info = lem_mk_none();
  sig.inline_hint = lem_mk_enum(lem_intern_sym("InlineHint.Default"), 0, NULL);
  for (id = lem_native_body_field(&cl->native, body, 5u); id < end; id++) {
    size_t role = (size_t)lem_native_table_word(cl->native.events, id * 2u);
    size_t token = (size_t)lem_native_table_word(cl->native.events, id * 2u + 1u);
    if (role == 7u || role == 17u) sig.symbol = core_token(cl, token)->text;
    else if (role == 14u) is_c = 1;
    else if (role == 15u) {
      static const char *const names[2] = { "is_c", "export_sym" };
      LemVal fields[2];
      fields[0] = lem_mk_bool(is_c);
      fields[1] = core_string(cl, token);
      sig.export_info = lem_mk_some(mk_rec_pairs("ExportSpec", 2, names, fields));
    } else if (role == 16u) {
      sig.inline_hint = lem_mk_enum(lem_intern_sym(
        strcmp(core_token(cl, token)->text, "always") == 0 ?
        "InlineHint.Always" : "InlineHint.Never"), 0, NULL);
    } else if (role == 18u) sig.cold = 1;
    else if (role == 12u) lists++;
    else if (role == 8u) binder = token;
    else if (role == 1u) {
      if (lists == 1u) core_parameter(cl, &sig, binder, token);
      else CORE_APPEND(sig.results, sig.nresults, cl->type_values[token]);
    }
  }
  return sig;
}

static CoreSignature core_signature(CoreLex *cl, size_t item) {
  CoreSignature sig;
  size_t id, begin, count = cl->native.count;
  if (lem_native_item_field(&cl->native, item, 0u) == 4u)
    return core_header(cl, lem_native_item_field(&cl->native, item, 3u));
  memset(&sig, 0, sizeof(sig));
  begin = lem_native_item_field(&cl->native, item, 1u);
  sig.symbol = core_token(cl, lem_native_decl_field(&cl->native, begin, 1u))->text;
  for (id = lem_native_decl_field(&cl->native, begin, 7u); id != count;
       id = lem_native_decl_field(&cl->native, id, 10u))
    core_parameter(cl, &sig, id, lem_native_decl_field(&cl->native, id, 9u));
  for (id = lem_native_decl_field(&cl->native, begin, 8u); id != count;
       id = lem_native_decl_field(&cl->native, id, 10u))
    CORE_APPEND(sig.results, sig.nresults, cl->type_values[id]);
  return sig;
}

typedef struct {
  CoreSignature header;
  size_t row;
} CoreBlockHeader;

typedef struct {
  CoreLex *lex;
  size_t at, end;
  uint64_t width;
} CoreFlow;

static size_t core_event_role(const CoreFlow *flow) {
  return flow->at == flow->end ? 0u :
    (size_t)lem_native_table_word(flow->lex->native.events, flow->at * 2u);
}

static size_t core_event_take(CoreFlow *flow, size_t role) {
  size_t token;
  if (core_event_role(flow) != role) cl_err(flow->lex, "invalid indexed control-flow event");
  token = (size_t)lem_native_table_word(flow->lex->native.events, flow->at * 2u + 1u);
  flow->at++;
  return token;
}

static const SigEntry *core_find_signature(const CoreLex *cl, const SigEntry *sigs, size_t count, const char *name) {
  if (cl && cl->fsig_idx.sigs == sigs) return sig_index_find(&cl->fsig_idx, sigs, count, name);
  if (cl && cl->bsig_idx.sigs == sigs) return sig_index_find(&cl->bsig_idx, sigs, count, name);
  return sig_index_find(NULL, sigs, count, name);
}

static LemVal core_flow_operand(CoreFlow *flow, LemVal type) {
  size_t token = core_event_take(flow, 2u);
  flow->lex->pos = flow->lex->dense_tokens[token];
  return parse_operand(flow->lex, flow->width, type);
}

/* Operand roots are single events even for nested aggregate constants.
   The next non-operand event ends an argument list; optional empty lists
   retain their opener, but both forms produce the same empty AST list. */
static LemVal core_flow_arguments(CoreFlow *flow, const LemVal *types, size_t ntypes) {
  LemVal *args = NULL;
  size_t count = 0;
  if (core_event_role(flow) == 4u) {
    (void)core_event_take(flow, 4u);
    while (core_event_role(flow) == 2u) {
      LemVal type = count < ntypes ? types[count] :
        lem_mk_enum(lem_intern_sym("CoreType.I64"), 0, NULL);
      CORE_APPEND(args, count, core_flow_operand(flow, type));
    }
  }
  return lem_mk_list(count, args);
}

static void core_flow_edge(CoreFlow *flow, const SigEntry *sigs, size_t count,
                           LemVal *label, LemVal *args) {
  size_t token = core_event_take(flow, 3u);
  const char *name = core_token(flow->lex, token)->text;
  const SigEntry *sig = core_find_signature(flow->lex, sigs, count, name);
  *label = lem_mk_sym(name);
  *args = core_flow_arguments(flow, sig ? sig->param_tys : NULL, sig ? sig->nparams : 0);
}

static LemVal core_event_type(CoreFlow *flow) {
  return flow->lex->type_values[core_event_take(flow, 1u)];
}

static LemVal core_vector_type(CoreFlow *flow) {
  LemVal type = core_event_type(flow);
  if (strcmp(lem_sym_str(type.v.en->var_sym), "CoreType.Vec") != 0)
    cl_err(flow->lex, "expected vector type");
  return type;
}

static const char *core_event_text(CoreFlow *flow, size_t role) {
  return core_token(flow->lex, core_event_take(flow, role))->text;
}

static LemVal core_event_integer(CoreFlow *flow) {
  return lem_mk_int_str(core_event_text(flow, 11u));
}

static LemVal core_optional_integer(CoreFlow *flow, uint64_t fallback) {
  return core_event_role(flow) == 11u ? core_event_integer(flow) : lem_mk_u64(fallback);
}

static LemVal core_event_type_list(CoreFlow *flow) {
  size_t open = core_event_take(flow, 12u);
  size_t close = (size_t)lem_native_table_word(flow->lex->native.mates, open);
  LemVal *types = NULL;
  size_t count = 0;
  while (core_event_role(flow) == 1u &&
         lem_native_table_word(flow->lex->native.events, flow->at * 2u + 1u) < close)
    CORE_APPEND(types, count, core_event_type(flow));
  return lem_mk_list(count, types);
}

static LemVal core_list_arguments(CoreFlow *flow, LemVal types) {
  return core_flow_arguments(flow, types.v.seq->items, types.v.seq->len);
}

static LemVal core_vector_like(LemVal vector, LemVal element) {
  LemVal args[2] = { vector.v.en->args[0], element };
  return lem_mk_enum(lem_intern_sym("CoreType.Vec"), 2, args);
}

/* These mappings convert recognized spellings to the existing AST ABI;
   instruction shape, qualifiers, and child boundaries come from Lemmy. */
static LemVal core_instruction_choice(CoreLex *cl, const char *group, const char *word) {
  static const struct { const char *group, *word, *value; } choices[] = {
    { "MemOrd", "relaxed", "MemOrd.Relaxed" },
    { "MemOrd", "acquire", "MemOrd.Acquire" },
    { "MemOrd", "release", "MemOrd.Release" },
    { "MemOrd", "acq_rel", "MemOrd.AcqRel" },
    { "MemOrd", "seq_cst", "MemOrd.SeqCst" },
    { "ReduceOp", "add", "ReduceOp.Add" },
    { "ReduceOp", "and", "ReduceOp.And" },
    { "ReduceOp", "or", "ReduceOp.Or" },
    { "ReduceOp", "xor", "ReduceOp.Xor" },
    { "ReduceOp", "umin", "ReduceOp.UMin" },
    { "ReduceOp", "umax", "ReduceOp.UMax" },
    { "ReduceOp", "smin", "ReduceOp.SMin" },
    { "ReduceOp", "smax", "ReduceOp.SMax" },
    { "RmwOp", "xchg", "RmwOp.Xchg" },
    { "RmwOp", "add", "RmwOp.Add" },
    { "RmwOp", "sub", "RmwOp.Sub" },
    { "RmwOp", "and", "RmwOp.And" },
    { "RmwOp", "nand", "RmwOp.Nand" },
    { "RmwOp", "or", "RmwOp.Or" },
    { "RmwOp", "xor", "RmwOp.Xor" },
    { "RmwOp", "umin", "RmwOp.UMin" },
    { "RmwOp", "umax", "RmwOp.UMax" },
    { "RmwOp", "smin", "RmwOp.SMin" },
    { "RmwOp", "smax", "RmwOp.SMax" },
    { "FhwBinOp", "add", "FhwBinOp.Add" },
    { "FhwBinOp", "sub", "FhwBinOp.Sub" },
    { "FhwBinOp", "mul", "FhwBinOp.Mul" },
    { "FhwBinOp", "div", "FhwBinOp.Div" },
    { "FhwBinOp", "rem", "FhwBinOp.Rem" },
    { "FhwBinOp", "min", "FhwBinOp.Min" },
    { "FhwBinOp", "max", "FhwBinOp.Max" },
    { "FhwUnOp", "neg", "FhwUnOp.Neg" },
    { "FhwUnOp", "abs", "FhwUnOp.Abs" },
    { "FhwUnOp", "sqrt", "FhwUnOp.Sqrt" },
    { "FhwFastBinOp", "add", "FhwFastBinOp.Add" },
    { "FhwFastBinOp", "sub", "FhwFastBinOp.Sub" },
    { "FhwFastBinOp", "mul", "FhwFastBinOp.Mul" },
    { "FhwFastBinOp", "div", "FhwFastBinOp.Div" },
    { "FhwFastBinOp", "rem", "FhwFastBinOp.Rem" },
    { "FhwFastBinOp", "min", "FhwFastBinOp.Min" },
    { "FhwFastBinOp", "max", "FhwFastBinOp.Max" },
    { "FhwFastUnOp", "sqrt", "FhwFastUnOp.Sqrt" },
    { "FhwFastUnOp", "rcp", "FhwFastUnOp.Rcp" },
    { "FhwFastUnOp", "rsqrt", "FhwFastUnOp.Rsqrt" },
    { "FhwFastUnOp", "sin", "FhwFastUnOp.Sin" },
    { "FhwFastUnOp", "cos", "FhwFastUnOp.Cos" },
    { "FhwFastUnOp", "exp2", "FhwFastUnOp.Exp2" },
    { "FhwFastUnOp", "log2", "FhwFastUnOp.Log2" },
    { "FhwCvtOp", "fptrunc", "FhwCvtOp.FpTrunc" },
    { "FhwCvtOp", "fpext", "FhwCvtOp.FpExt" },
    { "FhwCvtOp", "uitofp", "FhwCvtOp.UiToFp" },
    { "FhwCvtOp", "sitofp", "FhwCvtOp.SiToFp" },
    { "FhwCvtOp", "fptoui", "FhwCvtOp.FpToUi" },
    { "FhwCvtOp", "fptosi", "FhwCvtOp.FpToSi" },
    { "FhwCvtOp", "fptoui.sat", "FhwCvtOp.FpToUiSat" },
    { "FhwCvtOp", "fptosi.sat", "FhwCvtOp.FpToSiSat" },
    { "FCmpPred", "oeq", "FCmpPred.Oeq" },
    { "FCmpPred", "one", "FCmpPred.One" },
    { "FCmpPred", "olt", "FCmpPred.Olt" },
    { "FCmpPred", "ole", "FCmpPred.Ole" },
    { "FCmpPred", "ogt", "FCmpPred.Ogt" },
    { "FCmpPred", "oge", "FCmpPred.Oge" },
    { "FCmpPred", "ord", "FCmpPred.Ord" },
    { "FCmpPred", "uno", "FCmpPred.Uno" },
    { "FCmpPred", "ueq", "FCmpPred.Ueq" },
    { "FCmpPred", "une", "FCmpPred.Une" },
    { "FCmpPred", "ult", "FCmpPred.Ult" },
    { "FCmpPred", "ule", "FCmpPred.Ule" },
    { "FCmpPred", "ugt", "FCmpPred.Ugt" },
    { "FCmpPred", "uge", "FCmpPred.Uge" },
    { "PrefetchRw", "read", "PrefetchRw.Read" },
    { "PrefetchRw", "write", "PrefetchRw.Write" },
    { "PrefetchLvl", "L1", "PrefetchLvl.L1" },
    { "PrefetchLvl", "L2", "PrefetchLvl.L2" },
    { "PrefetchLvl", "L3", "PrefetchLvl.L3" },
    { "PrefetchLvl", "stream", "PrefetchLvl.Stream" },
    { "Target", "x86_64", "Target.X86_64" },
    { "Target", "aarch64", "Target.Aarch64" },
    { "Target", "spirv", "Target.SpirV" },
    { "Target", "wgsl", "Target.Wgsl" },
  };
  size_t i;
  for (i = 0; i < sizeof(choices) / sizeof(choices[0]); i++)
    if (strcmp(group, choices[i].group) == 0 && strcmp(word, choices[i].word) == 0)
      return lem_mk_enum(lem_intern_sym(choices[i].value), 0, NULL);
  cl_err(cl, "unknown indexed instruction choice");
  return lem_mk_unit();
}

static LemVal core_qualifier(CoreFlow *flow, const char *group) {
  return core_instruction_choice(flow->lex, group, core_event_text(flow, 10u));
}

static LemVal core_instruction(CoreLex *cl, uint64_t width, size_t row,
                               const SigEntry *functions, size_t nfunctions) {
  CoreFlow flow;
  LemVal *dsts = NULL, a[8], type, other;
  LemVal ptr = lem_mk_enum(lem_intern_sym("CoreType.Ptr"), 0, NULL);
  LemVal iptr = lem_mk_enum(lem_intern_sym("CoreType.IPtr"), 0, NULL);
  LemVal i1 = lem_mk_enum(lem_intern_sym("CoreType.I1"), 0, NULL);
  LemVal i8 = lem_mk_enum(lem_intern_sym("CoreType.I8"), 0, NULL);
  LemVal i32 = lem_mk_enum(lem_intern_sym("CoreType.I32"), 0, NULL);
  LemVal i64 = lem_mk_enum(lem_intern_sym("CoreType.I64"), 0, NULL);
  size_t ndsts = 0, nargs = 0, shape = lem_native_body_field(&cl->native, row, 1u);
  const char *op, *mapped, *tag = NULL;
  flow.lex = cl; flow.width = width;
  flow.at = lem_native_body_field(&cl->native, row, 5u);
  flow.end = lem_native_body_field(&cl->native, row, 6u);
  while (core_event_role(&flow) == 8u)
    CORE_APPEND(dsts, ndsts, lem_mk_sym(core_event_text(&flow, 8u)));
  op = core_event_text(&flow, 9u);
  /* Non-call result arity has already been checked by the syntax assembler. */
  if (ndsts) a[0] = dsts[0];
  switch (shape) {
    case 1: case 2: case 6:
      mapped = shape == 1u ? map_int_bin_op(op) :
               shape == 2u ? map_int_un_op(op) : map_conv_op(op);
      if (mapped) {
        a[1] = lem_mk_enum(lem_intern_sym(mapped), 0, NULL);
        tag = shape == 1u ? "Instr.IntBin" : shape == 2u ? "Instr.IntUn" : "Instr.Conv";
      } else if (strncmp(op, "fhw.fast.", 9u) == 0) {
        a[1] = core_instruction_choice(cl, shape == 1u ? "FhwFastBinOp" : "FhwFastUnOp", op + 9);
        tag = shape == 1u ? "Instr.FhwFastBin" : "Instr.FhwFastUn";
      } else {
        a[1] = core_instruction_choice(cl, shape == 1u ? "FhwBinOp" :
          shape == 2u ? "FhwUnOp" : "FhwCvtOp", op + 4);
        tag = shape == 1u ? "Instr.FhwBin" : shape == 2u ? "Instr.FhwUn" : "Instr.FhwCvt";
      }
      a[2] = core_event_type(&flow);
      a[3] = core_flow_operand(&flow, a[2]);
      nargs = 4;
      if (shape == 1u) a[nargs++] = core_flow_operand(&flow, a[2]);
      else if (shape == 6u) a[nargs++] = core_event_type(&flow);
      break;
    case 3:
      tag = "Instr.IntOvf"; nargs = 6;
      a[1] = dsts[1]; a[2] = lem_mk_enum(lem_intern_sym(map_ovf_op(op)), 0, NULL);
      a[3] = core_event_type(&flow);
      a[4] = core_flow_operand(&flow, a[3]); a[5] = core_flow_operand(&flow, a[3]);
      break;
    case 4: case 5:
      tag = shape == 4u ? "Instr.ICmp" : "Instr.FhwCmp"; nargs = 5;
      a[1] = shape == 4u ? lem_mk_enum(lem_intern_sym(map_cmp_pred(core_event_text(&flow, 10u))), 0, NULL) :
        core_qualifier(&flow, "FCmpPred");
      a[2] = core_event_type(&flow);
      a[3] = core_flow_operand(&flow, a[2]); a[4] = core_flow_operand(&flow, a[2]);
      break;
    case 7:
      tag = "Instr.Bitpack"; nargs = 3;
      type = core_vector_type(&flow);
      a[1] = bit_vector_lanes(cl, type); a[2] = core_flow_operand(&flow, type);
      break;
    case 8:
      tag = "Instr.Bitunpack"; nargs = 3;
      type = core_event_type(&flow); a[2] = core_flow_operand(&flow, type);
      other = core_vector_type(&flow); a[1] = bitunpack_lanes(cl, width, type, other);
      break;
    case 9:
      tag = "Instr.Select"; nargs = 6;
      a[1] = core_event_type(&flow); a[2] = core_flow_operand(&flow, a[1]);
      a[3] = core_event_type(&flow); a[4] = core_flow_operand(&flow, a[3]);
      a[5] = core_flow_operand(&flow, a[3]);
      break;
    case 10:
      tag = "Instr.FhwFma"; nargs = 5;
      a[1] = core_event_type(&flow); a[2] = core_flow_operand(&flow, a[1]);
      a[3] = core_flow_operand(&flow, a[1]); a[4] = core_flow_operand(&flow, a[1]);
      break;
    case 11:
      tag = "Instr.Const"; nargs = 3;
      a[1] = core_event_type(&flow); other = core_flow_operand(&flow, a[1]);
      a[2] = other.v.en->args[1];
      break;
    case 12:
      tag = "Instr.Addr"; nargs = 2; a[1] = lem_mk_sym(core_event_text(&flow, 7u));
      break;
    case 13:
      tag = "Instr.PtrAdd"; nargs = 4;
      a[1] = core_flow_operand(&flow, ptr); a[2] = core_flow_operand(&flow, iptr);
      a[3] = core_optional_integer(&flow, 1u);
      break;
    case 14: case 15:
      tag = shape == 14u ? "Instr.FieldPtr" : "Instr.ElemPtr"; nargs = 4;
      a[1] = core_event_type(&flow); a[2] = core_flow_operand(&flow, ptr);
      a[3] = shape == 14u ? core_event_integer(&flow) : core_flow_operand(&flow, iptr);
      break;
    case 16:
      tag = "Instr.ExtractValue"; nargs = 4;
      a[1] = core_event_type(&flow); a[2] = core_flow_operand(&flow, a[1]);
      a[3] = core_event_integer(&flow);
      break;
    case 17: {
      CoreFlow index;
      tag = "Instr.InsertValue"; nargs = 5;
      a[1] = core_event_type(&flow); a[2] = core_flow_operand(&flow, a[1]);
      index = flow; (void)core_event_take(&index, 2u);
      a[4] = core_event_integer(&index);
      other = lem_fn_agg_elem_type(lem_mk_u64(width), a[1], a[4]);
      type = strcmp(lem_sym_str(other.v.en->var_sym), "some") == 0 ? other.v.en->args[0] : i64;
      a[3] = core_flow_operand(&flow, type); (void)core_event_integer(&flow);
      break;
    }
    case 18:
      tag = "Instr.Splat"; nargs = 4;
      type = core_vector_type(&flow); a[1] = type.v.en->args[0]; a[2] = type.v.en->args[1];
      a[3] = core_flow_operand(&flow, a[2]);
      break;
    case 19: case 20:
      tag = shape == 19u ? "Instr.ExtractElement" : "Instr.InsertElement";
      a[1] = core_vector_type(&flow); a[2] = core_flow_operand(&flow, a[1]); nargs = 3;
      if (shape == 20u) a[nargs++] = core_flow_operand(&flow, a[1].v.en->args[1]);
      a[nargs++] = core_flow_operand(&flow, i32);
      break;
    case 21: {
      LemVal *masks = NULL;
      size_t count = 0;
      tag = "Instr.Shuffle"; nargs = 5;
      a[1] = core_vector_type(&flow); a[2] = core_flow_operand(&flow, a[1]);
      a[3] = core_flow_operand(&flow, a[1]); (void)core_event_take(&flow, 13u);
      while (core_event_role(&flow) == 11u) CORE_APPEND(masks, count, core_event_integer(&flow));
      a[4] = lem_mk_list(count, masks);
      break;
    }
    case 22:
      type = core_vector_type(&flow);
      if (strncmp(op, "reduce.", 7u) == 0) {
        tag = "Instr.Reduce"; nargs = 4;
        a[1] = core_instruction_choice(cl, "ReduceOp", op + 7);
        a[2] = type; a[3] = core_flow_operand(&flow, type);
      } else {
        tag = strcmp(op, "fhw.fast.reduce.add") == 0 ? "Instr.FhwFastReduceAdd" : "Instr.FhwReduceTree";
        nargs = 3; a[1] = type; a[2] = core_flow_operand(&flow, type);
      }
      break;
    case 23:
      tag = "Instr.FhwReduceSeq"; nargs = 4;
      a[1] = core_vector_type(&flow); a[2] = core_flow_operand(&flow, a[1].v.en->args[1]);
      a[3] = core_flow_operand(&flow, a[1]);
      break;
    case 24:
      tag = "Instr.Alloca"; nargs = 3;
      a[1] = core_event_type(&flow); a[2] = core_optional_integer(&flow, 0u);
      break;
    case 25: case 28:
      tag = shape == 25u ? "Instr.Load" : "Instr.LoadIo"; nargs = 3;
      a[1] = core_event_type(&flow); a[2] = core_flow_operand(&flow, ptr);
      if (shape == 25u) a[nargs++] = core_optional_integer(&flow, 0u);
      break;
    case 26: case 29:
      tag = shape == 26u ? "Instr.Store" : "Instr.StoreIo"; nargs = 3;
      a[0] = core_event_type(&flow); a[1] = core_flow_operand(&flow, a[0]);
      a[2] = core_flow_operand(&flow, ptr);
      if (shape == 26u) a[nargs++] = core_optional_integer(&flow, 0u);
      break;
    case 27:
      tag = "Instr.Prefetch"; nargs = 3;
      a[0] = core_qualifier(&flow, "PrefetchRw"); a[1] = core_qualifier(&flow, "PrefetchLvl");
      a[2] = core_flow_operand(&flow, ptr);
      break;
    case 30:
      tag = strcmp(op, "gather") == 0 ? "Instr.Gather" : "Instr.LoadMask"; nargs = 6;
      a[1] = core_vector_type(&flow);
      type = strcmp(op, "gather") == 0 ? core_vector_like(a[1], ptr) : ptr;
      a[2] = core_flow_operand(&flow, type);
      a[3] = core_flow_operand(&flow, core_vector_like(a[1], i1));
      a[4] = core_flow_operand(&flow, a[1]); a[5] = core_optional_integer(&flow, 0u);
      break;
    case 31:
      tag = strcmp(op, "scatter") == 0 ? "Instr.Scatter" : "Instr.StoreMask"; nargs = 5;
      a[0] = core_vector_type(&flow); a[1] = core_flow_operand(&flow, a[0]);
      type = strcmp(op, "scatter") == 0 ? core_vector_like(a[0], ptr) : ptr;
      a[2] = core_flow_operand(&flow, type);
      a[3] = core_flow_operand(&flow, core_vector_like(a[0], i1));
      a[4] = core_optional_integer(&flow, 0u);
      break;
    case 32:
      tag = strcmp(op, "memcpy") == 0 ? "Instr.Memcpy" : "Instr.Memset"; nargs = 3;
      a[0] = core_flow_operand(&flow, ptr);
      a[1] = core_flow_operand(&flow, strcmp(op, "memcpy") == 0 ? ptr : i8);
      a[2] = core_flow_operand(&flow, iptr);
      break;
    case 33:
      tag = "Instr.AtomicLoad"; nargs = 4;
      a[1] = core_qualifier(&flow, "MemOrd"); a[2] = core_event_type(&flow);
      a[3] = core_flow_operand(&flow, ptr);
      break;
    case 34:
      tag = "Instr.AtomicStore"; nargs = 4;
      a[0] = core_qualifier(&flow, "MemOrd"); a[1] = core_event_type(&flow);
      a[2] = core_flow_operand(&flow, a[1]); a[3] = core_flow_operand(&flow, ptr);
      break;
    case 35:
      tag = "Instr.AtomicRmw"; nargs = 6;
      a[1] = core_qualifier(&flow, "MemOrd"); a[2] = core_qualifier(&flow, "RmwOp");
      a[3] = core_event_type(&flow); a[4] = core_flow_operand(&flow, ptr);
      a[5] = core_flow_operand(&flow, a[3]);
      break;
    case 36:
      tag = "Instr.AtomicCmpxchg"; nargs = 8; a[1] = dsts[1];
      a[2] = core_qualifier(&flow, "MemOrd"); a[3] = core_qualifier(&flow, "MemOrd");
      a[4] = core_event_type(&flow); a[5] = core_flow_operand(&flow, ptr);
      a[6] = core_flow_operand(&flow, a[4]); a[7] = core_flow_operand(&flow, a[4]);
      break;
    case 37:
      tag = "Instr.AtomicFence"; nargs = 1; a[0] = core_qualifier(&flow, "MemOrd");
      break;
    case 38:
      tag = "Instr.ThreadSpawn"; nargs = 3;
      a[1] = core_flow_operand(&flow, ptr); a[2] = core_flow_operand(&flow, ptr);
      break;
    case 39:
      tag = "Instr.ThreadJoin"; nargs = 2; a[1] = core_flow_operand(&flow, i64);
      break;
    case 40: {
      size_t length = strlen(op + 5);
      char *path = lem_alloc(length + 1u), *feature, *name;
      memcpy(path, op + 5, length + 1u);
      feature = strchr(path, '.');
      if (!feature) cl_err(cl, "missing architecture feature");
      *feature++ = '\0'; name = strchr(feature, '.');
      if (!name) cl_err(cl, "missing architecture operation");
      *name++ = '\0';
      tag = "Instr.ArchOp"; nargs = 7;
      a[1] = core_instruction_choice(cl, "Target", path);
      a[2] = lem_mk_sym(feature); a[3] = lem_mk_sym(name);
      a[4] = core_event_type_list(&flow); a[5] = core_event_type(&flow);
      a[6] = core_list_arguments(&flow, a[4]);
      break;
    }
    case 41: {
      const char *callee = core_event_text(&flow, 7u);
      const SigEntry *sig = core_find_signature(cl, functions, nfunctions, callee);
      tag = "Instr.Call"; nargs = 3;
      a[0] = lem_mk_list(ndsts, dsts); a[1] = lem_mk_sym(callee);
      a[2] = core_flow_arguments(&flow, sig ? sig->param_tys : NULL, sig ? sig->nparams : 0);
      break;
    }
    case 42:
      tag = "Instr.CallInd"; nargs = 6; a[0] = lem_mk_list(ndsts, dsts);
      a[1] = lem_mk_bool(core_event_role(&flow) == 14u);
      if (a[1].v.b) (void)core_event_take(&flow, 14u);
      a[2] = core_event_type_list(&flow); a[3] = core_event_type_list(&flow);
      a[4] = core_flow_operand(&flow, ptr); a[5] = core_list_arguments(&flow, a[2]);
      break;
    default: cl_err(cl, "unknown indexed instruction shape");
  }
  if (flow.at != flow.end) cl_err(cl, "unused indexed instruction events");
  cl->pos = cl->dense_ends[lem_native_body_field(&cl->native, row, 3u)];
  return lem_mk_enum(lem_intern_sym(tag), nargs, a);
}

/* Only reachable expression nodes are materialized. The stack is reused by
   definitions in this source; indexed child links replace C recursion. */
struct CoreArchFrame {
  size_t id, child, index, arity;
  LemVal args[3], vector;
};

static LemVal core_arch_finish(CoreLex *cl, const CoreArchFrame *frame) {
  size_t id = frame->id, tag = cl->native.arch_tags[id], n = 0;
  const char *op = core_token(cl, id)->text, *mapped, *name = NULL;
  LemVal a[4], type = lem_mk_unit();
  if (tag != 2u && tag != 10u)
    type = cl->type_values[lem_native_arch_field(&cl->native, id, 3u)];
  switch (tag) {
    case 2: return frame->args[0];
    case 4:
      mapped = map_int_bin_op(op);
      if (mapped) {
        name = "ArchExpr.IntBin";
        a[0] = lem_mk_enum(lem_intern_sym(mapped), 0, NULL);
      } else {
        name = "ArchExpr.FhwBin";
        a[0] = core_instruction_choice(cl, "FhwBinOp", op + 4);
      }
      n = 4; a[1] = type; a[2] = frame->args[0]; a[3] = frame->args[1];
      break;
    case 5:
      mapped = map_int_un_op(op);
      if (!mapped) cl_err(cl, "unsupported arch_def unary expression");
      name = "ArchExpr.IntUn"; n = 3;
      a[0] = lem_mk_enum(lem_intern_sym(mapped), 0, NULL);
      a[1] = type; a[2] = frame->args[0];
      break;
    case 6:
      mapped = map_cmp_pred(core_token(cl, lem_native_arch_field(&cl->native, id, 6u))->text);
      name = "ArchExpr.ICmp"; n = 4;
      a[0] = lem_mk_enum(lem_intern_sym(mapped), 0, NULL);
      a[1] = type; a[2] = frame->args[0]; a[3] = frame->args[1];
      break;
    case 7:
      mapped = map_conv_op(op);
      if (!mapped) cl_err(cl, "unsupported arch_def conversion expression");
      name = "ArchExpr.Conv"; n = 4;
      a[0] = lem_mk_enum(lem_intern_sym(mapped), 0, NULL);
      a[1] = type; a[2] = frame->args[0];
      a[3] = cl->type_values[lem_native_arch_field(&cl->native, id, 4u)];
      break;
    case 8:
      name = "ArchExpr.Select"; n = 3;
      a[0] = frame->args[0]; a[1] = frame->args[1]; a[2] = frame->args[2];
      break;
    case 9:
      name = "ArchExpr.ExtractElem"; n = 2;
      a[0] = frame->args[0]; a[1] = frame->args[1];
      break;
    case 10:
      name = "ArchExpr.VecPack"; n = 1; a[0] = frame->vector;
      break;
    case 11:
      if (strncmp(op, "reduce.", 7u)) cl_err(cl, "unsupported arch_def reduction expression");
      name = "ArchExpr.Reduce"; n = 3;
      a[0] = core_instruction_choice(cl, "ReduceOp", op + 7);
      a[1] = type; a[2] = frame->args[0];
      break;
    case 12:
      name = "ArchExpr.FhwFma"; n = 4;
      a[0] = type; a[1] = frame->args[0]; a[2] = frame->args[1]; a[3] = frame->args[2];
      break;
    default: cl_err(cl, "invalid indexed architecture expression");
  }
  return lem_mk_enum(lem_intern_sym(name), n, a);
}

static LemVal core_arch_expression(CoreLex *cl, uint64_t width, size_t id,
                                    const char *const *names, size_t nparams) {
  size_t depth = 0;
  for (;;) {
    unsigned tag = cl->native.arch_tags[id];
    LemVal value;
    if (tag == 1u) {
      const char *name = core_token(cl, id)->text;
      size_t param;
      for (param = 0; param < nparams; param++) if (!strcmp(name, names[param])) break;
      if (param == nparams) cl_err(cl, "unknown arch_def parameter");
      value = lem_mk_u64(param);
      value = lem_mk_enum(lem_intern_sym("ArchExpr.Arg"), 1, &value);
    } else if (tag == 3u) {
      LemVal a[2];
      a[0] = cl->type_values[lem_native_arch_field(&cl->native, id, 3u)];
      cl->pos = cl->dense_tokens[lem_native_arch_field(&cl->native, id, 5u)];
      a[1] = parse_init_val(cl, width, a[0], 0, 0, NULL, NULL);
      value = lem_mk_enum(lem_intern_sym("ArchExpr.ConstVal"), 2, a);
    } else {
      CoreArchFrame frame;
      memset(&frame, 0, sizeof(frame));
      if (tag < 2u || tag > 12u) cl_err(cl, "invalid indexed architecture expression");
      frame.id = id;
      frame.child = lem_native_arch_field(&cl->native, id, 1u);
      frame.arity = tag == 8u || tag == 12u ? 3u :
        tag == 4u || tag == 6u || tag == 9u ? 2u : 1u;
      if (tag == 10u) {
        size_t child = frame.child, close = lem_native_arch_field(&cl->native, id, 0u) - 1u;
        frame.arity = 0;
        while (child < close) {
          frame.arity++;
          child = lem_native_arch_field(&cl->native, child, 0u) + 1u;
        }
        frame.vector = lem_mk_list(frame.arity, NULL);
      }
      if (depth == cl->arch_capacity) {
        size_t capacity = cl->arch_capacity ? cl->arch_capacity * 2u : 16u;
        CoreArchFrame *grown;
        if (capacity < cl->arch_capacity || capacity > SIZE_MAX / sizeof(*grown))
          cl_err(cl, "architecture expression stack too large");
        grown = lem_alloc(capacity * sizeof(*grown));
        if (depth) memcpy(grown, cl->arch_frames, depth * sizeof(*grown));
        cl->arch_frames = grown; cl->arch_capacity = capacity;
      }
      cl->arch_frames[depth++] = frame;
      id = frame.child;
      continue;
    }
    while (depth) {
      CoreArchFrame *frame = &cl->arch_frames[depth - 1u];
      if (cl->native.arch_tags[frame->id] == 10u) {
        frame->vector.v.seq->items[frame->index++] = value;
        frame->child = lem_native_arch_field(&cl->native, frame->child, 0u) + 1u;
      } else {
        frame->args[frame->index++] = value;
        if (frame->index < frame->arity)
          frame->child = lem_native_arch_field(&cl->native, frame->id, frame->index == 1u ? 2u : 7u);
      }
      if (frame->index < frame->arity) { id = frame->child; break; }
      value = core_arch_finish(cl, frame);
      depth--;
    }
    if (!depth) return value;
  }
}

static LemVal core_arch_definition(CoreLex *cl, uint64_t width, size_t item) {
  static const char *const fields[6] = { "arch_target", "feature", "op_name", "param_tys", "res_ty", "body" };
  CoreFlow flow;
  LemVal a[6], *types = NULL;
  const char **names = NULL, *spelling;
  char *path, *feature, *operation;
  size_t nparams = 0;
  flow.lex = cl; flow.width = width;
  flow.at = lem_native_item_field(&cl->native, item, 5u);
  flow.end = lem_native_item_field(&cl->native, item, 6u);
  spelling = core_event_text(&flow, 19u);
  path = lem_alloc(strlen(spelling) + 1u); strcpy(path, spelling);
  feature = strchr(path, '.');
  if (!feature) cl_err(cl, "expected target.feature.op");
  *feature++ = '\0'; operation = strchr(feature, '.');
  if (!operation) cl_err(cl, "expected target.feature.op");
  *operation++ = '\0';
  a[0] = core_instruction_choice(cl, "Target", path);
  a[1] = lem_mk_sym(feature); a[2] = lem_mk_sym(operation);
  (void)core_event_take(&flow, 12u);
  while (core_event_role(&flow) == 8u) {
    names = core_grow(names, nparams, sizeof(*names));
    names[nparams] = core_event_text(&flow, 8u);
    CORE_APPEND(types, nparams, core_event_type(&flow));
  }
  a[3] = lem_mk_list(nparams, types); a[4] = core_event_type(&flow);
  if (flow.at != flow.end) cl_err(cl, "unused indexed architecture header events");
  a[5] = core_arch_expression(cl, width, lem_native_item_field(&cl->native, item, 7u), names, nparams);
  cl->pos = cl->dense_ends[lem_native_item_field(&cl->native, item, 2u)];
  return mk_rec_pairs("ArchOpDef", 6, fields, a);
}

static LemVal core_terminator(CoreLex *cl, uint64_t width, size_t row,
    const SigEntry *blocks, size_t nblocks, const SigEntry *fns, size_t nfns,
    const LemVal *results, size_t nresults) {
  static const char *const tags[] = { "", "Term.Jmp", "Term.Br", "Term.Switch",
    "Term.Ret", "Term.Become", "Term.Trap", "Term.Unreachable" };
  CoreFlow flow;
  LemVal args[5];
  size_t nargs = 0, tag = lem_native_body_field(&cl->native, row, 1u);
  flow.lex = cl; flow.width = width;
  flow.at = lem_native_body_field(&cl->native, row, 5u);
  flow.end = lem_native_body_field(&cl->native, row, 6u);
  if (tag == 1u) {
    core_flow_edge(&flow, blocks, nblocks, &args[0], &args[1]);
    nargs = 2;
  } else if (tag == 2u) {
    args[0] = core_flow_operand(&flow, lem_mk_enum(lem_intern_sym("CoreType.I1"), 0, NULL));
    core_flow_edge(&flow, blocks, nblocks, &args[1], &args[2]);
    core_flow_edge(&flow, blocks, nblocks, &args[3], &args[4]);
    nargs = 5;
  } else if (tag == 3u) {
    static const char *const names[3] = { "lit_val", "target", "args" };
    LemVal *cases = NULL;
    size_t count = 0;
    args[0] = cl->type_values[core_event_take(&flow, 1u)];
    args[1] = core_flow_operand(&flow, args[0]);
    core_flow_edge(&flow, blocks, nblocks, &args[2], &args[3]);
    (void)core_event_take(&flow, 6u);
    while (core_event_role(&flow) == 5u) {
      size_t token = core_event_take(&flow, 5u);
      LemVal fields[3], value;
      cl->pos = cl->dense_tokens[token];
      value = make_int_val_checked(cl, width, args[0], cl_cur(cl)->text);
      fields[0] = value.v.en->args[1];
      core_flow_edge(&flow, blocks, nblocks, &fields[1], &fields[2]);
      CORE_APPEND(cases, count, mk_rec_pairs("SwitchCase", 3, names, fields));
    }
    args[4] = lem_mk_list(count, cases);
    nargs = 5;
  } else if (tag == 4u) {
    args[0] = core_flow_arguments(&flow, results, nresults);
    nargs = 1;
  } else if (tag == 5u) {
    size_t token = core_event_take(&flow, 7u);
    const char *name = core_token(cl, token)->text;
    const SigEntry *sig = core_find_signature(cl, fns, nfns, name);
    args[0] = lem_mk_sym(name);
    args[1] = core_flow_arguments(&flow, sig ? sig->param_tys : NULL, sig ? sig->nparams : 0);
    nargs = 2;
  } else if (tag != 6u && tag != 7u) cl_err(cl, "invalid indexed terminator tag");
  if (flow.at != flow.end) cl_err(cl, "unused indexed control-flow events");
  cl->pos = cl->dense_ends[lem_native_body_field(&cl->native, row, 3u)];
  return lem_mk_enum(lem_intern_sym(tags[tag]), nargs, args);
}

#endif

static LemVal parse_core_from_lex(CoreLex *pc_cl, uint64_t w) {
  SigEntry *fsigs = NULL;
  size_t nfsigs = 0;
  LemVal *globals = NULL, *fns = NULL, *externs = NULL, *arch_defs = NULL;
  size_t ng = 0, nf = 0, ne = 0, nad = 0;
#ifndef LEM_CORE_TABLES
  static const char *const p_fn[2] = { "name", "ty" };
#endif
  #define cl (*pc_cl)

#ifdef LEM_CORE_TABLES
  size_t item, next_item = 0;
  CoreSignature *signatures = lem_alloc(cl.native.item_count * sizeof(*signatures));
  for (item = 0; item < cl.native.item_count; item++) {
    size_t kind = lem_native_item_field(&cl.native, item, 0u);
    if (kind == 3u || kind == 4u) {
      SigEntry entry;
      signatures[item] = core_signature(&cl, item);
      entry.sym = signatures[item].symbol;
      entry.param_tys = signatures[item].param_types;
      entry.nparams = signatures[item].nparams;
      CORE_APPEND(fsigs, nfsigs, entry);
    }
  }
#else
  /* Seed-stage fallback collects signatures by reading tokens. */
  {
    size_t save = 0;
    while (cl.pos < cl.len) {
      cl_skip_nl(&cl);
      if (cl_cur(&cl)->kind == CT_EOF) break;
      if (cl_is(&cl, "extern") || cl_is(&cl, "export") || cl_is(&cl, "@inline") || cl_is(&cl, "fn")) {
        if (cl_eat(&cl, "extern") || cl_eat(&cl, "export")) {
          if (cl_cur(&cl)->kind == CT_STR) cl.pos++;
          if (cl_cur(&cl)->kind == CT_STR) cl.pos++;
        }
        while (cl_eat(&cl, "@inline")) {
          cl_expect(&cl, "("); cl.pos++; cl_expect(&cl, ")");
        }
        if (cl_eat(&cl, "fn") && cl_cur(&cl)->kind == CT_SYM) {
          SigEntry *se;
          fsigs = core_grow(fsigs, nfsigs, sizeof(*fsigs));
          se = &fsigs[nfsigs++];
          se->sym = cl_cur(&cl)->text;
          se->nparams = 0;
          se->param_tys = NULL;
          cl.pos++;
          cl_expect(&cl, "(");
          while (!cl_is(&cl, ")") && cl_cur(&cl)->kind != CT_EOF) {
            cl.pos++; /* %p */
            cl_expect(&cl, ":");
            CORE_APPEND(se->param_tys, se->nparams, parse_core_type(&cl));
            if (!cl_eat(&cl, ",")) break;
          }
        }
      }
      if (cl_is(&cl, "{")) {
        int d = 1;
        cl.pos++;
        while (cl.pos < cl.len && d > 0) {
          if (cl_is(&cl, "{")) d++;
          else if (cl_is(&cl, "}")) d--;
          cl.pos++;
        }
      } else {
        while (cl.pos < cl.len && cl_cur(&cl)->kind != CT_NL) cl.pos++;
      }
    }
    cl.pos = save;
  }
#endif

  sig_index_build(&cl.fsig_idx, fsigs, nfsigs);

  cl_skip_nl(&cl);
  while (cl_cur(&cl)->kind != CT_EOF) {
    cl_skip_nl(&cl);
    if (cl_cur(&cl)->kind == CT_EOF) break;

#ifdef LEM_CORE_TABLES
    item = next_item++;
    if (lem_native_item_field(&cl.native, item, 0u) <= 2u) {
      static const char *const names[6] = { "name", "ty", "writable", "align_opt", "init_val", "sym_refs" };
      size_t begin = lem_native_item_field(&cl.native, item, 1u);
      size_t align = lem_native_decl_field(&cl.native, begin, 4u), nrefs = 0;
      LemVal fields[6], *refs = NULL;
      fields[0] = lem_mk_sym(core_token(&cl, lem_native_decl_field(&cl.native, begin, 1u))->text);
      fields[1] = cl.type_values[lem_native_decl_field(&cl.native, begin, 2u)];
      fields[2] = lem_mk_bool(lem_native_item_field(&cl.native, item, 0u) == 2u);
      fields[3] = align == cl.native.count ? lem_mk_u64(0) :
        lem_mk_int_str(core_token(&cl, align)->text);
      cl.pos = cl.dense_tokens[lem_native_decl_field(&cl.native, begin, 3u)];
      fields[4] = parse_init_val(&cl, w, fields[1], 1, 0, &refs, &nrefs);
      fields[5] = lem_mk_list(nrefs, refs);
      CORE_APPEND(globals, ng, mk_rec_pairs("GlobalDecl", 6, names, fields));
      cl.pos = cl.dense_ends[lem_native_item_field(&cl.native, item, 2u)];
      continue;
    }
    if (lem_native_item_field(&cl.native, item, 0u) == 3u) {
      static const char *const names[5] = { "name", "is_c", "extern_sym", "params", "results" };
      size_t begin = lem_native_item_field(&cl.native, item, 1u);
      CoreSignature *sig = &signatures[item];
      LemVal fields[5];
      fields[0] = lem_mk_sym(sig->symbol);
      fields[1] = lem_mk_bool(lem_native_decl_field(&cl.native, begin, 6u) != cl.native.count);
      fields[2] = core_string(&cl, lem_native_decl_field(&cl.native, begin, 5u));
      fields[3] = lem_mk_list(sig->nparams, sig->params);
      fields[4] = lem_mk_list(sig->nresults, sig->results);
      CORE_APPEND(externs, ne, mk_rec_pairs("ExternDecl", 5, names, fields));
      cl.pos = cl.dense_ends[lem_native_item_field(&cl.native, item, 2u)];
      continue;
    }
    if (lem_native_item_field(&cl.native, item, 0u) == 5u) {
      CORE_APPEND(arch_defs, nad, core_arch_definition(&cl, w, item));
      continue;
    }
#else
    if (cl_eat(&cl, "global")) {
      static const char *const g_fn[6] = { "name", "ty", "writable", "align_opt", "init_val", "sym_refs" };
      LemVal gfv[6], *srefs = NULL;
      size_t nsrefs = 0;
      if (cl_cur(&cl)->kind != CT_SYM) cl_err(&cl, "expected @name after global");
      gfv[0] = lem_mk_sym(cl_cur(&cl)->text);
      cl.pos++;
      cl_expect(&cl, ":");
      gfv[1] = parse_core_type(&cl);
      if (cl_eat(&cl, "mut")) gfv[2] = lem_mk_bool(1);
      else { cl_expect(&cl, "const"); gfv[2] = lem_mk_bool(0); }
      gfv[3] = lem_mk_u64(0);
      if (cl_eat(&cl, "@align")) {
        cl_expect(&cl, "(");
        gfv[3] = lem_mk_int_str(cl_cur(&cl)->text);
        cl.pos++;
        cl_expect(&cl, ")");
      }
      cl_expect(&cl, "=");
      gfv[4] = parse_init_val(&cl, w, gfv[1], 1, 0, &srefs, &nsrefs);
      gfv[5] = lem_mk_list(nsrefs, srefs);
      CORE_APPEND(globals, ng, mk_rec_pairs("GlobalDecl", 6, g_fn, gfv));
      continue;
    }

    if (cl_eat(&cl, "extern")) {
      static const char *const e_fn[5] = { "name", "is_c", "extern_sym", "params", "results" };
      LemVal efv[5], *ps = NULL, *rs = NULL;
      size_t np = 0, nr = 0;
      int is_c = 0;
      const char *esym;
      if (cl_cur(&cl)->kind == CT_STR && strcmp(cl_cur(&cl)->text, "C") == 0) {
        is_c = 1;
        cl.pos++;
      }
      if (cl_cur(&cl)->kind != CT_STR) cl_err(&cl, "expected extern string symbol");
      esym = cl_cur(&cl)->text;
      cl.pos++;
      cl_expect(&cl, "fn");
      if (cl_cur(&cl)->kind != CT_SYM) cl_err(&cl, "expected @name");
      efv[0] = lem_mk_sym(cl_cur(&cl)->text);
      cl.pos++;
      cl_expect(&cl, "(");
      while (!cl_is(&cl, ")") && cl_cur(&cl)->kind != CT_EOF) {
        LemVal pfv[2];
        pfv[0] = lem_mk_sym(cl_cur(&cl)->text);
        cl.pos++;
        cl_expect(&cl, ":");
        pfv[1] = parse_core_type(&cl);
        CORE_APPEND(ps, np, mk_rec_pairs("Param", 2, p_fn, pfv));
        if (!cl_eat(&cl, ",")) break;
      }
      cl_expect(&cl, ")");
      cl_expect(&cl, "→");
      cl_expect(&cl, "(");
      while (!cl_is(&cl, ")") && cl_cur(&cl)->kind != CT_EOF) {
        CORE_APPEND(rs, nr, parse_core_type(&cl));
        if (!cl_eat(&cl, ",")) break;
      }
      cl_expect(&cl, ")");
      efv[1] = lem_mk_bool(is_c);
      efv[2] = lem_mk_str(esym);
      efv[3] = lem_mk_list(np, ps);
      efv[4] = lem_mk_list(nr, rs);
      CORE_APPEND(externs, ne, mk_rec_pairs("ExternDecl", 5, e_fn, efv));
      continue;
    }

    if (cl_eat(&cl, "arch_def")) {
      static const char *const ad_fn[6] = { "arch_target", "feature", "op_name", "param_tys", "res_ty", "body" };
      char *copy, *p1, *p2, *p3;
      const char *tenum = "Target.X86_64";
      const char **pnames = NULL;
      LemVal *ptys = NULL, adfv[6];
      size_t np = 0;
      copy = lem_alloc(strlen(cl_cur(&cl)->text) + 1u);
      strcpy(copy, cl_cur(&cl)->text);
      cl.pos++;
      p1 = copy; p2 = strchr(p1, '.'); if (!p2) cl_err(&cl, "expected target.feature.op");
      *p2++ = '\0'; p3 = strchr(p2, '.'); if (!p3) cl_err(&cl, "expected target.feature.op");
      *p3++ = '\0';
      if (strcmp(p1, "x86_64") == 0) tenum = "Target.X86_64";
      else if (strcmp(p1, "aarch64") == 0) tenum = "Target.Aarch64";
      else if (strcmp(p1, "spirv") == 0) tenum = "Target.SpirV";
      else if (strcmp(p1, "wgsl") == 0) tenum = "Target.Wgsl";
      else cl_err(&cl, "unknown architecture target");
      cl_expect(&cl, "(");
      while (!cl_is(&cl, ")") && cl_cur(&cl)->kind != CT_EOF) {
        pnames = core_grow(pnames, np, sizeof(*pnames));
        pnames[np] = cl_cur(&cl)->text;
        cl.pos++;
        cl_expect(&cl, ":");
        CORE_APPEND(ptys, np, parse_core_type(&cl));
        if (!cl_eat(&cl, ",")) break;
      }
      cl_expect(&cl, ")");
      cl_expect(&cl, "→");
      adfv[4] = parse_core_type(&cl);
      cl_skip_nl(&cl);
      cl_expect(&cl, "{");
      cl_skip_nl(&cl);
#ifdef LEM_FAST_DRIVER
      cl_err(&cl, "arch_def requires lemmy0");
      adfv[5] = lem_mk_unit();
#else
      adfv[5] = parse_arch_expr(&cl, w, pnames, np);
#endif
      cl_skip_nl(&cl);
      cl_expect(&cl, "}");
      adfv[0] = lem_mk_enum(lem_intern_sym(tenum), 0, NULL);
      adfv[1] = lem_mk_sym(p2);
      adfv[2] = lem_mk_sym(p3);
      adfv[3] = lem_mk_list(np, ptys);
      CORE_APPEND(arch_defs, nad, mk_rec_pairs("ArchOpDef", 6, ad_fn, adfv));
      continue;
    }
#endif

    /* Function declaration */
    {
#ifndef LEM_CORE_TABLES
      static const char *const ex_fn[2] = { "is_c", "export_sym" };
#endif
      static const char *const b_fn[5] = { "label", "params", "cold", "instrs", "term" };
      static const char *const f_fn[6] = { "name", "export_info", "inline_hint", "params", "results", "blocks" };
      LemVal exp_opt = lem_mk_none();
      LemVal inl = lem_mk_enum(lem_intern_sym("InlineHint.Default"), 0, NULL);
      LemVal *ps = NULL, *rs = NULL, *blks = NULL, ffv[6];
      size_t np = 0, nr = 0, nb = 0;
      SigEntry *bsigs = NULL;
      size_t nbsigs = 0;
#ifdef LEM_CORE_TABLES
      CoreBlockHeader *block_headers = NULL;
      size_t body_end = lem_native_item_field(&cl.native, item, 4u), bi, row;
#endif

#ifdef LEM_CORE_TABLES
      {
        CoreSignature *sig = &signatures[item];
        size_t body = lem_native_item_field(&cl.native, item, 3u);
        ffv[0] = lem_mk_sym(sig->symbol);
        exp_opt = sig->export_info;
        inl = sig->inline_hint;
        ps = sig->params; np = sig->nparams;
        rs = sig->results; nr = sig->nresults;
        cl.pos = cl.dense_tokens[lem_native_body_field(&cl.native, body + 1u, 2u)];
      }
#else
      if (cl_eat(&cl, "export")) {
        int is_c = 0;
        LemVal exfv[2], exr;
        if (cl_cur(&cl)->kind == CT_STR && strcmp(cl_cur(&cl)->text, "C") == 0) {
          is_c = 1;
          cl.pos++;
        }
        if (cl_cur(&cl)->kind != CT_STR) cl_err(&cl, "expected export name");
        exfv[0] = lem_mk_bool(is_c);
        exfv[1] = lem_mk_str(cl_cur(&cl)->text);
        cl.pos++;
        exr = mk_rec_pairs("ExportSpec", 2, ex_fn, exfv);
        exp_opt = lem_mk_some(exr);
      }
      while (cl_eat(&cl, "@inline")) {
        cl_expect(&cl, "(");
        if (cl_eat(&cl, "always")) inl = lem_mk_enum(lem_intern_sym("InlineHint.Always"), 0, NULL);
        else { cl_expect(&cl, "never"); inl = lem_mk_enum(lem_intern_sym("InlineHint.Never"), 0, NULL); }
        cl_expect(&cl, ")");
      }
      cl_expect(&cl, "fn");
      if (cl_cur(&cl)->kind != CT_SYM) cl_err(&cl, "expected @fn_name");
      ffv[0] = lem_mk_sym(cl_cur(&cl)->text);
      cl.pos++;
      cl_expect(&cl, "(");
      while (!cl_is(&cl, ")") && cl_cur(&cl)->kind != CT_EOF) {
        LemVal pfv[2];
        pfv[0] = lem_mk_sym(cl_cur(&cl)->text);
        cl.pos++;
        cl_expect(&cl, ":");
        pfv[1] = parse_core_type(&cl);
        CORE_APPEND(ps, np, mk_rec_pairs("Param", 2, p_fn, pfv));
        if (!cl_eat(&cl, ",")) break;
      }
      cl_expect(&cl, ")");
      cl_expect(&cl, "→");
      cl_expect(&cl, "(");
      while (!cl_is(&cl, ")") && cl_cur(&cl)->kind != CT_EOF) {
        CORE_APPEND(rs, nr, parse_core_type(&cl));
        if (!cl_eat(&cl, ",")) break;
      }
      cl_expect(&cl, ")");
      cl_skip_nl(&cl);
      cl_expect(&cl, "{");
      cl_skip_nl(&cl);

#endif
#ifdef LEM_CORE_TABLES
      for (row = lem_native_item_field(&cl.native, item, 3u) + 1u; row < body_end; row++) {
        if (lem_native_body_field(&cl.native, row, 0u) == 2u) {
          SigEntry sig;
          CoreBlockHeader block;
          block.header = core_header(&cl, row);
          block.row = row;
          block_headers = core_grow(block_headers, nbsigs, sizeof(*block_headers));
          block_headers[nbsigs] = block;
          sig.sym = block.header.symbol;
          sig.param_tys = block.header.param_types;
          sig.nparams = block.header.nparams;
          CORE_APPEND(bsigs, nbsigs, sig);
        }
      }
#else
      /* Seed-stage fallback scans block headers for parameter types. */
      {
        size_t bsave = cl.pos;
        int d = 1;
        while (cl.pos < cl.len && d > 0) {
          if (cl_is(&cl, "{")) { d++; cl.pos++; continue; }
          if (cl_is(&cl, "}")) { d--; if (d == 0) break; cl.pos++; continue; }
          if (d == 1 && cl_cur(&cl)->kind == CT_IDENT && !is_term_kw(cl_cur(&cl)->text)) {
            /* Check if `label [(params)] [@cold] :` */
            size_t k = cl.pos + 1u;
            if (k < cl.len && strcmp(cl.toks[k].text, "(") == 0) {
              int pd = 1; k++;
              while (k < cl.len && pd > 0) {
                if (strcmp(cl.toks[k].text, "(") == 0) pd++;
                else if (strcmp(cl.toks[k].text, ")") == 0) pd--;
                k++;
              }
            }
            if (k < cl.len && strcmp(cl.toks[k].text, "@cold") == 0) k++;
            if (k < cl.len && strcmp(cl.toks[k].text, ":") == 0) {
              SigEntry *bse;
              bsigs = core_grow(bsigs, nbsigs, sizeof(*bsigs));
              bse = &bsigs[nbsigs++];
              bse->sym = cl_cur(&cl)->text;
              bse->nparams = 0;
              bse->param_tys = NULL;
              cl.pos++;
              if (cl_eat(&cl, "(")) {
                while (!cl_is(&cl, ")") && cl_cur(&cl)->kind != CT_EOF) {
                  cl.pos++;
                  cl_expect(&cl, ":");
                  CORE_APPEND(bse->param_tys, bse->nparams, parse_core_type(&cl));
                  if (!cl_eat(&cl, ",")) break;
                }
                cl_expect(&cl, ")");
              }
              continue;
            }
          }
          cl.pos++;
        }
        cl.pos = bsave;
      }

#endif
      sig_index_build(&cl.bsig_idx, bsigs, nbsigs);
#ifdef LEM_CORE_TABLES
      for (bi = 0; bi < nbsigs; bi++) {
#else
      while (!cl_is(&cl, "}") && cl_cur(&cl)->kind != CT_EOF) {
#endif
        LemVal *bps = NULL, *ins_arr = NULL, term_v, bfv[5];
        size_t nbp = 0, nins = 0;
        int cold = 0;
#ifdef LEM_CORE_TABLES
        CoreSignature *header = &block_headers[bi].header;
        size_t row_end = bi + 1u < nbsigs ? block_headers[bi + 1u].row : body_end;
        bfv[0] = lem_mk_sym(header->symbol);
        bps = header->params; nbp = header->nparams; cold = header->cold;
        for (row = block_headers[bi].row + 1u; row + 1u < row_end; row++) {
          CORE_APPEND(ins_arr, nins, core_instruction(&cl, w, row, fsigs, nfsigs));
        }
        term_v = core_terminator(&cl, w, row, bsigs, nbsigs, fsigs, nfsigs, rs, nr);
#else
        cl_skip_nl(&cl);
        if (cl_is(&cl, "}")) break;
        if (cl_cur(&cl)->kind != CT_IDENT) cl_err(&cl, "expected block label");
        bfv[0] = lem_mk_sym(cl_cur(&cl)->text);
        cl.pos++;
        if (cl_eat(&cl, "(")) {
          while (!cl_is(&cl, ")") && cl_cur(&cl)->kind != CT_EOF) {
            LemVal pfv[2];
            pfv[0] = lem_mk_sym(cl_cur(&cl)->text);
            cl.pos++;
            cl_expect(&cl, ":");
            pfv[1] = parse_core_type(&cl);
            CORE_APPEND(bps, nbp, mk_rec_pairs("Param", 2, p_fn, pfv));
            if (!cl_eat(&cl, ",")) break;
          }
          cl_expect(&cl, ")");
        }
        if (cl_eat(&cl, "@cold")) cold = 1;
        cl_expect(&cl, ":");
        cl_skip_nl(&cl);

        while (cl_cur(&cl)->kind != CT_EOF &&
               !(cl_cur(&cl)->kind == CT_IDENT && is_term_kw(cl_cur(&cl)->text))) {
          CORE_APPEND(ins_arr, nins, parse_instr(&cl, w, fsigs, nfsigs));
          cl_skip_nl(&cl);
        }

        /* Terminator */
        if (cl_eat(&cl, "jmp")) {
          LemVal a[2];
          parse_edge(&cl, w, bsigs, nbsigs, &a[0], &a[1]);
          term_v = lem_mk_enum(lem_intern_sym("Term.Jmp"), 2, a);
        } else if (cl_eat(&cl, "br")) {
          LemVal a[5];
          a[0] = parse_operand(&cl, w, lem_mk_enum(lem_intern_sym("CoreType.I1"), 0, NULL));
          cl_expect(&cl, ",");
          parse_edge(&cl, w, bsigs, nbsigs, &a[1], &a[2]);
          cl_expect(&cl, ",");
          parse_edge(&cl, w, bsigs, nbsigs, &a[3], &a[4]);
          term_v = lem_mk_enum(lem_intern_sym("Term.Br"), 5, a);
        } else if (cl_eat(&cl, "switch")) {
          static const char *const sc_fn[3] = { "lit_val", "target", "args" };
          LemVal a[5], *cases = NULL;
          size_t nc = 0;
          a[0] = parse_core_type(&cl);
          a[1] = parse_operand(&cl, w, a[0]);
          cl_expect(&cl, ",");
          cl_expect(&cl, "default");
          parse_edge(&cl, w, bsigs, nbsigs, &a[2], &a[3]);
          cl_expect(&cl, ",");
          cl_expect(&cl, "[");
          cl_skip_nl(&cl);
          while (!cl_is(&cl, "]") && cl_cur(&cl)->kind != CT_EOF) {
            LemVal scfv[3], lv;
            cl_skip_nl(&cl);
            lv = make_int_val_checked(&cl, w, a[0], cl_cur(&cl)->text);
            scfv[0] = lv.v.en->args[1];
            cl.pos++;
            cl_expect(&cl, ":");
            parse_edge(&cl, w, bsigs, nbsigs, &scfv[1], &scfv[2]);
            CORE_APPEND(cases, nc, mk_rec_pairs("SwitchCase", 3, sc_fn, scfv));
            cl_skip_nl(&cl);
            if (!cl_eat(&cl, ",")) break;
            cl_skip_nl(&cl);
          }
          cl_expect(&cl, "]");
          a[4] = lem_mk_list(nc, cases);
          term_v = lem_mk_enum(lem_intern_sym("Term.Switch"), 5, a);
        } else if (cl_eat(&cl, "ret")) {
          LemVal *rvals = NULL, lst;
          size_t nrv = 0;
          cl_expect(&cl, "(");
          while (!cl_is(&cl, ")") && cl_cur(&cl)->kind != CT_EOF) {
            /* Locals retain their names; only literals need a contextual type.
               The validator checks result arity and resolves local types. */
            LemVal et = (nrv < nr) ? rs[nrv]
              : lem_mk_enum(lem_intern_sym("CoreType.I64"), 0, NULL);
            CORE_APPEND(rvals, nrv, parse_operand(&cl, w, et));
            if (!cl_eat(&cl, ",")) break;
          }
          cl_expect(&cl, ")");
          lst = lem_mk_list(nrv, rvals);
          term_v = lem_mk_enum(lem_intern_sym("Term.Ret"), 1, &lst);
        } else if (cl_eat(&cl, "become")) {
          const char *callee;
          const SigEntry *se = NULL;
          LemVal *args = NULL, a[2];
          size_t na = 0;
          if (cl_cur(&cl)->kind != CT_SYM) cl_err(&cl, "expected @callee after become");
          callee = cl_cur(&cl)->text;
          cl.pos++;
          se = sig_index_find(&cl.fsig_idx, fsigs, nfsigs, callee);
          cl_expect(&cl, "(");
          while (!cl_is(&cl, ")") && cl_cur(&cl)->kind != CT_EOF) {
            LemVal et = (se && na < se->nparams) ? se->param_tys[na] : lem_mk_enum(lem_intern_sym("CoreType.I64"), 0, NULL);
            CORE_APPEND(args, na, parse_operand(&cl, w, et));
            if (!cl_eat(&cl, ",")) break;
          }
          cl_expect(&cl, ")");
          a[0] = lem_mk_sym(callee);
          a[1] = lem_mk_list(na, args);
          term_v = lem_mk_enum(lem_intern_sym("Term.Become"), 2, a);
        } else if (cl_eat(&cl, "trap")) {
          term_v = lem_mk_enum(lem_intern_sym("Term.Trap"), 0, NULL);
        } else if (cl_eat(&cl, "unreachable")) {
          term_v = lem_mk_enum(lem_intern_sym("Term.Unreachable"), 0, NULL);
        } else {
          cl_err(&cl, "expected block terminator");
          term_v = lem_mk_unit();
        }
#endif
        cl_skip_nl(&cl);
        bfv[1] = lem_mk_list(nbp, bps);
        bfv[2] = lem_mk_bool(cold);
        bfv[3] = lem_mk_list(nins, ins_arr);
        bfv[4] = term_v;
        CORE_APPEND(blks, nb, mk_rec_pairs("Block", 5, b_fn, bfv));
      }
#ifdef LEM_CORE_TABLES
      cl.pos = cl.dense_ends[lem_native_item_field(&cl.native, item, 2u)];
#else
      cl_expect(&cl, "}");
#endif

      ffv[1] = exp_opt;
      ffv[2] = inl;
      ffv[3] = lem_mk_list(np, ps);
      ffv[4] = lem_mk_list(nr, rs);
      ffv[5] = lem_mk_list(nb, blks);
      CORE_APPEND(fns, nf, mk_rec_pairs("FnDecl", 6, f_fn, ffv));
      continue;
    }
  }

  #undef cl
  {
    static const char *const cp_fn[4] = { "globals", "fns", "externs", "arch_defs" };
    LemVal cpfv[4];
    cpfv[0] = lem_mk_list(ng, globals);
    cpfv[1] = lem_mk_list(nf, fns);
    cpfv[2] = lem_mk_list(ne, externs);
    cpfv[3] = lem_mk_list(nad, arch_defs);
    return mk_rec_pairs("CoreProgram", 4, cp_fn, cpfv);
  }
}

LDRV_API LemVal parse_core_buf(const char *src, size_t n, const char *label, uint64_t w) {
  CoreLex cl;
  LemVal prog;
  memset(&cl, 0, sizeof(cl));
  lex_core_buf(src, n, label, &cl);
  prog = parse_core_from_lex(&cl, w);
  free_core_lex(&cl);
  return prog;
}

LDRV_API LemVal parse_core_program(const char *path, uint64_t w) {
  CoreLex cl;
  LemVal prog;
  lex_core_file(path, &cl);
  prog = parse_core_from_lex(&cl, w);
  free_core_lex(&cl);
  return prog;
}

#ifndef LEM_FAST_DRIVER
LemVal lem_demand_fn_parse_core(LemVal lv_w, LemVal lv_src) {
  CoreLex cl;
  LemVal prog;
  memset(&cl, 0, sizeof(cl));
  cl.trap_errors = 1;
  if (setjmp(cl.err_jmp) != 0) {
    free_core_lex(&cl);
    return lem_mk_none();
  }
  lex_core_buf(lv_src.v.str.data, lv_src.v.str.len, "<demand>", &cl);
  prog = parse_core_from_lex(&cl, lem_big_to_u64(lv_w.v.big));
  free_core_lex(&cl);
  return lem_mk_some(prog);
}
#endif

LDRV_API LemVal make_default_tcfg(void) {
  static const char *const tc_fn[6] = {
    "target", "ptr_width", "features", "allow_denorm_flush", "spirv_int64", "spirv_float64"
  };
  LemVal fv[6], feats = lem_set_empty();
  feats = lem_set_insert(feats, lem_mk_sym("sse2"));
  feats = lem_set_insert(feats, lem_mk_sym("avx2"));
  fv[0] = lem_mk_enum(lem_intern_sym("Target.X86_64"), 0, NULL);
  fv[1] = lem_mk_u64(64);
  fv[2] = feats;
  fv[3] = lem_mk_bool(0);
  fv[4] = lem_mk_bool(1);
  fv[5] = lem_mk_bool(1);
  return mk_rec_pairs("TargetConfig", 6, tc_fn, fv);
}
#else
extern LemVal parse_core_buf(const char *src, size_t n, const char *label, uint64_t w);
extern LemVal parse_core_program(const char *path, uint64_t w);
extern LemVal make_default_tcfg(void);
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 6 */
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 1 || LEM_FAST_PART == 2 || LEM_FAST_PART == 5 || LEM_FAST_PART == 6 */
#if defined(LEM_FAST_PART) && (LEM_FAST_PART == 3 || LEM_FAST_PART == 4 || LEM_FAST_PART == 7 || LEM_FAST_PART == 8 || LEM_FAST_PART == 9 || LEM_FAST_PART == 10 || LEM_FAST_PART == 11)
extern LemVal parse_core_buf(const char *src, size_t n, const char *label, uint64_t w);
extern LemVal parse_core_program(const char *path, uint64_t w);
extern LemVal make_default_tcfg(void);
#endif

#ifndef LEM_FAST_DRIVER
static void handle_event_io(LemVal ev) {
  const char *vn = lem_sym_str(ev.v.en->var_sym);
  if (strcmp(vn, "Event.SysWrite") == 0) {
    int64_t fd = lem_big_to_i64(ev.v.en->args[0].v.big);
    LemVal bs = ev.v.en->args[1];
    FILE *out = (fd == 2) ? stderr : stdout;
    size_t i;
    for (i = 0; i < bs.v.seq->len; i++) {
      unsigned char b = (unsigned char)lem_big_to_u64(bs.v.seq->items[i].v.big);
      fputc((int)b, out);
    }
    fflush(out);
  }
}

static int exit_for_status(LemVal st) {
  const char *vn = lem_sym_str(st.v.en->var_sym);
  if (strcmp(vn, "Status.Exited") == 0) {
    return (int)(lem_big_to_u64(st.v.en->args[0].v.big) & 0xFFu);
  }
  if (strcmp(vn, "Status.Trapped") == 0) {
    fprintf(stderr, "STATUS: Trapped\n");
    return 134;
  }
  if (strcmp(vn, "Status.Deadlocked") == 0) {
    fprintf(stderr, "STATUS: Deadlocked\n");
    return 125;
  }
  if (strcmp(vn, "Status.Stuck") == 0) {
    fprintf(stderr, "STATUS: Stuck(%s)\n", st.v.en->args[0].v.str.data);
    return 126;
  }
  fprintf(stderr, "STATUS: Diverged\n");
  return 124;
}

static LemVal make_step_oracle(uint64_t step_idx, int sched_rr) {
  LemVal ch = lem_fn_default_sc_oracle();
  uint32_t fn[2];
  LemVal fv[2];
  fn[0] = lem_intern_sym("sched_pick");
  fv[0] = lem_mk_u64(sched_rr ? step_idx : 0u);
  fn[1] = lem_intern_sym("sys_ret");
  fv[1] = lem_mk_u64(4096u);
  return lem_rec_with(ch, 2u, fn, fv);
}

static LemVal make_argv_val(int argc, char **argv) {
  LemVal *items = (argc > 0) ? (LemVal *)lem_alloc((size_t)argc * sizeof(LemVal)) : NULL;
  int i;
  for (i = 0; i < argc; i++) {
    size_t slen = strlen(argv[i]), j;
    LemVal *bs = (slen > 0) ? (LemVal *)lem_alloc(slen * sizeof(LemVal)) : NULL;
    for (j = 0; j < slen; j++) bs[j] = lem_mk_u64((unsigned char)argv[i][j]);
    items[i] = lem_mk_list(slen, bs);
  }
  return lem_mk_list((size_t)(argc > 0 ? argc : 0), items);
}

/* ---- Mode B1: Reference @CoreMem.Rc11 execution ---- */

static int run_rc11_mode(LemVal tcfg, LemVal prog, int argc, char **argv, int sched_rr) {
  LemVal args_v = make_argv_val(argc, argv);
  LemVal ch0 = make_step_oracle(0, sched_rr);
  LemVal cfg_opt = lem_demand_fn_init_config(tcfg, prog, args_v, ch0);
  LemVal cfg;
  uint64_t step_i;
  if (strcmp(lem_sym_str(cfg_opt.v.en->var_sym), "some") != 0) {
    fprintf(stderr, "lemmy0: init_config returned none\n");
    return 1;
  }
  cfg = cfg_opt.v.en->args[0];
  for (step_i = 0; step_i < 2000000ULL; step_i++) {
    LemVal st = lem_rec_get(cfg, lem_intern_sym("status"));
    if (lem_fn_is_terminal(st).v.b) {
      return exit_for_status(st);
    }
    {
      LemVal ch = make_step_oracle(step_i, sched_rr);
      LemVal res = lem_fn_step(cfg, ch);
      LemVal ev = lem_tuple_proj(res, 1);
      cfg = lem_tuple_proj(res, 2);
      handle_event_io(ev);
    }
  }
  return exit_for_status(lem_rec_get(cfg, lem_intern_sym("status")));
}

/* ---- Mode B2: @CoreMem.HostC99 handler over direct host malloc buffers ---- */

typedef struct HostAlloc {
  uint64_t id;
  uint64_t base;
  uint8_t *raw;
  uint8_t *ptr;
  size_t size;
  int writable;
  int is_mapped;
  int is_code;
  int live;
} HostAlloc;

static HostAlloc host_allocs[4096];
static size_t nhost_allocs = 0;
static uint64_t host_next_id = 1;
static uint64_t host_vbase32 = 0x10000ULL;
static int host_map_oom = 0;
static LemAtomicSpanSet host_atomic_spans = { NULL, 0u, 0u };
static int host_track_atomics = 0;

static void free_host_allocs(void) {
  size_t i;
  for (i = 0; i < nhost_allocs; i++) free(host_allocs[i].raw);
  nhost_allocs = 0;
  host_next_id = 1;
  host_vbase32 = 0x10000ULL;
  host_map_oom = 0;
  lem_atomic_spans_free(&host_atomic_spans);
  host_track_atomics = 0;
}

static HostAlloc *find_host_alloc(uint64_t addr, size_t sz) {
  size_t i;
  for (i = 0; i < nhost_allocs; i++) {
    if (host_allocs[i].live && !host_allocs[i].is_code) {
      uint64_t base = host_allocs[i].base;
      if (addr >= base && addr - base <= host_allocs[i].size &&
          sz <= host_allocs[i].size - (size_t)(addr - base)) {
        return &host_allocs[i];
      }
    }
  }
  return NULL;
}

static LemVal host_c99_dispatch(LemVal *state, uint32_t msym, size_t nargs, const LemVal *args) {
  const char *m = lem_sym_str(msym);
  (void)state; (void)nargs;
  if (strcmp(m, "init_thread0") == 0 || strcmp(m, "begin_step") == 0 ||
      strcmp(m, "on_spawn") == 0 || strcmp(m, "on_join") == 0 ||
      strcmp(m, "atomic_fence") == 0) {
    return lem_mk_unit();
  }
  if (strcmp(m, "alloc_data") == 0) {
    uint64_t w = lem_big_to_u64(args[0].v.big);
    size_t sz = (size_t)lem_big_to_u64(args[1].v.big);
    size_t al = (size_t)lem_big_to_u64(args[2].v.big);
    int wr = args[3].v.b;
    const char *kn = lem_sym_str(args[4].v.en->var_sym);
    int is_map = (strcmp(kn, "AllocKind.Mapped") == 0);
    LemVal init_bs = args[5];
    size_t i, slot, raw_sz = sz + (al > 8u ? al : 8u);
    uint8_t *raw;
    uintptr_t aligned;
    uint64_t aid;
    uint64_t vbase;
    LemVal pr[2], tup;
    slot = nhost_allocs;
    for (i = 0; i < nhost_allocs; i++) {
      if (!host_allocs[i].live) { slot = i; break; }
    }
    if (slot >= 4096u) {
      if (is_map) host_map_oom = 1;
      return lem_mk_none();
    }
    raw = (uint8_t *)calloc(1u, raw_sz);
    if (!raw) {
      if (is_map) host_map_oom = 1;
      return lem_mk_none();
    }
    aid = host_next_id++;
    if (al <= 1u) aligned = (uintptr_t)raw;
    else aligned = ((uintptr_t)raw + (al - 1u)) & ~(uintptr_t)(al - 1u);
    if (w == 32ULL) {
      uint64_t mal = (al > 8u) ? (uint64_t)al : 8ULL;
      uint64_t span = (sz > 0u) ? (uint64_t)sz : 1ULL;
      vbase = (host_vbase32 + (mal - 1ULL)) & ~(mal - 1ULL);
      if (vbase + span >= 0x100000000ULL) {
        free(raw);
        if (is_map) host_map_oom = 1;
        return lem_mk_none();
      }
      host_vbase32 = vbase + span + 64ULL;
    } else {
      vbase = (uint64_t)aligned;
    }
    for (i = 0; i < sz && i < init_bs.v.seq->len; i++) {
      ((uint8_t *)aligned)[i] = (uint8_t)(lem_big_to_u64(init_bs.v.seq->items[i].v.big) & 0xFFu);
    }
    if (slot < nhost_allocs) {
      free(host_allocs[slot].raw);
    } else {
      nhost_allocs++;
    }
    host_allocs[slot].id = aid;
    host_allocs[slot].base = vbase;
    host_allocs[slot].raw = raw;
    host_allocs[slot].ptr = (uint8_t *)aligned;
    host_allocs[slot].size = sz;
    host_allocs[slot].writable = wr;
    host_allocs[slot].is_mapped = is_map;
    host_allocs[slot].is_code = (strcmp(kn, "AllocKind.Code") == 0);
    host_allocs[slot].live = 1;
    pr[0] = lem_mk_u64(aid);
    pr[1] = lem_mk_u64(vbase);
    tup = lem_mk_tuple(2, pr);
    return lem_mk_some(tup);
  }
  if (strcmp(m, "alloc_code") == 0) {
    uint64_t w = lem_big_to_u64(args[0].v.big);
    uint8_t *p = (uint8_t *)calloc(1u, 8u);
    uint64_t vbase;
    if (!p || nhost_allocs >= 4096u) { free(p); return lem_mk_none(); }
    if (w == 32ULL) {
      vbase = (host_vbase32 + 7ULL) & ~7ULL;
      host_vbase32 = vbase + 64ULL;
    } else {
      vbase = (uint64_t)(uintptr_t)p;
    }
    host_allocs[nhost_allocs].id = host_next_id++;
    host_allocs[nhost_allocs].base = vbase;
    host_allocs[nhost_allocs].raw = p;
    host_allocs[nhost_allocs].ptr = p;
    host_allocs[nhost_allocs].size = 1u;
    host_allocs[nhost_allocs].writable = 0;
    host_allocs[nhost_allocs].is_mapped = 0;
    host_allocs[nhost_allocs].is_code = 1;
    host_allocs[nhost_allocs].live = 1;
    nhost_allocs++;
    return lem_mk_some(lem_mk_u64(vbase));
  }
  if (strcmp(m, "unmap_ids") == 0) {
    LemVal ids = args[0];
    size_t i, j;
    for (i = 0; i < ids.v.seq->len; i++) {
      uint64_t tid = lem_big_to_u64(ids.v.seq->items[i].v.big);
      for (j = 0; j < nhost_allocs; j++) {
        if (host_allocs[j].live && host_allocs[j].id == tid) {
          if (host_track_atomics && host_allocs[j].size > 0u) {
            lem_atomic_spans_drop_range(&host_atomic_spans, host_allocs[j].base, host_allocs[j].size);
          }
          host_allocs[j].live = 0;
        }
      }
    }
    { LemVal u = lem_mk_unit(); return lem_mk_enum(lem_intern_sym("Result.Ok"), 1, &u); }
  }
  if (strcmp(m, "unmap_mapped") == 0) {
    uint64_t addr = lem_big_to_u64(args[0].v.big);
    size_t sz = (size_t)lem_big_to_u64(args[1].v.big), j;
    for (j = 0; j < nhost_allocs; j++) {
      if (host_allocs[j].live && host_allocs[j].is_mapped &&
          host_allocs[j].base == addr && host_allocs[j].size == sz) {
        if (host_track_atomics && host_allocs[j].size > 0u) {
          lem_atomic_spans_drop_range(&host_atomic_spans, host_allocs[j].base, host_allocs[j].size);
        }
        host_allocs[j].live = 0;
        { LemVal u = lem_mk_unit(); return lem_mk_enum(lem_intern_sym("Result.Ok"), 1, &u); }
      }
    }
    { LemVal e = lem_mk_str("bad_unmap"); return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e); }
  }
  if (strcmp(m, "check_mmio") == 0) {
    uint64_t w = lem_big_to_u64(args[0].v.big);
    uint64_t addr = lem_big_to_u64(args[1].v.big);
    size_t sz = (size_t)lem_big_to_u64(args[2].v.big), i;
    uint64_t addr_last;
    if (addr < 1ULL) return lem_mk_bool(0);
    if (sz > 0u && (uint64_t)(sz - 1u) > UINT64_MAX - addr) return lem_mk_bool(0);
    if (w == 32ULL && (addr > 0x100000000ULL || (uint64_t)sz > 0x100000000ULL - addr)) {
      return lem_mk_bool(0);
    }
    if (sz == 0u) return lem_mk_bool(1);
    addr_last = addr + (uint64_t)(sz - 1u);
    for (i = 0; i < nhost_allocs; i++) {
      if (host_allocs[i].live && host_allocs[i].size > 0u) {
        uint64_t b = host_allocs[i].base;
        uint64_t b_last = b + (uint64_t)(host_allocs[i].size - 1u);
        if (!(addr_last < b || b_last < addr)) return lem_mk_bool(0);
      }
    }
    return lem_mk_bool(1);
  }
  if (strcmp(m, "read_plain") == 0 || strcmp(m, "atomic_load") == 0) {
    int is_at = (strcmp(m, "atomic_load") == 0);
    uint64_t addr = lem_big_to_u64(args[is_at ? 1 : 0].v.big);
    size_t sz = (size_t)lem_big_to_u64(args[is_at ? 2 : 1].v.big), i;
    HostAlloc *ha;
    if (is_at && (sz == 0u || (addr % sz) != 0ULL)) {
      LemVal e = lem_mk_str("misaligned_atomic");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    ha = find_host_alloc(addr, sz);
    if (!ha) {
      LemVal e = lem_mk_str(is_at ? "oob_atomic" : "oob_read");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    if (is_at && host_track_atomics) {
      int ar = lem_atomic_spans_access(&host_atomic_spans, addr, sz);
      if (ar < 0) exit(2);
      if (ar == 0) {
        LemVal e = lem_mk_str("data_race");
        return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
      }
    }
    {
      uint8_t *p = ha->ptr + (size_t)(addr - ha->base);
      LemVal *bs = (sz > 0) ? (LemVal *)lem_alloc(sz * sizeof(LemVal)) : NULL;
      LemVal lst;
      for (i = 0; i < sz; i++) bs[i] = lem_mk_u64((uint64_t)p[i]);
      lst = lem_mk_list(sz, bs);
      return lem_mk_enum(lem_intern_sym("Result.Ok"), 1, &lst);
    }
  }
  if (strcmp(m, "check_write_plain") == 0) {
    uint64_t addr = lem_big_to_u64(args[0].v.big);
    size_t sz = (size_t)lem_big_to_u64(args[1].v.big);
    HostAlloc *ha;
    if (sz == 0) return lem_mk_none();
    ha = find_host_alloc(addr, sz);
    if (!ha) return lem_mk_some(lem_mk_str("oob_write"));
    if (!ha->writable) return lem_mk_some(lem_mk_str("readonly_write"));
    if (host_track_atomics && !lem_atomic_spans_check_plain_write(&host_atomic_spans, addr, sz)) {
      return lem_mk_some(lem_mk_str("partial_atomic_overwrite"));
    }
    return lem_mk_none();
  }
  if (strcmp(m, "commit_write_plain") == 0) {
    uint64_t addr = lem_big_to_u64(args[0].v.big);
    LemVal bs = args[1];
    size_t sz = bs.v.seq->len, i;
    if (sz > 0) {
      HostAlloc *ha = find_host_alloc(addr, sz);
      if (ha) {
        uint8_t *p = ha->ptr + (size_t)(addr - ha->base);
        for (i = 0; i < sz; i++) p[i] = (uint8_t)(lem_big_to_u64(bs.v.seq->items[i].v.big) & 0xFFu);
        if (host_track_atomics) {
          lem_atomic_spans_drop_range(&host_atomic_spans, addr, sz);
        }
      }
    }
    return lem_mk_unit();
  }
  if (strcmp(m, "write_plain") == 0 || strcmp(m, "atomic_store") == 0) {
    int is_at = (strcmp(m, "atomic_store") == 0);
    uint64_t addr = lem_big_to_u64(args[is_at ? 1 : 0].v.big);
    LemVal bs = args[is_at ? 2 : 1];
    size_t sz = bs.v.seq->len, i;
    HostAlloc *ha;
    if (is_at && (sz == 0u || (addr % sz) != 0ULL)) {
      LemVal e = lem_mk_str("misaligned_atomic");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    ha = (sz == 0) ? NULL : find_host_alloc(addr, sz);
    if (sz > 0 && !ha) {
      LemVal e = lem_mk_str(is_at ? "oob_atomic" : "oob_write");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    if (sz > 0 && !ha->writable) {
      LemVal e = lem_mk_str(is_at ? "readonly_atomic" : "readonly_write");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    if (sz > 0 && host_track_atomics) {
      if (is_at) {
        int ar = lem_atomic_spans_access(&host_atomic_spans, addr, sz);
        if (ar < 0) exit(2);
        if (ar == 0) {
          LemVal e = lem_mk_str("data_race");
          return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
        }
      } else {
        if (!lem_atomic_spans_check_plain_write(&host_atomic_spans, addr, sz)) {
          LemVal e = lem_mk_str("partial_atomic_overwrite");
          return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
        }
        lem_atomic_spans_drop_range(&host_atomic_spans, addr, sz);
      }
    }
    if (sz > 0) {
      uint8_t *p = ha->ptr + (size_t)(addr - ha->base);
      for (i = 0; i < sz; i++) p[i] = (uint8_t)(lem_big_to_u64(bs.v.seq->items[i].v.big) & 0xFFu);
    }
    { LemVal u = lem_mk_unit(); return lem_mk_enum(lem_intern_sym("Result.Ok"), 1, &u); }
  }
  if (strcmp(m, "atomic_rmw") == 0) {
    LemVal wv = args[0], op = args[2], ty = args[3];
    uint64_t addr = lem_big_to_u64(args[4].v.big);
    LemVal arg_v = args[5];
    size_t sz = (size_t)lem_big_to_u64(lem_fn_type_size(wv, ty).v.big), i;
    HostAlloc *ha;
    uint8_t *p;
    LemVal *bs;
    LemVal old_v, nv_opt, nbs;
    if (sz == 0u || (addr % sz) != 0ULL) {
      LemVal e = lem_mk_str("misaligned_atomic");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    ha = find_host_alloc(addr, sz);
    if (!ha) {
      LemVal e = lem_mk_str("oob_atomic");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    if (!ha->writable) {
      LemVal e = lem_mk_str("readonly_atomic");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    if (host_track_atomics) {
      int ar = lem_atomic_spans_access(&host_atomic_spans, addr, sz);
      if (ar < 0) exit(2);
      if (ar == 0) {
        LemVal e = lem_mk_str("data_race");
        return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
      }
    }
    p = ha->ptr + (size_t)(addr - ha->base);
    bs = (LemVal *)lem_alloc(sz * sizeof(LemVal));
    for (i = 0; i < sz; i++) bs[i] = lem_mk_u64((uint64_t)p[i]);
    old_v = lem_fn_decode_val(wv, ty, lem_mk_list(sz, bs));
    nv_opt = lem_fn_eval_rmw_val(wv, op, ty, old_v, arg_v);
    nbs = lem_fn_encode_zero(wv, ty, nv_opt.v.en->args[0]);
    for (i = 0; i < sz; i++) p[i] = (uint8_t)lem_big_to_u64(nbs.v.seq->items[i].v.big);
    return lem_mk_enum(lem_intern_sym("Result.Ok"), 1, &old_v);
  }
  if (strcmp(m, "atomic_cmpxchg") == 0) {
    LemVal wv = args[0], ty = args[3];
    uint64_t addr = lem_big_to_u64(args[4].v.big);
    LemVal exp_v = args[5], new_v = args[6];
    size_t sz = (size_t)lem_big_to_u64(lem_fn_type_size(wv, ty).v.big), i;
    HostAlloc *ha;
    uint8_t *p;
    LemVal *bs;
    LemVal cur_bs, exp_bs, old_v, ok_b, pr[2], tup;
    if (sz == 0u || (addr % sz) != 0ULL) {
      LemVal e = lem_mk_str("misaligned_atomic");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    ha = find_host_alloc(addr, sz);
    if (!ha) {
      LemVal e = lem_mk_str("oob_atomic");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    if (!ha->writable) {
      LemVal e = lem_mk_str("readonly_atomic");
      return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
    }
    if (host_track_atomics) {
      int ar = lem_atomic_spans_access(&host_atomic_spans, addr, sz);
      if (ar < 0) exit(2);
      if (ar == 0) {
        LemVal e = lem_mk_str("data_race");
        return lem_mk_enum(lem_intern_sym("Result.Err"), 1, &e);
      }
    }
    p = ha->ptr + (size_t)(addr - ha->base);
    bs = (LemVal *)lem_alloc(sz * sizeof(LemVal));
    for (i = 0; i < sz; i++) bs[i] = lem_mk_u64((uint64_t)p[i]);
    cur_bs = lem_mk_list(sz, bs);
    old_v = lem_fn_decode_val(wv, ty, cur_bs);
    exp_bs = lem_fn_encode_zero(wv, ty, exp_v);
    if (lem_val_eq(cur_bs, exp_bs)) {
      LemVal nbs = lem_fn_encode_zero(wv, ty, new_v);
      for (i = 0; i < sz; i++) p[i] = (uint8_t)lem_big_to_u64(nbs.v.seq->items[i].v.big);
      { LemVal ba[2]; ba[0] = lem_mk_u64(1); ba[1] = lem_mk_u64(1); ok_b = lem_mk_enum(lem_intern_sym("Val.Bits"), 2, ba); }
    } else {
      { LemVal ba[2]; ba[0] = lem_mk_u64(1); ba[1] = lem_mk_u64(0); ok_b = lem_mk_enum(lem_intern_sym("Val.Bits"), 2, ba); }
    }
    pr[0] = old_v; pr[1] = ok_b;
    tup = lem_mk_tuple(2, pr);
    return lem_mk_enum(lem_intern_sym("Result.Ok"), 1, &tup);
  }
  return lem_mk_unit();
}

static int run_host_mode(LemVal tcfg, LemVal prog, int argc, char **argv) {
  LemHandlerFrame hf;
  LemVal dummy = lem_mk_unit();
  LemVal args_v = make_argv_val(argc, argv);
  LemVal ch0 = make_step_oracle(0, 0);
  LemVal ex_opt, ex;
  uint64_t step_i;

  free_host_allocs();
  hf.cap_sym = lem_intern_sym("CoreMem");
  hf.state = &dummy;
  hf.dispatch = host_c99_dispatch;
  hf.prev = lem_handler_top;
  lem_handler_top = &hf;

  ex_opt = lem_demand_fn_init_exec(tcfg, prog, args_v, ch0);
  if (strcmp(lem_sym_str(ex_opt.v.en->var_sym), "some") != 0) {
    lem_handler_top = hf.prev;
    fprintf(stderr, "lemmy0 --host: init_exec failed\n");
    return 1;
  }
  ex = ex_opt.v.en->args[0];
  for (step_i = 0; step_i < 2000000ULL; step_i++) {
    LemVal st = lem_rec_get(ex, lem_intern_sym("status"));
    if (lem_fn_is_terminal(st).v.b) {
      lem_handler_top = hf.prev;
      free_host_allocs();
      return exit_for_status(st);
    }
    {
      LemVal ev = lem_demand_fn_step_exec(&ex, make_step_oracle(step_i, 0));
      handle_event_io(ev);
    }
  }
  lem_handler_top = hf.prev;
  free_host_allocs();
  return exit_for_status(lem_rec_get(ex, lem_intern_sym("status")));
}

LemVal lem_demand_fn_run_host(LemVal lv_tcfg, LemVal lv_prog, LemVal lv_args) {
  LemHandlerFrame hf;
  LemVal dummy = lem_mk_unit();
  LemVal ch0 = make_step_oracle(0, 0);
  LemVal ex_opt, ex, st;
  LemVal *out_bytes = NULL;
  size_t nout = 0, out_cap = 0;
  uint64_t step_i;
  LemVal pair[2];

  free_host_allocs();
  hf.cap_sym = lem_intern_sym("CoreMem");
  hf.state = &dummy;
  hf.dispatch = host_c99_dispatch;
  hf.prev = lem_handler_top;
  lem_handler_top = &hf;

  ex_opt = lem_demand_fn_init_exec(lv_tcfg, lv_prog, lv_args, ch0);
  if (strcmp(lem_sym_str(ex_opt.v.en->var_sym), "some") != 0) {
    LemVal r = lem_mk_str("init_failed");
    lem_handler_top = hf.prev;
    free_host_allocs();
    pair[0] = lem_mk_list(0u, NULL);
    pair[1] = lem_mk_enum(lem_intern_sym("Status.Stuck"), 1u, &r);
    return lem_mk_tuple(2u, pair);
  }
  ex = ex_opt.v.en->args[0];
  for (step_i = 0; step_i < 200000ULL; step_i++) {
    st = lem_rec_get(ex, lem_intern_sym("status"));
    if (lem_fn_is_terminal(st).v.b) break;
    {
      LemVal ev = lem_demand_fn_step_exec(&ex, make_step_oracle(step_i, 0));
      if (strcmp(lem_sym_str(ev.v.en->var_sym), "Event.SysWrite") == 0 &&
          lem_big_to_i64(ev.v.en->args[0].v.big) == 1) {
        LemVal bs = ev.v.en->args[1];
        size_t bi;
        for (bi = 0; bi < bs.v.seq->len; bi++) {
          if (nout == out_cap) {
            out_cap = out_cap ? out_cap * 2u : 64u;
            out_bytes = (LemVal *)realloc(out_bytes, out_cap * sizeof(LemVal));
          }
          out_bytes[nout++] = bs.v.seq->items[bi];
        }
      }
    }
  }
  st = lem_rec_get(ex, lem_intern_sym("status"));
  lem_handler_top = hf.prev;
  free_host_allocs();
  pair[0] = lem_mk_list(nout, out_bytes);
  pair[1] = st;
  free(out_bytes);
  return lem_mk_tuple(2u, pair);
}
#endif /* !LEM_FAST_DRIVER */

/* ---- Mode C: Compiled .core -> ISO C99 Emitter ----
   Emits per-function, per-basic-block ISO C99 functions for CoreProgram. */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 3
LDRV_API void emit_c_ident(FILE *fp, const char *s) {
  while (*s) {
    unsigned char c = (unsigned char)*s++;
    if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) fputc((int)c, fp);
    else fprintf(fp, "_%02x", (unsigned)c);
  }
}

LDRV_API unsigned c99_scalar_width(LemVal ty, uint64_t pointer_width) {
  const char *name = lem_sym_str(ty.v.en->var_sym);
  if (strcmp(name, "CoreType.I1") == 0) return 1u;
  if (strcmp(name, "CoreType.I8") == 0) return 8u;
  if (strcmp(name, "CoreType.I16") == 0) return 16u;
  if (strcmp(name, "CoreType.I32") == 0) return 32u;
  if (strcmp(name, "CoreType.I64") == 0) return 64u;
  if (strcmp(name, "CoreType.IPtr") == 0 || strcmp(name, "CoreType.Ptr") == 0 ||
      strcmp(name, "CoreType.FnPtr") == 0) return (unsigned)pointer_width;
  return 0u;
}

LDRV_API int c99_scalar_bin_op(LemVal op) {
  static const char *const names[] = { "IntBinOp.Add", "IntBinOp.Sub", "IntBinOp.Mul",
    "IntBinOp.And", "IntBinOp.Or", "IntBinOp.Xor", "IntBinOp.UDiv", "IntBinOp.URem",
    "IntBinOp.Shl", "IntBinOp.LShr", "IntBinOp.ShlMask", "IntBinOp.LShrMask" };
  size_t i;
  for (i = 0; i < sizeof(names) / sizeof(*names); i++)
    if (strcmp(lem_sym_str(op.v.en->var_sym), names[i]) == 0) return (int)i;
  return -1;
}

LDRV_API int c99_scalar_cmp_op(LemVal op) {
  static const char *const names[] = { "CmpPred.Eq", "CmpPred.Ne", "CmpPred.Ult",
    "CmpPred.Ule", "CmpPred.Ugt", "CmpPred.Uge", "CmpPred.Slt", "CmpPred.Sle",
    "CmpPred.Sgt", "CmpPred.Sge" };
  size_t i;
  for (i = 0; i < sizeof(names) / sizeof(*names); i++)
    if (strcmp(lem_sym_str(op.v.en->var_sym), names[i]) == 0) return (int)i;
  return -1;
}

#ifndef LEM_FAST_DRIVER
static void emit_val_c(FILE *fp, LemVal v) {
  const char *vn = lem_sym_str(v.v.en->var_sym);
  if (strcmp(vn, "Val.Bits") == 0) {
    uint64_t bw = lem_big_to_u64(v.v.en->args[0].v.big);
    if (bw <= 64u) {
      uint64_t uv = lem_big_to_u64(v.v.en->args[1].v.big);
      fprintf(fp, "c99_bits(%luu, (uint64_t)%luULL)", (unsigned long)bw, (unsigned long)uv);
    } else {
      /* 128-bit literal */
      LemBig *b = v.v.en->args[1].v.big;
      uint64_t lo = (b->len > 0) ? ((uint64_t)b->limbs[0] | ((b->len > 1 ? (uint64_t)b->limbs[1] : 0ULL) << 32)) : 0ULL;
      uint64_t hi = (b->len > 2) ? ((uint64_t)b->limbs[2] | ((b->len > 3 ? (uint64_t)b->limbs[3] : 0ULL) << 32)) : 0ULL;
      fprintf(fp, "c99_bits128((uint64_t)%luULL, (uint64_t)%luULL)", (unsigned long)lo, (unsigned long)hi);
    }
  } else {
    LemVal es = v.v.en->args[0];
    size_t i;
    fprintf(fp, "c99_agg(%luu", (unsigned long)es.v.seq->len);
    if (es.v.seq->len > 0) {
      fprintf(fp, ", (LemVal[]){ ");
      for (i = 0; i < es.v.seq->len; i++) {
        if (i > 0) fprintf(fp, ", ");
        emit_val_c(fp, es.v.seq->items[i]);
      }
      fprintf(fp, " }");
    } else {
      fprintf(fp, ", NULL");
    }
    fprintf(fp, ")");
  }
}

static void emit_type_c(FILE *fp, LemVal ty) {
  const char *vn = lem_sym_str(ty.v.en->var_sym);
  if (ty.v.en->nargs == 0) {
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL)", vn);
    return;
  }
  if (strcmp(vn, "CoreType.Vec") == 0 || strcmp(vn, "CoreType.Array") == 0) {
    uint64_t n = lem_big_to_u64(ty.v.en->args[0].v.big);
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"%s\"), 2u, (LemVal[]){ lem_mk_u64(%luULL), ", vn, (unsigned long)n);
    emit_type_c(fp, ty.v.en->args[1]);
    fprintf(fp, " })");
    return;
  }
  if (strcmp(vn, "CoreType.FnPtr") == 0) {
    int is_c = ty.v.en->args[0].v.b;
    LemVal ps = ty.v.en->args[1], rs = ty.v.en->args[2];
    size_t i;
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"CoreType.FnPtr\"), 3u, (LemVal[]){ lem_mk_bool(%d), ", is_c);
    if (ps.v.seq->len == 0) fprintf(fp, "lem_mk_list(0u, NULL), ");
    else {
      fprintf(fp, "lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)ps.v.seq->len);
      for (i = 0; i < ps.v.seq->len; i++) { if (i) fprintf(fp, ", "); emit_type_c(fp, ps.v.seq->items[i]); }
      fprintf(fp, " }), ");
    }
    if (rs.v.seq->len == 0) fprintf(fp, "lem_mk_list(0u, NULL) })");
    else {
      fprintf(fp, "lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)rs.v.seq->len);
      for (i = 0; i < rs.v.seq->len; i++) { if (i) fprintf(fp, ", "); emit_type_c(fp, rs.v.seq->items[i]); }
      fprintf(fp, " }) })");
    }
    return;
  }
  if (strcmp(vn, "CoreType.Struct") == 0) {
    LemVal fs = ty.v.en->args[0];
    size_t i;
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"CoreType.Struct\"), 1u, (LemVal[]){ lem_mk_list(%luu, (LemVal[]){ ",
            (unsigned long)fs.v.seq->len);
    for (i = 0; i < fs.v.seq->len; i++) {
      LemVal fty = lem_rec_get(fs.v.seq->items[i], lem_intern_sym("ty"));
      uint64_t ao = lem_big_to_u64(lem_rec_get(fs.v.seq->items[i], lem_intern_sym("align_override")).v.big);
      if (i) fprintf(fp, ", ");
      fprintf(fp, "c99_field_ty(");
      emit_type_c(fp, fty);
      fprintf(fp, ", %luULL)", (unsigned long)ao);
    }
    fprintf(fp, " }) })");
    return;
  }
  if (strcmp(vn, "CoreType.PackedStruct") == 0) {
    LemVal fs = ty.v.en->args[0];
    size_t i;
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"CoreType.PackedStruct\"), 1u, (LemVal[]){ lem_mk_list(%luu, (LemVal[]){ ",
            (unsigned long)fs.v.seq->len);
    for (i = 0; i < fs.v.seq->len; i++) { if (i) fprintf(fp, ", "); emit_type_c(fp, fs.v.seq->items[i]); }
    fprintf(fp, " }) })");
    return;
  }
}

static void emit_operand_c(FILE *fp, LemVal op) {
  const char *vn = lem_sym_str(op.v.en->var_sym);
  if (strcmp(vn, "Operand.Local") == 0) {
    fprintf(fp, "r_");
    emit_c_ident(fp, lem_sym_str(op.v.en->args[0].v.sym));
  } else if (strcmp(vn, "Operand.Lit") == 0) {
    emit_val_c(fp, op.v.en->args[1]);
  } else {
    fprintf(fp, "c99_bits(C99_PW, addr_sym_");
    emit_c_ident(fp, lem_sym_str(op.v.en->args[0].v.sym));
    fprintf(fp, ")");
  }
}

static void emit_arch_expr_c(FILE *fp, LemVal e) {
  const char *vn = lem_sym_str(e.v.en->var_sym);
  LemVal *a = e.v.en->args;
  if (strcmp(vn, "ArchExpr.Arg") == 0) {
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"ArchExpr.Arg\"), 1u, (LemVal[]){ lem_mk_u64(%luULL) })",
            (unsigned long)lem_big_to_u64(a[0].v.big));
  } else if (strcmp(vn, "ArchExpr.ConstVal") == 0) {
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"ArchExpr.ConstVal\"), 2u, (LemVal[]){ ");
    emit_type_c(fp, a[0]); fprintf(fp, ", "); emit_val_c(fp, a[1]); fprintf(fp, " })");
  } else if (strcmp(vn, "ArchExpr.IntBin") == 0 || strcmp(vn, "ArchExpr.ICmp") == 0 || strcmp(vn, "ArchExpr.FhwBin") == 0) {
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"%s\"), 4u, (LemVal[]){ lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
            vn, lem_sym_str(a[0].v.en->var_sym));
    emit_type_c(fp, a[1]); fprintf(fp, ", ");
    emit_arch_expr_c(fp, a[2]); fprintf(fp, ", ");
    emit_arch_expr_c(fp, a[3]); fprintf(fp, " })");
  } else if (strcmp(vn, "ArchExpr.IntUn") == 0 || strcmp(vn, "ArchExpr.Reduce") == 0) {
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"%s\"), 3u, (LemVal[]){ lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
            vn, lem_sym_str(a[0].v.en->var_sym));
    emit_type_c(fp, a[1]); fprintf(fp, ", ");
    emit_arch_expr_c(fp, a[2]); fprintf(fp, " })");
  } else if (strcmp(vn, "ArchExpr.Conv") == 0) {
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"ArchExpr.Conv\"), 4u, (LemVal[]){ lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
            lem_sym_str(a[0].v.en->var_sym));
    emit_type_c(fp, a[1]); fprintf(fp, ", ");
    emit_arch_expr_c(fp, a[2]); fprintf(fp, ", ");
    emit_type_c(fp, a[3]); fprintf(fp, " })");
  } else if (strcmp(vn, "ArchExpr.Select") == 0) {
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"ArchExpr.Select\"), 3u, (LemVal[]){ ");
    emit_arch_expr_c(fp, a[0]); fprintf(fp, ", ");
    emit_arch_expr_c(fp, a[1]); fprintf(fp, ", ");
    emit_arch_expr_c(fp, a[2]); fprintf(fp, " })");
  } else if (strcmp(vn, "ArchExpr.ExtractElem") == 0) {
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"ArchExpr.ExtractElem\"), 2u, (LemVal[]){ ");
    emit_arch_expr_c(fp, a[0]); fprintf(fp, ", ");
    emit_arch_expr_c(fp, a[1]); fprintf(fp, " })");
  } else if (strcmp(vn, "ArchExpr.VecPack") == 0) {
    LemVal es = a[0];
    size_t i;
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"ArchExpr.VecPack\"), 1u, (LemVal[]){ lem_mk_list(%luu",
            (unsigned long)es.v.seq->len);
    if (es.v.seq->len == 0) fprintf(fp, ", NULL) })");
    else {
      fprintf(fp, ", (LemVal[]){ ");
      for (i = 0; i < es.v.seq->len; i++) { if (i) fprintf(fp, ", "); emit_arch_expr_c(fp, es.v.seq->items[i]); }
      fprintf(fp, " }) })");
    }
  } else if (strcmp(vn, "ArchExpr.FhwFma") == 0) {
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"ArchExpr.FhwFma\"), 4u, (LemVal[]){ ");
    emit_type_c(fp, a[0]); fprintf(fp, ", ");
    emit_arch_expr_c(fp, a[1]); fprintf(fp, ", ");
    emit_arch_expr_c(fp, a[2]); fprintf(fp, ", ");
    emit_arch_expr_c(fp, a[3]); fprintf(fp, " })");
  } else {
    fprintf(fp, "lem_mk_enum(lem_intern_sym(\"ArchExpr.Arg\"), 1u, (LemVal[]){ lem_mk_u64(0ULL) })");
  }
}
#endif /* !LEM_FAST_DRIVER */

LDRV_API int find_blk_index(LemVal blks, uint32_t lbl_sym) {
  size_t i;
  for (i = 0; i < blks.v.seq->len; i++) {
    LemVal bl = lem_rec_get(blks.v.seq->items[i], lem_intern_sym("label"));
    if (bl.v.sym == lbl_sym) return (int)i;
  }
  return 0;
}

#ifndef LEM_FAST_DRIVER
static void emit_return_collect(FILE *fp, size_t n) {
  size_t i;
  fprintf(fp, "#ifndef LEM_PTHREADS\n        lem_core_collect(_fmark, %luu, ", (unsigned long)n);
  if (n == 0) {
    fprintf(fp, "NULL");
  } else {
    fprintf(fp, "(LemVal *[]){ ");
    for (i = 0; i < n; i++) {
      if (i) fprintf(fp, ", ");
      fprintf(fp, "&_rets[%luu]", (unsigned long)i);
    }
    fprintf(fp, " }");
  }
  fprintf(fp, ");\n#endif\n");
}
#endif /* !LEM_FAST_DRIVER */

#include "bootstrap/lemmy0_native_emit.h"
#elif LEM_FAST_PART == 9 || LEM_FAST_PART == 11 || LEM_FAST_PART == 7 || LEM_FAST_PART == 10
extern void emit_c_ident(FILE *fp, const char *s);
extern unsigned c99_scalar_width(LemVal ty, uint64_t pointer_width);
extern int c99_scalar_bin_op(LemVal op);
extern int c99_scalar_cmp_op(LemVal op);
extern int find_blk_index(LemVal blks, uint32_t lbl_sym);
#include "bootstrap/lemmy0_native_emit.h"
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 3 */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 7
LDRV_API LemVal driver_find_main_fn(LemVal fns) {
#ifdef LEM_FAST_DRIVER
  size_t i;
  uint32_t sym_exp = lem_intern_sym("export_info");
  uint32_t sym_isc = lem_intern_sym("is_c");
  uint32_t sym_es = lem_intern_sym("export_sym");
  for (i = 0; i < fns.v.seq->len; i++) {
    LemVal f = fns.v.seq->items[i];
    LemVal exi = lem_rec_get(f, sym_exp);
    if (strcmp(lem_sym_str(exi.v.en->var_sym), "some") == 0) {
      LemVal es = exi.v.en->args[0];
      LemVal esym = lem_rec_get(es, sym_es);
      if (!lem_rec_get(es, sym_isc).v.b &&
          esym.v.str.len == 4u && memcmp(esym.v.str.data, "main", 4u) == 0) {
        return lem_mk_some(f);
      }
    }
  }
  return lem_mk_none();
#else
  return lem_fn_find_main_fn(fns);
#endif
}

/* Globals start zeroed. Fill flat byte buffer (when <= 4 MiB) so dense global
   initializers emit compact static const arrays + memcpy instead of hundreds of
   thousands of byte-by-byte assignments in c99_init_program(). */

LDRV_API void fill_global_init_bytes(uint8_t *buf, size_t buf_sz, LemVal w,
                                   LemVal ty, LemVal value, uint64_t base) {
  LemVal rty = lem_fn_resolve_type(w, ty);
  const char *kind = lem_sym_str(rty.v.en->var_sym);
  size_t i;
  if (strcmp(lem_sym_str(value.v.en->var_sym), "Val.Agg") == 0) {
    LemVal values = value.v.en->args[0];
    if (strcmp(kind, "CoreType.Array") == 0 || strcmp(kind, "CoreType.Vec") == 0) {
      LemVal element = rty.v.en->args[1];
      const char *ek = lem_sym_str(element.v.en->var_sym);
      if (strcmp(ek, "CoreType.I8") == 0) {
        for (i = 0; i < values.v.seq->len; i++) {
          uint64_t byte = lem_big_to_u64(values.v.seq->items[i].v.en->args[1].v.big);
          if (byte != 0 && base + i < buf_sz) buf[base + i] = (uint8_t)byte;
        }
        return;
      }
      if (strcmp(ek, "CoreType.I64") == 0) {
        for (i = 0; i < values.v.seq->len; i++) {
          uint64_t v = lem_big_to_u64(values.v.seq->items[i].v.en->args[1].v.big);
          if (v != 0 && base + i * 8u + 8u <= buf_sz) {
            size_t bi;
            for (bi = 0; bi < 8u; bi++) buf[base + i * 8u + bi] = (uint8_t)((v >> (bi * 8u)) & 0xFFu);
          }
        }
        return;
      }
      if (strcmp(ek, "CoreType.I32") == 0) {
        for (i = 0; i < values.v.seq->len; i++) {
          uint64_t v = lem_big_to_u64(values.v.seq->items[i].v.en->args[1].v.big);
          if (v != 0 && base + i * 4u + 4u <= buf_sz) {
            size_t bi;
            for (bi = 0; bi < 4u; bi++) buf[base + i * 4u + bi] = (uint8_t)((v >> (bi * 8u)) & 0xFFu);
          }
        }
        return;
      }
      {
        uint64_t stride = lem_big_to_u64((strcmp(kind, "CoreType.Array") == 0
          ? lem_fn_type_stride(w, element) : lem_fn_type_size(w, element)).v.big);
        for (i = 0; i < values.v.seq->len; i++)
          fill_global_init_bytes(buf, buf_sz, w, element, values.v.seq->items[i], base + i * stride);
      }
      return;
    }
    if (strcmp(kind, "CoreType.Struct") == 0 || strcmp(kind, "CoreType.PackedStruct") == 0) {
      int ordinary = strcmp(kind, "CoreType.Struct") == 0;
      LemVal fields = rty.v.en->args[0], empty = lem_mk_list(0u, NULL);
      LemVal layout = ordinary
        ? lem_fn_struct_layout_walk(w, fields, lem_mk_u64(0), empty)
        : lem_fn_packed_offsets_walk(w, fields, lem_mk_u64(0), empty);
      LemVal offsets = lem_tuple_proj(layout, 1);
      for (i = 0; i < values.v.seq->len; i++) {
        LemVal field = ordinary ? lem_rec_get(fields.v.seq->items[i], lem_intern_sym("ty"))
                                : fields.v.seq->items[i];
        uint64_t offset = lem_big_to_u64(offsets.v.seq->items[i].v.big);
        fill_global_init_bytes(buf, buf_sz, w, field, values.v.seq->items[i], base + offset);
      }
      return;
    }
  }
  {
    LemVal bytes = lem_fn_encode_zero(w, rty, value);
    for (i = 0; i < bytes.v.seq->len; i++) {
      uint64_t byte = lem_big_to_u64(bytes.v.seq->items[i].v.big);
      if (byte != 0 && base + i < buf_sz) buf[base + i] = (uint8_t)byte;
    }
  }
}

LDRV_API void emit_global_init_sparse(FILE *fp, const char *name, LemVal w,
                                    LemVal ty, LemVal value, uint64_t base) {
  LemVal rty = lem_fn_resolve_type(w, ty);
  const char *kind = lem_sym_str(rty.v.en->var_sym);
  size_t i;
  if (strcmp(lem_sym_str(value.v.en->var_sym), "Val.Agg") == 0) {
    LemVal values = value.v.en->args[0];
    if (strcmp(kind, "CoreType.Array") == 0 || strcmp(kind, "CoreType.Vec") == 0) {
      LemVal element = rty.v.en->args[1];
      uint64_t stride = lem_big_to_u64((strcmp(kind, "CoreType.Array") == 0
        ? lem_fn_type_stride(w, element) : lem_fn_type_size(w, element)).v.big);
      for (i = 0; i < values.v.seq->len; i++)
        emit_global_init_sparse(fp, name, w, element, values.v.seq->items[i], base + i * stride);
      return;
    }
    if (strcmp(kind, "CoreType.Struct") == 0 || strcmp(kind, "CoreType.PackedStruct") == 0) {
      int ordinary = strcmp(kind, "CoreType.Struct") == 0;
      LemVal fields = rty.v.en->args[0], empty = lem_mk_list(0u, NULL);
      LemVal layout = ordinary
        ? lem_fn_struct_layout_walk(w, fields, lem_mk_u64(0), empty)
        : lem_fn_packed_offsets_walk(w, fields, lem_mk_u64(0), empty);
      LemVal offsets = lem_tuple_proj(layout, 1);
      for (i = 0; i < values.v.seq->len; i++) {
        LemVal field = ordinary ? lem_rec_get(fields.v.seq->items[i], lem_intern_sym("ty"))
                                : fields.v.seq->items[i];
        uint64_t offset = lem_big_to_u64(offsets.v.seq->items[i].v.big);
        emit_global_init_sparse(fp, name, w, field, values.v.seq->items[i], base + offset);
      }
      return;
    }
  }
  {
    LemVal bytes = lem_fn_encode_zero(w, rty, value);
    for (i = 0; i < bytes.v.seq->len; i++) {
      uint64_t byte = lem_big_to_u64(bytes.v.seq->items[i].v.big);
      if (byte != 0) {
        fprintf(fp, "  ptr_sym_"); emit_c_ident(fp, name);
        fprintf(fp, "[%luu] = %luu;\n", (unsigned long)(base + i), (unsigned long)byte);
      }
    }
  }
}

typedef struct {
  size_t off;
  size_t len;
} GlobRun;

typedef struct {
  uint8_t *bytes;
  size_t sz;
  GlobRun *runs;
  size_t nruns;
  int use_sparse;
} GlobInitPlan;

#ifndef LEM_FAST_DRIVER
static void build_global_init_plans(GlobInitPlan *plans, LemVal globals, LemVal pw_v) {
  size_t i;
  for (i = 0; i < globals.v.seq->len; i++) {
    LemVal g = globals.v.seq->items[i];
    LemVal ty = lem_rec_get(g, lem_intern_sym("ty"));
    LemVal iv = lem_rec_get(g, lem_intern_sym("init_val"));
    uint64_t sz = lem_big_to_u64(lem_fn_type_size(pw_v, ty).v.big);
    memset(&plans[i], 0, sizeof(plans[i]));
    plans[i].sz = (size_t)sz;
    if (sz == 0u) continue;
    if (sz > 4u * 1024u * 1024u) {
      plans[i].use_sparse = 1;
      continue;
    }
    plans[i].bytes = (uint8_t *)calloc((size_t)sz, 1u);
    if (!plans[i].bytes) exit(2);
    fill_global_init_bytes(plans[i].bytes, (size_t)sz, pw_v, ty, iv, 0u);
    {
      size_t pos = 0, cap = 0;
      while (pos < (size_t)sz) {
        size_t start, end;
        while (pos < (size_t)sz && plans[i].bytes[pos] == 0u) pos++;
        if (pos >= (size_t)sz) break;
        start = pos;
        end = pos + 1u;
        pos++;
        while (pos < (size_t)sz) {
          if (plans[i].bytes[pos] != 0u) {
            end = pos + 1u;
            pos++;
          } else {
            size_t z = pos;
            while (z < (size_t)sz && plans[i].bytes[z] == 0u && z - pos <= 32u) z++;
            if (z < (size_t)sz && plans[i].bytes[z] != 0u && z - pos <= 32u) {
              pos = z;
            } else {
              pos = z;
              break;
            }
          }
        }
        if (plans[i].nruns == cap) {
          cap = cap ? cap * 2u : 4u;
          plans[i].runs = (GlobRun *)realloc(plans[i].runs, cap * sizeof(GlobRun));
          if (!plans[i].runs) exit(2);
        }
        plans[i].runs[plans[i].nruns].off = start;
        plans[i].runs[plans[i].nruns].len = end - start;
        plans[i].nruns++;
      }
    }
  }
}

static void emit_global_init_data_tables(FILE *fp, LemVal globals, const GlobInitPlan *plans) {
  size_t i, r, k;
  for (i = 0; i < globals.v.seq->len; i++) {
    const char *nm = lem_sym_str(lem_rec_get(globals.v.seq->items[i], lem_intern_sym("name")).v.sym);
    if (plans[i].use_sparse) continue;
    for (r = 0; r < plans[i].nruns; r++) {
      size_t off = plans[i].runs[r].off, len = plans[i].runs[r].len;
      if (len <= 4u) continue;
      fprintf(fp, "static const uint8_t init_sym_");
      emit_c_ident(fp, nm);
      fprintf(fp, "_%lu[%luu] = {", (unsigned long)r, (unsigned long)len);
      for (k = 0; k < len; k++) {
        if ((k & 15u) == 0u) fputs(k ? ",\n  " : "\n  ", fp);
        else fputs(",", fp);
        fprintf(fp, "%u", (unsigned)plans[i].bytes[off + k]);
      }
      fputs("\n};\n", fp);
    }
  }
}

static void emit_global_init_copies(FILE *fp, LemVal globals, const GlobInitPlan *plans, LemVal pw_v) {
  size_t i, r, k, j;
  for (i = 0; i < globals.v.seq->len; i++) {
    LemVal g = globals.v.seq->items[i];
    const char *nm = lem_sym_str(lem_rec_get(g, lem_intern_sym("name")).v.sym);
    LemVal srefs = lem_rec_get(g, lem_intern_sym("sym_refs"));
    if (plans[i].use_sparse) {
      LemVal ty = lem_rec_get(g, lem_intern_sym("ty"));
      LemVal iv = lem_rec_get(g, lem_intern_sym("init_val"));
      emit_global_init_sparse(fp, nm, pw_v, ty, iv, 0u);
    } else {
      for (r = 0; r < plans[i].nruns; r++) {
        size_t off = plans[i].runs[r].off, len = plans[i].runs[r].len;
        if (len <= 4u) {
          for (k = 0; k < len; k++) {
            if (plans[i].bytes[off + k] != 0u) {
              fprintf(fp, "  ptr_sym_"); emit_c_ident(fp, nm);
              fprintf(fp, "[%luu] = %uu;\n", (unsigned long)(off + k), (unsigned)plans[i].bytes[off + k]);
            }
          }
        } else {
          fprintf(fp, "  memcpy(ptr_sym_"); emit_c_ident(fp, nm);
          if (off) fprintf(fp, " + %luu", (unsigned long)off);
          fprintf(fp, ", init_sym_"); emit_c_ident(fp, nm);
          fprintf(fp, "_%lu, %luu);\n", (unsigned long)r, (unsigned long)len);
        }
      }
    }
    for (j = 0; j < srefs.v.seq->len; j++) {
      LemVal pr = srefs.v.seq->items[j];
      uint64_t off = lem_big_to_u64(lem_tuple_proj(pr, 1).v.big);
      const char *tsym = lem_sym_str(lem_tuple_proj(pr, 2).v.sym);
      fprintf(fp, "  { uint64_t _p = addr_sym_"); emit_c_ident(fp, tsym);
      fprintf(fp, "; size_t _bi; for (_bi = 0; _bi < (size_t)(C99_PW / 8ULL); _bi++) ptr_sym_");
      emit_c_ident(fp, nm);
      fprintf(fp, "[%luu + _bi] = (uint8_t)((_p >> (_bi * 8u)) & 0xFFULL); }\n", (unsigned long)off);
    }
  }
}

static void free_global_init_plans(GlobInitPlan *plans, size_t n) {
  size_t i;
  for (i = 0; i < n; i++) {
    free(plans[i].bytes);
    free(plans[i].runs);
  }
  free(plans);
}

static void emit_demand_stubs(FILE *fp) {
  fprintf(fp, "#ifndef LEM_CORE_EMBEDDED\n");
  fprintf(fp, "LemVal lem_demand_fn_parse_core(LemVal w, LemVal s) { (void)w; (void)s; return lem_mk_none(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_run_host(LemVal t, LemVal p, LemVal a) { (void)t; (void)p; (void)a; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_run_c99(LemVal t, LemVal p, LemVal a) { (void)t; (void)p; (void)a; return lem_mk_unit(); }\n");
  fprintf(fp, "#ifdef LEM_HAS_REPLAY_CONTRACT\n");
  fprintf(fp, "LemVal lem_demand_fn_observe_host(LemVal i) { (void)i; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_observe_c99(LemVal i) { (void)i; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_replay_candidates(LemVal i, LemVal o, LemVal a, LemVal s) { (void)i; (void)o; (void)a; (void)s; return lem_mk_list(0u, NULL); }\n");
  fprintf(fp, "LemVal lem_demand_fn_replay_gate(LemVal i, LemVal r, LemVal o, LemVal res) { (void)i; (void)r; (void)o; (void)res; return lem_mk_bool(0); }\n");
  fprintf(fp, "#endif\n");
  fprintf(fp, "LemVal lem_demand_fn_run_c99_stream(LemVal t, LemVal p, LemVal i, LemVal m, LemVal f) { (void)t; (void)p; (void)i; (void)m; (void)f; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_run_c99_bounded(LemVal t, LemVal p, LemVal a, LemVal n) { (void)t; (void)p; (void)a; (void)n; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_bootstrap_budget_probe(LemVal m) { (void)m; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_bootstrap_parallel_outputs(void) { return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_run_c99_map_failure(LemVal t, LemVal p) { (void)t; (void)p; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_run_c99_registry_failure(LemVal t, LemVal p) { (void)t; (void)p; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_run_c99_allocation_lookup(LemVal t, LemVal p) { (void)t; (void)p; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_run_c99_stack_reuse(LemVal t, LemVal p) { (void)t; (void)p; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_shell_observer_failure_probe(void) { return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_lower_shells_target_lemmy2(LemVal s, LemVal w) { (void)s; (void)w; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_lower_shells_workspace_lemmy2(LemVal s, LemVal v, LemVal f) { (void)s; (void)v; (void)f; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_lower_shells_lemmy2(LemVal s, LemVal b, LemVal n) { (void)s; (void)b; (void)n; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_lower_lemmy1(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_core_translation_quick(LemVal s) { (void)s; return lem_mk_bool(0); }\n");
  fprintf(fp, "LemVal lem_demand_fn_core_translation_scoped(LemVal s) { (void)s; return lem_mk_bool(0); }\n");
  fprintf(fp, "LemVal lem_demand_fn_core_translation_sanitized(LemVal s) { (void)s; return lem_mk_bool(0); }\n");
  fprintf(fp, "LemVal lem_demand_fn_core_translation_native(LemVal s) { (void)s; return lem_mk_bool(0); }\n");
  fprintf(fp, "LemVal lem_demand_fn_bootstrap_source_tokens(LemVal s) { (void)s; return lem_mk_none(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_bootstrap_core_frontend(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_core_translation_frontend(LemVal s) { (void)s; return lem_mk_bool(0); }\n");
  fprintf(fp, "LemVal lem_demand_fn_core_translation_tables(LemVal s) { (void)s; return lem_mk_bool(0); }\n");
  fprintf(fp, "LemVal lem_demand_fn_lower_lemmy1_quick(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_scan_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_index_core_types_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_index_core_initializers_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_filter_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_parse_source_lemmy2(LemVal s, LemVal p) { (void)s; (void)p; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_parse_graph_lemmy2(LemVal s, LemVal c, LemVal w, LemVal e, LemVal b, LemVal n, LemVal k) { (void)s; (void)c; (void)w; (void)e; (void)b; (void)n; (void)k; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_parse_lemmy2(LemVal s, LemVal p, LemVal d) { (void)s; (void)p; (void)d; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_match_terminals_lemmy2(LemVal s, LemVal w, LemVal d) { (void)s; (void)w; (void)d; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_index_patterns_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_index_core_arch_expressions_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_core_terminator_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_core_instruction_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_data_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_file_graph_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_file_graph_limited_lemmy2(LemVal s, LemVal i, LemVal n, LemVal p) { (void)s; (void)i; (void)n; (void)p; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_file_items_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_file_items_limited_lemmy2(LemVal s, LemVal c) { (void)s; (void)c; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_data_range_lemmy2(LemVal s, LemVal b, LemVal e) { (void)s; (void)b; (void)e; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_definition_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_blocks_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_atom_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_atom_range_lemmy2(LemVal s, LemVal b, LemVal e) { (void)s; (void)b; (void)e; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_expression_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_surface_body_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_declaration_graph_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_expression_limited_lemmy2(LemVal s, LemVal n, LemVal p) { (void)s; (void)n; (void)p; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_surface_body_limited_lemmy2(LemVal s, LemVal n, LemVal p) { (void)s; (void)n; (void)p; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_declaration_graph_limited_lemmy2(LemVal s, LemVal n, LemVal p) { (void)s; (void)n; (void)p; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_expression_range_lemmy2(LemVal s, LemVal b, LemVal e) { (void)s; (void)b; (void)e; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_surface_body_range_lemmy2(LemVal s, LemVal b, LemVal e) { (void)s; (void)b; (void)e; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_declaration_graph_range_lemmy2(LemVal s, LemVal b, LemVal e) { (void)s; (void)b; (void)e; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_term_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_term_range_lemmy2(LemVal s, LemVal b, LemVal e) { (void)s; (void)b; (void)e; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_postfix_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_statements_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_core_header_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_core_function_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_core_program_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_read_core_source_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_index_core_declarations_lemmy2(LemVal s) { (void)s; return lem_mk_unit(); }\n");
  fprintf(fp, "LemVal lem_demand_fn_seed_accepts_demand(LemVal s) { (void)s; return lem_mk_bool(0); }\n");
  fprintf(fp, "#endif\n");
}
#endif /* !LEM_FAST_DRIVER */

LDRV_API void emit_extern_wrappers(FILE *fp, LemVal externs, const NativeProgIndex *nidx,
                                 uint64_t pw, const char *sto, int pure_native) {
  size_t i;
#ifndef LEM_FAST_DRIVER
  int replay_mode = (!pure_native && c99_emit_test_mode == 2);
#else
  int replay_mode = 0;
#endif
  for (i = 0; i < externs.v.seq->len; i++) {
    LemVal e = externs.v.seq->items[i];
    uint32_t esym_id = lem_rec_get(e, lem_intern_sym("name")).v.sym;
    const char *nm = lem_sym_str(esym_id);
    const char *es = lem_rec_get(e, lem_intern_sym("extern_sym")).v.str.data;
    int is_c = lem_rec_get(e, lem_intern_sym("is_c")).v.b;
    LemVal eps = lem_rec_get(e, lem_intern_sym("params"));
    LemVal ers = lem_rec_get(e, lem_intern_sym("results"));
    size_t np = eps.v.seq->len, nr = ers.v.seq->len, ri;
    const NativeDeclSlot *slot = native_index_find(nidx, esym_id);
    int sig_ok = slot ? (int)slot->sig_ok : 0;

#ifndef LEM_FAST_DRIVER
    if (replay_mode && is_c) {
      fprintf(fp, "%svoid cfn_", sto);
      emit_c_ident(fp, nm);
      fprintf(fp, "(const LemVal *_args, LemVal *_rets) {\n  (void)_args; (void)_rets;\n");
      if (nr == 0u) {
        fprintf(fp, "  c99_replay_foreign_call(\"%s\", %luu, _args, 0u, NULL, _rets);\n",
                es, (unsigned long)np);
      } else {
        fprintf(fp, "  LemVal _rtys[%luu];\n", (unsigned long)nr);
        for (ri = 0; ri < nr; ri++) {
          fprintf(fp, "  _rtys[%luu] = ", (unsigned long)ri);
          emit_type_c(fp, ers.v.seq->items[ri]);
          fprintf(fp, ";\n");
        }
        fprintf(fp, "  c99_replay_foreign_call(\"%s\", %luu, _args, %luu, _rtys, _rets);\n",
                es, (unsigned long)np, (unsigned long)nr);
      }
      fprintf(fp, "}\n");
      if (sig_ok) {
        emit_dfn_boxed_adapter(fp, strcmp(sto, "static ") == 0 ? "static inline " : sto, e, pw);
      }
      fprintf(fp, "%sconst C99FnPtr sym_", sto);
      emit_c_ident(fp, nm);
      fprintf(fp, " = cfn_");
      emit_c_ident(fp, nm);
      fprintf(fp, ";\n");
      fprintf(fp, "%suint64_t addr_sym_", sto);
      emit_c_ident(fp, nm);
      fprintf(fp, ";\n\n");
      continue;
    }
#endif

    if (sig_ok) {
      emit_dfn_proto(fp, sto, nm, np, nr, 1);
      fputs(" {\n", fp);
      for (ri = 0; ri < np; ri++) fprintf(fp, "  (void)_p%lu;\n", (unsigned long)ri);
      if (nr >= 2u) {
        for (ri = 0; ri < nr; ri++) fprintf(fp, "  *_o%lu = 0ULL;\n", (unsigned long)ri);
      }
      if (replay_mode) {
        if (strcmp(es, "write") == 0) {
          fputs(
            "  LemVal _resp = c99_replay_take_resp(c99_replay_req_builtin(\"write\"));\n"
            "  int64_t fd = c99_s32(_p0); uint64_t p = _p1; int64_t n = c99_s64(_p2);\n"
            "  const uint8_t *_bp = NULL;\n"
            "  int64_t _sr = lem_big_to_i64(lem_rec_get(_resp, lem_intern_sym(\"sys_ret\")).v.big);\n"
            "  if (n < 0) { C99_STUCK(\"bad_write_len\"); }\n"
            "  if (n > 0) {\n"
            "    C99Alloc *_al;\n"
            "    if ((uint64_t)(n - 1) > UINT64_MAX - p ||\n"
            "        (C99_PW == 32ULL && (p > 0x100000000ULL || (uint64_t)n > 0x100000000ULL - p))) {\n"
            "      C99_STUCK(\"oob_read\");\n"
            "    }\n"
            "    _al = c99_find_alloc(p, (size_t)n);\n"
            "    if (!_al) { C99_STUCK(\"oob_read\"); }\n"
            "    _bp = _al->ptr + (size_t)(p - _al->base);\n"
            "  }\n"
            "  if (_sr < 0) {\n"
            "    c99_replay_emit_sys_write(fd, NULL, 0u, _sr);\n"
            "    return (uint64_t)_sr;\n"
            "  }\n"
            "  {\n"
            "    uint64_t _k = ((uint64_t)n < (uint64_t)_sr) ? (uint64_t)n : (uint64_t)_sr;\n"
            "    c99_replay_emit_sys_write(fd, _bp, (size_t)_k, (int64_t)_k);\n"
            "    return _k;\n"
            "  }\n", fp);
        } else if (strcmp(es, "read") == 0) {
          fputs(
            "  LemVal _resp = c99_replay_take_resp(c99_replay_req_builtin(\"read\"));\n"
            "  int64_t fd = c99_s32(_p0); uint64_t p = _p1; int64_t n = c99_s64(_p2);\n"
            "  uint8_t *_bp = NULL;\n"
            "  int64_t _sr = lem_big_to_i64(lem_rec_get(_resp, lem_intern_sym(\"sys_ret\")).v.big);\n"
            "  if (n < 0) { C99_STUCK(\"bad_read_len\"); }\n"
            "  if (n > 0) {\n"
            "    C99Alloc *_al;\n"
            "    if ((uint64_t)(n - 1) > UINT64_MAX - p ||\n"
            "        (C99_PW == 32ULL && (p > 0x100000000ULL || (uint64_t)n > 0x100000000ULL - p))) {\n"
            "      C99_STUCK(\"oob_write\");\n"
            "    }\n"
            "    _al = c99_find_alloc(p, (size_t)n);\n"
            "    if (!_al) { C99_STUCK(\"oob_write\"); }\n"
            "    if (!_al->writable) { C99_STUCK(\"readonly_write\"); }\n"
            "    c99_replay_atomic_check_plain_write(p, (size_t)n);\n"
            "    _bp = _al->ptr + (size_t)(p - _al->base);\n"
            "  }\n"
            "  if (_sr < 0) {\n"
            "    c99_replay_emit_sys_read(fd, _sr, NULL, 0u);\n"
            "    return (uint64_t)_sr;\n"
            "  }\n"
            "  {\n"
            "    LemVal _sbs = lem_rec_get(_resp, lem_intern_sym(\"sys_bytes\"));\n"
            "    uint64_t _k = (uint64_t)n;\n"
            "    size_t _bi;\n"
            "    if ((uint64_t)_sr < _k) _k = (uint64_t)_sr;\n"
            "    if ((uint64_t)_sbs.v.seq->len < _k) _k = (uint64_t)_sbs.v.seq->len;\n"
            "    if (_k > 0ULL) c99_replay_atomic_commit_prefix(p, (size_t)_k);\n"
            "    for (_bi = 0u; _bi < (size_t)_k; _bi++) {\n"
            "      _bp[_bi] = (uint8_t)(lem_big_to_u64(_sbs.v.seq->items[_bi].v.big) & 0xFFu);\n"
            "    }\n"
            "    c99_replay_emit_sys_read(fd, (int64_t)_k, _bp, (size_t)_k);\n"
            "    return _k;\n"
            "  }\n", fp);
        } else if (strcmp(es, "open") == 0) {
          fputs(
            "  LemVal _resp = c99_replay_take_resp(c99_replay_req_builtin(\"open\"));\n"
            "  uint64_t p = _p0; int64_t n = c99_s64(_p1); uint64_t ufl = _p2; uint64_t umd = _p3;\n"
            "  const uint8_t *_bp = NULL;\n"
            "  int64_t _sr = c99_s32((uint64_t)lem_big_to_i64(lem_rec_get(_resp, lem_intern_sym(\"sys_ret\")).v.big));\n"
            "  if (n < 0) { C99_STUCK(\"bad_open_len\"); }\n"
            "  if (ufl > 2ULL) { C99_STUCK(\"bad_open_flags\"); }\n"
            "  if (umd != 0ULL) { C99_STUCK(\"bad_open_mode\"); }\n"
            "  if (n > 0) {\n"
            "    C99Alloc *_al;\n"
            "    if ((uint64_t)(n - 1) > UINT64_MAX - p ||\n"
            "        (C99_PW == 32ULL && (p > 0x100000000ULL || (uint64_t)n > 0x100000000ULL - p))) {\n"
            "      C99_STUCK(\"oob_read\");\n"
            "    }\n"
            "    _al = c99_find_alloc(p, (size_t)n);\n"
            "    if (!_al) { C99_STUCK(\"oob_read\"); }\n"
            "    _bp = _al->ptr + (size_t)(p - _al->base);\n"
            "  }\n"
            "  c99_replay_emit_sys_open(_bp, (size_t)n, c99_s32(ufl), c99_s32(umd), _sr);\n"
            "  return (uint64_t)(uint32_t)_sr;\n", fp);
        } else if (strcmp(es, "close") == 0) {
          fputs(
            "  LemVal _resp = c99_replay_take_resp(c99_replay_req_builtin(\"close\"));\n"
            "  int64_t fd = c99_s32(_p0);\n"
            "  int64_t _sr = lem_big_to_i64(lem_rec_get(_resp, lem_intern_sym(\"sys_ret\")).v.big);\n"
            "  int64_t _rc = (_sr < 0) ? c99_s32((uint64_t)_sr) : 0;\n"
            "  c99_replay_emit_sys_close(fd, _rc);\n"
            "  return (uint64_t)(uint32_t)_rc;\n", fp);
        } else if (strcmp(es, "clock_ns") == 0) {
          fputs(
            "  LemVal _resp = c99_replay_take_resp(c99_replay_req_builtin(\"clock_ns\"));\n"
            "  uint64_t _ns = lem_big_to_u64(lem_rec_get(_resp, lem_intern_sym(\"clock_ns\")).v.big);\n"
            "  c99_replay_emit_sys_clock(_ns);\n"
            "  return _ns;\n", fp);
        } else if (strcmp(es, "map") == 0) {
          fputs(
            "  LemVal _resp = c99_replay_take_resp(c99_replay_req_builtin(\"map\"));\n"
            "  int64_t n = c99_s64(_p0); size_t r; void *raw; uintptr_t mp; uint64_t vb;\n"
            "  int _mf = lem_rec_get(_resp, lem_intern_sym(\"map_fail\")).v.b;\n"
            "  if (n <= 0) { C99_STUCK(\"bad_map_len\"); }\n"
            "  if (_mf) return 0ULL;\n"
            "  if ((uint64_t)n > (uint64_t)SIZE_MAX - 8191u) c99_replay_capture_error(\"map_alloc_failed\");\n"
            "  r = ((size_t)n + 4095u) & ~(size_t)4095u;\n"
            "  if (C99_PW == 32ULL && (uint64_t)r >= 0x100000000ULL) c99_replay_capture_error(\"map_alloc_failed\");\n"
            "  raw = calloc(1u, r + 4096u);\n"
            "  if (!raw) c99_replay_capture_error(\"map_alloc_failed\");\n"
            "  mp = ((uintptr_t)raw + 4095u) & ~(uintptr_t)4095u;\n"
            "  vb = c99_next_addr((const void *)mp, r, 4096u);\n"
            "  if (!vb) { free(raw); c99_replay_capture_error(\"map_alloc_failed\"); }\n"
            "  if (!c99_try_reg_alloc(vb, (uint8_t *)mp, r, raw, 1, 1)) { free(raw); c99_replay_capture_error(\"map_alloc_failed\"); }\n"
            "  return vb;\n", fp);
        } else if (strcmp(es, "unmap") == 0) {
          fputs(
            "  uint64_t p = _p0; int64_t n = c99_s64(_p1);\n"
            "  size_t r, j; int ok = 0;\n"
            "  if (n <= 0 || (uint64_t)n > (uint64_t)SIZE_MAX - 4095u) { C99_STUCK(\"bad_unmap\"); }\n"
            "  r = ((size_t)n + 4095u) & ~(size_t)4095u;\n"
            "  for (j = 0; j < c99_nallocs; j++) {\n"
            "    if (c99_allocs[j].live && c99_allocs[j].is_mapped && c99_allocs[j].base == p && c99_allocs[j].size == r) {\n"
            "      c99_unreg_alloc(j); free(c99_allocs[j].raw); ok = 1; break;\n"
            "    }\n"
            "  }\n"
            "  if (!ok) { C99_STUCK(\"bad_unmap\"); }\n"
            "  return 0ULL;\n", fp);
        } else if (strcmp(es, "exit") == 0) {
          fputs(
            "  c99_replay_emit_sys_exit(_p0 & 0xFFu);\n"
            "  c99_replay_finish_exited(_p0 & 0xFFu);\n", fp);
          if (nr == 1u) fputs("  return 0ULL;\n", fp);
        } else {
          fputs("  C99_STUCK(\"unknown_builtin_extern\");\n", fp);
          if (nr == 1u) fputs("  return 0ULL;\n", fp);
        }
      } else if (is_c) {
        if (strcmp(es, "__lemmy_sys_fork") == 0 && np == 0u && nr == 1u) {
          fputs("#ifdef LEM_FS\n  return (uint64_t)lem_fs_fork();\n#else\n  return UINT64_MAX;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_wait4") == 0 && np == 2u && nr == 1u) {
          fputs("#ifdef LEM_FS\n  return (uint64_t)lem_fs_wait4(c99_s64(_p0), (int32_t)c99_s32(_p1));\n#else\n  return UINT64_MAX;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_unlink") == 0 && np == 2u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p1); const uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return 0xFFFFFFFFULL;\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)_p0;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)(uint32_t)lem_fs_unlink(_bp, (size_t)_n);\n"
            "#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_mkdir") == 0 && np == 3u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p1); const uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return 0xFFFFFFFFULL;\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)_p0;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)(uint32_t)lem_fs_mkdir(_bp, (size_t)_n, (int32_t)c99_s32(_p2));\n"
            "#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_kill") == 0 && np == 2u && nr == 1u) {
          fputs("#ifdef LEM_FS\n  return (uint64_t)(uint32_t)lem_fs_kill(c99_s64(_p0), (int32_t)c99_s32(_p1));\n#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_rename") == 0 && np == 4u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n0 = c99_s64(_p1), _n1 = c99_s64(_p3);\n"
            "  const uint8_t *_b0 = NULL, *_b1 = NULL;\n"
            "  if (_n0 < 0 || _n1 < 0) return 0xFFFFFFEAULL;\n"
            "  if (_n0 > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _b0 = (const uint8_t *)(uintptr_t)_p0;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n0);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _b0 = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  }\n"
            "  if (_n1 > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _b1 = (const uint8_t *)(uintptr_t)_p2;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p2, (size_t)_n1);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _b1 = _al->ptr + (size_t)(_p2 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)(uint32_t)lem_fs_rename(_b0, (size_t)_n0, _b1, (size_t)_n1);\n"
            "#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_rmdir") == 0 && np == 2u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p1); const uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return 0xFFFFFFEAULL;\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)_p0;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)(uint32_t)lem_fs_rmdir(_bp, (size_t)_n);\n"
            "#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_chmod") == 0 && np == 3u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p1); const uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return 0xFFFFFFEAULL;\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)_p0;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)(uint32_t)lem_fs_chmod(_bp, (size_t)_n, (int32_t)c99_s32(_p2));\n"
            "#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_stat_mode") == 0 && np == 3u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p1); const uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return (uint64_t)(int64_t)(-22);\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)_p0;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)lem_fs_stat_mode(_bp, (size_t)_n, (int32_t)c99_s32(_p2));\n"
            "#else\n  return UINT64_MAX;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_getcwd") == 0 && np == 2u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p1); uint8_t *_bp = NULL;\n"
            "  if (_n <= 0) return UINT64_MAX;\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "  if (C99_PW == 64ULL) _bp = (uint8_t *)(uintptr_t)_p0;\n"
            "  else\n"
            "#endif\n"
            "  { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n);\n"
            "    if (!_al || !_al->writable) { fprintf(stderr, \"STATUS: Stuck(oob_write)\\n\"); exit(126); }\n"
            "    _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  return (uint64_t)lem_fs_getcwd(_bp, (size_t)_n);\n"
            "#else\n  return UINT64_MAX;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_chdir") == 0 && np == 2u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p1); const uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return 0xFFFFFFEAULL;\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)_p0;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)(uint32_t)lem_fs_chdir(_bp, (size_t)_n);\n"
            "#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_pipe") == 0 && np == 1u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  uint8_t *_bp = NULL;\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "  if (C99_PW == 64ULL) _bp = (uint8_t *)(uintptr_t)_p0;\n"
            "  else\n"
            "#endif\n"
            "  { C99Alloc *_al = c99_find_alloc(_p0, 8u);\n"
            "    if (!_al || !_al->writable) { fprintf(stderr, \"STATUS: Stuck(oob_write)\\n\"); exit(126); }\n"
            "    _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  return (uint64_t)(uint32_t)lem_fs_pipe(_bp);\n"
            "#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_dup2") == 0 && np == 2u && nr == 1u) {
          fputs("#ifdef LEM_FS\n  return (uint64_t)(uint32_t)lem_fs_dup2((int32_t)c99_s32(_p0), (int32_t)c99_s32(_p1));\n#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_dup_above2") == 0 && np == 1u && nr == 1u) {
          fputs("#ifdef LEM_FS\n  return (uint64_t)(uint32_t)lem_fs_dup_above2((int32_t)c99_s32(_p0));\n#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_getpid") == 0 && np == 0u && nr == 1u) {
          fputs("#ifdef LEM_FS\n  return (uint64_t)lem_fs_getpid();\n#else\n  return UINT64_MAX;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_setsid") == 0 && np == 0u && nr == 1u) {
          fputs("#ifdef LEM_FS\n  return (uint64_t)lem_fs_setsid();\n#else\n  return UINT64_MAX;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_nanosleep_ms") == 0 && np == 1u && nr == 1u) {
          fputs("#ifdef LEM_FS\n  return (uint64_t)(uint32_t)lem_fs_nanosleep_ms(c99_s64(_p0));\n#else\n  return 0ULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_open_raw") == 0 && np == 4u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p1); const uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return 0xFFFFFFEAULL;\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)_p0;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)(uint32_t)lem_fs_open_raw(_bp, (size_t)_n, (int32_t)c99_s32(_p2), (int32_t)c99_s32(_p3));\n"
            "#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_fd_read") == 0 && np == 3u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p2); uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return UINT64_MAX;\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (uint8_t *)(uintptr_t)_p1;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p1, (size_t)_n);\n"
            "      if (!_al || !_al->writable) { fprintf(stderr, \"STATUS: Stuck(oob_write)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p1 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)lem_fs_fd_read((int32_t)c99_s32(_p0), _bp, (size_t)_n);\n"
            "#else\n  return UINT64_MAX;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_fd_write") == 0 && np == 3u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p2); const uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return UINT64_MAX;\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)_p1;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p1, (size_t)_n);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p1 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)lem_fs_fd_write((int32_t)c99_s32(_p0), _bp, (size_t)_n);\n"
            "#else\n  return UINT64_MAX;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_fd_close") == 0 && np == 1u && nr == 1u) {
          fputs("#ifdef LEM_FS\n  return (uint64_t)(uint32_t)lem_fs_fd_close((int32_t)c99_s32(_p0));\n#else\n  return 0ULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_sock_unix_bind_listen") == 0 && np == 3u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p1); const uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return 0xFFFFFFEAULL;\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)_p0;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)(uint32_t)lem_fs_sock_unix_bind_listen(_bp, (size_t)_n, (int32_t)c99_s32(_p2));\n"
            "#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_sock_unix_connect") == 0 && np == 2u && nr == 1u) {
          fputs(
            "#ifdef LEM_FS\n"
            "  int64_t _n = c99_s64(_p1); const uint8_t *_bp = NULL;\n"
            "  if (_n < 0) return 0xFFFFFFEAULL;\n"
            "  if (_n > 0) {\n"
            "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
            "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)_p0;\n"
            "    else\n"
            "#endif\n"
            "    { C99Alloc *_al = c99_find_alloc(_p0, (size_t)_n);\n"
            "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
            "      _bp = _al->ptr + (size_t)(_p0 - _al->base); }\n"
            "  }\n"
            "  return (uint64_t)(uint32_t)lem_fs_sock_unix_connect(_bp, (size_t)_n);\n"
            "#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_sock_unix_accept") == 0 && np == 1u && nr == 1u) {
          fputs("#ifdef LEM_FS\n  return (uint64_t)(uint32_t)lem_fs_sock_unix_accept((int32_t)c99_s32(_p0));\n#else\n  return 0xFFFFFFFFULL;\n#endif\n", fp);
        } else if (strcmp(es, "__lemmy_sys_execve") == 0 && nr == 1u) {
          fputs("  return UINT64_MAX;\n", fp);
        } else if (nr == 1u) {
          fputs("  return 0ULL;\n", fp);
        }
      } else if (strcmp(es, "write") == 0) {
        fputs(
          "  int64_t fd = c99_s32(_p0); uint64_t p = _p1; int64_t n = c99_s64(_p2);\n"
          "  const uint8_t *_bp = NULL; size_t wn;\n"
          "  if (n < 0) { fprintf(stderr, \"STATUS: Stuck(bad_write_len)\\n\"); exit(126); }\n"
          "  if (n > 0) {\n"
          "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
          "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)p;\n"
          "    else\n"
          "#endif\n"
          "    { C99Alloc *_al = c99_find_alloc(p, (size_t)n);\n"
          "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
          "      _bp = _al->ptr + (size_t)(p - _al->base); }\n"
          "  }\n"
          "#ifdef LEM_FS\n"
          "  (void)wn;\n"
          "  return (uint64_t)lem_fs_write(fd, _bp, (size_t)n);\n"
          "#elif defined(LEM_STDIO)\n"
          "  (void)wn;\n"
          "  return (uint64_t)lem_stdio_write(fd, _bp, (size_t)n);\n"
          "#else\n"
          "  wn = (n > 4096) ? 4096u : (size_t)n;\n"
          "  if (wn > 0u) fwrite((const void *)_bp, 1u, wn, (fd == 2) ? stderr : stdout);\n"
          "  fflush((fd == 2) ? stderr : stdout);\n"
          "  return (uint64_t)wn;\n"
          "#endif\n", fp);
      } else if (strcmp(es, "read") == 0) {
        fputs(
          "  uint64_t p = _p1; int64_t n = c99_s64(_p2); uint8_t *_bp = NULL;\n"
          "  if (n < 0) { fprintf(stderr, \"STATUS: Stuck(bad_read_len)\\n\"); exit(126); }\n"
          "  if (n > 0) {\n"
          "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
          "    if (C99_PW == 64ULL) _bp = (uint8_t *)(uintptr_t)p;\n"
          "    else\n"
          "#endif\n"
          "    { C99Alloc *_al = c99_find_alloc(p, (size_t)n);\n"
          "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_write)\\n\"); exit(126); }\n"
          "      if (!_al->writable) { fprintf(stderr, \"STATUS: Stuck(readonly_write)\\n\"); exit(126); }\n"
          "      _bp = _al->ptr + (size_t)(p - _al->base); }\n"
          "  }\n"
          "#ifdef LEM_FS\n"
          "  return (uint64_t)lem_fs_read(c99_s32(_p0), _bp, (size_t)n);\n"
          "#elif defined(LEM_STDIO)\n"
          "  return (uint64_t)lem_stdio_read(c99_s32(_p0), _bp, (size_t)n);\n"
          "#else\n"
          "  (void)_bp; return 0ULL;\n"
          "#endif\n", fp);
      } else if (strcmp(es, "open") == 0) {
        fputs(
          "  uint64_t p = _p0; int64_t n = c99_s64(_p1); uint64_t ufl = _p2; uint64_t umd = _p3;\n"
          "  const uint8_t *_bp = NULL;\n"
          "  if (n < 0) { fprintf(stderr, \"STATUS: Stuck(bad_open_len)\\n\"); exit(126); }\n"
          "  if (ufl > 2ULL) { fprintf(stderr, \"STATUS: Stuck(bad_open_flags)\\n\"); exit(126); }\n"
          "  if (umd != 0ULL) { fprintf(stderr, \"STATUS: Stuck(bad_open_mode)\\n\"); exit(126); }\n"
          "  if (n > 0) {\n"
          "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS)\n"
          "    if (C99_PW == 64ULL) _bp = (const uint8_t *)(uintptr_t)p;\n"
          "    else\n"
          "#endif\n"
          "    { C99Alloc *_al = c99_find_alloc(p, (size_t)n);\n"
          "      if (!_al) { fprintf(stderr, \"STATUS: Stuck(oob_read)\\n\"); exit(126); }\n"
          "      _bp = _al->ptr + (size_t)(p - _al->base); }\n"
          "  }\n"
          "#ifdef LEM_FS\n"
          "  return (uint64_t)(uint32_t)lem_fs_open(_bp, (size_t)n, (int32_t)ufl, (int32_t)umd);\n"
          "#elif defined(LEM_STDIO)\n"
          "  (void)_bp; return 0xffffffffULL;\n"
          "#else\n"
          "  (void)_bp; return 4096ULL;\n"
          "#endif\n", fp);
      } else if (strcmp(es, "close") == 0) {
        fputs("#ifdef LEM_FS\n  return (uint64_t)(uint32_t)lem_fs_close(c99_s32(_p0));\n#else\n  return 0ULL;\n#endif\n", fp);
      } else if (strcmp(es, "map") == 0) {
        fputs(
          "  int64_t n = c99_s64(_p0); size_t r; void *raw; uintptr_t mp; uint64_t vb;\n"
          "  if (n <= 0) { fprintf(stderr, \"STATUS: Stuck(bad_map_len)\\n\"); exit(126); }\n"
          "  if ((uint64_t)n > (uint64_t)SIZE_MAX - 8191u) return 0ULL;\n"
          "  r = ((size_t)n + 4095u) & ~(size_t)4095u;\n"
          "  if (C99_PW == 32ULL && (uint64_t)r >= 0x100000000ULL) return 0ULL;\n"
          "  raw = calloc(1u, r + 4096u);\n"
          "  if (!raw) return 0ULL;\n"
          "  mp = ((uintptr_t)raw + 4095u) & ~(uintptr_t)4095u;\n"
          "  vb = c99_next_addr((const void *)mp, r, 4096u);\n"
          "  if (!vb) { free(raw); return 0ULL; }\n"
          "  if (!c99_try_reg_alloc(vb, (uint8_t *)mp, r, raw, 1, 1)) { free(raw); return 0ULL; }\n"
          "  return vb;\n", fp);
      } else if (strcmp(es, "unmap") == 0) {
        fputs(
          "  uint64_t p = _p0; int64_t n = c99_s64(_p1);\n"
          "  size_t r = ((size_t)n + 4095u) & ~(size_t)4095u, j; int ok = 0;\n"
          "  if (n <= 0) { fprintf(stderr, \"STATUS: Stuck(bad_unmap)\\n\"); exit(126); }\n"
          "  for (j = 0; j < c99_nallocs; j++) {\n"
          "    if (c99_allocs[j].live && c99_allocs[j].is_mapped && c99_allocs[j].base == p && c99_allocs[j].size == r) {\n"
          "      c99_unreg_alloc(j); free(c99_allocs[j].raw); ok = 1; break;\n"
          "    }\n"
          "  }\n"
          "  if (!ok) { fprintf(stderr, \"STATUS: Stuck(bad_unmap)\\n\"); exit(126); }\n"
          "  return 0ULL;\n", fp);
      } else if (strcmp(es, "exit") == 0) {
        fputs("  exit((int)(_p0 & 0xFFu));\n", fp);
      } else if (strcmp(es, "clock_ns") == 0) {
        fputs("#ifdef LEM_FS\n  return (uint64_t)lem_fs_clock_ns();\n#else\n  return 0ULL;\n#endif\n", fp);
      } else if (nr == 1u) {
        fputs("  return 0ULL;\n", fp);
      }
      fputs("}\n", fp);

      /* Boxed adapter calling dfn_ directly */
      if (!pure_native) {
        fprintf(fp, "%svoid cfn_", sto); emit_c_ident(fp, nm);
        fputs("(const LemVal *_args, LemVal *_rets) {\n  (void)_args; (void)_rets;\n", fp);
        if (nr == 1u) {
          fprintf(fp, "  _rets[0u] = c99_bits(%uu, dfn_", c99_scalar_width(ers.v.seq->items[0], pw));
          emit_c_ident(fp, nm); fputs("(", fp);
          for (ri = 0; ri < np; ri++) {
            if (ri) fputs(", ", fp);
            fprintf(fp, "c99_scalar_value(_args[%luu])", (unsigned long)ri);
          }
          fputs("));\n}\n", fp);
        } else if (nr == 0u) {
          fputs("  dfn_", fp); emit_c_ident(fp, nm); fputs("(", fp);
          for (ri = 0; ri < np; ri++) {
            if (ri) fputs(", ", fp);
            fprintf(fp, "c99_scalar_value(_args[%luu])", (unsigned long)ri);
          }
          fputs(");\n}\n", fp);
        } else {
          fputs("  uint64_t ", fp);
          for (ri = 0; ri < nr; ri++) { if (ri) fputs(", ", fp); fprintf(fp, "_r%lu = 0", (unsigned long)ri); }
          fputs(";\n  dfn_", fp); emit_c_ident(fp, nm); fputs("(", fp);
          {
            size_t em = 0u;
            for (ri = 0; ri < np; ri++) { if (em++) fputs(", ", fp); fprintf(fp, "c99_scalar_value(_args[%luu])", (unsigned long)ri); }
            for (ri = 0; ri < nr; ri++) { if (em++) fputs(", ", fp); fprintf(fp, "&_r%lu", (unsigned long)ri); }
          }
          fputs(");\n", fp);
          for (ri = 0; ri < nr; ri++)
            fprintf(fp, "  _rets[%luu] = c99_bits(%uu, _r%lu);\n", (unsigned long)ri,
                    c99_scalar_width(ers.v.seq->items[ri], pw), (unsigned long)ri);
          fputs("}\n", fp);
        }
      }
    } else if (!pure_native) {
#ifndef LEM_FAST_DRIVER
      fprintf(fp, "%svoid cfn_", sto);
      emit_c_ident(fp, nm);
      fprintf(fp, "(const LemVal *_args, LemVal *_rets) {\n  (void)_args; (void)_rets;\n");
      for (ri = 0; ri < nr; ri++) {
        fprintf(fp, "  _rets[%luu] = c99_zero_val_of_type(lem_mk_u64(C99_PW), ", (unsigned long)ri);
        emit_type_c(fp, ers.v.seq->items[ri]);
        fprintf(fp, ");\n");
      }
      fprintf(fp, "}\n");
#endif
    }
    if (!pure_native) {
      fprintf(fp, "%sconst C99FnPtr sym_", sto);
      emit_c_ident(fp, nm);
      fprintf(fp, " = cfn_");
      emit_c_ident(fp, nm);
      fprintf(fp, ";\n");
    }
    fprintf(fp, "%suint64_t addr_sym_", sto);
    emit_c_ident(fp, nm);
    fprintf(fp, ";\n\n");
  }
}

#ifndef LEM_FAST_DRIVER
static void emit_boxed_function(FILE *fp, LemVal f, const char *sto, uint64_t pw, LemVal pw_v) {
  const char *nm = lem_sym_str(lem_rec_get(f, lem_intern_sym("name")).v.sym);
  LemVal ps = lem_rec_get(f, lem_intern_sym("params"));
  LemVal blks = lem_rec_get(f, lem_intern_sym("blocks"));
  size_t j, k;
  fprintf(fp, "%svoid cfn_", sto);
  emit_c_ident(fp, nm);
  fprintf(fp, "(const LemVal *_args, LemVal *_rets) {\n");
  fprintf(fp, "  void **_allocas = NULL; size_t _nallocas = 0, _alloca_cap = 0; (void)_alloca_cap;\n");
  fprintf(fp, "  int _blk = 0;\n  LemArenaMark _fmark;\n  (void)_args; (void)_rets;\n");

  /* Declare all SSA registers in this function */
  for (j = 0; j < ps.v.seq->len; j++) {
    const char *pn = lem_sym_str(lem_rec_get(ps.v.seq->items[j], lem_intern_sym("name")).v.sym);
    fprintf(fp, "  LemVal r_");
    emit_c_ident(fp, pn);
    fprintf(fp, " = _args[%luu]; (void)r_", (unsigned long)j);
    emit_c_ident(fp, pn);
    fprintf(fp, ";\n");
  }
  for (j = 0; j < blks.v.seq->len; j++) {
    LemVal b = blks.v.seq->items[j];
    LemVal bps = lem_rec_get(b, lem_intern_sym("params"));
    LemVal ins = lem_rec_get(b, lem_intern_sym("instrs"));
    for (k = 0; k < bps.v.seq->len; k++) {
      const char *pn = lem_sym_str(lem_rec_get(bps.v.seq->items[k], lem_intern_sym("name")).v.sym);
      fprintf(fp, "  LemVal r_"); emit_c_ident(fp, pn);
      fprintf(fp, " = lem_mk_unit(); (void)r_"); emit_c_ident(fp, pn); fprintf(fp, ";\n");
    }
    for (k = 0; k < ins.v.seq->len; k++) {
      LemVal dn = lem_fn_instr_def_names(ins.v.seq->items[k]);
      size_t di;
      for (di = 0; di < dn.v.seq->len; di++) {
        const char *rn = lem_sym_str(dn.v.seq->items[di].v.sym);
        fprintf(fp, "  LemVal r_"); emit_c_ident(fp, rn);
        fprintf(fp, " = lem_mk_unit(); (void)r_"); emit_c_ident(fp, rn); fprintf(fp, ";\n");
      }
    }
  }
  fprintf(fp, "#ifndef LEM_PTHREADS\n  LemVal *_roots[] = { ");
  for (j = 0; j < ps.v.seq->len; j++) {
    fprintf(fp, "&r_");
    emit_c_ident(fp, lem_sym_str(lem_rec_get(ps.v.seq->items[j], lem_intern_sym("name")).v.sym));
    fprintf(fp, ", ");
  }
  for (j = 0; j < blks.v.seq->len; j++) {
    LemVal b = blks.v.seq->items[j];
    LemVal bps = lem_rec_get(b, lem_intern_sym("params"));
    LemVal ins = lem_rec_get(b, lem_intern_sym("instrs"));
    for (k = 0; k < bps.v.seq->len; k++) {
      fprintf(fp, "&r_");
      emit_c_ident(fp, lem_sym_str(lem_rec_get(bps.v.seq->items[k], lem_intern_sym("name")).v.sym));
      fprintf(fp, ", ");
    }
    for (k = 0; k < ins.v.seq->len; k++) {
      LemVal names = lem_fn_instr_def_names(ins.v.seq->items[k]);
      size_t ni;
      for (ni = 0; ni < names.v.seq->len; ni++) {
        fprintf(fp, "&r_");
        emit_c_ident(fp, lem_sym_str(names.v.seq->items[ni].v.sym));
        fprintf(fp, ", ");
      }
    }
  }
  fprintf(fp, "NULL };\n#endif\n");
    fprintf(fp, "  _fmark = lem_arena_mark();\n  (void)_fmark;\n");
    fprintf(fp,
      "  #ifdef LEM_PTHREADS\n"
      "  { size_t _my_tid = c99_cur_tid;\n"
      "  #endif\n"
      "  for (;;) {\n"
      "    #ifndef LEM_PTHREADS\n"
      "    lem_core_collect(_fmark, sizeof(_roots) / sizeof(*_roots) - 1u, _roots);\n"
      "    #endif\n"
      "    #ifdef LEM_PTHREADS\n"
      "    C99_UNLOCK(); C99_LOCK(_my_tid);\n"
      "    #endif\n"
      "    switch (_blk) {\n");

    for (j = 0; j < blks.v.seq->len; j++) {
      LemVal b = blks.v.seq->items[j];
      LemVal ins = lem_rec_get(b, lem_intern_sym("instrs"));
      LemVal term = lem_rec_get(b, lem_intern_sym("term"));
      fprintf(fp, "      case %lu: {\n", (unsigned long)j);

      for (k = 0; k < ins.v.seq->len; k++) {
        LemVal in = ins.v.seq->items[k];
        const char *ivn = lem_sym_str(in.v.en->var_sym);
        LemVal *ia = in.v.en->args;

        if (strcmp(ivn, "Instr.IntBin") == 0 && c99_scalar_width(ia[2], pw) && c99_scalar_bin_op(ia[1]) >= 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_scalar_bin(%du, %uu, ", c99_scalar_bin_op(ia[1]), c99_scalar_width(ia[2], pw));
          emit_operand_c(fp, ia[3]); fprintf(fp, ", "); emit_operand_c(fp, ia[4]); fprintf(fp, ");\n");
        } else if (strcmp(ivn, "Instr.ICmp") == 0 && c99_scalar_width(ia[2], pw) && c99_scalar_cmp_op(ia[1]) >= 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_scalar_cmp(%du, %uu, ", c99_scalar_cmp_op(ia[1]), c99_scalar_width(ia[2], pw));
          emit_operand_c(fp, ia[3]); fprintf(fp, ", "); emit_operand_c(fp, ia[4]); fprintf(fp, ");\n");
        } else if (strcmp(ivn, "Instr.IntBin") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_int_bin(lem_mk_u64(C99_PW), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
                  lem_sym_str(ia[1].v.en->var_sym));
          emit_type_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[4]); fprintf(fp, "), \"int_arith_requires\");\n");
        } else if (strcmp(ivn, "Instr.IntUn") == 0 &&
                   strcmp(lem_sym_str(ia[1].v.en->var_sym), "IntUnOp.Bswap") == 0 &&
                   (c99_scalar_width(ia[2], pw) == 16u || c99_scalar_width(ia[2], pw) == 32u || c99_scalar_width(ia[2], pw) == 64u)) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_scalar_bswap(%uu, ", c99_scalar_width(ia[2], pw));
          emit_operand_c(fp, ia[3]); fprintf(fp, ");\n");
        } else if (strcmp(ivn, "Instr.IntUn") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_int_un(lem_mk_u64(C99_PW), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
                  lem_sym_str(ia[1].v.en->var_sym));
          emit_type_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]); fprintf(fp, "), \"int_un\");\n");
        } else if (strcmp(ivn, "Instr.IntOvf") == 0) {
          fprintf(fp, "        { LemVal _ov = c99_unwrap(lem_fn_eval_int_ovf(lem_mk_u64(C99_PW), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
                  lem_sym_str(ia[2].v.en->var_sym));
          emit_type_c(fp, ia[3]); fprintf(fp, ", "); emit_operand_c(fp, ia[4]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[5]); fprintf(fp, "), \"int_ovf\");\n");
          fprintf(fp, "          r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym)); fprintf(fp, " = lem_tuple_proj(_ov, 1u);\n");
          fprintf(fp, "          r_"); emit_c_ident(fp, lem_sym_str(ia[1].v.sym)); fprintf(fp, " = lem_tuple_proj(_ov, 2u); }\n");
        } else if (strcmp(ivn, "Instr.ICmp") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_icmp(lem_mk_u64(C99_PW), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
                  lem_sym_str(ia[1].v.en->var_sym));
          emit_type_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[4]); fprintf(fp, "), \"icmp\");\n");
        } else if (strcmp(ivn, "Instr.Conv") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_conv(lem_mk_u64(C99_PW), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
                  lem_sym_str(ia[1].v.en->var_sym));
          emit_type_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]);
          fprintf(fp, ", "); emit_type_c(fp, ia[4]); fprintf(fp, "), \"conv\");\n");
        } else if (strcmp(ivn, "Instr.Bitpack") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_bitpack(lem_mk_u64(%luULL), ",
                  (unsigned long)lem_big_to_u64(ia[1].v.big));
          emit_operand_c(fp, ia[2]); fprintf(fp, "), \"bitpack\");\n");
        } else if (strcmp(ivn, "Instr.Bitunpack") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_bitunpack(lem_mk_u64(%luULL), ",
                  (unsigned long)lem_big_to_u64(ia[1].v.big));
          emit_operand_c(fp, ia[2]); fprintf(fp, "), \"bitunpack\");\n");
        } else if (strcmp(ivn, "Instr.Select") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_select(");
          emit_operand_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[4]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[5]); fprintf(fp, "), \"select\");\n");
        } else if (strcmp(ivn, "Instr.Const") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = "); emit_val_c(fp, ia[2]); fprintf(fp, ";\n");
        } else if (strcmp(ivn, "Instr.Addr") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_bits(C99_PW, addr_sym_");
          emit_c_ident(fp, lem_sym_str(ia[1].v.sym)); fprintf(fp, ");\n");
        } else if (strcmp(ivn, "Instr.PtrAdd") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_bits(C99_PW, (c99_scalar_value("); emit_operand_c(fp, ia[1]);
          fprintf(fp, ") + c99_scalar_value("); emit_operand_c(fp, ia[2]);
          fprintf(fp, ") * %luULL) & c99_scalar_mask(C99_PW));\n", (unsigned long)lem_big_to_u64(ia[3].v.big));
        } else if (strcmp(ivn, "Instr.FieldPtr") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_fieldptr(lem_mk_u64(C99_PW), ");
          emit_type_c(fp, ia[1]); fprintf(fp, ", "); emit_operand_c(fp, ia[2]);
          fprintf(fp, ", lem_mk_u64(%luULL)), \"fieldptr\");\n", (unsigned long)lem_big_to_u64(ia[3].v.big));
        } else if (strcmp(ivn, "Instr.ElemPtr") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_elemptr(lem_mk_u64(C99_PW), ");
          emit_type_c(fp, ia[1]); fprintf(fp, ", "); emit_operand_c(fp, ia[2]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[3]); fprintf(fp, "), \"elemptr\");\n");
        } else if (strcmp(ivn, "Instr.ExtractValue") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_extractvalue(");
          emit_operand_c(fp, ia[2]); fprintf(fp, ", lem_mk_u64(%luULL)), \"extractvalue\");\n",
                  (unsigned long)lem_big_to_u64(ia[3].v.big));
        } else if (strcmp(ivn, "Instr.InsertValue") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_insertvalue(");
          emit_operand_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]);
          fprintf(fp, ", lem_mk_u64(%luULL)), \"insertvalue\");\n", (unsigned long)lem_big_to_u64(ia[4].v.big));
        } else if (strcmp(ivn, "Instr.Splat") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = lem_fn_eval_splat(lem_mk_u64(%luULL), ", (unsigned long)lem_big_to_u64(ia[1].v.big));
          emit_operand_c(fp, ia[3]); fprintf(fp, ");\n");
        } else if (strcmp(ivn, "Instr.ExtractElement") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_extractelement(");
          emit_operand_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]); fprintf(fp, "), \"vec_lane_oob\");\n");
        } else if (strcmp(ivn, "Instr.InsertElement") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_insertelement(");
          emit_operand_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[4]); fprintf(fp, "), \"vec_lane_oob\");\n");
        } else if (strcmp(ivn, "Instr.Shuffle") == 0) {
          LemVal ms = ia[4]; size_t mi;
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_shuffle(");
          emit_operand_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]);
          fprintf(fp, ", lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)ms.v.seq->len);
          for (mi = 0; mi < ms.v.seq->len; mi++) {
            if (mi) fprintf(fp, ", ");
            fprintf(fp, "lem_mk_u64(%luULL)", (unsigned long)lem_big_to_u64(ms.v.seq->items[mi].v.big));
          }
          fprintf(fp, " })), \"shuffle\");\n");
        } else if (strcmp(ivn, "Instr.Reduce") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_reduce(lem_mk_u64(C99_PW), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
                  lem_sym_str(ia[1].v.en->var_sym));
          emit_type_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]); fprintf(fp, "), \"reduce\");\n");
        } else if (strcmp(ivn, "Instr.Alloca") == 0) {
          uint64_t sz = lem_big_to_u64(lem_fn_type_size(pw_v, ia[1]).v.big);
          uint64_t al = lem_big_to_u64(lem_fn_type_align(pw_v, ia[1]).v.big);
          uint64_t ao = lem_big_to_u64(ia[2].v.big);
          if (ao > al) al = ao;
          fprintf(fp, "        { void *_raw = calloc(1u, %luu); uintptr_t _ap = ((uintptr_t)_raw + %luu) & ~(uintptr_t)%luu;\n",
                  (unsigned long)(sz + al), (unsigned long)(al - 1u), (unsigned long)(al - 1u));
          fprintf(fp, "          uint64_t _vb = c99_next_addr((const void *)_ap, %luu, %luu);\n", (unsigned long)sz, (unsigned long)al);
          fprintf(fp, "          c99_reg_alloc(_vb, (uint8_t *)_ap, %luu, _raw, 1, 0);\n", (unsigned long)sz);
          fprintf(fp, "          c99_push_alloca(&_allocas, &_nallocas, &_alloca_cap, _raw);\n          r_");
          emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_bits(C99_PW, _vb); }\n");
        } else if (strcmp(ivn, "Instr.Load") == 0) {
          LemVal lty = ia[1];
          uint64_t nat_a = lem_big_to_u64(lem_fn_type_align(pw_v, lty).v.big);
          uint64_t eff_a = (lem_big_to_u64(ia[3].v.big) != 0ULL) ? lem_big_to_u64(ia[3].v.big) : nat_a;
          if (c99_scalar_width(lty, pw)) {
            fprintf(fp, "        c99_scalar_load(c99_scalar_value("); emit_operand_c(fp, ia[2]);
            fprintf(fp, "), %uu, %luULL, &r_", c99_scalar_width(lty, pw), (unsigned long)eff_a);
            emit_c_ident(fp, lem_sym_str(ia[0].v.sym)); fprintf(fp, ");\n");
          } else {
          fprintf(fp, "        c99_load_mem(lem_big_to_u64((");
          emit_operand_c(fp, ia[2]);
          fprintf(fp, ").v.en->args[1].v.big), ");
          emit_type_c(fp, lty);
          fprintf(fp, ", %luULL, \"misaligned_or_oob_load\", &r_", (unsigned long)eff_a);
          emit_c_ident(fp, lem_sym_str(ia[0].v.sym)); fprintf(fp, ");\n");
          }
        } else if (strcmp(ivn, "Instr.AtomicLoad") == 0) {
          LemVal lty = ia[2];
          uint64_t asz = lem_big_to_u64(lem_fn_type_size(pw_v, lty).v.big);
          fprintf(fp, "        c99_atomic_load_mem(lem_big_to_u64((");
          emit_operand_c(fp, ia[3]);
          fprintf(fp, ").v.en->args[1].v.big), ");
          emit_type_c(fp, lty);
          fprintf(fp, ", %luULL, &r_", (unsigned long)asz);
          emit_c_ident(fp, lem_sym_str(ia[0].v.sym)); fprintf(fp, ");\n");
        } else if (strcmp(ivn, "Instr.Store") == 0) {
          LemVal sty = ia[0];
          uint64_t nat_a = lem_big_to_u64(lem_fn_type_align(pw_v, sty).v.big);
          uint64_t eff_a = (lem_big_to_u64(ia[3].v.big) != 0ULL) ? lem_big_to_u64(ia[3].v.big) : nat_a;
          if (c99_scalar_width(sty, pw)) {
            fprintf(fp, "        c99_scalar_store(c99_scalar_value("); emit_operand_c(fp, ia[2]);
            fprintf(fp, "), %uu, %luULL, ", c99_scalar_width(sty, pw), (unsigned long)eff_a);
            emit_operand_c(fp, ia[1]); fprintf(fp, ");\n");
          } else {
          fprintf(fp, "        c99_store_mem(lem_big_to_u64((");
          emit_operand_c(fp, ia[2]);
          fprintf(fp, ").v.en->args[1].v.big), ");
          emit_type_c(fp, sty);
          fprintf(fp, ", %luULL, \"misaligned_or_oob_store\", ", (unsigned long)eff_a);
          emit_operand_c(fp, ia[1]); fprintf(fp, ");\n");
          }
        } else if (strcmp(ivn, "Instr.AtomicStore") == 0) {
          LemVal sty = ia[1];
          uint64_t asz = lem_big_to_u64(lem_fn_type_size(pw_v, sty).v.big);
          fprintf(fp, "        c99_atomic_store_mem(lem_big_to_u64((");
          emit_operand_c(fp, ia[3]);
          fprintf(fp, ").v.en->args[1].v.big), ");
          emit_type_c(fp, sty);
          fprintf(fp, ", %luULL, ", (unsigned long)asz);
          emit_operand_c(fp, ia[2]); fprintf(fp, ");\n");
        } else if (strcmp(ivn, "Instr.AtomicRmw") == 0) {
          uint64_t asz = lem_big_to_u64(lem_fn_type_size(pw_v, ia[3]).v.big);
          fprintf(fp, "        { uint64_t _a = lem_big_to_u64(("); emit_operand_c(fp, ia[4]);
          fprintf(fp, ").v.en->args[1].v.big); LemVal _ty = "); emit_type_c(fp, ia[3]);
          if (c99_emit_test_mode == 2) {
            fprintf(fp, "; LemVal _old;\n");
            if (asz == 0u) {
              fprintf(fp, "          C99_STUCK(\"misaligned_atomic\");\n");
            } else {
              fprintf(fp, "          { C99Alloc *_ral;\n");
              if (asz > 1u) {
                fprintf(fp, "            if ((_a %% %luULL) != 0ULL) { C99_STUCK(\"misaligned_atomic\"); }\n", (unsigned long)asz);
              }
              fprintf(fp, "            _ral = c99_find_alloc(_a, %luu);\n", (unsigned long)asz);
              fprintf(fp, "            if (!_ral) { C99_STUCK(\"oob_atomic\"); }\n");
              fprintf(fp, "            if (!_ral->writable) { C99_STUCK(\"readonly_atomic\"); } }\n");
            }
            fprintf(fp, "          c99_atomic_load_mem(_a, _ty, %luULL, &_old);\n", (unsigned long)asz);
          } else {
            fprintf(fp, "; LemVal _old; c99_atomic_load_mem(_a, _ty, %luULL, &_old);\n", (unsigned long)asz);
          }
          fprintf(fp, "          LemVal _nv = c99_unwrap(lem_fn_eval_rmw_val(lem_mk_u64(C99_PW), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), _ty, _old, ",
                  lem_sym_str(ia[2].v.en->var_sym));
          emit_operand_c(fp, ia[5]); fprintf(fp, "), \"rmw\");\n          c99_atomic_store_mem(_a, _ty, %luULL, _nv);\n          r_", (unsigned long)asz);
          emit_c_ident(fp, lem_sym_str(ia[0].v.sym)); fprintf(fp, " = _old; }\n");
        } else if (strcmp(ivn, "Instr.AtomicCmpxchg") == 0) {
          uint64_t asz = lem_big_to_u64(lem_fn_type_size(pw_v, ia[4]).v.big);
          fprintf(fp, "        { uint64_t _a = lem_big_to_u64(("); emit_operand_c(fp, ia[5]);
          fprintf(fp, ").v.en->args[1].v.big); LemVal _ty = "); emit_type_c(fp, ia[4]);
          fprintf(fp, "; LemVal _old; C99Alloc *_cal = c99_find_alloc(_a, %luu);\n", (unsigned long)asz);
          fprintf(fp, "          if (!_cal) { C99_STUCK(\"oob_atomic\"); }\n");
          fprintf(fp, "          if (!_cal->writable) { C99_STUCK(\"readonly_atomic\"); }\n");
          fprintf(fp, "          c99_atomic_load_mem(_a, _ty, %luULL, &_old);\n", (unsigned long)asz);
          fprintf(fp, "          { int _eq = lem_val_eq(lem_fn_encode_zero(lem_mk_u64(C99_PW), _ty, _old), lem_fn_encode_zero(lem_mk_u64(C99_PW), _ty, ");
          emit_operand_c(fp, ia[6]); fprintf(fp, "));\n            if (_eq) c99_atomic_store_mem(_a, _ty, %luULL, ", (unsigned long)asz);
          emit_operand_c(fp, ia[7]); fprintf(fp, ");\n            r_");
          emit_c_ident(fp, lem_sym_str(ia[0].v.sym)); fprintf(fp, " = _old;\n            r_");
          emit_c_ident(fp, lem_sym_str(ia[1].v.sym)); fprintf(fp, " = c99_bits(1u, _eq ? 1ULL : 0ULL); } }\n");
        } else if (strcmp(ivn, "Instr.LoadIo") == 0) {
          if (c99_emit_test_mode == 2) {
            fprintf(fp, "        { LemVal _ty = "); emit_type_c(fp, ia[1]);
            fprintf(fp, "; LemVal _resp = c99_replay_take_resp(c99_replay_req_mmio(_ty));\n");
            fprintf(fp, "          uint64_t _up = c99_scalar_value("); emit_operand_c(fp, ia[2]);
            fprintf(fp, "); uint64_t _al = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(C99_PW), _ty).v.big);\n");
            fprintf(fp, "          size_t _sz = (size_t)lem_big_to_u64(lem_fn_type_size(lem_mk_u64(C99_PW), _ty).v.big);\n");
            fprintf(fp, "          LemVal _v;\n");
            fprintf(fp, "          if (_up == 0ULL || (_al > 1ULL && (_up %% _al) != 0ULL) || !c99_check_mmio(_up, _sz)) { C99_STUCK(\"bad_mmio_load\"); }\n");
            fprintf(fp, "          _v = lem_fn_coerce_or_zero_val(lem_mk_u64(C99_PW), _ty, lem_rec_get(_resp, lem_intern_sym(\"io_val\")));\n");
            fprintf(fp, "          c99_replay_emit_io_load(_up, _ty, _v);\n");
            fprintf(fp, "          r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym)); fprintf(fp, " = _v; }\n");
          } else {
            fprintf(fp, "        C99_STUCK(\"bad_mmio_load\");\n");
          }
        } else if (strcmp(ivn, "Instr.StoreIo") == 0) {
          if (c99_emit_test_mode == 2) {
            fprintf(fp, "        { LemVal _ty = "); emit_type_c(fp, ia[0]);
            fprintf(fp, "; LemVal _vv = "); emit_operand_c(fp, ia[1]);
            fprintf(fp, "; uint64_t _up = c99_scalar_value("); emit_operand_c(fp, ia[2]);
            fprintf(fp, "); uint64_t _al = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(C99_PW), _ty).v.big);\n");
            fprintf(fp, "          size_t _sz = (size_t)lem_big_to_u64(lem_fn_type_size(lem_mk_u64(C99_PW), _ty).v.big);\n");
            fprintf(fp, "          if (_up == 0ULL || (_al > 1ULL && (_up %% _al) != 0ULL) || !c99_check_mmio(_up, _sz)) { C99_STUCK(\"bad_mmio_store\"); }\n");
            fprintf(fp, "          c99_replay_emit_io_store(_up, _ty, _vv); }\n");
          } else {
            fprintf(fp, "        C99_STUCK(\"bad_mmio_store\");\n");
          }
        } else if (strcmp(ivn, "Instr.AtomicFence") == 0 || strcmp(ivn, "Instr.Prefetch") == 0) {
          fprintf(fp, "        /* no-op */\n");
        } else if (strcmp(ivn, "Instr.Memcpy") == 0) {
          fprintf(fp, "        { uint64_t _dst = lem_big_to_u64(("); emit_operand_c(fp, ia[0]);
          fprintf(fp, ").v.en->args[1].v.big); uint64_t _src = lem_big_to_u64(("); emit_operand_c(fp, ia[1]);
          fprintf(fp, ").v.en->args[1].v.big); size_t _n = (size_t)lem_big_to_u64(("); emit_operand_c(fp, ia[2]);
          fprintf(fp, ").v.en->args[1].v.big);\n          if (_n > 0u) {\n"
                      "            C99Alloc *_sal, *_dal;\n"
                      "            if ((_dst + _n < _dst) || (_src + _n < _src) || !(_dst + _n <= _src || _src + _n <= _dst)) {\n"
                      "              C99_STUCK(\"memcpy_overlap_or_oob\");\n"
                      "            }\n"
                      "            _sal = c99_find_alloc(_src, _n);\n"
                      "            if (!_sal) { C99_STUCK(\"oob_read\"); }\n"
                      "            _dal = c99_find_alloc(_dst, _n);\n"
                      "            if (!_dal) { C99_STUCK(\"oob_write\"); }\n"
                      "            if (!_dal->writable) { C99_STUCK(\"readonly_write\"); }\n");
          if (c99_emit_test_mode == 2) {
            fprintf(fp, "            c99_replay_atomic_plain_write(_dst, _n);\n");
          }
          fprintf(fp, "            memcpy(_dal->ptr + (size_t)(_dst - _dal->base), _sal->ptr + (size_t)(_src - _sal->base), _n);\n          } }\n");
        } else if (strcmp(ivn, "Instr.Memset") == 0) {
          fprintf(fp, "        { uint64_t _dst = lem_big_to_u64(("); emit_operand_c(fp, ia[0]);
          fprintf(fp, ").v.en->args[1].v.big); uint64_t _bv = lem_big_to_u64(("); emit_operand_c(fp, ia[1]);
          fprintf(fp, ").v.en->args[1].v.big); size_t _n = (size_t)lem_big_to_u64(("); emit_operand_c(fp, ia[2]);
          fprintf(fp, ").v.en->args[1].v.big);\n          if (_n > 0u) {\n"
                      "            C99Alloc *_dal;\n"
                      "            if (_dst + _n < _dst) { C99_STUCK(\"oob_write\"); }\n"
                      "            _dal = c99_find_alloc(_dst, _n);\n"
                      "            if (!_dal) { C99_STUCK(\"oob_write\"); }\n"
                      "            if (!_dal->writable) { C99_STUCK(\"readonly_write\"); }\n");
          if (c99_emit_test_mode == 2) {
            fprintf(fp, "            c99_replay_atomic_plain_write(_dst, _n);\n");
          }
          fprintf(fp, "            memset(_dal->ptr + (size_t)(_dst - _dal->base), (int)(_bv & 0xFFu), _n);\n          } }\n");
        } else if (strcmp(ivn, "Instr.LoadMask") == 0) {
          LemVal ety = ia[1].v.en->args[1];
          uint64_t klanes = lem_big_to_u64(ia[1].v.en->args[0].v.big);
          uint64_t esz = lem_big_to_u64(lem_fn_type_size(pw_v, ety).v.big);
          uint64_t eff_a = lem_big_to_u64(ia[5].v.big);
          if (eff_a == 0ULL) eff_a = lem_big_to_u64(lem_fn_type_align(pw_v, ia[1]).v.big);
          fprintf(fp, "        { uint64_t _up = lem_big_to_u64(("); emit_operand_c(fp, ia[2]);
          fprintf(fp, ").v.en->args[1].v.big); LemVal _m = "); emit_operand_c(fp, ia[3]);
          fprintf(fp, "; LemVal _ps = "); emit_operand_c(fp, ia[4]);
          fprintf(fp, "; LemVal _ety = "); emit_type_c(fp, ety);
          fprintf(fp, "; LemVal _out[%luu]; size_t _j; int _act = 0;\n", (unsigned long)klanes);
          fprintf(fp, "          for (_j = 0; _j < %luu; _j++) if (lem_big_to_u64(_m.v.en->args[0].v.seq->items[_j].v.en->args[1].v.big) & 1ULL) _act = 1;\n", (unsigned long)klanes);
          fprintf(fp, "          if (_act && (_up %% %luULL) != 0ULL) { C99_STUCK(\"misaligned_load_mask\"); }\n", (unsigned long)eff_a);
          fprintf(fp, "          for (_j = 0; _j < %luu; _j++) {\n", (unsigned long)klanes);
          fprintf(fp, "            if (lem_big_to_u64(_m.v.en->args[0].v.seq->items[_j].v.en->args[1].v.big) & 1ULL) c99_load_mem(_up + _j * %luULL, _ety, 1ULL, \"oob_read\", &_out[_j]);\n", (unsigned long)esz);
          fprintf(fp, "            else _out[_j] = _ps.v.en->args[0].v.seq->items[_j];\n          }\n          r_");
          emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_agg(%luu, _out); }\n", (unsigned long)klanes);
        } else if (strcmp(ivn, "Instr.StoreMask") == 0) {
          LemVal ety = ia[0].v.en->args[1];
          uint64_t klanes = lem_big_to_u64(ia[0].v.en->args[0].v.big);
          uint64_t esz = lem_big_to_u64(lem_fn_type_size(pw_v, ety).v.big);
          uint64_t eff_a = lem_big_to_u64(ia[4].v.big);
          if (eff_a == 0ULL) eff_a = lem_big_to_u64(lem_fn_type_align(pw_v, ia[0]).v.big);
          fprintf(fp, "        { LemVal _vs = "); emit_operand_c(fp, ia[1]);
          fprintf(fp, "; uint64_t _up = lem_big_to_u64(("); emit_operand_c(fp, ia[2]);
          fprintf(fp, ").v.en->args[1].v.big); LemVal _m = "); emit_operand_c(fp, ia[3]);
          fprintf(fp, "; LemVal _ety = "); emit_type_c(fp, ety);
          fprintf(fp, "; size_t _j; int _act = 0;\n");
          fprintf(fp, "          for (_j = 0; _j < %luu; _j++) if (lem_big_to_u64(_m.v.en->args[0].v.seq->items[_j].v.en->args[1].v.big) & 1ULL) _act = 1;\n", (unsigned long)klanes);
          fprintf(fp, "          if (_act && (_up %% %luULL) != 0ULL) { C99_STUCK(\"misaligned_store_mask\"); }\n", (unsigned long)eff_a);
          fprintf(fp, "          for (_j = 0; _j < %luu; _j++) {\n", (unsigned long)klanes);
          fprintf(fp, "            if (lem_big_to_u64(_m.v.en->args[0].v.seq->items[_j].v.en->args[1].v.big) & 1ULL) c99_store_mem(_up + _j * %luULL, _ety, 1ULL, \"oob_write\", _vs.v.en->args[0].v.seq->items[_j]);\n          } }\n", (unsigned long)esz);
        } else if (strcmp(ivn, "Instr.Gather") == 0) {
          LemVal ety = ia[1].v.en->args[1];
          uint64_t klanes = lem_big_to_u64(ia[1].v.en->args[0].v.big);
          uint64_t eff_a = lem_big_to_u64(ia[5].v.big);
          if (eff_a == 0ULL) eff_a = lem_big_to_u64(lem_fn_type_align(pw_v, ety).v.big);
          fprintf(fp, "        { LemVal _ptrs = "); emit_operand_c(fp, ia[2]);
          fprintf(fp, "; LemVal _m = "); emit_operand_c(fp, ia[3]);
          fprintf(fp, "; LemVal _ps = "); emit_operand_c(fp, ia[4]);
          fprintf(fp, "; LemVal _ety = "); emit_type_c(fp, ety);
          fprintf(fp, "; LemVal _out[%luu]; size_t _j;\n", (unsigned long)klanes);
          fprintf(fp, "          for (_j = 0; _j < %luu; _j++) {\n", (unsigned long)klanes);
          fprintf(fp, "            if (lem_big_to_u64(_m.v.en->args[0].v.seq->items[_j].v.en->args[1].v.big) & 1ULL) c99_load_mem(lem_big_to_u64(_ptrs.v.en->args[0].v.seq->items[_j].v.en->args[1].v.big), _ety, %luULL, \"misaligned_or_oob_gather\", &_out[_j]);\n", (unsigned long)eff_a);
          fprintf(fp, "            else _out[_j] = _ps.v.en->args[0].v.seq->items[_j];\n          }\n          r_");
          emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_agg(%luu, _out); }\n", (unsigned long)klanes);
        } else if (strcmp(ivn, "Instr.Scatter") == 0) {
          LemVal ety = ia[0].v.en->args[1];
          uint64_t klanes = lem_big_to_u64(ia[0].v.en->args[0].v.big);
          uint64_t esz = lem_big_to_u64(lem_fn_type_size(pw_v, ety).v.big);
          uint64_t eff_a = lem_big_to_u64(ia[4].v.big);
          if (eff_a == 0ULL) eff_a = lem_big_to_u64(lem_fn_type_align(pw_v, ety).v.big);
          fprintf(fp, "        { LemVal _vs = "); emit_operand_c(fp, ia[1]);
          fprintf(fp, "; LemVal _ptrs = "); emit_operand_c(fp, ia[2]);
          fprintf(fp, "; LemVal _m = "); emit_operand_c(fp, ia[3]);
          fprintf(fp, "; LemVal _ety = "); emit_type_c(fp, ety);
          fprintf(fp, "; size_t _j, _j2;\n");
          fprintf(fp, "          for (_j = 0; _j < %luu; _j++) if (lem_big_to_u64(_m.v.en->args[0].v.seq->items[_j].v.en->args[1].v.big) & 1ULL) {\n", (unsigned long)klanes);
          fprintf(fp, "            uint64_t _a1 = lem_big_to_u64(_ptrs.v.en->args[0].v.seq->items[_j].v.en->args[1].v.big);\n");
          fprintf(fp, "            for (_j2 = _j + 1u; _j2 < %luu; _j2++) if (lem_big_to_u64(_m.v.en->args[0].v.seq->items[_j2].v.en->args[1].v.big) & 1ULL) {\n", (unsigned long)klanes);
          fprintf(fp, "              uint64_t _a2 = lem_big_to_u64(_ptrs.v.en->args[0].v.seq->items[_j2].v.en->args[1].v.big);\n");
          fprintf(fp, "              if (!(_a1 + %luULL <= _a2 || _a2 + %luULL <= _a1)) { C99_STUCK(\"scatter_overlap\"); }\n            }\n          }\n", (unsigned long)esz, (unsigned long)esz);
          fprintf(fp, "          for (_j = 0; _j < %luu; _j++) {\n", (unsigned long)klanes);
          fprintf(fp, "            if (lem_big_to_u64(_m.v.en->args[0].v.seq->items[_j].v.en->args[1].v.big) & 1ULL) c99_store_mem(lem_big_to_u64(_ptrs.v.en->args[0].v.seq->items[_j].v.en->args[1].v.big), _ety, %luULL, \"misaligned_or_oob_scatter\", _vs.v.en->args[0].v.seq->items[_j]);\n          } }\n", (unsigned long)eff_a);
        } else if (strcmp(ivn, "Instr.FhwReduceSeq") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_fhw_reduce_seq(lem_mk_u64(C99_PW), lem_mk_bool(0), lem_mk_bool(0), lem_mk_u64(0u), ");
          emit_type_c(fp, ia[1]); fprintf(fp, ", "); emit_operand_c(fp, ia[2]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[3]); fprintf(fp, "), \"fhw_reduce_seq\");\n");
        } else if (strcmp(ivn, "Instr.FhwReduceTree") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_fhw_reduce_tree(lem_mk_u64(C99_PW), lem_mk_bool(0), lem_mk_bool(0), lem_mk_u64(0u), ");
          emit_type_c(fp, ia[1]); fprintf(fp, ", "); emit_operand_c(fp, ia[2]); fprintf(fp, "), \"fhw_reduce_tree\");\n");
        } else if (strcmp(ivn, "Instr.FhwBin") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_fhw_bin(lem_mk_u64(C99_PW), lem_mk_bool(0), lem_mk_bool(0), lem_mk_u64(0u), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
                  lem_sym_str(ia[1].v.en->var_sym));
          emit_type_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[4]); fprintf(fp, "), \"fhw_bin\");\n");
        } else if (strcmp(ivn, "Instr.FhwUn") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_fhw_un(lem_mk_u64(C99_PW), lem_mk_bool(0), lem_mk_bool(0), lem_mk_u64(0u), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
                  lem_sym_str(ia[1].v.en->var_sym));
          emit_type_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]); fprintf(fp, "), \"fhw_un\");\n");
        } else if (strcmp(ivn, "Instr.FhwFma") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_fhw_fma(lem_mk_u64(C99_PW), lem_mk_bool(0), lem_mk_bool(0), lem_mk_u64(0u), ");
          emit_type_c(fp, ia[1]); fprintf(fp, ", "); emit_operand_c(fp, ia[2]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[3]); fprintf(fp, ", "); emit_operand_c(fp, ia[4]); fprintf(fp, "), \"fhw_fma\");\n");
        } else if (strcmp(ivn, "Instr.FhwCmp") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_fhw_cmp(lem_mk_u64(C99_PW), lem_mk_bool(0), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
                  lem_sym_str(ia[1].v.en->var_sym));
          emit_type_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[4]); fprintf(fp, "), \"fhw_cmp\");\n");
        } else if (strcmp(ivn, "Instr.FhwCvt") == 0) {
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_fhw_cvt(lem_mk_u64(C99_PW), lem_mk_bool(0), lem_mk_bool(0), lem_mk_u64(0u), lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), ",
                  lem_sym_str(ia[1].v.en->var_sym));
          emit_type_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]);
          fprintf(fp, ", "); emit_type_c(fp, ia[4]); fprintf(fp, "), \"float_cvt_oob\");\n");
        } else if (strcmp(ivn, "Instr.FhwFastBin") == 0) {
          /* Under default deterministic codegen, evaluate exact IEEE or zero fallback */
          const char *fop = strchr(lem_sym_str(ia[1].v.en->var_sym), '.');
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_fhw_bin(lem_mk_u64(C99_PW), lem_mk_bool(0), lem_mk_bool(0), lem_mk_u64(0u), lem_mk_enum(lem_intern_sym(\"FhwBinOp%s\"), 0u, NULL), ",
                  fop ? fop : ".Add");
          emit_type_c(fp, ia[2]); fprintf(fp, ", "); emit_operand_c(fp, ia[3]);
          fprintf(fp, ", "); emit_operand_c(fp, ia[4]); fprintf(fp, "), \"fhw_fast\");\n");
        } else if (strcmp(ivn, "Instr.FhwFastUn") == 0 || strcmp(ivn, "Instr.FhwFastReduceAdd") == 0) {
          LemVal rty = (strcmp(ivn, "Instr.FhwFastUn") == 0) ? ia[2] : ia[1].v.en->args[1];
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = lem_fn_eval_fhw_fast_result(lem_mk_u64(C99_PW), ");
          emit_type_c(fp, rty); fprintf(fp, ", c99_bits(32u, 0ULL));\n");
        } else if (strcmp(ivn, "Instr.ArchOp") == 0) {
          LemVal ptys = ia[4], aops = ia[6];
          size_t ai;
          fprintf(fp, "        r_"); emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp, " = c99_unwrap(lem_fn_eval_arch_op(c99_tcfg, c99_arch_defs, lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL), lem_mk_sym(\"%s\"), lem_mk_sym(\"%s\"), ",
                  lem_sym_str(ia[1].v.en->var_sym), lem_sym_str(ia[2].v.sym), lem_sym_str(ia[3].v.sym));
          fprintf(fp, "lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)ptys.v.seq->len);
          for (ai = 0; ai < ptys.v.seq->len; ai++) { if (ai) fprintf(fp, ", "); emit_type_c(fp, ptys.v.seq->items[ai]); }
          fprintf(fp, " }), "); emit_type_c(fp, ia[5]);
          fprintf(fp, ", lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)aops.v.seq->len);
          for (ai = 0; ai < aops.v.seq->len; ai++) { if (ai) fprintf(fp, ", "); emit_operand_c(fp, aops.v.seq->items[ai]); }
          fprintf(fp, " })), \"missing_feature\");\n");
        } else if (strcmp(ivn, "Instr.Call") == 0) {
          LemVal dsts = ia[0], args = ia[2];
          size_t ai;
          fprintf(fp, "        { LemVal _ca[%luu], _cr[%luu];\n",
                  (unsigned long)(args.v.seq->len ? args.v.seq->len : 1u),
                  (unsigned long)(dsts.v.seq->len ? dsts.v.seq->len : 1u));
          for (ai = 0; ai < args.v.seq->len; ai++) {
            fprintf(fp, "          _ca[%luu] = ", (unsigned long)ai);
            emit_operand_c(fp, args.v.seq->items[ai]);
            fprintf(fp, ";\n");
          }
          if (!strcmp(nm, lem_sym_str(ia[1].v.sym))) {
            fprintf(fp, "          C99FnPtr volatile _recurse = cfn_");
            emit_c_ident(fp, nm);
            fprintf(fp, ";\n          _recurse(_ca, _cr);\n");
          } else {
            fprintf(fp, "          cfn_"); emit_c_ident(fp, lem_sym_str(ia[1].v.sym)); fprintf(fp, "(_ca, _cr);\n");
          }
          for (ai = 0; ai < dsts.v.seq->len; ai++) {
            fprintf(fp, "          r_"); emit_c_ident(fp, lem_sym_str(dsts.v.seq->items[ai].v.sym));
            fprintf(fp, " = _cr[%luu];\n", (unsigned long)ai);
          }
          fprintf(fp, "        }\n");
        } else if (strcmp(ivn, "Instr.CallInd") == 0) {
          LemVal dsts = ia[0], cps = ia[2], crs = ia[3], args = ia[5];
          int ic = ia[1].v.b;
          size_t ai;
          fprintf(fp, "        { LemVal _ca[%luu], _cr[%luu];\n",
                  (unsigned long)(args.v.seq->len ? args.v.seq->len : 1u),
                  (unsigned long)(dsts.v.seq->len ? dsts.v.seq->len : 1u));
          fprintf(fp, "          uint64_t _faddr = lem_big_to_u64((");
          emit_operand_c(fp, ia[4]); fprintf(fp, ").v.en->args[1].v.big);\n");
          fprintf(fp, "          C99FnMeta *_fm = c99_find_fn(_faddr);\n");
          fprintf(fp, "          LemVal _cps = ");
          if (cps.v.seq->len == 0) fprintf(fp, "lem_mk_list(0u, NULL);\n");
          else {
            fprintf(fp, "lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)cps.v.seq->len);
            for (ai = 0; ai < cps.v.seq->len; ai++) { if (ai) fprintf(fp, ", "); emit_type_c(fp, cps.v.seq->items[ai]); }
            fprintf(fp, " });\n");
          }
          fprintf(fp, "          LemVal _crs = ");
          if (crs.v.seq->len == 0) fprintf(fp, "lem_mk_list(0u, NULL);\n");
          else {
            fprintf(fp, "lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)crs.v.seq->len);
            for (ai = 0; ai < crs.v.seq->len; ai++) { if (ai) fprintf(fp, ", "); emit_type_c(fp, crs.v.seq->items[ai]); }
            fprintf(fp, " });\n");
          }
          fprintf(fp, "          if (!_fm || _fm->is_c != %d || !lem_fn_types_eq(lem_mk_u64(C99_PW), _fm->ptys, _cps).v.b || !lem_fn_types_eq(lem_mk_u64(C99_PW), _fm->rtys, _crs).v.b) {\n"
                      "            C99_STUCK(\"bad_fnptr\");\n          }\n", ic);
          for (ai = 0; ai < args.v.seq->len; ai++) {
            fprintf(fp, "          _ca[%luu] = ", (unsigned long)ai);
            emit_operand_c(fp, args.v.seq->items[ai]);
            fprintf(fp, ";\n");
          }
          fprintf(fp, "          (*_fm->fp)(_ca, _cr);\n");
          for (ai = 0; ai < dsts.v.seq->len; ai++) {
            fprintf(fp, "          r_"); emit_c_ident(fp, lem_sym_str(dsts.v.seq->items[ai].v.sym));
            fprintf(fp, " = _cr[%luu];\n", (unsigned long)ai);
          }
          fprintf(fp, "        }\n");
        } else if (strcmp(ivn, "Instr.ThreadSpawn") == 0) {
          fprintf(fp,
            "        #ifdef LEM_PTHREADS\n"
            "        { uint64_t _faddr = lem_big_to_u64((");
          emit_operand_c(fp, ia[1]);
          fprintf(fp,
            ").v.en->args[1].v.big);\n"
            "          uint64_t _aptr = lem_big_to_u64((");
          emit_operand_c(fp, ia[2]);
          fprintf(fp,
            ").v.en->args[1].v.big);\n"
            "          C99FnMeta *_fm = c99_find_fn(_faddr);\n"
            "          size_t _ntid;\n"
            "          if (!_fm || !_fm->is_def || _fm->is_c || c99_nthreads >= 256u ||\n"
            "              !lem_fn_types_eq(lem_mk_u64(C99_PW), _fm->ptys, lem_mk_list(1u, (LemVal[]){ lem_mk_enum(lem_intern_sym(\"CoreType.Ptr\"), 0u, NULL) })).v.b ||\n"
            "              !lem_fn_types_eq(lem_mk_u64(C99_PW), _fm->rtys, lem_mk_list(1u, (LemVal[]){ lem_mk_enum(lem_intern_sym(\"CoreType.Ptr\"), 0u, NULL) })).v.b) {\n"
            "            fprintf(stderr, \"STATUS: Stuck(bad_spawn_fnptr)\\n\"); exit(126);\n"
            "          }\n"
            "          _ntid = c99_nthreads++;\n"
            "          c99_threads[_ntid].fp = _fm->fp;\n"
            "          c99_threads[_ntid].arg_ptr = _aptr;\n"
            "          c99_threads[_ntid].ret_ptr = 0ULL;\n"
            "          c99_threads[_ntid].live = 1;\n"
            "          c99_threads[_ntid].joined = 0;\n"
            "          if (pthread_create(&c99_threads[_ntid].pt, NULL, c99_thread_entry, (void *)(uintptr_t)_ntid) != 0) {\n"
            "            fprintf(stderr, \"STATUS: Stuck(bad_spawn)\\n\"); exit(126);\n"
            "          }\n"
            "          r_");
          emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp,
            " = c99_bits(64u, (uint64_t)_ntid); }\n"
            "        #else\n"
            "        fprintf(stderr, \"thread.spawn requires -DLEM_PTHREADS\\n\"); exit(125);\n"
            "        #endif\n");
        } else if (strcmp(ivn, "Instr.ThreadJoin") == 0) {
          fprintf(fp,
            "        #ifdef LEM_PTHREADS\n"
            "        { uint64_t _jtid = lem_big_to_u64((");
          emit_operand_c(fp, ia[1]);
          fprintf(fp,
            ").v.en->args[1].v.big);\n"
            "          pthread_t _jpt;\n"
            "          if (_jtid < 1ULL || _jtid >= (uint64_t)c99_nthreads || !c99_threads[_jtid].live || c99_threads[_jtid].joined || _jtid == (uint64_t)_my_tid) {\n"
            "            fprintf(stderr, \"STATUS: Stuck(bad_join)\\n\"); exit(126);\n"
            "          }\n"
            "          c99_threads[_jtid].joined = 1;\n"
            "          _jpt = c99_threads[_jtid].pt;\n"
            "          C99_UNLOCK();\n"
            "          pthread_join(_jpt, NULL);\n"
            "          C99_LOCK(_my_tid);\n"
            "          r_");
          emit_c_ident(fp, lem_sym_str(ia[0].v.sym));
          fprintf(fp,
            " = c99_bits(C99_PW, c99_threads[_jtid].ret_ptr); }\n"
            "        #else\n"
            "        fprintf(stderr, \"thread.join requires -DLEM_PTHREADS\\n\"); exit(125);\n"
            "        #endif\n");
        }
      }

      /* Emit terminator */
      {
        const char *tvn = lem_sym_str(term.v.en->var_sym);
        LemVal *ta = term.v.en->args;
        if (strcmp(tvn, "Term.Jmp") == 0) {
          int tidx = find_blk_index(blks, ta[0].v.sym);
          LemVal tbps = lem_rec_get(blks.v.seq->items[tidx], lem_intern_sym("params"));
          LemVal eargs = ta[1];
          size_t ei;
          if (eargs.v.seq->len > 0) {
            fprintf(fp, "        { LemVal _e[%luu];\n", (unsigned long)eargs.v.seq->len);
            for (ei = 0; ei < eargs.v.seq->len; ei++) {
              fprintf(fp, "          _e[%luu] = ", (unsigned long)ei);
              emit_operand_c(fp, eargs.v.seq->items[ei]); fprintf(fp, ";\n");
            }
            for (ei = 0; ei < tbps.v.seq->len; ei++) {
              fprintf(fp, "          r_");
              emit_c_ident(fp, lem_sym_str(lem_rec_get(tbps.v.seq->items[ei], lem_intern_sym("name")).v.sym));
              fprintf(fp, " = _e[%luu];\n", (unsigned long)ei);
            }
            fprintf(fp, "        }\n");
          }
          fprintf(fp, "        _blk = %d; break;\n", tidx);
        } else if (strcmp(tvn, "Term.Br") == 0) {
          int t_idx = find_blk_index(blks, ta[1].v.sym);
          int f_idx = find_blk_index(blks, ta[3].v.sym);
          LemVal tbps = lem_rec_get(blks.v.seq->items[t_idx], lem_intern_sym("params"));
          LemVal fbps = lem_rec_get(blks.v.seq->items[f_idx], lem_intern_sym("params"));
          size_t ei;
          fprintf(fp, "        if (lem_big_to_u64(("); emit_operand_c(fp, ta[0]); fprintf(fp, ").v.en->args[1].v.big) != 0ULL) {\n");
          if (ta[2].v.seq->len > 0) {
            fprintf(fp, "          LemVal _e[%luu];\n", (unsigned long)ta[2].v.seq->len);
            for (ei = 0; ei < ta[2].v.seq->len; ei++) {
              fprintf(fp, "          _e[%luu] = ", (unsigned long)ei);
              emit_operand_c(fp, ta[2].v.seq->items[ei]); fprintf(fp, ";\n");
            }
            for (ei = 0; ei < tbps.v.seq->len; ei++) {
              fprintf(fp, "          r_");
              emit_c_ident(fp, lem_sym_str(lem_rec_get(tbps.v.seq->items[ei], lem_intern_sym("name")).v.sym));
              fprintf(fp, " = _e[%luu];\n", (unsigned long)ei);
            }
          }
          fprintf(fp, "          _blk = %d; break;\n        } else {\n", t_idx);
          if (ta[4].v.seq->len > 0) {
            fprintf(fp, "          LemVal _e[%luu];\n", (unsigned long)ta[4].v.seq->len);
            for (ei = 0; ei < ta[4].v.seq->len; ei++) {
              fprintf(fp, "          _e[%luu] = ", (unsigned long)ei);
              emit_operand_c(fp, ta[4].v.seq->items[ei]); fprintf(fp, ";\n");
            }
            for (ei = 0; ei < fbps.v.seq->len; ei++) {
              fprintf(fp, "          r_");
              emit_c_ident(fp, lem_sym_str(lem_rec_get(fbps.v.seq->items[ei], lem_intern_sym("name")).v.sym));
              fprintf(fp, " = _e[%luu];\n", (unsigned long)ei);
            }
          }
          fprintf(fp, "          _blk = %d; break;\n        }\n", f_idx);
        } else if (strcmp(tvn, "Term.Switch") == 0) {
          LemVal cases = ta[4];
          size_t ci, ei;
          fprintf(fp, "        { LemBig *_sv = ("); emit_operand_c(fp, ta[1]); fprintf(fp, ").v.en->args[1].v.big;\n");
          for (ci = 0; ci < cases.v.seq->len; ci++) {
            LemVal cs = cases.v.seq->items[ci];
            LemBig *lb = lem_rec_get(cs, lem_intern_sym("lit_val")).v.big;
            uint64_t lo = (lb->len > 0) ? ((uint64_t)lb->limbs[0] | ((lb->len > 1 ? (uint64_t)lb->limbs[1] : 0ULL) << 32)) : 0ULL;
            uint64_t hi = (lb->len > 2) ? ((uint64_t)lb->limbs[2] | ((lb->len > 3 ? (uint64_t)lb->limbs[3] : 0ULL) << 32)) : 0ULL;
            int cidx = find_blk_index(blks, lem_rec_get(cs, lem_intern_sym("target")).v.sym);
            LemVal cbps = lem_rec_get(blks.v.seq->items[cidx], lem_intern_sym("params"));
            LemVal cargs = lem_rec_get(cs, lem_intern_sym("args"));
            if (hi == 0ULL) {
              fprintf(fp, "          %sif (lem_big_cmp(_sv, lem_big_from_u64(%luULL)) == 0) {\n",
                      ci ? "else " : "", (unsigned long)lo);
            } else {
              fprintf(fp, "          %sif (lem_big_cmp(_sv, c99_bits128(%luULL, %luULL).v.en->args[1].v.big) == 0) {\n",
                      ci ? "else " : "", (unsigned long)lo, (unsigned long)hi);
            }
            if (cargs.v.seq->len > 0) {
              fprintf(fp, "            LemVal _e[%luu];\n", (unsigned long)cargs.v.seq->len);
              for (ei = 0; ei < cargs.v.seq->len; ei++) {
                fprintf(fp, "            _e[%luu] = ", (unsigned long)ei);
                emit_operand_c(fp, cargs.v.seq->items[ei]); fprintf(fp, ";\n");
              }
              for (ei = 0; ei < cbps.v.seq->len; ei++) {
                fprintf(fp, "            r_");
                emit_c_ident(fp, lem_sym_str(lem_rec_get(cbps.v.seq->items[ei], lem_intern_sym("name")).v.sym));
                fprintf(fp, " = _e[%luu];\n", (unsigned long)ei);
              }
            }
            fprintf(fp, "            _blk = %d; break;\n          }\n", cidx);
          }
          {
            int didx = find_blk_index(blks, ta[2].v.sym);
            LemVal dbps = lem_rec_get(blks.v.seq->items[didx], lem_intern_sym("params"));
            if (cases.v.seq->len > 0) fprintf(fp, "          else {\n");
            else fprintf(fp, "          {\n");
            if (ta[3].v.seq->len > 0) {
              fprintf(fp, "            LemVal _e[%luu];\n", (unsigned long)ta[3].v.seq->len);
              for (ei = 0; ei < ta[3].v.seq->len; ei++) {
                fprintf(fp, "            _e[%luu] = ", (unsigned long)ei);
                emit_operand_c(fp, ta[3].v.seq->items[ei]); fprintf(fp, ";\n");
              }
              for (ei = 0; ei < dbps.v.seq->len; ei++) {
                fprintf(fp, "            r_");
                emit_c_ident(fp, lem_sym_str(lem_rec_get(dbps.v.seq->items[ei], lem_intern_sym("name")).v.sym));
                fprintf(fp, " = _e[%luu];\n", (unsigned long)ei);
              }
            }
            fprintf(fp, "            _blk = %d; break;\n          }\n        }\n", didx);
          }
        } else if (strcmp(tvn, "Term.Ret") == 0) {
          LemVal rvs = ta[0];
          size_t ri;
          for (ri = 0; ri < rvs.v.seq->len; ri++) {
            fprintf(fp, "        _rets[%luu] = ", (unsigned long)ri);
            emit_operand_c(fp, rvs.v.seq->items[ri]);
            fprintf(fp, ";\n");
          }
          fprintf(fp, "        c99_free_allocas(_allocas, _nallocas);\n");
          emit_return_collect(fp, rvs.v.seq->len);
          fprintf(fp, "        return;\n");
        } else if (strcmp(tvn, "Term.Become") == 0) {
          const char *callee = lem_sym_str(ta[0].v.sym);
          LemVal bargs = ta[1];
          size_t ai;
          if (strcmp(callee, nm) == 0) {
            /* Direct self-tail-call in constant stack space! */
            if (bargs.v.seq->len > 0) {
              fprintf(fp, "        { LemVal _ba[%luu];\n", (unsigned long)bargs.v.seq->len);
              for (ai = 0; ai < bargs.v.seq->len; ai++) {
                fprintf(fp, "          _ba[%luu] = ", (unsigned long)ai);
                emit_operand_c(fp, bargs.v.seq->items[ai]); fprintf(fp, ";\n");
              }
              for (ai = 0; ai < ps.v.seq->len; ai++) {
                fprintf(fp, "          r_");
                emit_c_ident(fp, lem_sym_str(lem_rec_get(ps.v.seq->items[ai], lem_intern_sym("name")).v.sym));
                fprintf(fp, " = _ba[%luu];\n", (unsigned long)ai);
              }
              fprintf(fp, "        }\n");
            }
            fprintf(fp, "        c99_free_allocas(_allocas, _nallocas); _allocas = NULL; _nallocas = 0; _alloca_cap = 0; _blk = 0; break;\n");
          } else {
            fprintf(fp, "        { LemVal _ba[%luu];\n", (unsigned long)(bargs.v.seq->len ? bargs.v.seq->len : 1u));
            for (ai = 0; ai < bargs.v.seq->len; ai++) {
              fprintf(fp, "          _ba[%luu] = ", (unsigned long)ai);
              emit_operand_c(fp, bargs.v.seq->items[ai]); fprintf(fp, ";\n");
            }
            fprintf(fp, "          c99_free_allocas(_allocas, _nallocas);\n          cfn_");
            emit_c_ident(fp, callee);
            fprintf(fp, "(_ba, _rets);\n");
            emit_return_collect(fp, lem_rec_get(f, lem_intern_sym("results")).v.seq->len);
            fprintf(fp, "          return;\n        }\n");
          }
        } else if (strcmp(tvn, "Term.Trap") == 0) {
          fprintf(fp, "        c99_free_allocas(_allocas, _nallocas); C99_TRAP();\n");
        } else {
          fprintf(fp, "        c99_free_allocas(_allocas, _nallocas); C99_STUCK(\"unreachable\");\n");
        }
      }
      fprintf(fp, "      }\n");
    }
    fprintf(fp, "    }\n  }\n  #ifdef LEM_PTHREADS\n  }\n  #endif\n}\n\n");
}

static int prog_uses_threads(LemVal prog) {
  LemVal fns = lem_rec_get(prog, lem_intern_sym("fns"));
  size_t i, j, k;
  for (i = 0; i < fns.v.seq->len; i++) {
    LemVal blks = lem_rec_get(fns.v.seq->items[i], lem_intern_sym("blocks"));
    for (j = 0; j < blks.v.seq->len; j++) {
      LemVal ins = lem_rec_get(blks.v.seq->items[j], lem_intern_sym("instrs"));
      for (k = 0; k < ins.v.seq->len; k++) {
        const char *vn = lem_sym_str(ins.v.seq->items[k].v.en->var_sym);
        if (strcmp(vn, "Instr.ThreadSpawn") == 0 || strcmp(vn, "Instr.ThreadJoin") == 0) return 1;
      }
    }
  }
  return 0;
}
#endif

LDRV_API int prog_uses_indirect_calls(LemVal prog) {
  LemVal fns = lem_rec_get(prog, lem_intern_sym("fns"));
  size_t i, j, k;
  for (i = 0; i < fns.v.seq->len; i++) {
    LemVal blks = lem_rec_get(fns.v.seq->items[i], lem_intern_sym("blocks"));
    for (j = 0; j < blks.v.seq->len; j++) {
      LemVal ins = lem_rec_get(blks.v.seq->items[j], lem_intern_sym("instrs"));
      for (k = 0; k < ins.v.seq->len; k++) {
        const char *vn = lem_sym_str(ins.v.seq->items[k].v.en->var_sym);
        if (strcmp(vn, "Instr.CallInd") == 0 || strcmp(vn, "Instr.ThreadSpawn") == 0) return 1;
      }
    }
  }
  return 0;
}

#ifndef LEM_FAST_DRIVER
static void emit_c99_boxed_helpers(FILE *fp, int sharded) {
  const char *gsto = sharded ? "C99_GLOBAL " : "static ";
  const char *ginit_null = sharded ? " C99_GLOBAL_INIT(NULL)" : " = NULL";
  const char *ginit_zero = sharded ? " C99_GLOBAL_INIT(0)" : " = 0";
  fputs(
    "static inline LemVal c99_zero_val_of_type(LemVal w, LemVal ty) {\n"
    "  size_t sz = (size_t)lem_big_to_u64(lem_fn_type_size(w, ty).v.big), i;\n"
    "  LemVal bs = lem_mk_list(sz, NULL), z = lem_mk_u64(0u);\n"
    "  for (i = 0; i < sz; i++) bs.v.seq->items[i] = z;\n"
    "  return lem_fn_decode_val(w, ty, bs);\n"
    "}\n"
    "static inline LemVal c99_bits128(uint64_t lo, uint64_t hi) {\n"
    "  LemBig *b = lem_big_add(lem_big_mul(lem_big_from_u64(hi), lem_fn_pow2(lem_mk_u64(64u)).v.big), lem_big_from_u64(lo));\n"
    "  LemVal a[2]; a[0] = lem_mk_u64(128u); a[1] = lem_mk_big(b);\n"
    "  return lem_mk_enum(lem_intern_sym(\"Val.Bits\"), 2u, a);\n"
    "}\n"
    "static inline LemVal c99_agg(size_t n, const LemVal *es) {\n"
    "  LemVal l = lem_mk_list(n, es);\n"
    "  return lem_mk_enum(lem_intern_sym(\"Val.Agg\"), 1u, &l);\n"
    "}\n"
    "static inline LemVal c99_field_ty(LemVal ty, uint64_t ao) {\n"
    "  uint32_t fn[2]; LemVal fv[2];\n"
    "  fn[0] = lem_intern_sym(\"ty\"); fv[0] = ty;\n"
    "  fn[1] = lem_intern_sym(\"align_override\"); fv[1] = lem_mk_u64(ao);\n"
    "  return lem_mk_rec(lem_intern_sym(\"FieldType\"), 2u, fn, fv);\n"
    "}\n"
    "static inline LemVal c99_unwrap(LemVal opt, const char *why) {\n"
    "  if (strcmp(lem_sym_str(opt.v.en->var_sym), \"some\") != 0) {\n"
    "    C99_STUCK(why);\n"
    "  }\n"
    "  return opt.v.en->args[0];\n"
    "}\n"
    "static inline void c99_load_mem(uint64_t addr, LemVal ty, uint64_t req_al, const char *al_err, LemVal *out) {\n"
    "  size_t sz = (size_t)lem_big_to_u64(lem_fn_type_size(lem_mk_u64(C99_PW), ty).v.big), i;\n"
    "  C99Alloc *al;\n"
    "  const uint8_t *p;\n"
    "  LemVal *bs;\n"
    "  if (req_al > 1u && (addr % req_al) != 0ULL) { C99_STUCK(al_err); }\n"
    "  al = c99_find_alloc(addr, sz);\n"
    "  if (!al) { C99_STUCK(\"oob_read\"); }\n"
    "  p = al->ptr + (size_t)(addr - al->base);\n"
    "  bs = (LemVal *)lem_alloc(sz * sizeof(LemVal));\n"
    "  for (i = 0; i < sz; i++) bs[i] = lem_mk_u64((uint64_t)p[i]);\n"
    "  *out = lem_fn_decode_val(lem_mk_u64(C99_PW), ty, lem_mk_list(sz, bs));\n"
    "}\n"
    "static inline void c99_store_mem(uint64_t addr, LemVal ty, uint64_t req_al, const char *al_err, LemVal v) {\n"
    "  LemVal bs = lem_fn_encode_zero(lem_mk_u64(C99_PW), ty, v);\n"
    "  uint8_t *p;\n"
    "  size_t i;\n"
    "  C99Alloc *al;\n"
    "  if (req_al > 1u && (addr % req_al) != 0ULL) { C99_STUCK(al_err); }\n"
    "  al = c99_find_alloc(addr, bs.v.seq->len);\n"
    "  if (!al) { C99_STUCK(\"oob_write\"); }\n"
    "  if (!al->writable) { C99_STUCK(\"readonly_write\"); }\n", fp);
  if (c99_emit_test_mode == 2) {
    fputs("  c99_replay_atomic_plain_write(addr, bs.v.seq->len);\n", fp);
  }
  fputs(
    "  p = al->ptr + (size_t)(addr - al->base);\n"
    "  for (i = 0; i < bs.v.seq->len; i++) p[i] = (uint8_t)lem_big_to_u64(bs.v.seq->items[i].v.big);\n"
    "}\n"
    "static inline void c99_atomic_load_mem(uint64_t addr, LemVal ty, uint64_t req_al, LemVal *out) {\n"
    "  size_t sz = (size_t)lem_big_to_u64(lem_fn_type_size(lem_mk_u64(C99_PW), ty).v.big), i;\n"
    "  C99Alloc *al;\n"
    "  const uint8_t *p;\n"
    "  LemVal *bs;\n", fp);
  if (c99_emit_test_mode == 2) {
    fputs("  if (sz == 0u || (req_al > 1u && (addr % req_al) != 0ULL)) { C99_STUCK(\"misaligned_atomic\"); }\n", fp);
  } else {
    fputs("  if (req_al > 1u && (addr % req_al) != 0ULL) { C99_STUCK(\"misaligned_atomic\"); }\n", fp);
  }
  fputs(
    "  al = c99_find_alloc(addr, sz);\n"
    "  if (!al) { C99_STUCK(\"oob_atomic\"); }\n", fp);
  if (c99_emit_test_mode == 2) {
    fputs("  c99_replay_atomic_access(addr, sz);\n", fp);
  }
  fputs(
    "  p = al->ptr + (size_t)(addr - al->base);\n"
    "  bs = (LemVal *)lem_alloc(sz * sizeof(LemVal));\n"
    "  for (i = 0; i < sz; i++) bs[i] = lem_mk_u64((uint64_t)p[i]);\n"
    "  *out = lem_fn_decode_val(lem_mk_u64(C99_PW), ty, lem_mk_list(sz, bs));\n"
    "}\n"
    "static inline void c99_atomic_store_mem(uint64_t addr, LemVal ty, uint64_t req_al, LemVal v) {\n"
    "  LemVal bs = lem_fn_encode_zero(lem_mk_u64(C99_PW), ty, v);\n"
    "  uint8_t *p;\n"
    "  size_t i;\n"
    "  C99Alloc *al;\n", fp);
  if (c99_emit_test_mode == 2) {
    fputs("  if (bs.v.seq->len == 0u || (req_al > 1u && (addr % req_al) != 0ULL)) { C99_STUCK(\"misaligned_atomic\"); }\n", fp);
  } else {
    fputs("  if (req_al > 1u && (addr % req_al) != 0ULL) { C99_STUCK(\"misaligned_atomic\"); }\n", fp);
  }
  fputs(
    "  al = c99_find_alloc(addr, bs.v.seq->len);\n"
    "  if (!al) { C99_STUCK(\"oob_atomic\"); }\n"
    "  if (!al->writable) { C99_STUCK(\"readonly_atomic\"); }\n", fp);
  if (c99_emit_test_mode == 2) {
    fputs("  c99_replay_atomic_access(addr, bs.v.seq->len);\n", fp);
  }
  fputs(
    "  p = al->ptr + (size_t)(addr - al->base);\n"
    "  for (i = 0; i < bs.v.seq->len; i++) p[i] = (uint8_t)lem_big_to_u64(bs.v.seq->items[i].v.big);\n"
    "}\n", fp);
  fprintf(fp,
    "typedef struct { uint64_t addr; const C99FnPtr *fp; int is_c; int is_def; LemVal ptys; LemVal rtys; } C99FnMeta;\n"
    "%sC99FnMeta *c99_fns%s;\n"
    "%ssize_t c99_nfns%s, c99_fns_cap%s;\n"
    "static inline void c99_reg_fn(uint64_t addr, const C99FnPtr *fp, int is_c, int is_def, LemVal ptys, LemVal rtys) {\n"
    "  if (c99_nfns == c99_fns_cap) {\n"
    "    c99_fns = (C99FnMeta *)c99_grow(c99_fns, &c99_fns_cap, sizeof(*c99_fns));\n"
    "  }\n"
    "  c99_fns[c99_nfns].addr = addr; c99_fns[c99_nfns].fp = fp;\n"
    "  c99_fns[c99_nfns].is_c = is_c; c99_fns[c99_nfns].is_def = is_def;\n"
    "  c99_fns[c99_nfns].ptys = ptys; c99_fns[c99_nfns].rtys = rtys;\n"
    "  c99_nfns++;\n"
    "}\n"
    "static inline C99FnMeta *c99_find_fn(uint64_t addr) {\n"
    "  size_t i;\n"
    "  for (i = 0; i < c99_nfns; i++) if (c99_fns[i].addr == addr) return &c99_fns[i];\n"
    "  return NULL;\n"
    "}\n"
    "%sLemVal c99_tcfg;\n"
    "%sLemVal c99_arch_defs;\n",
    gsto, ginit_null, gsto, ginit_zero, ginit_zero, gsto, gsto);
}
#endif /* !LEM_FAST_DRIVER */

#ifndef LEM_FAST_DRIVER
static void emit_feature_set_inserts(FILE *fp, const LemSetNode *n) {
  if (!n) return;
  emit_feature_set_inserts(fp, n->left);
  fprintf(fp, "    feats = lem_set_insert(feats, lem_mk_sym(\"%s\"));\n",
          lem_sym_str(n->key.v.sym));
  emit_feature_set_inserts(fp, n->right);
}
#endif

LDRV_API void emit_c99_init_and_main(FILE *fp, LemVal tcfg, LemVal prog,
                                   const NativeProgIndex *nidx,
                                   const GlobInitPlan *gplans,
                                   int has_call_ind, int sharded, size_t nshards,
                                   int pure_native) {
  LemVal globals = lem_rec_get(prog, lem_intern_sym("globals"));
  LemVal fns = lem_rec_get(prog, lem_intern_sym("fns"));
  LemVal externs = lem_rec_get(prog, lem_intern_sym("externs"));
  LemVal arch_defs = lem_rec_get(prog, lem_intern_sym("arch_defs"));
  uint64_t pw = lem_big_to_u64(lem_rec_get(tcfg, lem_intern_sym("ptr_width")).v.big);
  LemVal pw_v = lem_mk_u64(pw);
  const char *tgt_sym = lem_sym_str(lem_rec_get(tcfg, lem_intern_sym("target")).v.en->var_sym);
  int denorm_fl = lem_rec_get(tcfg, lem_intern_sym("allow_denorm_flush")).v.b;
  int spv_i64 = lem_rec_get(tcfg, lem_intern_sym("spirv_int64")).v.b;
  int spv_f64 = lem_rec_get(tcfg, lem_intern_sym("spirv_float64")).v.b;
  LemVal main_opt = driver_find_main_fn(fns);
  const char *main_nm = "main";
  uint32_t main_sym = 0;
  size_t main_np = 0, main_nr = 0, i;
  int main_direct = 0;
#ifdef LEM_FAST_DRIVER
  (void)globals; (void)pw_v; (void)gplans;
  (void)arch_defs; (void)tgt_sym; (void)denorm_fl; (void)spv_i64; (void)spv_f64;
#endif
  if (strcmp(lem_sym_str(main_opt.v.en->var_sym), "some") == 0) {
    LemVal mf = main_opt.v.en->args[0];
    main_sym = lem_rec_get(mf, lem_intern_sym("name")).v.sym;
    main_nm = lem_sym_str(main_sym);
    main_np = lem_rec_get(mf, lem_intern_sym("params")).v.seq->len;
    main_nr = lem_rec_get(mf, lem_intern_sym("results")).v.seq->len;
    if (sharded) {
      const NativeDeclSlot *ms = native_index_find(nidx, main_sym);
      if (ms && ms->sig_ok && main_nr <= 1u) main_direct = 1;
    }
  }

  if (pure_native) {
    fputs("void c99_trap(int code) {\n"
          "  fprintf(stderr, \"STATUS: %s\\n\", code == 134 ? \"Trapped\" : \"Stuck(unreachable)\");\n"
          "  exit(code);\n}\n", fp);
  }

  if (!pure_native && !has_call_ind && fns.v.seq->len > 0u) {
    fputs("static const struct { uint64_t *slot; const C99FnPtr *sym; } c99_fdesc[] = {\n", fp);
    for (i = 0; i < fns.v.seq->len; i++) {
      const char *fnm = lem_sym_str(lem_rec_get(fns.v.seq->items[i], lem_intern_sym("name")).v.sym);
      fputs("  { &addr_sym_", fp); emit_c_ident(fp, fnm);
      fputs(", &sym_", fp); emit_c_ident(fp, fnm); fputs(" },\n", fp);
    }
    fputs("};\n", fp);
  }

  fprintf(fp, "%svoid c99_init_program(void) {\n", sharded ? "" : "static ");
  if (pure_native) {
    for (i = 0; i < externs.v.seq->len; i++) {
      const char *enm = lem_sym_str(lem_rec_get(externs.v.seq->items[i], lem_intern_sym("name")).v.sym);
      fprintf(fp, "  addr_sym_"); emit_c_ident(fp, enm);
      fprintf(fp, " = c99_next_addr((const void *)&addr_sym_"); emit_c_ident(fp, enm); fprintf(fp, ", 1u, 8u);\n");
    }
  } else {
#ifdef LEM_FAST_DRIVER
    (void)arch_defs; (void)tgt_sym; (void)denorm_fl; (void)spv_i64; (void)spv_f64; (void)gplans;
    fprintf(stderr, "lemmy0-fast: non-pure-native init requires lemmy0\n");
    exit(1);
#else
    if (!sharded) {
      fputs("  (void)c99_bits; (void)c99_zero_val_of_type; (void)c99_bits128; (void)c99_agg; (void)c99_field_ty;\n"
            "  (void)c99_unwrap; (void)c99_load_mem; (void)c99_store_mem; (void)c99_atomic_load_mem;\n"
            "  (void)c99_atomic_store_mem; (void)c99_reg_fn; (void)c99_find_fn;\n", fp);
      fputs("#if !defined(LEM_PTHREADS) && !defined(LEM_BOXED_CORE)\n", fp);
      for (i = 0; i < fns.v.seq->len; i++) {
        uint32_t fsym = lem_rec_get(fns.v.seq->items[i], lem_intern_sym("name")).v.sym;
        const NativeDeclSlot *fslot = native_index_find(nidx, fsym);
        if (fslot && fslot->sig_ok) {
          fputs("  (void)dfn_", fp); emit_c_ident(fp, lem_sym_str(fsym)); fputs(";\n", fp);
        }
      }
      for (i = 0; i < externs.v.seq->len; i++) {
        uint32_t esym_id = lem_rec_get(externs.v.seq->items[i], lem_intern_sym("name")).v.sym;
        const NativeDeclSlot *eslot = native_index_find(nidx, esym_id);
        if (eslot && eslot->sig_ok) {
          fputs("  (void)dfn_", fp); emit_c_ident(fp, lem_sym_str(esym_id)); fputs(";\n", fp);
        }
      }
      fputs("#endif\n", fp);
    }
    if (!has_call_ind) {
      if (fns.v.seq->len > 0u) {
        if (c99_emit_test_mode == 2) {
          fprintf(fp, "  { size_t _fi; for (_fi = 0u; _fi < %luu; _fi++) { *c99_fdesc[_fi].slot = c99_next_addr((const void *)c99_fdesc[_fi].sym, 1u, 8u); c99_replay_reg_code(*c99_fdesc[_fi].slot); } }\n",
                  (unsigned long)fns.v.seq->len);
        } else {
          fprintf(fp, "  { size_t _fi; for (_fi = 0u; _fi < %luu; _fi++) *c99_fdesc[_fi].slot = c99_next_addr((const void *)c99_fdesc[_fi].sym, 1u, 8u); }\n",
                  (unsigned long)fns.v.seq->len);
        }
      }
    } else {
      for (i = 0; i < fns.v.seq->len; i++) {
        LemVal f = fns.v.seq->items[i];
        const char *fnm = lem_sym_str(lem_rec_get(f, lem_intern_sym("name")).v.sym);
        LemVal exi = lem_rec_get(f, lem_intern_sym("export_info"));
        int is_c = (strcmp(lem_sym_str(exi.v.en->var_sym), "some") == 0)
                     ? lem_rec_get(exi.v.en->args[0], lem_intern_sym("is_c")).v.b : 0;
        LemVal fps = lem_rec_get(f, lem_intern_sym("params"));
        LemVal frs = lem_rec_get(f, lem_intern_sym("results"));
        size_t pi;
        fprintf(fp, "  addr_sym_"); emit_c_ident(fp, fnm);
        fprintf(fp, " = c99_next_addr((const void *)&sym_"); emit_c_ident(fp, fnm); fprintf(fp, ", 1u, 8u);\n");
        if (c99_emit_test_mode == 2) {
          fprintf(fp, "  c99_replay_reg_code(addr_sym_"); emit_c_ident(fp, fnm); fprintf(fp, ");\n");
        }
        fprintf(fp, "  c99_reg_fn(addr_sym_"); emit_c_ident(fp, fnm); fprintf(fp, ", &sym_"); emit_c_ident(fp, fnm);
        fprintf(fp, ", %d, 1, ", is_c);
        if (fps.v.seq->len == 0) fprintf(fp, "lem_mk_list(0u, NULL), ");
        else {
          fprintf(fp, "lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)fps.v.seq->len);
          for (pi = 0; pi < fps.v.seq->len; pi++) { if (pi) fprintf(fp, ", "); emit_type_c(fp, lem_rec_get(fps.v.seq->items[pi], lem_intern_sym("ty"))); }
          fprintf(fp, " }), ");
        }
        if (frs.v.seq->len == 0) fprintf(fp, "lem_mk_list(0u, NULL));\n");
        else {
          fprintf(fp, "lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)frs.v.seq->len);
          for (pi = 0; pi < frs.v.seq->len; pi++) { if (pi) fprintf(fp, ", "); emit_type_c(fp, frs.v.seq->items[pi]); }
          fprintf(fp, " }));\n");
        }
      }
    }
    for (i = 0; i < externs.v.seq->len; i++) {
      LemVal e = externs.v.seq->items[i];
      const char *enm = lem_sym_str(lem_rec_get(e, lem_intern_sym("name")).v.sym);
      fprintf(fp, "  addr_sym_"); emit_c_ident(fp, enm);
      fprintf(fp, " = c99_next_addr((const void *)&sym_"); emit_c_ident(fp, enm); fprintf(fp, ", 1u, 8u);\n");
      if (c99_emit_test_mode == 2) {
        fprintf(fp, "  c99_replay_reg_code(addr_sym_"); emit_c_ident(fp, enm); fprintf(fp, ");\n");
      }
      if (has_call_ind) {
        int is_c = lem_rec_get(e, lem_intern_sym("is_c")).v.b;
        LemVal eps = lem_rec_get(e, lem_intern_sym("params"));
        LemVal ers = lem_rec_get(e, lem_intern_sym("results"));
        size_t pi;
        fprintf(fp, "  c99_reg_fn(addr_sym_"); emit_c_ident(fp, enm); fprintf(fp, ", &sym_"); emit_c_ident(fp, enm);
        fprintf(fp, ", %d, 0, ", is_c);
        if (eps.v.seq->len == 0) fprintf(fp, "lem_mk_list(0u, NULL), ");
        else {
          fprintf(fp, "lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)eps.v.seq->len);
          for (pi = 0; pi < eps.v.seq->len; pi++) { if (pi) fprintf(fp, ", "); emit_type_c(fp, lem_rec_get(eps.v.seq->items[pi], lem_intern_sym("ty"))); }
          fprintf(fp, " }), ");
        }
        if (ers.v.seq->len == 0) fprintf(fp, "lem_mk_list(0u, NULL));\n");
        else {
          fprintf(fp, "lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)ers.v.seq->len);
          for (pi = 0; pi < ers.v.seq->len; pi++) { if (pi) fprintf(fp, ", "); emit_type_c(fp, ers.v.seq->items[pi]); }
          fprintf(fp, " }));\n");
        }
      }
    }

    /* Initialize c99_tcfg and c99_arch_defs */
    fprintf(fp, "  {\n    LemVal feats = lem_set_empty();\n");
    emit_feature_set_inserts(fp, lem_rec_get(tcfg, lem_intern_sym("features")).v.set);
    fprintf(fp, "    uint32_t fn[6]; LemVal fv[6];\n");
    fprintf(fp, "    fn[0] = lem_intern_sym(\"target\"); fv[0] = lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL);\n", tgt_sym);
    fprintf(fp, "    fn[1] = lem_intern_sym(\"ptr_width\"); fv[1] = lem_mk_u64(C99_PW);\n");
    fprintf(fp, "    fn[2] = lem_intern_sym(\"features\"); fv[2] = feats;\n");
    fprintf(fp, "    fn[3] = lem_intern_sym(\"allow_denorm_flush\"); fv[3] = lem_mk_bool(%d);\n", denorm_fl);
    fprintf(fp, "    fn[4] = lem_intern_sym(\"spirv_int64\"); fv[4] = lem_mk_bool(%d);\n", spv_i64);
    fprintf(fp, "    fn[5] = lem_intern_sym(\"spirv_float64\"); fv[5] = lem_mk_bool(%d);\n", spv_f64);
    fprintf(fp, "    c99_tcfg = lem_mk_rec(lem_intern_sym(\"TargetConfig\"), 6u, fn, fv);\n  }\n");

    if (arch_defs.v.seq->len == 0) {
      fprintf(fp, "  c99_arch_defs = lem_mk_list(0u, NULL);\n");
    } else {
      fprintf(fp, "  {\n    LemVal ads[%luu];\n", (unsigned long)arch_defs.v.seq->len);
      for (i = 0; i < arch_defs.v.seq->len; i++) {
        LemVal ad = arch_defs.v.seq->items[i];
        const char *atn = lem_sym_str(lem_rec_get(ad, lem_intern_sym("arch_target")).v.en->var_sym);
        const char *ft = lem_sym_str(lem_rec_get(ad, lem_intern_sym("feature")).v.sym);
        const char *on = lem_sym_str(lem_rec_get(ad, lem_intern_sym("op_name")).v.sym);
        LemVal ptys = lem_rec_get(ad, lem_intern_sym("param_tys"));
        LemVal rty = lem_rec_get(ad, lem_intern_sym("res_ty"));
        LemVal body = lem_rec_get(ad, lem_intern_sym("body"));
        size_t pi;
        fprintf(fp, "    { uint32_t fn[6]; LemVal fv[6];\n");
        fprintf(fp, "      fn[0] = lem_intern_sym(\"arch_target\"); fv[0] = lem_mk_enum(lem_intern_sym(\"%s\"), 0u, NULL);\n", atn);
        fprintf(fp, "      fn[1] = lem_intern_sym(\"feature\"); fv[1] = lem_mk_sym(\"%s\");\n", ft);
        fprintf(fp, "      fn[2] = lem_intern_sym(\"op_name\"); fv[2] = lem_mk_sym(\"%s\");\n", on);
        fprintf(fp, "      fn[3] = lem_intern_sym(\"param_tys\"); fv[3] = lem_mk_list(%luu, (LemVal[]){ ", (unsigned long)ptys.v.seq->len);
        for (pi = 0; pi < ptys.v.seq->len; pi++) { if (pi) fprintf(fp, ", "); emit_type_c(fp, ptys.v.seq->items[pi]); }
        fprintf(fp, " });\n      fn[4] = lem_intern_sym(\"res_ty\"); fv[4] = ");
        emit_type_c(fp, rty);
        fprintf(fp, ";\n      fn[5] = lem_intern_sym(\"body\"); fv[5] = ");
        emit_arch_expr_c(fp, body);
        fprintf(fp, ";\n      ads[%luu] = lem_mk_rec(lem_intern_sym(\"ArchOpDef\"), 6u, fn, fv); }\n", (unsigned long)i);
      }
      fprintf(fp, "    c99_arch_defs = lem_mk_list(%luu, ads);\n  }\n", (unsigned long)arch_defs.v.seq->len);
    }
#endif /* !LEM_FAST_DRIVER */
  }

  if (sharded) {
    for (i = 0; i < nshards; i++) fprintf(fp, "  c99_init_gaddr_%lu();\n", (unsigned long)i);
    for (i = 0; i < nshards; i++) fprintf(fp, "  c99_init_greloc_%lu();\n", (unsigned long)i);
  } else {
#ifndef LEM_FAST_DRIVER
    for (i = 0; i < globals.v.seq->len; i++) {
      LemVal g = globals.v.seq->items[i];
      const char *nm = lem_sym_str(lem_rec_get(g, lem_intern_sym("name")).v.sym);
      LemVal ty = lem_rec_get(g, lem_intern_sym("ty"));
      int wr = lem_rec_get(g, lem_intern_sym("writable")).v.b;
      uint64_t sz = lem_big_to_u64(lem_fn_type_size(pw_v, ty).v.big);
      uint64_t al = lem_big_to_u64(lem_fn_type_align(pw_v, ty).v.big);
      uint64_t ao = lem_big_to_u64(lem_rec_get(g, lem_intern_sym("align_opt")).v.big);
      if (ao > al) al = ao;
      if (al < 1u) al = 1u;
      fprintf(fp, "  ptr_sym_"); emit_c_ident(fp, nm);
      fprintf(fp, " = (uint8_t *)(((uintptr_t)raw_sym_"); emit_c_ident(fp, nm);
      fprintf(fp, " + %luu) & ~(uintptr_t)%luu);\n", (unsigned long)(al - 1u), (unsigned long)(al - 1u));
      fprintf(fp, "  addr_sym_"); emit_c_ident(fp, nm);
      fprintf(fp, " = c99_next_addr((const void *)ptr_sym_"); emit_c_ident(fp, nm);
      fprintf(fp, ", %luu, %luu);\n", (unsigned long)sz, (unsigned long)al);
      fprintf(fp, "  c99_reg_alloc(addr_sym_"); emit_c_ident(fp, nm);
      fprintf(fp, ", ptr_sym_"); emit_c_ident(fp, nm);
      fprintf(fp, ", %luu, NULL, %d, 0);\n", (unsigned long)sz, wr);
    }
    emit_global_init_copies(fp, globals, gplans, pw_v);
#endif
  }
  fprintf(fp, "}\n\n#ifndef LEM_CORE_EMBEDDED\n");
  fprintf(fp, "int main(int argc, char **argv) {\n");
  fprintf(fp, "  uint64_t _ma0 = 0, _ma1 = 0;\n");
  if (!pure_native) {
    fprintf(fp, "  LemVal _margs[2], _mrets[2];\n");
    fprintf(fp, "  (void)argc; (void)argv; (void)_ma0; (void)_ma1; (void)_margs; (void)_mrets; (void)c99_tcfg; (void)c99_arch_defs;\n");
  } else {
    fprintf(fp, "  (void)argc; (void)argv; (void)_ma0; (void)_ma1;\n");
  }
  fprintf(fp, "#ifdef LEM_FS\n  if (!lem_fs_init()) return 1;\n#elif defined(LEM_STDIO)\n  if (!lem_stdio_init()) return 1;\n#endif\n");
#ifndef LEM_FAST_DRIVER
  if (!pure_native && c99_emit_test_mode == 2) {
    fprintf(fp, "  c99_replay_init();\n");
  }
#endif
  fprintf(fp, "  c99_init_program();\n");
  if (main_np == 2u) {
#ifndef LEM_FAST_DRIVER
    if (!pure_native && c99_emit_test_mode == 2) {
      fprintf(fp,
        "  { const char *_af = getenv(\"LEM_REPLAY_ARGS_FILE\");\n"
        "    if (!_af || !_af[0] || !c99_test_load_argv_file(_af, &_ma0, &_ma1)) {\n"
        "      c99_replay_capture_error(\"bad_args_file\");\n"
        "    }\n"
        "  }\n");
    } else if (!pure_native && c99_emit_test_mode == 1) {
      fprintf(fp,
        "  { const char *_af = getenv(\"LEM_ARGV_FILE\");\n"
        "    if (_af && _af[0]) {\n"
        "      if (!c99_test_load_argv_file(_af, &_ma0, &_ma1)) return 124;\n"
        "    } else {\n"
        "      if (getenv(\"LEM_SKIP_ARGV0\") != NULL && argc >= 1) { argc -= 1; argv += 1; }\n"
        "      { size_t _pb = (size_t)(C99_PW / 8ULL), _ai, _bi;\n"
        "        uint8_t *_av_raw = (uint8_t *)calloc(1u, ((size_t)argc + 1u) * _pb + 16u);\n"
        "        uint8_t *_av_ptr = (uint8_t *)(((uintptr_t)_av_raw + 7u) & ~(uintptr_t)7u);\n"
        "        uint64_t _av_vb = c99_next_addr((const void *)_av_ptr, ((size_t)argc + 1u) * _pb, _pb);\n"
        "        c99_reg_alloc(_av_vb, _av_ptr, ((size_t)argc + 1u) * _pb, NULL, 0, 0);\n"
        "        for (_ai = 0; _ai < (size_t)argc; _ai++) {\n"
        "          size_t _slen = strlen(argv[_ai]) + 1u;\n"
        "          uint64_t _svb = c99_next_addr((const void *)argv[_ai], _slen, 1u);\n"
        "          c99_reg_alloc(_svb, (uint8_t *)argv[_ai], _slen, NULL, 0, 0);\n"
        "          for (_bi = 0; _bi < _pb; _bi++) _av_ptr[_ai * _pb + _bi] = (uint8_t)((_svb >> (_bi * 8u)) & 0xFFULL);\n"
        "        }\n"
        "        _ma0 = (uint64_t)argc; _ma1 = _av_vb;\n"
        "      }\n"
        "    }\n"
        "  }\n");
    } else
#endif
    fprintf(fp,
      "  if (getenv(\"LEM_SKIP_ARGV0\") != NULL && argc >= 1) { argc -= 1; argv += 1; }\n"
      "  { size_t _pb = (size_t)(C99_PW / 8ULL), _ai, _bi;\n"
      "    uint8_t *_av_raw = (uint8_t *)calloc(1u, ((size_t)argc + 1u) * _pb + 16u);\n"
      "    uint8_t *_av_ptr = (uint8_t *)(((uintptr_t)_av_raw + 7u) & ~(uintptr_t)7u);\n"
      "    uint64_t _av_vb = c99_next_addr((const void *)_av_ptr, ((size_t)argc + 1u) * _pb, _pb);\n"
      "    c99_reg_alloc(_av_vb, _av_ptr, ((size_t)argc + 1u) * _pb, NULL, 0, 0);\n"
      "    for (_ai = 0; _ai < (size_t)argc; _ai++) {\n"
      "      size_t _slen = strlen(argv[_ai]) + 1u;\n"
      "      uint64_t _svb = c99_next_addr((const void *)argv[_ai], _slen, 1u);\n"
      "      c99_reg_alloc(_svb, (uint8_t *)argv[_ai], _slen, NULL, 0, 0);\n"
      "      for (_bi = 0; _bi < _pb; _bi++) _av_ptr[_ai * _pb + _bi] = (uint8_t)((_svb >> (_bi * 8u)) & 0xFFULL);\n"
      "    }\n"
      "    _ma0 = (uint64_t)argc; _ma1 = _av_vb;\n"
      "  }\n");
  }
  if (main_direct) {
    if (main_nr == 1u) {
      fputs("  return (int)(dfn_", fp); emit_c_ident(fp, main_nm);
      if (main_np == 2u) fputs("(_ma0, _ma1) & 0xFFu);\n", fp);
      else fputs("() & 0xFFu);\n", fp);
    } else {
      fputs("  dfn_", fp); emit_c_ident(fp, main_nm);
      if (main_np == 2u) fputs("(_ma0, _ma1);\n", fp);
      else fputs("();\n", fp);
      fputs("  return 0;\n", fp);
    }
  } else {
    if (main_np == 2u) {
      fputs("  _margs[0] = c99_bits(C99_PW, _ma0); _margs[1] = c99_bits(C99_PW, _ma1);\n", fp);
    }
    fprintf(fp, "  #ifdef LEM_PTHREADS\n  C99_LOCK(0u);\n  #endif\n");
    fprintf(fp, "  cfn_"); emit_c_ident(fp, main_nm); fprintf(fp, "(_margs, _mrets);\n");
    fprintf(fp,
      "  #ifdef LEM_PTHREADS\n"
      "  { size_t _ti;\n"
      "    C99_UNLOCK();\n"
      "    for (_ti = 1u; _ti < c99_nthreads; _ti++) {\n"
      "      if (c99_threads[_ti].live && !c99_threads[_ti].joined) {\n"
      "        c99_threads[_ti].joined = 1;\n"
      "        pthread_join(c99_threads[_ti].pt, NULL);\n"
      "      }\n"
      "    }\n"
      "  }\n"
      "  #endif\n");
    if (main_nr >= 1u) {
#ifndef LEM_FAST_DRIVER
      if (!pure_native && c99_emit_test_mode == 2) {
        fprintf(fp, "  c99_replay_finish_exited(lem_big_to_u64(_mrets[0].v.en->args[1].v.big) & 0xFFu);\n  return 0;\n");
      } else
#endif
      fprintf(fp, "  return (int)(lem_big_to_u64(_mrets[0].v.en->args[1].v.big) & 0xFFu);\n");
    } else {
#ifndef LEM_FAST_DRIVER
      if (!pure_native && c99_emit_test_mode == 2) {
        fprintf(fp, "  c99_replay_finish_exited(0u);\n  return 0;\n");
      } else
#endif
      fprintf(fp, "  return 0;\n");
    }
  }
  fprintf(fp, "}\n#endif\n");
}

#ifndef LEM_FAST_DRIVER
static int emit_core_to_c99_ex(const char *out_path, LemVal tcfg, LemVal prog, int test_mode) {
  FILE *fp = fopen(out_path, "wb");
  LemVal globals = lem_rec_get(prog, lem_intern_sym("globals"));
  LemVal fns = lem_rec_get(prog, lem_intern_sym("fns"));
  LemVal externs = lem_rec_get(prog, lem_intern_sym("externs"));
  uint64_t pw = lem_big_to_u64(lem_rec_get(tcfg, lem_intern_sym("ptr_width")).v.big);
  LemVal pw_v = lem_mk_u64(pw);
  NativeProgIndex nidx;
  GlobInitPlan *gplans;
  int has_call_ind;
  int prev_mode = c99_emit_test_mode;
  size_t i;
  if (!fp) {
    fprintf(stderr, "lemmy0: cannot open %s for writing\n", out_path);
    return 1;
  }
  c99_emit_test_mode = test_mode;

  fprintf(fp, "/* Generated by lemmy0 (.core -> ISO C99) */\n");
  fprintf(fp, "#if (defined(LEM_PTHREADS) || defined(LEM_FS)) && !defined(_POSIX_C_SOURCE)\n#define _POSIX_C_SOURCE 200809L\n#endif\n");
  fprintf(fp, "#define C99_PW %luULL\n", (unsigned long)pw);
  fprintf(fp, "#ifdef LEM_PTHREADS\n#include <pthread.h>\n#endif\n");
  fprintf(fp, "#if !defined(LEM_CORE_EMBEDDED) && !defined(LEM_EXT_RT)\n#define LEMMY0D_RT_IMPL\n#endif\n");
  fprintf(fp, "#include \"bootstrap/lemmy0d_rt.h\"\n");
  fprintf(fp, "#ifndef LEM_CORE_HDR\n#define LEM_CORE_HDR \"build/lemmyi_gen.h\"\n#endif\n");
  fprintf(fp, "#include LEM_CORE_HDR\n\n");
  fprintf(fp, "#ifndef LEM_PTHREADS\n#include \"bootstrap/lemmy0_core_gc.h\"\n#endif\n");
  fprintf(fp, "#ifdef LEM_FS\n#include \"bootstrap/lemmy0_fs.h\"\n#elif defined(LEM_STDIO)\n#include \"bootstrap/lemmy0_stdio.h\"\n#endif\n");
  emit_demand_stubs(fp);

  fputs(
    "static inline LemVal c99_bits(uint64_t bw, uint64_t u) {\n"
    "  LemVal a[2]; a[0] = lem_mk_u64(bw); a[1] = lem_mk_u64(u);\n"
    "  return lem_mk_enum(lem_intern_sym(\"Val.Bits\"), 2u, a);\n"
    "}\n"
    "typedef void (*C99FnPtr)(const LemVal *, LemVal *);\n"
    "#include \"bootstrap/lemmy0_core_alloc.h\"\n", fp);
  if (test_mode > 0) {
    fputs("#include \"bootstrap/lemmy0_replay.h\"\n", fp);
  }
  fputs("#include \"bootstrap/lemmy0_core_scalar.h\"\n", fp);
  emit_c99_boxed_helpers(fp, 0);
  fputs(
    "#ifdef LEM_PTHREADS\n"
    "static pthread_mutex_t c99_mtx = PTHREAD_MUTEX_INITIALIZER;\n"
    "static size_t c99_cur_tid = 0;\n"
    "#define C99_LOCK(tid_v)   do { pthread_mutex_lock(&c99_mtx); c99_cur_tid = (tid_v); } while (0)\n"
    "#define C99_UNLOCK()      pthread_mutex_unlock(&c99_mtx)\n"
    "typedef struct { const C99FnPtr *fp; uint64_t arg_ptr; uint64_t ret_ptr; pthread_t pt; int live; int joined; } C99Thread;\n"
    "static C99Thread c99_threads[256];\n"
    "static size_t c99_nthreads = 1;\n"
    "static void *c99_thread_entry(void *vp) {\n"
    "  size_t tid = (size_t)(uintptr_t)vp;\n"
    "  LemVal a, r;\n"
    "  C99_LOCK(tid);\n"
    "  a = c99_bits(C99_PW, c99_threads[tid].arg_ptr);\n"
    "  (*c99_threads[tid].fp)(&a, &r);\n"
    "  c99_threads[tid].ret_ptr = lem_big_to_u64(r.v.en->args[1].v.big);\n"
    "  C99_UNLOCK();\n"
    "  return NULL;\n"
    "}\n"
    "#endif\n\n", fp);

  for (i = 0; i < globals.v.seq->len; i++) {
    LemVal g = globals.v.seq->items[i];
    const char *nm = lem_sym_str(lem_rec_get(g, lem_intern_sym("name")).v.sym);
    LemVal ty = lem_rec_get(g, lem_intern_sym("ty"));
    uint64_t sz = lem_big_to_u64(lem_fn_type_size(pw_v, ty).v.big);
    uint64_t al = lem_big_to_u64(lem_fn_type_align(pw_v, ty).v.big);
    uint64_t ao = lem_big_to_u64(lem_rec_get(g, lem_intern_sym("align_opt")).v.big);
    if (ao > al) al = ao;
    if (al < 1u) al = 1u;
    fprintf(fp, "static uint8_t raw_sym_"); emit_c_ident(fp, nm);
    fprintf(fp, "[%luu];\nstatic uint8_t *ptr_sym_", (unsigned long)((sz ? sz : 1u) + al));
    emit_c_ident(fp, nm);
    fprintf(fp, ";\nstatic uint64_t addr_sym_"); emit_c_ident(fp, nm); fprintf(fp, ";\n");
  }

  gplans = (GlobInitPlan *)calloc(globals.v.seq->len ? globals.v.seq->len : 1u, sizeof(GlobInitPlan));
  if (!gplans) exit(2);
  build_global_init_plans(gplans, globals, pw_v);
  emit_global_init_data_tables(fp, globals, gplans);

  for (i = 0; i < fns.v.seq->len; i++) {
    LemVal f = fns.v.seq->items[i];
    const char *nm = lem_sym_str(lem_rec_get(f, lem_intern_sym("name")).v.sym);
    fprintf(fp, "static void cfn_"); emit_c_ident(fp, nm); fprintf(fp, "(const LemVal *_args, LemVal *_rets);\n");
    fprintf(fp, "static const C99FnPtr sym_"); emit_c_ident(fp, nm);
    fprintf(fp, " = cfn_"); emit_c_ident(fp, nm);
    fprintf(fp, ";\nstatic uint64_t addr_sym_"); emit_c_ident(fp, nm); fprintf(fp, ";\n");
  }

  native_index_init(&nidx, prog, pw);
  has_call_ind = prog_uses_indirect_calls(prog);

  fputs("#if !defined(LEM_PTHREADS) && !defined(LEM_BOXED_CORE)\n", fp);
  for (i = 0; i < fns.v.seq->len; i++) {
    LemVal f = fns.v.seq->items[i];
    uint32_t fsym = lem_rec_get(f, lem_intern_sym("name")).v.sym;
    const NativeDeclSlot *slot = native_index_find(&nidx, fsym);
    if (slot && slot->sig_ok) {
      size_t np = lem_rec_get(f, lem_intern_sym("params")).v.seq->len;
      size_t nr = lem_rec_get(f, lem_intern_sym("results")).v.seq->len;
      emit_dfn_proto(fp, slot->native_ok ? "static " : "static inline ", lem_sym_str(fsym), np, nr, 0);
      fputs(";\n", fp);
    }
  }
  fputs("#endif\n", fp);

  emit_extern_wrappers(fp, externs, &nidx, pw, "static ", 0);

  for (i = 0; i < fns.v.seq->len; i++) {
    LemVal f = fns.v.seq->items[i];
    uint32_t fsym = lem_rec_get(f, lem_intern_sym("name")).v.sym;
    const NativeDeclSlot *slot = native_index_find(&nidx, fsym);
    int native = slot ? (int)slot->native_ok : 0;
    int sig_ok = slot ? (int)slot->sig_ok : 0;
    if (native) {
      fputs("#if !defined(LEM_PTHREADS) && !defined(LEM_BOXED_CORE)\n", fp);
      emit_native_function(fp, f, &nidx, pw, 0, 0);
      fputs("#else\n", fp);
    }
    emit_boxed_function(fp, f, "static ", pw, pw_v);
    if (native) {
      fputs("#endif\n", fp);
    } else if (sig_ok) {
      fputs("#if !defined(LEM_PTHREADS) && !defined(LEM_BOXED_CORE)\n", fp);
      emit_dfn_boxed_adapter(fp, "static inline ", f, pw);
      fputs("#endif\n", fp);
    }
  }

  emit_c99_init_and_main(fp, tcfg, prog, &nidx, gplans, has_call_ind, 0, 0u, 0);
  free_global_init_plans(gplans, globals.v.seq->len);
  native_index_free(&nidx);
  fclose(fp);
  c99_emit_test_mode = prev_mode;
  return 0;
}

static int emit_core_to_c99(const char *out_path, LemVal tcfg, LemVal prog) {
  return emit_core_to_c99_ex(out_path, tcfg, prog, 0);
}
#endif /* !LEM_FAST_DRIVER */
#elif LEM_FAST_PART == 10
typedef struct { size_t off; size_t len; } GlobRun;
typedef struct { uint8_t *bytes; size_t sz; GlobRun *runs; size_t nruns; int use_sparse; } GlobInitPlan;
extern LemVal driver_find_main_fn(LemVal fns);
extern void fill_global_init_bytes(uint8_t *buf, size_t buf_sz, LemVal w, LemVal ty, LemVal value, uint64_t base);
extern void emit_global_init_sparse(FILE *fp, const char *name, LemVal w, LemVal ty, LemVal value, uint64_t base);
extern void emit_extern_wrappers(FILE *fp, LemVal externs, const NativeProgIndex *nidx, uint64_t pw, const char *sto, int pure_native);
extern void emit_c99_init_and_main(FILE *fp, LemVal tcfg, LemVal prog, const NativeProgIndex *nidx,
                                   const GlobInitPlan *gplans, int has_call_ind, int sharded, size_t nshards,
                                   int pure_native);
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 7 */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 10
typedef struct {
  size_t idx;
  size_t weight;
} CoreShardItem;

LDRV_API int cmp_core_shard_item_desc(const void *a, const void *b) {
  const CoreShardItem *ia = (const CoreShardItem *)a;
  const CoreShardItem *ib = (const CoreShardItem *)b;
  if (ia->weight != ib->weight) return (ia->weight > ib->weight) ? -1 : 1;
  return (ia->idx < ib->idx) ? -1 : (ia->idx > ib->idx ? 1 : 0);
}

static size_t fn_instr_weight(LemVal f) {
  LemVal blks = lem_rec_get(f, lem_intern_sym("blocks"));
  size_t j, w = 4u;
  for (j = 0; j < blks.v.seq->len; j++) {
    w += 2u + lem_rec_get(blks.v.seq->items[j], lem_intern_sym("instrs")).v.seq->len;
  }
  return w;
}

static void emit_shard_globals(FILE *fs, size_t shard_id, LemVal globals,
                               const size_t *glob_shard_map, LemVal pw_v) {
  typedef struct {
    size_t gidx;
    size_t off;
    size_t sz;
    size_t al;
    int wr;
    int kind; /* 0=gslab (init data), 1=zslab (bss), 2=raw (large/high-align) */
  } SlabEntry;
  size_t ng = globals.v.seq->len, i, k, nown = 0;
  SlabEntry *ents = NULL;
  uint8_t *gslab = NULL;
  size_t gtot = 0, gcap = 0, last_nz = 0, ztot = 0, ngslab = 0, nzslab = 0;

  for (i = 0; i < ng; i++) if (glob_shard_map[i] == shard_id) nown++;
  if (nown == 0u) {
    fprintf(fs, "void c99_init_gaddr_%lu(void) {}\nvoid c99_init_greloc_%lu(void) {}\n",
            (unsigned long)shard_id, (unsigned long)shard_id);
    return;
  }
  ents = (SlabEntry *)calloc(nown, sizeof(SlabEntry));
  if (!ents) exit(2);

  {
    size_t ei = 0;
    for (i = 0; i < ng; i++) {
      LemVal g, ty, iv;
      uint64_t sz, al, ao;
      const char *nm;
      if (glob_shard_map[i] != shard_id) continue;
      g = globals.v.seq->items[i];
      nm = lem_sym_str(lem_rec_get(g, lem_intern_sym("name")).v.sym);
      ty = lem_rec_get(g, lem_intern_sym("ty"));
      iv = lem_rec_get(g, lem_intern_sym("init_val"));
      sz = lem_big_to_u64(lem_fn_type_size(pw_v, ty).v.big);
      al = lem_big_to_u64(lem_fn_type_align(pw_v, ty).v.big);
      ao = lem_big_to_u64(lem_rec_get(g, lem_intern_sym("align_opt")).v.big);
      if (ao > al) al = ao;
      if (al < 1u) al = 1u;

      fputs("uint64_t addr_sym_", fs); emit_c_ident(fs, nm); fputs(";\n", fs);
      ents[ei].gidx = i;
      ents[ei].sz = (size_t)sz;
      ents[ei].al = (size_t)al;
      ents[ei].wr = lem_rec_get(g, lem_intern_sym("writable")).v.b;

      if (al <= 8u && sz <= 4u * 1024u * 1024u) {
        uint8_t *tmp = sz ? (uint8_t *)calloc((size_t)sz, 1u) : NULL;
        int has_nz = 0;
        if (sz && !tmp) exit(2);
        if (sz) {
          fill_global_init_bytes(tmp, (size_t)sz, pw_v, ty, iv, 0u);
          for (k = 0; k < (size_t)sz; k++) if (tmp[k] != 0u) { has_nz = 1; break; }
        }
        if (has_nz) {
          size_t off = (gtot + (size_t)al - 1u) & ~((size_t)al - 1u);
          size_t end = off + (size_t)(sz ? sz : 1u) + 1u;
          if (end > gcap) {
            size_t nc = gcap ? gcap * 2u : 4096u;
            while (nc < end) nc *= 2u;
            gslab = (uint8_t *)realloc(gslab, nc);
            if (!gslab) exit(2);
            memset(gslab + gcap, 0, nc - gcap);
            gcap = nc;
          }
          memcpy(gslab + off, tmp, (size_t)sz);
          for (k = 0; k < (size_t)sz; k++) if (tmp[k] != 0u && off + k + 1u > last_nz) last_nz = off + k + 1u;
          ents[ei].off = off;
          ents[ei].kind = 0;
          gtot = end;
          ngslab++;
        } else {
          size_t off = (ztot + (size_t)al - 1u) & ~((size_t)al - 1u);
          ents[ei].off = off;
          ents[ei].kind = 1;
          ztot = off + (size_t)(sz ? sz : 1u) + 1u;
          nzslab++;
        }
        free(tmp);
      } else {
        ents[ei].kind = 2;
        fprintf(fs, "static uint8_t raw_sym_"); emit_c_ident(fs, nm);
        fprintf(fs, "[%luu];\nstatic uint8_t *ptr_sym_", (unsigned long)((sz ? sz : 1u) + al));
        emit_c_ident(fs, nm); fputs(";\n", fs);
      }
      ei++;
    }
  }

  if (ngslab > 0u) {
    if (last_nz > 256u) {
      fprintf(fs, "static union { uint64_t _al; uint8_t b[%luu]; } c99_gslab_%lu;\n",
              (unsigned long)gtot, (unsigned long)shard_id);
    } else {
      fprintf(fs, "static union { uint64_t _al; uint8_t b[%luu]; } c99_gslab_%lu = { .b = {",
              (unsigned long)gtot, (unsigned long)shard_id);
      for (k = 0; k < last_nz; k++) {
        if ((k & 15u) == 0u) fputs(k ? ",\n  " : "\n  ", fs);
        else fputs(",", fs);
        fprintf(fs, "%u", (unsigned)gslab[k]);
      }
      fputs("\n} };\n", fs);
    }
    fprintf(fs, "static const struct { uint64_t *slot; size_t off, sz, al; int wr; } c99_gdesc_%lu[%luu] = {\n",
            (unsigned long)shard_id, (unsigned long)ngslab);
    for (i = 0; i < nown; i++) {
      if (ents[i].kind != 0) continue;
      const char *nm = lem_sym_str(lem_rec_get(globals.v.seq->items[ents[i].gidx], lem_intern_sym("name")).v.sym);
      fputs("  { &addr_sym_", fs); emit_c_ident(fs, nm);
      fprintf(fs, ", %luu, %luu, %luu, %d },\n", (unsigned long)ents[i].off,
              (unsigned long)ents[i].sz, (unsigned long)ents[i].al, ents[i].wr);
    }
    fputs("};\n", fs);
  }
  if (nzslab > 0u) {
    fprintf(fs, "static union { uint64_t _al; uint8_t b[%luu]; } c99_zslab_%lu;\n",
            (unsigned long)ztot, (unsigned long)shard_id);
    fprintf(fs, "static const struct { uint64_t *slot; size_t off, sz, al; int wr; } c99_zdesc_%lu[%luu] = {\n",
            (unsigned long)shard_id, (unsigned long)nzslab);
    for (i = 0; i < nown; i++) {
      if (ents[i].kind != 1) continue;
      const char *nm = lem_sym_str(lem_rec_get(globals.v.seq->items[ents[i].gidx], lem_intern_sym("name")).v.sym);
      fputs("  { &addr_sym_", fs); emit_c_ident(fs, nm);
      fprintf(fs, ", %luu, %luu, %luu, %d },\n", (unsigned long)ents[i].off,
              (unsigned long)ents[i].sz, (unsigned long)ents[i].al, ents[i].wr);
    }
    fputs("};\n", fs);
  }

  fprintf(fs, "void c99_init_gaddr_%lu(void) {\n", (unsigned long)shard_id);
  if (ngslab > 0u) {
    if (last_nz > 256u) {
      size_t pos = 0u;
      while (pos < last_nz) {
        size_t start, lit_chars = 0u;
        while (pos < last_nz && gslab[pos] == 0u) pos++;
        if (pos >= last_nz) break;
        start = pos;
        fprintf(fs, "  memcpy(c99_gslab_%lu.b + %luu, \"", (unsigned long)shard_id, (unsigned long)start);
        while (pos < last_nz && lit_chars < 3400u) {
          unsigned char c = gslab[pos];
          if (c == 0u) {
            size_t zr = 0u;
            while (pos + zr < last_nz && gslab[pos + zr] == 0u && zr < 32u) zr++;
            if (zr >= 32u) break;
          }
          if (c >= 32u && c <= 126u && c != '"' && c != '\\' && c != '?') {
            fputc((int)c, fs);
            lit_chars += 1u;
          } else {
            fprintf(fs, "\\%03o", (unsigned)c);
            lit_chars += 4u;
          }
          pos++;
        }
        fprintf(fs, "\", %luu);\n", (unsigned long)(pos - start));
      }
    }
    fprintf(fs, "  { size_t _i; for (_i = 0u; _i < %luu; _i++) {\n", (unsigned long)ngslab);
    fprintf(fs, "      uint8_t *_p = c99_gslab_%lu.b + c99_gdesc_%lu[_i].off;\n",
            (unsigned long)shard_id, (unsigned long)shard_id);
    fprintf(fs, "      uint64_t _a = c99_next_addr((const void *)_p, c99_gdesc_%lu[_i].sz, c99_gdesc_%lu[_i].al);\n",
            (unsigned long)shard_id, (unsigned long)shard_id);
    fprintf(fs, "      *c99_gdesc_%lu[_i].slot = _a;\n", (unsigned long)shard_id);
    fprintf(fs, "      c99_reg_alloc(_a, _p, c99_gdesc_%lu[_i].sz, NULL, c99_gdesc_%lu[_i].wr, 0);\n",
            (unsigned long)shard_id, (unsigned long)shard_id);
    fputs("  } }\n", fs);
  }
  if (nzslab > 0u) {
    fprintf(fs, "  { size_t _i; for (_i = 0u; _i < %luu; _i++) {\n", (unsigned long)nzslab);
    fprintf(fs, "      uint8_t *_p = c99_zslab_%lu.b + c99_zdesc_%lu[_i].off;\n",
            (unsigned long)shard_id, (unsigned long)shard_id);
    fprintf(fs, "      uint64_t _a = c99_next_addr((const void *)_p, c99_zdesc_%lu[_i].sz, c99_zdesc_%lu[_i].al);\n",
            (unsigned long)shard_id, (unsigned long)shard_id);
    fprintf(fs, "      *c99_zdesc_%lu[_i].slot = _a;\n", (unsigned long)shard_id);
    fprintf(fs, "      c99_reg_alloc(_a, _p, c99_zdesc_%lu[_i].sz, NULL, c99_zdesc_%lu[_i].wr, 0);\n",
            (unsigned long)shard_id, (unsigned long)shard_id);
    fputs("  } }\n", fs);
  }
  for (i = 0; i < nown; i++) {
    LemVal g, ty, iv;
    const char *nm;
    if (ents[i].kind != 2) continue;
    g = globals.v.seq->items[ents[i].gidx];
    nm = lem_sym_str(lem_rec_get(g, lem_intern_sym("name")).v.sym);
    ty = lem_rec_get(g, lem_intern_sym("ty"));
    iv = lem_rec_get(g, lem_intern_sym("init_val"));
    fprintf(fs, "  ptr_sym_"); emit_c_ident(fs, nm);
    fprintf(fs, " = (uint8_t *)(((uintptr_t)raw_sym_"); emit_c_ident(fs, nm);
    fprintf(fs, " + %luu) & ~(uintptr_t)%luu);\n", (unsigned long)(ents[i].al - 1u), (unsigned long)(ents[i].al - 1u));
    fprintf(fs, "  addr_sym_"); emit_c_ident(fs, nm);
    fprintf(fs, " = c99_next_addr((const void *)ptr_sym_"); emit_c_ident(fs, nm);
    fprintf(fs, ", %luu, %luu);\n", (unsigned long)ents[i].sz, (unsigned long)ents[i].al);
    fprintf(fs, "  c99_reg_alloc(addr_sym_"); emit_c_ident(fs, nm);
    fprintf(fs, ", ptr_sym_"); emit_c_ident(fs, nm);
    fprintf(fs, ", %luu, NULL, %d, 0);\n", (unsigned long)ents[i].sz, ents[i].wr);
    emit_global_init_sparse(fs, nm, pw_v, ty, iv, 0u);
  }
  fputs("}\n", fs);

  fprintf(fs, "void c99_init_greloc_%lu(void) {\n", (unsigned long)shard_id);
  for (i = 0; i < nown; i++) {
    LemVal g = globals.v.seq->items[ents[i].gidx];
    LemVal srefs = lem_rec_get(g, lem_intern_sym("sym_refs"));
    const char *nm = lem_sym_str(lem_rec_get(g, lem_intern_sym("name")).v.sym);
    size_t j;
    for (j = 0; j < srefs.v.seq->len; j++) {
      LemVal pr = srefs.v.seq->items[j];
      uint64_t off = lem_big_to_u64(lem_tuple_proj(pr, 1).v.big);
      const char *tsym = lem_sym_str(lem_tuple_proj(pr, 2).v.sym);
      fputs("  { uint64_t _p = addr_sym_", fs); emit_c_ident(fs, tsym);
      fputs("; uint8_t *_dst = ", fs);
      if (ents[i].kind == 0) fprintf(fs, "c99_gslab_%lu.b + %luu", (unsigned long)shard_id, (unsigned long)ents[i].off);
      else if (ents[i].kind == 1) fprintf(fs, "c99_zslab_%lu.b + %luu", (unsigned long)shard_id, (unsigned long)ents[i].off);
      else { fputs("ptr_sym_", fs); emit_c_ident(fs, nm); }
      fprintf(fs, "; size_t _bi; for (_bi = 0; _bi < (size_t)(C99_PW / 8ULL); _bi++) _dst[%luu + _bi] = (uint8_t)((_p >> (_bi * 8u)) & 0xFFULL); }\n",
              (unsigned long)off);
    }
  }
  fputs("}\n", fs);

  free(gslab);
  free(ents);
}

typedef struct {
  uint32_t *keys; /* stored as sym_id + 1 */
  size_t cap;
  uint32_t *list;
  size_t len;
  size_t lcap;
} SymSet;

static void symset_add(SymSet *ss, uint32_t sym) {
  size_t pos, mask;
  uint32_t kp1 = sym + 1u;
  if (ss->len * 2u + 4u >= ss->cap) {
    size_t nc = ss->cap ? ss->cap * 2u : 64u, i;
    uint32_t *nk = (uint32_t *)calloc(nc, sizeof(uint32_t));
    if (!nk) exit(2);
    for (i = 0; i < ss->cap; i++) {
      if (ss->keys[i]) {
        size_t p = ((size_t)(ss->keys[i] - 1u) * 2654435761u) & (nc - 1u);
        while (nk[p]) p = (p + 1u) & (nc - 1u);
        nk[p] = ss->keys[i];
      }
    }
    free(ss->keys);
    ss->keys = nk;
    ss->cap = nc;
  }
  mask = ss->cap - 1u;
  pos = ((size_t)sym * 2654435761u) & mask;
  while (ss->keys[pos]) {
    if (ss->keys[pos] == kp1) return;
    pos = (pos + 1u) & mask;
  }
  ss->keys[pos] = kp1;
  if (ss->len == ss->lcap) {
    ss->lcap = ss->lcap ? ss->lcap * 2u : 64u;
    ss->list = (uint32_t *)realloc(ss->list, ss->lcap * sizeof(uint32_t));
    if (!ss->list) exit(2);
  }
  ss->list[ss->len++] = sym;
}

static void symset_free(SymSet *ss) {
  free(ss->keys); free(ss->list);
  memset(ss, 0, sizeof(*ss));
}

static void collect_fn_refs(LemVal v, uint32_t sym_op_sym, uint32_t sym_in_addr,
                            uint32_t sym_in_call, uint32_t sym_t_become,
                            SymSet *addrs, SymSet *calls) {
  size_t i;
  if (v.tag == LEM_ENUM) {
    uint32_t vs = v.v.en->var_sym;
    if (vs == sym_op_sym && v.v.en->nargs >= 1u) {
      symset_add(addrs, v.v.en->args[0].v.sym);
      return;
    }
    if (vs == sym_in_addr && v.v.en->nargs >= 2u) {
      symset_add(addrs, v.v.en->args[1].v.sym);
      return;
    }
    if (vs == sym_in_call && v.v.en->nargs >= 3u) {
      symset_add(calls, v.v.en->args[1].v.sym);
      collect_fn_refs(v.v.en->args[2], sym_op_sym, sym_in_addr, sym_in_call, sym_t_become, addrs, calls);
      return;
    }
    if (vs == sym_t_become && v.v.en->nargs >= 2u) {
      symset_add(calls, v.v.en->args[0].v.sym);
      collect_fn_refs(v.v.en->args[1], sym_op_sym, sym_in_addr, sym_in_call, sym_t_become, addrs, calls);
      return;
    }
    for (i = 0; i < v.v.en->nargs; i++)
      collect_fn_refs(v.v.en->args[i], sym_op_sym, sym_in_addr, sym_in_call, sym_t_become, addrs, calls);
  } else if (v.tag == LEM_LIST || v.tag == LEM_TUPLE) {
    for (i = 0; i < v.v.seq->len; i++)
      collect_fn_refs(v.v.seq->items[i], sym_op_sym, sym_in_addr, sym_in_call, sym_t_become, addrs, calls);
  } else if (v.tag == LEM_REC) {
    for (i = 0; i < v.v.rec->nfields; i++)
      collect_fn_refs(v.v.rec->fvals[i], sym_op_sym, sym_in_addr, sym_in_call, sym_t_become, addrs, calls);
  }
}

LDRV_API void emit_shard_common_h(const char *out_dir, uint64_t pw, int pure_native) {
  char path[1024];
  FILE *fh;
  snprintf(path, sizeof(path), "%s/common.h", out_dir);
  fh = fopen(path, "wb");
  if (!fh) { fprintf(stderr, "lemmy0: cannot write %s\n", path); exit(1); }
  if (pure_native) {
    fprintf(fh, "/* Generated by lemmy0 (pure-native sharded ISO C99 common header) */\n");
    fprintf(fh, "#ifndef LEM_SHARD_COMMON_H\n#define LEM_SHARD_COMMON_H\n");
    fprintf(fh, "#if (defined(LEM_PTHREADS) || defined(LEM_FS)) && !defined(_POSIX_C_SOURCE)\n#define _POSIX_C_SOURCE 200809L\n#endif\n");
    fprintf(fh, "#define C99_PW %luULL\n", (unsigned long)pw);
    fputs(
      "#define LEM_CORE_SHARDED\n"
      "#define LEM_PURE_NATIVE\n"
      "#include <stdint.h>\n"
      "#include <stddef.h>\n"
      "#include <string.h>\n"
      "#ifdef LEM_CORE_SHARD_IMPL\n"
      "#include <stdio.h>\n"
      "#include <stdlib.h>\n"
      "#ifdef LEM_FS\n"
      "#include \"bootstrap/lemmy0_fs.h\"\n"
      "#elif defined(LEM_STDIO)\n"
      "#include \"bootstrap/lemmy0_stdio.h\"\n"
      "#endif\n"
      "#include \"bootstrap/lemmy0_core_alloc.h\"\n"
      "#include \"bootstrap/lemmy0_core_scalar.h\"\n"
      "#else\n"
      "#if (defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__) || \\\n"
      "    defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(__aarch64__)\n"
      "#define C99_HOST_LE 1\n"
      "#else\n"
      "#define C99_HOST_LE 0\n"
      "#endif\n"
      "typedef struct C99StackChunk { struct C99StackChunk *next; uint8_t *data; size_t capacity, used; } C99StackChunk;\n"
      "typedef struct { C99StackChunk *chunk; size_t used, entries; } C99StackMark;\n"
      "extern C99StackChunk *c99_stack_current;\n"
      "extern uint64_t c99_stack_alloc(uint64_t size, uint64_t align);\n"
      "extern uint64_t c99_native_bin(unsigned op, uint64_t width, uint64_t x, uint64_t y);\n"
      "extern uint64_t c99_native_bswap(uint64_t width, uint64_t x);\n"
      "extern void c99_trap(int code);\n"
      "extern uint64_t c99_next_addr_fn(const void *p, size_t sz, size_t al);\n"
      "extern void c99_reg_alloc_fn(uint64_t base, uint8_t *ptr, size_t size, void *raw, int writable, int is_mapped);\n"
      "#define c99_next_addr c99_next_addr_fn\n"
      "#define c99_reg_alloc c99_reg_alloc_fn\n"
      "#if defined(LEM_FAST_MEM) && !defined(LEM_PTHREADS) && C99_HOST_LE && (C99_PW == 64ULL)\n"
      "#define C99_LMARK_DECL\n"
      "#define C99_LRESTORE_STMT\n"
      "#define C99_LALLOC(arr, sz, al) ((uint64_t)(uintptr_t)(arr))\n"
      "#define C99_LRET1(v) return (v)\n"
      "static inline C99StackMark c99_stack_mark(void) {\n"
      "  C99StackMark m; m.chunk = c99_stack_current; m.used = m.chunk ? m.chunk->used : 0u; m.entries = 0u; return m;\n"
      "}\n"
      "static inline void c99_stack_restore(C99StackMark m) {\n"
      "  c99_stack_current = m.chunk; if (m.chunk) m.chunk->used = m.used;\n"
      "}\n"
      "static inline uint64_t c99_ld64_f(uint64_t a) { uint64_t v; memcpy(&v, (const void *)(uintptr_t)a, 8u); return v; }\n"
      "static inline uint64_t c99_ld32_f(uint64_t a) { uint32_t v; memcpy(&v, (const void *)(uintptr_t)a, 4u); return (uint64_t)v; }\n"
      "static inline uint64_t c99_ld16_f(uint64_t a) { uint16_t v; memcpy(&v, (const void *)(uintptr_t)a, 2u); return (uint64_t)v; }\n"
      "static inline uint64_t c99_ld8_f(uint64_t a)  { return (uint64_t)*(const uint8_t *)(uintptr_t)a; }\n"
      "static inline void c99_st64_f(uint64_t a, uint64_t v) { memcpy((void *)(uintptr_t)a, &v, 8u); }\n"
      "static inline void c99_st32_f(uint64_t a, uint64_t v) { uint32_t x = (uint32_t)v; memcpy((void *)(uintptr_t)a, &x, 4u); }\n"
      "static inline void c99_st16_f(uint64_t a, uint64_t v) { uint16_t x = (uint16_t)v; memcpy((void *)(uintptr_t)a, &x, 2u); }\n"
      "static inline void c99_st8_f(uint64_t a, uint64_t v)  { *(uint8_t *)(uintptr_t)a = (uint8_t)v; }\n"
      "#define c99_ld64(a, al) c99_ld64_f(a)\n"
      "#define c99_ld32(a, al) c99_ld32_f(a)\n"
      "#define c99_ld16(a, al) c99_ld16_f(a)\n"
      "#define c99_ld8(a, al)  c99_ld8_f(a)\n"
      "#define c99_st64(a, al, v) c99_st64_f((a), (v))\n"
      "#define c99_st32(a, al, v) c99_st32_f((a), (v))\n"
      "#define c99_st16(a, al, v) c99_st16_f((a), (v))\n"
      "#define c99_st8(a, al, v)  c99_st8_f((a), (v))\n"
      "static inline uint64_t c99_native_load(uint64_t a, uint64_t w, uint64_t al) {\n"
      "  uint64_t v = 0; (void)al; memcpy(&v, (const void *)(uintptr_t)a, (size_t)((w + 7u) / 8u));\n"
      "  return w == 64u ? v : (v & ((UINT64_C(1) << w) - 1u));\n"
      "}\n"
      "static inline void c99_native_store(uint64_t a, uint64_t w, uint64_t al, uint64_t v) {\n"
      "  uint64_t b = w == 64u ? v : (v & ((UINT64_C(1) << w) - 1u)); (void)al;\n"
      "  memcpy((void *)(uintptr_t)a, &b, (size_t)((w + 7u) / 8u));\n"
      "}\n"
      "static inline void c99_native_copy(uint64_t d, uint64_t s, uint64_t n) {\n"
      "  if (n) memcpy((void *)(uintptr_t)d, (const void *)(uintptr_t)s, (size_t)n);\n"
      "}\n"
      "static inline void c99_native_fill(uint64_t d, uint64_t b, uint64_t n) {\n"
      "  if (n) memset((void *)(uintptr_t)d, (int)(b & 255u), (size_t)n);\n"
      "}\n", fh);
    fputs(
      "#else\n"
      "#define C99_LMARK_DECL C99StackMark stack_mark = c99_stack_mark();\n"
      "#define C99_LRESTORE_STMT c99_stack_restore(stack_mark);\n"
      "#define C99_LALLOC(arr, sz, al) ((void)(arr), c99_stack_alloc((sz), (al)))\n"
      "#define C99_LRET1(v) do { uint64_t _rv = (v); c99_stack_restore(stack_mark); return _rv; } while (0)\n"
      "extern C99StackMark c99_stack_mark_fn(void);\n"
      "extern void c99_stack_restore_fn(C99StackMark m);\n"
      "extern uint64_t c99_native_load_fn(uint64_t a, uint64_t w, uint64_t al);\n"
      "extern void c99_native_store_fn(uint64_t a, uint64_t w, uint64_t al, uint64_t v);\n"
      "extern void c99_native_copy_fn(uint64_t d, uint64_t s, uint64_t n);\n"
      "extern void c99_native_fill_fn(uint64_t d, uint64_t b, uint64_t n);\n"
      "#define c99_stack_mark c99_stack_mark_fn\n"
      "#define c99_stack_restore c99_stack_restore_fn\n"
      "#define c99_native_load c99_native_load_fn\n"
      "#define c99_native_store c99_native_store_fn\n"
      "#define c99_native_copy c99_native_copy_fn\n"
      "#define c99_native_fill c99_native_fill_fn\n"
      "static inline uint64_t c99_ld64(uint64_t a, uint64_t al) { return c99_native_load_fn(a, 64u, al); }\n"
      "static inline uint64_t c99_ld32(uint64_t a, uint64_t al) { return c99_native_load_fn(a, 32u, al); }\n"
      "static inline uint64_t c99_ld16(uint64_t a, uint64_t al) { return c99_native_load_fn(a, 16u, al); }\n"
      "static inline uint64_t c99_ld8(uint64_t a, uint64_t al)  { return c99_native_load_fn(a, 8u, al); }\n"
      "static inline void c99_st64(uint64_t a, uint64_t al, uint64_t v) { c99_native_store_fn(a, 64u, al, v); }\n"
      "static inline void c99_st32(uint64_t a, uint64_t al, uint64_t v) { c99_native_store_fn(a, 32u, al, v); }\n"
      "static inline void c99_st16(uint64_t a, uint64_t al, uint64_t v) { c99_native_store_fn(a, 16u, al, v); }\n"
      "static inline void c99_st8(uint64_t a, uint64_t al, uint64_t v)  { c99_native_store_fn(a, 8u, al, v); }\n"
      "#endif\n"
      "static inline uint64_t c99_native_cmp(unsigned op, uint64_t width, uint64_t x, uint64_t y) {\n"
      "  if (op >= 6u) { uint64_t sign = UINT64_C(1) << (width - 1u); x ^= sign; y ^= sign; op -= 4u; }\n"
      "  if (op == 0u) return (uint64_t)(x == y);\n"
      "  if (op == 1u) return (uint64_t)(x != y);\n"
      "  if (op == 2u) return (uint64_t)(x < y);\n"
      "  if (op == 3u) return (uint64_t)(x <= y);\n"
      "  if (op == 4u) return (uint64_t)(x > y);\n"
      "  return (uint64_t)(x >= y);\n"
      "}\n"
      "#endif\n#endif\n", fh);
    fclose(fh);
    return;
  }
#ifdef LEM_FAST_DRIVER
  fprintf(stderr, "lemmy0-fast: non-pure-native common.h requires lemmy0\n");
  fclose(fh);
  exit(1);
#else
  fprintf(fh, "/* Generated by lemmy0 (sharded ISO C99 common header) */\n");
  fprintf(fh, "#ifndef LEM_SHARD_COMMON_H\n#define LEM_SHARD_COMMON_H\n");
  fprintf(fh, "#if (defined(LEM_PTHREADS) || defined(LEM_FS)) && !defined(_POSIX_C_SOURCE)\n#define _POSIX_C_SOURCE 200809L\n#endif\n");
  fprintf(fh, "#define C99_PW %luULL\n", (unsigned long)pw);
  fprintf(fh, "#define LEM_CORE_SHARDED\n");
  fprintf(fh, "#include \"bootstrap/lemmy0d_rt.h\"\n");
  fprintf(fh, "#ifdef LEM_CORE_NEED_BOXED\n");
  fprintf(fh, "#ifndef LEM_CORE_HDR\n#define LEM_CORE_HDR \"build/lemmyi_gen.h\"\n#endif\n");
  fprintf(fh, "#include LEM_CORE_HDR\n");
  fprintf(fh, "#ifndef LEM_PTHREADS\n#include \"bootstrap/lemmy0_core_gc.h\"\n#endif\n");
  fprintf(fh, "#ifdef LEM_FS\n#include \"bootstrap/lemmy0_fs.h\"\n#elif defined(LEM_STDIO)\n#include \"bootstrap/lemmy0_stdio.h\"\n#endif\n");
  fprintf(fh, "#endif\n");
  fputs(
    "static inline LemVal c99_bits(uint64_t bw, uint64_t u) {\n"
    "  LemVal a[2]; a[0] = lem_mk_u64(bw); a[1] = lem_mk_u64(u);\n"
    "  return lem_mk_enum(lem_intern_sym(\"Val.Bits\"), 2u, a);\n"
    "}\n"
    "typedef void (*C99FnPtr)(const LemVal *, LemVal *);\n"
    "#include \"bootstrap/lemmy0_core_alloc.h\"\n"
    "#include \"bootstrap/lemmy0_core_scalar.h\"\n"
    "#ifdef LEM_CORE_NEED_BOXED\n", fh);
  emit_c99_boxed_helpers(fh, 1);
  fputs("#endif\n#endif\n", fh);
  fclose(fh);
#endif /* !LEM_FAST_DRIVER */
}

LDRV_API int emit_core_sharded_subset(const char *out_dir, size_t nshards,
                                    LemVal tcfg, LemVal prog,
                                    const size_t *fn_shard_map,
                                    const size_t *glob_shard_map,
                                    const uint8_t *emit_shard_mask,
                                    int emit_common_and_rt,
                                    int has_call_ind,
                                    int pure_native,
                                    int skip_common_h) {
  LemVal globals = lem_rec_get(prog, lem_intern_sym("globals"));
  LemVal fns = lem_rec_get(prog, lem_intern_sym("fns"));
  LemVal externs = lem_rec_get(prog, lem_intern_sym("externs"));
  uint64_t pw = lem_big_to_u64(lem_rec_get(tcfg, lem_intern_sym("ptr_width")).v.big);
  LemVal pw_v = lem_mk_u64(pw);
  NativeProgIndex nidx;
  size_t nf = fns.v.seq->len, ng = globals.v.seq->len, i, s;
  size_t *own_map = NULL, *own_gmap = NULL;
  uint32_t sym_op_sym = lem_intern_sym("Operand.Sym");
  uint32_t sym_in_addr = lem_intern_sym("Instr.Addr");
  uint32_t sym_in_call = lem_intern_sym("Instr.Call");
  uint32_t sym_t_become = lem_intern_sym("Term.Become");
  char path[1024];

  native_index_init(&nidx, prog, pw);

  if (!fn_shard_map) {
    CoreShardItem *items = (CoreShardItem *)malloc((nf ? nf : 1u) * sizeof(CoreShardItem));
    size_t *loads = (size_t *)calloc(nshards, sizeof(size_t));
    own_map = (size_t *)calloc(nf ? nf : 1u, sizeof(size_t));
    if (!items || !loads || !own_map) exit(2);
    for (i = 0; i < nf; i++) {
      items[i].idx = i;
      items[i].weight = fn_instr_weight(fns.v.seq->items[i]);
    }
    if (nf > 1u) qsort(items, nf, sizeof(CoreShardItem), cmp_core_shard_item_desc);
    for (i = 0; i < nf; i++) {
      size_t best = 0u;
      for (s = 1u; s < nshards; s++) if (loads[s] < loads[best]) best = s;
      loads[best] += items[i].weight;
      own_map[items[i].idx] = best;
    }
    free(items);
    free(loads);
    fn_shard_map = own_map;
  }

  if (!glob_shard_map) {
    own_gmap = (size_t *)calloc(ng ? ng : 1u, sizeof(size_t));
    if (!own_gmap) exit(2);
    for (i = 0; i < ng; i++) own_gmap[i] = i % nshards;
    glob_shard_map = own_gmap;
  }

  if (pure_native) {
    /* Verify every owned function is genuinely native scalar, and main is direct */
    for (i = 0; i < nf; i++) {
      if (emit_shard_mask && !emit_shard_mask[fn_shard_map[i]]) continue;
      if (!native_index_is_native(&nidx, lem_rec_get(fns.v.seq->items[i], lem_intern_sym("name")).v.sym)) {
        free(own_map); free(own_gmap); native_index_free(&nidx);
        return 42;
      }
    }
    if (emit_common_and_rt) {
      LemVal mo = driver_find_main_fn(fns);
      if (strcmp(lem_sym_str(mo.v.en->var_sym), "some") != 0) {
        free(own_map); free(own_gmap); native_index_free(&nidx);
        return 42;
      } else {
        LemVal mf = mo.v.en->args[0];
        const NativeDeclSlot *ms = native_index_find(&nidx, lem_rec_get(mf, lem_intern_sym("name")).v.sym);
        if (!ms || !ms->sig_ok || lem_rec_get(mf, lem_intern_sym("results")).v.seq->len > 1u) {
          free(own_map); free(own_gmap); native_index_free(&nidx);
          return 42;
        }
      }
      for (i = 0; i < externs.v.seq->len; i++) {
        const NativeDeclSlot *es = native_index_find(&nidx, lem_rec_get(externs.v.seq->items[i], lem_intern_sym("name")).v.sym);
        if (!es || !es->sig_ok) {
          free(own_map); free(own_gmap); native_index_free(&nidx);
          return 42;
        }
      }
    }
  }

  if (emit_common_and_rt) {
    FILE *fr;
    LemVal main_opt;
    if (!skip_common_h) emit_shard_common_h(out_dir, pw, pure_native);

    snprintf(path, sizeof(path), "%s/rt.c", out_dir);
    fr = fopen(path, "wb");
    if (!fr) { fprintf(stderr, "lemmy0: cannot write %s\n", path); exit(1); }
    fputs("/* Generated by lemmy0 (sharded runtime & program init) */\n", fr);
    if (!pure_native) {
      fputs("#if !defined(LEM_CORE_EMBEDDED) && !defined(LEM_EXT_RT)\n#define LEMMY0D_RT_IMPL\n#endif\n", fr);
      fputs("#define LEM_CORE_SHARD_IMPL\n#define LEM_CORE_NEED_BOXED\n", fr);
    } else {
      fputs("#define LEM_CORE_SHARD_IMPL\n", fr);
    }
    fputs("#include \"common.h\"\n\n", fr);
#ifndef LEM_FAST_DRIVER
    if (!pure_native) emit_demand_stubs(fr);
#endif

    for (s = 0; s < nshards; s++) {
      fprintf(fr, "extern void c99_init_gaddr_%lu(void);\nextern void c99_init_greloc_%lu(void);\n",
              (unsigned long)s, (unsigned long)s);
    }
    if (!pure_native) {
      for (i = 0; i < nf; i++) {
        const char *nm = lem_sym_str(lem_rec_get(fns.v.seq->items[i], lem_intern_sym("name")).v.sym);
        fputs("extern void cfn_", fr); emit_c_ident(fr, nm); fputs("(const LemVal *, LemVal *);\n", fr);
        fputs("static const C99FnPtr sym_", fr); emit_c_ident(fr, nm);
        fputs(" = cfn_", fr); emit_c_ident(fr, nm);
        fputs(";\nuint64_t addr_sym_", fr); emit_c_ident(fr, nm); fputs(";\n", fr);
      }
    }
    main_opt = driver_find_main_fn(fns);
    if (strcmp(lem_sym_str(main_opt.v.en->var_sym), "some") == 0) {
      LemVal mf = main_opt.v.en->args[0];
      uint32_t msym = lem_rec_get(mf, lem_intern_sym("name")).v.sym;
      const NativeDeclSlot *ms = native_index_find(&nidx, msym);
      if (ms && ms->sig_ok) {
        emit_dfn_proto(fr, "extern ", lem_sym_str(msym),
                       lem_rec_get(mf, lem_intern_sym("params")).v.seq->len,
                       lem_rec_get(mf, lem_intern_sym("results")).v.seq->len, 0);
        fputs(";\n", fr);
      }
    }
    emit_extern_wrappers(fr, externs, &nidx, pw, "", pure_native);
    emit_c99_init_and_main(fr, tcfg, prog, &nidx, NULL, has_call_ind, 1, nshards, pure_native);
    fclose(fr);
  }

  for (s = 0; s < nshards; s++) {
    FILE *fs;
    int need_boxed = 0;
    SymSet addrs, calls;
    if (emit_shard_mask && !emit_shard_mask[s]) continue;
    memset(&addrs, 0, sizeof(addrs));
    memset(&calls, 0, sizeof(calls));
    for (i = 0; i < nf; i++) {
      LemVal f;
      if (fn_shard_map[i] != s) continue;
      f = fns.v.seq->items[i];
      if (!native_index_is_native(&nidx, lem_rec_get(f, lem_intern_sym("name")).v.sym))
        need_boxed = 1;
      collect_fn_refs(lem_rec_get(f, lem_intern_sym("blocks")),
                      sym_op_sym, sym_in_addr, sym_in_call, sym_t_become, &addrs, &calls);
    }
    for (i = 0; i < ng; i++) {
      LemVal srefs;
      size_t j;
      if (glob_shard_map[i] != s) continue;
      srefs = lem_rec_get(globals.v.seq->items[i], lem_intern_sym("sym_refs"));
      for (j = 0; j < srefs.v.seq->len; j++)
        symset_add(&addrs, lem_tuple_proj(srefs.v.seq->items[j], 2).v.sym);
    }

    snprintf(path, sizeof(path), "%s/shard_%03lu.c", out_dir, (unsigned long)s);
    fs = fopen(path, "wb");
    if (!fs) { fprintf(stderr, "lemmy0: cannot write %s\n", path); exit(1); }
    fprintf(fs, "/* Generated by lemmy0 shard %lu/%lu */\n", (unsigned long)s, (unsigned long)nshards);
    if (need_boxed) fputs("#define LEM_CORE_NEED_BOXED\n", fs);
    fputs("#include \"common.h\"\n\n", fs);

    for (i = 0; i < addrs.len; i++) {
      fputs("extern uint64_t addr_sym_", fs);
      emit_c_ident(fs, lem_sym_str(addrs.list[i]));
      fputs(";\n", fs);
    }
    for (i = 0; i < calls.len; i++) {
      uint32_t csym = calls.list[i];
      const NativeDeclSlot *slot = native_index_find(&nidx, csym);
      const char *cnm = lem_sym_str(csym);
      if (pure_native && slot && slot->inl_kind != 0u) continue;
      if (slot && slot->sig_ok) {
        emit_dfn_proto(fs, "extern ", cnm,
                       lem_rec_get(slot->decl, lem_intern_sym("params")).v.seq->len,
                       lem_rec_get(slot->decl, lem_intern_sym("results")).v.seq->len, 0);
        fputs(";\n", fs);
      }
      if (need_boxed) {
        fputs("extern void cfn_", fs); emit_c_ident(fs, cnm); fputs("(const LemVal *, LemVal *);\n", fs);
      }
    }
    fputs("\n", fs);
    symset_free(&addrs);
    symset_free(&calls);

    for (i = 0; i < nf; i++) {
      LemVal f;
      uint32_t fsym;
      const NativeDeclSlot *slot;
      if (fn_shard_map[i] != s) continue;
      f = fns.v.seq->items[i];
      fsym = lem_rec_get(f, lem_intern_sym("name")).v.sym;
      slot = native_index_find(&nidx, fsym);
      if (slot && slot->native_ok) {
        emit_native_function(fs, f, &nidx, pw, 1, pure_native);
      } else {
#ifdef LEM_FAST_DRIVER
        fprintf(stderr, "lemmy0-fast: non-native function %s requires lemmy0\n", lem_sym_str(fsym));
        exit(1);
#else
        emit_boxed_function(fs, f, "", pw, pw_v);
        if (slot && slot->sig_ok) emit_dfn_boxed_adapter(fs, "", f, pw);
#endif
      }
    }
    emit_shard_globals(fs, s, globals, glob_shard_map, pw_v);
    fclose(fs);
  }

  free(own_map);
  free(own_gmap);
  native_index_free(&nidx);
  return 0;
}
#else
typedef struct { size_t idx; size_t weight; } CoreShardItem;
extern int prog_uses_indirect_calls(LemVal prog);
extern int cmp_core_shard_item_desc(const void *a, const void *b);
extern void emit_shard_common_h(const char *out_dir, uint64_t pw, int pure_native);
extern int emit_core_sharded_subset(const char *out_dir, size_t nshards,
                                    LemVal tcfg, LemVal prog,
                                    const size_t *fn_shard_map,
                                    const size_t *glob_shard_map,
                                    const uint8_t *emit_shard_mask,
                                    int emit_common_and_rt,
                                    int has_call_ind,
                                    int pure_native,
                                    int skip_common_h);
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 10 */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 4 || LEM_FAST_PART == 8
#if defined(__unix__) || defined(__APPLE__)
typedef struct {
  const char *out_bin;
  const char *cc;
  const char *cflags;
  const char *cold_cflags;
  size_t cold_threshold;
  size_t hot_weight_pct;
  const char *ldflags;
  const char *extra_objs;
  const char *core_hdr;
} CoreBuildSpec;

typedef struct {
  int kind; /* 0=global, 1=extern, 2=arch_def, 3=fn */
  size_t start;
  size_t end;
  size_t open_brace; /* for fn: offset of body '{' */
  size_t name_start; /* offset of "@name" for global, extern, fn */
  size_t name_len;
  size_t exp_start;  /* for fn with export: raw slice inside quotes */
  size_t exp_len;
  size_t fn_idx;
  size_t glob_idx;
  int has_export;
  int exp_is_c;
  int is_main;
} RawCoreItem;

typedef struct { char *data; size_t len, cap; } RawBuf;

typedef struct {
  size_t *slots; /* item_idx + 1, or 0 if empty */
  size_t cap;
} RawNameTab;
#endif
#endif

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 4
#if defined(__unix__) || defined(__APPLE__)

static void argv_push(char ***av, size_t *ac, size_t *cap, const char *s) {
  char *dup;
  size_t len = strlen(s);
  if (*ac + 2u > *cap) {
    *cap = *cap ? *cap * 2u : 64u;
    *av = (char **)realloc(*av, *cap * sizeof(char *));
    if (!*av) exit(2);
  }
  dup = (char *)malloc(len + 1u);
  if (!dup) exit(2);
  memcpy(dup, s, len + 1u);
  (*av)[(*ac)++] = dup;
  (*av)[*ac] = NULL;
}

static void argv_push_words(char ***av, size_t *ac, size_t *cap, const char *str) {
  const char *p = str;
  if (!p) return;
  while (*p) {
    const char *st;
    char *tok;
    size_t len;
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') p++;
    if (!*p) break;
    st = p;
    while (*p && *p != ' ' && *p != '\t' && *p != '\n' && *p != '\r') p++;
    len = (size_t)(p - st);
    if (*ac + 2u > *cap) {
      *cap = *cap ? *cap * 2u : 64u;
      *av = (char **)realloc(*av, *cap * sizeof(char *));
      if (!*av) exit(2);
    }
    tok = (char *)malloc(len + 1u);
    if (!tok) exit(2);
    memcpy(tok, st, len);
    tok[len] = '\0';
    (*av)[(*ac)++] = tok;
    (*av)[*ac] = NULL;
  }
}

LDRV_API void exec_compile_shard(const CoreBuildSpec *bs, const char *out_dir,
                               const char *c_path, const char *o_path,
                               int pure_native, int is_cold) {
  char **av = NULL;
  size_t ac = 0, cap = 0;
  char inc_dir[1056];
  char hdr_def[1088];
  const char *use_cflags = (is_cold && bs->cold_cflags && bs->cold_cflags[0]) ? bs->cold_cflags : bs->cflags;
  argv_push_words(&av, &ac, &cap, (bs->cc && bs->cc[0]) ? bs->cc : "cc");
  argv_push_words(&av, &ac, &cap, use_cflags);
  if (!pure_native && bs->core_hdr && bs->core_hdr[0]) {
    snprintf(hdr_def, sizeof(hdr_def), "-DLEM_CORE_HDR=\"%s\"", bs->core_hdr);
    argv_push(&av, &ac, &cap, hdr_def);
  }
  argv_push(&av, &ac, &cap, "-I.");
  snprintf(inc_dir, sizeof(inc_dir), "-I%s", out_dir);
  argv_push(&av, &ac, &cap, inc_dir);
  argv_push(&av, &ac, &cap, "-c");
  argv_push(&av, &ac, &cap, c_path);
  argv_push(&av, &ac, &cap, "-o");
  argv_push(&av, &ac, &cap, o_path);
  execvp(av[0], av);
  fprintf(stderr, "lemmy0: execvp %s failed: %s\n", av[0], strerror(errno));
  _exit(127);
}

LDRV_API pid_t spawn_compile_shard(const CoreBuildSpec *bs, const char *out_dir,
                                 const char *c_path, const char *o_path,
                                 int pure_native, int is_cold) {
  pid_t pid = fork();
  if (pid == 0) exec_compile_shard(bs, out_dir, c_path, o_path, pure_native, is_cold);
  return pid;
}

LDRV_API int link_built_shards(const CoreBuildSpec *bs, const char *out_dir,
                             size_t nshards, int pure_native) {
  char **av = NULL;
  size_t ac = 0, cap = 0, s, i;
  char path[1056];
  pid_t pid;
  int st = 0;
  argv_push_words(&av, &ac, &cap, (bs->cc && bs->cc[0]) ? bs->cc : "cc");
  argv_push_words(&av, &ac, &cap, bs->ldflags);
  snprintf(path, sizeof(path), "%s/rt.o", out_dir);
  argv_push(&av, &ac, &cap, path);
  for (s = 0; s < nshards; s++) {
    snprintf(path, sizeof(path), "%s/shard_%03lu.o", out_dir, (unsigned long)s);
    argv_push(&av, &ac, &cap, path);
  }
  if (!pure_native && bs->extra_objs && bs->extra_objs[0]) {
    argv_push_words(&av, &ac, &cap, bs->extra_objs);
  }
  argv_push(&av, &ac, &cap, "-o");
  argv_push(&av, &ac, &cap, bs->out_bin);
  fflush(stdout);
  fflush(stderr);
  pid = fork();
  if (pid < 0) {
    for (i = 0; i < ac; i++) free(av[i]);
    free(av);
    return 1;
  }
  if (pid == 0) {
    execvp(av[0], av);
    fprintf(stderr, "lemmy0: link execvp %s failed: %s\n", av[0], strerror(errno));
    _exit(127);
  }
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  for (i = 0; i < ac; i++) free(av[i]);
  free(av);
  return (WIFEXITED(st) && WEXITSTATUS(st) == 0) ? 0 : 1;
}

LDRV_API int compile_and_link_all_shards(const CoreBuildSpec *bs, const char *out_dir,
                                       size_t nshards, int pure_native) {
  size_t ntot = nshards + 1u, s;
  pid_t *pids = (pid_t *)calloc(ntot, sizeof(pid_t));
  char cp[1056], op[1056];
  int fail = 0;
  if (!pids) exit(2);
  fflush(stdout);
  fflush(stderr);
  snprintf(cp, sizeof(cp), "%s/rt.c", out_dir);
  snprintf(op, sizeof(op), "%s/rt.o", out_dir);
  pids[0] = spawn_compile_shard(bs, out_dir, cp, op, pure_native, 0);
  if (pids[0] < 0) fail = 1;
  for (s = 0; s < nshards && !fail; s++) {
    snprintf(cp, sizeof(cp), "%s/shard_%03lu.c", out_dir, (unsigned long)s);
    snprintf(op, sizeof(op), "%s/shard_%03lu.o", out_dir, (unsigned long)s);
    pids[s + 1u] = spawn_compile_shard(bs, out_dir, cp, op, pure_native, 0);
    if (pids[s + 1u] < 0) fail = 1;
  }
  for (s = 0; s < ntot; s++) {
    int st = 0;
    if (pids[s] <= 0) continue;
    while (waitpid(pids[s], &st, 0) < 0 && errno == EINTR) {}
    if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) fail = 1;
  }
  free(pids);
  if (fail) return 1;
  return link_built_shards(bs, out_dir, nshards, pure_native);
}

static int raw_is_sym_char(unsigned char c) {
  return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
         c == '_' || c == '.' || c == '\'' || c == '$';
}

static size_t raw_skip_ws_comments(const char *s, size_t n, size_t pos) {
  while (pos < n) {
    unsigned char c = (unsigned char)s[pos];
    if (c == ' ' || c == '\t' || c == '\r' || c == '\n') { pos++; continue; }
    if (c == ';') { while (pos < n && s[pos] != '\n') pos++; continue; }
    if (c == 0xE2u && pos + 2u < n && (unsigned char)s[pos + 1u] == 0x9Au && (unsigned char)s[pos + 2u] == 0x93u) {
      pos += 3u;
      while (pos < n) {
        unsigned char a = (unsigned char)s[pos];
        if ((a >= 'A' && a <= 'Z') || (a >= 'a' && a <= 'z') || (a >= '0' && a <= '9') ||
            a == '_' || a == '-' || a == '.' || a == '/' || a == '#' || a == '@') pos++;
        else break;
      }
      continue;
    }
    break;
  }
  return pos;
}

static int raw_match_kw(const char *s, size_t n, size_t pos, const char *kw) {
  size_t klen = strlen(kw);
  if (pos + klen > n || memcmp(s + pos, kw, klen) != 0) return 0;
  if (pos + klen < n) {
    unsigned char c = (unsigned char)s[pos + klen];
    if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '\'')
      return 0;
  }
  return 1;
}

static int raw_starts_toplevel(const char *s, size_t n, size_t pos) {
  pos = raw_skip_ws_comments(s, n, pos);
  if (pos >= n) return 1;
  return raw_match_kw(s, n, pos, "global") || raw_match_kw(s, n, pos, "extern") ||
         raw_match_kw(s, n, pos, "arch_def") || raw_match_kw(s, n, pos, "export") ||
         raw_match_kw(s, n, pos, "@inline") || raw_match_kw(s, n, pos, "fn");
}

static size_t raw_skip_string(const char *s, size_t n, size_t pos) {
  if (pos + 3u <= n && s[pos] == '"' && s[pos + 1u] == '"' && s[pos + 2u] == '"') {
    pos += 3u;
    while (pos + 2u < n) {
      if (s[pos] == '"' && s[pos + 1u] == '"' && s[pos + 2u] == '"') return pos + 3u;
      pos++;
    }
    return n + 1u;
  }
  pos++;
  while (pos < n) {
    if (s[pos] == '\\') {
      if (pos + 1u >= n || s[pos + 1u] == '\n') return n + 1u;
      pos += 2u;
      continue;
    }
    if (s[pos] == '"') return pos + 1u;
    if (s[pos] == '\n') return n + 1u;
    pos++;
  }
  return n + 1u;
}

static int raw_parse_simple_str(const char *s, size_t limit, size_t pos,
                                size_t *out_s, size_t *out_len, size_t *out_next) {
  size_t p;
  if (pos >= limit || s[pos] != '"') return 0;
  if (pos + 3u <= limit && s[pos + 1u] == '"' && s[pos + 2u] == '"') return 0;
  p = pos + 1u;
  while (p < limit) {
    char c = s[p];
    if (c == '\\' || c == '\n') return 0;
    if (c == '"') {
      *out_s = pos + 1u;
      *out_len = p - (pos + 1u);
      *out_next = p + 1u;
      return 1;
    }
    p++;
  }
  return 0;
}

static int raw_parse_decl_header(const char *s, size_t start, size_t limit, int is_extern,
                                 RawCoreItem *it) {
  size_t p = raw_skip_ws_comments(s, limit, start);
  size_t np, ne;
  it->has_export = 0;
  it->exp_is_c = 0;
  it->exp_start = 0u;
  it->exp_len = 0u;
  it->is_main = 0;

  if (is_extern) {
    size_t s1, l1, next1, s2, l2, next2;
    if (!raw_match_kw(s, limit, p, "extern")) return 0;
    p = raw_skip_ws_comments(s, limit, p + 6u);
    if (!raw_parse_simple_str(s, limit, p, &s1, &l1, &next1)) return 0;
    p = raw_skip_ws_comments(s, limit, next1);
    if (p < limit && s[p] == '"') {
      if (l1 != 1u || s[s1] != 'C') return 0;
      if (!raw_parse_simple_str(s, limit, p, &s2, &l2, &next2)) return 0;
      p = raw_skip_ws_comments(s, limit, next2);
    } else if (l1 == 1u && s[s1] == 'C') {
      return 0;
    }
  } else {
    if (raw_match_kw(s, limit, p, "export")) {
      size_t s1, l1, next1, s2, l2, next2;
      p = raw_skip_ws_comments(s, limit, p + 6u);
      if (!raw_parse_simple_str(s, limit, p, &s1, &l1, &next1)) return 0;
      p = raw_skip_ws_comments(s, limit, next1);
      if (p < limit && s[p] == '"') {
        if (l1 != 1u || s[s1] != 'C') return 0;
        if (!raw_parse_simple_str(s, limit, p, &s2, &l2, &next2)) return 0;
        it->has_export = 1;
        it->exp_is_c = 1;
        it->exp_start = s2;
        it->exp_len = l2;
        p = raw_skip_ws_comments(s, limit, next2);
      } else {
        if (l1 == 1u && s[s1] == 'C') return 0;
        it->has_export = 1;
        it->exp_is_c = 0;
        it->exp_start = s1;
        it->exp_len = l1;
      }
    }
    while (p < limit && raw_match_kw(s, limit, p, "@inline")) {
      p = raw_skip_ws_comments(s, limit, p + 7u);
      if (p >= limit || s[p] != '(') return 0;
      p = raw_skip_ws_comments(s, limit, p + 1u);
      if (raw_match_kw(s, limit, p, "always")) p += 6u;
      else if (raw_match_kw(s, limit, p, "never")) p += 5u;
      else return 0;
      p = raw_skip_ws_comments(s, limit, p);
      if (p >= limit || s[p] != ')') return 0;
      p = raw_skip_ws_comments(s, limit, p + 1u);
    }
  }

  if (!raw_match_kw(s, limit, p, "fn")) return 0;
  np = raw_skip_ws_comments(s, limit, p + 2u);
  if (np >= limit || s[np] != '@') return 0;
  ne = np + 1u;
  while (ne < limit && raw_is_sym_char((unsigned char)s[ne])) ne++;
  if (ne <= np + 1u) return 0;
  p = raw_skip_ws_comments(s, limit, ne);
  if (p >= limit || s[p] != '(') return 0;

  it->name_start = np;
  it->name_len = ne - np;
  if (!is_extern && it->has_export && !it->exp_is_c &&
      it->exp_len == 4u && memcmp(s + it->exp_start, "main", 4u) == 0) {
    it->is_main = 1;
  }
  return 1;
}

LDRV_API int split_raw_core_items(const char *s, size_t n, RawCoreItem **out_items,
                                size_t *out_count, size_t *out_nfns, size_t *out_nglobs,
                                size_t *out_narch) {
  static uint8_t fn_stop[256], glob_stop[256];
  static int tabs_init = 0;
  RawCoreItem *items = NULL;
  size_t count = 0, cap = 0, nfns = 0, nglobs = 0, narch = 0, pos = 0;
  if (!tabs_init) {
    fn_stop[(unsigned char)'{'] = 1; fn_stop[(unsigned char)'}'] = 1;
    fn_stop[(unsigned char)'"'] = 1; fn_stop[(unsigned char)';'] = 1;
    glob_stop[(unsigned char)'('] = 1; glob_stop[(unsigned char)')'] = 1;
    glob_stop[(unsigned char)'['] = 1; glob_stop[(unsigned char)']'] = 1;
    glob_stop[(unsigned char)'{'] = 1; glob_stop[(unsigned char)'}'] = 1;
    glob_stop[(unsigned char)'"'] = 1; glob_stop[(unsigned char)';'] = 1;
    glob_stop[(unsigned char)'\n'] = 1;
    tabs_init = 1;
  }
  for (;;) {
    RawCoreItem it;
    pos = raw_skip_ws_comments(s, n, pos);
    if (pos >= n) break;
    memset(&it, 0, sizeof(it));
    it.start = pos;
    if (raw_match_kw(s, n, pos, "global") || raw_match_kw(s, n, pos, "extern")) {
      int pdepth = 0, bdepth = 0, cdepth = 0;
      it.kind = raw_match_kw(s, n, pos, "global") ? 0 : 1;
      if (it.kind == 0) {
        size_t np = raw_skip_ws_comments(s, n, pos + 6u);
        size_t ne, after;
        if (np >= n || s[np] != '@') { free(items); return 0; }
        ne = np + 1u;
        while (ne < n && raw_is_sym_char((unsigned char)s[ne])) ne++;
        after = raw_skip_ws_comments(s, n, ne);
        if (ne <= np + 1u || after >= n || s[after] != ':') { free(items); return 0; }
        it.name_start = np;
        it.name_len = ne - np;
        it.glob_idx = nglobs++;
        pos = after;
      }
      while (pos < n) {
        char ch;
        while (pos < n && !glob_stop[(unsigned char)s[pos]]) pos++;
        if (pos >= n) break;
        ch = s[pos];
        if (ch == ';') {
          const char *nl = (const char *)memchr(s + pos, '\n', n - pos);
          pos = nl ? (size_t)(nl - s) : n;
          continue;
        }
        if (ch == '"') { pos = raw_skip_string(s, n, pos); if (pos > n) { free(items); return 0; } continue; }
        if (ch == '(') pdepth++;
        else if (ch == ')') { if (pdepth > 0) pdepth--; }
        else if (ch == '[') bdepth++;
        else if (ch == ']') { if (bdepth > 0) bdepth--; }
        else if (ch == '{') cdepth++;
        else if (ch == '}') { if (cdepth > 0) cdepth--; }
        else if (ch == '\n' && pdepth == 0 && bdepth == 0 && cdepth == 0) {
          if (raw_starts_toplevel(s, n, pos + 1u)) { pos++; break; }
        }
        pos++;
      }
      it.end = pos;
      if (it.kind == 1) {
        if (!raw_parse_decl_header(s, it.start, it.end, 1, &it)) {
          free(items); return 0;
        }
      }
    } else if (raw_match_kw(s, n, pos, "arch_def") || raw_match_kw(s, n, pos, "export") ||
               raw_match_kw(s, n, pos, "@inline") || raw_match_kw(s, n, pos, "fn")) {
      int pdepth = 0, bdepth = 0, cdepth = 0, found_open = 0;
      it.kind = raw_match_kw(s, n, pos, "arch_def") ? 2 : 3;
      if (it.kind == 3) it.fn_idx = nfns++;
      else narch++;
      while (pos < n && !found_open) {
        char ch;
        while (pos < n && !glob_stop[(unsigned char)s[pos]]) pos++;
        if (pos >= n) break;
        ch = s[pos];
        if (ch == ';') {
          const char *nl = (const char *)memchr(s + pos, '\n', n - pos);
          pos = nl ? (size_t)(nl - s) : n;
          continue;
        }
        if (ch == '"') { pos = raw_skip_string(s, n, pos); if (pos > n) { free(items); return 0; } continue; }
        if (ch == '(') pdepth++;
        else if (ch == ')') { if (pdepth > 0) pdepth--; }
        else if (ch == '[') bdepth++;
        else if (ch == ']') { if (bdepth > 0) bdepth--; }
        else if (ch == '{' && pdepth == 0 && bdepth == 0) {
          it.open_brace = pos;
          found_open = 1;
          cdepth = 1;
          pos++;
          break;
        }
        pos++;
      }
      while (pos < n && cdepth > 0) {
        char ch;
        while (pos < n && !fn_stop[(unsigned char)s[pos]]) pos++;
        if (pos >= n) break;
        ch = s[pos];
        if (ch == ';') {
          const char *nl = (const char *)memchr(s + pos, '\n', n - pos);
          pos = nl ? (size_t)(nl - s) : n;
          continue;
        }
        if (ch == '"') { pos = raw_skip_string(s, n, pos); if (pos > n) { free(items); return 0; } continue; }
        if (ch == '{') cdepth++;
        else if (ch == '}') cdepth--;
        pos++;
      }
      if (!found_open || cdepth != 0) { free(items); return 0; }
      it.end = pos;
      if (it.kind == 3) {
        if (!raw_parse_decl_header(s, it.start, it.open_brace, 0, &it)) {
          free(items); return 0;
        }
      }
    } else {
      free(items);
      return 0;
    }
    if (count == cap) {
      cap = cap ? cap * 2u : 512u;
      items = (RawCoreItem *)realloc(items, cap * sizeof(RawCoreItem));
      if (!items) exit(2);
    }
    items[count++] = it;
  }
  *out_items = items;
  *out_count = count;
  *out_nfns = nfns;
  *out_nglobs = nglobs;
  *out_narch = narch;
  return 1;
}

LDRV_API void rawbuf_put(RawBuf *b, const char *p, size_t n) {
  if (b->len + n + 1u > b->cap) {
    size_t nc = b->cap ? b->cap * 2u : 65536u;
    while (nc < b->len + n + 1u) nc *= 2u;
    b->data = (char *)realloc(b->data, nc);
    if (!b->data) exit(2);
    b->cap = nc;
  }
  if (n > 0) memcpy(b->data + b->len, p, n);
  b->len += n;
  b->data[b->len] = '\0';
}

static uint64_t raw_hash_slice(const char *p, size_t len) {
  uint64_t h = UINT64_C(1469598103934665603);
  size_t i;
  for (i = 0; i < len; i++) {
    h ^= (uint64_t)(unsigned char)p[i];
    h *= UINT64_C(1099511628211);
  }
  return h;
}

LDRV_API int raw_nametab_build(RawNameTab *nt, const char *src, const RawCoreItem *items, size_t nitems) {
  size_t cap = 64u, ecap = 64u, nexp = 0u, i;
  while (cap < nitems * 2u + 16u) cap *= 2u;
  nt->slots = (size_t *)calloc(cap, sizeof(size_t));
  if (!nt->slots) exit(2);
  nt->cap = cap;
  for (i = 0; i < nitems; i++) {
    size_t pos, mask = cap - 1u;
    if (items[i].kind == 3 && items[i].has_export) nexp++;
    if (items[i].kind == 2 || items[i].name_len == 0u) continue;
    pos = (size_t)raw_hash_slice(src + items[i].name_start, items[i].name_len) & mask;
    while (nt->slots[pos]) {
      size_t prev = nt->slots[pos] - 1u;
      if (items[prev].name_len == items[i].name_len &&
          memcmp(src + items[prev].name_start, src + items[i].name_start, items[i].name_len) == 0) {
        return 0; /* duplicate symbol name */
      }
      pos = (pos + 1u) & mask;
    }
    nt->slots[pos] = i + 1u;
  }
  if (nexp > 1u) {
    size_t *eslots, emask;
    while (ecap < nexp * 2u + 16u) ecap *= 2u;
    eslots = (size_t *)calloc(ecap, sizeof(size_t));
    if (!eslots) exit(2);
    emask = ecap - 1u;
    for (i = 0; i < nitems; i++) {
      size_t pos;
      if (items[i].kind != 3 || !items[i].has_export) continue;
      pos = (size_t)raw_hash_slice(src + items[i].exp_start, items[i].exp_len) & emask;
      while (eslots[pos]) {
        size_t prev = eslots[pos] - 1u;
        if (items[prev].exp_len == items[i].exp_len &&
            (items[i].exp_len == 0u ||
             memcmp(src + items[prev].exp_start, src + items[i].exp_start, items[i].exp_len) == 0)) {
          free(eslots);
          return 0; /* duplicate export symbol name */
        }
        pos = (pos + 1u) & emask;
      }
      eslots[pos] = i + 1u;
    }
    free(eslots);
  }
  return 1;
}

LDRV_API size_t raw_nametab_find(const RawNameTab *nt, const char *src, const RawCoreItem *items,
                               const char *name, size_t len) {
  size_t mask = nt->cap - 1u;
  size_t pos = (size_t)raw_hash_slice(name, len) & mask;
  while (nt->slots[pos]) {
    size_t idx = nt->slots[pos] - 1u;
    if (items[idx].name_len == len && memcmp(src + items[idx].name_start, name, len) == 0)
      return idx;
    pos = (pos + 1u) & mask;
  }
  return SIZE_MAX;
}

/* Single-pass worker slice scanner: collects @refs and flags thread/call.ind/fn-addr. */
LDRV_API void raw_scan_item_refs(const char *src, size_t start, size_t end, int is_fn,
                               const RawNameTab *nt, const RawCoreItem *items,
                               uint8_t *ref_item, int *saw_thread,
                               int *saw_call_ind, int *saw_fn_addr) {
  static uint8_t scan_stop[256];
  static int init = 0;
  size_t pos = start;
  if (!init) {
    scan_stop[(unsigned char)';'] = 1;
    scan_stop[(unsigned char)'"'] = 1;
    scan_stop[(unsigned char)'@'] = 1;
    scan_stop[(unsigned char)'.'] = 1;
    init = 1;
  }
  while (pos < end) {
    char ch;
    while (pos < end && !scan_stop[(unsigned char)src[pos]]) pos++;
    if (pos >= end) break;
    ch = src[pos];
    if (ch == ';') {
      const char *nl = (const char *)memchr(src + pos, '\n', end - pos);
      pos = nl ? (size_t)(nl - src) : end;
      continue;
    }
    if (ch == '"') { pos = raw_skip_string(src, end, pos); continue; }
    if (ch == '.') {
      if (is_fn) {
        if (pos >= start + 4u && pos + 4u <= end && memcmp(src + pos - 4u, "call.ind", 8u) == 0)
          *saw_call_ind = 1;
        else if (pos >= start + 6u && pos + 6u <= end &&
                 (memcmp(src + pos - 6u, "thread.spawn", 12u) == 0 ||
                  (pos + 5u <= end && memcmp(src + pos - 6u, "thread.join", 11u) == 0)))
          *saw_thread = 1;
      }
      pos++;
      continue;
    }
    if (ch == '@') {
      size_t ne = pos + 1u;
      size_t idx;
      while (ne < end && raw_is_sym_char((unsigned char)src[ne])) ne++;
      if (ne > pos + 1u) {
        idx = raw_nametab_find(nt, src, items, src + pos, ne - pos);
        if (idx != SIZE_MAX) {
          if (ref_item && !ref_item[idx]) ref_item[idx] = 1u;
          if (items[idx].kind == 3) {
            if (!is_fn) {
              *saw_fn_addr = 1;
            } else {
              size_t bp = pos;
              while (bp > start && (src[bp - 1u] == ' ' || src[bp - 1u] == '\t')) bp--;
              if (bp >= start + 4u && memcmp(src + bp - 4u, "call", 4u) == 0 &&
                  (bp == start + 4u || !raw_is_sym_char((unsigned char)src[bp - 5u]))) {
                /* direct call */
              } else if (bp >= start + 6u && memcmp(src + bp - 6u, "become", 6u) == 0 &&
                         (bp == start + 6u || !raw_is_sym_char((unsigned char)src[bp - 7u]))) {
                /* direct become */
              } else {
                *saw_fn_addr = 1;
              }
            }
          }
        }
      }
      pos = ne;
      continue;
    }
    pos++;
  }
}
#endif
#elif LEM_FAST_PART == 8
#if defined(__unix__) || defined(__APPLE__)
extern void exec_compile_shard(const CoreBuildSpec *bs, const char *out_dir,
                               const char *c_path, const char *o_path,
                               int pure_native, int is_cold);
extern pid_t spawn_compile_shard(const CoreBuildSpec *bs, const char *out_dir,
                                 const char *c_path, const char *o_path,
                                 int pure_native, int is_cold);
extern int link_built_shards(const CoreBuildSpec *bs, const char *out_dir,
                             size_t nshards, int pure_native);
extern int compile_and_link_all_shards(const CoreBuildSpec *bs, const char *out_dir,
                                       size_t nshards, int pure_native);
extern int split_raw_core_items(const char *s, size_t n, RawCoreItem **out_items,
                                size_t *out_count, size_t *out_nfns, size_t *out_nglobs,
                                size_t *out_narch);
extern void rawbuf_put(RawBuf *b, const char *p, size_t n);
extern int raw_nametab_build(RawNameTab *nt, const char *src, const RawCoreItem *items, size_t nitems);
extern size_t raw_nametab_find(const RawNameTab *nt, const char *src, const RawCoreItem *items,
                               const char *name, size_t len);
extern void raw_scan_item_refs(const char *src, size_t start, size_t end, int is_fn,
                               const RawNameTab *nt, const RawCoreItem *items,
                               uint8_t *ref_item, int *saw_thread,
                               int *saw_call_ind, int *saw_fn_addr);
#endif
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 4 */

#if !defined(LEM_FAST_PART) || LEM_FAST_PART == 8
#if defined(__unix__) || defined(__APPLE__)
static int raw_fn_is_one_block_tiny(const char *src, const RawCoreItem *it) {
  size_t len = it->end - it->open_brace, p = it->open_brace, end = it->end;
  size_t nl = 0u, colons = 0u;
  if (len > 160u) return 0;
  while (p < end) {
    char c = src[p++];
    if (c == '\n') { if (++nl > 9u) return 0; }
    else if (c == ':') { if (++colons > 1u) return 0; }
    else if (c == ';' || c == '"') return 0;
  }
  return colons == 1u;
}

static int raw_fn_refs_all_in(const char *src, const RawCoreItem *it,
                              const RawNameTab *nt, const RawCoreItem *items,
                              const uint8_t *allowed) {
  size_t p = it->open_brace, end = it->end;
  while (p < end) {
    if (src[p] == '@') {
      size_t ne = p + 1u, idx;
      while (ne < end) {
        unsigned char c = (unsigned char)src[ne];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
            c == '_' || c == '.' || c == '\'' || c == '$') ne++;
        else break;
      }
      if (ne == p + 1u) return 0;
      idx = raw_nametab_find(nt, src, items, src + p, ne - p);
      if (idx == SIZE_MAX || !allowed[idx]) return 0;
      p = ne;
    } else {
      p++;
    }
  }
  return 1;
}

static int compile_core_sharded_parallel(const char *in_core, const char *out_dir,
                                         size_t nshards, LemVal tcfg,
                                         const CoreBuildSpec *bs) {
  FILE *fp = fopen(in_core, "rb");
  char *src;
  long fsz;
  size_t n, nitems = 0, nfns = 0, nglobs = 0, narch = 0, i, s, w;
  RawCoreItem *items = NULL;
  RawNameTab ntab;
  int has_call_ind = 0, pure_native;
  size_t main_item = SIZE_MAX;
  size_t nworkers;
  size_t *fn_shard = NULL, *glob_shard = NULL;
  uint8_t *shard_cold = NULL, *can_unstub = NULL;
  CoreShardItem *sitems = NULL;
  size_t *sloads = NULL;
  pid_t *pids = NULL;
  int fail = 0;

  memset(&ntab, 0, sizeof(ntab));
  if (!fp) { fprintf(stderr, "lemmy0: cannot open %s\n", in_core); return 1; }
  fseek(fp, 0, SEEK_END); fsz = ftell(fp); fseek(fp, 0, SEEK_SET);
  if (fsz < 0) { fclose(fp); return 1; }
  src = (char *)malloc((size_t)fsz + 1u);
  if (!src) exit(2);
  n = fread(src, 1u, (size_t)fsz, fp);
  src[n] = '\0';
  fclose(fp);

  if (nshards < 2u || !split_raw_core_items(src, n, &items, &nitems, &nfns, &nglobs, &narch) ||
      nfns < 24u || !raw_nametab_build(&ntab, src, items, nitems)) {
    goto seq_fallback;
  }

  {
    size_t main_cnt = 0u;
    for (i = 0; i < nitems; i++) {
      if (items[i].kind == 3 && items[i].is_main) {
        main_item = i;
        main_cnt++;
      }
    }
    if (main_cnt != 1u) goto seq_fallback;
  }

  pure_native = (narch == 0u) ? 1 : 0;

  sitems = (CoreShardItem *)malloc(nfns * sizeof(CoreShardItem));
  sloads = (size_t *)calloc(nshards, sizeof(size_t));
  fn_shard = (size_t *)calloc(nfns, sizeof(size_t));
  glob_shard = (size_t *)calloc(nglobs ? nglobs : 1u, sizeof(size_t));
  shard_cold = (uint8_t *)calloc(nshards, 1u);
  can_unstub = (uint8_t *)calloc(nitems ? nitems : 1u, 1u);
  if (!sitems || !sloads || !fn_shard || !glob_shard || !shard_cold || !can_unstub) exit(2);

  if (pure_native) {
    size_t pass;
    for (pass = 0u; pass < 3u; pass++) {
      int chg = 0;
      for (i = 0; i < nitems; i++) {
        if (items[i].kind == 3 && !can_unstub[i] && raw_fn_is_one_block_tiny(src, &items[i]) &&
            raw_fn_refs_all_in(src, &items[i], &ntab, items, can_unstub)) {
          can_unstub[i] = 1u;
          chg = 1;
        }
      }
      if (!chg) break;
    }
  }

  /* Give shard 0 a small head load for rt.c, give huge globals (>32KB) dedicated shards,
     and optionally separate small hot functions (<= cold_threshold) from large cold functions. */
  {
    int use_tiered = (bs && bs->cold_cflags && bs->cold_cflags[0] &&
                      bs->cold_threshold > 0u && nshards >= 8u);
    size_t dedicated = 0u, nhot = nshards;
    CoreShardItem *gitems = NULL;
    if (nglobs > 0u) {
      gitems = (CoreShardItem *)malloc(nglobs * sizeof(CoreShardItem));
      if (!gitems) exit(2);
      for (i = 0; i < nitems; i++) {
        if (items[i].kind == 0) {
          gitems[items[i].glob_idx].idx = items[i].glob_idx;
          gitems[items[i].glob_idx].weight = items[i].end - items[i].start;
        }
      }
      qsort(gitems, nglobs, sizeof(CoreShardItem), cmp_core_shard_item_desc);
      for (i = 0; i < nglobs; i++) {
        if (gitems[i].weight > 16384u && dedicated + 4u < nshards) dedicated++;
      }
    }
    if (use_tiered) {
      size_t hot_bytes = 0u, cold_bytes = 0u, avail = nshards - dedicated;
      for (i = 0; i < nitems; i++) {
        if (items[i].kind == 3) {
          size_t bl = items[i].end - items[i].open_brace;
          if (bl <= bs->cold_threshold) hot_bytes += bl;
          else cold_bytes += bl;
        }
      }
      if (hot_bytes > 0u && cold_bytes > 0u && avail >= 4u) {
        size_t pct = (bs->hot_weight_pct > 0u) ? bs->hot_weight_pct : 150u;
        size_t hw = (hot_bytes * pct) / 100u;
        if (hw < 1u) hw = 1u;
        nhot = (avail * hw + (hw + cold_bytes) / 2u) / (hw + cold_bytes);
        if (nhot < 1u) nhot = 1u;
        if (nhot >= avail) nhot = avail - 1u;
        for (s = nhot; s < nshards; s++) shard_cold[s] = 1u;
      } else {
        use_tiered = 0;
        nhot = nshards;
      }
    }
    sloads[0] = 24000u;
    if (gitems) {
      size_t dpos = 0u;
      for (i = 0; i < nglobs; i++) {
        if (gitems[i].weight > 16384u && dpos < dedicated) {
          size_t ds = use_tiered ? (nhot + dpos) : (1u + dpos);
          dpos++;
          glob_shard[gitems[i].idx] = ds;
          sloads[ds] = (size_t)1000000000u;
          shard_cold[ds] = 1u;
        } else {
          glob_shard[gitems[i].idx] = SIZE_MAX;
        }
      }
    }
    if (use_tiered) {
      size_t nhf = 0u, ncf = 0u;
      CoreShardItem *citems = (CoreShardItem *)malloc(nfns * sizeof(CoreShardItem));
      if (!citems) exit(2);
      for (i = 0; i < nitems; i++) {
        if (items[i].kind == 3) {
          size_t bl = items[i].end - items[i].open_brace;
          if (bl <= bs->cold_threshold) {
            sitems[nhf].idx = items[i].fn_idx;
            sitems[nhf].weight = bl + (bl * bl) / 16384u;
            nhf++;
          } else {
            citems[ncf].idx = items[i].fn_idx;
            citems[ncf].weight = bl;
            ncf++;
          }
        }
      }
      if (nhf > 1u) qsort(sitems, nhf, sizeof(CoreShardItem), cmp_core_shard_item_desc);
      for (i = 0; i < nhf; i++) {
        size_t best = 0u;
        for (s = 1u; s < nhot; s++) if (sloads[s] < sloads[best]) best = s;
        sloads[best] += sitems[i].weight;
        fn_shard[sitems[i].idx] = best;
      }
      if (ncf > 1u) qsort(citems, ncf, sizeof(CoreShardItem), cmp_core_shard_item_desc);
      for (i = 0; i < ncf; i++) {
        size_t best = nhot;
        for (s = nhot + 1u; s < nshards; s++) if (sloads[s] < sloads[best]) best = s;
        sloads[best] += citems[i].weight;
        fn_shard[citems[i].idx] = best;
      }
      free(citems);
    } else {
      for (i = 0; i < nitems; i++) {
        if (items[i].kind == 3) {
          size_t bl = items[i].end - items[i].open_brace;
          sitems[items[i].fn_idx].idx = items[i].fn_idx;
          sitems[items[i].fn_idx].weight = bl + (bl * bl) / 16384u;
        }
      }
      qsort(sitems, nfns, sizeof(CoreShardItem), cmp_core_shard_item_desc);
      for (i = 0; i < nfns; i++) {
        size_t best = 0u;
        for (s = 1u; s < nshards; s++) if (sloads[s] < sloads[best]) best = s;
        sloads[best] += sitems[i].weight;
        fn_shard[sitems[i].idx] = best;
      }
    }
    if (gitems) {
      size_t gstart = use_tiered ? nhot : 0u;
      for (i = 0; i < nglobs; i++) {
        if (glob_shard[gitems[i].idx] == SIZE_MAX) {
          size_t best = gstart;
          for (s = gstart + 1u; s < nshards; s++) if (sloads[s] < sloads[best]) best = s;
          sloads[best] += gitems[i].weight + 64u;
          glob_shard[gitems[i].idx] = best;
        }
      }
      free(gitems);
    }
  }
  free(sitems);

retry_mode:
  {
    uint64_t pw = lem_big_to_u64(lem_rec_get(tcfg, lem_intern_sym("ptr_width")).v.big);
    int retry_non_pure = 0, retry_seq = 0;
    CoreShardItem *worder = NULL;
    size_t wi;
    fail = 0;
    emit_shard_common_h(out_dir, pw, pure_native);

    nworkers = nshards;
    if (nworkers > 96u) nworkers = 96u;
    if (nworkers > nfns) nworkers = nfns;
    pids = (pid_t *)calloc(nworkers, sizeof(pid_t));
    worder = (CoreShardItem *)malloc(nworkers * sizeof(CoreShardItem));
    if (!pids || !worder) exit(2);
    for (w = 0; w < nworkers; w++) {
      worder[w].idx = w;
      worder[w].weight = (w == 0u) ? SIZE_MAX : sloads[w];
    }
    if (nworkers > 2u) qsort(worder + 1u, nworkers - 1u, sizeof(CoreShardItem), cmp_core_shard_item_desc);

    fflush(stdout);
    fflush(stderr);
    for (wi = 0; wi < nworkers; wi++) {
      pid_t pid;
      w = worder[wi].idx;
      pid = fork();
      if (pid < 0) {
        fail = 1;
        break;
      }
      if (pid == 0) {
        RawBuf sub;
        uint8_t *smask = (uint8_t *)calloc(nshards, 1u);
        uint8_t *ref_item = NULL;
        size_t *sub_fn_shard = NULL, *sub_glob_shard = NULL;
        size_t sub_nf = 0, sub_ng = 0;
        int do_filter = pure_native || (w > 0u);
        int saw_thread = 0, saw_ci = 0, saw_fa = 0;
        LemVal prog, ok;
        int rc;
        if (!smask) _exit(2);
        for (s = w; s < nshards; s += nworkers) smask[s] = 1u;
        if (do_filter) {
          ref_item = (uint8_t *)calloc(nitems ? nitems : 1u, 1u);
          if (!ref_item) _exit(2);
          ref_item[main_item] = 1u;
        }
        for (i = 0; i < nitems; i++) {
          const RawCoreItem *it = &items[i];
          if (it->kind == 3 && smask[fn_shard[it->fn_idx]]) {
            if (ref_item) ref_item[i] = 1u;
            raw_scan_item_refs(src, it->open_brace, it->end, 1, &ntab, items,
                               ref_item, &saw_thread, &saw_ci, &saw_fa);
          } else if (it->kind == 0 && smask[glob_shard[it->glob_idx]]) {
            if (ref_item) ref_item[i] = 1u;
            raw_scan_item_refs(src, it->name_start + it->name_len, it->end, 0, &ntab, items,
                               ref_item, &saw_thread, &saw_ci, &saw_fa);
          }
        }
        /* Transitive ref closure only over pre-verified closed 1-block leaf candidates. */
        if (pure_native && ref_item) {
          size_t hop;
          for (hop = 0u; hop < 3u; hop++) {
            int any_new = 0;
            for (i = 0; i < nitems; i++) {
              const RawCoreItem *it = &items[i];
              if (can_unstub[i] && ref_item[i] == 1u && !smask[fn_shard[it->fn_idx]]) {
                ref_item[i] = 2u;
                any_new = 1;
                raw_scan_item_refs(src, it->open_brace, it->end, 1, &ntab, items,
                                   ref_item, &saw_thread, &saw_ci, &saw_fa);
              }
            }
            if (!any_new) break;
          }
        }
        if (saw_thread) { free(ref_item); free(smask); _exit(43); }
        if (pure_native && (saw_ci || saw_fa)) { free(ref_item); free(smask); _exit(42); }
        if (!pure_native && saw_ci && !has_call_ind) { free(ref_item); free(smask); _exit(44); }
        sub_fn_shard = (size_t *)malloc((nfns ? nfns : 1u) * sizeof(size_t));
        sub_glob_shard = (size_t *)malloc((nglobs ? nglobs : 1u) * sizeof(size_t));
        if (!sub_fn_shard || !sub_glob_shard) _exit(2);
        memset(&sub, 0, sizeof(sub));
        for (i = 0; i < nitems; i++) {
          const RawCoreItem *it = &items[i];
          if (it->kind == 1 || it->kind == 2) {
            rawbuf_put(&sub, src + it->start, it->end - it->start);
            rawbuf_put(&sub, "\n", 1u);
          } else if (it->kind == 0) {
            if (smask[glob_shard[it->glob_idx]]) {
              rawbuf_put(&sub, src + it->start, it->end - it->start);
              rawbuf_put(&sub, "\n", 1u);
              sub_glob_shard[sub_ng++] = glob_shard[it->glob_idx];
            } else if (!do_filter || ref_item[i]) {
              rawbuf_put(&sub, "global ", 7u);
              rawbuf_put(&sub, src + it->name_start, it->name_len);
              rawbuf_put(&sub, " : i8 const = 0\n", 16u);
              sub_glob_shard[sub_ng++] = glob_shard[it->glob_idx];
            }
          } else {
            if (smask[fn_shard[it->fn_idx]]) {
              rawbuf_put(&sub, src + it->start, it->end - it->start);
              rawbuf_put(&sub, "\n", 1u);
              sub_fn_shard[sub_nf++] = fn_shard[it->fn_idx];
            } else if (!do_filter || ref_item[i]) {
              if (pure_native && can_unstub[i]) {
                rawbuf_put(&sub, src + it->start, it->end - it->start);
                rawbuf_put(&sub, "\n", 1u);
              } else {
                rawbuf_put(&sub, src + it->start, it->open_brace - it->start);
                rawbuf_put(&sub, "{\nentry:\n  trap\n}\n", 18u);
              }
              sub_fn_shard[sub_nf++] = fn_shard[it->fn_idx];
            }
          }
        }
        free(ref_item);
        prog = parse_core_buf(sub.data ? sub.data : "", sub.len, in_core, 64u);
        free(sub.data);
        ok = driver_check_program(tcfg, prog);
        if (!ok.v.b) {
          fprintf(stderr, "lemmy0: check_program rejected %s (worker %lu)\n", in_core, (unsigned long)w);
          _exit(1);
        }
        rc = emit_core_sharded_subset(out_dir, nshards, tcfg, prog, sub_fn_shard, sub_glob_shard, smask,
                                      w == 0u ? 1 : 0, has_call_ind, pure_native, 1);
        free(sub_fn_shard);
        free(sub_glob_shard);
        if (rc != 0) { free(smask); _exit(rc); }

        if (bs && bs->out_bin) {
          size_t nown_s = 0u, sole_s = 0u;
          for (s = w; s < nshards; s += nworkers) { nown_s++; sole_s = s; }
          if (w > 0u && nown_s == 1u) {
            char cp[1056], op[1056];
            int is_cold = (int)shard_cold[sole_s];
            free(smask);
            snprintf(cp, sizeof(cp), "%s/shard_%03lu.c", out_dir, (unsigned long)sole_s);
            snprintf(op, sizeof(op), "%s/shard_%03lu.o", out_dir, (unsigned long)sole_s);
            exec_compile_shard(bs, out_dir, cp, op, pure_native, is_cold);
          } else {
            size_t maxc = nown_s + (w == 0u ? 1u : 0u), nc = 0u, ci;
            pid_t *cpids = (pid_t *)calloc(maxc ? maxc : 1u, sizeof(pid_t));
            int cfail = 0;
            char cp[1056], op[1056];
            if (!cpids) _exit(2);
            if (w == 0u) {
              snprintf(cp, sizeof(cp), "%s/rt.c", out_dir);
              snprintf(op, sizeof(op), "%s/rt.o", out_dir);
              cpids[nc] = spawn_compile_shard(bs, out_dir, cp, op, pure_native, 0);
              if (cpids[nc++] < 0) cfail = 1;
            }
            for (s = w; s < nshards && !cfail; s += nworkers) {
              snprintf(cp, sizeof(cp), "%s/shard_%03lu.c", out_dir, (unsigned long)s);
              snprintf(op, sizeof(op), "%s/shard_%03lu.o", out_dir, (unsigned long)s);
              cpids[nc] = spawn_compile_shard(bs, out_dir, cp, op, pure_native, (int)shard_cold[s]);
              if (cpids[nc++] < 0) cfail = 1;
            }
            for (ci = 0; ci < nc; ci++) {
              int cst = 0;
              if (cpids[ci] <= 0) continue;
              while (waitpid(cpids[ci], &cst, 0) < 0 && errno == EINTR) {}
              if (!WIFEXITED(cst) || WEXITSTATUS(cst) != 0) cfail = 1;
            }
            free(cpids);
            free(smask);
            _exit(cfail ? 1 : 0);
          }
        }
        free(smask);
        _exit(0);
      }
      pids[w] = pid;
    }

    for (w = 0; w < nworkers; w++) {
      int st = 0;
      if (pids[w] <= 0) continue;
      while (waitpid(pids[w], &st, 0) < 0 && errno == EINTR) {}
      if (WIFEXITED(st) && WEXITSTATUS(st) == 43) retry_seq = 1;
      else if (WIFEXITED(st) && WEXITSTATUS(st) == 44) { has_call_ind = 1; retry_non_pure = 1; }
      else if (WIFEXITED(st) && WEXITSTATUS(st) == 42) retry_non_pure = 1;
      else if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) fail = 1;
    }
    free(pids);
    free(worder);
    pids = NULL;
    if (retry_seq) {
      free(fn_shard); free(glob_shard); free(shard_cold); free(can_unstub); free(sloads);
      goto seq_fallback;
    }
    if (retry_non_pure) {
      pure_native = 0;
      goto retry_mode;
    }
  }

  free(can_unstub);
  free(sloads);
  free(ntab.slots);
  free(fn_shard);
  free(glob_shard);
  free(shard_cold);
  free(items);
  free(src);
  if (fail) return 1;
  if (bs && bs->out_bin) return link_built_shards(bs, out_dir, nshards, pure_native);
  return 0;

seq_fallback:
  {
    LemVal prog = parse_core_buf(src, n, in_core, 64u);
    LemVal ok = driver_check_program(tcfg, prog);
    int has_ci, seq_pn, rc;
    free(ntab.slots); free(src); free(items);
    if (!ok.v.b) { fprintf(stderr, "lemmy0: check_program rejected %s\n", in_core); return 1; }
    has_ci = prog_uses_indirect_calls(prog);
#ifdef LEM_FAST_DRIVER
    seq_pn = !has_ci;
#else
    seq_pn = 0;
#endif
    rc = emit_core_sharded_subset(out_dir, nshards, tcfg, prog, NULL, NULL, NULL, 1,
                                  has_ci, seq_pn, 0);
    if (rc != 0) return rc;
    if (bs && bs->out_bin) return compile_and_link_all_shards(bs, out_dir, nshards, seq_pn);
    return 0;
  }
}
#endif /* __unix__ || __APPLE__ */

#ifndef LEM_FAST_DRIVER
static uint64_t c99_test_arena_limit = 0;

#include "bootstrap/lemmy0_replay_checks.h"

LemVal lem_demand_fn_run_c99(LemVal lv_tcfg, LemVal lv_prog, LemVal lv_args) {
  char bin_path[384], args_path[384], out_path[384], err_path[384];
  int use_pt = prog_uses_threads(lv_prog);
  int rc = 1;
  FILE *fp;
  LemVal out_list = lem_mk_list(0u, NULL);
  LemVal st, pair[2];

  if (!replay_get_compiled_bin(lv_tcfg, lv_prog, 1, use_pt, c99_test_arena_limit,
                               bin_path, sizeof(bin_path))) {
    LemVal r = lem_mk_str("compile_c99_failed");
    pair[0] = out_list;
    pair[1] = lem_mk_enum(lem_intern_sym("Status.Stuck"), 1u, &r);
    return lem_mk_tuple(2u, pair);
  }

  snprintf(args_path, sizeof(args_path), "%s/run_c99_args.bin", replay_cache_dir);
  snprintf(out_path, sizeof(out_path), "%s/run_c99.out", replay_cache_dir);
  snprintf(err_path, sizeof(err_path), "%s/run_c99.err", replay_cache_dir);
  if (!lem_replay_write_args_file(args_path, lv_args)) {
    LemVal r = lem_mk_str("write_args_failed");
    pair[0] = out_list;
    pair[1] = lem_mk_enum(lem_intern_sym("Status.Stuck"), 1u, &r);
    return lem_mk_tuple(2u, pair);
  }

#if defined(__unix__) || defined(__APPLE__)
  {
    pid_t pid;
    int wst = 0;
    fflush(stdout);
    fflush(stderr);
    pid = fork();
    if (pid < 0) {
      rc = 1;
    } else if (pid == 0) {
      int ofd = open(out_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
      int efd = open(err_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
      char *child_av[2];
      if (ofd >= 0) { (void)dup2(ofd, 1); close(ofd); }
      if (efd >= 0) { (void)dup2(efd, 2); close(efd); }
      (void)setenv("LEM_ARGV_FILE", args_path, 1);
      alarm(10u);
      child_av[0] = bin_path;
      child_av[1] = NULL;
      execv(bin_path, child_av);
      _exit(127);
    } else {
      while (waitpid(pid, &wst, 0) < 0 && errno == EINTR) {}
      if (WIFEXITED(wst)) rc = WEXITSTATUS(wst);
      else if (WIFSIGNALED(wst)) rc = 128 + WTERMSIG(wst);
      else rc = 1;
    }
  }
#else
  rc = 1;
#endif

  fp = fopen(out_path, "rb");
  if (fp) {
    long fsz;
    fseek(fp, 0, SEEK_END);
    fsz = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    if (fsz > 0) {
      unsigned char *buf = (unsigned char *)malloc((size_t)fsz);
      if (buf) {
        size_t n = fread(buf, 1u, (size_t)fsz, fp), i;
        LemVal *items = (LemVal *)lem_alloc(n * sizeof(LemVal));
        for (i = 0; i < n; i++) items[i] = lem_mk_u64((uint64_t)buf[i]);
        out_list = lem_mk_list(n, items);
        free(buf);
      }
    }
    fclose(fp);
  }

  st = lem_mk_unit();
  if (rc == 134 || rc == 126 || rc == 125) {
    char errbuf[256];
    size_t en = 0;
    errbuf[0] = '\0';
    fp = fopen(err_path, "rb");
    if (fp) {
      en = fread(errbuf, 1u, sizeof(errbuf) - 1u, fp);
      errbuf[en] = '\0';
      fclose(fp);
    }
    if (rc == 134 && strstr(errbuf, "STATUS: Trapped") != NULL) {
      st = lem_mk_enum(lem_intern_sym("Status.Trapped"), 0u, NULL);
    } else if (rc == 125 && strstr(errbuf, "STATUS: Deadlocked") != NULL) {
      st = lem_mk_enum(lem_intern_sym("Status.Deadlocked"), 0u, NULL);
    } else if (rc == 126 && strncmp(errbuf, "STATUS: Stuck(", 14) == 0) {
      char *rp = strchr(errbuf + 14, ')');
      LemVal r;
      if (rp) *rp = '\0';
      r = lem_mk_str(errbuf + 14);
      st = lem_mk_enum(lem_intern_sym("Status.Stuck"), 1u, &r);
    }
  }
  if (st.tag == LEM_UNIT) {
    LemVal ec = lem_mk_u64((uint64_t)(rc & 0xFF));
    st = lem_mk_enum(lem_intern_sym("Status.Exited"), 1u, &ec);
  }

  (void)remove(args_path);
  (void)remove(out_path);
  (void)remove(err_path);

  pair[0] = out_list;
  pair[1] = st;
  return lem_mk_tuple(2u, pair);
}

LemVal lem_demand_fn_run_c99_bounded(LemVal tcfg, LemVal prog, LemVal args, LemVal limit) {
  uint64_t saved = c99_test_arena_limit;
  LemVal result;
  c99_test_arena_limit = lem_big_to_u64(limit.v.big);
  result = lem_demand_fn_run_c99(tcfg, prog, args);
  c99_test_arena_limit = saved;
  return result;
}

static LemVal gen_core_program_family(uint64_t pw, unsigned fam) {
  static const char *const bops[] = { "add", "sub", "mul", "xor", "or", "and", "umin", "umax" };
  const char *bop = bops[rng_range(8)];
  unsigned long a = (unsigned long)rng_range(10000);
  unsigned long b = (unsigned long)(1u + rng_range(1000));
  unsigned long c = (unsigned long)rng_range(120);
  unsigned long sh = (unsigned long)rng_range(64);
  char src[3072];
  LemVal parsed;

  switch (fam % 15u) {
    case 0:
      snprintf(src, sizeof(src),
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%a = const i64 %lu\n"
        "  %%b = const i64 %lu\n"
        "  %%r0 = %s i64 %%a, %%b\n"
        "  %%sh = shl.mask i64 %%r0, %lu\n"
        "  %%w, %%ov = uadd.ovf i64 %%sh, %%b\n"
        "  %%x128 = zext i64 %%w to i128\n"
        "  %%y128 = add i128 %%x128, %lu\n"
        "  %%lo = trunc i128 %%y128 to i32\n"
        "  %%cond = icmp ugt i64 %%a, %%b\n"
        "  br %%cond, left(%%lo), right(%%lo)\n"
        "left(%%p : i32):\n"
        "  %%lp = ctpop i32 %%p\n"
        "  jmp done(%%lp)\n"
        "right(%%q : i32):\n"
        "  %%rq = add i32 %%q, %lu\n"
        "  jmp done(%%rq)\n"
        "done(%%res : i32):\n"
        "  %%ov32 = zext i1 %%ov to i32\n"
        "  %%out = add i32 %%res, %%ov32\n"
        "  ret(%%out)\n"
        "}\n",
        a, b, bop, sh, c, c);
      break;
    case 1:
      /* 128-bit switch literal > 2^64 */
      snprintf(src, sizeof(src),
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%one = const i128 1\n"
        "  %%hi = shl i128 %%one, 70\n"
        "  %%x = add i128 %%hi, %lu\n"
        "  switch i128 %%x, default miss, [1180591620717411303429: hit]\n"
        "hit:\n"
        "  ret(77)\n"
        "miss:\n"
        "  ret(%lu)\n"
        "}\n",
        (unsigned long)rng_range(10), c);
      break;
    case 2:
      /* Division and .nuw including Stuck("int_arith_requires") when divisor == 0 */
      snprintf(src, sizeof(src),
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%n = const i32 %lu\n"
        "  %%d = const i32 %lu\n"
        "  %%q = udiv i32 %%n, %%d\n"
        "  %%r = add.nuw i32 %%q, %lu\n"
        "  ret(%%r)\n"
        "}\n",
        a, (unsigned long)rng_range(4), c);
      break;
    case 3:
      /* Conditional trap branch */
      snprintf(src, sizeof(src),
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%x = const i32 %lu\n"
        "  %%bad = icmp eq i32 %%x, 0\n"
        "  br %%bad, fault, ok\n"
        "fault:\n"
        "  trap\n"
        "ok:\n"
        "  ret(%%x)\n"
        "}\n",
        (unsigned long)rng_range(4));
      break;
    case 4:
      /* Tail-call become loop + indirect call */
      snprintf(src, sizeof(src),
        "fn @loop_sum(%%n : i32, %%acc : i32) → (i32) {\n"
        "entry:\n"
        "  %%z = icmp eq i32 %%n, 0\n"
        "  br %%z, done, step\n"
        "step:\n"
        "  %%n1 = sub i32 %%n, 1\n"
        "  %%a1 = add i32 %%acc, %%n\n"
        "  become @loop_sum(%%n1, %%a1)\n"
        "done:\n"
        "  ret(%%acc)\n"
        "}\n"
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%fp = addr @loop_sum\n"
        "  %%r = call.ind (i32, i32) → (i32) %%fp(%lu, %lu)\n"
        "  ret(%%r)\n"
        "}\n",
        (unsigned long)(1u + rng_range(25)), c);
      break;
    case 5:
      /* sys_map + sys_unmap (including occasional double unmap -> Stuck("bad_unmap")) */
      snprintf(src, sizeof(src),
        "extern \"map\" fn @sys_map(%%n : i64) → (ptr)\n"
        "extern \"unmap\" fn @sys_unmap(%%p : ptr, %%n : i64) → (i32)\n"
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%pg = call @sys_map(4096)\n"
        "  store i32 %lu, %%pg\n"
        "  %%v = load i32, %%pg\n"
        "  %%u1 = call @sys_unmap(%%pg, 4096)\n"
        "  %s"
        "  %%r = add i32 %%v, %%u1\n"
        "  ret(%%r)\n"
        "}\n",
        c, (rng_range(3) == 0) ? "%_u2 = call @sys_unmap(%pg, 4096)\n" : "");
      break;
    case 6:
      snprintf(src, sizeof(src),
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%slot = alloca { i8, i64 }\n"
        "  %%s0 = const { i8, i64 } { %lu, %lu }\n"
        "  %%s1 = insertvalue { i8, i64 } %%s0, %lu, 1\n"
        "  store { i8, i64 } %%s1, %%slot\n"
        "  %%fp = fieldptr { i8, i64 }, %%slot, 1\n"
        "  %%f1 = load i64, %%fp\n"
        "  %%full = load { i8, i64 }, %%slot\n"
        "  %%f0 = extractvalue { i8, i64 } %%full, 0\n"
        "  %%f0_64 = zext i8 %%f0 to i64\n"
        "  %%sum = %s i64 %%f1, %%f0_64\n"
        "  %%v0 = splat ⟨4 × i32⟩ %lu\n"
        "  %%v1 = insertelement ⟨4 × i32⟩ %%v0, %lu, %lu\n"
        "  %%vs = reduce.add ⟨4 × i32⟩ %%v1\n"
        "  %%ia = trunc i64 %%sum to i32\n"
        "  %%fa = fhw.sitofp i32 %%ia to f64\n"
        "  %%fi = fhw.fptosi.sat f64 %%fa to i32\n"
        "  %%r = add i32 %%vs, %%fi\n"
        "  ret(%%r)\n"
        "}\n",
        c, a, b, bop, c, b, (unsigned long)rng_range(4));
      break;
    case 7:
      /* PackedStruct (unaligned align 1 vs misaligned Stuck) + Array + elemptr + memcpy + stdout write */
      snprintf(src, sizeof(src),
        "extern \"write\" fn @sys_write(%%fd : i32, %%p : ptr, %%n : i64) → (i64)\n"
        "global @msg : [3 × i8] const = [%lu, %lu, 10]\n"
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%pk = alloca packed { i8, i32 }, align 4\n"
        "  store packed { i8, i32 } { %lu, %lu }, %%pk\n"
        "  %%fp = fieldptr packed { i8, i32 }, %%pk, 1\n"
        "  %%v1 = load i32, %%fp%s\n"
        "  %%arr = alloca [3 × i8]\n"
        "  %%mp = addr @msg\n"
        "  memcpy %%arr, %%mp, 3\n"
        "  %%ep = elemptr [3 × i8], %%arr, 1\n"
        "  %%b1 = load i8, %%ep\n"
        "  %%nw = call @sys_write(1, %%arr, 3)\n"
        "  %%b32 = zext i8 %%b1 to i32\n"
        "  %%n32 = trunc i64 %%nw to i32\n"
        "  %%s0 = add i32 %%v1, %%b32\n"
        "  %%s1 = add i32 %%s0, %%n32\n"
        "  ret(%%s1)\n"
        "}\n",
        (unsigned long)(65u + rng_range(26)), (unsigned long)(97u + rng_range(26)), c, b,
        (rng_range(3) == 0) ? "" : ", align 1");
      break;
    case 8:
      /* Vector shuffle, 16-byte aligned masked load/store, and strict fhw.fma + fhw.reduce.add.tree */
      snprintf(src, sizeof(src),
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%buf = alloca [4 × i32], align 16\n"
        "  store [4 × i32] [10, 20, 30, 40], %%buf\n"
        "  %%m = const ⟨4 × i1⟩ ⟨true, false, true, false⟩\n"
        "  %%ps = splat ⟨4 × i32⟩ %lu\n"
        "  %%ld = load.mask ⟨4 × i32⟩, %%buf, %%m, %%ps\n"
        "  %%sh = shuffle ⟨4 × i32⟩ %%ld, %%ps, ⟨3, 2, 1, 0⟩\n"
        "  store.mask ⟨4 × i32⟩ %%sh, %%buf, %%m\n"
        "  %%rd = reduce.umax ⟨4 × i32⟩ %%sh\n"
        "  %%fv = const ⟨2 × f32⟩ ⟨1.5, 2.5⟩\n"
        "  %%fm = fhw.fma ⟨2 × f32⟩ %%fv, ⟨2.0, 4.0⟩, ⟨0.5, 1.0⟩\n"
        "  %%fr = fhw.reduce.add.tree ⟨2 × f32⟩ %%fm\n"
        "  %%fi = fhw.fptosi f32 %%fr to i32\n"
        "  %%out = add i32 %%rd, %%fi\n"
        "  ret(%%out)\n"
        "}\n",
        c);
      break;
    case 9:
      /* Gather / scatter across array elements + bitpack / bitunpack */
      snprintf(src, sizeof(src),
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%arr = alloca [4 × i32]\n"
        "  store [4 × i32] [%lu, %lu, 7, 9], %%arr\n"
        "  %%p0 = elemptr [4 × i32], %%arr, 0\n"
        "  %%p2 = elemptr [4 × i32], %%arr, 2\n"
        "  %%vp0 = splat ⟨2 × ptr⟩ %%p0\n"
        "  %%vp = insertelement ⟨2 × ptr⟩ %%vp0, %%p2, 1\n"
        "  %%m = const ⟨2 × i1⟩ ⟨true, true⟩\n"
        "  %%z = splat ⟨2 × i32⟩ 0\n"
        "  %%g = gather ⟨2 × i32⟩, %%vp, %%m, %%z\n"
        "  %%g2 = add ⟨2 × i32⟩ %%g, ⟨1, 2⟩\n"
        "  scatter ⟨2 × i32⟩ %%g2, %%vp, %%m\n"
        "  %%bm = bitunpack i8 %lu to ⟨8 × i1⟩\n"
        "  %%bp = bitpack ⟨8 × i1⟩ %%bm\n"
        "  %%bp32 = zext i8 %%bp to i32\n"
        "  %%rs = reduce.add ⟨2 × i32⟩ %%g2\n"
        "  %%out = xor i32 %%rs, %%bp32\n"
        "  ret(%%out)\n"
        "}\n",
        c, b, (unsigned long)(1u + rng_range(250)));
      break;
    case 10:
      /* Overlapping vs disjoint memcpy (Stuck("memcpy_overlap_or_oob") when off < 4) */
      snprintf(src, sizeof(src),
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%buf = alloca [16 × i8]\n"
        "  memset %%buf, %lu, 16\n"
        "  %%q = ptradd %%buf, %lu\n"
        "  memcpy %%q, %%buf, 4\n"
        "  %%b0 = load i8, %%q\n"
        "  %%r = zext i8 %%b0 to i32\n"
        "  ret(%%r)\n"
        "}\n",
        (unsigned long)(1u + rng_range(100)), (unsigned long)(1u + rng_range(8)));
      break;
    case 11:
      /* Read-only global write/memcpy rejection (Stuck("readonly_write")) */
      snprintf(src, sizeof(src),
        "global @ro_data : [4 × i8] const = [1, 2, 3, 4]\n"
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%src = alloca [4 × i8]\n"
        "  memset %%src, %lu, 4\n"
        "  %%ro = addr @ro_data\n"
        "  memcpy %%ro, %%src, 4\n"
        "  ret(0)\n"
        "}\n",
        c);
      break;
    case 12:
      /* High-alignment @align(64) global + align 64 load */
      snprintf(src, sizeof(src),
        "global @hi_buf : [2 × i32] mut @align(64) = [%lu, %lu]\n"
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%p = addr @hi_buf\n"
        "  %%v = load i32, %%p, align 64\n"
        "  ret(%%v)\n"
        "}\n",
        c, b);
      break;
    case 13:
      /* arch_def with select, VecPack ⟨...⟩, extractelement, and fhw.fma */
      snprintf(src, sizeof(src),
        "arch_def x86_64.avx2.vmaxadd(%%a : ⟨4 × i32⟩, %%b : ⟨4 × i32⟩) → ⟨4 × i32⟩ {\n"
        "  select ⟨4 × i1⟩ (icmp sgt ⟨4 × i32⟩ %%a, %%b), ⟨4 × i32⟩ (add ⟨4 × i32⟩ %%a, %%b), %%b\n"
        "}\n"
        "arch_def x86_64.avx2.vfma_lane0(%%a : ⟨2 × f32⟩, %%b : ⟨2 × f32⟩) → ⟨2 × f32⟩ {\n"
        "  fhw.fma ⟨2 × f32⟩ %%a, %%b, ⟨const f32 0f32:3f800000, extractelement ⟨2 × f32⟩ %%a, const i32 0⟩\n"
        "}\n"
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%va = splat ⟨4 × i32⟩ %lu\n"
        "  %%vb = splat ⟨4 × i32⟩ %lu\n"
        "  %%vc = arch.x86_64.avx2.vmaxadd (⟨4 × i32⟩, ⟨4 × i32⟩) → ⟨4 × i32⟩ (%%va, %%vb)\n"
        "  %%s = reduce.add ⟨4 × i32⟩ %%vc\n"
        "  %%fa = const ⟨2 × f32⟩ ⟨2.0, 3.0⟩\n"
        "  %%fb = const ⟨2 × f32⟩ ⟨4.0, 5.0⟩\n"
        "  %%fc = arch.x86_64.avx2.vfma_lane0 (⟨2 × f32⟩, ⟨2 × f32⟩) → ⟨2 × f32⟩ (%%fa, %%fb)\n"
        "  %%f0 = extractelement ⟨2 × f32⟩ %%fc, 0\n"
        "  %%fi = fhw.fptosi f32 %%f0 to i32\n"
        "  %%r = add i32 %%s, %%fi\n"
        "  ret(%%r)\n"
        "}\n",
        c, b);
      break;
    default:
      snprintf(src, sizeof(src),
        "export \"main\" fn @main() → (i32) {\n"
        "entry:\n"
        "  %%p = alloca i32\n"
        "  prefetch read stream, %%p\n"
        "  atomic.store seq_cst i32 %lu, %%p\n"
        "  %%old = atomic.rmw acq_rel smin i32, %%p, %lu\n"
        "  %%cur = atomic.load acquire i32, %%p\n"
        "  %%nxt = %s i32 %%old, %%cur\n"
        "  store i32 %%nxt, %%p\n"
        "  %%fin = load i32, %%p\n"
        "  ret(%%fin)\n"
        "}\n",
        a, b, bop);
      break;
  }

  parsed = lem_demand_fn_parse_core(lem_mk_u64(pw), lem_mk_str(src));
  return parsed.v.en->args[0];
}

static LemVal gen_core_program(uint64_t pw) {
  return gen_core_program_family(pw, (unsigned)rng_range(15));
}

#include "bootstrap/lemmy0_stream_checks.h"
#include "bootstrap/lemmy0_lowering_checks.h"
#include "bootstrap/lemmy0_lex2_checks.h"
#include "bootstrap/lemmy0_seed_checks.h"

static LemVal run_c99_alloc_failure(LemVal tcfg, LemVal prog, int metadata) {
  const char *cc = getenv("CC");
  char command[1024];
  FILE *fp;
  if (!cc || !cc[0]) cc = "cc";
  if (emit_core_to_c99("build/_tmp_map.c", tcfg, prog) != 0) return lem_mk_bool(0);
  fp = fopen("build/_tmp_map_wrapper.c", "wb");
  if (!fp) return lem_mk_bool(0);
  if (metadata) {
    fputs(
      "#include <stdlib.h>\n"
      "static unsigned registry_failures;\n"
      "static void *registry_realloc(void *, size_t);\n"
      "#define realloc registry_realloc\n#define main core_main\n"
      "#include \"_tmp_map.c\"\n#undef main\n#undef realloc\n"
      "static void *registry_realloc(void *p, size_t n) {\n"
      "  if (n == 32u * sizeof(C99Alloc) && registry_failures == 0u) {\n"
      "    registry_failures++; return NULL;\n"
      "  }\n"
      "  return realloc(p, n);\n"
      "}\n"
      "int main(int argc, char **argv) {\n"
      "  int status = core_main(argc, argv);\n"
      "  return status == 0 && registry_failures == 1u ? 0 : 1;\n"
      "}\n", fp);
  } else {
  fputs(
    "#include <stdlib.h>\n"
    "static unsigned map_calls;\n"
    "static void *map_calloc(size_t n, size_t size) {\n"
    "  if (n == 1u && size == 8192u && ++map_calls == 2u) return NULL;\n"
    "  return calloc(n, size);\n"
    "}\n"
    "#define calloc map_calloc\n#define main core_main\n"
    "#include \"_tmp_map.c\"\n#undef main\n"
    "int main(int argc, char **argv) {\n"
    "  int status = core_main(argc, argv);\n"
    "  return status == 0 && map_calls == 3u ? 0 : 1;\n"
    "}\n", fp);
  }
  if (fclose(fp) != 0) return lem_mk_bool(0);
  snprintf(command, sizeof(command),
    "%s -std=c99 -pedantic -Wall -Wextra -Werror -O0 -I. "
    "build/_tmp_map_wrapper.c build/lemmyi_gen.o -o build/_tmp_map_bin && ./build/_tmp_map_bin", cc);
  return lem_mk_bool(system(command) == 0);
}

LemVal lem_demand_fn_run_c99_map_failure(LemVal tcfg, LemVal prog) {
  return run_c99_alloc_failure(tcfg, prog, 0);
}

LemVal lem_demand_fn_run_c99_registry_failure(LemVal tcfg, LemVal prog) {
  return run_c99_alloc_failure(tcfg, prog, 1);
}

LemVal lem_demand_fn_run_c99_stack_reuse(LemVal tcfg, LemVal prog) {
  const char *cc = getenv("CC");
  char command[1024];
  int ok;
  if (!cc || !cc[0]) cc = "cc";
  if (emit_core_to_c99("build/_tmp_stack.c", tcfg, prog) != 0)
    return lem_mk_bool(0);
  snprintf(command, sizeof(command),
    "%s -std=c99 -pedantic -Wall -Wextra -Werror -O2 -I. "
    "bootstrap/check/native-stack.c build/lemmyi_gen.o -o build/_tmp_stack_bin "
    "&& ./build/_tmp_stack_bin", cc);
  ok = system(command) == 0;
  (void)remove("build/_tmp_stack.c");
  (void)remove("build/_tmp_stack_bin");
  return lem_mk_bool(ok);
}
LemVal lem_demand_fn_run_c99_allocation_lookup(LemVal tcfg, LemVal prog) {
  const char *cc = getenv("CC");
  char command[1024];
  int ok;
  if (!cc || !cc[0]) cc = "cc";
  if (emit_core_to_c99("build/_tmp_lookup.c", tcfg, prog) != 0)
    return lem_mk_bool(0);
  snprintf(command, sizeof(command),
    "%s -std=c99 -pedantic -Wall -Wextra -Werror -O2 -I. "
    "bootstrap/check/allocation-lookup.c build/lemmyi_gen.o -o build/_tmp_lookup_bin "
    "&& ./build/_tmp_lookup_bin", cc);
  ok = system(command) == 0;
  (void)remove("build/_tmp_lookup.c");
  (void)remove("build/_tmp_lookup_bin");
  return lem_mk_bool(ok);
}

LemVal lem_demand_fn_bootstrap_parallel_outputs(void) {
  return lem_mk_bool(system("sh bootstrap/check/parallel-generation.sh") == 0);
}
#endif /* !LEM_FAST_DRIVER */

int main(int argc, char **argv) {
  int i;
  int mode_check = 0;
  const char *demand_file = NULL;
  int demand_line = 0;
  const char *replay_saved_path = NULL;
  int mode_rc11 = 0;
  int mode_host = 0;
  int sched_rr = 0;
  size_t samples = 32u;
  const char *in_core = NULL;
  const char *out_c = NULL;
  const char *out_dir = NULL;
  size_t nshards = 0u;
#if defined(__unix__) || defined(__APPLE__)
  CoreBuildSpec bspec;
#endif
  int prog_argc = 0;
  char **prog_argv = NULL;

#if defined(__unix__) || defined(__APPLE__)
  memset(&bspec, 0, sizeof(bspec));
#endif
#ifdef LEM_NATIVE_LEXER
  lem_native_lexer_init();
#endif

  for (i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--check-demands") == 0) {
      mode_check = 1;
    } else if (strcmp(argv[i], "--demand-file") == 0 && i + 1 < argc) {
      demand_file = argv[++i];
    } else if (strcmp(argv[i], "--demand-line") == 0 && i + 1 < argc) {
      demand_line = (int)strtol(argv[++i], NULL, 10);
    } else if (strcmp(argv[i], "--samples") == 0 && i + 1 < argc) {
      samples = (size_t)strtoul(argv[++i], NULL, 10);
#ifndef LEM_FAST_DRIVER
    } else if (strcmp(argv[i], "--replay-saved") == 0 && i + 1 < argc) {
      replay_saved_path = argv[++i];
    } else if (strcmp(argv[i], "--replay-attempts-override") == 0 && i + 1 < argc) {
      replay_attempts_override_set = 1;
      replay_attempts_override = (uint64_t)strtoull(argv[++i], NULL, 10);
    } else if (strncmp(argv[i], "--replay-attempts-override=", 27) == 0) {
      replay_attempts_override_set = 1;
      replay_attempts_override = (uint64_t)strtoull(argv[i] + 27, NULL, 10);
    } else if (strcmp(argv[i], "--replay-mutate-host-fd") == 0 && i + 1 < argc) {
      long a = 0, b = 0;
      if (sscanf(argv[++i], "%ld:%ld", &a, &b) != 2) return 1;
      replay_mut_host_fd_on = 1;
      replay_mut_host_fd_from = (int64_t)a;
      replay_mut_host_fd_to = (int64_t)b;
    } else if (strcmp(argv[i], "--replay-mutate-host-write-rc") == 0 && i + 1 < argc) {
      long f = 0, a = 0, b = 0;
      if (sscanf(argv[++i], "%ld:%ld:%ld", &f, &a, &b) != 3) return 1;
      replay_mut_host_wrc_on = 1;
      replay_mut_host_wrc_fd = (int64_t)f;
      replay_mut_host_wrc_from = (int64_t)a;
      replay_mut_host_wrc_to = (int64_t)b;
    } else if (strcmp(argv[i], "--replay-mutate-c99-fd") == 0 && i + 1 < argc) {
      long a = 0, b = 0;
      if (sscanf(argv[++i], "%ld:%ld", &a, &b) != 2) return 1;
      replay_mut_c99_fd_on = 1;
      replay_mut_c99_fd_from = (int64_t)a;
      replay_mut_c99_fd_to = (int64_t)b;
    } else if (strcmp(argv[i], "--replay-mutate-c99-write-rc") == 0 && i + 1 < argc) {
      long f = 0, a = 0, b = 0;
      if (sscanf(argv[++i], "%ld:%ld:%ld", &f, &a, &b) != 3) return 1;
      replay_mut_c99_wrc_on = 1;
      replay_mut_c99_wrc_fd = (int64_t)f;
      replay_mut_c99_wrc_from = (int64_t)a;
      replay_mut_c99_wrc_to = (int64_t)b;
#endif
    } else if (strcmp(argv[i], "--rc11") == 0) {
      mode_rc11 = 1;
    } else if (strcmp(argv[i], "--host") == 0) {
      mode_host = 1;
    } else if (strcmp(argv[i], "--sched-rr") == 0) {
      sched_rr = 1;
    } else if (strcmp(argv[i], "-o") == 0 && i + 1 < argc) {
      out_c = argv[++i];
    } else if (strcmp(argv[i], "-d") == 0 && i + 1 < argc) {
      out_dir = argv[++i];
    } else if (strncmp(argv[i], "--shards=", 9) == 0) {
      nshards = (size_t)strtoul(argv[i] + 9, NULL, 10);
    } else if (strcmp(argv[i], "--shards") == 0 && i + 1 < argc) {
      nshards = (size_t)strtoul(argv[++i], NULL, 10);
#if defined(__unix__) || defined(__APPLE__)
    } else if (strcmp(argv[i], "--build") == 0 && i + 1 < argc) {
      bspec.out_bin = argv[++i];
    } else if (strcmp(argv[i], "--cc") == 0 && i + 1 < argc) {
      bspec.cc = argv[++i];
    } else if (strcmp(argv[i], "--cflags") == 0 && i + 1 < argc) {
      bspec.cflags = argv[++i];
    } else if (strcmp(argv[i], "--cold-cflags") == 0 && i + 1 < argc) {
      bspec.cold_cflags = argv[++i];
    } else if (strcmp(argv[i], "--cold-threshold") == 0 && i + 1 < argc) {
      bspec.cold_threshold = (size_t)strtoul(argv[++i], NULL, 10);
    } else if (strcmp(argv[i], "--hot-weight") == 0 && i + 1 < argc) {
      bspec.hot_weight_pct = (size_t)strtoul(argv[++i], NULL, 10);
    } else if (strcmp(argv[i], "--ldflags") == 0 && i + 1 < argc) {
      bspec.ldflags = argv[++i];
    } else if (strcmp(argv[i], "--extra-objs") == 0 && i + 1 < argc) {
      bspec.extra_objs = argv[++i];
    } else if (strcmp(argv[i], "--core-hdr") == 0 && i + 1 < argc) {
      bspec.core_hdr = argv[++i];
#endif
    } else if (!in_core && argv[i][0] != '-') {
      in_core = argv[i];
      if (mode_rc11 || mode_host) {
        prog_argc = argc - i;
        prog_argv = argv + i;
        break;
      }
    } else {
      fprintf(stderr, "usage: lemmy0 [--check-demands | --rc11 <in.core> [args...] | --host <in.core> [args...] | <in.core> (-o <out.c> | -d <out_dir> [--shards=N] [--build <bin>])]\n");
      return 1;
    }
  }

  if (replay_saved_path) {
#if defined(LEM_FAST_DRIVER) || !defined(LEM_HAS_REPLAY_CONTRACT)
    fprintf(stderr, "lemmy0: --replay-saved requires replay contract build\n");
    return 1;
#else
    return run_replay_saved(replay_saved_path);
#endif
  }

  if (mode_check) {
#ifdef LEM_FAST_DRIVER
    fprintf(stderr, "lemmy0: --check-demands not built in fast driver\n");
    return 1;
#else
    return run_check_demands(samples, demand_file, demand_line);
#endif
  }
  if (!in_core) {
    fprintf(stderr, "lemmy0: missing input .core file\n");
    return 1;
  }

  {
    LemVal tcfg = make_default_tcfg();
    if (out_dir) {
      if (nshards < 1u) nshards = 16u;
#if defined(__unix__) || defined(__APPLE__)
      return compile_core_sharded_parallel(in_core, out_dir, nshards, tcfg, &bspec);
#else
      {
        LemVal prog = parse_core_program(in_core, 64u);
        LemVal ok = driver_check_program(tcfg, prog);
        if (!ok.v.b) {
          fprintf(stderr, "lemmy0: check_program rejected %s\n", in_core);
          return 1;
        }
        return emit_core_sharded_subset(out_dir, nshards, tcfg, prog, NULL, NULL, NULL, 1,
                                        prog_uses_indirect_calls(prog), 0, 0);
      }
#endif
    }
    {
      LemVal prog = parse_core_program(in_core, 64u);
      LemVal ok = driver_check_program(tcfg, prog);
      if (!ok.v.b) {
        fprintf(stderr, "lemmy0: check_program rejected %s\n", in_core);
        return 1;
      }
#ifndef LEM_FAST_DRIVER
      if (mode_rc11) {
        return run_rc11_mode(tcfg, prog, prog_argc, prog_argv, sched_rr);
      }
      if (mode_host) {
        return run_host_mode(tcfg, prog, prog_argc, prog_argv);
      }
#else
      (void)demand_file; (void)demand_line; (void)samples; (void)sched_rr;
      (void)prog_argc; (void)prog_argv;
      if (mode_rc11 || mode_host) {
        fprintf(stderr, "lemmy0: --rc11/--host not built in fast driver\n");
        return 1;
      }
#endif
      if (out_c) {
#ifdef LEM_FAST_DRIVER
        fprintf(stderr, "lemmy0-fast: single-file -o requires lemmy0\n");
        return 1;
#else
        return emit_core_to_c99(out_c, tcfg, prog);
#endif
      }
      /* Validate-only when neither --rc11, --host, -o, nor -d is specified */
      return 0;
    }
  }
}
#endif /* !LEM_FAST_PART || LEM_FAST_PART == 8 */
