/* Optional ISO C99 filesystem environment for compiled bootstrap programs.
   Default oracle mode and LEM_STDIO stream mode remain unchanged. */
#ifndef LEMMY0_FS_H
#define LEMMY0_FS_H

#if defined(__unix__) || defined(__APPLE__)
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stddef.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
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

static inline int32_t lem_fs_rename(const void *oldp, size_t on, const void *newp, size_t nn) {
#if defined(__unix__) || defined(__APPLE__)
  char *zo, *zn;
  int r;
  if (!oldp || on == 0 || on > 4095u || memchr(oldp, '\0', on) != NULL) return -EINVAL;
  if (!newp || nn == 0 || nn > 4095u || memchr(newp, '\0', nn) != NULL) return -EINVAL;
  zo = (char *)malloc(on + 1u);
  zn = (char *)malloc(nn + 1u);
  if (!zo || !zn) { free(zo); free(zn); return -ENOMEM; }
  memcpy(zo, oldp, on); zo[on] = '\0';
  memcpy(zn, newp, nn); zn[nn] = '\0';
  r = rename(zo, zn);
  free(zo);
  free(zn);
  return r == 0 ? 0 : -(int32_t)errno;
#else
  (void)oldp; (void)on; (void)newp; (void)nn;
  return -1;
#endif
}

static inline int32_t lem_fs_rmdir(const void *path, size_t n) {
#if defined(__unix__) || defined(__APPLE__)
  char *zpath;
  int r;
  if (!path || n == 0 || n > 4095u || memchr(path, '\0', n) != NULL) return -EINVAL;
  zpath = (char *)malloc(n + 1u);
  if (!zpath) return -ENOMEM;
  memcpy(zpath, path, n);
  zpath[n] = '\0';
  r = rmdir(zpath);
  free(zpath);
  return r == 0 ? 0 : -(int32_t)errno;
#else
  (void)path; (void)n;
  return -1;
#endif
}

static inline int32_t lem_fs_chmod(const void *path, size_t n, int32_t mode) {
#if defined(__unix__) || defined(__APPLE__)
  char *zpath;
  int r;
  if (!path || n == 0 || n > 4095u || memchr(path, '\0', n) != NULL) return -EINVAL;
  zpath = (char *)malloc(n + 1u);
  if (!zpath) return -ENOMEM;
  memcpy(zpath, path, n);
  zpath[n] = '\0';
  r = chmod(zpath, (mode_t)mode);
  free(zpath);
  return r == 0 ? 0 : -(int32_t)errno;
#else
  (void)path; (void)n; (void)mode;
  return -1;
#endif
}

static inline int64_t lem_fs_stat_mode(const void *path, size_t n, int32_t follow) {
#if defined(__unix__) || defined(__APPLE__)
  char *zpath;
  struct stat st;
  int r;
  if (!path || n == 0 || n > 4095u || memchr(path, '\0', n) != NULL) return -(int64_t)EINVAL;
  zpath = (char *)malloc(n + 1u);
  if (!zpath) return -(int64_t)ENOMEM;
  memcpy(zpath, path, n);
  zpath[n] = '\0';
  r = follow ? stat(zpath, &st) : lstat(zpath, &st);
  free(zpath);
  return r == 0 ? (int64_t)(uint32_t)st.st_mode : -(int64_t)errno;
#else
  (void)path; (void)n; (void)follow;
  return -1;
#endif
}

static inline int64_t lem_fs_getcwd(void *buf, size_t sz) {
#if defined(__unix__) || defined(__APPLE__)
  if (!buf || sz == 0) return -(int64_t)EINVAL;
  if (!getcwd((char *)buf, sz)) return -(int64_t)errno;
  return (int64_t)(strlen((const char *)buf) + 1u);
#else
  (void)buf; (void)sz;
  return -1;
#endif
}

static inline int32_t lem_fs_chdir(const void *path, size_t n) {
#if defined(__unix__) || defined(__APPLE__)
  char *zpath;
  int r;
  if (!path || n == 0 || n > 4095u || memchr(path, '\0', n) != NULL) return -EINVAL;
  zpath = (char *)malloc(n + 1u);
  if (!zpath) return -ENOMEM;
  memcpy(zpath, path, n);
  zpath[n] = '\0';
  r = chdir(zpath);
  free(zpath);
  return r == 0 ? 0 : -(int32_t)errno;
#else
  (void)path; (void)n;
  return -1;
#endif
}

