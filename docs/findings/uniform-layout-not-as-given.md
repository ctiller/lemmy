# "`SpirV` takes the offsets as given" is not what uniform blocks allow

`docs/SPEC.md` §9.5: "Layout is `T`'s own … there is one layout, so the two
sides cannot disagree. `SpirV` takes the offsets as given", for a type
"built from `i32`, `f32` …, vectors, fixed arrays and structs of
these". §2: a struct has "natural alignment".

A SPIR-V module carries explicit offsets, but the environment that runs
it constrains them. The Vulkan specification, "Offset and Stride
Assignment" (read for this review): a member of a `Uniform` `Block`
"must be aligned according to its extended alignment" unless
`uniformBufferStandardLayout` or `scalarBlockLayout` is enabled; an
array or structure's extended alignment is "rounded up to a multiple of
16"; "Any `ArrayStride` … must be a multiple of the alignment".

Evidence: `T = {i32, [3 × f32]}` or `{i32, {i32}}`. `T`'s own layout
puts the second field at offset 4, the array with stride 4. A module
declaring those offsets is invalid as a uniform block on a device
without the features. A back end that pads instead no longer has "one
layout": the host's `T.encode v` is read at the wrong offsets. The
alignment §2 gives a three-lane vector is unstated and decides the same
question.

The `Wgsl` fallback, "declares it as words and unpacks them", is exposed
the same way if words are an array of 32-bit scalars; WGSL's rule for
arrays in uniform buffers was not checked.

Options: a uniform type whose own layout breaks the target's rules is a
type error; or the device features are target options; or the `SpirV`
back end may also declare words and unpack.
