/* Test-only observations of the scanner and reader built from Stage-2 source. */
#ifndef LEMMY0_LEX2_CHECKS_H
#define LEMMY0_LEX2_CHECKS_H

static int lex2_word(FILE *fp, uint64_t *value) {
  unsigned i;
  *value = 0;
  for (i = 0; i < 8; i++) {
    int b = fgetc(fp);
    if (b == EOF) return 0;
    *value |= (uint64_t)(unsigned)b << (8u * i);
  }
  return 1;
}

/* Only the test adapter owns external interaction; the frontend passes are
   called inside the compiled Lemmy process. */
static FILE *lex2_observe_command(LemVal source, int mode, int *code, const char *command) {
  FILE *fp = NULL;
  *code = -1;
  fp = fopen("build/_tmp_lex2_input", "wb");
  if (!fp) goto finish;
  if (fwrite(source.v.str.data, 1u, source.v.str.len, fp) != source.v.str.len)
    goto finish;
  if (fclose(fp) != 0) { fp = NULL; goto finish; }
  fp = NULL;
  if (system(command ? command : mode == 30 ?
      "(./build/lemmy2-shells-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 29 ?
      "(./build/lemmy2-file-graphs-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 28 ?
      "(./build/lemmy2-files-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 27 ?
      "(./build/lemmy2-data-ranges-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 26 ?
      "(./build/lemmy2-declaration-graph-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 25 ?
      "(./build/lemmy2-surface-bodies-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 24 ?
      "(./build/lemmy2-expressions-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 23 ?
      "(./build/lemmy2-terms-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 22 ?
      "(./build/lemmy2-atoms-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 21 ?
      "(./build/lemmy2-postfix-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 20 ?
      "(./build/lemmy2-statements-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 19 ?
      "(./build/lemmy2-blocks-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 18 ?
      "(./build/lemmy2-definitions-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 17 ?
      "(./build/lemmy2-data-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 16 ?
      "(./build/lemmy2-core-source-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 15 ?
      "(./build/lemmy2-continuations-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 14 ?
      "(./build/lemmy2-parse-graph-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 13 ?
      "(./build/lemmy2-parser-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 12 ?
      "(./build/lemmy2-terminals-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 11 ?
      "(./build/lemmy2-patterns-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 10 ?
      "(./build/lemmy2-programs-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 9 ?
      "(./build/lemmy2-bodies-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 8 ?
      "(./build/lemmy2-headers-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 7 ?
      "(./build/lemmy2-arch-expressions-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 6 ?
      "(./build/lemmy2-instructions-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 5 ?
      "(./build/lemmy2-control-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 4 ?
      "(./build/lemmy2-declarations-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 3 ?
      "(./build/lemmy2-initializers-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 2 ?
      "(./build/lemmy2-types-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" : mode == 1 ?
      "(./build/lemmy2-read-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)" :
      "(./build/lemmy2-lex-quick < build/_tmp_lex2_input "
      "> build/_tmp_lex2_output 2> build/_tmp_lex2_error; "
      "printf '%d\\n' $? > build/_tmp_lex2_status)") != 0) goto finish;
  fp = fopen("build/_tmp_lex2_status", "rb");
  if (!fp) goto finish;
  if (fscanf(fp, "%d", code) != 1) goto finish;
  fclose(fp); fp = NULL;
  if (*code != 0 && mode != 30 && !(mode == 1 && *code == 3)) return NULL;
  fp = fopen("build/_tmp_lex2_output", "rb");
  if (fp) return fp;
finish:
  if (fp) fclose(fp);
  *code = -1;
  return NULL;
}

static FILE *lex2_observe(LemVal source, int mode, int *code) {
  return lex2_observe_command(source,mode,code,NULL);
}

LemVal lem_demand_fn_scan_lemmy2(LemVal source) {
  static const char *const kinds[] = {
    "TokKind.Ident", "TokKind.SsaName", "TokKind.SymName",
    "TokKind.MetaName", "TokKind.SymbolLit", "TokKind.HashPin",
    "TokKind.IntLit", "TokKind.FloatLit", "TokKind.StrLit", "TokKind.Delim",
    "TokKind.OpOrPunct", "TokKind.Anchor", "TokKind.Newline"
  };
  LemVal result[2], *rows = NULL;
  FILE *fp = NULL;
  size_t count = 0, capacity = 0;
  int code = -1, kind;
  result[0] = lem_mk_none();
  result[1] = lem_mk_i64(-1);
  fp = lex2_observe(source, 0, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  while ((kind = fgetc(fp)) != EOF) {
    uint64_t start, end, line, length, i;
    uint32_t names[3];
    LemVal fields[3], row[3];
    if ((unsigned)kind >= sizeof(kinds) / sizeof(kinds[0]) ||
        !lex2_word(fp, &start) || !lex2_word(fp, &end) ||
        !lex2_word(fp, &line) || !lex2_word(fp, &length) ||
        length > source.v.str.len * 2u || count >= source.v.str.len) goto invalid;
    fields[0] = lem_mk_enum(lem_intern_sym(kinds[kind]), 0u, NULL);
    fields[1] = lem_mk_list((size_t)length, NULL);
    fields[2] = lem_mk_u64(line);
    for (i = 0; i < length; i++) {
      int b = fgetc(fp);
      if (b == EOF) goto invalid;
      fields[1].v.seq->items[i] = lem_mk_u64((unsigned)b);
    }
    names[0] = lem_intern_sym("kind"); names[1] = lem_intern_sym("text");
    names[2] = lem_intern_sym("line");
    row[0] = lem_mk_rec(lem_intern_sym("Tok"), 3u, names, fields);
    row[1] = lem_mk_u64(start); row[2] = lem_mk_u64(end);
    if (count == capacity) {
      size_t next = capacity ? capacity * 2u : 64u;
      LemVal *grown;
      if (next <= capacity || next > SIZE_MAX / sizeof(*rows)) goto invalid;
      grown = (LemVal *)realloc(rows, next * sizeof(*rows));
      if (!grown) goto invalid;
      rows = grown; capacity = next;
    }
    rows[count++] = lem_mk_tuple(3u, row);
  }
  if (ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list(count, rows));
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(rows);
  return lem_mk_tuple(2u, result);
}

LemVal lem_demand_fn_read_lemmy2(LemVal source) {
  LemVal result[3], *rows = NULL;
  FILE *fp;
  uint64_t count, i;
  int code;
  result[0] = lem_mk_none();
  result[2] = lem_mk_u64(0);
  fp = lex2_observe(source, 1, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len) goto invalid;
  result[2] = lem_mk_u64(count);
  if (code == 0) {
    if (count > SIZE_MAX / sizeof(*rows)) goto invalid;
    rows = (LemVal *)malloc((size_t)(count ? count : 1u) * sizeof(*rows));
    if (!rows) goto invalid;
    for (i = 0; i < count; i++) {
      uint64_t mate, parent;
      LemVal row[2];
      if (!lex2_word(fp, &mate) || !lex2_word(fp, &parent) ||
          mate >= count || parent > count) goto invalid;
      row[0] = lem_mk_u64(mate); row[1] = lem_mk_u64(parent);
      rows[i] = lem_mk_tuple(2u, row);
    }
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  if (code == 0) result[0] = lem_mk_some(lem_mk_list((size_t)count, rows));
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(rows);
  return lem_mk_tuple(3u, result);
}

LemVal lem_demand_fn_index_core_types_lemmy2(LemVal source) {
  LemVal result[2], *rows = NULL;
  FILE *fp;
  uint64_t count, i;
  int code;
  result[0] = lem_mk_none();
  fp = lex2_observe(source, 2, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      count > SIZE_MAX / sizeof(*rows)) goto invalid;
  rows = (LemVal *)malloc((size_t)(count ? count : 1u) * sizeof(*rows));
  if (!rows) goto invalid;
  for (i = 0; i < count; i++) {
    LemVal row[8];
    unsigned field;
    int tag = fgetc(fp);
    if (tag < 0 || tag > 15) goto invalid;
    row[0] = lem_mk_u64((unsigned)tag);
    for (field = 1; field < 8; field++) {
      uint64_t value;
      if (!lex2_word(fp, &value) || value > count) goto invalid;
      row[field] = lem_mk_u64(value);
    }
    rows[i] = lem_mk_tuple(8u, row);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)count, rows));
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(rows);
  return lem_mk_tuple(2u, result);
}
LemVal lem_demand_fn_index_core_arch_expressions_lemmy2(LemVal source) {
  LemVal result[2], *rows = NULL;
  FILE *fp;
  uint64_t count, i;
  int code;
  result[0] = lem_mk_none();
  fp = lex2_observe(source, 7, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      count > SIZE_MAX / sizeof(*rows)) goto invalid;
  rows = (LemVal *)malloc((size_t)(count ? count : 1u) * sizeof(*rows));
  if (!rows) goto invalid;
  for (i = 0; i < count; i++) {
    LemVal row[9];
    unsigned field;
    int tag = fgetc(fp);
    if (tag < 0 || tag > 12) goto invalid;
    row[0] = lem_mk_u64((unsigned)tag);
    for (field = 1; field < 9; field++) {
      uint64_t value;
      if (!lex2_word(fp, &value) || value > count) goto invalid;
      row[field] = lem_mk_u64(value);
    }
    rows[i] = lem_mk_tuple(9u, row);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)count, rows));
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(rows);
  return lem_mk_tuple(2u, result);
}
/* A quoted query, view flag, and comma precede the source on its first line.
   The comma resets expression-ending lexer state to the standalone-source state.
   Hex escapes keep arbitrary query bytes from changing the source token view. */