static inline int32_t lem_fs_pipe(void *fds_out) {
#if defined(__unix__) || defined(__APPLE__)
  int fds[2];
  if (!fds_out) return -EINVAL;
  if (pipe(fds) != 0) return -(int32_t)errno;
  memcpy(fds_out, fds, sizeof(fds));
  return 0;
#else
  (void)fds_out;
  return -1;
#endif
}

static inline int32_t lem_fs_dup2(int32_t oldfd, int32_t newfd) {
#if defined(__unix__) || defined(__APPLE__)
  int r;
  for (;;) {
    r = dup2(oldfd, newfd);
    if (r < 0 && errno == EINTR) continue;
    break;
  }
  return r >= 0 ? (int32_t)r : -(int32_t)errno;
#else
  (void)oldfd; (void)newfd;
  return -1;
#endif
}

static inline int32_t lem_fs_dup_above2(int32_t fd) {
#if defined(__unix__) || defined(__APPLE__)
  int r;
  for (;;) {
    r = fcntl(fd, F_DUPFD, 3);
    if (r < 0 && errno == EINTR) continue;
    break;
  }
  return r >= 0 ? (int32_t)r : -(int32_t)errno;
#else
  (void)fd;
  return -1;
#endif
}

static inline int64_t lem_fs_getpid(void) {
#if defined(__unix__) || defined(__APPLE__)
  return (int64_t)getpid();
#else
  return -1;
#endif
}

static inline int64_t lem_fs_setsid(void) {
#if defined(__unix__) || defined(__APPLE__)
  pid_t r = setsid();
  return r >= 0 ? (int64_t)r : -(int64_t)errno;
#else
  return -1;
#endif
}

static inline int32_t lem_fs_nanosleep_ms(int64_t ms) {
#if defined(__unix__) || defined(__APPLE__)
  struct timespec req, rem;
  if (ms <= 0) return 0;
  req.tv_sec = (time_t)(ms / 1000);
  req.tv_nsec = (long)((ms % 1000) * 1000000);
  for (;;) {
    if (nanosleep(&req, &rem) == 0) return 0;
    if (errno == EINTR) { req = rem; continue; }
    return -(int32_t)errno;
  }
#else
  (void)ms;
  return -1;
#endif
}

static inline int32_t lem_fs_open_raw(const void *path, size_t n, int32_t flags, int32_t mode) {
#if defined(__unix__) || defined(__APPLE__)
  char *zpath;
  int oflags, fd;
  mode_t omode = (mode_t)(mode ? mode : 0644);
  if (!path || n == 0 || n > 4095u || memchr(path, '\0', n) != NULL) return -EINVAL;
  switch (flags) {
  case 0: oflags = O_RDONLY; break;
  case 1: oflags = O_WRONLY | O_CREAT | O_TRUNC; break;
  case 2: oflags = O_WRONLY | O_CREAT | O_APPEND; break;
  case 3: oflags = O_WRONLY | O_CREAT | O_EXCL; break;
  default: return -EINVAL;
  }
#ifdef O_CLOEXEC
  oflags |= O_CLOEXEC;
#endif
  zpath = (char *)malloc(n + 1u);
  if (!zpath) return -ENOMEM;
  memcpy(zpath, path, n);
  zpath[n] = '\0';
  for (;;) {
    fd = open(zpath, oflags, omode);
    if (fd < 0 && errno == EINTR) continue;
    break;
  }
  free(zpath);
  if (fd < 0) return -(int32_t)errno;
  (void)fcntl(fd, F_SETFD, FD_CLOEXEC);
  return (int32_t)fd;
#else
  (void)path; (void)n; (void)flags; (void)mode;
  return -1;
#endif
}

