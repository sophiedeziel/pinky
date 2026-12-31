# RFC 0030: Fairness is only about a step that Next has

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#444
- **Amends:** RFC 0016 (what the fairness in a spec may be about, and what a rule about a run may assume)
- **History:** draft 2026-12-31 · discussion 2026-12-31 (revised 2026-12-31, after the first review)

## Summary

A spec may assume fairness only in `Spec`, and only about a step that `Next` has. The action in each `WF_vars(…)` or
`SF_vars(…)` has to be `Next`, `Operations` or `Environment`, or a conjunction with one of them, such as
`UseReturn(id) /\ Next`. A rule assumes nothing: each `<>` and each `[][…]_v` in it stands under `/\` and `\A` only.
`pnk spec` refuses anything else with exit code 2, the line and a `Next:` step. Without this, a spec can assume a step that
the app doesn't have, or a rule can assume that a run never stops, and a false "eventually" passes.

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

**A rule can assume the same thing itself.** Here `Spec` has no fairness, and the rule assumes it:

```tla
UsedUp == (\A id \in PassIds : WF_vars(pass[id].rides_left > 0 /\ pass' = [pass EXCEPT ![id].rides_left = @ - 1]))
            => <>(\A id \in PassIds : pass[id].rides_left = 0)
```

TLC finds no error there either, and Pinky's reader accepts it. **The assumption needs no fairness at all.** In both of
these rules, the assumption holds in no run that breaks the rule. So the rule is vacuous: it passes because it checked
nothing (RFC 0007).

| Rule | `Spec` | TLC | Pinky's reader at `6f75cfd` |
|---|---|---|---|
| `(~<>[][FALSE]_vars) => <>(pass = 0)`: "if the run never stops" | no fairness | no error | accepts it |
| `~<>(pass = 1) => <>(pass = 0)`: "if the pass never has 1 ride" | `WF_vars(Next)` | no error | accepts it |
| `<>(pass = 0)`, the rule itself, in both | either | broken | accepts it |

Here `pass` counts down from 3 by `Wait == pass > 1 /\ pass' = pass - 1`, the only branch. Fairness written out by hand,
`([]<>(~ENABLED <<Zero>>_vars) \/ []<><<Zero>>_vars) => …`, also gives no error in TLC. Pinky's reader refuses that one
already: `[]` stands before something other than `[A]_v`, and RFC 0016 doesn't read `ENABLED` or `<<A>>_v`.

## Scope

**In scope:** what fairness a spec may write, where, and what a rule about a run may assume; what `pnk spec` does with the
rest.

**Out of scope:**
- **Whether the app's code is fair.** Conformance doesn't compare fairness with the code (RFC 0016), and this RFC keeps
  that. A rule about "eventually" stays "design only".
- **Any other subaction of `Next`.** A branch named by itself, such as `WF_vars(UseReturn(id))`, is one too. But Pinky would
  have to show that the branch has no condition around it, and that its values come from the same set. Writing `/\ Next` is
  one more part, and always right.
- **A rule about a state that is true whatever the state.** It is vacuous, and RFC 0007 says how that is found. This RFC
  doesn't change it.

**Follow up:** None.

## Design

### Example

The person who wrote the first spec above runs `pnk spec Passes`. This is what it will say. It isn't built yet (2026-12-31):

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

A rule that assumes something gets this message, for the second spec of Motivation:

```text
Passes.tla:20: UsedUp assumes something of the run, so it could hold with nothing checked.
Next: write it as <>(…), with /\ and \A around it only; put the fairness in Spec.
```

*`pnk spec` refuses an assumption before TLC runs.*

```mermaid
sequenceDiagram
  actor Person
  participant Pnk as pnk spec
  participant TLC
  Person->>Pnk: pnk spec Passes
  Pnk->>Pnk: reads Spec's fairness, and each rule about a run
  alt a step that Next may not have, or a rule that assumes something
    Pnk-->>Person: the line and the Next: step, and exit code 2
  else neither
    Pnk->>TLC: Spec and the rules
    TLC-->>Pnk: each rule holds, or the run that breaks it
    Pnk-->>Person: the answer, and exit code 0 or 1
  end
```

### Fairness

**Fairness stands in `Spec` only.** RFC 0016 already says that `Spec` is `Init /\ [][Next]_vars` and fairness, with `/\` and
`\A` around each `WF_v(A)` and `SF_v(A)`. **`A` is about a step of `Next`** when it is one of these:

| `A` | Accepted | Why |
|---|---|---|
| `Next`, `Operations` or `Environment` of this spec, by its name | yes | `Next` is exactly `Operations \/ Environment` (RFC 0016) |
| a conjunction with one of those names as a part, with only `/\` on the way: `UseReturn(id) /\ Next` | yes | each of its steps is a step of `Next` |
| a definition whose body is one of the two above, such as `Fair(id) == UseReturn(id) /\ Next` | yes | the same |
| `\/`, `\E`, `IF`, `CASE`, `LET`, `~`, `ENABLED` or `[…]_v` between the top of `A` and the name: `B \/ (C /\ Next)` | no: exit code 2 | `B` alone is a step, as in Motivation |
| a parameter that stands for `Next`: `Fair(N) == C /\ N`, used as `Fair(Next)` | no: exit code 2 | the name has to be written in the body |
| a branch by name, `UseReturn(id)` | no: exit code 2 | a condition around it, or another set for `id`, makes it a step that `Next` doesn't have |
| an action written on the spot, without `Next` | no: exit code 2 | the case in Motivation |
| another module's `Next`, as in `Other!Next`, or a `Next` defined in a `LET` | no: exit code 2 | it isn't this spec's |

- **`v` can be anything.** `<<A>>_v` is `A /\ v' # v`, so each such step is a step of `A`, and so of `Next`. With a `v`
  that no step changes, the step is never possible, and the fairness assumes nothing.
- **Fairness that is never possible isn't refused.** An action that `Next` never allows, joined with `/\ Next`, can never
  happen, so its fairness assumes nothing. TLC then finds the rule broken, if it is.
- **Following the `Next:` line never hides a broken rule:** the conjunction can only assume less.

### A rule about a run assumes nothing

**In a rule, each `<>` and each `[][…]_v` stands under `/\` and `\A` only,** and what `<>` is about is one state: no `<>`,
`[]` or `'` in it. A rule is then a list of things that must happen, or of steps that are allowed, and never "if …, then
…". `WF` and `SF` don't stand in a rule. Anything else is exit code 2, with the message of the example.

| Rule | Accepted |
|---|---|
| `<>(pass = 0)`, `\A id \in PassIds : <>(…)`, `<>(…) /\ <>(…)` | yes |
| `[][pass' <= pass]_pass`, a rule about a step (RFC 0016) | yes |
| `<>A \/ <>B` | no: write `<>(A \/ B)`, which means the same |
| `~<>(pass = 1) => <>(pass = 0)`, `(~<>[][FALSE]_vars) => …` | no: the cases in Motivation |
| `WF_vars(…) => <>(…)`, in a rule | no: put the fairness in `Spec` |

**The check follows every definition that `Spec` or a rule calls,** with its arguments in place, the definitions in its
`LET`s, and a definition of another module through `INSTANCE`, such as `Other!Live`. The requirements file can't call a
definition of the spec, since the spec uses it, and not the other way round. So fairness never comes from there.

### New names

| Name | Meaning | Source |
|---|---|---|
| **a step of `Next`** | a step that `Next` allows | Lamport's *subaction* (*Specifying Systems*, §8.9.2, p. 111). The RFC uses plain words, and the source term in Grounding. |

### What it costs

- **One more part to write.** A spec that names a branch, `WF_vars(UseReturn(id))`, has to write `UseReturn(id) /\ Next`.
  TLC's answer is the same when the branch is a step of `Next`.
- **One fairness for all the rules.** A rule can't assume a fairness of its own, as `WF_vars(…) => <>(…)` could. Each rule
  gets the fairness of `Spec`, as RFC 0016 has it.
- **It narrows what a spec may say.** "If it starts at 3, then eventually 0" has to be written without the "if". A spec
  that assumes a step that `Next` lacks, on purpose, can't be checked. Lamport calls such specs rare, and usually a mistake.

## Contract changes

- `pnk spec`: refuses fairness about a step that may not be a step of `Next`, and fairness outside `Spec`, with exit code 2 —
  a false "eventually" could pass. *Breaking* for a spec written so today. No release has `pnk spec` yet.
- `pnk spec`: refuses a rule where a `<>` or a `[][…]_v` stands under anything but `/\` and `\A`, with exit code 2 — the
  same reason. *Breaking* in the same way.

## Rule changes

Added: when `pnk spec` finds that a rule about "eventually" holds, it holds in every run of `Spec`, with no other assumption,
under fairness about steps of `Next` only. The fairness itself stays an assumption of the design, and isn't compared with
the code.

## Migration path

A spec that is refused adds `/\ Next` to each action that the message names, and moves the fairness of a rule to `Spec`. No
codemod: no app has a spec under `pnk spec` yet.

## Prior art

- **TLC** checks any fairness and any rule, and doesn't warn. Each case in this RFC was run with the TLC that comes with
  Pinky, 1.8.0, with `CHECK_DEADLOCK FALSE`, and `PassIds = {1, 2}` for the ferry. Both cases of Alternative 2 and the
  case of Alternative 6 passed falsely too. Every corrected form found the rule broken.
- **Pinky's spec reader** names the gap of fairness in a comment, at `6f75cfd`, and checks only the form of the fairness.

## Grounding

- **Lamport, *Specifying Systems*, §8.9.2 "Machine Closure", pp. 111–112.** "A is a subaction of Next iff every A step is a
  Next step." A spec is machine closed when its fairness constrains neither where it starts nor which steps may occur.
  "We seldom want to write a specification that isn't machine closed. If we do write one, it's usually by mistake." It is
  guaranteed when every fairness is about a subaction of `Next`, also under `\A` (p. 112, note 8). He warns that liveness
  written in other ways is "dangerous", since it's "very easy to make a mistake" (p. 113). This RFC turns that guarantee
  into a rule that a reader can check by the form alone.
- **Departure:** Lamport's guarantee holds for any subaction, such as a branch by name that is one. Pinky accepts only
  the forms that are subactions whatever the rest of the action says, so that it never has to compare two actions.

## Alternatives

1. **Do nothing.** The gap stays, and a false "eventually" can pass, with exit code 0.
2. **Accept `Next`, `Operations`, `Environment`, or any action that one of their branches calls.** That was the first
   direction proposed. In a spec where `pass` counts down from 3 and the rule is `<>(pass = 0)`, two cases pass falsely:
   `WF_vars(Less)`, where the branch is `pass > 1 /\ Less`, and `WF_vars(Take(1))`, where the branch is
   `\E n \in {2} : Take(n)`.
3. **Also accept a branch by name,** when Pinky shows that it has no condition around it and takes its values from the
   same set. Shorter specs, but more rules to get right and to explain. It can be added later, compatibly.
4. **Check with TLC that each `A` is a subaction,** by the weaker definition of p. 111, note 6. It would accept every
   subaction. But it adds a run for each fairness, and its answer covers only the values of the `.cfg`. A form that is
   right whatever the values needs neither.
5. **Refuse all fairness.** Then no rule about "eventually" could ever hold, since a run can stop.
6. **In a rule, apply the test of fairness to each action in `ENABLED` and `<<A>>_v`.** Proposed in the first review. It
   isn't enough: `([]<><<Next>>_vars) => <>(pass = 0)` names only `Next`, and TLC finds no error. The assumption is the
   problem, and not the action it names. The reader refuses `ENABLED` and `<<A>>_v` already.
7. **Accept fairness about a step of `Next` on the left of `=>` in a rule,** so that each rule can have its own. Machine
   closure says that such an assumption excludes no run that is cut short. But it is one more form to check, for a need
   that no spec has shown yet. It can be added later, compatibly.

## Unresolved questions

None.

## Discussion

### First round

**A lead's review at `da89084`** asked for changes, with one blocker.

- **Blocker: fairness written out by hand in a rule,** `([]<>(~ENABLED <<Zero>>_vars) \/ []<><<Zero>>_vars) => <>(pass = 0)`,
  gives no error in TLC. The lead proposed to test each action in `ENABLED` and `<<A>>_v`, or to refuse `ENABLED` in rules.
  Pinky's reader refuses this case already. But the same false pass comes with forms that it reads, and with no action at
  all (Motivation). So a rule now assumes nothing, and fairness stands in `Spec` only (Alternatives 6 and 7).
- **Only `/\` between the top of `A` and `Next`.** Taken, with the forms refused on the way (the table of Fairness).
- **A parameter that stands for `Next` doesn't count.** Taken.
- **The reason given for `v`.** Taken: `<<A>>_v` is `A /\ v' # v`.
- **Where the check looks.** Taken: definitions, `LET`s and `INSTANCE`. The requirements file can't call the spec.
