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

static LemVal core_translation_observe(LemVal source, int scoped) {
  FILE *fp = fopen("build/_tmp_speed.core", "wb");
  int ok;
  if (!fp) return lem_mk_bool(0);
  ok = fwrite(source.v.str.data, 1u, source.v.str.len, fp) == source.v.str.len;
  if (fclose(fp) != 0) ok = 0;
  if (!ok) return lem_mk_bool(0);
  return lem_mk_bool(system(scoped
      ? "timeout 2s ./build/lemmy0-scoped build/_tmp_speed.core "
        "-o build/_tmp_speed.c > build/_tmp_speed.log 2>&1"
      : "timeout 2s ./build/lemmy0-quick build/_tmp_speed.core "
        "-o build/_tmp_speed.c > build/_tmp_speed.log 2>&1") == 0);
}

LemVal lem_demand_fn_core_translation_quick(LemVal source) {
  return core_translation_observe(source, 0);
}

LemVal lem_demand_fn_core_translation_scoped(LemVal source) {
  return core_translation_observe(source, 1);
}

#endif
