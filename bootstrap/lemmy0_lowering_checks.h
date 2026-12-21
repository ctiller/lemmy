/* Observe the built first-rung compiler through its byte streams. */
#ifndef LEMMY0_LOWERING_CHECKS_H
#define LEMMY0_LOWERING_CHECKS_H

static LemVal lower_lemmy1_observe(LemVal source, int quick) {
  LemVal result[2];
  FILE *fp;
  char *bytes = NULL;
  size_t count = 0, capacity = 0;
  int byte, code = -1;
  result[0] = lem_mk_str("");
  result[1] = lem_mk_i64(-1);
  fp = fopen("build/_tmp_lemmy1_input", "wb");
  if (!fp) goto finish;
  if (fwrite(source.v.str.data, 1u, source.v.str.len, fp) != source.v.str.len) {
    fclose(fp);
    goto finish;
  }
  if (fclose(fp) != 0) goto finish;
  if (system(quick
      ? "(timeout 2s ./build/lemmy1-quick < build/_tmp_lemmy1_input > build/_tmp_lemmy1_output "
        "2> build/_tmp_lemmy1_error; printf '%d\\n' $? > build/_tmp_lemmy1_status)"
      : "(./build/lemmy1 < build/_tmp_lemmy1_input > build/_tmp_lemmy1_output "
        "2> build/_tmp_lemmy1_error; printf '%d\\n' $? > build/_tmp_lemmy1_status)") != 0)
    goto finish;
  fp = fopen("build/_tmp_lemmy1_status", "rb");
  if (!fp) goto finish;
  if (fscanf(fp, "%d", &code) != 1) code = -1;
  fclose(fp);
  fp = fopen("build/_tmp_lemmy1_output", "rb");
  if (!fp) goto finish;
  while ((byte = fgetc(fp)) != EOF) {
    if (count == capacity) {
      char *grown;
      size_t next = capacity ? capacity * 2u : 256u;
      if (next <= capacity) { fclose(fp); goto finish; }
      grown = (char *)realloc(bytes, next);
      if (!grown) { fclose(fp); goto finish; }
      bytes = grown;
      capacity = next;
    }
    bytes[count++] = (char)byte;
  }
  if (ferror(fp)) { fclose(fp); goto finish; }
  fclose(fp);
  result[0] = lem_mk_str_n(bytes ? bytes : "", count);
  result[1] = lem_mk_i64(code);
finish:
  free(bytes);
  return lem_mk_tuple(2u, result);
}

LemVal lem_demand_fn_lower_lemmy1(LemVal source) {
  return lower_lemmy1_observe(source, 0);
}

LemVal lem_demand_fn_lower_lemmy1_quick(LemVal source) {
  return lower_lemmy1_observe(source, 1);
}

#endif
