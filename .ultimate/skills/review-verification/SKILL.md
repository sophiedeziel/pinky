---
name: review-verification
description: Use when reviewing Pinky's Ruby transition, symbolic execution, Z3 proof, bounded search, replay, vacuity checks, guarantee levels or verification performance. Look for false proofs, missed runs and false findings.
---

# Did the rule earn its level?

For each affected rule, list creation and every operation that can break it, including flow-only writers.
An invariant needs a proof for every writer, not just the changed one. Follow the same input from ordinary
Ruby through search, proof, replay and the reported level. Start with [RFC 0007](../../../rfc/0007-verification.md)
and [proof_test.rb](../../../pinky-core/test/proof_test.rb).

## Compare the proof with Ruby, even when there's no counterexample

Enumerate a small set of concrete inputs independently. Compare the verdict, events, state after copying
and folding, and each broken rule. Replaying only the failures the solver found can't expose a false proof.

| Change | Try this pair |
|---|---|
| Predicate evaluation (#39) | Return `true` and `false`, then `0`, `-1`, a string and `nil`. Non-booleans are app errors, not truthy passes or ordinary refusals. |
| Symbolic execution (#44, #79) | Compare `5.gcd(x)` at `x = 1` and `5`. Try an unsupported call directly, rescued, in a fiber, in a new thread and via an existing worker. A rescued fallback of `1` is not a proof for both inputs. |
| State construction (#79) | Compare a plain aggregate with one whose copy hook changes a checked value. Read back what production actually kept, not only what `evolve` returned. |
| Text (#121) | Compare fresh and mutated strings with the same bytes. Try invalid bytes, removing a bad byte, and changing a known string before comparing it with an unknown. Check encoding, equality and length against Ruby. |

Unsupported Ruby and a solver that can't decide need different explanations. Neither earns `proved`.
A reachable app exception is an `:error`, not a rule violation or a reason to discard the run. A solver
witness without a run from the empty system is **unconfirmed**. Replay a reported run as plain Ruby and
check the same call and rule fail. Disagreement is a checker fault. Never skip an unknown step to replay or
count the rest (#10).

## Try to earn a pass without doing the work

Use [levels_test.rb](../../../pinky-core/test/levels_test.rb) to vary one assumption at a time:

- Make the only creation refuse. Give an operation no allowed starting status, even without a written
  guard. Put an unsupported invariant before two contradictory ones. Distinguish *shown impossible* from
  *not seen within these bounds*. Neither a vacuous proof nor a search that never exercised the rule counts.
- Break two rules together, reverse them, then declare two rules with the same sentence and block. Follow
  **each declaration** through the report. Make a flow postcondition raise. Check the finding as well as
  the level and `pass?`; a lower accepted level can't excuse a known failure.
- Keep the same guard and refusal code. `reserved >= 0` on a field with `min: 0` can name the limit that
  justifies the refusal. `reserved == reserved` cannot. Remove the limit in the proof obligation: only the
  first stops being universally true. This is the [correction to #126](https://github.com/sophiedeziel/pinky/pull/126#issuecomment-8164607851),
  not the broader exception the first re-review accepted.

## Compare what was actually searched

Record the input values, calls accepted and refused, aggregates per kind, state cap and **last completed**
depth. Compare the short search that supplies proof witnesses with the search used to report levels. A
failure found by either must survive. Check that merging equal states doesn't erase a call or its coverage.

In [#75](https://github.com/sophiedeziel/pinky/pull/75#issuecomment-8052315649), both searches reached 21
states. Only `{0, 1, 2}` exposed the two-copy overload; `{0, 1}` missed it. Plant a defect at a value the
change drops. [RFC 0017](../../../rfc/0017-search-limit-values.md) allows an explicit narrower sample, not
a silent one. More steps don't restore a missing input.

## What does a faster check skip?

- Run Pinky's tests and an unchanged representative app on base and head with the same bounds. As in
  [#131](https://github.com/sophiedeziel/pinky/pull/131), fingerprint every state **in order** with the run
  that reached it, every accepted flow and every finding (kind, message, rule, breaker and run). Compare
  completed depth, coverage, each rule's level and reason, and vacuity findings. Two empty lists of
  findings can hide different searches.
- Vary one input or state field the cache key leaves out. Compare a cache hit with a fresh call. For a
  filter, replay a skipped call and check what went unrecorded. In the [lamp search](../../../pinky-core/test/search_coverage_test.rb),
  `Nap` leaves the lamp `:up`, but the `Napped` transition from `:up` to `:up` still counts towards coverage.
- Measure wall time and peak resident memory (RSS) before and after, both when calls repeat often and
  when they rarely repeat, as in the [dial search](../../../pinky-core/test/search_test.rb). An early
  revision of #131 took one search from about 35 MB to 1.2 GB without speeding it up.
- Repeat a case near the [per-guard time limit](../../../pinky-core/lib/pinky/internal/proof/vacuity.rb)
  on a slower machine or under load. With the same inputs, bounds and settings, does a finding appear
  or disappear, or a rule's level change?

Report the first divergence, the rule, its writers, claimed versus earned level and the smallest witness.
Block an inflated claim or a lost finding, not an honestly reported inability to prove something.