LemVal lem_demand_fn_match_terminals_lemmy2(LemVal source, LemVal word, LemVal drop) {
  static const char hex[] = "0123456789abcdef";
  LemVal result[2], *rows = NULL;
  char *input = NULL;
  FILE *fp = NULL;
  uint64_t count, i;
  size_t n, j;
  int code;
  result[0] = lem_mk_none();
  result[1] = lem_mk_i64(-1);
  if (source.v.str.len > SIZE_MAX - 6u ||
      word.v.str.len > (SIZE_MAX - 6u - source.v.str.len) / 4u) goto finish;
  n = 4u * word.v.str.len + 6u + source.v.str.len;
  input = (char *)malloc(n);
  if (!input) goto finish;
  input[0] = '"';
  for (j = 0; j < word.v.str.len; j++) {
    unsigned char b = (unsigned char)word.v.str.data[j];
    input[1u + 4u*j] = '\\'; input[2u + 4u*j] = 'x';
    input[3u + 4u*j] = hex[b >> 4]; input[4u + 4u*j] = hex[b & 15u];
  }
  j = 1u + 4u * word.v.str.len;
  input[j++] = '"'; input[j++] = ' '; input[j++] = drop.v.b ? '1' : '0'; input[j++] = ','; input[j++] = ' ';
  memcpy(input + j, source.v.str.data, source.v.str.len);
  fp = lex2_observe(lem_mk_str_n(input, n), 12, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      count >= SIZE_MAX / sizeof(*rows)) goto invalid;
  rows = (LemVal *)malloc(((size_t)count + 1u) * sizeof(*rows));
  if (!rows) goto invalid;
  for (i = 0; i <= count; i++) {
    LemVal row[47];
    unsigned field;
    for (field = 0; field < 47; field++) {
      uint64_t value;
      if (!lex2_word(fp, &value) || value > (count > 2u ? count : 2u)) goto invalid;
      row[field] = lem_mk_u64(value);
    }
    rows[i] = lem_mk_list(47u, row);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)count + 1u, rows));
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(input);
  free(rows);
  return lem_mk_tuple(2u, result);
}
static LemVal lex2_parse_production(LemVal source, LemVal production, unsigned view) {
  static const char hex[] = "0123456789abcdef";
  LemVal result[4], *rows = NULL;
  LemVal word = lem_mk_str(lem_sym_str(production.v.sym));
  char *input = NULL;
  FILE *fp = NULL;
  uint64_t count, used, matches, i, previous = 0;
  size_t n, j;
  int code;
  result[0] = lem_mk_none();
  result[1] = lem_mk_i64(-1);
  result[2] = lem_mk_u64(0);
  result[3] = lem_mk_u64(0);
  if (source.v.str.len > SIZE_MAX - 6u ||
      word.v.str.len > (SIZE_MAX - 6u - source.v.str.len) / 4u) goto finish;
  n = 4u * word.v.str.len + 6u + source.v.str.len;
  input = (char *)malloc(n);
  if (!input) goto finish;
  input[0] = '"';
  for (j = 0; j < word.v.str.len; j++) {
    unsigned char b = (unsigned char)word.v.str.data[j];
    input[1u + 4u*j] = '\\'; input[2u + 4u*j] = 'x';
    input[3u + 4u*j] = hex[b >> 4]; input[4u + 4u*j] = hex[b & 15u];
  }
  j = 1u + 4u * word.v.str.len;
  input[j++] = '"'; input[j++] = ' '; input[j++] = (char)('0' + view); input[j++] = ','; input[j++] = ' ';
  memcpy(input + j, source.v.str.data, source.v.str.len);
  fp = lex2_observe(lem_mk_str_n(input, n), 13, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &used) || used > 1048576u ||
      !lex2_word(fp, &matches) || matches > count + 1u ||
      matches > SIZE_MAX / sizeof(*rows)) goto invalid;
  rows = (LemVal *)malloc(((size_t)matches + 1u) * sizeof(*rows));
  if (!rows) goto invalid;
  for (i = 0; i < matches; i++) {
    uint64_t value;
    if (!lex2_word(fp, &value) || value > count || (i && value <= previous)) goto invalid;
    rows[i] = lem_mk_u64(value);
    previous = value;
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)matches, rows));
  result[2] = lem_mk_u64(count);
  result[3] = lem_mk_u64(used);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(input);
  free(rows);
  return lem_mk_tuple(4u, result);
}

LemVal lem_demand_fn_parse_lemmy2(LemVal source, LemVal production, LemVal drop) {
  return lex2_parse_production(source, production, drop.v.b ? 1u : 0u);
}
LemVal lem_demand_fn_parse_source_lemmy2(LemVal source, LemVal production) {
  return lex2_parse_production(source, production, 2u);
}

/* Instruction graph observations exercise the same compiled parser with tiny
   grammars, arbitrary entry/start IDs, and explicitly bounded caller storage. */
LemVal lem_demand_fn_parse_graph_lemmy2(LemVal source, LemVal instructions, LemVal words,
                                     LemVal entry, LemVal begin, LemVal capacity, LemVal buckets) {
  static const char hex[] = "0123456789abcdef";
  LemVal result[4], *ends = NULL;
  char *input = NULL;
  FILE *fp = NULL;
  size_t n, at = 0, i;
  uint64_t params[4], count, used, status, matches, previous = 0;
  LemVal args[4];
  int code, written;
  result[0] = lem_mk_none(); result[1] = lem_mk_i64(-1);
  result[2] = lem_mk_u64(0); result[3] = lem_mk_u64(0);
  args[0] = entry; args[1] = begin; args[2] = capacity; args[3] = buckets;
  for (i = 0; i < 4; i++) {
    params[i] = lem_big_to_u64(args[i].v.big);
    if (params[i] > 99999999u) goto finish;
  }
  if (source.v.str.len > 1048576u || instructions.v.seq->len > 4097u || words.v.str.len > 65536u)
    goto finish;
  n = source.v.str.len + instructions.v.seq->len * 16u + words.v.str.len * 4u + 128u;
  input = (char *)malloc(n);
  if (!input) goto finish;
  input[at++] = '"';
  for (i = 0; i < instructions.v.seq->len; i++) {
    uint64_t value = lem_big_to_u64(instructions.v.seq->items[i].v.big);
    unsigned j;
    if (value > UINT32_MAX) goto finish;
    for (j = 0; j < 4; j++) {
      unsigned b = (unsigned)((value >> (8u * j)) & 255u);
      input[at++] = '\\'; input[at++] = 'x';
      input[at++] = hex[b >> 4]; input[at++] = hex[b & 15u];
    }
  }
  input[at++] = '"'; input[at++] = ' '; input[at++] = '"';
  for (i = 0; i < words.v.str.len; i++) {
    unsigned b = (unsigned char)words.v.str.data[i];
    input[at++] = '\\'; input[at++] = 'x';
    input[at++] = hex[b >> 4]; input[at++] = hex[b & 15u];
  }
  input[at++] = '"';
  written = snprintf(input + at, n - at, " %lu %lu %lu %lu, ",
      (unsigned long)params[0], (unsigned long)params[1],
      (unsigned long)params[2], (unsigned long)params[3]);
  if (written < 0 || (size_t)written >= n - at) goto finish;
  at += (size_t)written;
  memcpy(input + at, source.v.str.data, source.v.str.len); at += source.v.str.len;
  fp = lex2_observe(lem_mk_str_n(input, at), 14, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &status) || status > 2u ||
      !lex2_word(fp, &used) || used > params[2] ||
      !lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &matches) || matches > count + 1u || (status && matches)) goto invalid;
  ends = (LemVal *)malloc(((size_t)matches + 1u) * sizeof(*ends));
  if (!ends) goto invalid;
  for (i = 0; i < matches; i++) {
    uint64_t value;
    if (!lex2_word(fp, &value) || value > count || (i && value <= previous)) goto invalid;
    ends[i] = lem_mk_u64(value); previous = value;
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  if (status == 0) result[0] = lem_mk_some(lem_mk_list((size_t)matches, ends));
  result[2] = lem_mk_u64(status); result[3] = lem_mk_u64(used);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(input); free(ends);
  return lem_mk_tuple(4u, result);
}

LemVal lem_demand_fn_filter_lemmy2(LemVal source) {
  LemVal result[3], *ids = NULL;
  FILE *fp;
  uint64_t count, used, i, previous = 0;
  int code;
  result[0] = lem_mk_none(); result[2] = lem_mk_u64(0);
  fp = lex2_observe(source, 15, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &used) || used > count ||
      used >= SIZE_MAX / sizeof(*ids)) goto invalid;
  ids = (LemVal *)malloc(((size_t)used + 1u) * sizeof(*ids));
  if (!ids) goto invalid;
  for (i = 0; i < used; i++) {
    uint64_t id;
    if (!lex2_word(fp, &id) || id >= count || (i && id <= previous)) goto invalid;
    ids[i] = lem_mk_u64(id); previous = id;
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)used, ids));
  result[2] = lem_mk_u64(count);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(ids);
  return lem_mk_tuple(3u, result);
}

