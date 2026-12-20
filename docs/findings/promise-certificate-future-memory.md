# Promise certification: one checked sequence against all future memories

`SPEC.md` §7.1: a promise is certifiable when "there exists a sequence of
the thread's own steps, oracle choices included, that performs the store.
In `lemmyi` the oracle proposes the promise together with that sequence,
and `step` checks it." Then: the sequence "must succeed not just against
memory as it stands but against memory as other threads might extend it",
with the extensions left to "the published promising semantics" (§11
item 15). The earlier finding on this was deleted with that half open.

The published definition (Kang et al., "A Promising Semantics for
Relaxed-Memory Concurrency", read for this review) is: a
thread configuration is consistent "if, for every future memory
M_future of M, there exist TS′ and M′" reached by the thread's own steps
with no promises outstanding. Two differences from the text:

* The run may differ for each future memory; the text has one sequence.
  A thread that retries a `cmpxchg` needs different step counts against
  different extensions, so one sequence cannot serve.
* Future memories are unboundedly many, so "`step` checks it" is not a
  computation over one proposed sequence. `lemmyi.step` is a total
  function (§8.3); what it evaluates to decide a proposal is unstated.

The paper also forbids "promises over release writes to the same
location" and lets plain writes be promised; the text's "Only relaxed
atomic stores may be promised" is narrower on the second.

Options: the oracle supplies a certificate that is a function from
extensions to runs, checked how; or certification is against a finite
over-approximation of future memory, chosen and justified.