static inline int64_t lem_fs_fd_read(int32_t fd, void *buf, size_t n) {
#if defined(__unix__) || defined(__APPLE__)
  ssize_t r;
  for (;;) {
    r = read(fd, buf, n);
    if (r < 0 && errno == EINTR) continue;
    break;
  }
  return r >= 0 ? (int64_t)r : -(int64_t)errno;
#else
  (void)fd; (void)buf; (void)n;
  return -1;
#endif
}

static inline int64_t lem_fs_fd_write(int32_t fd, const void *buf, size_t n) {
#if defined(__unix__) || defined(__APPLE__)
  ssize_t r;
#ifdef MSG_NOSIGNAL
  for (;;) {
    r = send(fd, buf, n, MSG_NOSIGNAL);
    if (r < 0 && errno == EINTR) continue;
    break;
  }
  if (r >= 0) return (int64_t)r;
  if (errno != ENOTSOCK) return -(int64_t)errno;
#endif
  for (;;) {
    r = write(fd, buf, n);
    if (r < 0 && errno == EINTR) continue;
    break;
  }
  return r >= 0 ? (int64_t)r : -(int64_t)errno;
#else
  (void)fd; (void)buf; (void)n;
  return -1;
#endif
}

static inline int32_t lem_fs_fd_close(int32_t fd) {
#if defined(__unix__) || defined(__APPLE__)
  return close(fd) == 0 ? 0 : -(int32_t)errno;
#else
  (void)fd;
  return -1;
#endif
}

static inline int32_t lem_fs_sock_unix_bind_listen(const void *path, size_t n, int32_t backlog) {
#if defined(__unix__) || defined(__APPLE__)
  struct sockaddr_un sun;
  socklen_t alen;
  int fd, err;
  if (!path || n == 0 || n >= sizeof(sun.sun_path) || memchr(path, '\0', n) != NULL) return -EINVAL;
  memset(&sun, 0, sizeof(sun));
  sun.sun_family = AF_UNIX;
  memcpy(sun.sun_path, path, n);
  sun.sun_path[n] = '\0';
  alen = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + n + 1u);
  fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return -(int32_t)errno;
  (void)fcntl(fd, F_SETFD, FD_CLOEXEC);
  if (bind(fd, (const struct sockaddr *)&sun, alen) != 0) {
    err = errno;
    close(fd);
    return -(int32_t)err;
  }
  if (listen(fd, backlog > 0 ? backlog : 64) != 0) {
    err = errno;
    unlink(sun.sun_path);
    close(fd);
    return -(int32_t)err;
  }
  return (int32_t)fd;
#else
  (void)path; (void)n; (void)backlog;
  return -1;
#endif
}

static inline int32_t lem_fs_sock_unix_connect(const void *path, size_t n) {
#if defined(__unix__) || defined(__APPLE__)
  struct sockaddr_un sun;
  socklen_t alen;
  int fd, r, err;
  if (!path || n == 0 || n >= sizeof(sun.sun_path) || memchr(path, '\0', n) != NULL) return -EINVAL;
  memset(&sun, 0, sizeof(sun));
  sun.sun_family = AF_UNIX;
  memcpy(sun.sun_path, path, n);
  sun.sun_path[n] = '\0';
  alen = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + n + 1u);
  fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return -(int32_t)errno;
  (void)fcntl(fd, F_SETFD, FD_CLOEXEC);
  for (;;) {
    r = connect(fd, (const struct sockaddr *)&sun, alen);
    if (r < 0 && errno == EINTR) continue;
    break;
  }
  if (r != 0) {
    err = errno;
    close(fd);
    return -(int32_t)err;
  }
  return (int32_t)fd;
#else
  (void)path; (void)n;
  return -1;
#endif
}

static inline int32_t lem_fs_sock_unix_accept(int32_t lfd) {
#if defined(__unix__) || defined(__APPLE__)
  int cfd;
  for (;;) {
    cfd = accept(lfd, NULL, NULL);
    if (cfd < 0 && errno == EINTR) continue;
    break;
  }
  if (cfd < 0) return -(int32_t)errno;
  (void)fcntl(cfd, F_SETFD, FD_CLOEXEC);
  return (int32_t)cfd;
#else
  (void)lfd;
  return -1;
#endif
}

#endif
