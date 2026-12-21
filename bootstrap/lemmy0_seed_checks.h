/* Observe seed syntax acceptance without substituting a second parser. */
#ifndef LEMMY0_SEED_CHECKS_H
#define LEMMY0_SEED_CHECKS_H

LemVal lem_demand_fn_seed_accepts_demand(LemVal source) {
  FILE *fp = fopen("build/_tmp_seed.demand", "wb");
  if (!fp) return lem_mk_bool(0);
  if (fwrite(source.v.str.data, 1u, source.v.str.len, fp) != source.v.str.len) {
    fclose(fp);
    return lem_mk_bool(0);
  }
  if (fclose(fp) != 0) return lem_mk_bool(0);
  return lem_mk_bool(system("./build/lemmy0d -o build/_tmp_seed.c -h build/_tmp_seed.h "
                           "build/_tmp_seed.demand > build/_tmp_seed.log 2>&1") == 0);
}

static LemVal core_translation_observe(LemVal source, int mode) {
  FILE *fp = fopen("build/_tmp_speed.core", "wb");
  int ok;
  if (!fp) return lem_mk_bool(0);
  ok = fwrite(source.v.str.data, 1u, source.v.str.len, fp) == source.v.str.len;
  if (fclose(fp) != 0) ok = 0;
  if (!ok) return lem_mk_bool(0);
  return lem_mk_bool(system(mode == 5
      ? "./build/lemmy0-tables-quick build/_tmp_speed.core "
        "-o build/_tmp_speed.c > build/_tmp_speed.log 2>&1"
      : mode == 4
      ? "./build/lemmy0-front-quick build/_tmp_speed.core "
        "-o build/_tmp_speed.c > build/_tmp_speed.log 2>&1"
      : mode == 3
      ? "./build/lemmy0-native-quick build/_tmp_speed.core "
        "-o build/_tmp_speed.c > build/_tmp_speed.log 2>&1"
      : mode == 2
      ? "ASAN_OPTIONS=detect_leaks=0 ./build/lemmy0-sanitized "
        "build/_tmp_speed.core -o build/_tmp_speed.c > build/_tmp_speed.log 2>&1"
      : mode == 1
      ? "./build/lemmy0-scoped build/_tmp_speed.core "
        "-o build/_tmp_speed.c > build/_tmp_speed.log 2>&1"
      : "./build/lemmy0-quick build/_tmp_speed.core "
        "-o build/_tmp_speed.c > build/_tmp_speed.log 2>&1") == 0);
}

/* The POSIX-only probe reports status and monotonic elapsed time; the seed
   itself stays ISO C99 and does not implement another watchdog. */
LemVal lem_demand_fn_bootstrap_budget_probe(LemVal mode) {
  static const char *const commands[] = {
    "./build/budget-probe 0 > build/_tmp_budget_result",
    "./build/budget-probe 1 > build/_tmp_budget_result",
    "./build/budget-probe 2 > build/_tmp_budget_result",
    "./build/budget-probe 3 > build/_tmp_budget_result",
    "./build/budget-probe 4 > build/_tmp_budget_result",
    "./build/budget-probe 5 > build/_tmp_budget_result",
    "./build/budget-probe 6 > build/_tmp_budget_result",
    "./build/budget-probe 7 > build/_tmp_budget_result",
    "./build/budget-probe 8 > build/_tmp_budget_result",
    "./build/budget-probe 9 > build/_tmp_budget_result",
    "./build/budget-probe 10 > build/_tmp_budget_result"
  };
  LemVal result[2] = {lem_mk_i64(-1), lem_mk_u64(0)};
  uint64_t selected = lem_big_to_u64(mode.v.big);
  FILE *fp;
  int code;
  unsigned long elapsed;
  if (selected < 11u && system(commands[selected]) == 0) {
    fp = fopen("build/_tmp_budget_result", "rb");
    if (fp) {
      if (fscanf(fp, "%d %lu", &code, &elapsed) == 2) {
        result[0] = lem_mk_i64(code);
        result[1] = lem_mk_u64(elapsed);
      }
      fclose(fp);
    }
  }
  return lem_mk_tuple(2u, result);
}

LemVal lem_demand_fn_core_translation_quick(LemVal source) {
  return core_translation_observe(source, 0);
}

LemVal lem_demand_fn_core_translation_scoped(LemVal source) {
  return core_translation_observe(source, 1);
}

LemVal lem_demand_fn_core_translation_sanitized(LemVal source) {
  return core_translation_observe(source, 2);
}

LemVal lem_demand_fn_core_translation_native(LemVal source) {
  return core_translation_observe(source, 3);
}

LemVal lem_demand_fn_core_translation_frontend(LemVal source) {
  return core_translation_observe(source, 4);
}

LemVal lem_demand_fn_core_translation_tables(LemVal source) {
  return core_translation_observe(source, 5);
}

#endif
