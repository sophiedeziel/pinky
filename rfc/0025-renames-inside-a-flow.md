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
- whether a part whose operation is renamed is judged in the same way, which is the open question below.

**Out of scope:**
- **An input that is only removed, or only added.** It stays "not judged". An input that was there already can take over
  what the removed one did, and that is a limit: see "What it costs".
- **A flow's own input.** Renaming one is breaking already, since a call that gives the old name is refused.
- **A way to declare a rename,** which would keep the report quiet. No app has asked for it.

**Follow up:** the `Next:` line of each change, which comes with the command that prints it (#29).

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

Someone renames `cents` to `price` in `Sell`, and has to correct the flow. The right line:

```ruby
  part Sell, price: :fare
```

The slip:

```ruby
  part Sell, price: :total
```

The call stays the same, `sell_crossing(fare: 3, total: 5)`:

| The edit | The ticket costs | Today | With this RFC |
|---|---|---|---|
| only renamed: `price: :fare` | 3 → 3 | not judged | **breaking** |
| renamed and moved: `price: :total` | 3 → 5 | not judged | **breaking** |
| only moved: `cents: :total` | 3 → 5 | breaking | breaking |

"Today" is what the comparison says of the flow when `Sell` is exposed to flows only. When everyone can call `Sell`, a
rename is breaking already, for `sell` itself: a call that gives `cents` is refused.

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
| it acts on another aggregate: `Stamp` stamps the receipt, and no longer the ticket | ok → ok, with the stamp elsewhere | breaking |
| `tip` is removed | 3 → 3 | not judged, as today |
| `tip` is added | 3 → 3 | not judged, as today |
| Any of the first four, undone | | breaking |

**An input that is really removed while another is added reads as a rename.** That is on purpose. The part takes one value
in place of another, so a call may mean something else. Nothing in the file says which of the two the person meant.

**The id of the part's own aggregate follows the same rule.** It is named after the aggregate, so renaming the aggregate
renames that input too, and so does an operation that acts on another aggregate.

### What it costs

**A rename that changes no call is reported as breaking,** and `pnk diff` ends with exit code 1. In an app's own changes that
is a report, and the app decides (RFC 0008). There is no way to tell Pinky that it is only a rename.

**How often:** the four apps that use Pinky have 56 flows with 185 parts. Those parts take 321 values, and renaming any one
of them would be reported. In the 64 commits of their history that touch `app/`, one has such an edit. Five operations moved
to another aggregate, so each lost one id and gained another. The rule reports 11 parts in 8 flows. None of the 558 real calls
that were made before and after differs, and all 8 flows had a breaking line already.

**It misses three edits that change a call.** In each, no part has both an input that is gone and one that is new:

| The edit | The ticket costs | Shown |
|---|---|---|
| `Sell` takes `cents` and `tip`. The two exchange names inside it, and the `part` line is forgotten | 3 → 5 | nothing at all |
| `cents` is removed, and `tip`, which was there already, is now the price | 3 → 5 | not judged |
| A rename in two changes: `price` is added in the first, and `cents` is removed in the second | 3 → 3, then 3 → 5 | not judged, twice |

The file holds the names that a part takes, and not what it does with them. Only a rule of the flow, a test or a reviewer
finds these.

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
  every operation, for a report that the apps would have met in one commit of 64.

## Grounding

- **Evans, *Domain-Driven Design*, ubiquitous language.** A name is part of the model, and changing one is a change to the
  model. **Departure:** inside a module, he would have names improve freely. Here that has a cost, which is a line in a
  report.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 20 (static analysis).** An analysis that is often
  wrong is soon ignored. That is why the counts are above: one commit of 64, and it had a breaking line already.

## Alternatives

1. **Do nothing: "not judged" for both.** The slip in the example stays a line among others, and exit code 0.
2. **Judge only a rename that also moves.** It would keep the report quiet for a plain rename. But with two inputs gone and
   two new, the file doesn't say which one became which.
3. **Take the pair with the same source for a rename, and call the rest breaking.** In the example it would tell the two
   edits apart. But an input that is replaced by another of the same source, such as `tip` by `days` from the caller's
   `total`, would pass for a rename, and the part may use it in another way.

## Unresolved questions

**One question for Sophie: is a part whose operation is renamed breaking too?** RFC 0019 names it as a gap: one part gone and
one new, "not judged".

**The rule, if it is (a).** Parts are matched by their operation, and the second part with one operation by its place among
them, as RFC 0019 says. **It is breaking when a flow has at least one part that is gone and at least one that is new.** The
report names them all, and doesn't say which became which. So a part that is removed while an unrelated one is added counts
too. A part that is only removed, or only added, is judged as today.

| | (a) Yes, breaking | (b) No, it stays "not judged" |
|---|---|---|
| **What it gives** | One rule for both kinds of rename. | A renamed part that gives nothing to the rest of the flow stays quiet. |
| **What it costs** | A rename that changes no call is reported. In the four apps, 7 more of the 173 renames that are possible, one operation in one flow at a time. | It hides a value that moved, when nothing later uses the part (below). |

The other 166 of the 173 are breaking with both answers: a later part, or the flow's answer, takes something from the renamed
part, and that reads as moved. The apps' history has one renamed operation, in two flows.

**What (b) hides.** `Price` sets the price of a ticket that the caller names, and nothing later uses what it answers:

| The edit | The ticket costs | (a) | (b) |
|---|---|---|---|
| `Price` becomes `SetPrice` | 3 → 3 | breaking | not judged |
| the same, and `cents` comes from `total` | 3 → 5 | breaking | not judged |
| the same, and `cents` also becomes `price` | 3 → 5 | breaking | not judged |

**If she says yes,** this RFC also changes RFC 0019's paragraph on that gap: a renamed operation is then breaking, and no
longer a gap that only a reviewer can catch.

**The author's pick is (a),** and both leads who reviewed this RFC pick it too. The renames that (b) keeps quiet are of parts
that nothing later uses, so no other line of the report would show their slip.

## Discussion

### Before this RFC opened

- **Sophie (decider),** while reviewing another RFC, decided that a renamed input is breaking, and so is one that is renamed
  and moved. She asked for an RFC of its own on renames.
- **A lead** found the gap while reviewing the code of RFC 0019 (#263), with an edit in its own app that let a call through.

### First round

- **A print farm's lead** ran the rule on its own flows, and found no harmless edit in its history that is reported. It asked
  for two gaps to be named: two inputs that exchange names, and what (b) hides. Taken, with the rename in two changes, and
  what "today" means when everyone can call the operation.
- **A social network's lead** corrected the count: one commit in its history has such an edit, and the first count, which read
  only `field` lines, said none. Taken: the count includes the id of an operation's own aggregate, in all four apps. Also
  taken: the input that takes over from a removed one, the rule for (a), and the right line and the slip in two blocks.
