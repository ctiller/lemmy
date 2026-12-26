#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

if test ! -x ./build/lemmy1 || test ! -x ./build/lemmy0-tables || test ! -f ./build/lemmyi_gen.o; then
  echo "error: build/lemmy1, build/lemmy0-tables, and build/lemmyi_gen.o must be built first" >&2
  exit 1
fi

FS_FLAG=-DLEM_STDIO
HAS_FS=0
if test -f bootstrap/lemmy0_fs.h; then
  FS_FLAG=-DLEM_FS
  HAS_FS=1
fi

# 1. Build standalone Stage-2 Bootstrap-Lemmy compiler binary (stdin -> stdout .core)
cat > "$tmp/bl_driver.lemmy1" <<'EOF'
extern "read" fn @drv.read(%fd : i32, %p : ptr, %n : i64) → (i64)
extern "write" fn @drv.write(%fd : i32, %p : ptr, %n : i64) → (i64)

fn @drv.read_all(%buf : ptr) → (i1) {
e:
  %ok0 = call @bl.buf_init(%buf, 65536)
  if (!%ok0) { return(false) }
  %b = elemptr [1 × BlBuf], %buf, 0
  let %dp : ptr = %b.data
  let %lp : ptr = %b.len
  while true {
    %okr = call @bl.buf_reserve(%buf, 16384)
    if (!%okr) { return(false) }
    %d = load ptr, %dp
    %l = load iptr, %lp
    %dst = ptradd %d, %l
    %n = call @drv.read(0, %dst, 16384)
    if (%n <s 0) { return(false) }
    if (%n == 0) { return(true) }
    %b.len = (%l + %n)
  }
}

fn @drv.write_all(%p : ptr, %n : iptr) → (i1) {
e:
  slot %off : iptr = 0
  while true {
    %k = load iptr, %off
    if (%k ≥u %n) { return(true) }
    %src = ptradd %p, %k
    let %rem : iptr = (%n - %k)
    %w = call @drv.write(1, %src, %rem)
    if (%w ≤s 0) { return(false) }
    *%off = (%k + %w)
  }
}

fn @drv.cstr_eq(%s : ptr, %lit : ptr, %len : iptr) → (i1) {
e:
  slot %i : iptr = 0
  while true {
    %k = load iptr, %i
    %sp = ptradd %s, %k
    %sb = load i8, %sp
    if (%k == %len) { return((%sb == 0)) }
    %lp = ptradd %lit, %k
    %lb = load i8, %lp
    if (%sb ≠ %lb) { return(false) }
    *%i = (%k + 1)
  }
}

global @drv.f_demands : [15 × i8] const = "--check-demands"
global @drv.f_ptr32 : [7 × i8] const = "--ptr32"
global @drv.f_nomain : [14 × i8] const = "--no-auto-main"

export "main" fn @main(%argc : iptr, %argv : ptr) → (i32) {
e:
  slot %pbits : iptr = 64
  slot %flags : iptr = 0
  slot %ai : iptr = 1
  %s_dmd = addr @drv.f_demands
  %s_p32 = addr @drv.f_ptr32
  %s_nom = addr @drv.f_nomain
  while true {
    %ak = load iptr, %ai
    if (%ak ≥s %argc) { break }
    *%ai = (%ak + 1)
    %ap = elemptr [1 × ptr], %argv, %ak
    %arg = load ptr, %ap
    %q1 = call @drv.cstr_eq(%arg, %s_dmd, 15)
    if (%q1) {
      %f1 = load iptr, %flags
      *%flags = (%f1 | 1)
    }
    %q2 = call @drv.cstr_eq(%arg, %s_p32, 7)
    if (%q2) { *%pbits = 32 }
    %q3 = call @drv.cstr_eq(%arg, %s_nom, 14)
    if (%q3) {
      %f3 = load iptr, %flags
      *%flags = (%f3 | 4)
    }
  }

  %in_buf = alloca BlBuf
  %rok = call @drv.read_all(%in_buf)
  if (!%rok) {
    call @bl.buf_free(%in_buf)
    return(2)
  }
  %ib = elemptr [1 × BlBuf], %in_buf, 0
  let %idp : ptr = %ib.data
  let %ilp : ptr = %ib.len
  %src = load ptr, %idp
  %slen = load iptr, %ilp

  %pb = load iptr, %pbits
  %fl = load iptr, %flags
  %out_buf = alloca BlBuf
  %rc = call @bl.compile_program(%src, %slen, %pb, %fl, %out_buf)
  call @bl.buf_free(%in_buf)
  if (%rc ≠ 0) {
    call @bl.buf_free(%out_buf)
    return(%rc)
  }

  %ob = elemptr [1 × BlBuf], %out_buf, 0
  let %odp : ptr = %ob.data
  let %olp : ptr = %ob.len
  %odata = load ptr, %odp
  %olen = load iptr, %olp
  if (%olen >u 0) {
    %wok = call @drv.write_all(%odata, %olen)
    call @bl.buf_free(%out_buf)
    if (!%wok) { return(2) }
  } else {
    call @bl.buf_free(%out_buf)
  }
  return(0)
}
EOF

echo "[lemmy2-bl] Building Stage-2 Bootstrap-Lemmy compiler binary..."
cat \
  bootstrap/lemmy2/lexer.lemmy1 \
  bootstrap/lemmy2/tokens.lemmy1 \
  bootstrap/lemmy2/continuations.lemmy1 \
  bootstrap/lemmy2/reader.lemmy1 \
  bootstrap/lemmy2/bl-rt.lemmy1 \
  bootstrap/lemmy2/bl-parse.lemmy1 \
  bootstrap/lemmy2/bl-lower.lemmy1 \
  "$tmp/bl_driver.lemmy1" \
  | ./build/lemmy1 > "$tmp/bl_compile.core"
