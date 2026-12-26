/* Driver-side test-only replay observers, deterministic candidate tape
   generator, non-Boolean inconclusive/refutation gating, failure persistence,
   offline replay, compile-only binary cache, and ReplayInput generator. */
#ifndef LEMMY0_REPLAY_CHECKS_H
#define LEMMY0_REPLAY_CHECKS_H

#ifndef LEM_FAST_DRIVER

/* ---- Out-of-band inconclusive abort and negative-test CLI controls ---- */
/* State variables replay_inconclusive_*, replay_cur_*, replay_attempts_override_*,
   and replay_mut_* are declared in bootstrap/lemmy0_driver.c above check_demand. */

#if defined(__unix__) || defined(__APPLE__)
static void replay_argv_push(char ***av, size_t *ac, size_t *cap, const char *s) {
  char *cp;
  size_t sl;
  if (*ac + 2u > *cap) {
    size_t nc = *cap ? *cap * 2u : 32u;
    char **na = (char **)realloc(*av, nc * sizeof(char *));
    if (!na) exit(2);
    *av = na;
    *cap = nc;
  }
  sl = strlen(s);
  cp = (char *)malloc(sl + 1u);
  if (!cp) exit(2);
  memcpy(cp, s, sl + 1u);
  (*av)[(*ac)++] = cp;
  (*av)[*ac] = NULL;
}

static void replay_argv_push_words(char ***av, size_t *ac, size_t *cap, const char *str) {
  const char *p = str;
  if (!p) return;
  while (*p) {
    const char *st;
    size_t n;
    char *cp;
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') p++;
    if (!*p) break;
    st = p;
    while (*p && *p != ' ' && *p != '\t' && *p != '\n' && *p != '\r') p++;
    n = (size_t)(p - st);
    if (*ac + 2u > *cap) {
      size_t nc = *cap ? *cap * 2u : 32u;
      char **na = (char **)realloc(*av, nc * sizeof(char *));
      if (!na) exit(2);
      *av = na;
      *cap = nc;
    }
    cp = (char *)malloc(n + 1u);
    if (!cp) exit(2);
    memcpy(cp, st, n);
    cp[n] = '\0';
    (*av)[(*ac)++] = cp;
    (*av)[*ac] = NULL;
  }
}

static void replay_argv_free(char **av, size_t ac) {
  size_t i;
  for (i = 0u; i < ac; i++) free(av[i]);
  free(av);
}

