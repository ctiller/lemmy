/* Internal bridge from the compiled Lemmy frontend to seed token values.
   Source-language decisions remain in the compiled Lemmy passes. */
#define LEM_CORE_EMBEDDED
#ifdef LEM_CORE_TABLES
#include "build/lemmy2-core-library.c"
#include "bootstrap/lemmy0_native_core.h"
#elif defined(LEM_NATIVE_FRONTEND)
#include "build/lemmy2-frontend-library.c"
#else
#include "build/lemmy2-lexer-library.c"
#endif

void lem_native_lexer_init(void) {
  c99_init_program();
}

#ifdef LEM_NATIVE_FRONTEND
/* Scratch buffers live for one source. Registration makes the generated
   Core memory checks use exactly those lifetimes and bounds. */
typedef struct { void *bytes; size_t registration; } NativeScratch;
static NativeScratch native_scratch(size_t bytes) {
  NativeScratch s;
  s.bytes = malloc(bytes ? bytes : 1u);
  if (!s.bytes || !c99_try_reg_alloc_at((uint64_t)(uintptr_t)s.bytes,
      (uint8_t *)s.bytes, bytes, NULL, 1, 0, &s.registration)) {
    fprintf(stderr, "lemmy0: cannot allocate native frontend storage\n");
    exit(2);
  }
  return s;
}
static void native_scratch_free(NativeScratch s) {
  c99_unreg_alloc(s.registration);
  free(s.bytes);
}
static uint64_t native_address(NativeScratch s) { return (uint64_t)(uintptr_t)s.bytes; }
static size_t native_effective(size_t count, uint64_t tags, uint64_t spans, uint64_t text, int *accepted
#ifdef LEM_CORE_TABLES
    , LemNativeCoreTables *tables
#endif
    ) {
  NativeScratch stack = native_scratch(count), selected = native_scratch(count * 8u);
  uint64_t args[16], result[5];
  size_t n;
#ifdef LEM_CORE_TABLES
  NativeScratch storage;
#else
  NativeScratch index, ends, rows, buckets;
  uint64_t grammar[4];
  size_t capacity = 4096u, bucket_count = 8192u;
#endif
  args[0] = count; args[1] = tags; args[2] = spans; args[3] = text;
  args[4] = native_address(stack); args[5] = native_address(selected);
  nfn_continue_2eselect(args, result);
  if (result[0] > count) { fprintf(stderr, "lemmy0: invalid native token selection\n"); exit(2); }
  n = (size_t)result[0];
  args[0] = n; args[1] = native_address(selected); args[2] = tags;
  args[3] = spans; args[4] = tags; args[5] = spans;
  nfn_continue_2ecopy(args, result);
  native_scratch_free(stack); native_scratch_free(selected);
#ifdef LEM_CORE_TABLES
  if (n >= SIZE_MAX / 552u) {
    fprintf(stderr, "lemmy0: native Core tables exceed address space\n"); exit(2);
  }
  storage = native_scratch((n + 1u) * 552u);
  args[0] = n; args[1] = n + 1u; args[2] = tags; args[3] = spans;
  args[4] = text; args[5] = native_address(storage);
  nfn_source_2eassemble(args, result);
  if (result[0] != 0u && result[0] != 3u && result[0] != 5u) {
    fprintf(stderr, "lemmy0: invalid native Core table status\n"); exit(2);
  }
  *accepted = result[0] == 0u;
  if (*accepted && tables) {
    tables->storage = storage.bytes;
    tables->count = (size_t)result[1];
    tables->item_count = (size_t)result[2];
    args[0] = native_address(storage); args[1] = n + 1u; args[2] = 7u;
    nfn_source_2etable(args, result);
    tables->mates = (const uint8_t *)(uintptr_t)result[0];
    args[2] = 10u;
    nfn_source_2etable(args, result);
    tables->types = (const uint8_t *)(uintptr_t)result[0];
    args[2] = 18u;
    nfn_source_2etable(args, result);
    tables->type_tags = (const uint8_t *)(uintptr_t)result[0];
    args[2] = 11u;
    nfn_source_2etable(args, result);
    tables->inits = (const uint8_t *)(uintptr_t)result[0];
    args[2] = 19u;
    nfn_source_2etable(args, result);
    tables->init_tags = (const uint8_t *)(uintptr_t)result[0];
    args[2] = 13u;
    nfn_source_2etable(args, result);
    tables->decls = (const uint8_t *)(uintptr_t)result[0];
    args[2] = 14u;
    nfn_source_2etable(args, result);
    tables->arch = (const uint8_t *)(uintptr_t)result[0];
    args[2] = 9u;
    nfn_source_2etable(args, result);
    tables->arch_tags = (const uint8_t *)(uintptr_t)result[0];
    args[2] = 15u;
    nfn_source_2etable(args, result);
    tables->items = (const uint8_t *)(uintptr_t)result[0];
    args[2] = 16u;
    nfn_source_2etable(args, result);
    tables->bodies = (const uint8_t *)(uintptr_t)result[0];
    args[2] = 17u;
    nfn_source_2etable(args, result);
    tables->events = (const uint8_t *)(uintptr_t)result[0];
    /* The generated passes are finished; C now owns this read-only snapshot. */
    c99_unreg_alloc(storage.registration);
  } else native_scratch_free(storage);
#else
  index = native_scratch(n * 16u); ends = native_scratch(n + 1u);
  args[0] = n; args[1] = tags; args[2] = spans; args[3] = text;
  args[4] = native_address(index);
  nfn_syntax_2eindex(args, result);
  nfn_grammar_2eimage(args, grammar);
  /* Resolve the entry through the image's production table. */
  {
    static const char name[] = "core_program";
    size_t registration;
    if (!c99_try_reg_alloc_at((uint64_t)(uintptr_t)name, (uint8_t *)name,
        sizeof(name) - 1u, NULL, 0, 0, &registration)) exit(2);
    args[0] = (uint64_t)(uintptr_t)name; args[1] = sizeof(name) - 1u;
    nfn_grammar_2efind(args, result);
    c99_unreg_alloc(registration);
  }
  args[0] = n; args[1] = tags; args[2] = spans; args[3] = text;
  args[4] = native_address(index); args[5] = grammar[0]; args[6] = grammar[1];
  args[7] = grammar[2]; args[8] = grammar[3]; args[9] = result[0]; args[10] = 0;
  /* Start near the token workload, then retry on explicit arena exhaustion. */
  while (capacity < n * 32u && capacity <= SIZE_MAX / 128u) {
    capacity *= 2u; bucket_count *= 2u;
  }
  for (;;) {
    if (capacity > SIZE_MAX / 48u || bucket_count > SIZE_MAX / 8u) {
      fprintf(stderr, "lemmy0: native parser storage exceeds address space\n"); exit(2);
    }
    rows = native_scratch(capacity * 48u); buckets = native_scratch(bucket_count * 8u);
    args[11] = native_address(rows); args[12] = capacity;
    args[13] = native_address(buckets); args[14] = bucket_count; args[15] = native_address(ends);
    nfn_parse_2erun(args, result);
    native_scratch_free(rows); native_scratch_free(buckets);
    if (result[0] != 1u) break;
    if (capacity > SIZE_MAX / 96u || bucket_count > SIZE_MAX / 16u) {
      fprintf(stderr, "lemmy0: native parser storage exceeds address space\n"); exit(2);
    }
    capacity *= 2u; bucket_count *= 2u;
  }
  if (result[0] != 0u) { fprintf(stderr, "lemmy0: invalid native grammar image\n"); exit(2); }
  *accepted = ((const uint8_t *)ends.bytes)[n] != 0;
  native_scratch_free(index); native_scratch_free(ends);
#endif
  return n;
}
#endif

