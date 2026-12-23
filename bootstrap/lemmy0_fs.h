/* Optional ISO C99 filesystem environment for compiled bootstrap programs.
   Default oracle mode and LEM_STDIO stream mode remain unchanged. */
#ifndef LEMMY0_FS_H
#define LEMMY0_FS_H

#if defined(__unix__) || defined(__APPLE__)
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#include <errno.h>
#include <signal.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#endif

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define LEM_FS_MAX_FDS 256

#ifdef LEM_CORE_SHARDED
#ifdef LEM_CORE_SHARD_IMPL
FILE *lem_fs_files[LEM_FS_MAX_FDS];
uint8_t lem_fs_modes[LEM_FS_MAX_FDS];
#else
extern FILE *lem_fs_files[LEM_FS_MAX_FDS];
extern uint8_t lem_fs_modes[LEM_FS_MAX_FDS];
#endif
#else
static FILE *lem_fs_files[LEM_FS_MAX_FDS];
static uint8_t lem_fs_modes[LEM_FS_MAX_FDS];
#endif

static inline int lem_fs_init(void) {
  size_t i;
  for (i = 0; i < LEM_FS_MAX_FDS; i++) {
    lem_fs_files[i] = NULL;
    lem_fs_modes[i] = 0;
  }
  return setvbuf(stdout, NULL, _IONBF, 0) == 0 &&
         setvbuf(stderr, NULL, _IONBF, 0) == 0;
}

static inline int32_t lem_fs_open(const void *path, size_t n, int32_t flags, int32_t mode) {
  const char *fmode;
  uint8_t mask;
  int fd;
  char *zpath;
  FILE *fp;
  if (!path || n == 0 || n == SIZE_MAX || mode != 0 || memchr(path, '\0', n) != NULL) return -1;
  switch (flags) {
  case 0: fmode = "rb"; mask = 1u; break;
  case 1: fmode = "wb"; mask = 2u; break;
  case 2: fmode = "ab"; mask = 2u; break;
  default: return -1;
  }
  for (fd = 3; fd < LEM_FS_MAX_FDS; fd++) {
    if (!lem_fs_files[fd]) break;
  }
  if (fd >= LEM_FS_MAX_FDS) return -1;
  zpath = (char *)malloc(n + 1u);
  if (!zpath) return -1;
  memcpy(zpath, path, n);
  zpath[n] = '\0';
  fp = fopen(zpath, fmode);
  free(zpath);
  if (!fp) return -1;
  lem_fs_files[fd] = fp;
  lem_fs_modes[fd] = mask;
  return (int32_t)fd;
}

static inline int64_t lem_fs_read(int64_t fd, void *p, size_t n) {
  FILE *in;
  size_t got;
  if (fd == 0) {
    in = stdin;
  } else if (fd >= 3 && fd < LEM_FS_MAX_FDS && lem_fs_files[fd] && (lem_fs_modes[fd] & 1u)) {
    in = lem_fs_files[fd];
  } else {
    return -1;
  }
  if (n == 0) return 0;
  got = fread(p, 1u, n, in);
  return got == 0 && ferror(in) ? -1 : (int64_t)got;
}

static inline int64_t lem_fs_write(int64_t fd, const void *p, size_t n) {
  FILE *out;
  size_t put;
  if (fd == 1 || fd == 2) {
    out = fd == 2 ? stderr : stdout;
  } else if (fd >= 3 && fd < LEM_FS_MAX_FDS && lem_fs_files[fd] && (lem_fs_modes[fd] & 2u)) {
    out = lem_fs_files[fd];
  } else {
    return -1;
  }
  if (n == 0) return 0;
  put = fwrite(p, 1u, n, out);
  if (put == 0 && ferror(out)) return -1;
  return (int64_t)put;
}

static inline int32_t lem_fs_close(int64_t fd) {
  FILE *fp;
  if (fd < 3 || fd >= LEM_FS_MAX_FDS || !lem_fs_files[fd]) return -1;
  fp = lem_fs_files[fd];
  lem_fs_files[fd] = NULL;
  lem_fs_modes[fd] = 0;
  return fclose(fp) == 0 ? 0 : -1;
}

static inline uint64_t lem_fs_clock_ns(void) {
#if defined(__unix__) || defined(__APPLE__)
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) == 0) {
    return (uint64_t)ts.tv_sec * UINT64_C(1000000000) + (uint64_t)ts.tv_nsec;
  }
#endif
  return 0ULL;
}

static inline int64_t lem_fs_fork(void) {
#if defined(__unix__) || defined(__APPLE__)
  pid_t pid;
  fflush(stdout);
  fflush(stderr);
  pid = fork();
  if (pid < 0) return -(int64_t)errno;
  return (int64_t)pid;
#else
  return -1;
#endif
}

static inline int64_t lem_fs_wait4(int64_t pid, int32_t options) {
#if defined(__unix__) || defined(__APPLE__)
  int st = 0;
  pid_t r;
  for (;;) {
    r = waitpid((pid_t)pid, &st, options);
    if (r < 0 && errno == EINTR && options == 0) continue;
    break;
  }
  if (r < 0) return -(int64_t)errno;
  return (int64_t)st;
#else
  (void)pid; (void)options;
  return -1;
#endif
}

static inline int32_t lem_fs_kill(int64_t pid, int32_t sig) {
#if defined(__unix__) || defined(__APPLE__)
  return kill((pid_t)pid, sig) == 0 ? 0 : -(int32_t)errno;
#else
  (void)pid; (void)sig;
  return -1;
#endif
}

static inline int32_t lem_fs_unlink(const void *path, size_t n) {
#if defined(__unix__) || defined(__APPLE__)
  char *zpath;
  int r;
  if (!path || n == 0 || n == SIZE_MAX || memchr(path, '\0', n) != NULL) return -1;
  zpath = (char *)malloc(n + 1u);
  if (!zpath) return -1;
  memcpy(zpath, path, n);
  zpath[n] = '\0';
  r = unlink(zpath);
  free(zpath);
  return r == 0 ? 0 : -(int32_t)errno;
#else
  (void)path; (void)n;
  return -1;
#endif
}

static inline int32_t lem_fs_mkdir(const void *path, size_t n, int32_t mode) {
#if defined(__unix__) || defined(__APPLE__)
  char *zpath;
  int r;
  if (!path || n == 0 || n == SIZE_MAX || memchr(path, '\0', n) != NULL) return -1;
  zpath = (char *)malloc(n + 1u);
  if (!zpath) return -1;
  memcpy(zpath, path, n);
  zpath[n] = '\0';
  r = mkdir(zpath, (mode_t)(mode ? mode : 0755));
  free(zpath);
  return r == 0 ? 0 : -(int32_t)errno;
#else
  (void)path; (void)n; (void)mode;
  return -1;
#endif
}

#endif
