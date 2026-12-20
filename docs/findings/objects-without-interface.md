# The store's rules cover only `fn`; other objects have no stated behaviour

`SPEC.md` §10.1's object table lists pure definitions, statements,
capabilities, `fn`, `handler` and `global`. `place`, `resource`, `form`
and `program` declarations (§4.5, §4.6, §5.4, §6.3) have no identity rule.
Only `fn` and `handler` record an interface hash.

§10.2 and §10.3 are stated in interface hashes: rebinding rewrites
dependents "if the interface hash is unchanged", and the affected set is
"dependents of a name whose interface the commit changes". So for
everything else the rules give no answer. Evidence:

* Agent A commits a theorem using pure `def d`; agent B then commits a new
  body for `d`. B's affected set is empty by the table (only the read row
  has the "transparent" parenthetical), and §10.2 does not say whether
  A's theorem is rewritten to the new `d` (its proof may now fail) or
  left stale.
* A changes `resource Open`'s definition; B changes the body of `@read`,
  which is in its `sealed to` list and unfolds it. Does B's read conflict?
* A capability gains a member: are functions with it in their row
  rewritten or stale?

Options: give every object kind an interface (for transparent ones, the
whole definition) and state §10.2 and the affected set in those terms.
