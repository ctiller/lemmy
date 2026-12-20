# On GPU targets a float result is neither a function nor an oracle choice

`SPEC.md` §3: "Float instructions are pure functions of their operands and
the target's float mode (§9.1)", and a pure instruction "unfolds" to a
pure-layer term. §9.1: the float mode says "which NaN each operation
returns", but "GPU targets leave it open". §8.3's oracle "supplies every
choice the language leaves open" and its list has no NaN choice; §8.5's
tape does supply "which of several permitted results a GPU returns".

So for `lemmyi` at a GPU target's parameters, `%n = fdiv %z, %z` with
`%z = 0.0` has no stated value: not a function of operands and mode (the
mode leaves it open), not an oracle choice. Two implementers: one fixes
some NaN in `lemmyi` (then the §8.4 theorem fails for a driver that
returns another), one adds an oracle choice (then §3's unfolding is false,
and `%x = fdiv %z, %z`, `%y = fdiv %z, %z` gives `%x = %y` by `rfl`).

§9.4 "NaN bits are not observable" also leaks: a shader stores the NaN as
`f32` to a `Gpu.Storage f32` buffer; the host, a CPU function not subject
to §9.4, loads it as `f32` (same type) and `bitcast`s it.

Options: a GPU float mode fixes a NaN and back ends canonicalise; or NaN
is an oracle choice on GPU targets and float instructions are not
transparent there; or the theorem is stated up to NaN payload, with the
host-side read also restricted.