LemVal lem_demand_fn_index_patterns_lemmy2(LemVal source) {
  LemVal result[2], *rows = NULL;
  FILE *fp;
  uint64_t count, i;
  int code;
  result[0] = lem_mk_none();
  fp = lex2_observe(source, 11, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      count > SIZE_MAX / sizeof(*rows)) goto invalid;
  rows = (LemVal *)malloc((size_t)(count ? count : 1u) * sizeof(*rows));
  if (!rows) goto invalid;
  for (i = 0; i < count; i++) {
    LemVal row[7];
    unsigned field;
    int tag = fgetc(fp);
    if (tag < 0 || tag > 8) goto invalid;
    row[0] = lem_mk_u64((unsigned)tag);
    for (field = 1; field < 7; field++) {
      uint64_t value;
      if (!lex2_word(fp, &value) || value > count) goto invalid;
      row[field] = lem_mk_u64(value);
    }
    rows[i] = lem_mk_tuple(7u, row);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)count, rows));
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(rows);
  return lem_mk_tuple(2u, result);
}
LemVal lem_demand_fn_index_core_initializers_lemmy2(LemVal source) {
  LemVal result[2], *rows = NULL;
  FILE *fp;
  uint64_t count, i;
  int code;
  result[0] = lem_mk_none();
  fp = lex2_observe(source, 3, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      count > SIZE_MAX / sizeof(*rows)) goto invalid;
  rows = (LemVal *)malloc((size_t)(count ? count : 1u) * sizeof(*rows));
  if (!rows) goto invalid;
  for (i = 0; i < count; i++) {
    LemVal row[6];
    unsigned field;
    int tag = fgetc(fp);
    if (tag < 0 || tag > 13) goto invalid;
    row[0] = lem_mk_u64((unsigned)tag);
    for (field = 1; field < 6; field++) {
      uint64_t value;
      if (!lex2_word(fp, &value) || value > count) goto invalid;
      row[field] = lem_mk_u64(value);
    }
    rows[i] = lem_mk_tuple(6u, row);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)count, rows));
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(rows);
  return lem_mk_tuple(2u, result);
}
LemVal lem_demand_fn_index_core_declarations_lemmy2(LemVal source) {
  LemVal result[2], *rows = NULL;
  FILE *fp;
  uint64_t count, i;
  int code;
  result[0] = lem_mk_none();
  fp = lex2_observe(source, 4, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      count > SIZE_MAX / sizeof(*rows)) goto invalid;
  rows = (LemVal *)malloc((size_t)(count ? count : 1u) * sizeof(*rows));
  if (!rows) goto invalid;
  for (i = 0; i < count; i++) {
    LemVal row[12];
    unsigned field;
    int tag = fgetc(fp);
    if (tag < 0 || tag > 3) goto invalid;
    row[0] = lem_mk_u64((unsigned)tag);
    for (field = 1; field < 12; field++) {
      uint64_t value;
      if (!lex2_word(fp, &value) || value > count) goto invalid;
      row[field] = lem_mk_u64(value);
    }
    rows[i] = lem_mk_tuple(12u, row);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)count, rows));
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(rows);
  return lem_mk_tuple(2u, result);
}
static LemVal lex2_syntax_events(LemVal source, int mode, uint64_t max_tag, uint64_t max_role) {
  LemVal result[3], *rows = NULL;
  FILE *fp;
  uint64_t count, tag, used, i, previous = 0;
  int code;
  result[0] = lem_mk_none();
  result[1] = lem_mk_u64(0);
  fp = lex2_observe(source, mode, &code);
  result[2] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &tag) || tag < 1 || tag > max_tag ||
      !lex2_word(fp, &used) || used > count ||
      used > SIZE_MAX / sizeof(*rows)) goto invalid;
  rows = (LemVal *)malloc((size_t)(used ? used : 1u) * sizeof(*rows));
  if (!rows) goto invalid;
  for (i = 0; i < used; i++) {
    uint64_t role, token;
    LemVal row[2];
    if (!lex2_word(fp, &role) || role < 1 || role > max_role ||
        !lex2_word(fp, &token) || token >= count ||
        (i && token <= previous)) goto invalid;
    previous = token;
    row[0] = lem_mk_u64(role); row[1] = lem_mk_u64(token);
    rows[i] = lem_mk_tuple(2u, row);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)used, rows));
  result[1] = lem_mk_u64(tag);
  goto finish;
invalid:
  result[2] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(rows);
  return lem_mk_tuple(3u, result);
}
LemVal lem_demand_fn_read_core_terminator_lemmy2(LemVal source) {
  return lex2_syntax_events(source, 5, 7, 7);
}
LemVal lem_demand_fn_read_core_instruction_lemmy2(LemVal source) {
  return lex2_syntax_events(source, 6, 42, 14);
}

static LemVal lex2_range(uint64_t begin, uint64_t end) {
  LemVal values[2];
  values[0] = lem_mk_u64(begin); values[1] = lem_mk_u64(end);
  return lem_mk_tuple(2u, values);
}

static LemVal lex2_data_observe(LemVal source, int ranged, uint64_t begin, uint64_t end) {
  static const char *const fields[] = {"begin", "end", "syntax"};
  LemVal result[3], *nodes = NULL;
  uint64_t count, written, i, previous = 0;
  FILE *fp = NULL;
  char *input = NULL;
  int code, header;
  result[0] = lem_mk_none(); result[2] = lem_mk_u64(0);
  result[1] = lem_mk_i64(-1);
  if (ranged) {
    if (source.v.str.len > 1048576u) goto finish;
    input = (char *)malloc(source.v.str.len + 96u);
    if (!input) goto finish;
    header = snprintf(input, 96u, "\"lemmy_file\" %llu %llu,", (unsigned long long)begin, (unsigned long long)end);
    if (header < 0 || header >= 96) goto finish;
    memcpy(input + header, source.v.str.data, source.v.str.len);
    fp = lex2_observe(lem_mk_str_n(input, (size_t)header + source.v.str.len), 27, &code);
  } else fp = lex2_observe(source, 17, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &written) || !written || written > count ||
      written > SIZE_MAX / sizeof(*nodes)) goto invalid;
  if (!ranged) end = count;
  if (begin >= end || end > count) goto invalid;
  nodes = (LemVal *)malloc((size_t)written * sizeof(*nodes));
  if (!nodes) goto invalid;
  for (i = 0; i < written; i++) {
    uint64_t f[8], j;
    LemVal values[3], args[4];
    const char *tag;
    size_t arity;
    for (j = 0; j < 8; j++) if (!lex2_word(fp, &f[j])) goto invalid;
    if (f[0] < 1 || f[0] > 5 || f[1] < begin || f[1] >= f[2] || f[2] > end ||
        f[3] > count || f[4] > f[5] || f[5] > count || f[6] > count || f[7] > 1 ||
        (i ? f[0] < 3 || f[1] < previous : f[0] > 2 || f[1] != begin || f[2] != end)) goto invalid;
    previous = i ? f[2] : 0;
    values[0] = lem_mk_u64(f[1]); values[1] = lem_mk_u64(f[2]);
    if (f[0] <= 2) {
      if (f[3] >= f[4] || f[5] > f[6] || f[6] >= end - 1u) goto invalid;
      if (f[0] == 1) {
        tag = "DataSyntax.Record"; arity = 4;
        args[0] = lem_mk_bool((int)f[7]); args[1] = lem_mk_u64(f[3]);
        args[2] = lex2_range(f[4], f[5]); args[3] = lex2_range(f[6] + 1u, end - 1u);
      } else {
        if (f[7]) goto invalid;
        tag = "DataSyntax.Enumeration"; arity = 3;
        args[0] = lem_mk_u64(f[3]); args[1] = lex2_range(f[4], f[5]);
        args[2] = lex2_range(f[6] + 1u, end - 1u);
      }
    } else if (f[0] == 3) {
      if (f[3] != f[1] || f[4] <= f[1] || f[5] != f[2] || f[7]) goto invalid;
      tag = "DataSyntax.Field"; arity = 2;
      args[0] = lem_mk_u64(f[3]); args[1] = lex2_range(f[4], f[5]);
    } else if (f[0] == 4) {
      if (f[3] != f[1] ||
          (f[7] ? f[4] <= f[1] || f[5] >= f[2] : f[4] != count || f[5] != count) ||
          (f[6] != count && (f[6] <= f[1] || f[6] >= f[2]))) goto invalid;
      tag = "DataSyntax.Variant"; arity = 3;
      args[0] = lem_mk_u64(f[3]);
      args[1] = f[7] ? lem_mk_some(lex2_range(f[4], f[5])) : lem_mk_none();
      args[2] = f[6] != count ? lem_mk_some(lex2_range(f[6], f[2])) : lem_mk_none();
    } else {
      if (f[3] != count || f[4] <= f[1] || f[5] != f[2] || f[7]) goto invalid;
      tag = "DataSyntax.Invariant"; arity = 1;
      args[0] = lex2_range(f[4], f[5]);
    }
    values[2] = lem_mk_enum(lem_intern_sym(tag), arity, args);
    nodes[i] = mk_rec_pairs("DataSyntaxNode", 3u, fields, values);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)written, nodes));
  result[2] = lem_mk_u64(count);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(nodes);
  free(input);
  return lem_mk_tuple(3u, result);
}

LemVal lem_demand_fn_read_data_lemmy2(LemVal source) {
  return lex2_data_observe(source, 0, 0, 0);
}
LemVal lem_demand_fn_read_data_range_lemmy2(LemVal source, LemVal begin, LemVal end) {
  LemBig *limit = lem_big_from_u64(source.v.str.len);
  if (lem_big_cmp(begin.v.big, end.v.big) >= 0 || lem_big_cmp(end.v.big, limit) > 0) {
    LemVal result[3] = {lem_mk_none(), lem_mk_i64(5), lem_mk_u64(0)};
    return lem_mk_tuple(3u, result);
  }
  return lex2_data_observe(source, 1, lem_big_to_u64(begin.v.big), lem_big_to_u64(end.v.big));
}

/* File-level syntax observations keep all productions for each item span. */
static const char *const lex2_file_productions[] = {
    "include_decl", "struct_decl", "type_decl", "enum_decl", "def_decl",
    "thm_decl", "proof_decl", "demand_decl", "shell_decl", "bundle_decl",
    "choices_decl", "trace_decl", "class_decl", "instance_decl", "mvs_cap",
    "mvs_handler", "ssa_cap", "ssa_handler", "fn_decl", "resource_decl",
    "place_decl", "impl_place", "form_decl", "surface_global", "core_decl", "form_use_decl"
  };
