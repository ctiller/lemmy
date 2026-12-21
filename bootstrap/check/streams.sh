#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
./build/lemmy0 bootstrap/check/streams.core -o "$tmp/streams.c"
${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O2 -DLEM_STDIO -I. \
  "$tmp/streams.c" build/lemmyi_gen.o -o "$tmp/streams"
# Includes NUL bytes and spans multiple 8192-byte reads.
dd if=/dev/zero of="$tmp/input" bs=8192 count=3 2>/dev/null
printf 'end of stream\n' >> "$tmp/input"
"$tmp/streams" < "$tmp/input" > "$tmp/output"
cmp "$tmp/input" "$tmp/output"
cat > "$tmp/short.c" <<'EOF'
#include <stdio.h>
static size_t short_fwrite(const void *p, size_t size, size_t count, FILE *out) {
  return fwrite(p, size, count > 17 ? 17 : count, out);
}
#define fwrite short_fwrite
#include "streams.c"
EOF
${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O2 -DLEM_STDIO -I. \
  "$tmp/short.c" build/lemmyi_gen.o -o "$tmp/short"
"$tmp/short" < "$tmp/input" > "$tmp/short-output"
cmp "$tmp/input" "$tmp/short-output"
"$tmp/streams" < /dev/null > "$tmp/empty"
test ! -s "$tmp/empty"
if test -e /dev/full; then
  if "$tmp/streams" < "$tmp/input" > /dev/full; then
    echo 'stream write failure was reported as success' >&2
    exit 1
  else
    test "$?" -eq 1
  fi
fi
# POSIX-only fault injection; the generated program itself remains ISO C99.
case $(uname -s) in
Linux|Darwin|FreeBSD)
  ./build/lemmy0 bootstrap/check/write-prefix.core -o "$tmp/prefix.c"
  cat > "$tmp/prefix-limit.c" <<'EOF'
#include <signal.h>
#include <sys/resource.h>
#define main core_main
#include "prefix.c"
#undef main
int main(int argc, char **argv) {
  struct rlimit limit;
  limit.rlim_cur = limit.rlim_max = 3;
  if (setrlimit(RLIMIT_FSIZE, &limit) != 0 || signal(SIGXFSZ, SIG_IGN) == SIG_ERR)
    return 2;
  return core_main(argc, argv);
}
EOF
  ${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O2 -DLEM_STDIO -I. \
    "$tmp/prefix-limit.c" build/lemmyi_gen.o -o "$tmp/prefix"
  "$tmp/prefix" > "$tmp/prefix-output"
  printf AAA > "$tmp/prefix-expected"
  cmp "$tmp/prefix-expected" "$tmp/prefix-output"
  ;;
esac
echo 'Compiled stream checks passed.'
