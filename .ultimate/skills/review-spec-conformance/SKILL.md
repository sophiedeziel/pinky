---
name: review-spec-conformance
description: Use when reviewing TLA+ specs, TLC configurations, exports from Ruby, conformance checks or claims of refinement or equivalence. Check what the model represents and which claims the evidence supports.
---

# Does the model cover the promise?

Read the spec, its imports, configuration and the Ruby entry points together. Check the [RFC index](../../../rfc/README.md)
before treating a design as implemented. The cases below come from the RFC 0016 trials and reviews on #134,
not a requirement to run commands that might not exist.

## Keep a requirement independent

Name the business rule **without copying the guard**. Record which parts a person specified and which came
from the code. Compare against the approved requirements and bounds, not a version the implementation
changed to make itself pass. A refactor should keep these fixed. For a feature, identify the separately
agreed change in behaviour. A clean diff alone doesn't establish who approved it.

Try `Schedule(2), Board(1), ChangeFerry(1)`. The passengers fit; the crew has no seat. The independent
requirement `aboard + 1 <= capacity` catches the change. Keeping capacity 2 is the control. Tightening
the guard alone also needs a rule to justify the new refusal. If a deliberately wrong change passes,
find out whether the call ran, the state was represented and the requirement was checked.

For a proposed export, **check postconditions on the step** ([#152](https://github.com/sophiedeziel/pinky/issues/152)).
Let `Place(units: 1)` store `2` instead of `1`. Trace the bad step and the correct copy in Ruby and the
model. Repeat with `units` supplied by an earlier read. The bad step must remain possible and fail
`after.units == input.units`. Conjoin that equality to `Next` as a guard and the step disappears.
A comment doesn't check it either. If the exporter can't express the check, name the omission and
narrow the claim.

## Match calls, not just final states

Map concrete state to spec state. List the initial states, all exposed writers, outside writers, reads used
by later parts, and what must stay unchanged. For each call, compare these obligations:

| Obligation | Counterexample to try |
|---|---|
| Every mapped start satisfies `Init` | Break a requirement in the initial state, even with no successor. With an empty store, show how a required neighbour can come into existence. |
| Every real step fits `Next` and the branch for **this** operation, id and arguments | `Deposit(1)` credits 2. An existential branch for `Deposit(2)` must not excuse it. Check disabled calls, refusal order and answers separately. |
| Every independently callable writer has a branch | Expose a previously flow-only debit. `(1,0)` is now reachable without the matching credit. Don't add that branch while the debit is private. |
| Parts compose in order within one step | `A /\ B` constrains the same before and after. On a five-seat ferry, boarding 3 then 3 must roll back; 2 then 3 must fill it. Pass intermediate state and read answers. Check each part's rules before continuing. |
| Every successful call is checked | A deposit succeeds but leaves balance unchanged. A stuttering-closed property can miss it. Check per call or record a call marker, not just distinct successor states. |
| The environment admits real atomic changes | A single flow changes two passes from `(1,1)` to `(0,0)`. Two one-record steps reach the same state but falsely satisfy "at most one changes per step". |

Give a cross-module flow one owner and reuse the other module's definitions. Change an imported action
or the configuration without editing the caller: a cached result for the caller must not survive that change.

## Plant a spec that checks less

Each of these was accepted once and should have been refused. Run each beside a right twin, through the code that has
to refuse it:

- **The run, `TLC#check`:** an `Init` that no state satisfies, a `PROPERTY` about a state, `SYMMETRY` with an
  "eventually" rule, a `.class` file beside the spec, a `config:` name that TLC completes with `.cfg` (#209).
  `pass? = true` blocks.
- **The reader:** an `AXIOM` in place of `ASSUME`, or one name defined through two `INSTANCE`s (#213). Reading it
  without a word blocks.
- **The connection:** a flow that leaves out a module which the other spec says it changes (#297). TLC finds nothing
  there, so `Connection#check` has to refuse it.

## Make a clean run meaningful

- Estimate the number of input combinations. Record actual values, depth, state limits and action counts.
  Show a run that reaches the branch. A flow's parts can be proved separately without the flow ever running.
  Try `9, 10, 11` around a threshold of 10; a million states at `1, 2, 999, 1000` may not test it. Check
  intermediate arithmetic for overflow and list any real limits the model omitted.
- Compare blank strings, control characters and a non-BMP character across Ruby, the prover and TLC.
  If their meanings differ, require a supported translation or an explicit gap. For `NotCompared`, name
  the omitted guard or field and affected requirements. A shared guard refusing in one flow isn't proof
  about all uses. An omitted field may make a property design-only; it doesn't excuse a missing part,
  reordered calls or a change to other checked fields.
- Put the first violation at the depth limit, then one step beyond. Check what the report counts.
  Try a fair system that can delay five times and then get stuck. A depth cutoff can hide the infinite
  stuttering suffix. Don't infer liveness from bounded safety; check the full finite graph under the
  stated fairness assumptions or report the result as inconclusive.

State the direction and scope of the claim. Matching one sampled step isn't coverage of all runs.
Refinement requires inclusion of behaviours under the mapping. Two implementations can choose different
behaviours allowed by one nondeterministic spec. For equivalence compare both directions on the same
observations and domain. A bounded search finding no difference establishes only that result within its bounds.

Report the smallest differing trace and the missing obligation. Block a false claim, not an explicitly
limited one. See the [initial review](https://github.com/sophiedeziel/pinky/pull/134#issuecomment-8164139042)
and [second review](https://github.com/sophiedeziel/pinky/pull/134#issuecomment-8165481794) for worked cases.
