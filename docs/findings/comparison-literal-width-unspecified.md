# Comparisons without a typed operand have no width rule

`docs/spec/08-codebase-and-bootstrap.md` §8.4 requires nested comparison
expressions; `docs/spec/04-forms.md` §4.3 lowers them to `icmp`.
`docs/spec/01-core.md` §1.3 requires explicit Core operand types and says
surface elaboration infers omitted types from `%name` operands. None specifies
an operand width when both comparison operands contain only numeric literals.

For `if (255 <s 0) { return(42) } else { return(1) }`, the result type is
`i1`, but that does not determine the comparison's operand type. Both `i8`
and `i16` admit the literal 255. An `i8` signed comparison sees -1 and takes
the first arm; an `i16` comparison sees 255 and takes the second.

Specify a default operand type, an explicit way to supply the missing type,
or rejection when context supplies no unique operand type. Typed operands
already provide an unambiguous path and can be implemented independently.