static LemVal lex2_file_items(LemVal source, uint64_t capacity) {
  LemVal result[3], *items = NULL;
  uint32_t names[3];
  uint64_t count, written, i, previous = 0;
  char header[80], *input = NULL;
  int header_size, code;
  FILE *fp = NULL;
  result[0] = lem_mk_none(); result[1] = lem_mk_i64(-1); result[2] = lem_mk_u64(0);
  header_size = snprintf(header, sizeof(header), "\"lemmy_file\" %llu,",
    (unsigned long long)capacity);
  if (header_size < 0 || (size_t)header_size >= sizeof(header) ||
      source.v.str.len > SIZE_MAX - (size_t)header_size) goto invalid;
  input = (char *)malloc((size_t)header_size + source.v.str.len);
  if (!input) goto invalid;
  memcpy(input, header, (size_t)header_size);
  memcpy(input + header_size, source.v.str.data, source.v.str.len);
  fp = lex2_observe(lem_mk_str_n(input, (size_t)header_size + source.v.str.len), 28, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &written) || written > count || written > capacity ||
      written > SIZE_MAX / sizeof(*items)) goto invalid;
  items = (LemVal *)malloc((size_t)(written ? written : 1) * sizeof(*items));
  if (!items) goto invalid;
  names[0] = lem_intern_sym("begin"); names[1] = lem_intern_sym("end");
  names[2] = lem_intern_sym("productions");
  for (i = 0; i < written; i++) {
    uint64_t begin, end, mask;
    LemVal fields[3], alternatives[26];
    size_t n = 0, j;
    if (!lex2_word(fp, &begin) || !lex2_word(fp, &end) || !lex2_word(fp, &mask) ||
        begin < previous || begin >= end || end > count || mask == 0 ||
        mask >= (UINT64_C(1) << 26)) goto invalid;
    for (j = 0; j < 26; j++)
      if (mask & (UINT64_C(1) << j)) alternatives[n++] = lem_mk_sym(lex2_file_productions[j]);
    fields[0] = lem_mk_u64(begin); fields[1] = lem_mk_u64(end);
    fields[2] = lem_mk_list(n, alternatives);
    items[i] = lem_mk_rec(lem_intern_sym("FileSyntaxItem"), 3u, names, fields);
    previous = end;
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)written, items)); result[2] = lem_mk_u64(count);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(items); free(input);
  return lem_mk_tuple(3u, result);
}
LemVal lem_demand_fn_read_file_items_lemmy2(LemVal source) {
  return lex2_file_items(source, 99999999u);
}
LemVal lem_demand_fn_read_file_items_limited_lemmy2(LemVal source, LemVal capacity) {
  LemBig *limit = lem_big_from_u64(99999999u);
  uint64_t n = lem_big_cmp(capacity.v.big, limit) > 0 ? 99999999u : lem_big_to_u64(capacity.v.big);
  return lex2_file_items(source, n);
}

LemVal lem_demand_fn_read_definition_lemmy2(LemVal source) {
  static const char *const fields[] = {"begin", "end", "syntax"};
  static const char *const tags[] = {
    "DefinitionSyntax.Definition", "DefinitionSyntax.Shell", "DefinitionSyntax.Parameter",
    "DefinitionSyntax.ReturnType", "DefinitionSyntax.Effects", "DefinitionSyntax.Requires",
    "DefinitionSyntax.Ensures", "DefinitionSyntax.Decreases", "DefinitionSyntax.Body"
  };
  LemVal result[3], *nodes = NULL;
  uint64_t count, written, i, previous = 0;
  FILE *fp;
  int code;
  result[0] = lem_mk_none(); result[2] = lem_mk_u64(0);
  fp = lex2_observe(source, 18, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &written) || written < 3 || written > count ||
      written > SIZE_MAX / sizeof(*nodes)) goto invalid;
  nodes = (LemVal *)malloc((size_t)written * sizeof(*nodes));
  if (!nodes) goto invalid;
  for (i = 0; i < written; i++) {
    uint64_t f[8], j;
    LemVal values[3], args[3];
    size_t arity;
    for (j = 0; j < 8; j++) if (!lex2_word(fp, &f[j])) goto invalid;
    if (f[0] < 1 || f[0] > 9 || f[1] >= f[2] || f[2] > count ||
        f[3] > f[4] || f[4] > count || f[5] > f[6] || f[6] > count || f[7] > 1 ||
        (i ? f[0] < 3 || f[1] < previous : f[0] > 2 || f[1] || f[2] != count)) goto invalid;
    previous = i ? f[2] : 0;
    values[0] = lem_mk_u64(f[1]); values[1] = lem_mk_u64(f[2]);
    if (f[0] <= 2) {
      if (f[3] >= f[4] || f[4] != f[5]) goto invalid;
      arity = 3;
      args[0] = lem_mk_bool((int)f[7]); args[1] = lex2_range(f[3], f[4]);
      args[2] = lex2_range(f[5], f[6]);
    } else if (f[0] == 3) {
      if (f[3] != f[1] + f[7] || f[4] != f[3] + 1u ||
          f[5] != f[4] + 1u || f[6] != f[2]) goto invalid;
      arity = 3;
      args[0] = lem_mk_bool((int)f[7]); args[1] = lem_mk_u64(f[3]);
      args[2] = lex2_range(f[5], f[6]);
    } else {
      if (f[3] != count || f[4] != count || f[7]) goto invalid;
      if (f[0] == 9) {
        if (i + 1u != written || f[2] != count || f[5] != f[1] + 1u || f[6] != count - 1u) goto invalid;
      } else if (f[5] != f[1] + (f[0] == 4 ? 0u : 1u) || f[6] != f[2]) goto invalid;
      arity = 1;
      args[0] = lex2_range(f[5], f[6]);
    }
    values[2] = lem_mk_enum(lem_intern_sym(tags[f[0] - 1u]), arity, args);
    nodes[i] = mk_rec_pairs("DefinitionSyntaxNode", 3u, fields, values);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)written, nodes));
  result[2] = lem_mk_u64(count);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(nodes);
  return lem_mk_tuple(3u, result);
}

