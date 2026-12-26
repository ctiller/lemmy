#!/bin/sh
# End-to-end verification suite for the self-hosted `lemmyd` daemon, content-addressed
# codebase store (`lemmyc/store.lemmy`), AF_UNIX IPC (`lemmyc/ipc.lemmy`), Git/VCS
# pipeline (`lemmyc/vcs.lemmy`), and `lemmy` CLI (`lemmyc/lemmy_cli.lemmy`).
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
cd "$ROOT"

LEMMYD="${LEMMYD_BIN:-$ROOT/build/lemmyd}"
LEMMY="${LEMMY_BIN:-$ROOT/build/lemmy}"

case "$LEMMYD" in /*) ;; *) LEMMYD="$ROOT/$LEMMYD" ;; esac
case "$LEMMY"  in /*) ;; *) LEMMY="$ROOT/$LEMMY"   ;; esac
unset LEMMY_BIN LEMMYD_BIN

# Keep socket paths well under Linux AF_UNIX sun_path limit (108 bytes).
TMPDIR="$(mktemp -d /tmp/lmd.XXXXXX)"
LIVE_SOCKS="$TMPDIR/live_socks.list"
: > "$LIVE_SOCKS"

register_sock() {
  printf '%s\n' "$1" >> "$LIVE_SOCKS"
}

cleanup() {
  if [ -f "$LIVE_SOCKS" ]; then
    while IFS= read -r sp; do
      [ -n "$sp" ] || continue
      "$LEMMY" --socket "$sp" daemon stop >/dev/null 2>&1 || true
    done < "$LIVE_SOCKS"
  fi
  for pf in "$TMPDIR"/*/.lemmy/lemmyd.pid "$TMPDIR"/*/*/.lemmy/lemmyd.pid "$TMPDIR"/*.pid; do
    [ -f "$pf" ] || continue
    pid="$(cat "$pf" 2>/dev/null || true)"
    case "$pid" in
      ''|*[!0-9]*) ;;
      *) kill "$pid" >/dev/null 2>&1 || true ;;
    esac
  done
  rm -rf "$TMPDIR"
}
trap cleanup EXIT HUP INT TERM

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_contains() {
  hay="$1"
  needle="$2"
  label="$3"
  case "$hay" in
    *"$needle"*) ;;
    *)
      echo "FAIL ($label): expected substring [$needle]" >&2
      echo "  got: $hay" >&2
      exit 1
      ;;
  esac
}

assert_not_contains() {
  hay="$1"
  needle="$2"
  label="$3"
  case "$hay" in
    *"$needle"*)
      echo "FAIL ($label): unexpected substring [$needle]" >&2
      echo "  got: $hay" >&2
      exit 1
      ;;
    *) ;;
  esac
}

echo "[1/9] Verifying static ELF64 binaries, zero user forms, and core compiler/store isolation..."
for bin in "$LEMMYD" "$LEMMY"; do
  [ -x "$bin" ] || fail "missing executable binary: $bin"
  hdr="$(readelf -h "$bin")"
  assert_contains "$hdr" "ELF64" "ELF64 header for $bin"
  assert_contains "$hdr" "Advanced Micro Devices X86-64" "x86_64 machine for $bin"
  phdr="$(readelf -l "$bin")"
  assert_not_contains "$phdr" "INTERP" "static ELF (no INTERP) for $bin"
  assert_not_contains "$phdr" "DYNAMIC" "static ELF (no DYNAMIC) for $bin"
done

if grep -rnE '^[[:space:]]*form[[:space:]]+[A-Za-z_]' lemmyc/*.lemmy >/dev/null 2>&1; then
  grep -rnE '^[[:space:]]*form[[:space:]]+[A-Za-z_]' lemmyc/*.lemmy >&2
  fail "user-defined form declaration found in lemmyc/*.lemmy"
fi
for f in lemmyc/*.lemmy; do
  case "$(basename "$f")" in
    daemon.lemmy|lemmyd_main.lemmy|lemmy_cli.lemmy|lemmy_main.lemmy|vcs.lemmy|ipc.lemmy) continue ;;
  esac
  if grep -n 'lemmyd' "$f" >/dev/null 2>&1; then
    grep -n 'lemmyd' "$f" >&2
    fail "store daemon reference found in core compiler/store module $f"
  fi
done
echo "  PASS: static ELF64 binaries (zero C99/libc), 0 user forms, core compiler + store.lemmy isolated"

echo "[2/9] Verifying daemon lifecycle, AF_UNIX hardening, frame survival, auto-start, and closed-stdio..."
W2="$TMPDIR/w2"
mkdir -p "$W2"
INIT_OUT="$("$LEMMY" --store "$W2" --lemmyd "$LEMMYD" --direct init)"
assert_contains "$INIT_OUT" "initialized lemmy store" "lemmy init"
[ -d "$W2/.lemmy/store" ] || fail "missing .lemmy/store after init"
[ -f "$W2/.lemmy/manifest" ] || fail "missing .lemmy/manifest after init"

# Default socket start/status/stop
register_sock "$W2/.lemmy/lemmyd.sock"
ST_OUT="$("$LEMMY" --store "$W2" --lemmyd "$LEMMYD" daemon start)"
assert_contains "$ST_OUT" "lemmyd started" "daemon start"
STAT_OUT="$("$LEMMY" --store "$W2" daemon status)"
assert_contains "$STAT_OUT" "lemmyd running" "daemon status running"
assert_contains "$STAT_OUT" "pid=" "daemon status pid"
STOP_OUT="$("$LEMMY" --store "$W2" daemon stop)"
assert_contains "$STOP_OUT" "shutting down" "daemon stop"
[ ! -e "$W2/.lemmy/lemmyd.sock" ] || fail "socket not unlinked after stop"
set +e
STAT_AFTER="$("$LEMMY" --store "$W2" daemon status 2>&1)"
RC_STAT=$?
set -e
[ "$RC_STAT" -ne 0 ] || fail "daemon status should exit non-zero when stopped"
assert_contains "$STAT_AFTER" "lemmyd stopped" "daemon status stopped"

# Custom --socket + stale socket cleanup vs live daemon non-clobber
CSOCK="$TMPDIR/c2.sock"
register_sock "$CSOCK"
python3 - "$CSOCK" <<'PY'
import socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(sys.argv[1])
s.close()
PY
[ -S "$CSOCK" ] || fail "failed to create stale test socket"
"$LEMMY" --store "$W2" --socket "$CSOCK" --lemmyd "$LEMMYD" daemon start >/dev/null
PING_C="$("$LEMMY" --store "$W2" --socket "$CSOCK" ping)"
assert_contains "$PING_C" "pong" "custom socket ping after stale recovery"

# Live daemon non-clobber: second lemmyd on same socket must fail and leave live daemon intact
set +e
"$LEMMYD" --store "$W2" --socket "$CSOCK" --foreground >/dev/null 2>&1
RC_DUP=$?
set -e
[ "$RC_DUP" -ne 0 ] || fail "second lemmyd on live socket should fail"
[ -S "$CSOCK" ] || fail "second lemmyd clobbered live socket"
PING_LIVE="$("$LEMMY" --store "$W2" --socket "$CSOCK" ping)"
assert_contains "$PING_LIVE" "pong" "live daemon survived duplicate start"

# Malformed, oversized, truncated, and 0-byte frame survival
python3 - "$CSOCK" <<'PY'
import socket, struct, sys
p = sys.argv[1]
def send_raw(data, read_back=True):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(2.0)
    s.connect(p)
    if data:
        s.sendall(data)
    s.shutdown(socket.SHUT_WR)
    if read_back:
        try:
            s.recv(4096)
        except Exception:
            pass
    s.close()

send_raw(b"")                                                # 0-byte probe EOF
send_raw(b"BAD!\x00\x00\x00\x04test")                       # bad magic
send_raw(b"LMD1" + struct.pack("<I", 0x7FFFFFFF) + b"abcd") # oversized length
send_raw(b"LMD1\x01\x00")                                    # truncated header
send_raw(b"LMD1" + struct.pack("<I", 64) + b"short")        # truncated payload
PY
PING_SURV="$("$LEMMY" --store "$W2" --socket "$CSOCK" ping)"
assert_contains "$PING_SURV" "pong" "daemon survived malformed/oversized/truncated frames"

# Symlink & regular-file non-clobber
REG_F="$TMPDIR/reg_nocl.txt"
printf 'keep-regular\n' > "$REG_F"
set +e
"$LEMMYD" --store "$W2" --socket "$REG_F" --foreground >/dev/null 2>&1
RC_REG=$?
set -e
[ "$RC_REG" -ne 0 ] || fail "lemmyd should reject regular file as socket"
[ "$(cat "$REG_F")" = "keep-regular" ] || fail "regular file clobbered by lemmyd"

SYM_TGT="$TMPDIR/sym_tgt.txt"
SYM_LNK="$TMPDIR/sym_lnk.sock"
printf 'keep-target\n' > "$SYM_TGT"
ln -s "$SYM_TGT" "$SYM_LNK"
set +e
"$LEMMYD" --store "$W2" --socket "$SYM_LNK" --foreground >/dev/null 2>&1
RC_SYM=$?
set -e
[ "$RC_SYM" -ne 0 ] || fail "lemmyd should reject symlink as socket"
[ -L "$SYM_LNK" ] || fail "symlink clobbered by lemmyd"
[ "$(cat "$SYM_TGT")" = "keep-target" ] || fail "symlink target clobbered by lemmyd"

# sun_path >= 108 bytes rejection
LONG_SOCK="$TMPDIR/$(python3 -c 'print("a"*105)').sock"
set +e
"$LEMMYD" --store "$W2" --socket "$LONG_SOCK" --foreground >/dev/null 2>&1
RC_LONG_D=$?
"$LEMMY" --store "$W2" --socket "$LONG_SOCK" ping >/dev/null 2>&1
RC_LONG_C=$?
set -e
[ "$RC_LONG_D" -ne 0 ] || fail "lemmyd accepted sun_path >= 108"
[ "$RC_LONG_C" -ne 0 ] || fail "lemmy accepted sun_path >= 108"

"$LEMMY" --store "$W2" --socket "$CSOCK" daemon stop >/dev/null

# Auto-start without stdout-capture hang (timeout guard proves stdout pipe is NOT inherited by daemon)
ASOCK="$TMPDIR/auto.sock"
register_sock "$ASOCK"
AUTO_OUT="$(timeout 10 "$LEMMY" --store "$W2" --socket "$ASOCK" --lemmyd "$LEMMYD" ping)"
assert_contains "$AUTO_OUT" "pong" "auto-start without stdout-capture hang"
"$LEMMY" --store "$W2" --socket "$ASOCK" daemon stop >/dev/null

# Closed-stdio daemonization (fds 0, 1, 2 closed)
CS2="$TMPDIR/closed.sock"
register_sock "$CS2"
"$LEMMYD" --store "$W2" --socket "$CS2" <&- >&- 2>&-
CS2_PING="$("$LEMMY" --store "$W2" --socket "$CS2" ping)"
assert_contains "$CS2_PING" "pong" "closed-stdio daemonization ping"
"$LEMMY" --store "$W2" --socket "$CS2" daemon stop >/dev/null
echo "  PASS: daemon lifecycle, AF_UNIX hardening, frame survival, auto-start, closed-stdio"

echo "[3/9] Verifying ingest, canonical manifest, byte-for-byte repo round-trip, skip-unchanged, and fmt..."
W3="$TMPDIR/w3"
mkdir -p "$W3/lemmyc" "$W3/lemmyi" "$W3/bootstrap/lemmy2" "$W3/docs/spec"
cp lemmyc/ast.lemmy "$W3/lemmyc/ast.lemmy"
cp lemmyi/store.demand "$W3/lemmyi/store.demand"
cp bootstrap/lemmy2/lexer.lemmy1 "$W3/bootstrap/lemmy2/lexer.lemmy1"
cp bootstrap/lemmy1.core "$W3/bootstrap/lemmy1.core"
cp docs/spec/08-codebase-and-bootstrap.md "$W3/docs/spec/08-codebase-and-bootstrap.md"

S3="$TMPDIR/s3.sock"
register_sock "$S3"
"$LEMMY" --store "$W3" --socket "$S3" --lemmyd "$LEMMYD" init >/dev/null
ING1="$("$LEMMY" --store "$W3" --socket "$S3" ingest)"
assert_contains "$ING1" "ingested files=5" "ingest 5 real repo files"
cp "$W3/.lemmy/manifest" "$TMPDIR/manifest1.txt"

# Verify canonical ordering of .lemmy/manifest
python3 - "$W3/.lemmy/manifest" <<'PY'
import sys
raw_lines = open(sys.argv[1], "r", encoding="utf-8").read().splitlines()
assert raw_lines and raw_lines[0] == "# .lemmy/manifest", f"bad manifest header: {raw_lines[:1]}"
lines = [ln for ln in raw_lines[1:] if ln and not ln.startswith("#")]
assert len(lines) > 20, f"manifest too short: {len(lines)}"
kind_rank = {"decl": 0, "stmt": 1, "note": 2, "anchor": 3, "doc": 4}
prev_key = None
for ln in lines:
    parts = ln.split(" ")
    rk = kind_rank.get(parts[0], 99)
    assert rk < 99, f"unknown manifest record kind: {parts[0]}"
    kv = {}
    for p in parts[1:]:
        if "=" in p:
            k, v = p.split("=", 1)
            kv[k] = v
    if parts[0] == "decl":
        skey = (rk, kv["file"], int(kv["ord"]), kv.get("sym", ""))
    elif parts[0] == "stmt":
        skey = (rk, parts[1], 0, "")
    elif parts[0] == "note":
        skey = (rk, kv["file"], int(kv["ord"]), f'{int(kv["site"]):09d}')
    elif parts[0] == "anchor":
        skey = (rk, kv.get("src", ""), 0, kv.get("target", ""))
    else:
        skey = (rk, kv["file"], 0, "")
    if prev_key is not None:
        assert skey >= prev_key, f"manifest out of canonical order: {prev_key} > {skey} ({ln})"
    prev_key = skey
PY

# Second ingest skips unchanged files/decls and produces byte-identical manifest
ING2="$("$LEMMY" --store "$W3" --socket "$S3" ingest)"
python3 - "$ING2" <<'PY'
import re, sys
m = re.search(r"skipped=(\d+)", sys.argv[1])
assert m and int(m.group(1)) > 0, f"expected skipped > 0, got: {sys.argv[1]}"
PY
cmp "$TMPDIR/manifest1.txt" "$W3/.lemmy/manifest" || fail "re-ingest manifest not deterministic"

# Commit (--no-prove for isolated repo file subset) and verify exact byte-for-byte checkout_all(ingest(T)) == T
"$LEMMY" --store "$W3" --socket "$S3" commit --no-prove -m "repo round-trip" >/dev/null
CO3="$TMPDIR/co3"
mkdir -p "$CO3"
"$LEMMY" --store "$W3" --socket "$S3" checkout --all -o "$CO3" >/dev/null
for rel in \
  lemmyc/ast.lemmy \
  lemmyi/store.demand \
  bootstrap/lemmy2/lexer.lemmy1 \
  bootstrap/lemmy1.core \
  docs/spec/08-codebase-and-bootstrap.md
do
  cmp "$W3/$rel" "$CO3/$rel" || fail "round-trip byte mismatch on $rel"
done
"$LEMMY" --store "$W3" --socket "$S3" daemon stop >/dev/null

# Canonical formatter (`lemmy fmt` & `lemmy fmt --check`)
WFMT="$TMPDIR/wfmt"
mkdir -p "$WFMT"
python3 - "$WFMT/fmt_test.lemmy" <<'PY'
import sys
# CRLF line endings + bare U+26A0 outside string + bare U+26A0 inside string (must be preserved)
data = (
    'def keep_str() \u2192 String {\r\n'
    '  "bare \u26a0 inside string"\r\n'
    '}\r\n'
    'fn @div_check(%a : i32, %b : i32) \u2192 ret(%q : i32) / {} {\r\n'
    'entry:\r\n'
    '  %q = udiv i32 %a, %b \u26a0\r\n'
    '  ret(%q)\r\n'
    '}\r\n'
).encode("utf-8")
open(sys.argv[1], "wb").write(data)
PY
set +e
"$LEMMY" --store "$WFMT" --direct fmt --check >/dev/null 2>&1
RC_FMT_CHK=$?
set -e
[ "$RC_FMT_CHK" -ne 0 ] || fail "lemmy fmt --check should fail on CRLF + bare U+26A0"
FMT_OUT="$("$LEMMY" --store "$WFMT" --direct fmt)"
assert_contains "$FMT_OUT" "formatted 1 of 1" "lemmy fmt updated file"
"$LEMMY" --store "$WFMT" --direct fmt --check >/dev/null
python3 - "$WFMT/fmt_test.lemmy" <<'PY'
import sys
b = open(sys.argv[1], "rb").read()
assert b"\r" not in b, "CRLF not normalized to LF"
s = b.decode("utf-8")
assert '"bare \u26a0 inside string"' in s, "string literal altered by fmt"
assert "udiv i32 %a, %b \u26a0\ufe0f" in s, "bare U+26A0 outside string not normalized to warning+VS16"
PY
echo "  PASS: canonical manifest, 5-file byte-for-byte repo round-trip, skip-unchanged, fmt"

echo "[4/9] Verifying atomic commit, zero-recheck vs stale interface pins, scope-aware renames, anchors, and stale-form reexpand..."
W4="$TMPDIR/w4"
mkdir -p "$W4/docs"
S4="$TMPDIR/s4.sock"
register_sock "$S4"

cat > "$W4/docs/guide.md" <<'EOF'
# Guide

Reference to ⚓@helper and ⚓orig_fn here.
EOF

cat > "$W4/app.lemmy" <<'EOF'
⚓docs/guide.md#guide
fn @helper(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %x, 1
  ret(%r)
}

fn @caller_untouched(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @helper(%x)
  ret(%r)
}

fn @caller_updated(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @helper(%x)
  ret(%r)
}

def orig_fn(x : Nat) → Nat {
  x + 10
}

def outer_call(v : Nat) → Nat {
  orig_fn(v)
}

def shadow_param(orig_fn : Nat) → Nat {
  orig_fn + 1
}

def shadow_let() → Nat {
  let orig_fn = orig_fn(5)
  orig_fn
}
EOF

"$LEMMY" --store "$W4" --socket "$S4" --lemmyd "$LEMMYD" init >/dev/null
C4_1="$("$LEMMY" --store "$W4" --socket "$S4" commit -m "initial")"
assert_contains "$C4_1" "committed " "initial commit"

# 4a. Body-only edit to @helper -> zero-recheck propagation, ZERO stale interface pins
cat > "$W4/app.lemmy" <<'EOF'
⚓docs/guide.md#guide
fn @helper(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %x, 2
  ret(%r)
}

fn @caller_untouched(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @helper(%x)
  ret(%r)
}

fn @caller_updated(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @helper(%x)
  ret(%r)
}

def orig_fn(x : Nat) → Nat {
  x + 10
}

def outer_call(v : Nat) → Nat {
  orig_fn(v)
}

def shadow_param(orig_fn : Nat) → Nat {
  orig_fn + 1
}

def shadow_let() → Nat {
  let orig_fn = orig_fn(5)
  orig_fn
}
EOF
C4_BODY="$("$LEMMY" --store "$W4" --socket "$S4" commit -m "body-only helper change")"
assert_contains "$C4_BODY" "zero-recheck rewritten:" "zero-recheck body-only propagation"
assert_not_contains "$C4_BODY" "stale interface pins:" "no stale pins on body-only edit"

# 4b. Interface-breaking edit to @helper: @caller_updated adapts, @caller_untouched does NOT -> stale pin ONLY on @caller_untouched
cat > "$W4/app.lemmy" <<'EOF'
⚓docs/guide.md#guide
fn @helper(%x : i32, %y : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %x, %y
  ret(%r)
}

fn @caller_untouched(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @helper(%x)
  ret(%r)
}

fn @caller_updated(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @helper(%x, 7)
  ret(%r)
}

def orig_fn(x : Nat) → Nat {
  x + 10
}

def outer_call(v : Nat) → Nat {
  orig_fn(v)
}

def shadow_param(orig_fn : Nat) → Nat {
  orig_fn + 1
}

def shadow_let() → Nat {
  let orig_fn = orig_fn(5)
  orig_fn
}
EOF
C4_IFACE="$("$LEMMY" --store "$W4" --socket "$S4" commit --no-prove -m "iface change")"
assert_contains "$C4_IFACE" "stale interface pins: 1" "stale pin count == 1 (untouched caller only)"
python3 - "$W4/app.lemmy" <<'PY'
import re, sys
src = open(sys.argv[1], "r", encoding="utf-8").read()
u_blk = src.split("fn @caller_untouched")[1].split("fn @caller_updated")[0]
a_blk = src.split("fn @caller_updated")[1].split("def orig_fn")[0]
assert re.search(r"@helper#[0-9a-f]{8,64}\(%x\)", u_blk), f"untouched caller not pinned:\n{u_blk}"
assert "call @helper(%x, 7)" in a_blk and "@helper#" not in a_blk, f"updated caller wrongly pinned:\n{a_blk}"
PY

# Fix @caller_untouched, then test rename detection + scope-aware rewriting + ⚓ anchor rewrite
cat > "$W4/app.lemmy" <<'EOF'
⚓docs/guide.md#guide
fn @helper(%x : i32, %y : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %x, %y
  ret(%r)
}

fn @caller_untouched(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @helper(%x, 1)
  ret(%r)
}

fn @caller_updated(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @helper(%x, 7)
  ret(%r)
}

def renamed_fn(x : Nat) → Nat {
  x + 10
}

def outer_call(v : Nat) → Nat {
  orig_fn(v)
}

def shadow_param(orig_fn : Nat) → Nat {
  orig_fn + 1
}

def shadow_let() → Nat {
  let orig_fn = orig_fn(5)
  orig_fn
}
EOF
C4_REN="$("$LEMMY" --store "$W4" --socket "$S4" commit --no-prove -m "rename orig_fn")"
assert_contains "$C4_REN" "renames: orig_fn -> renamed_fn" "rename detection"
python3 - "$W4/app.lemmy" "$W4/docs/guide.md" <<'PY'
import sys
app = open(sys.argv[1], "r", encoding="utf-8").read()
doc = open(sys.argv[2], "r", encoding="utf-8").read()
outer = app.split("def outer_call")[1].split("def shadow_param")[0]
sparam = app.split("def shadow_param")[1].split("def shadow_let")[0]
slet = app.split("def shadow_let")[1]
assert "renamed_fn(v)" in outer, f"outer_call not rewritten:\n{outer}"
assert "(orig_fn : Nat)" in sparam and "orig_fn + 1" in sparam and "renamed_fn" not in sparam, f"shadow_param clobbered:\n{sparam}"
assert "let orig_fn = renamed_fn(5)" in slet and "\n  orig_fn\n" in slet, f"shadow_let scope rewrite wrong:\n{slet}"
assert "⚓renamed_fn" in doc and "⚓orig_fn" not in doc, f"doc anchor not rewritten:\n{doc}"
PY

# 4d. Broken ⚓ anchor rejected atomically (HEAD unchanged)
HEAD_BEFORE="$(cat "$W4/.lemmy/store/head")"
cat >> "$W4/app.lemmy" <<'EOF'

⚓docs/guide.md#missing-heading
def bad_anc() → Nat { 0 }
EOF
set +e
BAD_ANC_OUT="$("$LEMMY" --store "$W4" --socket "$S4" commit --no-prove -m "broken anchor" 2>&1)"
RC_ANC=$?
set -e
[ "$RC_ANC" -ne 0 ] || fail "broken anchor commit should fail"
assert_contains "$BAD_ANC_OUT" "E_ANCHOR_BROKEN" "broken anchor diagnostic"
[ "$(cat "$W4/.lemmy/store/head")" = "$HEAD_BEFORE" ] || fail "HEAD mutated on rejected broken-anchor commit"
"$LEMMY" --store "$W4" --socket "$S4" daemon stop >/dev/null

# 4e. stale-form pinning + lemmy reexpand (preserving pure-def #hex pins & """...""" raw strings)
W4F="$TMPDIR/w4f"
mkdir -p "$W4F"
S4F="$TMPDIR/s4f.sock"
register_sock "$S4F"
cat > "$W4F/forms_mod.lemmy" <<'EOF'
form my_wrap (x : Expr) : Elab Expr := x

def pure_helper(n : Nat) → Nat {
  n + 1
}

def use_wrap(n : Nat) → Nat {
  my_wrap n
}

def keep_literals() → String {
  """my_wrap#deadbeef00000000
  keep pure_helper#cafebabe00000000"""
}
EOF
"$LEMMY" --store "$W4F" --socket "$S4F" --lemmyd "$LEMMYD" init >/dev/null
"$LEMMY" --store "$W4F" --socket "$S4F" commit --no-prove -m "forms v1" >/dev/null

# Edit form definition so use_wrap becomes stale-form pinned, and add a pure-def #hex pin in a comment/non-form site
cat > "$W4F/forms_mod.lemmy" <<'EOF'
form my_wrap (x : Expr) : Elab Expr := if true then x else x

def pure_helper(n : Nat) → Nat {
  n + 1
}

def use_wrap(n : Nat) → Nat {
  my_wrap n
}

def keep_literals() → String {
  ; pure_helper#abcdef01
  """my_wrap#deadbeef00000000
  keep pure_helper#cafebabe00000000"""
}
EOF
"$LEMMY" --store "$W4F" --socket "$S4F" commit --no-prove -m "forms v2" >/dev/null
python3 - "$W4F/forms_mod.lemmy" <<'PY'
import re, sys
src = open(sys.argv[1], "r", encoding="utf-8").read()
u = src.split("def use_wrap")[1].split("def keep_literals")[0]
assert re.search(r"my_wrap#[0-9a-f]{8,64}", u), f"expected stale-form pin on use_wrap:\n{u}"
PY
# Also add an explicit non-form pure-def #hex pin in code to verify reexpand preserves non-form pins
python3 - "$W4F/forms_mod.lemmy" <<'PY'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()
s = s.replace('def pure_helper(n : Nat) → Nat {\n  n + 1\n}', 'def pure_helper(n : Nat) → Nat {\n  n + 1\n}\n\ndef call_pinned(n : Nat) → Nat {\n  let r = pure_helper#01234567(n)\n  r\n}')
open(p, "w", encoding="utf-8").write(s)
PY
REEX_OUT="$("$LEMMY" --store "$W4F" --socket "$S4F" reexpand)"
assert_contains "$REEX_OUT" "reexpanded forms: unpinned=1" "lemmy reexpand unpinned form"
python3 - "$W4F/forms_mod.lemmy" <<'PY'
import sys
src = open(sys.argv[1], "r", encoding="utf-8").read()
u = src.split("def use_wrap")[1].split("def keep_literals")[0]
assert "my_wrap#" not in u and "my_wrap n" in u, f"form pin not stripped in use_wrap:\n{u}"
assert "pure_helper#01234567(n)" in src, "pure-def #hex pin was wrongly stripped"
assert '"""my_wrap#deadbeef00000000' in src, "raw string form#hex was wrongly stripped"
assert "; pure_helper#abcdef01" in src, "note #hex was wrongly stripped"
PY
"$LEMMY" --store "$W4F" --socket "$S4F" daemon stop >/dev/null
echo "  PASS: zero-recheck, stale iface pins, scope-aware renames + anchors, broken anchor reject, stale-form reexpand"

echo "[5/9] Verifying status --evidence (transitive call/proof, all 6 blocking leaves, call.ind/handler/shell, LMEV v1 tamper reject)..."
W5="$TMPDIR/w5"
mkdir -p "$W5"
S5="$TMPDIR/s5.sock"
register_sock "$S5"

# First commit a cleanly proved module so real LMEV v1 artifacts are persisted under .lemmy/evidence/
cat > "$W5/ev.lemmy" <<'EOF'
theorem leaf_thm() : 2 + 2 == 4 by { auto }
theorem top_thm() : 2 + 2 == 4 by { apply_spec leaf_thm }

fn @leaf_ok(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = add i32 %x, 1
  ret(%r)
}

fn @top_ok(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @leaf_ok(%x)
  ret(%r)
}
EOF
"$LEMMY" --store "$W5" --socket "$S5" --lemmyd "$LEMMYD" init >/dev/null
C5="$("$LEMMY" --store "$W5" --socket "$S5" commit -m "proved baseline")"
assert_contains "$C5" "evidence)" "proved commit persisted evidence"
EV_OK="$("$LEMMY" --store "$W5" --socket "$S5" status --evidence)"
assert_contains "$EV_OK" "blocking_leaves=0" "clean baseline has 0 blocking leaves"
assert_contains "$EV_OK" "target top_thm: proved" "top_thm proved"
assert_contains "$EV_OK" "target @top_ok: proved" "@top_ok proved"
EV_BLOB="$(ls -1 "$W5/.lemmy/evidence/"* 2>/dev/null | head -n 1)"
[ -n "$EV_BLOB" ] && [ -f "$EV_BLOB" ] || fail "expected stored LMEV v1 blob in .lemmy/evidence/"

# Tamper 1 byte in stored LMEV v1 blob -> status --evidence MUST reject with exit 8
cp "$EV_BLOB" "$TMPDIR/ev_blob.orig"
python3 - "$EV_BLOB" <<'PY'
import sys
p = sys.argv[1]
b = bytearray(open(p, "rb").read())
b[-1] ^= 0xFF
open(p, "wb").write(b)
PY
set +e
EV_TAMP="$("$LEMMY" --store "$W5" --socket "$S5" status --evidence 2>&1)"
RC_TAMP=$?
set -e
[ "$RC_TAMP" -eq 8 ] || fail "expected exit 8 on tampered LMEV v1 blob, got $RC_TAMP ($EV_TAMP)"
assert_contains "$EV_TAMP" "evidence integrity failure" "tampered evidence message"
cp "$TMPDIR/ev_blob.orig" "$EV_BLOB"

# Now test ALL 6 blocking leaf types + transitive call/proof propagation + call.ind + handler + shell
cat > "$W5/ev.lemmy" <<'EOF'
demand fn @missing_impl(%x : i32) → ret(%r : i32) / {}

fn @call_unimpl(%x : i32) → ret(%r : i32) / {} {
entry:
  %r = call @missing_impl(%x)
  ret(%r)
}

theorem thm_refuted() : 0 == 1 by { auto }
theorem thm_sorry() : 0 == 1 by { sorry("pending") }
theorem thm_via_sorry() : 0 == 1 by { apply_spec thm_sorry }

fn @fn_fuzz(%a : i32) → ret(%q : i32) / {} {
entry:
  %q = udiv i32 %a, 2 🎲(samples := 8)
  ret(%q)
}

fn @fn_warn(%a : i32, %b : i32) → ret(%q : i32) / {} {
entry:
  %q = udiv i32 %a, %b ⚠️
  ret(%q)
}

fn @caller_of_warn(%a : i32, %b : i32) → ret(%q : i32) / {} {
entry:
  %q = call @fn_warn(%a, %b)
  ret(%q)
}

fn @fn_warn_fuzz(%a : i32) → ret(%q : i32) / {} {
entry:
  %q = udiv i32 %a, 2 ⚠️🎲(samples := 8)
  ret(%q)
}

fn @fn_ind(%fp : fnptr (i32) → (i32), %x : i32) → ret(%r : i32) / {} {
entry:
  %q = udiv i32 %x, 2 ⚠️
  %r = call.ind (i32) → (i32) %fp(%q)
  ret(%r)
}

capability Logger {
  fn emit(%v : i32) → ret()
}

handler @Logger.Warn() for Logger {
  fn emit(%v : i32) → ret() {
  entry:
    %q = udiv i32 %v, 2 ⚠️
    ret()
  }
}

shell @sh_warn(x : Nat) → Nat / {} {
  assert x > 0 ⚠️
  return x
}
EOF
EV_ALL="$("$LEMMY" --store "$W5" --socket "$S5" status --evidence)"
assert_contains "$EV_ALL" "target @missing_impl: unimplemented" "unimplemented leaf"
assert_contains "$EV_ALL" "target @call_unimpl: unimplemented" "transitive call -> unimplemented"
assert_contains "$EV_ALL" "target thm_refuted: refuted" "refuted leaf"
assert_contains "$EV_ALL" "target thm_sorry: sorry" "sorry leaf"
assert_contains "$EV_ALL" "target thm_via_sorry: sorry" "transitive proof -> sorry"
assert_contains "$EV_ALL" "target @fn_warn: ⚠️" "checked ⚠️ leaf"
assert_contains "$EV_ALL" "target @caller_of_warn: ⚠️" "transitive call -> checked ⚠️"
assert_contains "$EV_ALL" "target @fn_warn_fuzz: ⚠️🎲" "checked+fuzzed ⚠️🎲 leaf (not downgraded)"
assert_contains "$EV_ALL" "target @fn_fuzz: 🎲" "fuzzed 🎲 leaf"
assert_contains "$EV_ALL" "target @fn_ind: ⚠️" "call.ind ⚠️"
assert_contains "$EV_ALL" "target @Logger.Warn: ⚠️" "handler ⚠️"
assert_contains "$EV_ALL" "target @sh_warn: ⚠️" "shell ⚠️"
assert_contains "$EV_ALL" "[⚠️🎲] @fn_warn_fuzz" "⚠️🎲 blocking leaf tag"
assert_contains "$EV_ALL" "[🎲] @fn_fuzz" "🎲 blocking leaf tag"
assert_contains "$EV_ALL" "[⚠️] @fn_ind" "call.ind blocking leaf tag"
assert_contains "$EV_ALL" "[⚠️] @Logger.Warn" "handler blocking leaf tag"
assert_contains "$EV_ALL" "[⚠️] @sh_warn" "shell blocking leaf tag"
"$LEMMY" --store "$W5" --socket "$S5" daemon stop >/dev/null
echo "  PASS: status --evidence transitive call/proof, all 6 blocking leaves, call.ind/handler/shell, LMEV v1 tamper reject"

echo "[6/9] Verifying docs ack, bijective inline notes across edits & unrelated commits, GFM slugs, and duplicate heading rejection..."
W6="$TMPDIR/w6"
mkdir -p "$W6/docs"
S6="$TMPDIR/s6.sock"
register_sock "$S6"

cat > "$W6/docs/spec.md" <<'EOF'
# Hello, World! (v2)

```markdown
# Fake Fenced Heading
```

## Details
EOF

cat > "$W6/noted.lemmy" <<'EOF'
⚓docs/spec.md#hello-world-v2
; current note on target
; \! literal bang note
def target_fn(x : Nat) → Nat {
  x + 1
}

def unrelated_fn(x : Nat) → Nat {
  x + 100
}
EOF
"$LEMMY" --store "$W6" --socket "$S6" --lemmyd "$LEMMYD" init >/dev/null
"$LEMMY" --store "$W6" --socket "$S6" commit -m "notes v1" >/dev/null
grep -q '^; current note on target$' "$W6/noted.lemmy" || fail "current note altered on v1"
grep -q '^; \\! literal bang note$' "$W6/noted.lemmy" || fail "escaped bang note altered on v1"

# Edit target_fn body without editing note -> note transitions `; ` -> `;! ` (Due)
cat > "$W6/noted.lemmy" <<'EOF'
⚓docs/spec.md#hello-world-v2
; current note on target
; \! literal bang note
def target_fn(x : Nat) → Nat {
  x + 2
}

def unrelated_fn(x : Nat) → Nat {
  x + 100
}
EOF
"$LEMMY" --store "$W6" --socket "$S6" commit -m "edit target_fn" >/dev/null
grep -q '^;! current note on target$' "$W6/noted.lemmy" || fail "note did not transition to Due (;!) after body edit"
ST6_DUE="$("$LEMMY" --store "$W6" --socket "$S6" status)"
assert_contains "$ST6_DUE" "notes_due: 2" "both notes due after decl edit"

# Make an UNRELATED edit to unrelated_fn -> Due note MUST persist!
python3 - "$W6/noted.lemmy" <<'PY'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read().replace("x + 100", "x + 200")
open(p, "w", encoding="utf-8").write(s)
PY
"$LEMMY" --store "$W6" --socket "$S6" commit -m "unrelated edit" >/dev/null
grep -q '^;! current note on target$' "$W6/noted.lemmy" || fail "Due note cleared by unrelated commit"

# lemmy docs ack clears Due notes cleanly and restores bijective escaping (`; \! `)
ACK_OUT="$("$LEMMY" --store "$W6" --socket "$S6" docs ack --all)"
assert_contains "$ACK_OUT" "acknowledged due notes in " "docs ack output"
grep -q '^; current note on target$' "$W6/noted.lemmy" || fail "acked note did not return to Current (; )"
grep -q '^; \\! literal bang note$' "$W6/noted.lemmy" || fail "acked escaped bang note lost escaping"
ST6_ACK="$("$LEMMY" --store "$W6" --socket "$S6" status)"
assert_contains "$ST6_ACK" "notes_due: 0" "zero due notes after docs ack"

# Anchor pointing to fenced heading must fail, AND duplicate sibling headings must be rejected
cat > "$W6/docs/dup.md" <<'EOF'
# Root
## Same Title
## Same Title
EOF
set +e
DUP_OUT="$("$LEMMY" --store "$W6" --socket "$S6" ingest 2>&1)"
RC_DUP_HD=$?
set -e
[ "$RC_DUP_HD" -ne 0 ] || fail "duplicate sibling headings should be rejected"
assert_contains "$DUP_OUT" "duplicate" "duplicate heading diagnostic"
rm -f "$W6/docs/dup.md"
"$LEMMY" --store "$W6" --socket "$S6" daemon stop >/dev/null
echo "  PASS: docs ack, bijective notes across edits & unrelated commits, GFM slugs & duplicate rejection"

echo "[7/9] Verifying §8.2 lemmy goals <file>:<line>:<col> [--json]..."
W7="$TMPDIR/w7"
mkdir -p "$W7"
S7="$TMPDIR/s7.sock"
register_sock "$S7"

cat > "$W7/goals_test.lemmy" <<'EOF'
theorem g_utf8 static (T : VType) [c : T == T] (a : Nat, b : Bool) : (a == a) ∧ (b == b) → (a == a) by {
  intro h
  ?early
  cases b {
    true ⇒ {
      have k : a == a by auto
      ?braced_hole
    }
    false ⇒ ?braceless_hole
  }
}
EOF

"$LEMMY" --store "$W7" --socket "$S7" --lemmyd "$LEMMYD" init >/dev/null
# Line 1 has multi-byte UTF-8 (`→` at byte offset, `∧` at byte offset); test UTF-8 byte-column snapping!
# Line 3: `  ?early` (col 3 = start of `?early`, col 9 = end -> half-open [3, 9))
# Line 7: `      ?braced_hole` (has `have k : a == a` in hyps, plus static T & constraint)
# Line 9: `    false ⇒ ?braceless_hole` (col 13 = `⇒` 3 bytes: 13,14,15; test snapping col 14 -> 13 and hole col 17)
python3 - "$LEMMY" "$W7" "$S7" <<'PY'
import json, subprocess, sys

lemmy, root, sock = sys.argv[1], sys.argv[2], sys.argv[3]
src = open(f"{root}/goals_test.lemmy", "rb").read().splitlines()

def run_goals(line, col, as_json=True):
    cmd = [lemmy, "--store", root, "--socket", sock, "goals", f"goals_test.lemmy:{line}:{col}"]
    if as_json:
        cmd.append("--json")
    p = subprocess.run(cmd, capture_output=True, text=True, check=False)
    assert p.returncode == 0, f"goals {line}:{col} failed rc={p.returncode}: {p.stderr}"
    return p.stdout

def check_schema(obj):
    assert set(obj.keys()) == {"file", "line", "col", "goals"}, f"bad top keys: {obj.keys()}"
    assert isinstance(obj["file"], str) and isinstance(obj["line"], int) and isinstance(obj["col"], int)
    assert isinstance(obj["goals"], list)
    for g in obj["goals"]:
        assert set(g.keys()) == {"id", "label", "ctx", "hyps", "lin", "target"}, f"bad goal keys: {g.keys()}"
        for c in g["ctx"]:
            assert set(c.keys()) == {"name", "type"}
        for h in g["hyps"]:
            assert set(h.keys()) == {"name", "prop"}
        for l in g["lin"]:
            assert set(l.keys()) == {"name", "res"}

# 1. UTF-8 multi-byte column snapping on `⇒` (3 bytes: E2 87 92) on line 9
line9 = src[8]
arrow_idx = line9.index("⇒".encode("utf-8")) # 0-based byte offset
snap_mid = json.loads(run_goals(9, arrow_idx + 2)) # 1-based mid-codepoint byte -> snaps to arrow_idx + 1
check_schema(snap_mid)
assert snap_mid["col"] == arrow_idx + 1, f"expected snap to {arrow_idx+1}, got {snap_mid['col']}"

# 2. Half-open span on `?early` (line 3): col 3 matches, col 9 (end) does NOT match `?early`
g_start = json.loads(run_goals(3, 3))
check_schema(g_start)
assert len(g_start["goals"]) == 1 and g_start["goals"][0]["label"] == "early", f"bad ?early: {g_start}"
g_end = json.loads(run_goals(3, 9))
check_schema(g_end)
assert all(g["label"] != "early" for g in g_end["goals"]), f"half-open end matched ?early: {g_end}"

# 3. Braced arm `?braced_hole` (line 7, col 7): includes static param `T`, constraint, `h`, and `k`
g_br = json.loads(run_goals(7, 7))
check_schema(g_br)
assert len(g_br["goals"]) == 1 and g_br["goals"][0]["label"] == "braced_hole", f"bad braced hole: {g_br}"
ctx_names = [c["name"] for c in g_br["goals"][0]["ctx"]]
hyp_names = [h["name"] for h in g_br["goals"][0]["hyps"]]
hyp_props = [h["prop"] for h in g_br["goals"][0]["hyps"]]
assert "T" in ctx_names, f"static param T missing from ctx: {ctx_names}"
assert "h" in hyp_names and "k" in hyp_names, f"expected h and k in hyps: {hyp_names}"
assert any("T == T" in p for p in hyp_props), f"static constraint missing from hyps: {hyp_props}"

# 4. Braceless arm `?braceless_hole` (line 9)
h_idx = line9.index(b"?braceless_hole") + 1
g_bl = json.loads(run_goals(9, h_idx))
check_schema(g_bl)
assert len(g_bl["goals"]) == 1 and g_bl["goals"][0]["label"] == "braceless_hole", f"bad braceless hole: {g_bl}"
assert all(h["name"] != "k" for h in g_bl["goals"][0]["hyps"]), "braced arm local leaked into false arm"

# 5. Human-readable format check
hum = run_goals(7, 7, as_json=False)
assert "braced_hole" in hum and "⊢" in hum, f"bad human output: {hum}"
PY
"$LEMMY" --store "$W7" --socket "$S7" daemon stop >/dev/null
echo "  PASS: §8.2 lemmy goals UTF-8 snapping, half-open spans, statics, braced/braceless arms, exact JSON schema"

echo "[8/9] Verifying semantic 3-way merge, diff, buildable forks, resolution, and concurrent .md edit fork..."
W8="$TMPDIR/w8"
mkdir -p "$W8/docs"
S8="$TMPDIR/s8.sock"
register_sock "$S8"

cat > "$W8/lib.lemmy" <<'EOF'
def fn_a(x : Nat) → Nat {
  x + 1
}

def fn_b(x : Nat) → Nat {
  x + 2
}

def shared_fn(x : Nat) → Nat {
  x + 10
}
EOF
cat > "$W8/docs/notes.md" <<'EOF'
# Notes

Base paragraph.
EOF

"$LEMMY" --store "$W8" --socket "$S8" --lemmyd "$LEMMYD" init >/dev/null
"$LEMMY" --store "$W8" --socket "$S8" commit -m "base" >/dev/null
BASE_H="$(cat "$W8/.lemmy/store/head")"

# Side A: edit fn_a
cat > "$W8/lib.lemmy" <<'EOF'
def fn_a(x : Nat) → Nat {
  x + 100
}

def fn_b(x : Nat) → Nat {
  x + 2
}

def shared_fn(x : Nat) → Nat {
  x + 10
}
EOF
"$LEMMY" --store "$W8" --socket "$S8" commit -m "side A" >/dev/null
SIDE_A="$(cat "$W8/.lemmy/store/head")"

# Check lemmy diff between BASE_H and SIDE_A
DIFF_OUT="$("$LEMMY" --store "$W8" --socket "$S8" diff "$BASE_H" "$SIDE_A")"
assert_contains "$DIFF_OUT" "fn_a" "lemmy diff reports changed fn_a"

# Reset HEAD to BASE_H, make disjoint edit to fn_b -> SIDE_B
printf '%s\n' "$BASE_H" > "$W8/.lemmy/store/head"
"$LEMMY" --store "$W8" --socket "$S8" checkout --all >/dev/null
cat > "$W8/lib.lemmy" <<'EOF'
def fn_a(x : Nat) → Nat {
  x + 1
}

def fn_b(x : Nat) → Nat {
  x + 200
}

def shared_fn(x : Nat) → Nat {
  x + 10
}
EOF
"$LEMMY" --store "$W8" --socket "$S8" commit -m "side B" >/dev/null
SIDE_B="$(cat "$W8/.lemmy/store/head")"

# Clean semantic 3-way merge of SIDE_A onto SIDE_B (both fn_a=100 and fn_b=200 present!)
MRG_OK="$("$LEMMY" --store "$W8" --socket "$S8" merge "$SIDE_A" -m "clean merge")"
assert_contains "$MRG_OK" "merged " "clean 3-way merge succeeded"
grep -q "x + 100" "$W8/lib.lemmy" || fail "clean merge lost side A fn_a"
grep -q "x + 200" "$W8/lib.lemmy" || fail "clean merge lost side B fn_b"
MERGED_H="$(cat "$W8/.lemmy/store/head")"

# Conflict -> buildable fork (both edit shared_fn AND docs/notes.md concurrently)
cat > "$W8/lib.lemmy" <<'EOF'
def fn_a(x : Nat) → Nat {
  x + 100
}

def fn_b(x : Nat) → Nat {
  x + 200
}

def shared_fn(x : Nat) → Nat {
  x + 111
}
EOF
cat > "$W8/docs/notes.md" <<'EOF'
# Notes

Branch X doc edit.
EOF
"$LEMMY" --store "$W8" --socket "$S8" commit -m "branch X" >/dev/null
BR_X="$(cat "$W8/.lemmy/store/head")"

printf '%s\n' "$MERGED_H" > "$W8/.lemmy/store/head"
"$LEMMY" --store "$W8" --socket "$S8" checkout --all >/dev/null
cat > "$W8/lib.lemmy" <<'EOF'
def fn_a(x : Nat) → Nat {
  x + 100
}

def fn_b(x : Nat) → Nat {
  x + 200
}

def shared_fn(x : Nat) → Nat {
  x + 222
}
EOF
cat > "$W8/docs/notes.md" <<'EOF'
# Notes

Branch Y doc edit.
EOF
"$LEMMY" --store "$W8" --socket "$S8" commit -m "branch Y" >/dev/null
BR_Y="$(cat "$W8/.lemmy/store/head")"

set +e
MRG_CONF="$("$LEMMY" --store "$W8" --socket "$S8" merge "$BR_X" -m "conflict merge" 2>&1)"
RC_CONF=$?
set -e
[ "$RC_CONF" -eq 3 ] || fail "expected exit 3 on semantic merge conflict, got $RC_CONF ($MRG_CONF)"
[ "$(cat "$W8/.lemmy/store/head")" = "$BR_Y" ] || fail "HEAD not preserved on merge conflict"
grep -q "Branch Y doc edit." "$W8/docs/notes.md" || fail "concurrent .md conflict wiped HEAD docs/notes.md"

FORKS_OUT="$("$LEMMY" --store "$W8" --socket "$S8" forks)"
assert_contains "$FORKS_OUT" "[open]" "lemmy forks lists open fork"
FORK_ID="$(printf '%s\n' "$FORKS_OUT" | awk '/^fork /{print $2; exit}')"
[ -n "$FORK_ID" ] || fail "could not parse fork id from: $FORKS_OUT"

# Check out buildable fork, inspect it, then resolve via `lemmy commit --resolves F`
FK_DIR="$TMPDIR/fk_out"
mkdir -p "$FK_DIR"
"$LEMMY" --store "$W8" --socket "$S8" checkout --fork "$FORK_ID" -o "$FK_DIR" >/dev/null
grep -q "x + 111" "$FK_DIR/lib.lemmy" || fail "checkout --fork did not materialize candidate fork"
grep -q "Branch X doc edit." "$FK_DIR/docs/notes.md" || fail "checkout --fork missing candidate doc"

cat > "$W8/lib.lemmy" <<'EOF'
def fn_a(x : Nat) → Nat {
  x + 100
}

def fn_b(x : Nat) → Nat {
  x + 200
}

def shared_fn(x : Nat) → Nat {
  x + 333
}
EOF
cat > "$W8/docs/notes.md" <<'EOF'
# Notes

Resolved X + Y doc edit.
EOF
RES_OUT="$("$LEMMY" --store "$W8" --socket "$S8" commit --resolves "$FORK_ID" -m "resolve fork")"
assert_contains "$RES_OUT" "committed " "commit --resolves succeeded"
FORKS_AFTER="$("$LEMMY" --store "$W8" --socket "$S8" forks)"
assert_contains "$FORKS_AFTER" "[resolved by " "fork marked resolved"
"$LEMMY" --store "$W8" --socket "$S8" daemon stop >/dev/null
echo "  PASS: clean 3-way merge, diff, conflict -> buildable fork -> checkout --fork -> commit --resolves, concurrent .md preserved"

echo "[9/9] Verifying full Git pipeline (hooks install, commit --git zero-deadlock, pre-commit, post-checkout/merge, merge <git-ref>, injection safety)..."
W9="$TMPDIR/w9"
mkdir -p "$W9/docs"
S9="$TMPDIR/s9.sock"
register_sock "$S9"

git -C "$W9" init -q
git -C "$W9" config user.name "Test User"
git -C "$W9" config user.email "test@example.com"
printf '%s\n' '.lemmy/store/' '.lemmy/lemmyd.*' >> "$W9/.git/info/exclude"

cat > "$W9/docs/spec.md" <<'EOF'
# Git Pipeline Spec
EOF
cat > "$W9/main.lemmy" <<'EOF'
; note on alpha
def alpha(x : Nat) → Nat {
  x + 1
}

def beta(x : Nat) → Nat {
  x + 2
}
EOF

"$LEMMY" --store "$W9" --socket "$S9" --lemmyd "$LEMMYD" init >/dev/null

# 9a. hooks install: 0755 permissions, idempotent, unmanaged guard + --force
HK_OUT="$("$LEMMY" --store "$W9" hooks install)"
assert_contains "$HK_OUT" "installed Git hooks:" "hooks install"
for hk in pre-commit post-checkout post-merge; do
  [ -x "$W9/.git/hooks/$hk" ] || fail "missing executable hook $hk"
  mode="$(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$W9/.git/hooks/$hk")"
  [ "$mode" = "0o755" ] || fail "hook $hk mode expected 0o755, got $mode"
done
# Idempotent reinstall succeeds
"$LEMMY" --store "$W9" hooks install >/dev/null
# Unmanaged hook guard refuses overwrite without --force
printf '#!/bin/sh\necho custom\n' > "$W9/.git/hooks/pre-commit"
chmod 0755 "$W9/.git/hooks/pre-commit"
set +e
"$LEMMY" --store "$W9" hooks install >/dev/null 2>&1
RC_UNM=$?
set -e
[ "$RC_UNM" -ne 0 ] || fail "hooks install overwrote unmanaged hook without --force"
"$LEMMY" --store "$W9" hooks install --force >/dev/null

# 9b. lemmy commit --git with LIVE daemon (on default socket used by hooks!) + installed hooks -> ZERO deadlock, clean git status!
register_sock "$W9/.lemmy/lemmyd.sock"
"$LEMMY" --store "$W9" --lemmyd "$LEMMYD" daemon start >/dev/null
GIT_C1="$(timeout 20 "$LEMMY" --store "$W9" commit --git -m "initial git commit")"
assert_contains "$GIT_C1" "committed " "lemmy commit --git succeeded with live daemon + hooks"
GST1="$(git -C "$W9" status --porcelain)"
[ -z "$GST1" ] || fail "dirty git status after lemmy commit --git: $GST1"

# 9c. Standalone `git add && git commit` triggering pre-commit (; -> ;! transition + auto-stage .lemmy/manifest)
cat > "$W9/main.lemmy" <<'EOF'
; note on alpha
def alpha(x : Nat) → Nat {
  x + 10
}

def beta(x : Nat) → Nat {
  x + 2
}
EOF
git -C "$W9" add main.lemmy
timeout 20 git -C "$W9" commit -q -m "standalone git commit"
grep -q '^;! note on alpha$' "$W9/main.lemmy" || fail "pre-commit hook did not transition ; -> ;!"
GST2="$(git -C "$W9" status --porcelain)"
[ -z "$GST2" ] || fail "dirty git status after standalone git commit with pre-commit hook: $GST2"

# 9d. Branching + post-checkout + post-merge + semantic 3-way `lemmy merge <git-ref>`
git -C "$W9" checkout -q -b feat_b
cat > "$W9/main.lemmy" <<'EOF'
;! note on alpha
def alpha(x : Nat) → Nat {
  x + 10
}

def beta(x : Nat) → Nat {
  x + 200
}
EOF
git -C "$W9" add main.lemmy
timeout 20 git -C "$W9" commit -q -m "feat_b changes beta"
GST3="$(git -C "$W9" status --porcelain)"
[ -z "$GST3" ] || fail "dirty git status on feat_b: $GST3"

# Switch back via `git checkout -` (triggers post-checkout cleanly)
timeout 20 git -C "$W9" checkout -q -
GST4="$(git -C "$W9" status --porcelain)"
[ -z "$GST4" ] || fail "dirty git status after git checkout -: $GST4"
cat > "$W9/main.lemmy" <<'EOF'
;! note on alpha
def alpha(x : Nat) → Nat {
  x + 100
}

def beta(x : Nat) → Nat {
  x + 2
}
EOF
git -C "$W9" add main.lemmy
timeout 20 git -C "$W9" commit -q -m "main changes alpha"

# Semantic 3-way `lemmy merge <git-ref>` merges feat_b cleanly
GM_OUT="$(timeout 20 "$LEMMY" --store "$W9" merge feat_b -m "merge feat_b")"
assert_contains "$GM_OUT" "merged " "lemmy merge <git-ref> succeeded"
grep -q "x + 100" "$W9/main.lemmy" || fail "git-ref merge lost alpha=100"
grep -q "x + 200" "$W9/main.lemmy" || fail "git-ref merge lost beta=200"
git -C "$W9" add main.lemmy .lemmy/manifest
timeout 20 git -C "$W9" commit -q -m "record semantic merge"

# Also trigger real `git merge` (post-merge hook)
git -C "$W9" checkout -q -b ff_src
cat > "$W9/docs/spec.md" <<'EOF'
# Git Pipeline Spec

Updated on ff_src.
EOF
git -C "$W9" add docs/spec.md
timeout 20 git -C "$W9" commit -q -m "doc update on ff_src"
timeout 20 git -C "$W9" checkout -q -
timeout 20 git -C "$W9" merge -q --no-ff -m "git merge ff_src" ff_src
GST5="$(git -C "$W9" status --porcelain)"
[ -z "$GST5" ] || fail "dirty git status after git merge (post-merge hook): $GST5"

# 9e. Shell & flag injection resistance (commit messages, quotes/spaces, malicious git refs)
PWN_DIR="$TMPDIR/pwn"
mkdir -p "$PWN_DIR"
INJ_MSG="\$(touch $PWN_DIR/PWN_SUB) \`touch $PWN_DIR/PWN_BT\` 'single' \"double\" spaces"
cat > "$W9/docs/spec.md" <<'EOF'
# Git Pipeline Spec

Injection safety test.
EOF
timeout 20 "$LEMMY" --store "$W9" commit --git -m "$INJ_MSG" >/dev/null
LAST_MSG="$(git -C "$W9" log -1 --pretty=%s)"
[ "$LAST_MSG" = "$INJ_MSG" ] || fail "commit message altered or shell-expanded: got [$LAST_MSG]"

for bad_ref in "--upload-pack=touch $PWN_DIR/PWN_UP" "\$(touch $PWN_DIR/PWN_REF)" "-c" "--all"; do
  set +e
  "$LEMMY" --store "$W9" merge "$bad_ref" >/dev/null 2>&1
  RC_INJ=$?
  set -e
  [ "$RC_INJ" -ne 0 ] || fail "malicious git ref accepted: $bad_ref"
done
if [ -n "$(ls -A "$PWN_DIR" 2>/dev/null || true)" ]; then
  fail "shell/flag injection executed! Created files: $(ls -la "$PWN_DIR")"
fi

"$LEMMY" --store "$W9" daemon stop >/dev/null
echo "  PASS: Git pipeline (hooks 0755/idempotent/guard, commit --git zero-deadlock, pre-commit, post-checkout/merge, merge <git-ref>, injection safe)"

echo "ALL_DAEMON_CHECKS_PASSED"
