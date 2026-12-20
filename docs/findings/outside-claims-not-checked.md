# Untested: instruction mappings, `seq_cst`, and three citations

Claims about outside work in `docs/SPEC.md` that this review could not
attack. (Checked against the text of [PS2], and held: capped memory;
Theorems 6.5, 6.7, 6.8 and 6.9 as §7.1 states them; the lock's shape;
the control-dependency condition and conjecture.) Not checked:

* §7.1 Targets: "bare `ldr`/`str` for relaxed, `ldar`/`stlr` for
  acquire/release on ARM; plain moves and a locked or fenced store for
  `seq_cst` on x86". No manual and no text of [IMM] was read. The
  sentence says "proved, not tabulated", and tabulates.
* §7.1: `seq_cst` is "`acq_rel`, and the access is ordered against a
  single global view, as a `fence seq_cst` beside it would". [PS2]
  leaves these out ("We put aside other access modes, fences"); the
  source would be [PS1], read "only as recounted in [PS2]".
* §7.1: "[PS2] allows" promising non-atomic stores. The paper omits
  plain accesses from its presentation.
* §7.1, §8.5: [PARM] "is itself a promising model and is proved there
  equivalent to the architecture's axiomatic model". §12: abstract
  only.
* §9.6: the bootstrap fragment is "the same shape Lean's own compiler
  reduces to ([Beans])". §12: "cited from memory; to be checked".

Each is unsupported until someone reads the source and records what it
says. The CPU NaN rule is filed separately.