static LemVal native_source_tokens(const char *source, size_t length, int *accepted
#ifdef LEM_CORE_TABLES
    , LemNativeCoreTables *tables
#endif
    ) {
  static const char *const kinds[] = {
    "TokKind.Ident", "TokKind.SsaName", "TokKind.SymName",
    "TokKind.MetaName", "TokKind.SymbolLit", "TokKind.HashPin",
    "TokKind.IntLit", "TokKind.FloatLit", "TokKind.StrLit", "TokKind.Delim",
    "TokKind.OpOrPunct", "TokKind.Anchor", "TokKind.Newline"
  };
  uint8_t *tags, *text;
  uint64_t *spans, args[5], result[1];
  size_t capacity, registrations[4], i, j;
  LemVal tokens = lem_mk_none();
  uint32_t fields[3];
  if (length >= SIZE_MAX / (5u * sizeof(uint64_t))) goto oom;
  capacity = length + 1u;
  tags = (uint8_t *)malloc(capacity);
  text = (uint8_t *)malloc(capacity * 2u);
  spans = (uint64_t *)malloc(capacity * 5u * sizeof(uint64_t));
  if (!tags || !text || !spans) { free(tags); free(text); free(spans); goto oom; }
  args[0] = (uint64_t)(uintptr_t)source;
  args[1] = (uint64_t)length;
  args[2] = (uint64_t)(uintptr_t)tags;
  args[3] = (uint64_t)(uintptr_t)spans;
  args[4] = (uint64_t)(uintptr_t)text;
  if (!c99_try_reg_alloc_at(args[0], (uint8_t *)source, length, NULL, 0, 0, &registrations[0]) ||
      !c99_try_reg_alloc_at(args[2], tags, capacity, NULL, 1, 0, &registrations[1]) ||
      !c99_try_reg_alloc_at(args[3], (uint8_t *)spans, capacity * 5u * sizeof(uint64_t), NULL, 1, 0, &registrations[2]) ||
      !c99_try_reg_alloc_at(args[4], text, capacity * 2u, NULL, 1, 0, &registrations[3])) goto oom;
  nfn_lex_2escan(args, result);
  if (result[0] != UINT64_MAX) {
    if (result[0] > length) goto invalid;
#ifdef LEM_NATIVE_FRONTEND
    if (accepted) result[0] = native_effective((size_t)result[0], args[2], args[3], args[4], accepted
#ifdef LEM_CORE_TABLES
        , tables
#endif
        );
#else
    (void)accepted;
#endif
    tokens = lem_mk_list((size_t)result[0], NULL);
    fields[0] = lem_intern_sym("kind");
    fields[1] = lem_intern_sym("text");
    fields[2] = lem_intern_sym("line");
    for (i = 0; i < (size_t)result[0]; i++) {
      uint64_t row = args[3] + (uint64_t)i * 40u;
      uint64_t offset = c99_native_load(row + 24u, 64u, 8u);
      uint64_t size = c99_native_load(row + 32u, 64u, 8u);
      LemVal values[3];
      if (tags[i] >= sizeof(kinds) / sizeof(kinds[0]) ||
          offset > capacity * 2u || size > capacity * 2u - offset) goto invalid;
      values[0] = lem_mk_enum(lem_intern_sym(kinds[tags[i]]), 0u, NULL);
      values[1] = lem_mk_list((size_t)size, NULL);
      values[2] = lem_mk_u64(c99_native_load(row + 16u, 64u, 8u));
      for (j = 0; j < (size_t)size; j++)
        values[1].v.seq->items[j] = lem_mk_u64(text[(size_t)offset + j]);
      tokens.v.seq->items[i] = lem_mk_rec(lem_intern_sym("Tok"), 3u, fields, values);
    }
    tokens = lem_mk_some(tokens);
  }
  for (i = 0; i < 4u; i++) c99_unreg_alloc(registrations[i]);
  free(tags); free(text); free(spans);
  return tokens;
invalid:
  fprintf(stderr, "lemmy0: invalid native lexer output\n");
  exit(2);
oom:
  fprintf(stderr, "lemmy0: cannot allocate native lexer storage\n");
  exit(2);
}