static LemVal lex2_atom_observe(LemVal source, const char *production, uint64_t query_begin, uint64_t query_end) {
  static const char *const fields[] = {"kind", "parts"};
  static const char *const part_fields[] = {"role", "begin", "end"};
  static const char *const kinds[] = {
    "", "word", "ssa", "symbol_name", "meta", "symbol_literal", "integer", "float", "string", "special",
    "parentheses", "typed_parentheses", "list", "angle", "array_shape", "vector_shape", "aggregate",
    "packed", "record", "update", "refinement", "pure_quote", "semantic_quote", "address",
    "fnptr", "match", "with", "cpu", "lower"
  };
  static const char *const roles[] = {
    "", "leaf", "head", "element", "field_name", "value", "base", "binder", "type", "predicate",
    "extent", "element_type", "", "row_tail", "parameter", "result", "abi", "body", "handler",
    "scrutinee", "arm", "feature", "lower_clause"
  };
  LemVal result[3], values[2], *parts = NULL;
  uint64_t count, kind, n, i, previous = query_begin;
  FILE *fp = NULL;
  char *input = NULL;
  int code, header;
  result[0] = lem_mk_none(); result[2] = lem_mk_u64(0);
  result[1] = lem_mk_i64(-1);
  if (source.v.str.len > 1048576u) goto finish;
  input = (char *)malloc(source.v.str.len + 96u);
  if (!input) goto finish;
  header = snprintf(input, 96u, "\"%s\" %llu %llu,", production,
                    (unsigned long long)query_begin, (unsigned long long)query_end);
  if (header < 0 || header >= 96) goto finish;
  memcpy(input + header, source.v.str.data, source.v.str.len);
  fp = lex2_observe(lem_mk_str_n(input, (size_t)header + source.v.str.len), 22, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || !count || count > source.v.str.len ||
      !lex2_word(fp, &kind) || !kind || kind > 28 ||
      !lex2_word(fp, &n) || n > count || n > SIZE_MAX / sizeof(*parts)) goto invalid;
  if (query_end && (query_begin >= query_end || query_end > count)) goto invalid;
  if (n) {
    parts = (LemVal *)malloc((size_t)n * sizeof(*parts));
    if (!parts) goto invalid;
  }
  for (i = 0; i < n; i++) {
    uint64_t role, begin, end;
    LemVal pv[3];
    if (!lex2_word(fp, &role) || !lex2_word(fp, &begin) || !lex2_word(fp, &end) ||
        role < 1 || role > 22 || role == 12 || begin < previous || begin >= end || end > (query_end ? query_end : count)) goto invalid;
    previous = end;
    pv[0] = lem_mk_sym(roles[role]); pv[1] = lem_mk_u64(begin); pv[2] = lem_mk_u64(end);
    parts[i] = mk_rec_pairs("AtomPartSyntax", 3u, part_fields, pv);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  values[0] = lem_mk_sym(kinds[kind]); values[1] = lem_mk_list((size_t)n, parts);
  result[0] = lem_mk_some(mk_rec_pairs("AtomSyntax", 2u, fields, values));
  result[2] = lem_mk_u64(count);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(parts);
  free(input);
  return lem_mk_tuple(3u, result);
}

LemVal lem_demand_fn_read_atom_lemmy2(LemVal source) {
  return lex2_atom_observe(source, "term_atom", 0, 0);
}

LemVal lem_demand_fn_read_atom_range_lemmy2(LemVal source, LemVal begin, LemVal end) {
  LemBig *limit = lem_big_from_u64(source.v.str.len);
  if (lem_big_cmp(begin.v.big, end.v.big) >= 0 || lem_big_cmp(end.v.big, limit) > 0) {
    LemVal result[3] = {lem_mk_none(), lem_mk_i64(5), lem_mk_u64(0)};
    return lem_mk_tuple(3u, result);
  }
  return lex2_atom_observe(source, "def_decl", lem_big_to_u64(begin.v.big), lem_big_to_u64(end.v.big));
}

static const char *lex2_expression_kind(uint64_t family, uint64_t kind) {
  static const char *const terms[] = {"", "postfix", "binding", "conditional", "lambda", "forall", "exists", "signature", "operator", "ternary"};
  static const char *const atoms[] = {"", "word", "ssa", "symbol_name", "meta", "symbol_literal", "integer", "float", "string", "special", "parentheses", "typed_parentheses", "list", "angle", "array_shape", "vector_shape", "aggregate", "packed", "record", "update", "refinement", "pure_quote", "semantic_quote", "address", "fnptr", "match", "with", "cpu", "lower"};
  static const char *const steps[] = {"", "", "field", "call", "brackets", "alignment"};
  static const char *const jux[] = {"", "leaf", "pure_quote", "semantic_quote"};
  static const char *const statements[] = {"", "let", "var", "slot", "if", "while", "for", "with", "defer", "assert", "return", "break", "continue", "assign", "store", "expression", "form"};
  static const char *const declarations[] = {"", "definition", "opaque_definition", "shell", "total_shell", "record", "packed_record", "enumeration"};
  static const char *const patterns[] = {"", "path", "integer", "negative", "string", "symbol", "ssa", "tuple", "list", "constructor", "cons"};
  if (family == 10 && kind >= 1 && kind <= 7) return declarations[kind];
  if (family == 12 && kind == 1) return "named";
  if (family == 13 && (kind == 1 || kind == 2)) return kind == 1 ? "bare" : "payload";
  if (family == 17 && kind >= 1 && kind <= 10) return patterns[kind];
  if (family == 16 && kind == 1) return "arm";
  if (family == 14 && kind == 1) return "list";
  if (family == 15 && (kind == 1 || kind == 2)) return kind == 1 ? "value" : "parameter";
  if (family == 11 && (kind == 1 || kind == 2)) return kind == 1 ? "plain" : "mutable";
  if (family == 8 && kind == 1) return "list";
  if (family == 9 && kind >= 1 && kind <= 16) return statements[kind];
  if (family == 1 && kind >= 1 && kind <= 9) return terms[kind];
  if (family == 2 && kind == 1) return "chain";
  if (family == 3 && kind >= 1 && kind <= 28) return atoms[kind];
  if (family == 4 && kind >= 2 && kind <= 5) return steps[kind];
  if (family == 5 && (kind == 1 || kind == 2)) return kind == 1 ? "plain" : "mut";
  if (family == 6 && kind >= 1 && kind <= 3) return jux[kind];
  if (family == 7 && (kind == 1 || kind == 2)) return kind == 1 ? "plain" : "aligned";
  return NULL;
}
static const char *lex2_expression_role(uint64_t family, uint64_t role) {
  static const char *const terms[] = {"", "prefix", "postfix", "pattern", "type", "value", "body", "condition", "then", "else", "parameter", "binders", "signature", "operator", "right"};
  static const char *const posts[] = {"", "atom", "field", "call", "brackets", "alignment", "juxtaposition"};
  static const char *const atoms[] = {"", "leaf", "head", "element", "field_name", "value", "base", "binder", "type", "predicate", "extent", "element_type", "", "row_tail", "parameter", "result", "abi", "body", "handler", "scrutinee", "arm", "feature", "lower_clause"};
  static const char *const steps[] = {"", "field_name", "argument", "alignment"};
  static const char *const statements[] = {"", "binder", "type", "value", "place", "operator", "condition", "body", "otherwise", "invariant", "decreases", "iterable", "handler", "catch_name", "catch_body", "predicate", "proof", "gate", "expression", "form"};
  static const char *const declarations[] = {"", "name", "statics", "parameter", "result", "effects", "requires", "ensures", "decreases", "body", "field", "variant", "invariant"};
  if (family == 10 && role >= 1 && role <= 12) return declarations[role];
  if (family == 12 && (role == 1 || role == 2)) return role == 1 ? "name" : "type";
  if (family == 13 && role >= 1 && role <= 3) return role == 1 ? "name" : role == 2 ? "payload" : "invariant";
  if (family == 17 && role >= 1 && role <= 3) return role == 1 ? "name" : role == 2 ? "literal" : "element";
  if (family == 16 && (role == 1 || role == 2)) return role == 1 ? "pattern" : "body";
  if (family == 14 && role == 1) return "element";
  if (family == 15 && (role == 1 || role == 2)) return role == 1 ? "value" : "parameter";
  if (family == 11 && (role == 1 || role == 2)) return role == 1 ? "name" : "type";
  if (family == 8 && role == 1) return "statement";
  if (family == 9 && role >= 1 && role <= 19) return statements[role];
  if (family == 1 && role >= 1 && role <= 14) return terms[role];
  if (family == 2 && role >= 1 && role <= 6) return posts[role];
  if (family == 3 && role >= 1 && role <= 22 && role != 12) return atoms[role];
  if (family == 4 && role >= 1 && role <= 3) return steps[role];
  if (family == 5 && role == 1) return "value";
  if (family == 6 && (role == 1 || role == 2)) return role == 1 ? "leaf" : "body";
  if (family == 7 && (role == 1 || role == 2)) return role == 1 ? "value" : "alignment";
  return NULL;
}
static LemVal lex2_graph_observe(LemVal source, int graph_kind, const char *production, uint64_t begin, uint64_t end, uint64_t node_limit, uint64_t part_limit) {
  static const char *const families[] = {"", "term", "postfix", "atom", "step", "argument", "juxtaposition", "aggregate_element", "block", "statement", "declaration", "parameter", "field", "variant", "payload", "payload_item", "match_arm", "pattern"};
  static const char *const node_fields[] = {"family", "kind", "begin", "end", "status", "parts"};
  static const char *const part_fields[] = {"role", "begin", "end", "child"};
  LemVal result[3], *nodes = NULL, *parts = NULL, *items = NULL;
  uint64_t item_limit = begin, item_count = 0, *item_words = NULL;
  unsigned char *incoming = NULL;
  int forest = graph_kind == 3;
  uint64_t count, n, p, i, j, consumed = 0, next_child = 1, *words = NULL;
  FILE *fp = NULL;
  char *input = NULL;
  int code, header;
  result[0] = lem_mk_none(); result[1] = lem_mk_i64(-1); result[2] = lem_mk_u64(0);
  if (source.v.str.len > 1048576u) goto finish;
  input = (char *)malloc(source.v.str.len + 128u);
  if (!input) goto finish;
  if (forest) header = snprintf(input, 128u, "\"%s\" %llu %llu %llu,", production,
                    (unsigned long long)item_limit,
                    (unsigned long long)node_limit, (unsigned long long)part_limit);
  else header = snprintf(input, 128u, "\"%s\" %llu %llu %llu %llu,", production,
                    (unsigned long long)begin, (unsigned long long)end,
                    (unsigned long long)node_limit, (unsigned long long)part_limit);
  if (header < 0 || header >= 128) goto finish;
  memcpy(input + header, source.v.str.data, source.v.str.len);
  fp = lex2_observe(lem_mk_str_n(input, (size_t)header + source.v.str.len), forest ? 29 : 24 + graph_kind, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || (!forest && !count) || count > source.v.str.len ||
      !lex2_word(fp, &n) || (!forest && !n) || n > 8u*(count+1u) ||
      !lex2_word(fp, &p) || p > 16u*(count+1u) ||
      n > SIZE_MAX/(7u*sizeof(*words)) || n > SIZE_MAX/sizeof(*nodes) || p > SIZE_MAX/sizeof(*parts)) goto invalid;
  if (forest) { begin = 0; end = count; }
  if (!end) end = count;
  if ((!forest && begin >= end) || end > count) goto invalid;
  words = (uint64_t *)malloc((size_t)(n ? n : 1u)*7u*sizeof(*words));
  nodes = (LemVal *)malloc((size_t)(n ? n : 1u)*sizeof(*nodes));
  parts = (LemVal *)malloc((size_t)(p ? p : 1u)*sizeof(*parts));
  if (!words || !nodes || !parts) goto invalid;
  if (forest) {
    uint64_t previous = 0;
    if (!lex2_word(fp, &item_count) || item_count > count || item_count > item_limit ||
        item_count > SIZE_MAX/(4u*sizeof(*item_words)) || item_count > SIZE_MAX/sizeof(*items)) goto invalid;
    item_words = (uint64_t *)malloc((size_t)(item_count ? item_count : 1u)*4u*sizeof(*item_words));
    items = (LemVal *)malloc((size_t)(item_count ? item_count : 1u)*sizeof(*items));
    incoming = (unsigned char *)calloc((size_t)(n ? n : 1u), 1u);
    if (!item_words || !items || !incoming) goto invalid;
    for (i = 0; i < item_count; i++) {
      uint64_t *row = item_words + i*4u;
      LemVal values[4], alternatives[26];
      size_t alternatives_count = 0;
      static const char *const fields[] = {"begin", "end", "productions", "root"};
      for (j = 0; j < 4; j++) if (!lex2_word(fp, &row[j])) goto invalid;
      if (row[0] < previous || row[0] >= row[1] || row[1] > count ||
          !row[2] || row[2] >= (UINT64_C(1)<<26) || row[3] > n) goto invalid;
      previous = row[1];
      for (j = 0; j < 26; j++)
        if (row[2] & (UINT64_C(1)<<j)) alternatives[alternatives_count++] = lem_mk_sym(lex2_file_productions[j]);
      values[0] = lem_mk_u64(row[0]); values[1] = lem_mk_u64(row[1]);
      values[2] = lem_mk_list(alternatives_count, alternatives); values[3] = lem_mk_none();
      if (row[3]) {
        if (incoming[row[3]-1u]++) goto invalid;
        values[3] = lem_mk_some(lem_mk_u64(row[3]-1u));
      }
      items[i] = mk_rec_pairs("FileGraphItemSyntax", 4u, fields, values);
    }
  }
  for (i = 0; i < n*7u; i++) if (!lex2_word(fp, &words[i])) goto invalid;
  if (!forest && (words[0] != (graph_kind == 2 ? 10u : graph_kind ? 8u : 1u) || words[2] != begin || words[3] != end || words[4] != 0)) goto invalid;
  for (i = 0; i < item_count; i++) {
    uint64_t *item = item_words+i*4u;
    if (item[3]) {
      uint64_t *root = words+(item[3]-1u)*7u;
      if (root[0] != 10 || root[2] != item[0] || root[3] != item[1]) goto invalid;
    }
  }
  for (i = 0; i < n; i++) {
    uint64_t *row = words+i*7u, family=row[0], kind=row[1], b=row[2], e=row[3], status=row[4], first=row[5], size=row[6], previous=b;
    const char *kind_name;
    LemVal values[6];
    if (family < 1 || (family != 16 && family != 17 && family > (graph_kind >= 2 ? 15u : graph_kind ? 9u : 7u)) || b < begin || b >= e || e > end || (status != 0 && status != 6)) goto invalid;
    if (status == 6) {
      if (kind || first || size) goto invalid;
      kind_name = "unresolved";
    } else {
      kind_name = lex2_expression_kind(family,kind);
      if (!kind_name || first != consumed || size > p-consumed) goto invalid;
    }
    for (j = 0; j < size; j++) {
      uint64_t role, pb, pe, child;
      const char *role_name;
      LemVal pv[4];
      if (!lex2_word(fp,&role) || !lex2_word(fp,&pb) || !lex2_word(fp,&pe) || !lex2_word(fp,&child) ||
          pb < previous || pb >= pe || pe > e) goto invalid;
      role_name = lex2_expression_role(family,role);
      if (!role_name) goto invalid;
      previous = pe;
      pv[0]=lem_mk_sym(role_name); pv[1]=lem_mk_u64(pb); pv[2]=lem_mk_u64(pe); pv[3]=lem_mk_none();
      if (child) {
        if ((!forest && child != next_child+1u) || child > n || child <= i+1u || words[(child-1u)*7u+2u] != pb || words[(child-1u)*7u+3u] != pe) goto invalid;
        if (forest && incoming[child-1u]++) goto invalid;
        next_child++;
        pv[3]=lem_mk_some(lem_mk_u64(child-1u));
      }
      parts[j]=mk_rec_pairs("ExpressionPartSyntax",4u,part_fields,pv);
    }
    consumed += size;
    values[0]=lem_mk_sym(families[family]); values[1]=lem_mk_sym(kind_name);
    values[2]=lem_mk_u64(b); values[3]=lem_mk_u64(e); values[4]=lem_mk_u64(status);
    values[5]=lem_mk_list((size_t)size,parts);
    nodes[i]=mk_rec_pairs("ExpressionNodeSyntax",6u,node_fields,values);
  }
  if (consumed != p || (!forest && next_child != n) || fgetc(fp) != EOF || ferror(fp)) goto invalid;
  if (forest) {
    static const char *const fields[] = {"items", "nodes"};
    LemVal values[2];
    for (i = 0; i < n; i++) if (incoming[i] != 1u) goto invalid;
    values[0] = lem_mk_list((size_t)item_count,items);
    values[1] = lem_mk_list((size_t)n,nodes);
    result[0] = lem_mk_some(mk_rec_pairs("FileGraphSyntax",2u,fields,values));
  } else result[0]=lem_mk_some(lem_mk_list((size_t)n,nodes));
  result[2]=lem_mk_u64(count);
  goto finish;
invalid:
  result[1]=lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(input); free(words); free(nodes); free(parts);
  free(item_words); free(items); free(incoming);
  return lem_mk_tuple(3u,result);
}
LemVal lem_demand_fn_read_expression_lemmy2(LemVal source) {
  return lex2_graph_observe(source,0,"term",0,0,99999999u,99999999u);
}
LemVal lem_demand_fn_read_expression_range_lemmy2(LemVal source, LemVal begin, LemVal end) {
  LemBig *limit=lem_big_from_u64(source.v.str.len);
  if (lem_big_cmp(begin.v.big,end.v.big)>=0 || lem_big_cmp(end.v.big,limit)>0) {
    LemVal result[3]={lem_mk_none(),lem_mk_i64(5),lem_mk_u64(0)};
    return lem_mk_tuple(3u,result);
  }
  return lex2_graph_observe(source,0,"def_decl",lem_big_to_u64(begin.v.big),lem_big_to_u64(end.v.big),99999999u,99999999u);
}

LemVal lem_demand_fn_read_expression_limited_lemmy2(LemVal source, LemVal nodes, LemVal parts) {
  uint64_t n=99999999u, p=99999999u;
  LemBig *limit=lem_big_from_u64(99999999u);
  if (lem_big_cmp(nodes.v.big,limit)<0) n=lem_big_to_u64(nodes.v.big);
  if (lem_big_cmp(parts.v.big,limit)<0) p=lem_big_to_u64(parts.v.big);
  return lex2_graph_observe(source,0,"term",0,0,n,p);
}

LemVal lem_demand_fn_read_surface_body_lemmy2(LemVal source) {
  return lex2_graph_observe(source,1,"block",0,0,99999999u,99999999u);
}
LemVal lem_demand_fn_read_surface_body_range_lemmy2(LemVal source, LemVal begin, LemVal end) {
  LemBig *limit=lem_big_from_u64(source.v.str.len);
  if (lem_big_cmp(begin.v.big,end.v.big)>=0 || lem_big_cmp(end.v.big,limit)>0) {
    LemVal result[3]={lem_mk_none(),lem_mk_i64(5),lem_mk_u64(0)};
    return lem_mk_tuple(3u,result);
  }
  return lex2_graph_observe(source,1,"def_decl",lem_big_to_u64(begin.v.big),lem_big_to_u64(end.v.big),99999999u,99999999u);
}

LemVal lem_demand_fn_read_surface_body_limited_lemmy2(LemVal source, LemVal nodes, LemVal parts) {
  uint64_t n=99999999u, p=99999999u;
  LemBig *limit=lem_big_from_u64(99999999u);
  if (lem_big_cmp(nodes.v.big,limit)<0) n=lem_big_to_u64(nodes.v.big);
  if (lem_big_cmp(parts.v.big,limit)<0) p=lem_big_to_u64(parts.v.big);
  return lex2_graph_observe(source,1,"block",0,0,n,p);
}

LemVal lem_demand_fn_read_declaration_graph_lemmy2(LemVal source) {
  return lex2_graph_observe(source,2,"lemmy_file",0,0,99999999u,99999999u);
}
LemVal lem_demand_fn_read_declaration_graph_range_lemmy2(LemVal source, LemVal begin, LemVal end) {
  LemBig *limit=lem_big_from_u64(source.v.str.len);
  if (lem_big_cmp(begin.v.big,end.v.big)>=0 || lem_big_cmp(end.v.big,limit)>0) {
    LemVal result[3]={lem_mk_none(),lem_mk_i64(5),lem_mk_u64(0)};
    return lem_mk_tuple(3u,result);
  }
  return lex2_graph_observe(source,2,"lemmy_file",lem_big_to_u64(begin.v.big),lem_big_to_u64(end.v.big),99999999u,99999999u);
}

LemVal lem_demand_fn_read_declaration_graph_limited_lemmy2(LemVal source, LemVal nodes, LemVal parts) {
  uint64_t n=99999999u, p=99999999u;
  LemBig *limit=lem_big_from_u64(99999999u);
  if (lem_big_cmp(nodes.v.big,limit)<0) n=lem_big_to_u64(nodes.v.big);
  if (lem_big_cmp(parts.v.big,limit)<0) p=lem_big_to_u64(parts.v.big);
  return lex2_graph_observe(source,2,"lemmy_file",0,0,n,p);
}

/* Observe Core bytes from the compiled shell lowerer, with caller limits. */
static LemVal lex2_lower_shells_observe(LemVal source, LemVal bytes, LemVal bindings, LemVal values, LemVal functions, LemVal pointer_bits, const char *command) {
  LemVal result[2] = {lem_mk_str(""), lem_mk_i64(-1)};
  LemBig *max = lem_big_from_u64(99999999u);
  uint64_t b = lem_big_cmp(bytes.v.big, max) < 0 ? lem_big_to_u64(bytes.v.big) : 99999999u;
  uint64_t n = lem_big_cmp(bindings.v.big, max) < 0 ? lem_big_to_u64(bindings.v.big) : 99999999u;
  uint64_t v = lem_big_cmp(values.v.big, max) < 0 ? lem_big_to_u64(values.v.big) : 99999999u;
  uint64_t f = lem_big_cmp(functions.v.big, max) < 0 ? lem_big_to_u64(functions.v.big) : 99999999u;
  uint64_t w = lem_big_cmp(pointer_bits.v.big, max) < 0 ? lem_big_to_u64(pointer_bits.v.big) : 99999999u;
  char header[160], *input, *output = NULL;
  size_t used = 0, capacity = 0;
  int h = snprintf(header, sizeof header, "%llu %llu %llu %llu %llu, \"lemmy_file\" 99999999 99999999 99999999,",
                   (unsigned long long)b, (unsigned long long)n, (unsigned long long)v, (unsigned long long)f, (unsigned long long)w);
  int code, byte;
  FILE *fp;
  if (h < 0 || (size_t)h >= sizeof header || source.v.str.len > SIZE_MAX - (size_t)h) return lem_mk_tuple(2u,result);
  input = (char *)malloc((size_t)h + source.v.str.len);
  if (!input) return lem_mk_tuple(2u,result);
  memcpy(input,header,(size_t)h);
  memcpy(input+h,source.v.str.data,source.v.str.len);
  fp = lex2_observe_command(lem_mk_str_n(input,(size_t)h+source.v.str.len),30,&code,command);
  free(input);
  result[1] = lem_mk_i64(code);
  if (!fp) return lem_mk_tuple(2u,result);
  while ((byte = fgetc(fp)) != EOF) {
    if (used == capacity) {
      size_t next = capacity ? capacity * 2u : 256u;
      char *grown;
      if (next <= capacity) { code = -1; break; }
      grown = (char *)realloc(output,next);
      if (!grown) { code = -1; break; }
      output = grown; capacity = next;
    }
    output[used++] = (char)byte;
  }
  if (ferror(fp)) code = -1;
  fclose(fp);
  result[0] = lem_mk_str_n(output ? output : "",used);
  result[1] = lem_mk_i64(code);
  free(output);
  return lem_mk_tuple(2u,result);
}

LemVal lem_demand_fn_lower_shells_lemmy2(LemVal source, LemVal bytes, LemVal bindings) {
  return lex2_lower_shells_observe(source,bytes,bindings,lem_mk_u64(99999999u),lem_mk_u64(99999999u),lem_mk_u64(64),NULL);
}

LemVal lem_demand_fn_lower_shells_workspace_lemmy2(LemVal source, LemVal values, LemVal functions) {
  return lex2_lower_shells_observe(source,lem_mk_u64(99999999u),lem_mk_u64(99999999u),values,functions,lem_mk_u64(64),NULL);
}

LemVal lem_demand_fn_lower_shells_target_lemmy2(LemVal source, LemVal pointer_bits) {
  return lex2_lower_shells_observe(source,lem_mk_u64(99999999u),lem_mk_u64(99999999u),
      lem_mk_u64(99999999u),lem_mk_u64(99999999u),pointer_bits,NULL);
}

/* Exercise the same observer with a child that writes bytes and exits 7. */
LemVal lem_demand_fn_shell_observer_failure_probe(void) {
  return lex2_lower_shells_observe(lem_mk_str(""),lem_mk_u64(0),lem_mk_u64(0),lem_mk_u64(0),lem_mk_u64(0),lem_mk_u64(64),
      "((printf 'fn @leaked_prefix('; exit 7) > build/_tmp_lex2_output "
      "2> build/_tmp_lex2_error; printf '%d\\n' $? > build/_tmp_lex2_status)");
}

LemVal lem_demand_fn_read_file_graph_lemmy2(LemVal source) {
  return lex2_graph_observe(source,3,"lemmy_file",99999999u,0,99999999u,99999999u);
}
LemVal lem_demand_fn_read_file_graph_limited_lemmy2(LemVal source, LemVal items, LemVal nodes, LemVal parts) {
  uint64_t i=99999999u, n=99999999u, p=99999999u;
  LemBig *limit=lem_big_from_u64(99999999u);
  if (lem_big_cmp(items.v.big,limit)<0) i=lem_big_to_u64(items.v.big);
  if (lem_big_cmp(nodes.v.big,limit)<0) n=lem_big_to_u64(nodes.v.big);
  if (lem_big_cmp(parts.v.big,limit)<0) p=lem_big_to_u64(parts.v.big);
  return lex2_graph_observe(source,3,"lemmy_file",i,0,n,p);
}

static LemVal lex2_term_observe(LemVal source, const char *production, uint64_t query_begin, uint64_t query_end) {
  static const char *const fields[] = {"kind", "parts"};
  static const char *const part_fields[] = {"role", "begin", "end"};
  static const char *const kinds[] = {
    "", "postfix", "binding", "conditional", "lambda", "forall", "exists", "signature", "operator", "ternary"
  };
  static const char *const roles[] = {
    "", "prefix", "postfix", "pattern", "type", "value", "body", "condition", "then", "else",
    "parameter", "binders", "signature", "operator", "right"
  };
  LemVal result[3], values[2], *parts = NULL;
  uint64_t count, kind, n, i, previous = query_begin;
  FILE *fp = NULL;
  char *input = NULL;
  int code, header;
  result[0] = lem_mk_none(); result[2] = lem_mk_u64(0);
  result[1] = lem_mk_i64(-1);
  if (source.v.str.len > 1048576u) goto finish;
  input = (char *)malloc(source.v.str.len + 96u);
  if (!input) goto finish;
  header = snprintf(input, 96u, "\"%s\" %llu %llu,", production,
                    (unsigned long long)query_begin, (unsigned long long)query_end);
  if (header < 0 || header >= 96) goto finish;
  memcpy(input + header, source.v.str.data, source.v.str.len);
  fp = lex2_observe(lem_mk_str_n(input, (size_t)header + source.v.str.len), 23, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || !count || count > source.v.str.len ||
      !lex2_word(fp, &kind) || !kind || kind > 9 ||
      !lex2_word(fp, &n) || n > count || n > SIZE_MAX / sizeof(*parts)) goto invalid;
  if (query_end && (query_begin >= query_end || query_end > count)) goto invalid;
  if (n) {
    parts = (LemVal *)malloc((size_t)n * sizeof(*parts));
    if (!parts) goto invalid;
  }
  for (i = 0; i < n; i++) {
    uint64_t role, begin, end;
    LemVal pv[3];
    if (!lex2_word(fp, &role) || !lex2_word(fp, &begin) || !lex2_word(fp, &end) ||
        role < 1 || role > 14 || begin < previous || begin >= end || end > (query_end ? query_end : count)) goto invalid;
    previous = end;
    pv[0] = lem_mk_sym(roles[role]); pv[1] = lem_mk_u64(begin); pv[2] = lem_mk_u64(end);
    parts[i] = mk_rec_pairs("TermPartSyntax", 3u, part_fields, pv);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  values[0] = lem_mk_sym(kinds[kind]); values[1] = lem_mk_list((size_t)n, parts);
  result[0] = lem_mk_some(mk_rec_pairs("TermSyntax", 2u, fields, values));
  result[2] = lem_mk_u64(count);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(parts);
  free(input);
  return lem_mk_tuple(3u, result);
}

LemVal lem_demand_fn_read_term_lemmy2(LemVal source) {
  return lex2_term_observe(source, "term", 0, 0);
}

LemVal lem_demand_fn_read_term_range_lemmy2(LemVal source, LemVal begin, LemVal end) {
  LemBig *limit = lem_big_from_u64(source.v.str.len);
  if (lem_big_cmp(begin.v.big, end.v.big) >= 0 || lem_big_cmp(end.v.big, limit) > 0) {
    LemVal result[3] = {lem_mk_none(), lem_mk_i64(5), lem_mk_u64(0)};
    return lem_mk_tuple(3u, result);
  }
  return lex2_term_observe(source, "def_decl", lem_big_to_u64(begin.v.big), lem_big_to_u64(end.v.big));
}

LemVal lem_demand_fn_read_postfix_lemmy2(LemVal source) {
  static const char *const fields[] = {"kind", "begin", "end", "arguments"};
  static const char *const kinds[] = {
    "", "atom", "field", "call", "brackets", "alignment", "juxtaposition"
  };
  LemVal result[3], *nodes = NULL, *arguments = NULL;
  uint64_t count, written, i, previous = 0;
  FILE *fp;
  int code;
  result[0] = lem_mk_none(); result[2] = lem_mk_u64(0);
  fp = lex2_observe(source, 21, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || !count || count > source.v.str.len ||
      !lex2_word(fp, &written) || !written || written > count ||
      written > SIZE_MAX / sizeof(*nodes)) goto invalid;
  nodes = (LemVal *)malloc((size_t)written * sizeof(*nodes));
  if (!nodes) goto invalid;
  for (i = 0; i < written; i++) {
    uint64_t kind, begin, end, n, j, next;
    LemVal values[4];
    if (!lex2_word(fp, &kind) || !lex2_word(fp, &begin) ||
        !lex2_word(fp, &end) || !lex2_word(fp, &n) ||
        begin != previous || begin >= end || end > count ||
        (i ? kind < 2 || kind > 6 : kind != 1) ||
        ((kind != 3 && kind != 4) && n) || n > end - begin ||
        (kind == 2 && end - begin != 2) ||
        (kind == 5 && end - begin != 4) ||
        ((kind == 3 || kind == 4) && end - begin < 2) ||
        (kind == 4 && !n) || n > SIZE_MAX / sizeof(*arguments)) goto invalid;
    previous = end;
    values[0] = lem_mk_sym(kinds[kind]); values[1] = lem_mk_u64(begin);
    values[2] = lem_mk_u64(end);
    if (n) {
      arguments = (LemVal *)malloc((size_t)n * sizeof(*arguments));
      if (!arguments) goto invalid;
    }
    next = begin + 1;
    for (j = 0; j < n; j++) {
      uint64_t a, b;
      LemVal pair[2];
      if (!lex2_word(fp, &a) || !lex2_word(fp, &b) ||
          a != next || a >= b || b >= end) goto invalid;
      pair[0] = lem_mk_u64(a); pair[1] = lem_mk_u64(b);
      arguments[j] = lem_mk_tuple(2u, pair);
      next = b + 1;
    }
    if ((kind == 3 || kind == 4) && (n ? next != end : begin + 2 != end)) goto invalid;
    values[3] = lem_mk_list((size_t)n, arguments);
    free(arguments); arguments = NULL;
    nodes[i] = mk_rec_pairs("PostfixSyntax", 4u, fields, values);
  }
  if (previous != count || fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)written, nodes));
  result[2] = lem_mk_u64(count);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(arguments); free(nodes);
  return lem_mk_tuple(3u, result);
}

