# RFC 0030: Fairness is only about a step that Next has

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#444
- **Amends:** RFC 0016 (what the fairness in a spec may be about)
- **History:** draft 2026-12-31 · discussion 2026-12-31

## Summary

A spec may assume fairness only about a step that `Next` has. So the action in each `WF_vars(…)` or `SF_vars(…)` has to be
`Next`, `Operations` or `Environment`, or a conjunction with one of the three as a part, such as `UseReturn(id) /\ Next`.
`pnk spec` refuses any other fairness with exit code 2, the line and a `Next:` step. That holds in `Spec` and in every rule.
Without this, a spec can assume a step that the app doesn't have, and a false "eventually" passes.

## Motivation

RFC 0016 says that `Spec` is `Init /\ [][Next]_vars` "and fairness", and that anything else is exit code 2. It doesn't say
what the fairness may be about. Weak fairness says that a step which stays possible forever has to happen. If that step
isn't a step of `Next`, it can never happen. TLC then drops every run where the step stays possible, and those are often
the runs that break the rule.

The ferry company of RFC 0008 sells passes of 3 rides, and a return trip uses 2. So a pass can stop at 1 ride. The rule
"eventually every pass is used up" is false. The spec below assumes a step of one ride, which the app doesn't have:

```tla
UseReturn(id) ==
  /\ too_few:: pass[id].rides_left >= 2
  /\ pass' = [pass EXCEPT ![id].rides_left = @ - 2]

Operations == \E id \in PassIds : UseReturn(id)
Environment == FALSE
Next == Operations \/ Environment

Spec == Init /\ [][Next]_vars
          /\ \A id \in PassIds : WF_vars(pass[id].rides_left > 0 /\ pass' = [pass EXCEPT ![id].rides_left = @ - 1])

UsedUp == <>(\A id \in PassIds : pass[id].rides_left = 0)
```

Left out above are the module's header, `CONSTANTS PassIds`, `VARIABLES pass`, `vars == <<pass>>` and
`Init == pass = [id \in PassIds |-> [rides_left |-> 3]]`. TLC 1.8.0 says "No error has been found", with `PassIds = {1, 2}`.
Pinky's spec reader, on `main` at `6f75cfd`, accepts it. Two app leads found this gap while they tried the reader. The other
form they found has the fairness on a named action that `Next` never runs.

The same gap is in a rule. Here `Spec` has no fairness, and the rule assumes it:

```tla
UsedUp == (\A id \in PassIds : WF_vars(pass[id].rides_left > 0 /\ pass' = [pass EXCEPT ![id].rides_left = @ - 1]))
            => <>(\A id \in PassIds : pass[id].rides_left = 0)
```

TLC finds no error there either, and Pinky's reader accepts it.

## Scope

**In scope:** which fairness a spec may write, in `Spec` and in its rules, and what `pnk spec` does with the rest.

**Out of scope:**
- **Whether the app's code is fair.** Conformance doesn't compare fairness with the code (RFC 0016), and this RFC keeps
  that. A rule about "eventually" stays "design only".
- **Any other subaction of `Next`.** A branch named by itself, such as `WF_vars(UseReturn(id))`, is one too. But Pinky would
  have to show that the branch has no condition around it, and that its values come from the same set. Writing `/\ Next` is
  one more part, and always right.

**Follow up:** None.

## Design

### Example

The person who wrote the spec above runs `pnk spec Passes`. This is what it will say. It isn't built yet (2026-12-31):

```text
Passes.tla:19: the fairness is about a step that Next may not have, so a false "eventually" could hold.
Next: write the step with /\ Next, as in WF_vars(… /\ Next), or use Next, Operations or Environment alone.
```

The exit code is 2, and TLC doesn't run. They follow the `Next:` line:

```tla
Spec == Init /\ [][Next]_vars
          /\ \A id \in PassIds : WF_vars(pass[id].rides_left > 0 /\ pass' = [pass EXCEPT ![id].rides_left = @ - 1] /\ Next)
```

TLC now finds `UsedUp` broken, with the run where a pass stops at 1 ride. That is the truth. The mistake most likely next is
to assume a step that the app has, but by name: `WF_vars(UseReturn(id))`. It gets the same message. With `/\ Next`, TLC
finds the same broken run.

*`pnk spec` refuses fairness about another step before TLC runs.*

```mermaid
sequenceDiagram
  actor Person
  participant Pnk as pnk spec
  participant TLC
  Person->>Pnk: pnk spec Passes
  Pnk->>Pnk: reads each WF_vars(…) and SF_vars(…)
  alt the step may not be a step of Next
    Pnk-->>Person: the line and the Next: step, and exit code 2
  else every step is one of Next
    Pnk->>TLC: Spec and the rules
    TLC-->>Pnk: each rule holds, or the run that breaks it
    Pnk-->>Person: the answer, and exit code 0 or 1
  end
```

### The rule

**Each `WF_v(A)` and `SF_v(A)` in the spec, or in its requirements, is about a step of `Next`.** `A` is accepted when it
is one of these:

