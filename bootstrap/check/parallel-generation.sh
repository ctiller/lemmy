#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir "$tmp/build" "$tmp/bootstrap"
: > "$tmp/bootstrap/lemmy0d.c"
cat > "$tmp/build/lemmy0d" <<'EOF'
#!/bin/sh
echo generation >> generations
sleep 0.02
echo source > build/lemmyi_gen.c
echo header > build/lemmyi_gen.h
EOF
chmod +x "$tmp/build/lemmy0d"
generate() {
  MAKEFLAGS= make --no-print-directory -j8 -C "$tmp" -f "$root/Makefile" \
    DEMAND_SRCS= build/lemmyi_gen.c build/lemmyi_gen.h > "$tmp/log" 2>&1 || {
      cat "$tmp/log" >&2
      exit 1
    }
  test -s "$tmp/build/lemmyi_gen.c"
  test -s "$tmp/build/lemmyi_gen.h"
  test "$(wc -l < "$tmp/generations")" -eq "$1"
}
generate 1
rm "$tmp/build/lemmyi_gen.h"
generate 2
rm "$tmp/build/lemmyi_gen.c"
generate 3