static int replay_run_cc(const char *cc, const char *cpath, const char *opath,
                         int replay_test, int test_argv, int use_pt,
                         uint64_t arena_limit, const char *err_path) {
  pid_t pid;
  int st = 0;
  char **av = NULL;
  size_t ac = 0u, cap = 0u;
  int use_ext_rt = (access("build/lemmy0d_rt.o", R_OK) == 0);
  char lim_flag[64];

  replay_argv_push_words(&av, &ac, &cap, (cc && cc[0]) ? cc : "gcc");
  replay_argv_push(&av, &ac, &cap, "-std=c99");
  replay_argv_push(&av, &ac, &cap, "-pedantic");
  replay_argv_push(&av, &ac, &cap, "-Wall");
  replay_argv_push(&av, &ac, &cap, "-Wextra");
  replay_argv_push(&av, &ac, &cap, "-Werror");
  replay_argv_push(&av, &ac, &cap, "-O0");
  if (use_ext_rt) replay_argv_push(&av, &ac, &cap, "-DLEM_EXT_RT");
  if (replay_test) replay_argv_push(&av, &ac, &cap, "-DLEM_REPLAY_TEST");
  if (test_argv) replay_argv_push(&av, &ac, &cap, "-DLEM_TEST_ARGV");
  if (use_pt) replay_argv_push(&av, &ac, &cap, "-DLEM_PTHREADS");
  if (arena_limit) {
    snprintf(lim_flag, sizeof(lim_flag), "-DLEM_ARENA_LIMIT=%luULL", (unsigned long)arena_limit);
    replay_argv_push(&av, &ac, &cap, lim_flag);
  }
  replay_argv_push(&av, &ac, &cap, "-I.");
  replay_argv_push(&av, &ac, &cap, cpath);
  if (use_ext_rt) replay_argv_push(&av, &ac, &cap, "build/lemmy0d_rt.o");
  replay_argv_push(&av, &ac, &cap, "build/lemmyi_gen.o");
  replay_argv_push(&av, &ac, &cap, "-o");
  replay_argv_push(&av, &ac, &cap, opath);
  if (use_pt) replay_argv_push(&av, &ac, &cap, "-lpthread");

  fflush(stdout);
  fflush(stderr);
  pid = fork();
  if (pid < 0) {
    replay_argv_free(av, ac);
    return 0;
  }
  if (pid == 0) {
    if (err_path) {
      int efd = open(err_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
      if (efd >= 0) {
        (void)dup2(efd, 2);
        close(efd);
      }
    }
    execvp(av[0], av);
    _exit(127);
  }
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  replay_argv_free(av, ac);
  return (WIFEXITED(st) && WEXITSTATUS(st) == 0);
}
#endif

/* ---- Single-run compile-only binary cache (NEVER caches observations) ---- */

typedef struct ReplayBinCacheEntry {
  uint64_t h1;
  uint64_t h2;
  uint64_t arena_limit;
  int use_pt;
  int replay_mode;
  char *cc;
  uint8_t *src_bytes;
  size_t src_len;
  char c_path[384];
  char bin_path[384];
} ReplayBinCacheEntry;

static ReplayBinCacheEntry *replay_bin_cache = NULL;
static size_t replay_bin_cache_len = 0u;
static size_t replay_bin_cache_cap = 0u;
static char replay_cache_dir[128] = "";
static int replay_cache_atexit_set = 0;

static void replay_bin_cache_cleanup(void) {
  size_t i;
  for (i = 0u; i < replay_bin_cache_len; i++) {
    if (replay_bin_cache[i].c_path[0]) (void)remove(replay_bin_cache[i].c_path);
    if (replay_bin_cache[i].bin_path[0]) (void)remove(replay_bin_cache[i].bin_path);
    free(replay_bin_cache[i].cc);
    free(replay_bin_cache[i].src_bytes);
  }
  free(replay_bin_cache);
  replay_bin_cache = NULL;
  replay_bin_cache_len = 0u;
  replay_bin_cache_cap = 0u;
  if (replay_cache_dir[0]) {
    (void)rmdir(replay_cache_dir);
    replay_cache_dir[0] = '\0';
  }
}

static void replay_hash_bytes(const uint8_t *data, size_t len, uint64_t *h1_out, uint64_t *h2_out) {
  uint64_t h1 = 14695981039346656037ULL;
  uint64_t h2 = 0x9E3779B97F4A7C15ULL;
  size_t i;
  for (i = 0u; i < len; i++) {
    uint64_t b = (uint64_t)data[i];
    h1 ^= b;
    h1 *= 1099511628211ULL;
    h2 ^= (b + 0x517cc1b727220a95ULL + (h2 << 6u) + (h2 >> 2u));
  }
  *h1_out = h1;
  *h2_out = h2;
}

static int replay_ensure_cache_dir(void) {
  if (replay_cache_dir[0]) return 1;
#if defined(__unix__) || defined(__APPLE__)
  (void)mkdir("build", 0755);
  snprintf(replay_cache_dir, sizeof(replay_cache_dir),
           "build/_tmp_replay_cache_%lu", (unsigned long)getpid());
  if (mkdir(replay_cache_dir, 0700) != 0 && errno != EEXIST) {
    replay_cache_dir[0] = '\0';
    return 0;
  }
#else
  snprintf(replay_cache_dir, sizeof(replay_cache_dir), "build");
#endif
  if (!replay_cache_atexit_set) {
    atexit(replay_bin_cache_cleanup);
    replay_cache_atexit_set = 1;
  }
  return 1;
}

static int replay_get_compiled_bin(LemVal tcfg, LemVal prog, int test_mode, int use_pt,
                                   uint64_t arena_limit, char *bin_out, size_t bin_cap) {
  const char *cc = getenv("CC");
  char tmp_c[384];
  size_t src_len = 0u, i;
  uint8_t *src_bytes;
  uint64_t h1 = 0u, h2 = 0u;
  if (!cc || !cc[0]) cc = "gcc";
  if (!replay_ensure_cache_dir()) return 0;
  snprintf(tmp_c, sizeof(tmp_c), "%s/emit_%lu.c", replay_cache_dir,
           (unsigned long)replay_bin_cache_len);
  if (emit_core_to_c99_ex(tmp_c, tcfg, prog, test_mode) != 0) return 0;
  src_bytes = lem_bin_read_whole_file(tmp_c, &src_len);
  if (!src_bytes) { (void)remove(tmp_c); return 0; }
  replay_hash_bytes(src_bytes, src_len, &h1, &h2);
  for (i = 0u; i < replay_bin_cache_len; i++) {
    const ReplayBinCacheEntry *e = &replay_bin_cache[i];
    if (e->h1 == h1 && e->h2 == h2 && e->src_len == src_len &&
        e->replay_mode == test_mode && e->use_pt == use_pt &&
        e->arena_limit == arena_limit && strcmp(e->cc, cc) == 0 &&
        memcmp(e->src_bytes, src_bytes, src_len) == 0) {
      free(src_bytes);
      (void)remove(tmp_c);
      snprintf(bin_out, bin_cap, "%s", e->bin_path);
      return 1;
    }
  }
  if (replay_bin_cache_len == replay_bin_cache_cap) {
    size_t nc = replay_bin_cache_cap ? replay_bin_cache_cap * 2u : 32u;
    ReplayBinCacheEntry *ne = (ReplayBinCacheEntry *)realloc(replay_bin_cache, nc * sizeof(*ne));
    if (!ne) { free(src_bytes); (void)remove(tmp_c); return 0; }
    replay_bin_cache = ne;
    replay_bin_cache_cap = nc;
  }
  {
    ReplayBinCacheEntry *e = &replay_bin_cache[replay_bin_cache_len];
    char cc_err[320];
    int ok;
    memset(e, 0, sizeof(*e));
    snprintf(e->c_path, sizeof(e->c_path), "%s", tmp_c);
    snprintf(e->bin_path, sizeof(e->bin_path), "%s/bin_%lu", replay_cache_dir,
             (unsigned long)replay_bin_cache_len);
    snprintf(cc_err, sizeof(cc_err), "%s/cc_err_%lu.txt", replay_cache_dir,
             (unsigned long)replay_bin_cache_len);
#if defined(__unix__) || defined(__APPLE__)
    ok = replay_run_cc(cc, e->c_path, e->bin_path,
                       test_mode == 2, test_mode == 1, use_pt, arena_limit, cc_err);
#else
    {
      char cmd[2048];
      snprintf(cmd, sizeof(cmd),
               "%s -std=c99 -pedantic -Wall -Wextra -Werror -O0%s%s%s -I. %s build/lemmyi_gen.o -o %s%s",
               cc, test_mode == 2 ? " -DLEM_REPLAY_TEST" : "",
               test_mode == 1 ? " -DLEM_TEST_ARGV" : "",
               use_pt ? " -DLEM_PTHREADS" : "", e->c_path, e->bin_path,
               use_pt ? " -lpthread" : "");
      ok = (system(cmd) == 0);
    }
#endif
    (void)remove(cc_err);
    if (!ok) {
      free(src_bytes);
      (void)remove(e->c_path);
      (void)remove(e->bin_path);
      return 0;
    }
    e->h1 = h1;
    e->h2 = h2;
    e->arena_limit = arena_limit;
    e->use_pt = use_pt;
    e->replay_mode = test_mode;
    e->cc = (char *)malloc(strlen(cc) + 1u);
    if (!e->cc) exit(2);
    memcpy(e->cc, cc, strlen(cc) + 1u);
    e->src_bytes = src_bytes;
    e->src_len = src_len;
    replay_bin_cache_len++;
    snprintf(bin_out, bin_cap, "%s", e->bin_path);
    return 1;
  }
}

#ifdef LEM_HAS_REPLAY_CONTRACT

static uint64_t replay_fail_seq = 0u;
static uint64_t replay_runner_call_count = 0u;

/* ---- Failure persistence & out-of-band inconclusive abort ---- */

typedef struct ReplayLastSearch {
  int valid;
  uint8_t *cands_buf;
  size_t cands_len;
  uint64_t attempts;
  uint64_t steps;
  uint64_t obs_hash1;
  uint64_t obs_hash2;
} ReplayLastSearch;

#define REPLAY_LAST_SEARCH_SLOTS 4u
static ReplayLastSearch replay_last_searches[REPLAY_LAST_SEARCH_SLOTS];
static size_t replay_last_search_next = 0u;

static void replay_last_search_save(LemVal observed, LemVal cands, uint64_t attempts, uint64_t steps) {
  LemBinBuf ob, cb;
  lem_bin_buf_init(&ob);
  lem_bin_write_val(&ob, observed, 0u);
  lem_bin_buf_init(&cb);
  lem_bin_write_val(&cb, cands, 0u);
  if (!ob.err && !cb.err) {
    uint64_t h1 = 0u, h2 = 0u;
    size_t i, slot = REPLAY_LAST_SEARCH_SLOTS;
    replay_hash_bytes(ob.data, ob.len, &h1, &h2);
    for (i = 0u; i < REPLAY_LAST_SEARCH_SLOTS; i++) {
      if (replay_last_searches[i].valid &&
          replay_last_searches[i].obs_hash1 == h1 &&
          replay_last_searches[i].obs_hash2 == h2) {
        slot = i;
        break;
      }
    }
    if (slot == REPLAY_LAST_SEARCH_SLOTS) {
      slot = replay_last_search_next++ % REPLAY_LAST_SEARCH_SLOTS;
    }
    free(replay_last_searches[slot].cands_buf);
    replay_last_searches[slot].obs_hash1 = h1;
    replay_last_searches[slot].obs_hash2 = h2;
    replay_last_searches[slot].cands_buf = cb.data;
    replay_last_searches[slot].cands_len = cb.len;
    replay_last_searches[slot].attempts = attempts;
    replay_last_searches[slot].steps = steps;
    replay_last_searches[slot].valid = 1;
    cb.data = NULL;
  }
  lem_bin_buf_free(&ob);
  lem_bin_buf_free(&cb);
}

static LemVal replay_last_search_load_cands(LemVal observed, uint64_t *attempts_out, uint64_t *steps_out) {
  LemBinBuf ob;
  uint64_t h1 = 0u, h2 = 0u;
  size_t i;
  *attempts_out = 64u;
  *steps_out = 50000u;
  lem_bin_buf_init(&ob);
  lem_bin_write_val(&ob, observed, 0u);
  if (ob.err) {
    lem_bin_buf_free(&ob);
    return lem_mk_list(0u, NULL);
  }
  replay_hash_bytes(ob.data, ob.len, &h1, &h2);
  lem_bin_buf_free(&ob);
  for (i = 0u; i < REPLAY_LAST_SEARCH_SLOTS; i++) {
    const ReplayLastSearch *ls = &replay_last_searches[i];
    if (ls->valid && ls->obs_hash1 == h1 && ls->obs_hash2 == h2 && ls->cands_buf != NULL) {
      LemBinReader r;
      LemVal cands;
      r.data = ls->cands_buf;
      r.len = ls->cands_len;
      r.pos = 0u;
      r.err = 0;
      cands = lem_bin_read_val(&r, 0u);
      if (!r.err) {
        *attempts_out = ls->attempts;
        *steps_out = ls->steps;
        return cands;
      }
    }
  }
  return lem_mk_list(0u, NULL);
}

static void replay_persist_failure(const char *runner, LemVal input, LemVal observed,
                                   LemVal candidates, uint64_t attempts, uint64_t steps,
                                   LemVal result, int has_cap_err, const char *cap_err,
                                   char *artifact_out, size_t artifact_cap) {
  const char *fdir = getenv("LEM_REPLAY_FAIL_DIR");
  LemReplayFailureRecord rec;
  char path[512];
  if (!fdir || !fdir[0]) fdir = "build/replay-failures";
#if defined(__unix__) || defined(__APPLE__)
  (void)mkdir("build", 0755);
  (void)mkdir(fdir, 0755);
  snprintf(path, sizeof(path), "%s/replay_%lu_%lu.lmfr", fdir,
           (unsigned long)getpid(), (unsigned long)(++replay_fail_seq));
#else
  snprintf(path, sizeof(path), "%s/replay_%lu.lmfr", fdir,
           (unsigned long)(++replay_fail_seq));
#endif
  memset(&rec, 0, sizeof(rec));
  rec.format_ver = LEM_REPLAY_FORMAT_VER;
  snprintf(rec.cand_ver, sizeof(rec.cand_ver), "%s", LEM_REPLAY_CAND_VER);
  snprintf(rec.file, sizeof(rec.file), "%s", replay_cur_file ? replay_cur_file : "<unknown>");
  rec.line = (int32_t)replay_cur_line;
  rec.seed = replay_cur_seed;
  rec.draw = replay_cur_draw;
  snprintf(rec.runner, sizeof(rec.runner), "%s", runner ? runner : "unknown");
  rec.has_capture_err = has_cap_err;
  if (has_cap_err && cap_err) {
    snprintf(rec.capture_err, sizeof(rec.capture_err), "%s", cap_err);
  }
  rec.attempts = attempts;
  rec.steps = steps;
  rec.input = input;
  rec.observed = observed;
  rec.candidates = candidates;
  rec.result = result;
  if (lem_replay_write_fail_file(path, &rec)) {
    snprintf(artifact_out, artifact_cap, "%s", path);
  } else {
    snprintf(artifact_out, artifact_cap, "<write_failed>");
  }
}

static void replay_abort_inconclusive(const char *runner, LemVal input, LemVal observed,
                                      LemVal candidates, uint64_t attempts, uint64_t steps,
                                      int has_cap_err, const char *cap_err, const char *summary) {
  LemVal inc = lem_mk_enum(lem_intern_sym("ReplayResult.Inconclusive"), 0u, NULL);
  replay_persist_failure(runner, input, observed, candidates, attempts, steps, inc,
                         has_cap_err, cap_err,
                         replay_inconclusive_artifact, sizeof(replay_inconclusive_artifact));
  snprintf(replay_inconclusive_msg, sizeof(replay_inconclusive_msg),
           "%s (runner=%s, seed=0x%lx, draw=%lu, attempts=%lu, steps=%lu)",
           summary ? summary : "replay_inconclusive",
           runner ? runner : "unknown",
           (unsigned long)replay_cur_seed,
           (unsigned long)replay_cur_draw,
           (unsigned long)attempts,
           (unsigned long)steps);
  replay_inconclusive_tripped = 1;
  if (replay_inconclusive_active) {
    longjmp(replay_inconclusive_jmp, 1);
  }
  fprintf(stderr, "[INCONCLUSIVE] %s:%d: %s (artifact=%s)\n",
          replay_cur_file, replay_cur_line, replay_inconclusive_msg, replay_inconclusive_artifact);
  exit(2);
}

/* ---- Helpers to apply pinned ReplayResponse fields to an OracleChoice ---- */

static LemVal replay_apply_response_to_oracle(LemVal ch, LemVal req, LemVal resp, uint64_t *clock_io) {
  const char *rkind = lem_sym_str(req.v.en->var_sym);
  if (strcmp(rkind, "ReplayRequest.Mmio") == 0) {
    uint32_t fn[1]; LemVal fv[1];
    fn[0] = lem_intern_sym("io_val");
    fv[0] = lem_rec_get(resp, lem_intern_sym("io_val"));
    return lem_rec_with(ch, 1u, fn, fv);
  }
  if (strcmp(rkind, "ReplayRequest.Foreign") == 0) {
    uint32_t fn[2]; LemVal fv[2];
    fn[0] = lem_intern_sym("foreign_rets");
    fv[0] = lem_rec_get(resp, lem_intern_sym("foreign_rets"));
    fn[1] = lem_intern_sym("foreign_writes");
    fv[1] = lem_rec_get(resp, lem_intern_sym("foreign_writes"));
    return lem_rec_with(ch, 2u, fn, fv);
  }
  if (strcmp(rkind, "ReplayRequest.Builtin") == 0) {
    const char *sym = req.v.en->args[0].v.str.data;
    if (strcmp(sym, "map") == 0) {
      uint32_t fn[1]; LemVal fv[1];
      fn[0] = lem_intern_sym("map_fail");
      fv[0] = lem_rec_get(resp, lem_intern_sym("map_fail"));
      return lem_rec_with(ch, 1u, fn, fv);
    }
    if (strcmp(sym, "clock_ns") == 0) {
      LemVal cv = lem_rec_get(resp, lem_intern_sym("clock_ns"));
      uint32_t fn[1]; LemVal fv[1];
      *clock_io = lem_big_to_u64(cv.v.big);
      fn[0] = lem_intern_sym("clock_ns");
      fv[0] = cv;
      return lem_rec_with(ch, 1u, fn, fv);
    }
    if (strcmp(sym, "read") == 0) {
      uint32_t fn[2]; LemVal fv[2];
      fn[0] = lem_intern_sym("sys_ret");
      fv[0] = lem_rec_get(resp, lem_intern_sym("sys_ret"));
      fn[1] = lem_intern_sym("sys_bytes");
      fv[1] = lem_rec_get(resp, lem_intern_sym("sys_bytes"));
      return lem_rec_with(ch, 2u, fn, fv);
    }
    {
      uint32_t fn[1]; LemVal fv[1];
      fn[0] = lem_intern_sym("sys_ret");
      fv[0] = lem_rec_get(resp, lem_intern_sym("sys_ret"));
      return lem_rec_with(ch, 1u, fn, fv);
    }
  }
  return ch;
}

static LemVal replay_maybe_mutate_host_event(LemVal ev) {
  if ((!replay_mut_host_fd_on && !replay_mut_host_wrc_on) ||
      strcmp(lem_sym_str(ev.v.en->var_sym), "Event.SysWrite") != 0) {
    return ev;
  }
  {
    int64_t fd = lem_big_to_i64(ev.v.en->args[0].v.big);
    int64_t rc = lem_big_to_i64(ev.v.en->args[2].v.big);
    int64_t eff_fd = fd;
    int64_t eff_rc = rc;
    if (replay_mut_host_fd_on && eff_fd == replay_mut_host_fd_from) {
      eff_fd = replay_mut_host_fd_to;
    }
    if (replay_mut_host_wrc_on && fd == replay_mut_host_wrc_fd && eff_rc == replay_mut_host_wrc_from) {
      eff_rc = replay_mut_host_wrc_to;
    }
    if (eff_fd != fd || eff_rc != rc) {
      LemVal a[3];
      a[0] = lem_mk_i64(eff_fd);
      a[1] = ev.v.en->args[1];
      a[2] = lem_mk_i64(eff_rc);
      return lem_mk_enum(lem_intern_sym("Event.SysWrite"), 3u, a);
    }
  }
  return ev;
}

/* ---- Adapter 1: @observe_host(input) under @CoreMem.HostC99 ---- */

LemVal lem_demand_fn_observe_host(LemVal input) {
  LemHandlerFrame hf;
  LemVal dummy = lem_mk_unit();
  LemVal tcfg, prog, args, responses, pw_v, ch0, ex_opt, ex, st;
  LemVal *evs = NULL;
  size_t nevs = 0u, cap = 0u, reply_idx = 0u;
  uint64_t clock_ns = 0u, step_i;
  const char *cap_err = NULL;
  LemVal pair[2];

  replay_runner_call_count++;
  if (!lem_fn_replay_input_ok(input).v.b) {
    pair[0] = lem_mk_list(0u, NULL);
    pair[1] = lem_mk_enum(lem_intern_sym("Status.Running"), 0u, NULL);
    replay_abort_inconclusive("host", input, lem_mk_tuple(2u, pair),
                              lem_mk_list(0u, NULL), 0u, 50000u,
                              1, "invalid_replay_input", "host capture invalid input");
  }

  tcfg = lem_rec_get(input, lem_intern_sym("tcfg"));
  prog = lem_rec_get(input, lem_intern_sym("prog"));
  args = lem_rec_get(input, lem_intern_sym("args"));
  responses = lem_rec_get(input, lem_intern_sym("responses"));
  pw_v = lem_rec_get(tcfg, lem_intern_sym("ptr_width"));
  ch0 = lem_fn_default_sc_oracle();

  free_host_allocs();
  host_map_oom = 0;
  host_track_atomics = 1;
  hf.cap_sym = lem_intern_sym("CoreMem");
  hf.state = &dummy;
  hf.dispatch = host_c99_dispatch;
  hf.prev = lem_handler_top;
  lem_handler_top = &hf;

  ex_opt = lem_demand_fn_init_exec(tcfg, prog, args, ch0);
  if (strcmp(lem_sym_str(ex_opt.v.en->var_sym), "some") != 0) {
    lem_handler_top = hf.prev;
    free_host_allocs();
    pair[0] = lem_mk_list(0u, NULL);
    pair[1] = lem_mk_enum(lem_intern_sym("Status.Running"), 0u, NULL);
    replay_abort_inconclusive("host", input, lem_mk_tuple(2u, pair),
                              lem_mk_list(0u, NULL), 0u, 50000u,
                              1, "init_exec_failed", "host init_exec failed");
  }

  ex = ex_opt.v.en->args[0];
  st = lem_rec_get(ex, lem_intern_sym("status"));
  for (step_i = 0u; step_i < 50000ULL; step_i++) {
    LemVal req, ch, ev;
    int is_map_req = 0, map_fail_req = 0;
    st = lem_rec_get(ex, lem_intern_sym("status"));
    if (lem_fn_is_terminal(st).v.b) break;
    req = lem_fn_replay_request(ex);
    ch = lem_fn_default_sc_oracle();
    if (strcmp(lem_sym_str(req.v.en->var_sym), "ReplayRequest.Internal") != 0) {
      LemVal r;
      if (reply_idx >= responses.v.seq->len) {
        cap_err = "missing_response";
        break;
      }
      r = responses.v.seq->items[reply_idx];
      if (!lem_fn_replay_response_ok(pw_v, req, r, lem_mk_u64(clock_ns)).v.b) {
        cap_err = "invalid_response";
        break;
      }
      reply_idx++;
      if (strcmp(lem_sym_str(req.v.en->var_sym), "ReplayRequest.Builtin") == 0 &&
          strcmp(req.v.en->args[0].v.str.data, "map") == 0) {
        is_map_req = 1;
        map_fail_req = lem_rec_get(r, lem_intern_sym("map_fail")).v.b;
      }
      ch = replay_apply_response_to_oracle(ch, req, r, &clock_ns);
    }
    host_map_oom = 0;
    ev = lem_demand_fn_step_exec(&ex, ch);
    st = lem_rec_get(ex, lem_intern_sym("status"));
    if (is_map_req && !map_fail_req && host_map_oom && !lem_fn_is_terminal(st).v.b) {
      cap_err = "host_map_alloc_failed";
      break;
    }
    if (strcmp(lem_sym_str(ev.v.en->var_sym), "Event.Silent") != 0) {
      if (nevs == cap) {
        size_t nc = cap ? cap * 2u : 16u;
        LemVal *ne = (LemVal *)realloc(evs, nc * sizeof(LemVal));
        if (!ne) exit(2);
        evs = ne;
        cap = nc;
      }
      evs[nevs++] = replay_maybe_mutate_host_event(ev);
    }
  }
  st = lem_rec_get(ex, lem_intern_sym("status"));
  lem_handler_top = hf.prev;
  free_host_allocs();

  pair[0] = lem_mk_list(nevs, evs);
  pair[1] = st;
  free(evs);

  if (!cap_err && !lem_fn_is_terminal(st).v.b) {
    cap_err = "step_bound_exceeded";
  }
  if (cap_err) {
    replay_abort_inconclusive("host", input, lem_mk_tuple(2u, pair),
                              lem_mk_list(0u, NULL), 0u, 50000u,
                              1, cap_err, "host capture failed");
  }
  return lem_mk_tuple(2u, pair);
}

/* ---- Adapter 2: @observe_c99(input) in compiled ISO C99 ---- */

LemVal lem_demand_fn_observe_c99(LemVal input) {
  LemVal tcfg, prog, args, responses;
  char bin_path[384], args_path[384], resp_path[384], trace_path[384];
  LemVal evs = lem_mk_list(0u, NULL);
  LemVal st = lem_mk_enum(lem_intern_sym("Status.Running"), 0u, NULL);
  LemVal pair[2];
  char errbuf[256];
  int run_ok = 0, trace_ok = 0;

  replay_runner_call_count++;
  errbuf[0] = '\0';
  if (!lem_fn_replay_input_ok(input).v.b) {
    pair[0] = evs;
    pair[1] = st;
    replay_abort_inconclusive("c99", input, lem_mk_tuple(2u, pair),
                              lem_mk_list(0u, NULL), 0u, 50000u,
                              1, "invalid_replay_input", "c99 capture invalid input");
  }
  tcfg = lem_rec_get(input, lem_intern_sym("tcfg"));
  prog = lem_rec_get(input, lem_intern_sym("prog"));
  args = lem_rec_get(input, lem_intern_sym("args"));
  responses = lem_rec_get(input, lem_intern_sym("responses"));

  if (!replay_get_compiled_bin(tcfg, prog, 2, 0, c99_test_arena_limit, bin_path, sizeof(bin_path))) {
    pair[0] = evs;
    pair[1] = st;
    replay_abort_inconclusive("c99", input, lem_mk_tuple(2u, pair),
                              lem_mk_list(0u, NULL), 0u, 50000u,
                              1, "compile_c99_failed", "c99 replay compile failed");
  }

  snprintf(args_path, sizeof(args_path), "%s/run_args.bin", replay_cache_dir);
  snprintf(resp_path, sizeof(resp_path), "%s/run_resp.bin", replay_cache_dir);
  snprintf(trace_path, sizeof(trace_path), "%s/run_trace.bin", replay_cache_dir);
  (void)remove(trace_path);

  if (!lem_replay_write_args_file(args_path, args) ||
      !lem_replay_write_resp_file(resp_path, responses)) {
    (void)remove(args_path);
    (void)remove(resp_path);
    pair[0] = evs;
    pair[1] = st;
    replay_abort_inconclusive("c99", input, lem_mk_tuple(2u, pair),
                              lem_mk_list(0u, NULL), 0u, 50000u,
                              1, "write_replay_inputs_failed", "c99 input file write failed");
  }

#if defined(__unix__) || defined(__APPLE__)
  {
    pid_t pid;
    int wst = 0;
    fflush(stdout);
    fflush(stderr);
    pid = fork();
    if (pid < 0) {
      snprintf(errbuf, sizeof(errbuf), "fork_failed");
    } else if (pid == 0) {
      int devnull = open("/dev/null", O_WRONLY);
      char *child_av[2];
      char mfd_buf[64], mwrc_buf[96];
      if (devnull >= 0) {
        (void)dup2(devnull, 1);
        (void)dup2(devnull, 2);
        close(devnull);
      }
      (void)setenv("LEM_REPLAY_ARGS_FILE", args_path, 1);
      (void)setenv("LEM_REPLAY_RESP_FILE", resp_path, 1);
      (void)setenv("LEM_REPLAY_TRACE_FILE", trace_path, 1);
      if (replay_mut_c99_fd_on) {
        snprintf(mfd_buf, sizeof(mfd_buf), "%ld:%ld",
                 (long)replay_mut_c99_fd_from, (long)replay_mut_c99_fd_to);
        (void)setenv("LEM_REPLAY_MUTATE_FD", mfd_buf, 1);
      } else {
        (void)unsetenv("LEM_REPLAY_MUTATE_FD");
      }
      if (replay_mut_c99_wrc_on) {
        snprintf(mwrc_buf, sizeof(mwrc_buf), "%ld:%ld:%ld",
                 (long)replay_mut_c99_wrc_fd, (long)replay_mut_c99_wrc_from,
                 (long)replay_mut_c99_wrc_to);
        (void)setenv("LEM_REPLAY_MUTATE_WRITE_RC", mwrc_buf, 1);
      } else {
        (void)unsetenv("LEM_REPLAY_MUTATE_WRITE_RC");
      }
      alarm(10u);
      child_av[0] = bin_path;
      child_av[1] = NULL;
      execv(bin_path, child_av);
      _exit(127);
    } else {
      while (waitpid(pid, &wst, 0) < 0 && errno == EINTR) {}
      if (WIFEXITED(wst) && WEXITSTATUS(wst) == 0) {
        run_ok = 1;
      } else if (WIFSIGNALED(wst)) {
        snprintf(errbuf, sizeof(errbuf), "child_signal_%d", WTERMSIG(wst));
      } else if (WIFEXITED(wst)) {
        snprintf(errbuf, sizeof(errbuf), "child_exit_%d", WEXITSTATUS(wst));
      } else {
        snprintf(errbuf, sizeof(errbuf), "child_abnormal");
      }
    }
  }
#else
  snprintf(errbuf, sizeof(errbuf), "unsupported_platform");
#endif

  {
    char terr[256];
    terr[0] = '\0';
    trace_ok = lem_replay_read_trace_file(trace_path, &evs, &st, terr, sizeof(terr));
    if (!trace_ok && terr[0]) {
      snprintf(errbuf, sizeof(errbuf), "%s", terr);
    }
  }
  (void)remove(args_path);
  (void)remove(resp_path);
  (void)remove(trace_path);

  pair[0] = evs;
  pair[1] = st;
  if (!run_ok || !trace_ok || !lem_fn_is_terminal(st).v.b) {
    replay_abort_inconclusive("c99", input, lem_mk_tuple(2u, pair),
                              lem_mk_list(0u, NULL), 0u, 50000u,
                              1, errbuf[0] ? errbuf : "c99_capture_failed",
                              "c99 capture failed");
  }
  return lem_mk_tuple(2u, pair);
}

/* ---- Adapter 3: @replay_candidates(input, observed, attempts, steps) ---- */

static int replay_next_instr_is_alloca(LemVal ex) {
  LemVal thrs = lem_rec_get(ex, lem_intern_sym("threads"));
  LemVal topt = lem_map_lookup(thrs, lem_mk_u64(0u));
  LemVal thr, frames, fr, prog, fopt, f, blks, ins;
  uint64_t bidx, pc;
  if (strcmp(lem_sym_str(topt.v.en->var_sym), "some") != 0) return 0;
  thr = topt.v.en->args[0];
  frames = lem_rec_get(thr, lem_intern_sym("frames"));
  if (frames.v.seq->len == 0u) return 0;
  fr = frames.v.seq->items[frames.v.seq->len - 1u];
  prog = lem_rec_get(ex, lem_intern_sym("prog"));
  fopt = lem_fn_find_fn_decl(lem_rec_get(prog, lem_intern_sym("fns")),
                             lem_rec_get(fr, lem_intern_sym("fn_name")));
  if (strcmp(lem_sym_str(fopt.v.en->var_sym), "some") != 0) return 0;
  f = fopt.v.en->args[0];
  blks = lem_rec_get(f, lem_intern_sym("blocks"));
  bidx = lem_big_to_u64(lem_rec_get(fr, lem_intern_sym("block_idx")).v.big);
  if (bidx >= blks.v.seq->len) return 0;
  ins = lem_rec_get(blks.v.seq->items[bidx], lem_intern_sym("instrs"));
  pc = lem_big_to_u64(lem_rec_get(fr, lem_intern_sym("pc")).v.big);
  if (pc >= ins.v.seq->len) return 0;
  return strcmp(lem_sym_str(ins.v.seq->items[pc].v.en->var_sym), "Instr.Alloca") == 0;
}

typedef struct ReplayCandProfile {
  uint64_t startup_global_hint; /* 0 = default, else base for first global */
  int startup_push_high;        /* 1 = push code/globals away from obs_ptrs, 2 = high */
  int use_obs_ptrs_for_alloca;
  int use_obs_ptrs_for_global;
  int use_obs_ptrs_for_argv;    /* 1 = obs[0], 2 = obs[nobs-1], 3 = obs[nargs] */
  int use_obs_ptrs_for_arg_strs;/* 1 = obs[i], 2 = obs[i+1] */
  int argv_mode;                /* 1 = emit explicit argv startup placement */
  int argv_tbl_first;           /* 1 = place argv table before argv[i] strings */
  int argv_strs_rev;            /* 1 = place argv[i] strings in reverse address order */
  int argv_high;                /* 1 = place argv above alloca_hint_a */
  uint8_t argv_str_align_a;     /* residue mod 16 for even argv[i] */
  uint8_t argv_str_align_b;     /* residue mod 16 for odd argv[i] */
  uint8_t argv_tbl_off;         /* residue mod 16 (multiple of ptr_bytes) for argv table */
  uint64_t alloca_hint_a;
  uint64_t alloca_hint_b;       /* if nonzero, alternate a/b per alloca */
  int flush_in;
  int flush_out;
  uint64_t qnan_payload;
  uint8_t pad_byte;
  int has_pad;
} ReplayCandProfile;

static int replay_main_has_argv(LemVal prog) {
  LemVal fopt = lem_fn_find_main_fn(lem_rec_get(prog, lem_intern_sym("fns")));
  if (strcmp(lem_sym_str(fopt.v.en->var_sym), "some") != 0) return 0;
  return lem_rec_get(fopt.v.en->args[0], lem_intern_sym("params")).v.seq->len == 2u;
}

static uint64_t replay_pick_disjoint(uint64_t *cursor, uint64_t sz, uint64_t align,
                                     uint64_t low_off, uint64_t max_addr,
                                     const uint64_t *avoid, size_t navoid, uint64_t avoid_pad) {
  uint64_t eff_a = (align < 1ULL) ? 1ULL : align;
  uint64_t cur = (*cursor < 1ULL) ? 1ULL : *cursor;
  size_t guard;
  if (sz == 0ULL) sz = 1ULL;
  for (guard = 0u; guard < navoid + 8u; guard++) {
    uint64_t cand, clast, rem;
    size_t k;
    int hit = 0;
    if (eff_a <= 16ULL && low_off < 16ULL) {
      uint64_t adj_off = low_off - (low_off % eff_a);
      rem = cur & 15ULL;
      if (rem <= adj_off) {
        uint64_t d = adj_off - rem;
        if (d > max_addr - cur) return 0ULL;
        cand = cur + d;
      } else {
        uint64_t d = (16ULL - rem) + adj_off;
        if (d > max_addr - cur) return 0ULL;
        cand = cur + d;
      }
      if (cand == 0ULL) {
        if (16ULL > max_addr) return 0ULL;
        cand = 16ULL;
      }
    } else {
      rem = cur % eff_a;
      if (rem == 0ULL) {
        cand = cur;
      } else {
        uint64_t d = eff_a - rem;
        if (d > max_addr - cur) return 0ULL;
        cand = cur + d;
      }
    }
    if (sz - 1ULL > max_addr - cand) return 0ULL;
    clast = cand + (sz - 1ULL);
    for (k = 0u; k < navoid; k++) {
      uint64_t ab = avoid[k], alast;
      if (ab == 0ULL || avoid_pad == 0ULL) continue;
      alast = (avoid_pad - 1ULL > UINT64_MAX - ab) ? UINT64_MAX : (ab + (avoid_pad - 1ULL));
      if (!(clast < ab || alast < cand)) {
        if (alast >= max_addr) return 0ULL;
        cur = alast + 1ULL;
        hit = 1;
        break;
      }
    }
    if (!hit) {
      uint64_t step = (clast < max_addr - 0x100ULL) ? (clast + 0x100ULL) : max_addr;
      *cursor = (step > cand) ? step : cand;
      return cand;
    }
  }
  return 0ULL;
}

static void replay_extract_obs_ptrs(LemVal obs_evs, uint64_t pw, uint64_t *ptrs, size_t *nptrs, size_t max_ptrs) {
  size_t i, j, k;
  *nptrs = 0u;
  for (i = 0u; i < obs_evs.v.seq->len && *nptrs < max_ptrs; i++) {
    LemVal ev = obs_evs.v.seq->items[i];
    const char *vn = lem_sym_str(ev.v.en->var_sym);
    if (strcmp(vn, "Event.ForeignCall") == 0) {
      LemVal args = ev.v.en->args[1];
      for (j = 0u; j < args.v.seq->len && *nptrs < max_ptrs; j++) {
        LemVal av = args.v.seq->items[j];
        if (strcmp(lem_sym_str(av.v.en->var_sym), "Val.Bits") == 0 &&
            lem_big_to_u64(av.v.en->args[0].v.big) == pw) {
          uint64_t u = lem_big_to_u64(av.v.en->args[1].v.big);
          int dup = 0;
          if (u == 0ULL) continue;
          for (k = 0u; k < *nptrs; k++) if (ptrs[k] == u) { dup = 1; break; }
          if (!dup) ptrs[(*nptrs)++] = u;
        }
      }
    }
  }
}

static size_t replay_build_profiles(LemVal input, LemVal obs_evs, ReplayCandProfile *profs, size_t max_profs) {
  LemVal tcfg = lem_rec_get(input, lem_intern_sym("tcfg"));
  LemVal prog = lem_rec_get(input, lem_intern_sym("prog"));
  LemVal globals = lem_rec_get(prog, lem_intern_sym("globals"));
  LemVal args = lem_rec_get(input, lem_intern_sym("args"));
  uint64_t pw = lem_big_to_u64(lem_rec_get(tcfg, lem_intern_sym("ptr_width")).v.big);
  int allow_df = lem_rec_get(tcfg, lem_intern_sym("allow_denorm_flush")).v.b;
  int has_argv = replay_main_has_argv(prog);
  size_t nargs = args.v.seq->len;
  uint64_t obs_ptrs[32];
  size_t nobs = 0u, n = 0u;
  ReplayCandProfile p;

  replay_extract_obs_ptrs(obs_evs, pw, obs_ptrs, &nobs, 32u);

  /* 0. Default SC oracle */
  if (n < max_profs) { memset(&p, 0, sizeof(p)); profs[n++] = p; }

  /* 1. Observed pointer hints (for ForeignCall passing host/c99 addresses) */
  if (nobs > 0u) {
    if (n < max_profs) {
      memset(&p, 0, sizeof(p));
      p.use_obs_ptrs_for_alloca = 1;
      p.startup_push_high = 1;
      profs[n++] = p;
    }
    if (n < max_profs) {
      memset(&p, 0, sizeof(p));
      p.use_obs_ptrs_for_alloca = 1;
      p.startup_push_high = 2;
      profs[n++] = p;
    }
    if (globals.v.seq->len > 0u && n < max_profs) {
      memset(&p, 0, sizeof(p));
      p.use_obs_ptrs_for_global = 1;
      p.startup_push_high = 1;
      profs[n++] = p;
    }
    if (globals.v.seq->len > 0u && nobs > 1u && n < max_profs) {
      memset(&p, 0, sizeof(p));
      p.use_obs_ptrs_for_global = 1;
      p.use_obs_ptrs_for_alloca = 1;
      p.startup_push_high = 1;
      profs[n++] = p;
    }
    if (has_argv) {
      if (n < max_profs) {
        memset(&p, 0, sizeof(p));
        p.use_obs_ptrs_for_argv = 1;
        p.startup_push_high = 1;
        profs[n++] = p;
      }
      if (n < max_profs) {
        memset(&p, 0, sizeof(p));
        p.use_obs_ptrs_for_argv = 1;
        p.startup_push_high = 2;
        profs[n++] = p;
      }
      if (nargs > 0u && n < max_profs) {
        memset(&p, 0, sizeof(p));
        p.use_obs_ptrs_for_arg_strs = 1;
        p.startup_push_high = 1;
        profs[n++] = p;
      }
      if (nargs > 0u && n < max_profs) {
        memset(&p, 0, sizeof(p));
        p.use_obs_ptrs_for_arg_strs = 1;
        p.startup_push_high = 2;
        profs[n++] = p;
      }
      if (nargs > 0u && nobs > 1u && n < max_profs) {
        memset(&p, 0, sizeof(p));
        p.use_obs_ptrs_for_argv = 1;
        p.use_obs_ptrs_for_arg_strs = 2;
        p.startup_push_high = 1;
        profs[n++] = p;
      }
      if (nargs > 0u && nobs > nargs && n < max_profs) {
        memset(&p, 0, sizeof(p));
        p.use_obs_ptrs_for_arg_strs = 1;
        p.use_obs_ptrs_for_argv = 3;
        p.startup_push_high = 1;
        profs[n++] = p;
      }
      if (nobs > 1u && n < max_profs) {
        memset(&p, 0, sizeof(p));
        p.use_obs_ptrs_for_argv = 2;
        p.startup_push_high = 1;
        profs[n++] = p;
      }
      if (nobs > 1u && n < max_profs) {
        memset(&p, 0, sizeof(p));
        p.use_obs_ptrs_for_argv = 1;
        p.use_obs_ptrs_for_alloca = 1;
        p.startup_push_high = 1;
        profs[n++] = p;
      }
    }
  }

  /* 1b. argv startup placement (alignment and relative ordering of argv[i] and argv) */
  if (has_argv) {
    static const struct {
      uint8_t tbl_first;
      uint8_t strs_rev;
      uint8_t str_a;
      uint8_t str_b;
      uint8_t tbl_off32;
      uint8_t tbl_off64;
      uint8_t min_args;
      uint8_t argv_high;
    } av_specs[] = {
      { 0u, 0u, 0u, 0u,  0u, 0u, 0u, 0u },
      { 1u, 0u, 0u, 0u,  0u, 0u, 0u, 0u },
      { 0u, 1u, 0u, 0u,  0u, 0u, 2u, 0u },
      { 1u, 1u, 0u, 0u,  0u, 0u, 2u, 0u },
      { 0u, 0u, 8u, 8u,  8u, 8u, 1u, 0u },
      { 1u, 0u, 8u, 8u,  8u, 8u, 1u, 0u },
      { 0u, 0u, 4u, 4u,  4u, 0u, 1u, 0u },
      { 1u, 0u, 4u, 4u,  4u, 0u, 1u, 0u },
      { 0u, 0u, 2u, 2u,  0u, 0u, 1u, 0u },
      { 0u, 0u, 1u, 1u,  0u, 0u, 1u, 0u },
      { 0u, 0u, 0u, 1u,  0u, 0u, 2u, 0u },
      { 0u, 0u, 1u, 0u,  0u, 0u, 2u, 0u },
      { 0u, 0u, 0u, 4u,  0u, 0u, 2u, 0u },
      { 1u, 0u, 0u, 1u,  0u, 0u, 2u, 0u },
      { 0u, 0u, 0u, 0u, 12u, 8u, 0u, 0u },
      { 1u, 0u, 0u, 0u,  0u, 0u, 0u, 1u }
    };
    size_t i;
    for (i = 0u; i < sizeof(av_specs) / sizeof(av_specs[0]) && n < max_profs; i++) {
      if (nargs < (size_t)av_specs[i].min_args) continue;
      memset(&p, 0, sizeof(p));
      p.argv_mode = 1;
      p.argv_tbl_first = (int)av_specs[i].tbl_first;
      p.argv_strs_rev = (int)av_specs[i].strs_rev;
      p.argv_str_align_a = av_specs[i].str_a;
      p.argv_str_align_b = av_specs[i].str_b;
      p.argv_tbl_off = (pw == 32ULL) ? av_specs[i].tbl_off32 : av_specs[i].tbl_off64;
      p.argv_high = (int)av_specs[i].argv_high;
      if (av_specs[i].argv_high) p.alloca_hint_a = 0x10000ULL;
      profs[n++] = p;
    }
  }

  /* 2. Alloca alignment/placement variations */
  {
    static const uint64_t ahints[] = { 0x2000ULL, 0x2004ULL, 0x2008ULL, 0x200CULL, 0x2002ULL, 0x2001ULL };
    size_t i;
    for (i = 0u; i < sizeof(ahints) / sizeof(ahints[0]) && n < max_profs; i++) {
      memset(&p, 0, sizeof(p));
      p.alloca_hint_a = ahints[i];
      profs[n++] = p;
    }
    if (n < max_profs) {
      memset(&p, 0, sizeof(p));
      p.alloca_hint_a = 0x2000ULL;
      p.alloca_hint_b = 0x2004ULL;
      profs[n++] = p;
    }
    if (n < max_profs) {
      memset(&p, 0, sizeof(p));
      p.alloca_hint_a = 0x2004ULL;
      p.alloca_hint_b = 0x2000ULL;
      profs[n++] = p;
    }
  }

  /* 3. Denormal flush combinations when target allows flushing */
  if (allow_df) {
    static const int df_pairs[3][2] = { {1, 0}, {0, 1}, {1, 1} };
    size_t i;
    for (i = 0u; i < 3u && n < max_profs; i++) {
      memset(&p, 0, sizeof(p));
      p.flush_in = df_pairs[i][0];
      p.flush_out = df_pairs[i][1];
      profs[n++] = p;
    }
  }

  /* 4. Global vs alloca ordering and low-bit alignment (for arch_def ptr comparisons/bits) */
  if (globals.v.seq->len > 0u) {
    LemVal g0 = globals.v.seq->items[0];
    LemVal gty = lem_rec_get(g0, lem_intern_sym("ty"));
    uint64_t gal = lem_big_to_u64(lem_fn_type_align(lem_mk_u64(pw), gty).v.big);
    uint64_t gao = lem_big_to_u64(lem_rec_get(g0, lem_intern_sym("align_opt")).v.big);
    uint64_t step_al, low;
    int rel;
    if (gao > gal) gal = gao;
    step_al = (gal == 0u) ? 1u : (gal >= 16u ? 16u : gal);
    for (rel = 0; rel < 2; rel++) {
      uint64_t gbase = (rel == 0) ? 0x20000ULL : 0x40000ULL;
      uint64_t abase = 0x30000ULL;
      for (low = 0u; low < 16u && n < max_profs; low += step_al) {
        memset(&p, 0, sizeof(p));
        p.startup_global_hint = gbase + low;
        p.alloca_hint_a = abase;
        profs[n++] = p;
      }
    }
  }

  /* 5. Padding byte and NaN payload variations */
  if (n < max_profs) { memset(&p, 0, sizeof(p)); p.qnan_payload = 1ULL; profs[n++] = p; }
  if (n < max_profs) { memset(&p, 0, sizeof(p)); p.has_pad = 1; p.pad_byte = 0xAAu; profs[n++] = p; }
  if (n < max_profs) { memset(&p, 0, sizeof(p)); p.has_pad = 1; p.pad_byte = 0xFFu; profs[n++] = p; }

  return n;
}

static LemVal replay_make_startup_oracle(LemVal input, const ReplayCandProfile *prof,
                                         const uint64_t *obs_ptrs, size_t nobs) {
  LemVal tcfg = lem_rec_get(input, lem_intern_sym("tcfg"));
  LemVal prog = lem_rec_get(input, lem_intern_sym("prog"));
  LemVal globals = lem_rec_get(prog, lem_intern_sym("globals"));
  LemVal args = lem_rec_get(input, lem_intern_sym("args"));
  LemVal pw_v = lem_rec_get(tcfg, lem_intern_sym("ptr_width"));
  uint64_t pw = lem_big_to_u64(pw_v.v.big);
  uint64_t ptr_bytes = pw / 8ULL;
  uint64_t max_addr = (pw == 32ULL) ? 0xFFFFFFFFULL : UINT64_MAX;
  size_t nf = lem_rec_get(prog, lem_intern_sym("fns")).v.seq->len;
  size_t ne = lem_rec_get(prog, lem_intern_sym("externs")).v.seq->len;
  size_t ng = globals.v.seq->len;
  int has_argv = replay_main_has_argv(prog);
  size_t nargs = has_argv ? args.v.seq->len : 0u;
  LemVal ch = lem_fn_default_sc_oracle();
  if (!prof->startup_global_hint && !prof->startup_push_high && !prof->use_obs_ptrs_for_global &&
      !prof->use_obs_ptrs_for_argv && !prof->use_obs_ptrs_for_arg_strs && !prof->argv_mode) {
    return ch;
  }
  {
    size_t total = nf + ne + ng + (has_argv ? (nargs + 1u) : 0u), i;
    LemVal *hs = (total > 0u) ? (LemVal *)lem_alloc(total * sizeof(LemVal)) : NULL;
    uint64_t code_cur = (prof->startup_push_high == 2)
        ? ((pw == 32ULL) ? 0xE0000000ULL : 0x8000000000000000ULL)
        : (prof->startup_push_high == 1 ? ((pw == 32ULL) ? 0x70000000ULL : 0x10000ULL) : 1ULL);
    uint64_t glob_cur = (prof->startup_push_high == 2)
        ? ((pw == 32ULL) ? 0xF0000000ULL : 0x9000000000000000ULL)
        : (prof->startup_push_high == 1 ? ((pw == 32ULL) ? 0x78000000ULL : 0x20000ULL) : 0x20000ULL);
    uint64_t avoid_pad = 0x1000ULL;
    uint64_t av_cur;
    uint32_t fn[1];
    LemVal fv[1];
    if (has_argv) {
      uint64_t tbl_sz = ((uint64_t)nargs + 1ULL) * ptr_bytes;
      if (tbl_sz > avoid_pad) avoid_pad = tbl_sz;
    }
    for (i = 0u; i < nf + ne; i++) {
      if (prof->startup_push_high > 0) {
        uint64_t a = replay_pick_disjoint(&code_cur, 1ULL, 16ULL, 0ULL, max_addr, obs_ptrs, nobs, avoid_pad);
        hs[i] = lem_mk_u64(a);
      } else {
        hs[i] = lem_mk_u64(code_cur + (uint64_t)i * 16ULL);
      }
    }
    for (i = 0u; i < ng; i++) {
      if (prof->use_obs_ptrs_for_global && i < nobs) {
        hs[nf + ne + i] = lem_mk_u64(obs_ptrs[i]);
      } else if (prof->startup_global_hint && i == 0u) {
        hs[nf + ne + i] = lem_mk_u64(prof->startup_global_hint);
      } else {
        LemVal g = globals.v.seq->items[i];
        uint64_t gsz = lem_big_to_u64(lem_fn_type_size(pw_v, lem_rec_get(g, lem_intern_sym("ty"))).v.big);
        uint64_t gal = lem_big_to_u64(lem_fn_type_align(pw_v, lem_rec_get(g, lem_intern_sym("ty"))).v.big);
        uint64_t gao = lem_big_to_u64(lem_rec_get(g, lem_intern_sym("align_opt")).v.big);
        uint64_t a;
        if (gao > gal) gal = gao;
        if (gal < 1ULL) gal = 1ULL;
        if (gsz < 1ULL) gsz = 1ULL;
        a = replay_pick_disjoint(&glob_cur, gsz, gal, 0ULL, max_addr,
                                 prof->startup_push_high > 0 ? obs_ptrs : NULL,
                                 prof->startup_push_high > 0 ? nobs : 0u, avoid_pad);
        hs[nf + ne + i] = lem_mk_u64(a);
      }
    }
    if (has_argv) {
      uint64_t tbl_sz = ((uint64_t)nargs + 1ULL) * ptr_bytes;
      uint64_t tbl_obs = 0ULL;
      const uint64_t *av_avoid = (prof->startup_push_high > 0 || prof->use_obs_ptrs_for_argv ||
                                  prof->use_obs_ptrs_for_arg_strs) ? obs_ptrs : NULL;
      size_t av_navoid = av_avoid ? nobs : 0u;
      if (prof->startup_push_high == 2) {
        av_cur = (pw == 32ULL) ? 0xF4000000ULL : 0xA000000000000000ULL;
      } else if (prof->startup_push_high == 1) {
        av_cur = (pw == 32ULL) ? 0x7C000000ULL : 0x30000ULL;
      } else if (prof->argv_high) {
        av_cur = 0x80000ULL;
      } else if (prof->startup_global_hint) {
        av_cur = (prof->startup_global_hint > 0x50000ULL) ? (prof->startup_global_hint + 0x10000ULL) : 0x60000ULL;
      } else {
        av_cur = (glob_cur > 0x30000ULL) ? glob_cur : 0x30000ULL;
      }
      if (av_cur < glob_cur) av_cur = glob_cur;
      if (prof->use_obs_ptrs_for_argv == 1 && nobs >= 1u) tbl_obs = obs_ptrs[0];
      else if (prof->use_obs_ptrs_for_argv == 2 && nobs >= 1u) tbl_obs = obs_ptrs[nobs - 1u];
      else if (prof->use_obs_ptrs_for_argv == 3 && nobs > nargs) tbl_obs = obs_ptrs[nargs];
      if (tbl_obs != 0ULL) {
        if ((tbl_obs % ptr_bytes) != 0ULL || tbl_sz == 0ULL || tbl_sz - 1ULL > max_addr - tbl_obs) {
          tbl_obs = 0ULL;
        }
      }
      if (prof->argv_tbl_first) {
        uint64_t ta = tbl_obs ? tbl_obs
            : replay_pick_disjoint(&av_cur, tbl_sz, ptr_bytes, (uint64_t)prof->argv_tbl_off,
                                   max_addr, av_avoid, av_navoid, avoid_pad);
        hs[nf + ne + ng + nargs] = lem_mk_u64(ta);
      }
      for (i = 0u; i < nargs; i++) {
        size_t ai = prof->argv_strs_rev ? (nargs - 1u - i) : i;
        uint64_t csz = (uint64_t)args.v.seq->items[ai].v.seq->len + 1ULL;
        uint64_t sobs = 0ULL;
        uint64_t off = (uint64_t)(((ai & 1u) == 0u) ? prof->argv_str_align_a : prof->argv_str_align_b);
        uint64_t sa;
        if (prof->use_obs_ptrs_for_arg_strs == 1 && ai < nobs) sobs = obs_ptrs[ai];
        else if (prof->use_obs_ptrs_for_arg_strs == 2 && ai + 1u < nobs) sobs = obs_ptrs[ai + 1u];
        if (sobs != 0ULL && (csz - 1ULL > max_addr - sobs)) sobs = 0ULL;
        sa = sobs ? sobs
            : replay_pick_disjoint(&av_cur, csz, 1ULL, off, max_addr, av_avoid, av_navoid, avoid_pad);
        hs[nf + ne + ng + ai] = lem_mk_u64(sa);
      }
      if (!prof->argv_tbl_first) {
        uint64_t ta = tbl_obs ? tbl_obs
            : replay_pick_disjoint(&av_cur, tbl_sz, ptr_bytes, (uint64_t)prof->argv_tbl_off,
                                   max_addr, av_avoid, av_navoid, avoid_pad);
        hs[nf + ne + ng + nargs] = lem_mk_u64(ta);
      }
    }
    fn[0] = lem_intern_sym("addr_hints");
    fv[0] = lem_mk_list(total, hs);
    return lem_rec_with(ch, 1u, fn, fv);
  }
}

static LemVal replay_make_step_internal_oracle(const ReplayCandProfile *prof,
                                               const uint64_t *obs_ptrs, size_t nobs,
                                               size_t alloca_idx, int is_alloca) {
  LemVal ch = lem_fn_default_sc_oracle();
  uint32_t fns[5];
  LemVal fvs[5];
  size_t nf = 0u;
  uint64_t ahint = 0ULL;

  if (is_alloca) {
    if (prof->use_obs_ptrs_for_alloca) {
      size_t off = (prof->use_obs_ptrs_for_global ? 1u : 0u) +
                   (prof->use_obs_ptrs_for_argv == 1 ? 1u : 0u);
      if (off + alloca_idx < nobs) ahint = obs_ptrs[off + alloca_idx];
    } else if (prof->alloca_hint_b != 0ULL) {
      ahint = ((alloca_idx & 1u) == 0u) ? prof->alloca_hint_a : prof->alloca_hint_b;
    } else if (prof->alloca_hint_a != 0ULL) {
      ahint = prof->alloca_hint_a + (uint64_t)alloca_idx * 0x100ULL;
    }
  } else if (prof->alloca_hint_a != 0ULL && !prof->use_obs_ptrs_for_alloca) {
    ahint = prof->alloca_hint_a;
  }

  if (ahint != 0ULL) {
    fns[nf] = lem_intern_sym("alloc_addr_hint");
    fvs[nf++] = lem_mk_u64(ahint);
  }
  if (prof->flush_in) {
    fns[nf] = lem_intern_sym("flush_denorm_in");
    fvs[nf++] = lem_mk_bool(1);
  }
  if (prof->flush_out) {
    fns[nf] = lem_intern_sym("flush_denorm_out");
    fvs[nf++] = lem_mk_bool(1);
  }
  if (prof->qnan_payload != 0ULL) {
    fns[nf] = lem_intern_sym("qnan_payload");
    fvs[nf++] = lem_mk_u64(prof->qnan_payload);
  }
  if (prof->has_pad) {
    LemVal pb = lem_mk_u64((uint64_t)prof->pad_byte);
    fns[nf] = lem_intern_sym("pad_bytes");
    fvs[nf++] = lem_mk_list(1u, &pb);
  }
  if (nf == 0u) return ch;
  return lem_rec_with(ch, nf, fns, fvs);
}

static int replay_sim_profile(LemVal input, LemVal observed, const ReplayCandProfile *prof,
                              const uint64_t *obs_ptrs, size_t nobs, uint64_t steps_bound,
                              LemVal *tape_out) {
  LemVal tcfg = lem_rec_get(input, lem_intern_sym("tcfg"));
  LemVal prog = lem_rec_get(input, lem_intern_sym("prog"));
  LemVal args = lem_rec_get(input, lem_intern_sym("args"));
  LemVal responses = lem_rec_get(input, lem_intern_sym("responses"));
  LemVal pw_v = lem_rec_get(tcfg, lem_intern_sym("ptr_width"));
  LemVal obs_evs = lem_tuple_proj(observed, 1u);
  LemVal obs_st = lem_tuple_proj(observed, 2u);
  LemVal startup = replay_make_startup_oracle(input, prof, obs_ptrs, nobs);
  LemVal cfg_opt = lem_demand_fn_init_config(tcfg, prog, args, startup);
  LemVal cfg;
  LemVal *choices = NULL;
  size_t nch = 0u, ch_cap = 0u, reply_idx = 0u, pos = 0u, alloca_idx = 0u;
  uint64_t clock_ns = 0u, step_i;
  int failed = 0;

  if (strcmp(lem_sym_str(cfg_opt.v.en->var_sym), "some") != 0) {
    uint32_t fn[2]; LemVal fv[2];
    fn[0] = lem_intern_sym("startup"); fv[0] = startup;
    fn[1] = lem_intern_sym("choices"); fv[1] = lem_mk_list(0u, NULL);
    *tape_out = lem_mk_rec(lem_intern_sym("ReplayTape"), 2u, fn, fv);
    return 0;
  }
  cfg = cfg_opt.v.en->args[0];

  for (step_i = 0u; step_i < steps_bound; step_i++) {
    LemVal st = lem_rec_get(cfg, lem_intern_sym("status"));
    LemVal ex, req, raw_ch, step_ch, res, ev, next_cfg;
    int is_alloca, is_map_req = 0, map_fail_req = 0;
    if (lem_fn_is_terminal(st).v.b) break;
    ex = lem_rec_get(cfg, lem_intern_sym("exec"));
    is_alloca = replay_next_instr_is_alloca(ex);
    req = lem_fn_replay_request(ex);
    raw_ch = replay_make_step_internal_oracle(prof, obs_ptrs, nobs, alloca_idx, is_alloca);
    if (is_alloca) alloca_idx++;
    step_ch = raw_ch;
    if (strcmp(lem_sym_str(req.v.en->var_sym), "ReplayRequest.Internal") != 0) {
      LemVal r;
      if (reply_idx >= responses.v.seq->len) { failed = 1; break; }
      r = responses.v.seq->items[reply_idx];
      if (!lem_fn_replay_response_ok(pw_v, req, r, lem_mk_u64(clock_ns)).v.b) { failed = 1; break; }
      reply_idx++;
      if (strcmp(lem_sym_str(req.v.en->var_sym), "ReplayRequest.Builtin") == 0 &&
          strcmp(req.v.en->args[0].v.str.data, "map") == 0) {
        is_map_req = 1;
        map_fail_req = lem_rec_get(r, lem_intern_sym("map_fail")).v.b;
      }
      step_ch = replay_apply_response_to_oracle(step_ch, req, r, &clock_ns);
    }
    if (nch == ch_cap) {
      size_t nc = ch_cap ? ch_cap * 2u : 32u;
      LemVal *ncp = (LemVal *)realloc(choices, nc * sizeof(LemVal));
      if (!ncp) exit(2);
      choices = ncp;
      ch_cap = nc;
    }
    choices[nch++] = raw_ch;
    res = lem_fn_step(cfg, step_ch);
    ev = lem_tuple_proj(res, 1u);
    next_cfg = lem_tuple_proj(res, 2u);
    if (is_map_req && !lem_fn_is_terminal(lem_rec_get(next_cfg, lem_intern_sym("status"))).v.b) {
      size_t old_na = lem_rec_get(lem_rec_get(cfg, lem_intern_sym("mem")), lem_intern_sym("allocs")).v.seq->len;
      size_t new_na = lem_rec_get(lem_rec_get(next_cfg, lem_intern_sym("mem")), lem_intern_sym("allocs")).v.seq->len;
      if ((old_na == new_na) != map_fail_req) { failed = 1; break; }
    }
    if (strcmp(lem_sym_str(ev.v.en->var_sym), "Event.Silent") != 0) {
      if (pos >= obs_evs.v.seq->len || !lem_val_eq(ev, obs_evs.v.seq->items[pos])) {
        failed = 1;
        break;
      }
      pos++;
    }
    cfg = next_cfg;
  }

  {
    uint32_t fn[2]; LemVal fv[2];
    fn[0] = lem_intern_sym("startup"); fv[0] = startup;
    fn[1] = lem_intern_sym("choices"); fv[1] = lem_mk_list(nch, choices);
    *tape_out = lem_mk_rec(lem_intern_sym("ReplayTape"), 2u, fn, fv);
  }
  free(choices);
  if (failed) return 0;
  return (pos == obs_evs.v.seq->len &&
          lem_val_eq(lem_rec_get(cfg, lem_intern_sym("status")), obs_st));
}

LemVal lem_demand_fn_replay_candidates(LemVal input, LemVal observed, LemVal attempts_v, LemVal steps_v) {
  uint64_t attempts = lem_big_to_u64(attempts_v.v.big);
  uint64_t steps = lem_big_to_u64(steps_v.v.big);
  uint64_t eff_attempts = attempts;
  ReplayCandProfile profs[64];
  uint64_t obs_ptrs[32];
  size_t nprofs, nobs = 0u, p;
  LemBinBuf *saved_tapes = NULL;
  size_t nsaved = 0u;
  LemVal result;

  if (replay_attempts_override_set && replay_attempts_override < eff_attempts) {
    eff_attempts = replay_attempts_override;
  }
  if (eff_attempts == 0u || !lem_fn_replay_input_ok(input).v.b ||
      !lem_fn_is_terminal(lem_tuple_proj(observed, 2u)).v.b) {
    result = lem_mk_list(0u, NULL);
    replay_last_search_save(observed, result, attempts, steps);
    return result;
  }
  {
    LemVal tcfg = lem_rec_get(input, lem_intern_sym("tcfg"));
    uint64_t pw = lem_big_to_u64(lem_rec_get(tcfg, lem_intern_sym("ptr_width")).v.big);
    replay_extract_obs_ptrs(lem_tuple_proj(observed, 1u), pw, obs_ptrs, &nobs, 32u);
  }
  {
    size_t cap = (eff_attempts < 64u) ? (size_t)eff_attempts : 64u;
    nprofs = replay_build_profiles(input, lem_tuple_proj(observed, 1u), profs, cap);
  }
  saved_tapes = (LemBinBuf *)calloc(nprofs ? nprofs : 1u, sizeof(LemBinBuf));
  if (!saved_tapes) exit(2);

  for (p = 0u; p < nprofs; p++) {
    LemArenaMark cmark = lem_arena_mark();
    LemVal tape;
    int matched = replay_sim_profile(input, observed, &profs[p], obs_ptrs, nobs, steps, &tape);
    lem_bin_buf_init(&saved_tapes[nsaved]);
    lem_bin_write_val(&saved_tapes[nsaved], tape, 0u);
    lem_arena_reset(cmark);
    if (!saved_tapes[nsaved].err) nsaved++;
    else lem_bin_buf_free(&saved_tapes[nsaved]);
    if (matched) break;
  }

  {
    LemVal *items = (nsaved > 0u) ? (LemVal *)lem_alloc(nsaved * sizeof(LemVal)) : NULL;
    size_t i;
    for (i = 0u; i < nsaved; i++) {
      LemBinReader r;
      r.data = saved_tapes[i].data;
      r.len = saved_tapes[i].len;
      r.pos = 0u;
      r.err = 0;
      items[i] = lem_bin_read_val(&r, 0u);
      lem_bin_buf_free(&saved_tapes[i]);
    }
    free(saved_tapes);
    result = lem_mk_list(nsaved, items);
  }
  replay_last_search_save(observed, result, attempts, steps);
  return result;
}

/* ---- Adapter 4: @replay_gate(input, runner, observed, result) ---- */

LemVal lem_demand_fn_replay_gate(LemVal input, LemVal runner_v, LemVal observed, LemVal result) {
  const char *runner = runner_v.v.str.data ? runner_v.v.str.data : "unknown";
  const char *rkind = lem_sym_str(result.v.en->var_sym);
  if (strcmp(rkind, "ReplayResult.Matched") == 0) {
    LemVal tape = result.v.en->args[0];
    if (!lem_fn_replay_witness(input, observed, tape).v.b) {
      uint64_t att = 64u, stp = 50000u;
      LemVal cands = replay_last_search_load_cands(observed, &att, &stp);
      replay_abort_inconclusive(runner, input, observed, cands, att, stp,
                                1, "matched_witness_failed_verify", "matched witness failed");
    }
    return lem_mk_bool(1);
  }
  if (strcmp(rkind, "ReplayResult.Refuted") == 0) {
    uint64_t att = 64u, stp = 50000u;
    LemVal cands = replay_last_search_load_cands(observed, &att, &stp);
    char art[512];
    replay_persist_failure(runner, input, observed, cands, att, stp, result,
                           0, NULL, art, sizeof(art));
    fprintf(stderr, "  [REFUTED] %s:%d: runner=%s saved=%s\n",
            replay_cur_file, replay_cur_line, runner, art);
    return lem_mk_bool(0);
  }
  {
    uint64_t att = 64u, stp = 50000u;
    LemVal cands = replay_last_search_load_cands(observed, &att, &stp);
    replay_abort_inconclusive(runner, input, observed, cands, att, stp,
                              0, NULL, "witness search exhausted");
    return lem_mk_bool(0);
  }
}

/* ---- Offline failure replay CLI: lemmy0 --replay-saved <file> ---- */

static const char *replay_result_tag_name(LemVal r) {
  const char *vn = lem_sym_str(r.v.en->var_sym);
  if (strcmp(vn, "ReplayResult.Matched") == 0) return "Matched";
  if (strcmp(vn, "ReplayResult.Refuted") == 0) return "Refuted";
  if (strcmp(vn, "ReplayResult.Inconclusive") == 0) return "Inconclusive";
  return vn;
}

static int run_replay_saved(const char *path) {
  LemReplayFailureRecord rec;
  LemVal replayed;
  uint64_t before_calls = replay_runner_call_count;
  if (!lem_replay_read_fail_file(path, &rec)) {
    fprintf(stderr, "lemmy0 --replay-saved: cannot read valid failure record: %s\n", path);
    return 1;
  }
  replayed = lem_fn_replay_search(rec.input, rec.observed, rec.candidates,
                                  lem_mk_u64(rec.attempts), lem_mk_u64(rec.steps));
  printf("replay-saved: file=%s:%d seed=0x%lx draw=%lu runner=%s format=v%u cand=%s "
         "bounds=(%lu,%lu) candidates=%lu capture_err=%s saved=%s replayed=%s runner_calls=%lu\n",
         rec.file, (int)rec.line, (unsigned long)rec.seed, (unsigned long)rec.draw,
         rec.runner, (unsigned)rec.format_ver, rec.cand_ver,
         (unsigned long)rec.attempts, (unsigned long)rec.steps,
         (unsigned long)rec.candidates.v.seq->len,
         rec.has_capture_err ? rec.capture_err : "none",
         replay_result_tag_name(rec.result),
         replay_result_tag_name(replayed),
         (unsigned long)(replay_runner_call_count - before_calls));
  if (replay_runner_call_count != before_calls) {
    fprintf(stderr, "lemmy0 --replay-saved: unexpected runner invocation during offline replay\n");
    return 1;
  }
  if (!lem_val_eq(replayed, rec.result)) {
    fprintf(stderr, "lemmy0 --replay-saved: replayed result differs from saved result\n");
    return 1;
  }
  return 0;
}

/* ---- Typed ReplayInput generator covering all 15 families at W=32 & W=64 + env/CLI/placement ---- */

static LemVal mk_replay_response(int map_fail, LemVal io_val, int64_t sys_ret,
                                 const uint8_t *sys_bs, size_t nbs, uint64_t clock_ns,
                                 LemVal fretts, LemVal fwrites) {
  static const char *const fn[7] = {
    "map_fail", "io_val", "sys_ret", "sys_bytes", "clock_ns", "foreign_rets", "foreign_writes"
  };
  LemVal fv[7];
  LemVal *bitems = (nbs > 0u) ? (LemVal *)lem_alloc(nbs * sizeof(LemVal)) : NULL;
  size_t i;
  for (i = 0u; i < nbs; i++) bitems[i] = lem_mk_u64((uint64_t)sys_bs[i]);
  fv[0] = lem_mk_bool(map_fail);
  fv[1] = io_val;
  fv[2] = lem_mk_i64(sys_ret);
  fv[3] = lem_mk_list(nbs, bitems);
  fv[4] = lem_mk_u64(clock_ns);
  fv[5] = fretts;
  fv[6] = fwrites;
  return mk_rec_pairs("ReplayResponse", 7u, fn, fv);
}

static LemVal mk_byte_arg(const uint8_t *bs, size_t n) {
  LemVal *items = (n > 0u) ? (LemVal *)lem_alloc(n * sizeof(LemVal)) : NULL;
  size_t i;
  for (i = 0u; i < n; i++) items[i] = lem_mk_u64((uint64_t)bs[i]);
  return lem_mk_list(n, items);
}

static LemVal mk_replay_tcfg(uint64_t pw, int allow_df) {
  static const char *const tc_fn[6] = {
    "target", "ptr_width", "features", "allow_denorm_flush", "spirv_int64", "spirv_float64"
  };
  LemVal fv[6], feats = lem_set_empty();
  feats = lem_set_insert(feats, lem_mk_sym("sse2"));
  feats = lem_set_insert(feats, lem_mk_sym("avx2"));
  fv[0] = lem_mk_enum(lem_intern_sym("Target.X86_64"), 0u, NULL);
  fv[1] = lem_mk_u64(pw);
  fv[2] = feats;
  fv[3] = lem_mk_bool(allow_df);
  fv[4] = lem_mk_bool(1);
  fv[5] = lem_mk_bool(1);
  return mk_rec_pairs("TargetConfig", 6u, tc_fn, fv);
}

static LemVal mk_replay_input(LemVal tcfg, LemVal prog, LemVal args, LemVal responses) {
  static const char *const fn[4] = { "tcfg", "prog", "args", "responses" };
  LemVal fv[4];
  fv[0] = tcfg;
  fv[1] = prog;
  fv[2] = args;
  fv[3] = responses;
  return mk_rec_pairs("ReplayInput", 4u, fn, fv);
}

static LemVal gen_replay_multi_feature(uint64_t pw, int variant) {
  static const uint8_t a0_v0[2] = { 0u, 97u };
  static const uint8_t a1_v0[2] = { 39u, 98u };
  static const uint8_t a0_v1[3] = { 39u, 0u, 99u };
  static const uint8_t rbyte[1] = { 42u };
  LemVal tcfg = mk_replay_tcfg(pw, variant & 1);
  LemVal prog, args, resps;
  LemVal arg_items[2];
  LemVal resp_items[10];
  LemVal zero32 = lem_mk_enum(lem_intern_sym("Val.Bits"), 2u,
                              (LemVal[]){ lem_mk_u64(32u), lem_mk_u64(0u) });
  LemVal io_v = lem_mk_enum(lem_intern_sym("Val.Bits"), 2u,
                            (LemVal[]){ lem_mk_u64(32u), lem_mk_u64(7u + (uint64_t)variant) });
  LemVal f_ret = lem_mk_enum(lem_intern_sym("Val.Bits"), 2u,
                             (LemVal[]){ lem_mk_u64(32u), lem_mk_u64(11u) });
  const char *src;

  if ((variant & 1) == 0) {
    src =
      "extern \"map\" fn @map(%n : i64) → (ptr)\n"
      "extern \"unmap\" fn @unmap(%p : ptr, %n : i64) → (i32)\n"
      "extern \"write\" fn @write(%fd : i32, %p : ptr, %n : i64) → (i64)\n"
      "extern \"open\" fn @open(%p : ptr, %n : i64, %fl : i32, %md : i32) → (i32)\n"
      "extern \"read\" fn @read(%fd : i32, %p : ptr, %n : i64) → (i64)\n"
      "extern \"close\" fn @close(%fd : i32) → (i32)\n"
      "extern \"clock_ns\" fn @clock() → (i64)\n"
      "extern \"C\" \"probe\" fn @probe(%p : ptr) → (i32)\n"
      "global @msg : [4 × i8] const = [65, 66, 67, 68]\n"
      "global @g : i32 mut = 0\n"
      "arch_def x86_64.avx2.before(%p : ptr, %q : ptr) → i1 { icmp ult ptr %p, %q }\n"
      "export \"main\" fn @main(%argc : iptr, %argv : ptr) → (i32) {\n"
      "entry:\n"
      "  %a0 = load ptr, %argv\n"
      "  %a0p1 = ptradd %a0, 1\n"
      "  %c0 = load i8, %a0p1\n"
      "  %m0 = call @map(4096)\n"
      "  %m0z = icmp eq ptr %m0, null\n"
      "  %m1 = call @map(4096)\n"
      "  store i32 5, %m1\n"
      "  %_u = call @unmap(%m1, 4096)\n"
      "  %mp = addr @msg\n"
      "  %w1 = call @write(99, %mp, 4)\n"
      "  %w2 = call @write(7, %mp, 4)\n"
      "  %dev = inttoptr iptr 8192 to ptr\n"
      "  %iv = load.io i32, %dev\n"
      "  store.io i32 %iv, %dev\n"
      "  %fd = call @open(%mp, 4, 0, 0)\n"
      "  %rb = alloca i8\n"
      "  %rn = call @read(%fd, %rb, 1)\n"
      "  %cl = call @close(%fd)\n"
      "  %t0 = call @clock()\n"
      "  %t1 = call @clock()\n"
      "  %fr = call @probe(%rb)\n"
      "  %gp = addr @g\n"
      "  %lt = arch.x86_64.avx2.before (ptr, ptr) → i1 (%gp, %rb)\n"
      "  %b0 = zext i1 %m0z to i32\n"
      "  %b1 = zext i1 %lt to i32\n"
      "  %c32 = zext i8 %c0 to i32\n"
      "  %w1s = trunc i64 %w1 to i32\n"
      "  %w2s = trunc i64 %w2 to i32\n"
      "  %rns = trunc i64 %rn to i32\n"
      "  %ts = trunc i64 %t1 to i32\n"
      "  %s0 = add i32 %c32, %b0\n"
      "  %s1 = add i32 %s0, %b1\n"
      "  %s2 = add i32 %s1, %w1s\n"
      "  %s3 = add i32 %s2, %w2s\n"
      "  %s4 = add i32 %s3, %iv\n"
      "  %s5 = add i32 %s4, %rns\n"
      "  %s6 = add i32 %s5, %cl\n"
      "  %s7 = add i32 %s6, %fr\n"
      "  %s8 = add i32 %s7, %ts\n"
      "  ret(%s8)\n"
      "}\n";
    prog = lem_demand_fn_parse_core(lem_mk_u64(pw), lem_mk_str(src)).v.en->args[0];
    arg_items[0] = mk_byte_arg(a0_v0, sizeof(a0_v0));
    arg_items[1] = mk_byte_arg(a1_v0, sizeof(a1_v0));
    args = lem_mk_list(2u, arg_items);
    resp_items[0] = mk_replay_response(1, zero32, 0, NULL, 0u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[1] = mk_replay_response(0, zero32, 0, NULL, 0u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[2] = mk_replay_response(0, zero32, 2, NULL, 0u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[3] = mk_replay_response(0, zero32, -5, NULL, 0u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[4] = mk_replay_response(0, io_v, 0, NULL, 0u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[5] = mk_replay_response(0, zero32, 5, NULL, 0u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[6] = mk_replay_response(0, zero32, 1, rbyte, 1u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[7] = mk_replay_response(0, zero32, -1, NULL, 0u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[8] = mk_replay_response(0, zero32, 0, NULL, 0u, 17u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[9] = mk_replay_response(0, zero32, 0, NULL, 0u, 23u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    {
      LemVal all_resps[11];
      size_t ri;
      for (ri = 0u; ri < 10u; ri++) all_resps[ri] = resp_items[ri];
      all_resps[10] = mk_replay_response(0, zero32, 0, NULL, 0u, 0u, lem_mk_list(1u, &f_ret), lem_mk_list(0u, NULL));
      resps = lem_mk_list(11u, all_resps);
    }
  } else {
    src =
      "extern \"map\" fn @map(%n : i64) → (ptr)\n"
      "extern \"write\" fn @write(%fd : i32, %p : ptr, %n : i64) → (i64)\n"
      "extern \"exit\" fn @exit(%code : i32) → ()\n"
      "global @msg : [3 × i8] const = [88, 89, 90]\n"
      "export \"main\" fn @main(%argc : iptr, %argv : ptr) → (i32) {\n"
      "entry:\n"
      "  %a0 = load ptr, %argv\n"
      "  %b0 = load i8, %a0\n"
      "  %p2 = ptradd %a0, 2\n"
      "  %b2 = load i8, %p2\n"
      "  %p = alloca i32\n"
      "  store i32 42, %p\n"
      "  %al = load i32, %p, align 8\n"
      "  %s = alloca { i8, i32 }\n"
      "  store { i8, i32 } { 1, 2 }, %s\n"
      "  %pp = ptradd %s, 1\n"
      "  %pb = load i8, %pp\n"
      "  %m = call @map(4096)\n"
      "  %mf = icmp eq ptr %m, null\n"
      "  %mp = addr @msg\n"
      "  %w1 = call @write(42, %mp, 3)\n"
      "  %w2 = call @write(7, %mp, 3)\n"
      "  %fv = fhw.fma f32 0f32:00400000, 2.0, 0.0\n"
      "  %fb = bitcast f32 %fv to i32\n"
      "  %nv = fhw.sqrt f32 -1.0\n"
      "  %nb = bitcast f32 %nv to i32\n"
      "  %x0 = zext i8 %b0 to i32\n"
      "  %x1 = zext i8 %b2 to i32\n"
      "  %x2 = zext i8 %pb to i32\n"
      "  %x3 = zext i1 %mf to i32\n"
      "  %x4 = trunc i64 %w1 to i32\n"
      "  %x5 = trunc i64 %w2 to i32\n"
      "  %r0 = add i32 %x0, %x1\n"
      "  %r1 = add i32 %r0, %x2\n"
      "  %r2 = add i32 %r1, %x3\n"
      "  %r3 = add i32 %r2, %x4\n"
      "  %r4 = add i32 %r3, %x5\n"
      "  %r5 = add i32 %r4, %al\n"
      "  %r6 = xor i32 %r5, %fb\n"
      "  %r7 = xor i32 %r6, %nb\n"
      "  call @exit(%r7)\n"
      "  ret(0)\n"
      "}\n";
    prog = lem_demand_fn_parse_core(lem_mk_u64(pw), lem_mk_str(src)).v.en->args[0];
    arg_items[0] = mk_byte_arg(a0_v1, sizeof(a0_v1));
    args = lem_mk_list(1u, arg_items);
    resp_items[0] = mk_replay_response(1, zero32, 0, NULL, 0u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[1] = mk_replay_response(0, zero32, 2, NULL, 0u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resp_items[2] = mk_replay_response(0, zero32, -9, NULL, 0u, 0u, lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
    resps = lem_mk_list(3u, resp_items);
  }
  return mk_replay_input(tcfg, prog, args, resps);
}

static LemVal gen_replay_input(size_t draw_idx) {
  size_t slot = draw_idx % 32u;
  if (slot < 30u) {
    uint64_t pw = (slot < 15u) ? 32ULL : 64ULL;
    unsigned fam = (unsigned)(slot % 15u);
    int allow_df = (fam == 6u || fam == 8u || fam == 13u) ? (int)(pw == 64ULL) : 0;
    LemVal tcfg = mk_replay_tcfg(pw, allow_df);
    LemVal prog = gen_core_program_family(pw, fam);
    LemVal args = lem_mk_list(0u, NULL);
    LemVal resps = lem_mk_list(0u, NULL);
    LemVal zero32 = lem_mk_enum(lem_intern_sym("Val.Bits"), 2u,
                                (LemVal[]){ lem_mk_u64(32u), lem_mk_u64(0u) });
    if (fam == 5u) {
      LemVal r0 = mk_replay_response(pw == 32ULL ? 1 : 0, zero32, 0, NULL, 0u, 0u,
                                     lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
      resps = lem_mk_list(1u, &r0);
    } else if (fam == 7u) {
      int64_t wret = (pw == 32ULL) ? 2 : -5;
      LemVal r0 = mk_replay_response(0, zero32, wret, NULL, 0u, 0u,
                                     lem_mk_list(0u, NULL), lem_mk_list(0u, NULL));
      resps = lem_mk_list(1u, &r0);
    }
    return mk_replay_input(tcfg, prog, args, resps);
  }
  if (slot == 30u) return gen_replay_multi_feature(64ULL, 0);
  return gen_replay_multi_feature(32ULL, 1);
}

#endif /* LEM_HAS_REPLAY_CONTRACT */
#endif /* !LEM_FAST_DRIVER */
#endif /* LEMMY0_REPLAY_CHECKS_H */