LemVal lem_demand_fn_read_statements_lemmy2(LemVal source) {
  static const char *const fields[] = {"kind", "begin", "end", "status", "parts"};
  static const char *const part_fields[] = {"role", "begin", "end"};
  static const char *const kinds[] = {
    "unresolved", "let", "var", "slot", "if", "while", "for", "with", "defer",
    "assert", "return", "break", "continue", "assign", "store", "expression", "form"
  };
  static const char *const roles[] = {
    "", "binder", "type", "value", "place", "operator", "condition", "body",
    "otherwise", "invariant", "decreases", "iterable", "handler", "catch_name",
    "catch_body", "predicate", "proof", "gate", "expression", "form"
  };
  LemVal result[3], *nodes = NULL, *parts = NULL;
  uint64_t count, written, i, previous = 0;
  FILE *fp;
  int code;
  result[0] = lem_mk_none(); result[2] = lem_mk_u64(0);
  fp = lex2_observe(source, 20, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &written) || written > count ||
      written > SIZE_MAX / sizeof(*nodes)) goto invalid;
  if (written) {
    nodes = (LemVal *)malloc((size_t)written * sizeof(*nodes));
    if (!nodes) goto invalid;
  }
  for (i = 0; i < written; i++) {
    uint64_t begin, end, kind, status, n, j, last;
    LemVal values[5];
    if (!lex2_word(fp, &begin) || !lex2_word(fp, &end) || !lex2_word(fp, &kind) ||
        !lex2_word(fp, &status) || !lex2_word(fp, &n) ||
        begin >= end || end > count || (i && begin <= previous) || kind > 16 ||
        (status != 0 && status != 5 && status != 6) ||
        (status ? kind || n : !kind) || n > end - begin ||
        n > SIZE_MAX / sizeof(*parts)) goto invalid;
    previous = begin;
    values[0] = lem_mk_sym(kinds[kind]); values[1] = lem_mk_u64(begin);
    values[2] = lem_mk_u64(end); values[3] = lem_mk_u64(status);
    if (n) {
      parts = (LemVal *)malloc((size_t)n * sizeof(*parts));
      if (!parts) goto invalid;
    }
    last = begin;
    for (j = 0; j < n; j++) {
      uint64_t role, a, b;
      LemVal pv[3];
      if (!lex2_word(fp, &role) || !lex2_word(fp, &a) || !lex2_word(fp, &b) ||
          role < 1 || role > 19 || a < last || a >= b || b > end) goto invalid;
      pv[0] = lem_mk_sym(roles[role]); pv[1] = lem_mk_u64(a); pv[2] = lem_mk_u64(b);
      parts[j] = mk_rec_pairs("StatementPartSyntax", 3u, part_fields, pv); last = b;
    }
    values[4] = lem_mk_list((size_t)n, parts);
    free(parts); parts = NULL;
    nodes[i] = mk_rec_pairs("StatementSyntax", 5u, fields, values);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)written, nodes));
  result[2] = lem_mk_u64(count);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(parts); free(nodes);
  return lem_mk_tuple(3u, result);
}