LemVal lem_native_lexer(const char *source, size_t length) {
  return native_source_tokens(source, length, NULL
#ifdef LEM_CORE_TABLES
      , NULL
#endif
      );
}
#ifdef LEM_NATIVE_FRONTEND
LemVal lem_native_frontend(const char *source, size_t length, int *accepted) {
  *accepted = 0;
  return native_source_tokens(source, length, accepted
#ifdef LEM_CORE_TABLES
      , NULL
#endif
      );
}
#endif

#ifdef LEM_CORE_TABLES
LemVal lem_native_core_frontend(const char *source, size_t length,
                               int *accepted, LemNativeCoreTables *tables) {
  memset(tables, 0, sizeof(*tables));
  *accepted = 0;
  return native_source_tokens(source, length, accepted, tables);
}

int lem_native_core_frontend_flat(const char *source, size_t length,
                                  int *accepted, LemNativeCoreTables *tables,
                                  LemNativeFlatTokens *flat) {
  uint8_t *tags, *text;
  uint64_t *spans, args[5], result[1];
  size_t capacity, registrations[4], i;
  int ok = 0;
  memset(tables, 0, sizeof(*tables));
  memset(flat, 0, sizeof(*flat));
  *accepted = 0;
  if (length >= SIZE_MAX / (5u * sizeof(uint64_t))) {
    fprintf(stderr, "lemmy0: cannot allocate native lexer storage\n");
    exit(2);
  }
  capacity = length + 1u;
  tags = (uint8_t *)malloc(capacity);
  text = (uint8_t *)malloc(capacity * 2u);
  spans = (uint64_t *)malloc(capacity * 5u * sizeof(uint64_t));
  if (!tags || !text || !spans) {
    free(tags); free(text); free(spans);
    fprintf(stderr, "lemmy0: cannot allocate native lexer storage\n");
    exit(2);
  }
  args[0] = (uint64_t)(uintptr_t)source;
  args[1] = (uint64_t)length;
  args[2] = (uint64_t)(uintptr_t)tags;
  args[3] = (uint64_t)(uintptr_t)spans;
  args[4] = (uint64_t)(uintptr_t)text;
  if (!c99_try_reg_alloc_at(args[0], (uint8_t *)source, length, NULL, 0, 0, &registrations[0]) ||
      !c99_try_reg_alloc_at(args[2], tags, capacity, NULL, 1, 0, &registrations[1]) ||
      !c99_try_reg_alloc_at(args[3], (uint8_t *)spans, capacity * 5u * sizeof(uint64_t), NULL, 1, 0, &registrations[2]) ||
      !c99_try_reg_alloc_at(args[4], text, capacity * 2u, NULL, 1, 0, &registrations[3])) {
    fprintf(stderr, "lemmy0: cannot allocate native lexer storage\n");
    exit(2);
  }
  nfn_lex_2escan(args, result);
  if (result[0] != UINT64_MAX) {
    if (result[0] > length) {
      fprintf(stderr, "lemmy0: invalid native lexer output\n");
      exit(2);
    }
    result[0] = native_effective((size_t)result[0], args[2], args[3], args[4], accepted, tables);
    ok = 1;
    flat->tags = tags;
    flat->text = text;
    flat->spans = spans;
    flat->count = (size_t)result[0];
    flat->text_cap = capacity * 2u;
  } else {
    free(tags); free(text); free(spans);
  }
  for (i = 0; i < 4u; i++) c99_unreg_alloc(registrations[i]);
  return ok;
}
#endif
