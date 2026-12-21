/* Host implementation of the executable compiled-stream regression demand.
   The generated Core runs as a separate process; observations come from its
   output file and exit status, not from a second implementation of Core. */
#ifndef LEMMY0_STREAM_CHECKS_H
#define LEMMY0_STREAM_CHECKS_H

LemVal lem_demand_fn_run_c99_stream(LemVal tcfg, LemVal prog, LemVal input,
                                  LemVal max_write, LemVal fail_after) {
  const char *cc = getenv("CC");
  char command[2048];
  FILE *fp;
  size_t i, count = 0, capacity = 0;
  LemVal *bytes = NULL;
  LemVal result[2];
  int code = -1, byte;
  if (!cc || !cc[0]) cc = "cc";
  result[0] = lem_mk_list(0u, NULL);
  result[1] = lem_mk_i64(-1);
  if (emit_core_to_c99("build/_tmp_stream.c", tcfg, prog) != 0) goto finish;
  fp = fopen("build/_tmp_stream_input", "wb");
  if (!fp) goto finish;
  for (i = 0; i < input.v.seq->len; i++) {
    if (fputc((int)(lem_big_to_u64(input.v.seq->items[i].v.big) & 255u), fp) == EOF) {
      fclose(fp);
      goto finish;
    }
  }
  if (fclose(fp) != 0) goto finish;
  fp = fopen("build/_tmp_stream_wrapper.c", "wb");
  if (!fp) goto finish;
  fprintf(fp, "#include <stdio.h>\n#include <stdint.h>\n");
  fprintf(fp, "static size_t stream_total;\nstatic int stream_failed;\n");
  fprintf(fp,
    "static inline size_t stream_fwrite(const void *p, size_t size, size_t n, FILE *f) {\n"
    "  size_t k;\n"
    "  if (f != stdout) return fwrite(p, size, n, f);\n"
    "  if (n > %luu) n = %luu;\n",
    (unsigned long)lem_big_to_u64(max_write.v.big),
    (unsigned long)lem_big_to_u64(max_write.v.big));
  if (lem_big_to_i64(fail_after.v.big) >= 0) {
    fprintf(fp,
      "  if (n > %luu - stream_total) { n = %luu - stream_total; stream_failed = 1; }\n",
      (unsigned long)lem_big_to_i64(fail_after.v.big),
      (unsigned long)lem_big_to_i64(fail_after.v.big));
  }
  fprintf(fp,
    "  k = fwrite(p, size, n, f); stream_total += k; return k;\n"
    "}\n"
    "static inline int stream_fflush(FILE *f) {\n"
    "  int r = fflush(f); return f == stdout && stream_failed ? EOF : r;\n"
    "}\n"
    "static inline int stream_ferror(FILE *f) {\n"
    "  return ferror(f) || (f == stdout && stream_failed);\n"
    "}\n"
    "#define fwrite stream_fwrite\n#define fflush stream_fflush\n#define ferror stream_ferror\n"
    "#include \"_tmp_stream.c\"\n");
  if (fclose(fp) != 0) goto finish;
  snprintf(command, sizeof(command),
    "%s -std=c99 -pedantic -Wall -Wextra -Werror -O0 -DLEM_STDIO -I. "
    "build/_tmp_stream_wrapper.c build/lemmyi_gen.o -o build/_tmp_stream_bin", cc);
  if (system(command) != 0) goto finish;
  if (system("(./build/_tmp_stream_bin < build/_tmp_stream_input > build/_tmp_stream_output; "
             "printf '%d\\n' $? > build/_tmp_stream_status)") != 0) goto finish;
  fp = fopen("build/_tmp_stream_status", "rb");
  if (!fp) goto finish;
  if (fscanf(fp, "%d", &code) != 1) code = -1;
  fclose(fp);
  fp = fopen("build/_tmp_stream_output", "rb");
  if (!fp) goto finish;
  while ((byte = fgetc(fp)) != EOF) {
    if (count == capacity) {
      LemVal *grown;
      capacity = capacity ? capacity * 2u : 256u;
      grown = (LemVal *)realloc(bytes, capacity * sizeof(*bytes));
      if (!grown) { fclose(fp); goto finish; }
      bytes = grown;
    }
    bytes[count++] = lem_mk_u64((uint64_t)byte);
  }
  if (ferror(fp)) { fclose(fp); goto finish; }
  fclose(fp);
  result[0] = lem_mk_list(count, bytes);
  result[1] = lem_mk_i64(code);
finish:
  free(bytes);
  return lem_mk_tuple(2u, result);
}

#endif
