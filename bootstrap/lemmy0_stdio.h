/* Optional ISO C99 stream environment for compiled bootstrap programs.
   The default environment remains the deterministic demand-check oracle. */
#ifndef LEMMY0_STDIO_H
#define LEMMY0_STDIO_H

#include <stdint.h>
#include <stdio.h>

static inline int lem_stdio_init(void) {
  /* An unbuffered byte write reports the actual successful prefix even when
     the host errors midway through a request. A later fflush cannot recover
     that count from a buffered write. Call before any stream operations. */
  return setvbuf(stdout, NULL, _IONBF, 0) == 0 &&
         setvbuf(stderr, NULL, _IONBF, 0) == 0;
}

static inline int64_t lem_stdio_read(int64_t fd, void *p, size_t n) {
  size_t got;
  if (fd != 0) return -1;
  if (n == 0) return 0;
  got = fread(p, 1u, n, stdin);
  return got == 0 && ferror(stdin) ? -1 : (int64_t)got;
}

static inline int64_t lem_stdio_write(int64_t fd, const void *p, size_t n) {
  FILE *out;
  size_t put;
  if (fd != 1 && fd != 2) return -1;
  out = fd == 2 ? stderr : stdout;
  if (n == 0) return 0;
  put = fwrite(p, 1u, n, out);
  if (put == 0 && ferror(out)) return -1;
  return (int64_t)put;
}

#endif
