# GPU NaN payloads are reachable without a `shift` or a scalar `bitcast`

`docs/SPEC.md` §9.4: "The subset keeps a program from telling them apart. A
`bitcast` from a float takes `by pf` … And a location keeps the type it
was bound or allocated with: a `shift` that restates a points-to at
another type is rejected."

Two programs the stated rules accept:

1. Reading memory at another type needs no `shift`. §4.2: a `load T`
   takes `pf : Readable R %p T ?v`, and "An agent that invents a new
   data structure proves new instances". §4.1: `p ↦ T v` is bytes
   "holding `T.encode v`", and reinterpreting "is a lemma about
   `encode`/`decode`".

   ```
   store f32 %nan, %p using %o as %o1
   %b = load i32, %p using %o1 by bits_of
   ```

   with `bits_of : Readable (%p ↦ f32 %nan) %p i32 (bits %nan)`. `%b`
   unfolds to the canonical NaN's bits; the device may hold another
   payload. The theorem "up to NaN payload" compares the integer `%b`
   exactly, so it fails. A `Writable` instance does the same the other
   way round.

2. §3: `bitcast %a to T` asks only "same size". `%s : {f32}` or
   `⟨4 × f32⟩` is not "a float"; whether `bitcast %s to i32` needs the
   proof depends on the reader.

Options for 1: on GPU targets only the library's `Readable` and
`Writable` instances at the location's own type are accepted; or the
rule is stated on the erased access, whose type operand must be the
type the location was bound, allocated or last stored with. For 2: the
proof is required whenever the source type contains a float.