./build/lemmy0-tables "$tmp/bl_compile.core" -o "$tmp/bl_compile.c"
${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O1 -DLEM_STDIO -I. \
  "$tmp/bl_compile.c" build/lemmyi_gen.o -o "$tmp/bl_compile"

compile_and_run() {
  name="$1"
  flags="$2"
  expect_rc="$3"
  shift 3
  "$tmp/bl_compile" $flags < "$tmp/$name.lemmy" > "$tmp/$name.core"
  ./build/lemmy0-tables "$tmp/$name.core" -o "$tmp/$name.c"
  if grep -q 'ifn_rt_' "$tmp/$name.c"; then
    echo "FAIL [$name]: non-native ifn_rt_ runtime fallback detected" >&2
    exit 1
  fi
  ${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O0 "$FS_FLAG" -I. \
    "$tmp/$name.c" build/lemmyi_gen.o -o "$tmp/$name"
  set +e
  "$tmp/$name" "$@" > "$tmp/$name.out" 2> "$tmp/$name.err"
  got_rc=$?
  set -e
  if test "$got_rc" -ne "$expect_rc"; then
    echo "FAIL [$name]: expected exit $expect_rc, got $got_rc" >&2
    cat "$tmp/$name.err" >&2
    exit 1
  fi
  echo "  PASS: $name (exit $got_rc)"
}

# ---- Test 1a: BigInt (>2200 bits), small/big boundary, bitwise, Int stdlib ----
cat > "$tmp/t_bigint.lemmy" <<'EOF'
def pow2_rec(n : Nat) → Nat {
  if n == 0 then 1 else 2 * pow2_rec(n - 1)
}

def main() → Int {
  let b2200 = Int.shl(1, 2200)
  let b2201 = Int.shl(1, 2201)
  if b2200 + b2200 ≠ b2201 { return 1 }
  let prod = b2200 * b2200
  if prod / b2200 ≠ b2200 { return 2 }
  if (b2200 + 7) mod b2200 ≠ 7 { return 3 }
  if (-17) / 5 ≠ -4 { return 4 }
  if (-17) mod 5 ≠ 3 { return 5 }
  if (-17) rem 5 ≠ -2 { return 15 }
  if 17 / (-5) ≠ -3 ∨ 17 mod (-5) ≠ 2 ∨ (-17) / (-5) ≠ 4 ∨ (-17) mod (-5) ≠ 3 { return 16 }
  if Int.natAbs(-42) ≠ 42 { return 6 }
  if Int.ofNat(42) ≠ 42 { return 7 }
  if Int.toString(-123456) ≠ "-123456" { return 8 }
  let edge = Int.shl(1, 62)
  let back = edge - 1
  if back + 1 ≠ edge { return 9 }
  if Int.band(0xff, 0x0f) ≠ 0x0f { return 10 }
  if Int.bor(0xf0, 0x0f) ≠ 0xff { return 11 }
  if Int.bxor(0xff, 0x0f) ≠ 0xf0 { return 12 }
  if Int.shr(0x100, 4) ≠ 0x10 { return 13 }
  if pow2_rec(20) ≠ 1048576 { return 14 }
  0
}
EOF
compile_and_run t_bigint "" 0

# ---- Test 1b: Lists, Tuples, Records (incl. .bytes field!), COW aliasing, Closures, Set, Map, String, Symbol ----
cat > "$tmp/t_collections.lemmy" <<'EOF'
type Box {
  x : Int,
  bytes : List[Nat]
}

def add_one(n : Int) → Int { n + 1 }

def main() → Int {
  let xs = List.range(5)
  if xs ≠ [0, 1, 2, 3, 4] { return 1 }
  if (2 .. 5) ≠ [2, 3, 4] { return 2 }
  let k = 10
  let mapped = xs.map(fun (v : Int) ⇒ v + k)
  if mapped ≠ [10, 11, 12, 13, 14] { return 3 }
  let mapped2 = xs.map(add_one)
  if mapped2 ≠ [1, 2, 3, 4, 5] { return 4 }
  let evens = xs.filter(fun (v : Int) ⇒ v mod 2 == 0)
  if evens ≠ [0, 2, 4] { return 5 }
  let sum = xs.foldl(fun (acc : Int, v : Int) ⇒ acc + v, 0)
  if sum ≠ 10 { return 6 }
  if ¬xs.all(fun (v : Int) ⇒ v < 5) { return 7 }
  if ¬xs.any(fun (v : Int) ⇒ v == 3) { return 8 }
  if xs.slice(1, 4) ≠ [1, 2, 3] { return 9 }
  if (9 :: [1, 2]) ≠ [9, 1, 2] { return 10 }
  if ¬(3 ∈ xs) ∨ (9 ∈ xs) { return 11 }

  ; Pure COW aliasing checks
  var b1 = Box { x := 1, bytes := [65, 66] }
  let b_snap = b1
  b1.x = 99
  if b_snap.x ≠ 1 ∨ b1.x ≠ 99 { return 12 }
  if b1.bytes ≠ [65, 66] { return 13 }
  let b2 = { b_snap with x := 7 }
  if b2.x ≠ 7 ∨ b_snap.x ≠ 1 { return 14 }
  var l1 = [10, 20, 30]
  let l_snap = l1
  l1[1] = 99
  if l_snap[1] ≠ 20 ∨ l1[1] ≠ 99 { return 15 }
  let base = [1, 2]
  let p1 = base ++ [3]
  let p2 = base ++ [4]
  if p1 ≠ [1, 2, 3] ∨ p2 ≠ [1, 2, 4] { return 16 }

  ; Map & Set & String & Symbol
  let m0 = Map.empty[String, Int]
  let m1 = Map.insert(Map.insert(m0, "a", 10), "b", 20)
  if ¬Map.contains(m1, "a") { return 17 }
  match Map.lookup(m1, "b") {
    some(v) ⇒ if v ≠ 20 { return 18 }
    none ⇒ return 19
  }
  let m2 = Map.remove(m1, "a")
  if Map.contains(m2, "a") { return 20 }
  let s1 = Set.ofList([3, 1, 2, 1])
  let s2 = Set.insert(Set.singleton(2), 4)
  if (s1 ∩ s2) ≠ Set.singleton(2) { return 21 }
  if ¬(Set.singleton(3) ⊆ (s1 ∪ s2)) { return 22 }
  let str = String.fromBytes([72, 105])
  if str ≠ "Hi" ∨ String.toBytes(str) ≠ [72, 105] ∨ str.length ≠ 2 { return 23 }
  if Symbol.toString(.hello) ≠ "hello" { return 24 }
  if Symbol.ofString("hello") ≠ .hello { return 25 }
  let tup = (11, "ok")
  if tup.1 ≠ 11 ∨ tup.2 ≠ "ok" { return 26 }
  0
}
EOF
compile_and_run t_collections "" 0

# ---- Test 1b2: Persistent AVL Map/Set (5,000 entries, rotations, deletes, ordering) & ListBuf O(1) append/slice ----
cat > "$tmp/t_avl_stress.lemmy" <<'EOF'
type RecAcc {
  xs : List[Int],
  n : Int
}

def main() → Int {
  ; 1. 5,000-entry Map stress (scrambled order exercising LL/LR/RR/RL rotations + persistence)
  var m = Map.empty[Int, Int]
  var m_snap = Map.empty[Int, Int]
  for i in 0 .. 5000 {
    let k = (i * 1999 + 7) mod 5000
    m = Map.insert(m, k, k * 3 + 1)
    if i == 2499 {
      m_snap = m
    }
  }
  ; Overwrite every 10th key
  for i in 0 .. 500 {
    let k = i * 10
    m = Map.insert(m, k, k * 7 + 2)
  }
  ; Verify all 5,000 lookups & non-membership
  if Map.contains(m, -1) ∨ Map.contains(m, 5000) { return 1 }
  for k in 0 .. 5000 {
    let want = if k mod 10 == 0 then k * 7 + 2 else k * 3 + 1
    match Map.lookup(m, k) {
      some(v) ⇒ if v ≠ want { return 2 }
      none ⇒ return 3
    }
  }
  ; Verify sorted Map.keys and Map.entries
  let ks = Map.keys(m)
  if ks.length ≠ 5000 { return 4 }
  for i in 0 .. 5000 {
    if ks[i] ≠ i { return 5 }
  }
  let es = Map.entries(m)
  if es.length ≠ 5000 { return 6 }
  if es[0].1 ≠ 0 ∨ es[0].2 ≠ 2 ∨ es[4999].1 ≠ 4999 ∨ es[4999].2 ≠ 14998 { return 7 }
  ; Verify persistence of m_snap (first 2,500 scrambled keys, pre-overwrite)
  let k0 = 7
  match Map.lookup(m_snap, k0) {
    some(v) ⇒ if v ≠ k0 * 3 + 1 { return 8 }
    none ⇒ return 9
  }
  let k_late = (2500 * 1999 + 7) mod 5000
  if Map.contains(m_snap, k_late) { return 10 }
  ; Remove all even keys (2,500 deletions across 0/1/2-child cases) and verify persistence of m
  var m_odd = m
  for i in 0 .. 2500 {
    m_odd = Map.remove(m_odd, i * 2)
  }
  let odd_ks = Map.keys(m_odd)
  if odd_ks.length ≠ 2500 { return 11 }
  for i in 0 .. 2500 {
    if odd_ks[i] ≠ i * 2 + 1 { return 12 }
  }
  if ¬Map.contains(m, 0) ∨ Map.contains(m_odd, 0) { return 13 }
  ; Remove remaining odd keys down to empty
  var m_emp = m_odd
  for i in 0 .. 2500 {
    m_emp = Map.remove(m_emp, i * 2 + 1)
  }
  if m_emp ≠ Map.empty[Int, Int] ∨ Map.keys(m_emp).length ≠ 0 { return 14 }
  ; Structural == and < across distinct insertion orders (different AVL shapes!)
  var ma = Map.empty[Int, Int]
  var md = Map.empty[Int, Int]
  for i in 0 .. 200 {
    ma = Map.insert(ma, i, i + 10)
    md = Map.insert(md, 199 - i, (199 - i) + 10)
  }
  if ma ≠ md { return 15 }
  let md2 = Map.insert(md, 100, 999)
  if ¬(ma < md2) ∨ (md2 < ma) { return 16 }

  ; 2. 5,000-entry Set stress (scrambled + monotonic + union/intersect/subset/remove/==)
  var s = Set.empty[Int]
  var s_snap = Set.empty[Int]
  for i in 0 .. 5000 {
    let k = (i * 1999 + 13) mod 5000
    s = Set.insert(s, k)
    if i == 2499 {
      s_snap = s
    }
  }
  ; Duplicate insert idempotence
  s = Set.insert(s, 42)
  let sl = Set.toList(s)
  if sl.length ≠ 5000 { return 17 }
  for i in 0 .. 5000 {
    if sl[i] ≠ i { return 18 }
  }
  if ¬(s_snap ⊆ s) ∨ (s ⊆ s_snap) { return 19 }
  var sa = Set.empty[Int]
  var sd = Set.empty[Int]
  for i in 0 .. 300 {
    sa = Set.insert(sa, i)
    sd = Set.insert(sd, 299 - i)
  }
  if sa ≠ sd { return 20 }
  let sb = Set.ofList(200 .. 500)
  let su = sa ∪ sb
  let si = sa ∩ sb
  if Set.toList(su).length ≠ 500 { return 21 }
  if Set.toList(si) ≠ (200 .. 300) { return 22 }
  if ¬(si ⊆ sa) ∨ ¬(si ⊆ sb) ∨ ¬(sa ⊆ su) ∨ ¬(sb ⊆ su) { return 23 }
  ; Remove all elements from sa down to empty
  var sr = sa
  for i in 0 .. 300 {
    sr = Set.remove(sr, (i * 97) mod 300)
  }
  if sr ≠ Set.empty[Int] ∨ Set.toList(sr).length ≠ 0 { return 24 }
  if ¬(150 ∈ sa) { return 25 }

  ; 3. ListBuf O(1) append inside a Record (rc >= 2!) + branch persistence + zero-copy slice
  var acc = RecAcc { xs := [], n := 0 }
  var snap_xs : List[Int] = []
  for i in 0 .. 5000 {
    acc.xs = acc.xs ++ [i]
    acc.n = acc.n + 1
    if i == 2499 {
      snap_xs = acc.xs
    }
  }
  if acc.xs.length ≠ 5000 ∨ acc.n ≠ 5000 { return 26 }
  ; Branch off mid-way snapshot: must NOT clobber acc.xs[2500]
  let branched = snap_xs ++ [99999]
  if snap_xs.length ≠ 2500 ∨ branched.length ≠ 2501 { return 27 }
  if branched[2500] ≠ 99999 ∨ acc.xs[2500] ≠ 2500 { return 28 }
  ; Self-concat + List.push inside Record
  var acc2 = RecAcc { xs := [], n := 0 }
  for i in 0 .. 2000 {
    acc2.xs = List.push(acc2.xs, i)
    acc2.n = acc2.n + 1
  }
  if acc2.xs.length ≠ 2000 ∨ acc2.xs[1999] ≠ 1999 { return 29 }
  let sm = [1, 2, 3]
  if (sm ++ sm) ≠ [1, 2, 3, 1, 2, 3] { return 30 }
  ; Zero-copy slice chain (5,000 tail slices) + ops on non-zero-offset slices
  var cur = acc.xs
  var sum = 0
  while cur.length > 0 {
    sum += cur[0]
    cur = cur.slice(1, cur.length)
  }
  if sum ≠ 12497500 { return 31 }
  let mid_sl = acc.xs.slice(65, 68)
  if mid_sl ≠ [65, 66, 67] { return 32 }
  if String.fromBytes(mid_sl) ≠ "ABC" { return 33 }
  if (mid_sl ++ [68]) ≠ [65, 66, 67, 68] ∨ acc.xs[68] ≠ 68 { return 34 }
  let suf_sl = acc.xs.slice(4998, 5000)
  let suf_ext = suf_sl ++ [5000]
  if suf_sl ≠ [4998, 4999] ∨ suf_ext ≠ [4998, 4999, 5000] ∨ acc.xs.length ≠ 5000 { return 35 }
  if List.reverse(mid_sl) ≠ [67, 66, 65] { return 36 }
  if mid_sl.map(fun (v : Int) ⇒ v + 1) ≠ [66, 67, 68] { return 37 }
  if ¬(66 ∈ mid_sl) ∨ (65 ∈ mid_sl.slice(1, 3)) { return 38 }
  0
}
EOF
compile_and_run t_avl_stress "" 0

# ---- Test 1c: Enums, nested & or-patterns, mut params, MVS loops, break/continue/defer, compound assign ----
cat > "$tmp/t_control.lemmy" <<'EOF'
enum Tree {
  Leaf(v : Int),
  Node(l : Tree, r : Tree)
}

type Counter { n : Int }

def bump(mut c : Counter, d : Int) → Int {
  c.n += d
  c.n
}

def tree_sum(t : Tree) → Int {
  match t {
    Leaf(0) | Leaf(1) ⇒ 100
    Leaf(v) ⇒ v
    Node(l, r) ⇒ tree_sum(l) + tree_sum(r)
  }
}

def list_head_sum(xs : List[Int]) → Int {
  match xs {
    [] ⇒ 0
    a :: b :: _ ⇒ a + b
    [x] ⇒ x
  }
}

def test_defer(mut log : List[Int]) → Int {
  defer { log = log ++ [1] }
  defer { log = log ++ [2] }
  return 7
}

def main() → Int {
  let tr = Tree.Node(Tree.Leaf(1), Tree.Node(Tree.Leaf(5), Tree.Leaf(6)))
  if tree_sum(tr) ≠ 111 { return 1 }
  if list_head_sum([10, 20, 30]) ≠ 30 { return 2 }
  if list_head_sum([9]) ≠ 9 { return 3 }
  if list_head_sum([]) ≠ 0 { return 4 }

  var c = Counter { n := 5 }
  let r = bump(mut c, 7)
  if r ≠ 12 ∨ c.n ≠ 12 { return 5 }

  var sum = 0
  for i in 0 .. 10 {
    if i == 3 { continue }
    if i == 7 { break }
    sum += i
  }
  ; 0 + 1 + 2 + 4 + 5 + 6 = 18
  if sum ≠ 18 { return 6 }

  var w = 0
  var k = 4
  while k > 0 {
    w += k
    k -= 1
  }
  if w ≠ 10 { return 7 }

  var log = []
  let dr = test_defer(mut log)
  if dr ≠ 7 ∨ log ≠ [2, 1] { return 8 }
  0
}
EOF
compile_and_run t_control "" 0

# ---- Test 1d: Lexical capabilities, handlers, nested with ----
cat > "$tmp/t_caps.lemmy" <<'EOF'
capability State {
  fn get() → Int
  fn add(d : Int) → Int
}

handler @StateH(mut st : Int) for State {
  fn get() → Int { st }
  fn add(d : Int) → Int {
    st = st + d
    st
  }
}

def use_state() → Int / { State } {
  let a = State.add(5)
  let b = State.get()
  a + b
}

def main() → Int {
  var outer = 10
  var inner = 100
  let r1 = with @StateH(mut outer) {
    let x = use_state()
    let y = with @StateH(mut inner) {
      State.add(23)
    }
    let z = State.get()
    x + y + z
  }
  ; outer: 10 -> 15, x = 15+15 = 30; inner: 100 -> 123, y = 123; z = 15 => 168
  if outer ≠ 15 ∨ inner ≠ 123 ∨ r1 ≠ 168 { return 1 }
  0
}
EOF
compile_and_run t_caps "" 0

# ---- Test 1e: demand fn fallback & --check-demands (pass + fail) ----
cat > "$tmp/t_demand_fn.lemmy" <<'EOF'
def spec_double(x : Int) → Int { x * 2 }

demand fn @double_it(x : Int) → (res : Int)
  refines spec_double(x)

shell @main() → Int {
  let v = @double_it(21)
  if v == 42 then 0 else 1
}
EOF
compile_and_run t_demand_fn "" 0

cat > "$tmp/t_demands_ok.lemmy" <<'EOF'
def sq(x : Int) → Int { x * x }
demand sq(6) == 36
demand ∀ x ∈ [1, 2, 3, 4], sq(x) ≥ x
demand ∃ x ∈ [1, 3, 4, 5], x mod 2 == 0
EOF
compile_and_run t_demands_ok "--check-demands" 0

cat > "$tmp/t_demands_fail.lemmy" <<'EOF'
def sq(x : Int) → Int { x * x }
demand sq(6) == 36
demand ∀ x ∈ [1, 2, 3], sq(x) < 5
EOF
compile_and_run t_demands_fail "--check-demands" 1

# ---- Test 1f: Host CLI args, stdio, and (if LEM_FS) filesystem I/O ----
cat > "$tmp/t_host_io.lemmy" <<'EOF'
shell @main(args : List[String]) → Int {
  if args.length < 3 { return 1 }
  if args[1] ≠ "alpha" ∨ args[2] ≠ "beta" { return 2 }
  let _ = Fs.writeStdout("OK_STDOUT\n")
  let t = Host.clockNs()
  if t < 0 { return 3 }
  0
}
EOF
compile_and_run t_host_io "" 0 alpha beta
if test "$(cat "$tmp/t_host_io.out")" != "OK_STDOUT"; then
  echo "FAIL [t_host_io]: unexpected stdout" >&2
  exit 1
fi

if test "$HAS_FS" -eq 1; then
  cat > "$tmp/t_fs_io.lemmy" <<'EOF'
shell @main(args : List[String]) → Int {
  let path = args[1]
  if ¬Fs.writeFileText(path, "hello-fs") { return 1 }
  match Fs.readFileText(path) {
    some(txt) ⇒ if txt ≠ "hello-fs" { return 2 }
    none ⇒ return 3
  }
  ; Append via portable open(flags=2, mode=0)
  let fd = Fs.open(path, 2, 0)
  if fd < 0 { return 4 }
  let nw = Fs.write(fd, [33])
  let _ = Fs.close(fd)
  if nw ≠ 1 { return 5 }
  match Fs.readFileText(path) {
    some(txt2) ⇒ if txt2 ≠ "hello-fs!" { return 6 }
    none ⇒ return 7
  }
  ; Verify invalid flags=3 or mode!=0 are rejected (-1)
  if Fs.open(path, 3, 0) ≥ 0 { return 8 }
  if Fs.open(path, 0, 420) ≥ 0 { return 9 }
  ; Verify 64-bit / BigInt truncation of flags, mode, fd, max_n is rejected
  if Fs.open(path, 4294967296, 0) ≥ 0 { return 10 }
  if Fs.open(path, 0, 4294967296) ≥ 0 { return 11 }
  if Fs.open(path, 18446744073709551616, 0) ≥ 0 { return 12 }
  if Fs.open(path, 0, 18446744073709551616) ≥ 0 { return 13 }
  let rfd = Fs.open(path, 0, 0)
  if rfd < 3 { return 14 }
  if Fs.close(rfd + 4294967296) ≥ 0 { return 15 }
  if Fs.close(rfd + 18446744073709551616) ≥ 0 { return 16 }
  match Fs.read(rfd + 4294967296, 4) {
    some(_) ⇒ return 17
    none ⇒ {}
  }
  match Fs.read(rfd, 18446744073709551616) {
    some(_) ⇒ return 18
    none ⇒ {}
  }
  ; Valid 0-byte read on open fd succeeds; fd must still be open
  match Fs.read(rfd, 0) {
    some(bs0) ⇒ if bs0 ≠ [] { return 19 }
    none ⇒ return 20
  }
  if Fs.close(rfd) ≠ 0 { return 21 }
  ; Invalid fd (-1 and closed rfd) on 0-byte write/read MUST fail
  if Fs.write(-1, []) ≥ 0 { return 22 }
  if Fs.write(rfd, []) ≥ 0 { return 23 }
  match Fs.read(-1, 0) {
    some(_) ⇒ return 24
    none ⇒ {}
  }
  match Fs.read(rfd, 0) {
    some(_) ⇒ return 25
    none ⇒ {}
  }
  ; Valid 0-byte write on writable fd succeeds
  let wfd = Fs.open(path, 2, 0)
  if wfd < 3 { return 26 }
  if Fs.write(wfd, []) ≠ 0 { return 27 }
  if Fs.close(wfd) ≠ 0 { return 28 }

  ; First-class built-in module methods passed as function values (Fs, Int, String, List, Map, Set)
  let rft : String → Option[String] = Fs.readFileText
  let rfb : String → Option[List[Nat]] = Fs.readFile
  let wft : (String, String) → Bool = Fs.writeFileText
  if ¬wft(path, "eta-ok") { return 29 }
  match rft(path) {
    some(s) ⇒ if s ≠ "eta-ok" { return 30 }
    none ⇒ return 31
  }
  match rfb(path) {
    some(bs) ⇒ if bs ≠ [101, 116, 97, 45, 111, 107] { return 32 }
    none ⇒ return 33
  }
  let to_s = Int.toString
  if [1, 2, 3].map(to_s) ≠ ["1", "2", "3"] { return 34 }
  let rev = List.reverse
  if rev([10, 20, 30]) ≠ [30, 20, 10] { return 35 }
  let to_b = String.toBytes
  if to_b("Hi") ≠ [72, 105] { return 36 }
  let lk = Map.lookup[String, Int]
  let m = Map.insert(Map.empty[String, Int], "k", 77)
  match lk(m, "k") {
    some(v) ⇒ if v ≠ 77 { return 37 }
    none ⇒ return 38
  }
  let sg = Set.singleton
  if ¬(5 ∈ sg(5)) { return 39 }
  0
}
EOF
  compile_and_run t_fs_io "" 0 "$tmp/fs_roundtrip.txt"
fi

# ---- Test 1g: Typed low-level SSA fn, specialization_args, bundle, eval, if/while/for/defer, global ----
cat > "$tmp/t_ssa.lemmy" <<'EOF'
packed type Pair {
  a : i32,
  b : i32
}

bundle Buf models (n : Nat) {
  machine (%p : ptr, %n : iptr)
}

global @g_init : i32 const = 10

fn @add_k[1](%x : i32) → (i32) {
e:
  %r = add i32 %x, 1
  ret(%r)
}

fn @add_k[2](%x : i32) → (i32) {
e:
  %r = add i32 %x, 2
  ret(%r)
}

fn @divmod(%a : i32, %b : i32) → (i32, i32) {
e:
  %q = sdiv i32 %a, %b
  %r = srem i32 %a, %b
  ret(%q, %r)
}

fn @branch_ret(%c : i1) → (i32) {
e:
  if %c {
    ret(7)
  } else {
    ret(9)
  }
}

fn @sum_with_forms(%n : i32) → (i32) {
e:
  %acc = alloca i32
  store i32 0, %acc
  %lim = zext i32 %n to iptr
  for %i in 0 .. %lim {
    %cur = load i32, %acc
    %i32 = trunc iptr %i to i32
    %nxt = eval %cur + %i32
    store i32 %nxt, %acc
  }
  %out = load i32, %acc
  ret(%out)
}

export "main" fn @main() → (i32) {
e:
  %pp = alloca Pair
  %pa = fieldptr Pair, %pp, 0
  %pb = fieldptr Pair, %pp, 1
  store i32 3, %pa
  store i32 4, %pb
  %va = load i32, %pa
  %vb = load i32, %pb
  %p_sum = eval %va + %vb
  %gp = addr @g_init
  %g = load i32, %gp
  %a = call @add_k[1](%g)
  %b = call @add_k[2](%a)
  %s = call @sum_with_forms(5)
  %q, %r = call @divmod(23, 5)
  %qr = eval %q + %r
  %fp = addr @add_k[2]
  %ind = call.ind (i32) → (i32) %fp(%qr)
  %br1 = call @branch_ret(true)
  %br2 = call @branch_ret(false)
  %tot0 = eval %b + %s
  %tot1 = eval %tot0 + %p_sum
  %tot2 = eval %tot1 + %ind
  %tot3 = eval %tot2 + %br1
  %tot = eval %tot3 + %br2
  ; 10+1+2 + 10 + 7 + (7+2=9) + 7 + 9 = 55
  %ok = icmp eq i32 %tot, 55
  br %ok, pass, fail
pass:
  ret(0)
fail:
  ret(1)
}
EOF
compile_and_run t_ssa "" 0

# ---- Test 1g2: Adversarial control flow, nested closures+handlers, 2500-bit neg BigInt, structural keys, nested COW ----
cat > "$tmp/t_adv.lemmy" <<'EOF'
enum AdvE { A(x : Int), B(y : Int) }
enum AdvKey { KInt(n : Int), KPair(a : String, b : Int) }
type WeirdRec { length : Int, isEmpty : Bool, bytes : Int }
type Holder { xs : List[Int] }

capability AdvCap {
  fn inc(d : Int) → Int
  fn get() → Int
}
handler @AdvCapH(mut s : Int) for AdvCap {
  fn inc(d : Int) → Int {
    s += d
    s
  }
  fn get() → Int { s }
}

def all_ret_match(e : AdvE) → Int {
  match e {
    A(x) ⇒ return x + 10
    B(y) ⇒ return y + 20
  }
}

def all_ret_if(b : Bool) → Int {
  let _ = if b { return 11 } else { return 22 }
  999
}

def always_break_for() → Int {
  var acc = 0
  for i in 0 .. 5 {
    acc = i + 42
    break
  }
  acc
}

def defer_in_loop(mut log : List[Int]) → Int {
  for i in 0 .. 4 {
    defer { log = log ++ [i * 10] }
    if i == 1 { continue }
    if i == 2 { break }
    log = log ++ [i]
  }
  0
}

def with_break(mut outer : Int) → Int {
  var inner = 100
  with @AdvCapH(mut outer) {
    let _ = AdvCap.inc(1)
    for i in 0 .. 5 {
      with @AdvCapH(mut inner) {
        let _ = AdvCap.inc(10)
        if i == 1 { break }
      }
    }
    AdvCap.inc(2)
  }
}

def make_adder3(a : Int) → (Int → (Int → Int)) {
  fun (b : Int) ⇒ fun (c : Int) ⇒ a + b + c
}

def add2(x : Int, y : Int) → Int { x + y }

def main() → Int {
  if all_ret_match(AdvE.A(5)) ≠ 15 ∨ all_ret_match(AdvE.B(5)) ≠ 25 { return 1 }
  if all_ret_if(true) ≠ 11 ∨ all_ret_if(false) ≠ 22 { return 2 }
  if always_break_for() ≠ 42 { return 3 }
  var log = []
  let _ = defer_in_loop(mut log)
  if log ≠ [0, 0, 10, 20] { return 4 }
  var o = 0
  let wb = with_break(mut o)
  if o ≠ 3 ∨ wb ≠ 3 { return 5 }

  let f3 = make_adder3(100)(20)
  if f3(3) ≠ 123 { return 6 }
  if [1, 2, 3, 4].foldl(add2, 10) ≠ 20 { return 7 }
  var tot = 0
  let ys = with @AdvCapH(mut tot) {
    [1, 2, 3, 4].map(fun (x : Int) ⇒ AdvCap.inc(x))
  }
  if tot ≠ 10 ∨ ys ≠ [1, 3, 6, 10] { return 8 }

  let bigA = Int.shl(1, 2500) + 123456789
  let bigB = Int.shl(1, 1200) + 98765
  let q = bigA / bigB
  let r = bigA mod bigB
  if q * bigB + r ≠ bigA { return 9 }
  if r == 0 ∨ (0 - bigA) / bigB ≠ (0 - q) - 1 ∨ (0 - bigA) mod bigB ≠ bigB - r ∨ (0 - bigA) rem bigB ≠ (0 - r) { return 10 }
  let bor = Int.bor(Int.shl(1, 200), Int.shl(1, 100))
  if Int.shr(bor, 100) ≠ Int.shl(1, 100) + 1 { return 11 }

  let wr = WeirdRec { length := 42, isEmpty := true, bytes := 99 }
  if wr.length ≠ 42 ∨ ¬wr.isEmpty ∨ wr.bytes ≠ 99 { return 12 }
  if "AB".bytes ≠ [65, 66] ∨ ¬[].isEmpty { return 13 }

  let m = Map.insert(Map.insert(Map.empty[AdvKey, Int], AdvKey.KPair("x", 1), 10), AdvKey.KPair("x", 1), 11)
  match Map.lookup(m, AdvKey.KPair("x", 1)) {
    some(v) ⇒ if v ≠ 11 { return 14 }
    none ⇒ return 15
  }
  let s = Set.insert(Set.singleton(bigA), bigB)
  if ¬(bigA ∈ s) ∨ (Int.shl(1, 2500) ∈ s) { return 16 }

  var hs = [Holder { xs := [1, 2] }]
  let snap = hs
  hs[0].xs[1] = 99
  if snap[0].xs[1] ≠ 2 ∨ hs[0].xs[1] ≠ 99 { return 17 }

  ; Huge source literals (>62-bit hex, 40-digit dec, -2^62, -2^63, 129-bit hex)
  if 0x8000000000000000 ≠ Int.shl(1, 63) { return 18 }
  if 0xffffffffffffffff ≠ Int.shl(1, 64) - 1 { return 19 }
  if Int.toString(1234567890123456789012345678901234567890) ≠ "1234567890123456789012345678901234567890" { return 20 }
  if -4611686018427387904 ≠ (0 - Int.shl(1, 62)) { return 21 }
  if -9223372036854775808 ≠ (0 - Int.shl(1, 63)) { return 22 }
  if 0x100000000000000000000000000000001 ≠ Int.shl(1, 128) + 1 { return 23 }
  0
}
EOF
compile_and_run t_adv "" 0

# ---- Test 1g3: High-arity (>32) def/enum/closure/cap calls & Bootstrap-Lemmy parser edge cases ----
cat > "$tmp/t_arity_syntax.lemmy" <<'EOF'
enum BigE {
  Pack(
    f0 : Int, f1 : Int, f2 : Int, f3 : Int, f4 : Int, f5 : Int, f6 : Int, f7 : Int,
    f8 : Int, f9 : Int, f10 : Int, f11 : Int, f12 : Int, f13 : Int, f14 : Int, f15 : Int,
    f16 : Int, f17 : Int, f18 : Int, f19 : Int, f20 : Int, f21 : Int, f22 : Int, f23 : Int,
    f24 : Int, f25 : Int, f26 : Int, f27 : Int, f28 : Int, f29 : Int, f30 : Int, f31 : Int,
    f32 : Int, f33 : Int, f34 : Int, f35 : Int
  )
}

capability BigCap {
  fn sum36(
    a0 : Int, a1 : Int, a2 : Int, a3 : Int, a4 : Int, a5 : Int, a6 : Int, a7 : Int,
    a8 : Int, a9 : Int, a10 : Int, a11 : Int, a12 : Int, a13 : Int, a14 : Int, a15 : Int,
    a16 : Int, a17 : Int, a18 : Int, a19 : Int, a20 : Int, a21 : Int, a22 : Int, a23 : Int,
    a24 : Int, a25 : Int, a26 : Int, a27 : Int, a28 : Int, a29 : Int, a30 : Int, a31 : Int,
    a32 : Int, a33 : Int, a34 : Int, a35 : Int
  ) → Int
}

handler @BigCapH(mut acc : Int) for BigCap {
  fn sum36(
    a0 : Int, a1 : Int, a2 : Int, a3 : Int, a4 : Int, a5 : Int, a6 : Int, a7 : Int,
    a8 : Int, a9 : Int, a10 : Int, a11 : Int, a12 : Int, a13 : Int, a14 : Int, a15 : Int,
    a16 : Int, a17 : Int, a18 : Int, a19 : Int, a20 : Int, a21 : Int, a22 : Int, a23 : Int,
    a24 : Int, a25 : Int, a26 : Int, a27 : Int, a28 : Int, a29 : Int, a30 : Int, a31 : Int,
    a32 : Int, a33 : Int, a34 : Int, a35 : Int
  ) → Int {
    let s = a0+a1+a2+a3+a4+a5+a6+a7+a8+a9+a10+a11+a12+a13+a14+a15+a16+a17+a18+a19+a20+a21+a22+a23+a24+a25+a26+a27+a28+a29+a30+a31+a32+a33+a34+a35
    acc = acc + s
    acc
  }
}

def sum36(
  a0 : Int, a1 : Int, a2 : Int, a3 : Int, a4 : Int, a5 : Int, a6 : Int, a7 : Int,
  a8 : Int, a9 : Int, a10 : Int, a11 : Int, a12 : Int, a13 : Int, a14 : Int, a15 : Int,
  a16 : Int, a17 : Int, a18 : Int, a19 : Int, a20 : Int, a21 : Int, a22 : Int, a23 : Int,
  a24 : Int, a25 : Int, a26 : Int, a27 : Int, a28 : Int, a29 : Int, a30 : Int, a31 : Int,
  a32 : Int, a33 : Int, a34 : Int, a35 : Int
) → Int {
  a0+a1+a2+a3+a4+a5+a6+a7+a8+a9+a10+a11+a12+a13+a14+a15+a16+a17+a18+a19+a20+a21+a22+a23+a24+a25+a26+a27+a28+a29+a30+a31+a32+a33+a34+a35
}

type Dt { packed : Bool }

def else_expr_tail(b : Bool) → Int {
  if b { 10 } else 20
}

def else_expr_let(b : Bool) → Int {
  let x = if b { 10 } else 20 + 5
  x
}

def packed_cond(dt : Dt, packed : Bool) → Int {
  if dt.packed ∧ ¬packed { return 1 }
  if packed { return 2 }
  3
}

def ssa_kw_vars() → Int {
  let br = 10
  let ret = 20
  let jmp = 30
  let store = 40
  let call = 50
  let fnptr = 60
  let (r, br2, dr) = (1, 2, 3)
  var switch = 0
  switch = br + ret + jmp + store + call + fnptr + r + br2 + dr
  switch
}

def main() → Int {
  ; 36-arg def, enum ctor, first-class def closure, lambda closure (>16 args), capability call
  if sum36(1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36) ≠ 666 { return 1 }
  let pk = BigE.Pack(1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36)
  let pe = match pk {
    Pack(p0,p1,p2,p3,p4,p5,p6,p7,p8,p9,p10,p11,p12,p13,p14,p15,p16,p17,p18,p19,p20,p21,p22,p23,p24,p25,p26,p27,p28,p29,p30,p31,p32,p33,p34,p35) ⇒
      p0+p1+p2+p3+p4+p5+p6+p7+p8+p9+p10+p11+p12+p13+p14+p15+p16+p17+p18+p19+p20+p21+p22+p23+p24+p25+p26+p27+p28+p29+p30+p31+p32+p33+p34+p35
  }
  if pe ≠ 666 { return 2 }
  let f36 = sum36
  if f36(1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36) ≠ 666 { return 3 }
  let base = 100
  let c20 = fun (x0:Int,x1:Int,x2:Int,x3:Int,x4:Int,x5:Int,x6:Int,x7:Int,x8:Int,x9:Int,x10:Int,x11:Int,x12:Int,x13:Int,x14:Int,x15:Int,x16:Int,x17:Int,x18:Int,x19:Int) ⇒
    base+x0+x1+x2+x3+x4+x5+x6+x7+x8+x9+x10+x11+x12+x13+x14+x15+x16+x17+x18+x19
  if c20(1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20) ≠ 310 { return 4 }
  var acc = 10
  let cr = with @BigCapH(mut acc) {
    BigCap.sum36(1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36)
  }
  if cr ≠ 676 ∨ acc ≠ 676 { return 5 }

  ; Single-line match arms without commas
  let m1 = match some([1, 2]) { some(xs) ⇒ xs none ⇒ [] }
  let m2 = match none { some(xs) ⇒ xs none ⇒ [9] }
  let m3 = match some(3) { some(f) ⇒ else_expr_tail(f == 3) none ⇒ 0 }
  if m1 ≠ [1, 2] ∨ m2 ≠ [9] ∨ m3 ≠ 10 { return 6 }

  ; if {} else expr, packed before {, SSA keywords as vars
  if else_expr_tail(true) ≠ 10 ∨ else_expr_tail(false) ≠ 20 { return 7 }
  if else_expr_let(true) ≠ 10 ∨ else_expr_let(false) ≠ 25 { return 8 }
  if packed_cond(Dt { packed := true }, false) ≠ 1 { return 9 }
  if packed_cond(Dt { packed := false }, true) ≠ 2 { return 10 }
  if ssa_kw_vars() ≠ 216 { return 11 }
  0
}
EOF
compile_and_run t_arity_syntax "" 0

# ---- Test 1h: 32-bit target emission (--ptr32) & empty --no-auto-main ----
"$tmp/bl_compile" --ptr32 < "$tmp/t_bigint.lemmy" > "$tmp/t_bigint32.core"
test -s "$tmp/t_bigint32.core"
printf '' | "$tmp/bl_compile" --no-auto-main > "$tmp/t_empty.core"
test ! -s "$tmp/t_empty.core"
echo "  PASS: ptr32 emission ($(wc -c < "$tmp/t_bigint32.core") bytes) & empty --no-auto-main"

# ---- Test 1h2: docs/spec/examples/*.lemmy compile to valid .core ----
for ex in docs/spec/examples/*.lemmy; do
  bn=$(basename "$ex" .lemmy)
  "$tmp/bl_compile" < "$ex" > "$tmp/ex_$bn.core"
  ./build/lemmy0-tables "$tmp/ex_$bn.core" -o "$tmp/ex_$bn.c"
  ${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O0 -I. -c "$tmp/ex_$bn.c" -o "$tmp/ex_$bn.o"
  echo "  PASS: $ex -> valid .core + strict C99"
done

# ---- Test 1i: Negative error code & hostile input checks (form=7, lex=1, delim=3, syntax=5) ----
set +e
printf '%s\n' 'form bad_form (x : Expr) : Elab Expr := x' | "$tmp/bl_compile" > /dev/null 2>&1
rc_form=$?
printf '%s\n' 'def f() → Int { "\xZZ" }' | "$tmp/bl_compile" > /dev/null 2>&1
rc_lex=$?
printf '%s\n' 'def f() → Int { (1 + 2 }' | "$tmp/bl_compile" > /dev/null 2>&1
rc_delim=$?
printf '%s\n' 'def = = =' | "$tmp/bl_compile" > /dev/null 2>&1
rc_syn=$?
printf 'def f() → Int { \000 }\n' | "$tmp/bl_compile" > /dev/null 2>&1
rc_nul=$?
set -e
test "$rc_form" -eq 7 || { echo "FAIL: user form expected 7, got $rc_form" >&2; exit 1; }
test "$rc_lex" -eq 1 || { echo "FAIL: bad lex expected 1, got $rc_lex" >&2; exit 1; }
test "$rc_delim" -eq 3 || { echo "FAIL: bad delim expected 3, got $rc_delim" >&2; exit 1; }
test "$rc_syn" -eq 5 || { echo "FAIL: bad syntax expected 5, got $rc_syn" >&2; exit 1; }
test "$rc_nul" -eq 1 || { echo "FAIL: NUL byte expected 1, got $rc_nul" >&2; exit 1; }
echo "  PASS: negative error codes (form=7, lex=1, delim=3, syntax=5, nul=1)"

# ---- Test Suite 2: ALL 8 lemmyi/*.demand files individually + combined execution! ----
echo "[lemmy2-bl] Compiling all 8 lemmyi/*.demand files individually..."
for f in ast layout ops mem step grammar store lemmyi; do
  "$tmp/bl_compile" < "lemmyi/$f.demand" > "$tmp/lemmyi_$f.core"
  ./build/lemmy0-tables "$tmp/lemmyi_$f.core" -o "$tmp/lemmyi_$f.c"
  ${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O0 -I. -c "$tmp/lemmyi_$f.c" -o "$tmp/lemmyi_$f.o"
  echo "  PASS: lemmyi/$f.demand -> valid .core ($(wc -c < "$tmp/lemmyi_$f.core") B) + strict C99"
done

echo "[lemmy2-bl] Compiling & executing ALL 8 lemmyi/*.demand combined..."
cat > "$tmp/lemmyi_e2e.lemmy" <<'EOF'
def main() → Int {
  ; 1. layout.demand: type_size(64, Struct([I32, I64])) == 16
  let sty = CoreType.Struct([
    FieldType { ty := CoreType.I32, align_override := 0 },
    FieldType { ty := CoreType.I64, align_override := 0 }
  ])
  if type_size(64, sty) ≠ 16 { return 1 }

  ; 2. ops.demand: eval_int_bin_scalar(Add, 64, 19, 23) == some(42)
  match eval_int_bin_scalar(IntBinOp.Add, 64, 19, 23) {
    some(v) ⇒ if v ≠ 42 { return 2 }
    none ⇒ return 20
  }

  ; 3. ops.demand IEEE-754 BigInt float arithmetic: 1.5 + 2.25 == 3.75 in f64
  ; 1.5 = 0x3ff8000000000000, 2.25 = 0x4002000000000000, 3.75 = 0x400e000000000000
  let f15 = 0x3ff8000000000000
  let f225 = 0x4002000000000000
  let f375 = 0x400e000000000000
  match fp_fmt_of_bits(64) {
    some(fmt64) ⇒
      if eval_fhw_bin_scalar(fmt64, false, false, 0, FhwBinOp.Add, f15, f225) ≠ f375 { return 3 }
    none ⇒ return 30
  }

  ; 4. grammar.demand: lex_lemmy("def x = 1") succeeds
  match lex_lemmy(String.toBytes("def x = 1")) {
    some(toks) ⇒ if toks.length < 4 { return 4 }
    none ⇒ return 5
  }

  ; 5. store.demand: ingest_items + checkout_items round-trip
  let it = SourceItem {
    file := "a.lemmy",
    ord := 0,
    kind := DeclKind.Def,
    sym_opt := some(.foo),
    id_hash := 123,
    pres_hash := 456,
    sem_bytes := [1, 2],
    pres_bytes := [3, 4]
  }
  let snap = ingest_items([it])
  match checkout_items(snap) {
    some(items) ⇒ if items.length ≠ 1 { return 6 }
    none ⇒ return 7
  }
  0
}
EOF

cat \
  lemmyi/ast.demand \
  lemmyi/layout.demand \
  lemmyi/ops.demand \
  lemmyi/mem.demand \
  lemmyi/step.demand \
  lemmyi/grammar.demand \
  lemmyi/store.demand \
  lemmyi/lemmyi.demand \
  "$tmp/lemmyi_e2e.lemmy" \
  | "$tmp/bl_compile" > "$tmp/lemmyi_all.core"
./build/lemmy0-tables "$tmp/lemmyi_all.core" -o "$tmp/lemmyi_all.c"
${CC:-cc} -std=c99 -pedantic -Wall -Wextra -Werror -O0 "$FS_FLAG" -I. \
  "$tmp/lemmyi_all.c" build/lemmyi_gen.o -o "$tmp/lemmyi_all"
"$tmp/lemmyi_all"
echo "  PASS: ALL 8 lemmyi/*.demand combined compiled & executed cleanly (exit 0)!"

# ---- Test Suite 3: Compile all lemmyc/*.lemmy files individually + combined 19-module lemmyc/main.lemmy ----
if ls lemmyc/*.lemmy > /dev/null 2>&1; then
  echo "[lemmy2-bl] Compiling all lemmyc/*.lemmy modules to valid .core..."
  for lm in lemmyc/*.lemmy; do
    bn=$(basename "$lm" .lemmy)
    "$tmp/bl_compile" < "$lm" > "$tmp/lm_$bn.core"
    ./build/lemmy0-tables "$tmp/lm_$bn.core" -o "$tmp/lm_$bn.c"
    echo "  PASS: $lm -> valid .core ($(wc -c < "$tmp/lm_$bn.core") B)"
  done
  if test -f lemmyc/main.lemmy; then
    echo "[lemmy2-bl] Compiling combined 19-module lemmyc/main.lemmy..."
    : > "$tmp/lemmyc_combined.lemmy"
    for mod in ir opt elf64 backend_x86_64_o0 backend_x86_64 backend_aarch64 backend_spirv backend_wgsl \
               evidence kernel ast lex io parse forms check prover lower_core cli main; do
      sed '/^[[:space:]]*include[[:space:]]*"/d' "lemmyc/$mod.lemmy" >> "$tmp/lemmyc_combined.lemmy"
      printf '\n' >> "$tmp/lemmyc_combined.lemmy"
    done
    "$tmp/bl_compile" < "$tmp/lemmyc_combined.lemmy" > "$tmp/lemmyc_combined.core"
    test -s "$tmp/lemmyc_combined.core"
    echo "  PASS: combined 19-module lemmyc/main.lemmy -> $(wc -c < "$tmp/lemmyc_combined.core") B .core"
  fi
fi

echo "Stage-2 Bootstrap-Lemmy compiler checks passed."
