# RFC 0032: Two specs that use each other each have a copy of what they need

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#470
- **Amends:** RFC 0016 (specs that use each other, and a spec that has another module's records without using its spec)
- **History:** draft 2026-12-31 · discussion 2026-12-31 (revised 2026-12-31, after the first review; revised 2027-01-01, after the
  re-review)

## Summary

When two modules use each other, each one's spec has its own copy of what it needs from the other spec. Pinky compares
each copy with the spec it came from, in the names of the spec that has the copy, and with the numbers that the `.cfg`
puts in the place of its limits. The copy of the other module's rules is compared with its invariants, and the values
that a spec tries for the other module's fields with those that the other spec tries. A copy that says something else,
or tries fewer values, is exit code 2. The same holds for any spec that has another module's records and doesn't use
that module's spec, such as one exported before the other: it is accepted when its copies agree, and the other
module's own calls are then one action, `Neighbours_change`. Outside a circle, the export uses the other spec when it
exists and Pinky can connect it (#186). This RFC records what is built, and why; comparing the values tried is built by
#521.

## Motivation

RFC 0016 says, of two specs that use each other: "then one of them writes the parts it needs". Which one? If it is the
one exported first, the result depends on the order of export. The spec that uses the other one would also be checked
through that one's copy of its own parts. And RFC 0016 says nothing of a spec that has another module's records without
using its spec. That happens when the spec was exported before the other one existed. Pinky refused it with "write
INSTANCE". In a circle, that advice can't be followed, since TLA+ refuses it: SANY stops with "Circular dependency among
.tla files".

In the four apps, exported in two orders each, 13 exports of one app said `NOT CONNECTED` because of this, and 3 of
another app did.

## Scope

**In scope:**
- what each spec in a circle of modules writes;
- how Pinky compares a copy with its original, and which `.cfg` counts for a limit;
- a spec that has another module's records without using its spec, in a circle or not, and what it says of that
  module's own calls.

**Out of scope:**
- **Conformance of a spec that uses another module's spec:** RFC 0016 decides it, and this RFC doesn't change it.
- **A copy that the export keeps up to date.** The export writes a spec once (RFC 0016). A copy is written by the
  export, and after that by a person.

**Follow up:** comparing the values that a spec tries for another module's fields with those that the other spec tries
(#521), which this RFC decides and `main` doesn't do yet.

## Design

### Example

A ferry company's ticket desk and its passes use each other. `Desk::Sell` sells a pass, and `Passes::OpenDesk` uses a
ride to open a till. Someone exports both:

```sh
pnk export tla Desk::Till
pnk export tla Passes::Pass
```

Neither spec uses the other. The top of the second one says why:

```tla
\* Passes and Desk use each other, and TLA+ lets no two files use each other. So this file doesn't use spec/Desk.tla: it has its own copy of what it needs from there, and Pinky compares each copy with spec/Desk.tla.
\*
\* What else other modules do to Desk::Till is replaced by Neighbours_change.
```

`spec/Desk.tla` has a copy of the part of `Passes` that its flows use:

```tla
Passes_UseRide_allowed(before, pass_id) ==
  /\ not_found:: pass_id \in DOMAIN before
  \* the pass has a ride
  /\ no_rides:: before[pass_id].rides > 0
```

`spec/Passes.tla` has the original, `UseRide_allowed`, and copies of `Desk_OpenTill_after` and the others it needs.

**The likely mistake** is to change one side only. Say that someone loosens the copy in `Desk.tla` to `rides >= 0`.
`pnk spec Desk` and `pnk spec Passes` both stop with exit code 2:

```text
The specs connect in another way than Pinky works out:
  spec/Desk.tla:45: Passes_UseRide_allowed is a copy of Passes!UseRide_allowed, and says something else than Passes.tla: make the two the same.
Next: correct these lines, then run this again.
```

Both outputs come from the app of Pinky's test for circles (`pinky-tla/test/export_circles_test.rb`), with a throwaway
test beside it that printed them, on `main` at `81cbd69`. The folder in front of `spec/` is left out.

*Each spec is read alone, and Pinky reads the other one beside it to compare the copies.*

```mermaid
sequenceDiagram
  actor Person
  participant Pnk as pnk spec
  participant Desk as spec/Desk.tla
  participant Passes as spec/Passes.tla
  Person->>Pnk: pnk spec Desk
  Pnk->>Desk: read it, and its .cfg
  Pnk->>Passes: read it apart, and its .cfg, since Desk doesn't use it
  Pnk->>Pnk: compare each Passes_… copy with its original, in Desk's names
  Pnk-->>Person: exit code 2 with each line that differs, or TLC runs
```

### The rules

- **Each spec in a circle writes what it needs from the others.** A circle is two or more modules that use each other,
  directly or not. The spec of each one uses none of the others' specs. It writes their parts itself, as for a module
  without a spec (RFC 0016, "At the boundary"). So neither spec depends on the order of export. This replaces "one of
  them writes the parts it needs" in RFC 0016.
- **A copy is a definition named after another module,** such as `Passes_UseRide_allowed` in `Desk`, when this spec
  doesn't use that module's spec. Its original is `UseRide_allowed` in `Passes.tla`.
- **A copy says what its original says, in the same names.** Pinky writes both out as if `Desk` used `Passes`. The
  names that each one takes for its values may differ. Ids that `Desk` has no name for count among its `OtherKinds`, as
  `INSTANCE` would give them.
- **A limit gets the same number from the `.cfg` that counts.** For a spec that the checked one uses, that is the
  checked spec's `.cfg`. For a spec read apart, it is its own `.cfg`.
- **Both sides are compared.** The spec that isn't used is read apart, and its copies of the checked spec are compared
  too, since either side can change.
- **A part without an original is refused:** a copy `Passes_Ghost_allowed` when `Passes.tla` has no `Ghost_allowed`.
  Any other definition without an original is the spec's own.
- **The copy of the other module's rules is compared too.** `Passes_Pass_rules` in `Desk` says what a pass has to
  keep, and `Neighbours_change` keeps it. It has to say what the invariants of `Passes.tla` say about one pass. A
  difference is exit code 2, as for every other copy. Without this, a copy that stays at `rides <= 3` after `Passes`
  allows 5 makes `Neighbours_change` narrower than the app, and a rule of `Desk` can pass falsely. This is built (#471,
  #480).
- **The values tried for the other module's fields are compared too.** They are the other thing that bounds
  `Neighbours_change`. In `Desk`, `Passes_Pass_any == [rides: Passes_Pass_rides]`, and the `.cfg` gives
  `Passes_Pass_rides` the values to try, as a set or as `Passes_Pass_rides_tried`. These values have to include each
  value that the other spec tries for that field: each value of its `.cfg` for an input that its actions put into the
  field, as it is or added to it, and each value that its actions write there, such as 1 ride for a new pass. A spec
  that tries fewer is exit code 2. The message names the field, the values of each side, and those missing. A field
  whose values in the other spec Pinky can't work out is refused too, and the message says so. Trying more is allowed.
  This isn't built yet (2027-01-01): `main` skips each `…_tried` as the spec's own, so a copy with `rides` in
  `{-1, 0, 1, 2}` hides the passes of 3 rides and more that `Passes.tla` reaches with `TopUp_rides` up to 50001, and a
  rule that the app breaks passes in `Desk`. Issue #521 builds it. The export writes these values into the copy when the
  other spec exists.
- **These aren't copies:** an action, such as a flow of the other module or half of one, which RFC 0016 judges as
  actions; the values that a spec tries for its own inputs and fields, which are its own as its `.cfg` is; and a
  definition in a spec that uses the other module's spec, which takes its parts from there.
- **Outside a circle, the export uses the other spec when it exists and Pinky can connect it (#186),** with `INSTANCE`
  and its real actions (RFC 0016). Copies outside a circle come from a spec exported before the other one, and from a
  spec that Pinky can't connect to the other one yet, such as one with a flow that touches nothing of its own module.
  The export then says `NOT CONNECTED` at the top of the file.
- **A spec that has another module's records and doesn't use its spec is accepted** when its copies agree, also outside
  a circle. What the other module's own calls do to those records is `Neighbours_change`, as for a module without a
  spec (RFC 0016).
- **The export compares before it writes.** When a copy it would write differs from the other spec, it stops with exit
  code 2: "Desk can't be exported, since a copy of what one spec says, in another one, says something else: …", and
  "Next: make the spec and the code say the same, then export again."

## What it costs

- **A rule of one module is written twice.** Whoever changes it changes both files. `pnk spec` refuses until they agree.
- **`Neighbours_change` allows more than the other spec does.** It lets the other module's records change to anything
  that keeps their rules, whose copy is compared with the other spec. A check can then find a rule broken that the whole app keeps. RFC 0016 says the same of a
  module without a spec, and a person then writes the real actions. It also costs states: on one app's spec, changing
  several records at once generated 29% more states than one at a time (RFC 0016).
- **The values tried for the other module's fields can't be fewer than that spec tries.** A person who lowers them to
  make TLC finish sooner lowers them in both specs. Trying them all costs states: each value more is one more record
  that `Neighbours_change` can make.
- **`Neighbours_change` tries single values, not what several steps reach.** `Passes.tla` reaches 3 rides from 1 and
  then 2, and `Desk` tries 3 only if 3 is among the values that `Passes.tla` tries. A rule that breaks only at such a
  value is found in the other module's own spec, and not in this one.
- **Outside a circle, copies check less than `INSTANCE`.** A spec exported before the other one keeps
  `Neighbours_change` in place of the other module's real actions. Exporting it again with `--to` gives the `INSTANCE`,
  and a person copies it in (RFC 0016).

## Contract changes

None. No contract file changes. `pnk spec` and `pnk export tla` refuse a copy that differs, with exit code 2: compatible,
since RFC 0016 already says "Every copy is compared with the operation, so it can't drift".

## Rule changes

- **Added:** a copy is compared with the other spec, and with its limits in the `.cfg`. The copy of the other module's
  rules is compared with its invariants (#471). The values tried for the other module's fields include those that the
  other spec tries (#521).
- **Changed:** a spec with another module's records and no `INSTANCE` of its spec was refused. It is now accepted when
  its copies agree, and that module's other calls are `Neighbours_change`, which is looser than its spec.

## Migration path

Nothing to do. A spec that said `NOT CONNECTED` can be exported again into another folder, with `--to`, and the parts
that are new copied in (RFC 0016).

## Prior art

- **SANY,** TLA+'s parser, refuses a module that reaches itself by `EXTENDS` or `INSTANCE`: "Circular dependency among
  .tla files" (`tla2sany/modanalyzer/SpecObj.java` in the `tlaplus` repository, read 2026-12-31).
- **GHC's `.hs-boot` files** let two Haskell modules import each other. A person writes a copy of what one module
  offers, and when that module is compiled, "the two are compared, and an error is reported if the two are
  inconsistent" (GHC User's Guide, "How to compile mutually recursive modules", read 2026-12-31). Here there are two
  copies, one in each spec, and Pinky compares both.

## Grounding

- **Evans, *Domain-Driven Design*, Shared Kernel.** Two bounded contexts share a small part of their model, and neither
  changes it without the other. **Departure:** here the shared part is written twice, since TLA+ allows no cycle, and
  Pinky's comparison replaces the agreement between teams.
- **Lamport, *Specifying Systems*, on composition,** as in RFC 0016: each spec is its initial states and its next-state
  relation. The other module's calls are part of that relation, so they are in each spec, as copies or as
  `Neighbours_change`.

## Alternatives

1. **Do nothing: one spec writes, the other uses it.** In a circle, the result depends on the order of export, and the
   spec that uses the other is checked through a copy of its own parts. **Outside a circle, `INSTANCE` is stronger:** the
   real actions of the other module, no `Neighbours_change`, no extra states, and its rules from its own spec. So the
   export uses it there whenever the other spec exists. Copies are only for a circle, where TLA+ allows nothing else,
   and for a spec written first.
2. **A third file with the shared parts, used by both.** TLA+ allows it. But those parts belong to neither module, and a
   file appears that no export and no person wrote for a module.
3. **Refuse circles,** as before. The 13 exports of Motivation would stay `NOT CONNECTED`.
4. **One spec for both modules.** No copies. But the spec crosses a module's boundary, which RFC 0016 avoids.
5. **Require `INSTANCE` whenever the other spec exists.** That is the earlier refusal. It can't be met in a circle.
   Outside one, it is stronger, as in alternative 1, but it refuses a spec written first until it is exported again.
   Accepting it, with its copies compared, keeps that spec usable, and `--to` gives the stronger form.

## Unresolved questions

None.

## Discussion

- **The copy of the rules could be narrower than the other spec** (first review, blocker). A stale or hand-edited
  `Passes_Pass_rules` would make `Neighbours_change` allow fewer records than the app has, so a rule could pass falsely.
  The RFC now says that this copy is compared with the other spec's invariants, and #471 builds it.
- **Outside a circle, `INSTANCE` is stronger** (first review). Alternatives 1 and 5 and "What it costs" now say so,
  and the rules say that the export uses `INSTANCE` there. The review also suggested a note from `pnk export tla` when
  it copies where `INSTANCE` was possible. The export doesn't: outside a circle it copies when the other spec doesn't
  exist yet, or when Pinky can't connect it, and then it says `NOT CONNECTED` (corrected in the re-review).
- **The values tried could be narrower than the other spec** (re-review, blocker, confirmed with TLC). `main` skips each
  `…_tried`, yet these values bound `Neighbours_change`. In the circle app of Pinky's test, `Desk` tries `rides` in
  `{-1, 0, 1, 2}` while `Passes` tries `TopUp_rides` up to 50001. A rule that the app breaks, `rides < 3`, gives "No
  error has been found" in `Desk.tla` and is violated in `Passes.tla`. The RFC now compares these values with the
  other spec, and a copy that tries fewer is exit code 2, as for the rules copy. #521 records the false pass and
  builds it. The review also found that comparing the rules copy is built (#476, #489), and that the export copies
  when Pinky can't connect the specs. Both are corrected.
