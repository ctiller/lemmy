/* Internal bridge from the compiled Lemmy lexer to the seed's token values.
   No source spelling or lexical decisions are implemented here. */
#define LEM_CORE_EMBEDDED
#include "build/lemmy2-lexer-library.c"

void lem_native_lexer_init(void) {
  c99_init_program();
}

LemVal lem_native_lexer(const char *source, size_t length) {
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
  for (i = 0; i < 4u; i++) c99_allocs[registrations[i]].live = 0;
  free(tags); free(text); free(spans);
  return tokens;
invalid:
  fprintf(stderr, "lemmy0: invalid native lexer output\n");
  exit(2);
oom:
  fprintf(stderr, "lemmy0: cannot allocate native lexer storage\n");
  exit(2);
}
