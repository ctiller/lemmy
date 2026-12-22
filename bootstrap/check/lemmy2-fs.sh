#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

# 1. Exercise portable LEM_FS open/read/write/close semantics directly.
cat > "$tmp/fs_probe.core" <<'EOF'
extern "open" fn @fs_open(%p : ptr, %n : i64, %f : i32, %m : i32) → (i32)
extern "read" fn @fs_read(%fd : i32, %p : ptr, %n : i64) → (i64)
extern "write" fn @fs_write(%fd : i32, %p : ptr, %n : i64) → (i64)
extern "close" fn @fs_close(%fd : i32) → (i32)

global @payload : [5 × i8] const = [65, 0, 66, 255, 10]
global @bad_path : [4 × i8] const = [97, 0, 98, 99]

fn @cstr_len(%s : ptr) → (i64) {
entry:
  jmp loop(0)
loop(%i : i64):
  %p = ptradd %s, %i
  %b = load i8, %p
  %z = icmp eq i8 %b, 0
  br %z, done, next
next:
  %i1 = add i64 %i, 1
  jmp loop(%i1)
done:
  ret(%i)
}

export "main" fn @main(%argc : iptr, %argv : ptr) → (i32) {
entry:
  %is_trap = icmp eq iptr %argc, 3
  br %is_trap, do_trap, chk_argc2
chk_argc2:
  %ok_argc = icmp eq iptr %argc, 2
  br %ok_argc, have_arg, fail1
do_trap:
  %arg1_tp = elemptr [1 × ptr], %argv, 1
  %tpath = load ptr, %arg1_tp
  %tplen = call @cstr_len(%tpath)
  %arg2_tp = elemptr [1 × ptr], %argv, 2
  %mode_p = load ptr, %arg2_tp
  %mch = load i8, %mode_p
  %is_l = icmp eq i8 %mch, 108
  br %is_l, trap_len, chk_f
trap_len:
  %tl = call @fs_open(null, -1, 3, 1)
  ret(%tl)
chk_f:
  %is_f = icmp eq i8 %mch, 102
  br %is_f, trap_flag, chk_n
trap_flag:
  %tf = call @fs_open(null, 1, 3, 1)
  ret(%tf)
chk_n:
  %is_n = icmp eq i8 %mch, 110
  br %is_n, trap_neg, chk_m
trap_neg:
  %tn = call @fs_open(%tpath, %tplen, -1, 0)
  ret(%tn)
chk_m:
  %is_m = icmp eq i8 %mch, 109
  br %is_m, trap_mode, fail1
trap_mode:
  %tm = call @fs_open(null, 1, 1, 420)
  ret(%tm)
have_arg:
  %arg1_p = elemptr [1 × ptr], %argv, 1
  %path = load ptr, %arg1_p
  %plen = call @cstr_len(%path)
  ; Reject empty path, embedded NUL, and bad fd close with -1.
  %empty_fd = call @fs_open(%path, 0, 0, 0)
  %em_ok = icmp eq i32 %empty_fd, -1
  br %em_ok, chk_nul, fail3
chk_nul:
  %bp = addr @bad_path
  %nul_fd = call @fs_open(%bp, 4, 0, 0)
  %nu_ok = icmp eq i32 %nul_fd, -1
  br %nu_ok, chk_close_bad, fail4
chk_close_bad:
  %cb = call @fs_close(3)
  %cb_ok = icmp eq i32 %cb, -1
  br %cb_ok, do_write, fail5
do_write:
  %wfd = call @fs_open(%path, %plen, 1, 0)
  %wfd_ok = icmp sge i32 %wfd, 3
  br %wfd_ok, chk_read_wo, fail6
chk_read_wo:
  %buf = alloca [16 × i8]
  %rwo = call @fs_read(%wfd, %buf, 5)
  %rwo_ok = icmp eq i64 %rwo, -1
  br %rwo_ok, write_bytes, fail7
write_bytes:
  %pl = addr @payload
  %wn = call @fs_write(%wfd, %pl, 5)
  %wn_ok = icmp eq i64 %wn, 5
  br %wn_ok, close_w, fail8
close_w:
  %cw = call @fs_close(%wfd)
  %cw_ok = icmp eq i32 %cw, 0
  br %cw_ok, do_append, fail9
do_append:
  %afd = call @fs_open(%path, %plen, 2, 0)
  %afd_ok = icmp sge i32 %afd, 3
  br %afd_ok, chk_read_ao, fail18
chk_read_ao:
  %rao = call @fs_read(%afd, %buf, 5)
  %rao_ok = icmp eq i64 %rao, -1
  br %rao_ok, append_bytes, fail19
append_bytes:
  %an = call @fs_write(%afd, %pl, 5)
  %an_ok = icmp eq i64 %an, 5
  br %an_ok, close_a, fail20
close_a:
  %ca = call @fs_close(%afd)
  %ca_ok = icmp eq i32 %ca, 0
  br %ca_ok, do_read, fail21
do_read:
  %rfd = call @fs_open(%path, %plen, 0, 0)
  %rfd_ok = icmp sge i32 %rfd, 3
  br %rfd_ok, chk_write_ro, fail10
chk_write_ro:
  %wro = call @fs_write(%rfd, %pl, 1)
  %wro_ok = icmp eq i64 %wro, -1
  br %wro_ok, read_bytes, fail11
read_bytes:
  %rn = call @fs_read(%rfd, %buf, 16)
  %rn_ok = icmp eq i64 %rn, 10
  br %rn_ok, verify_loop_init, fail12
verify_loop_init:
  jmp vloop(0)
vloop(%vi : i64):
  %vdone = icmp eq i64 %vi, 10
  br %vdone, close_r, vstep
vstep:
  %pi = urem i64 %vi, 5
  %p1 = ptradd %buf, %vi
  %p2 = ptradd %pl, %pi
  %b1 = load i8, %p1
  %b2 = load i8, %p2
  %eq = icmp eq i8 %b1, %b2
  br %eq, vnext, fail13
vnext:
  %vi1 = add i64 %vi, 1
  jmp vloop(%vi1)
close_r:
  %cr = call @fs_close(%rfd)
  %cr_ok = icmp eq i32 %cr, 0
  br %cr_ok, double_close, fail14
double_close:
  %dc = call @fs_close(%rfd)
  %dc_ok = icmp eq i32 %dc, -1
  br %dc_ok, ok, fail15
ok:
  ret(42)
fail1:
  ret(1)
fail3:
  ret(3)
fail4:
  ret(4)
fail5:
  ret(5)
fail6:
  ret(6)
fail7:
  ret(7)
fail8:
  ret(8)
fail9:
  ret(9)
fail10:
  ret(10)
fail11:
  ret(11)
fail12:
  ret(12)
fail13:
  ret(13)
fail14:
  ret(14)
fail15:
  ret(15)
fail18:
  ret(18)
fail19:
  ret(19)
fail20:
  ret(20)
fail21:
  ret(21)
}
EOF
./build/lemmy0-tables "$tmp/fs_probe.core" -o "$tmp/fs_probe.c"
${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O0 -DLEM_FS -I. \
  "$tmp/fs_probe.c" build/lemmyi_gen.o -o "$tmp/fs_probe"
set +e
"$tmp/fs_probe" "$tmp/data.bin"
rc=$?
set -e
test "$rc" -eq 42

# Verify LEM_FS traps with the normative §1.6 Stuck reasons on bad len/flags/mode.
for tc in "l:STATUS: Stuck(bad_open_len)" "f:STATUS: Stuck(bad_open_flags)" "n:STATUS: Stuck(bad_open_flags)" "m:STATUS: Stuck(bad_open_mode)"; do
  sel=${tc%%:*}
  want=${tc#*:}
  set +e
  got_err=$("$tmp/fs_probe" "$tmp/data.bin" "$sel" 2>&1 >/dev/null)
  rc=$?
  set -e
  test "$rc" -eq 126
  test "$got_err" = "$want"
done

# Helper to compile lowered Core (with auto-emitted export "main") and check exit status.
run_core() {
  core_file=$1
  expected=$2
  ./build/lemmy0-tables "$core_file" -o "$tmp/run.c"
  ${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O0 -DLEM_FS -I. \
    "$tmp/run.c" build/lemmyi_gen.o -o "$tmp/run"
  set +e
  "$tmp/run"
  got=$?
  set -e
  test "$got" -eq "$expected"
}

# 2. Single file -o output vs stdout identity.
cat > "$tmp/single.lemmy" <<'EOF'
enum Choice { Left, Right() }
type Pair { a : i32, c : Choice }
shell @main() → Int {
  var p = Pair { a := 19, c := Choice.Left }
  p.a += 23
  return match p.c { Choice.Left ⇒ p.a, Choice.Right() ⇒ 0 }
}
EOF
./build/lemmy2 "$tmp/single.lemmy" -o "$tmp/single.core"
./build/lemmy2 "$tmp/single.lemmy" > "$tmp/single_stdout.core"
cmp "$tmp/single.core" "$tmp/single_stdout.core"
run_core "$tmp/single.core" 42

# 3. Multi-file CLI compilation with cross-file references.
cat > "$tmp/m1.lemmy" <<'EOF'
type Box { v : i32 }
shell @main() → Int {
  let b = @make_box(19)
  return b.v + 23
}
EOF
cat > "$tmp/m2.lemmy" <<'EOF'
shell @make_box(x : i32) → Box {
  return Box { v := x }
}
EOF
./build/lemmy2 "$tmp/m1.lemmy" "$tmp/m2.lemmy" -o "$tmp/multi.core"
run_core "$tmp/multi.core" 42

# 4. Diamond DAG include with relative subdirectory and .. normalization.
mkdir -p "$tmp/dag/shared" "$tmp/dag/sub"
cat > "$tmp/dag/shared/base.lemmy" <<'EOF'
type Counter { n : i32 }
shell @bump(c : Counter, d : i32) → Counter {
  return { c with n := c.n + d }
}
EOF
cat > "$tmp/dag/sub/a.lemmy" <<'EOF'
include "../shared/./base.lemmy"
shell @step_a(c : Counter) → Counter {
  return @bump(c, 19)
}
EOF
cat > "$tmp/dag/sub/b.lemmy" <<'EOF'
include "../shared/base.lemmy"
shell @step_b(c : Counter) → Counter {
  return @bump(c, 23)
}
EOF
cat > "$tmp/dag/root.lemmy" <<'EOF'
include "sub/a.lemmy"
include "sub/b.lemmy"
shell @main() → Int {
  let c0 = Counter { n := 0 }
  let c1 = @step_a(c0)
  let c2 = @step_b(c1)
  return c2.n
}
EOF
./build/lemmy2 "$tmp/dag/root.lemmy" -o "$tmp/dag.core"
run_core "$tmp/dag.core" 42

# 5. Include cycle rejection leaves no output file.
cat > "$tmp/cyc_a.lemmy" <<'EOF'
include "cyc_b.lemmy"
shell @fa() → Int { return 1 }
EOF
cat > "$tmp/cyc_b.lemmy" <<'EOF'
include "cyc_a.lemmy"
shell @fb() → Int { return 2 }
EOF
if ./build/lemmy2 "$tmp/cyc_a.lemmy" -o "$tmp/cyc.core" 2>/dev/null; then
  echo 'include cycle unexpectedly succeeded' >&2
  exit 1
fi
test ! -e "$tmp/cyc.core"

# 6. Missing file and Bootstrap-Lemmy semantic error (user form) leave no output file.
if ./build/lemmy2 "$tmp/does_not_exist.lemmy" -o "$tmp/missing.core" 2>/dev/null; then
  echo 'missing file unexpectedly succeeded' >&2
  exit 1
fi
test ! -e "$tmp/missing.core"

cat > "$tmp/user_form.lemmy" <<'EOF'
form bad_form (x : Expr) : Elab Expr := x
def main() → Int { 0 }
EOF
set +e
./build/lemmy2 "$tmp/user_form.lemmy" -o "$tmp/user_form.core" 2>/dev/null
rc=$?
set -e
test "$rc" -eq 7
test ! -e "$tmp/user_form.core"

# 7. Target pointer width flag selects 64-bit vs 32-bit Core lowering.
cat > "$tmp/ptrw.lemmy" <<'EOF'
def main() → Int { 42 }
EOF
./build/lemmy2 --ptr-width=64 "$tmp/ptrw.lemmy" -o "$tmp/ptrw64.core"
run_core "$tmp/ptrw64.core" 42
./build/lemmy2 --ptr-width=32 "$tmp/ptrw.lemmy" -o "$tmp/ptrw32.core"
grep -q 'zext iptr' "$tmp/ptrw32.core"

# 8. CLI flag validation and -- literal file path.
for bad in "" "--unknown" "-o" "-o a -o b $tmp/single.lemmy" "--verify-evidence"; do
  set +e
  # shellcheck disable=SC2086
  ./build/lemmy2 $bad 2>/dev/null
  rc=$?
  set -e
  test "$rc" -eq 2
done
cp "$tmp/single.lemmy" "$tmp/-dash.lemmy"
(cd "$tmp" && "$root/build/lemmy2" -o "$tmp/dash.core" -- -dash.lemmy)
cmp "$tmp/single.core" "$tmp/dash.core"

# 9. Empty input file with --no-auto-main produces empty output cleanly.
: > "$tmp/empty.lemmy"
./build/lemmy2 --no-auto-main "$tmp/empty.lemmy" -o "$tmp/empty.core"
test ! -s "$tmp/empty.core"

# 10. Input larger than 1 MiB (no fixed test-adapter 1 MiB cap).
printf '; padding line to exceed one megabyte of source text 0123456789abcdef\n' > "$tmp/pad.txt"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do
  cat "$tmp/pad.txt" "$tmp/pad.txt" > "$tmp/pad2.txt"
  mv "$tmp/pad2.txt" "$tmp/pad.txt"
done
{
  printf 'shell @main() → Int {\n'
  cat "$tmp/pad.txt"
  printf '  return 42\n}\n'
} > "$tmp/large.lemmy"
test "$(wc -c < "$tmp/large.lemmy")" -gt 1048576
./build/lemmy2 "$tmp/large.lemmy" -o "$tmp/large.core"
run_core "$tmp/large.core" 42

# 11. Dynamic c99_fns growth (>512 functions) exercised via indirect call.
{
  i=0
  while [ "$i" -lt 550 ]; do
    printf 'fn @f%d() → (i32) {\ne:\n  ret(%d)\n}\n' "$i" $((i % 100))
    i=$((i + 1))
  done
  cat <<'EOF'
export "main" fn @main() → (i32) {
e:
  %fp = addr @f549
  %r = call.ind () → (i32) %fp()
  ret(%r)
}
EOF
} > "$tmp/many_fns.core"
./build/lemmy0-tables "$tmp/many_fns.core" -o "$tmp/many_fns.c"
${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O0 -I. \
  "$tmp/many_fns.c" build/lemmyi_gen.o -o "$tmp/many_fns"
set +e
"$tmp/many_fns"
rc=$?
set -e
test "$rc" -eq 49

# 12. Directory path rejection and non-top-level include text are handled safely.
if ./build/lemmy2 "$tmp" -o "$tmp/dir.core" 2>/dev/null; then
  echo 'directory input unexpectedly succeeded' >&2
  exit 1
fi
test ! -e "$tmp/dir.core"

cat > "$tmp/comment_inc.lemmy" <<'EOF'
; include "does_not_exist.lemmy"
shell @main() → Int {
  return 42
}
EOF
./build/lemmy2 "$tmp/comment_inc.lemmy" -o "$tmp/comment_inc.core"
run_core "$tmp/comment_inc.core" 42

# 13. Multi-declaration real-code scaling (200 shells + record, ~4k+ tokens).
{
  printf 'type Step { v : Int }\n'
  printf 'shell @step0(x : Int) → Int {\n  return x + 1\n}\n'
  i=1
  while [ "$i" -lt 200 ]; do
    prev=$((i - 1))
    printf 'shell @step%d(x : Int) → Int {\n  let t = @step%d(x)\n  return t + 1\n}\n' "$i" "$prev"
    i=$((i + 1))
  done
  printf 'shell @main() → Int {\n  var s = Step { v := 0 }\n  s.v = @step199(s.v)\n  return s.v\n}\n'
} > "$tmp/many_decls.lemmy"
./build/lemmy2 "$tmp/many_decls.lemmy" -o "$tmp/many_decls.core"
run_core "$tmp/many_decls.core" 200

# 14. Anchored/commented include, EOF include without trailing LF, identifier prefix, bad escape.
cat > "$tmp/inc_edge_leaf.lemmy" <<'EOF'
type include_box { v : Int }
EOF
printf '⚓docs/SPEC.md#top include "inc_edge_leaf.lemmy" ⚓end ; note\nshell @main() → Int {\n  let b = include_box { v := 42 }\n  return b.v\n}\n' > "$tmp/inc_edge_root.lemmy"
./build/lemmy2 "$tmp/inc_edge_root.lemmy" -o "$tmp/inc_edge.core"
run_core "$tmp/inc_edge.core" 42

printf 'shell @main() → Int { return 42 }\ninclude "inc_edge_leaf.lemmy"' > "$tmp/inc_eof.lemmy"
./build/lemmy2 "$tmp/inc_eof.lemmy" -o "$tmp/inc_eof.core"
run_core "$tmp/inc_eof.core" 42

printf 'include "bad\\q.lemmy"\n' > "$tmp/inc_bad_esc.lemmy"
set +e
./build/lemmy2 "$tmp/inc_bad_esc.lemmy" -o "$tmp/inc_bad_esc.core" 2>/dev/null
rc=$?
set -e
test "$rc" -eq 1
test ! -e "$tmp/inc_bad_esc.core"

# 15. --check-demands flag lowers executable demands (passing exit 0, failing exit 1).
cat > "$tmp/dmd_ok.lemmy" <<'EOF'
def sq(x : Int) → Int { x * x }
demand sq(6) == 36 needs proved
EOF
./build/lemmy2 --check-demands "$tmp/dmd_ok.lemmy" -o "$tmp/dmd_ok.core"
run_core "$tmp/dmd_ok.core" 0

cat > "$tmp/dmd_fail.lemmy" <<'EOF'
demand 1 + 1 == 3 needs proved
EOF
./build/lemmy2 --check-demands "$tmp/dmd_fail.lemmy" -o "$tmp/dmd_fail.core"
run_core "$tmp/dmd_fail.core" 1

# 16. --verify-evidence and --proved-only via embedded Stage-2 CIC kernel.
# Build a valid 96-byte LMEV v1 Fuzz record (kind=2, flags=0, samples=100, draws=100).
python3 - "$tmp/fuzz.lmev" "$tmp/bad.lmev" <<'PY'
import struct, sys
fuzz = b"LMEV" + struct.pack("<BBH", 1, 2, 0) + (b"\x11" * 32) + (b"\x22" * 32) + struct.pack("<QQQ", 12345, 100, 100)
open(sys.argv[1], "wb").write(fuzz)
open(sys.argv[2], "wb").write(b"LMEV\x01\x01\x00\x00BAD")
PY
./build/lemmy2 --verify-evidence "$tmp/fuzz.lmev"
set +e
./build/lemmy2 --verify-evidence "$tmp/fuzz.lmev" --proved-only 2>/dev/null
rc=$?
set -e
test "$rc" -eq 8
set +e
./build/lemmy2 --verify-evidence "$tmp/bad.lmev" "$tmp/single.lemmy" -o "$tmp/ev_fail.core" 2>/dev/null
rc=$?
set -e
test "$rc" -eq 8
test ! -e "$tmp/ev_fail.core"

# 17. Multi-return Core calls (>16 results + repeated multi-return calls) exercise dynamic FcSymTable growth.
python3 - "$tmp/multi_ret.core" <<'PY'
import sys
n = 20
rets_t = ", ".join(["i32"] * n)
rets_v = ", ".join(str(i + 1) for i in range(n))
dsts = ", ".join(f"%r{i}" for i in range(n))
lines = [
    f"fn @ret20() → ({rets_t}) {{",
    "entry:",
    f"  ret({rets_v})",
    "}",
    'export "main" fn @main() → (i32) {',
    "entry:",
    f"  {dsts} = call @ret20()",
    "  %s0 = add i32 %r0, %r19",
    "  ret(%s0)",
    "}",
]
open(sys.argv[1], "w").write("\n".join(lines) + "\n")
PY
run_core "$tmp/multi_ret.core" 21

echo 'Stage-2 filesystem checks passed.'