LemVal lem_demand_fn_read_blocks_lemmy2(LemVal source) {
  static const char *const fields[] = {"begin", "end", "status", "statements"};
  LemVal result[3], *blocks = NULL, *statements = NULL;
  uint64_t count, written, i, previous = 0;
  FILE *fp;
  int code;
  result[0] = lem_mk_none(); result[2] = lem_mk_u64(0);
  fp = lex2_observe(source, 19, &code);
  result[1] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &written) || !written || written > count ||
      written > SIZE_MAX / sizeof(*blocks)) goto invalid;
  blocks = (LemVal *)malloc((size_t)written * sizeof(*blocks));
  if (!blocks) goto invalid;
  for (i = 0; i < written; i++) {
    uint64_t begin, end, status, n, j, last;
    LemVal values[4];
    if (!lex2_word(fp, &begin) || !lex2_word(fp, &end) ||
        !lex2_word(fp, &status) || !lex2_word(fp, &n) ||
        begin >= end || end > count || end - begin < 2u ||
        (i ? begin <= previous : begin || end != count) ||
        (status != 0 && status != 5 && status != 6) ||
        (status && n) || n > end - begin - 2u || n > SIZE_MAX / sizeof(*statements)) goto invalid;
    previous = begin;
    values[0] = lem_mk_u64(begin); values[1] = lem_mk_u64(end);
    values[2] = lem_mk_u64(status);
    if (n) {
      statements = (LemVal *)malloc((size_t)n * sizeof(*statements));
      if (!statements) goto invalid;
    }
    last = begin;
    for (j = 0; j < n; j++) {
      uint64_t a, b;
      if (!lex2_word(fp, &a) || !lex2_word(fp, &b) ||
          a <= last || a >= b || b >= end) goto invalid;
      statements[j] = lex2_range(a, b); last = b;
    }
    values[3] = status ? lem_mk_none() : lem_mk_some(lem_mk_list((size_t)n, statements));
    free(statements); statements = NULL;
    blocks[i] = mk_rec_pairs("BlockSyntax", 4u, fields, values);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)written, blocks));
  result[2] = lem_mk_u64(count);
  goto finish;
