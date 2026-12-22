/* Optional ISO C99 filesystem environment for compiled bootstrap programs.
   Default oracle mode and LEM_STDIO stream mode remain unchanged. */
#ifndef LEMMY0_FS_H
#define LEMMY0_FS_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define LEM_FS_MAX_FDS 256

static FILE *lem_fs_files[LEM_FS_MAX_FDS];
static uint8_t lem_fs_modes[LEM_FS_MAX_FDS];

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

#endif