| `A` | Accepted | Why |
|---|---|---|
| `Next`, `Operations` or `Environment` of this spec | yes | `Next` is exactly `Operations \/ Environment` (RFC 0016) |
| a conjunction with one of those three as a part, at any depth of `/\`: `UseReturn(id) /\ Next` | yes | each of its steps is a step of `Next` |
| a definition whose body is one of the two above, such as `Fair(id) == UseReturn(id) /\ Next` | yes | the same |
| a branch by name, `UseReturn(id)` | no: exit code 2 | a condition around it, or another set for `id`, makes it a step that `Next` doesn't have |
| an action written on the spot, without `Next` | no: exit code 2 | the case in Motivation |
| another module's `Next`, as in `Other!Next`, or a `Next` in a `LET` | no: exit code 2 | it isn't this spec's |
| any fairness in the requirements file | no: exit code 2, with "Next: move the fairness to Spec." | the requirements can't name `Next`, and say what must be true, never how (RFC 0016) |

- **`v` can be any list of variables.** A step that changes `v` changes `vars` too, so it stays a step of `Next`.
- **In `Spec`, `\A` and `/\` around the fairness are accepted, as today.** Any other form there is exit code 2, as
  today. In a rule, fairness can stand anywhere, as in the second case of Motivation.
- **Fairness that is never possible isn't refused.** An action that `Next` never allows, joined with `/\ Next`, can never
  happen, so its fairness assumes nothing. TLC then finds the rule broken, if it is.
- **The message ends with the `Next:` line of the example** in the spec itself. Following it never hides a broken
  rule: the conjunction can only assume less.

### New names

| Name | Meaning | Source |
|---|---|---|
| **a step of `Next`** | a step that `Next` allows | Lamport's *subaction* (*Specifying Systems*, §8.9.2, p. 111). The RFC uses plain words, and the source term in Grounding. |

### What it costs

- **One more part to write.** A spec that names a branch, `WF_vars(UseReturn(id))`, has to write `UseReturn(id) /\ Next`.
  TLC's answer is the same when the branch is a step of `Next`.
- **It narrows what a spec may say.** A spec that assumes a step that `Next` lacks, on purpose, can't be checked. Lamport
  calls such specs rare, and usually a mistake.

## Contract changes

- `pnk spec`: refuses fairness about a step that may not be a step of `Next`, with exit code 2 — a false "eventually" could
  pass. *Breaking* for a spec written so today. No release has `pnk spec` yet.

## Rule changes

Added: when `pnk spec` finds that a rule about "eventually" holds, it holds under fairness about steps of `Next` only. The
fairness itself stays an assumption of the design, and isn't compared with the code.

## Migration path

A spec that is refused adds `/\ Next` to each action that the message names. No codemod: no app has a spec under `pnk spec`
yet.

## Prior art

- **TLC** checks any fairness, and doesn't warn. The two cases in Motivation were run with the TLC that comes with Pinky,
  1.8.0, with `PassIds = {1, 2}` and `CHECK_DEADLOCK FALSE`. Both cases of Alternative 2 were run the same way, and passed
  falsely. Every corrected form in this RFC found the rule broken.
- **Pinky's spec reader** names this gap in a comment, at `6f75cfd`, and checks only the form of the fairness.

## Grounding

- **Lamport, *Specifying Systems*, §8.9.2 "Machine Closure", pp. 111–112.** "A is a subaction of Next iff every A step is a
  Next step." A spec is machine closed when its fairness constrains neither where it starts nor which steps may occur.
  "We seldom want to write a specification that isn't machine closed. If we do write one, it's usually by mistake." It is
  guaranteed when every fairness is about a subaction of `Next`, also under `\A` (p. 112, note 8). This RFC turns that
  guarantee into a rule that a reader can check by the form alone.
- **Departure:** Lamport's guarantee holds for any subaction, such as a branch by name that is one. Pinky accepts only
  the forms that are subactions whatever the rest of the action says, so that it never has to compare two actions.

## Alternatives

1. **Do nothing.** The gap stays, and a false "eventually" can pass, with exit code 0.
2. **Accept `Next`, `Operations`, `Environment`, or any action that one of their branches calls.** That was the first
   direction proposed. TLC shows that it lets a false "eventually" pass. In a spec where `pass` counts down from 3 and the
   rule is `<>(pass = 0)`, two cases pass: `WF_vars(Less)`, where the branch is `pass > 1 /\ Less`, and `WF_vars(Take(1))`,
   where the branch is `\E n \in {2} : Take(n)`.
3. **Also accept a branch by name,** when Pinky shows that it has no condition around it and takes its values from the
   same set. Shorter specs, but more rules to get right and to explain. It can be added later, compatibly.
4. **Check with TLC that each `A` is a subaction,** by the weaker definition of p. 111, note 6. It would accept every
   subaction. But it adds a run for each fairness, and its answer covers only the values of the `.cfg`. A form that is
   right whatever the values needs neither.
5. **Refuse all fairness.** Then no rule about "eventually" could ever hold, since a run can stop.

## Unresolved questions

None.

## Discussion

None yet.