invalid:
  result[1] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(statements); free(blocks);
  return lem_mk_tuple(3u, result);
}

LemVal lem_demand_fn_read_core_header_lemmy2(LemVal source) {
  return lex2_syntax_events(source, 8, 3, 19);
}

LemVal lem_demand_fn_read_core_function_lemmy2(LemVal source) {
  LemVal result[3], *rows = NULL, *events = NULL;
  uint64_t count, written, used, i, previous = 0, event_end = 0;
  FILE *fp;
  int code;
  result[0] = lem_mk_none(); result[1] = lem_mk_none();
  fp = lex2_observe(source, 9, &code);
  result[2] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &written) || written < 3 || written > count ||
      !lex2_word(fp, &used) || used > count ||
      written > SIZE_MAX / sizeof(*rows) || used > SIZE_MAX / sizeof(*events)) goto invalid;
  rows = (LemVal *)malloc((size_t)written * sizeof(*rows));
  events = (LemVal *)malloc((size_t)(used ? used : 1u) * sizeof(*events));
  if (!rows || !events) goto invalid;
  for (i = 0; i < written; i++) {
    uint64_t fields[7], j;
    LemVal row[7];
    for (j = 0; j < 7; j++) {
      if (!lex2_word(fp, &fields[j])) goto invalid;
      row[j] = lem_mk_u64(fields[j]);
    }
    if (fields[0] < 1 || fields[0] > 4 || !fields[1] ||
        fields[1] > (fields[0] == 1 ? 1u : fields[0] == 2 ? 2u : fields[0] == 3 ? 42u : 7u) ||
        fields[2] >= fields[3] || fields[3] > count ||
        (i ? fields[2] <= previous || fields[4] >= i || fields[0] == 1 :
             fields[0] != 1 || fields[2] != 0 || fields[3] != count || fields[4] != count) ||
        fields[5] != event_end || fields[6] < fields[5] || fields[6] > used) goto invalid;
    previous = fields[2]; event_end = fields[6];
    rows[i] = lem_mk_tuple(7u, row);
  }
  if (event_end != used) goto invalid;
  previous = 0;
  for (i = 0; i < used; i++) {
    uint64_t role, token;
    LemVal event[2];
    if (!lex2_word(fp, &role) || !role || role > 19 ||
        !lex2_word(fp, &token) || token >= count || (i && token <= previous)) goto invalid;
    previous = token;
    event[0] = lem_mk_u64(role); event[1] = lem_mk_u64(token);
    events[i] = lem_mk_tuple(2u, event);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)written, rows));
  result[1] = lem_mk_some(lem_mk_list((size_t)used, events));
  goto finish;
invalid:
  result[2] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(rows); free(events);
  return lem_mk_tuple(3u, result);
}

static LemVal lex2_core_program(LemVal source, int mode) {
  LemVal result[4], *items = NULL, *bodies = NULL, *events = NULL;
  uint64_t count, ni, nb, ne, i, end = 0, body_end = 0, event_end = 0, previous = 0;
  FILE *fp;
  int code;
  result[0] = lem_mk_none(); result[1] = lem_mk_none(); result[2] = lem_mk_none();
  fp = lex2_observe(source, mode, &code); result[3] = lem_mk_i64(code);
  if (!fp) goto finish;
  if (!lex2_word(fp, &count) || count > source.v.str.len ||
      !lex2_word(fp, &ni) || ni > count || !lex2_word(fp, &nb) || nb > count ||
      !lex2_word(fp, &ne) || ne > count || ni > SIZE_MAX / sizeof(*items) ||
      nb > SIZE_MAX / sizeof(*bodies) || ne > SIZE_MAX / sizeof(*events)) goto invalid;
  items = (LemVal *)malloc((size_t)(ni ? ni : 1u) * sizeof(*items));
  bodies = (LemVal *)malloc((size_t)(nb ? nb : 1u) * sizeof(*bodies));
  events = (LemVal *)malloc((size_t)(ne ? ne : 1u) * sizeof(*events));
  if (!items || !bodies || !events) goto invalid;
  for (i = 0; i < ni; i++) {
    uint64_t f[8], j; LemVal row[8];
    for (j = 0; j < 8; j++) {
      if (!lex2_word(fp, &f[j])) goto invalid;
      row[j] = lem_mk_u64(f[j]);
    }
    if (!f[0] || f[0] > 5 || f[1] != end || f[2] <= f[1] || f[2] > count ||
        f[3] != body_end || f[4] < f[3] || f[4] > nb ||
        f[5] != event_end || f[6] < f[5] || f[6] > ne ||
        (f[0] == 4 ? f[4] == f[3] : f[4] != f[3]) ||
        (f[0] == 5 ? f[7] <= f[1] || f[7] >= f[2] : f[7] != count)) goto invalid;
    end = f[2]; body_end = f[4]; event_end = f[6];
    items[i] = lem_mk_tuple(8u, row);
  }
  if (end != count || body_end != nb || event_end != ne) goto invalid;
  for (i = 0; i < nb; i++) {
    uint64_t f[7], j; LemVal row[7];
    for (j = 0; j < 7; j++) {
      if (!lex2_word(fp, &f[j])) goto invalid;
      row[j] = lem_mk_u64(f[j]);
    }
    if (!f[0] || f[0] > 4 || !f[1] ||
        f[1] > (f[0] == 1 ? 1u : f[0] == 2 ? 2u : f[0] == 3 ? 42u : 7u) ||
        f[2] >= f[3] || f[3] > count || (i && f[2] <= previous) ||
        (f[0] == 1 ? f[4] != count : f[4] >= i) || f[5] > f[6] || f[6] > ne) goto invalid;
    previous = f[2]; bodies[i] = lem_mk_tuple(7u, row);
  }
  previous = 0;
  for (i = 0; i < ne; i++) {
    uint64_t role, token; LemVal row[2];
    if (!lex2_word(fp, &role) || !role || role > 19 ||
        !lex2_word(fp, &token) || token >= count || (i && token <= previous)) goto invalid;
    previous = token; row[0] = lem_mk_u64(role); row[1] = lem_mk_u64(token);
    events[i] = lem_mk_tuple(2u, row);
  }
  if (fgetc(fp) != EOF || ferror(fp)) goto invalid;
  result[0] = lem_mk_some(lem_mk_list((size_t)ni, items));
  result[1] = lem_mk_some(lem_mk_list((size_t)nb, bodies));
  result[2] = lem_mk_some(lem_mk_list((size_t)ne, events));
  goto finish;
invalid:
  result[3] = lem_mk_i64(-1);
finish:
  if (fp) fclose(fp);
  free(items); free(bodies); free(events);
  return lem_mk_tuple(4u, result);
}

LemVal lem_demand_fn_read_core_program_lemmy2(LemVal source) {
  return lex2_core_program(source, 10);
}

LemVal lem_demand_fn_read_core_source_lemmy2(LemVal source) {
  return lex2_core_program(source, 16);
}

#endif
