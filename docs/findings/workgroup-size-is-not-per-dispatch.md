# The binding-times table makes workgroup size a per-dispatch value

`docs/SPEC.md` §9.5, Binding times: "per dispatch | buffers, uniforms, push
constants, workgroup size | capabilities, bound by handlers at `lower`,
supplied by the host at `dispatch`".

The same section binds it at `lower`: `Gpu.Workgroup   workgroup size
@workgroup(x, y, z)`. §9.2's example is `lower @saxpy handle
Gpu.Workgroup by @wg64 to SpirV`, and a `lower` handler has "no run-time
arguments". So the size is fixed in the module: the table's first row,
not its second.

The targets side with §9.2. Seen for this review: a WGSL compiler's
validation rule that a `@workgroup_size` value must be a constant or
override expression, so it is fixed no later than pipeline creation.
(The SPIR-V side was not looked up.) What a host supplies per dispatch
is the number of workgroups, which the specification never mentions,
though `dispatch`'s proof that the buffers split "into one `Slot id` per
invocation" depends on it.

Evidence: two implementers of `dispatch`. One takes a workgroup size,
which the module has already fixed; one takes nothing, and the set of
invocation ids the split is proved over is undetermined.

Fix when clear: move workgroup size to the `lower` row; say what
`dispatch` takes and how the set of invocation ids follows from it and
the size.
