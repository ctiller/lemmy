# "Demands are contract … reviewed" is not what the rules say

`SPEC.md` §8.6: "**Demands are contract.** Changing one is an interface
change (§10.3), and under the repository's rules it is reviewed; meeting
one is not."

`docs/rules/review.md`: "The contract is `SPEC.md`, `docs/rules/`, and,
once they exist, `lemmyi` … and the acceptance tests. Everything else …
is implementation and needs no review gate". Demands are objects in the
store (§10.1), not in that list, so by the cited rules a demand needs no
review. The rules were changed in this same change and the list was not.

Evidence the sentence cannot hold as written even if the list grew:
§8.6 has the machine fuzzers emit one demand per recorded result
("rec_x86_000417"). Each addition changes the contract; review requires a
fresh reviewer per review, so every recording waits on one.

It is also unclear which repository a language specification means: a
user's codebase is a store with no `docs/rules/`.

Options: the owner adds demands to the contract list in
`docs/rules/review.md`, with an exemption or batch rule for generated
recording demands; or the sentence is removed from the language
specification and review of demands is left to each codebase's policy.
