# RFC 0025: Renaming an input of a flow's part is breaking

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#267
- **Amends:** RFC 0019 (how a change to a flow is judged), RFC 0008 (the table of the kinds of change)
- **History:** draft 2026-12-29 · discussion 2026-12-29

## Summary

When a part of a flow stops taking one input and starts taking another in the same change, `pnk diff` calls it breaking.
That covers an input that only got a new name, and one that got a new name and another value. The first changes no call,
and is reported all the same, because the contract file can't tell the two apart.

## Motivation

RFC 0019 calls a value that comes from somewhere else breaking. An input is known by its name, so renaming it hides such a
move: the comparison sees one input gone and one new, and has nothing to compare. A ticket that cost 3 then costs 5, and
the report says "not judged" (#263). In one app, the same kind of edit let through a call that a block should have refused.

## Scope

**In scope:**
- how `pnk diff` judges a part of a flow that takes another input in place of one, whether its value moved or not;
- whether a part whose operation is renamed follows the same rule, which is the open question below.

**Out of scope:**
- **An input that is only removed, or only added.** It stays "not judged": nothing takes its place, so it isn't a rename.
- **A flow's own input.** Renaming one is breaking already, since a call that gives the old name is refused.
- **A way to declare a rename,** which would keep the report quiet. No app has asked for it.

**Follow up:**
- the code of this rule (#263);
- the `Next:` line of each change, which comes with the command that prints it (#29).

## Design

### An example, from start to end

**A new name can hide another value, so both are reported.**

A ferry company sells a crossing. The caller gives the `fare`, and the `total` with the tip. `Sell` writes a price on the
ticket:

```ruby
class SellCrossing < Pinky::Flow
  part WriteReceipt         # takes fare and total
  part Sell, cents: :fare   # takes cents, and the ticket costs that
end
```

Someone renames `cents` to `price` in `Sell`, and corrects the flow. The first line is right, and the second is a slip:

```ruby
  part Sell, price: :fare
  part Sell, price: :total
```

The call stays the same, `sell_crossing(fare: 3, total: 5)`:

| The edit | The ticket costs | Today | With this RFC |
|---|---|---|---|
| only renamed: `price: :fare` | 3 → 3 | not judged | **breaking** |
| renamed and moved: `price: :total` | 3 → 5 | not judged | **breaking** |
| only moved: `cents: :total` | 3 → 5 | breaking | breaking |

`pnk diff` isn't built yet. For the slip, this is what it will say, and the wording may change:

```text
breaking  Crossings: sell_crossing: Sell takes price from the caller's total, in place of cents from the caller's fare:
          the same call may now mean something else
Next: if price is only the new name of cents, give it the same value: part Sell, price: :fare. A rename alone is
reported too, so say in the pull request that it is one.
```

*`pnk diff` reads two files and runs no call, so a rename and another value look alike:*

```mermaid
sequenceDiagram
  actor Person
  participant Pnk as pnk
  participant Before as the contract at BASE
  participant Now as the contract now
  Person->>Pnk: pnk diff BASE
  Pnk->>Before: what does Sell take?
  Before-->>Pnk: cents, from the caller's fare
  Pnk->>Now: what does Sell take?
  Now-->>Pnk: price, from the caller's total
  Pnk-->>Person: breaking, price in place of cents
```

### When it is breaking

The parts are matched as RFC 0019 says, by their operation. **It is breaking when a part has at least one input that is
gone and at least one that is new.** The report names them all, each with where its value comes from.

| A part, in one change | A real call | Judged |
|---|---|---|
| an input is renamed | 3 → 3 | breaking |
| an input is renamed, and its value comes from somewhere else | 3 → 5 | breaking |
| `tip` is removed, and `days` is added | 3 → 3 | breaking |
| `tip` is removed | 3 → 3 | not judged, as today |
| `tip` is added | 3 → 3 | not judged, as today |
| Any of the first three, undone | | breaking |

**An input that is really removed while another is added reads as a rename.** That is on purpose. The part takes one value
in place of another, so a call may mean something else. Nothing in the file says which of the two the person meant.

**The id of the part's own aggregate follows the same rule.** It is named after the aggregate, so renaming the aggregate
renames that input too.

### What it costs

**A rename that changes no call is reported as breaking,** and `pnk diff` ends with exit code 1. In an app's own changes that
is a report, and the app decides (RFC 0008). There is no way to tell Pinky that it is only a rename.

**How often:** the four apps that use Pinky have 56 flows with 185 parts. Those parts take 321 values, and renaming any one
of them would be reported. In the 64 commits of their history that touch `app/`, no part lost one `field` and gained another
in the same commit. That count reads the operations' own files, so it misses a field that a shared helper declares, and an
aggregate that was renamed.

## Contract changes

- `pnk diff`: a part of a flow that takes another input in place of one is breaking — a new name can hide another value.
  *Compatible*: the command isn't built yet.

## Rule changes

None. How a flow runs doesn't change.

## Migration path

None. No app has a contract file yet.

## Prior art

- **RFC 0008** treats a reworded rule or guard in the same way: one gone and one new, since a sentence is all that names it.
- **Protocol Buffers** [identify a field by its number](https://protobuf.dev/programming-guides/proto3/) in their
  binary format, and not by its name. A Pinky input has only its name. A number would be one more thing to write in
  every operation, for a report that no app has met yet.

## Grounding

- **Evans, *Domain-Driven Design*, ubiquitous language.** A name is part of the model, and changing one is a change to the
  model. **Departure:** inside a module, he would have names improve freely. Here that has a cost, which is a line in a
  report.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 20 (static analysis).** An analysis that is often
  wrong is soon ignored. That is why the counts are above: no such edit was found in the apps' history.

## Alternatives

1. **Do nothing: "not judged" for both.** The slip in the example stays a line among others, and exit code 0.
2. **Judge only a rename that also moves.** It would keep the report quiet for a plain rename. But with two inputs gone and
   two new, the file doesn't say which one became which.
3. **Take the pair with the same source for a rename, and call the rest breaking.** In the example it would tell the two
   edits apart. But an input that is replaced by another of the same source, such as `tip` by `days` from the caller's
   `total`, would pass for a rename, and the part may use it in another way.

## Unresolved questions

**One question for Sophie: does a part whose operation is renamed follow the same rule?** RFC 0019 names it as a gap: one
part gone and one new, "not judged". Say that `Sell` becomes `SellTicket`, and nothing else changes: the ticket costs 3,
before and after.

| | (a) Yes: one part gone and one new is breaking | (b) No: it stays "not judged" |
|---|---|---|
| **What it gives** | One rule for both kinds of rename. A part that is replaced by another is always reported. | A renamed part that gives nothing to the rest of the flow stays quiet. |
| **What it costs on the four apps** | 7 more of the 173 renames that are possible, one operation in one flow at a time. | 166 of the 173 are breaking already: a later part, or the flow's answer, takes something from the renamed part, and that reads as moved. |

**If she says yes,** this RFC also changes RFC 0019's paragraph on that gap: a renamed operation is then breaking, and no
longer a gap that only a reviewer can catch.

**The author's pick is (a).** It changes the verdict of 7 renames in 173, and the report then has one reason for all of them,
"this part is in place of that one", where today it lists values that didn't move.

## Discussion

### Before this RFC opened

- **Sophie (decider),** while reviewing another RFC, decided that a renamed input is breaking, and so is one that is renamed
  and moved. She asked for an RFC of its own on renames.
- **A lead** found the gap while reviewing the code of RFC 0019 (#263), with an edit in its own app that let a call through.
