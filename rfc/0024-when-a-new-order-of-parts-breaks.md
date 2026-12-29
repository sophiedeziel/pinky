# RFC 0024: A new order of a flow's parts is breaking when a call gets another code

- **Status:** draft
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#266
- **Amends:** RFC 0019 (when a changed order of the parts is "not judged", and one more gap), RFC 0008 (the sentence on
  that order)
- **History:** draft 2026-12-29

## Summary

Two parts of a flow change places. If a call that both would refuse can now get another refusal code, `pnk diff` calls
the change breaking, even when the flow's list of codes looks the same. Otherwise the new order is shown and not
judged, as RFC 0019 says. This RFC also names a gap: an input of a part that is renamed and moved in one edit is not
judged.

## Motivation

RFC 0019 shows a changed order as "not judged" when "the refusal codes keep their order". The contract file lists a
flow's codes in order, so the sentence can be read as "when that list is the same". Then it lets a real break through:
two parts can each refuse with the same two codes, and the list doesn't change when they change places. A caller who
shows one message for `:full` and another for `:invalid_input` now shows the wrong one.

## Design

### An example, from start to end

A ferry company takes group bookings. `ConfirmBooking` reads how many passengers a booking has, reserves the deck, and
orders the meals:

```ruby
class ConfirmBooking < Pinky::Flow
  part ShowBooking # answers :passengers
  part ReserveDeck # passengers, max: 10. Refuses more than 4 bikes with :full
  part OrderMeals  # passengers, min: 5. Refuses more than 4 meals with :full
end
```

Someone puts `OrderMeals` before `ReserveDeck`. Each part is as it was, and the flow's codes are the same list before
and after: `invalid_input`, `not_found`, `invalid_input`, `full`, `invalid_input`, `full`. Two calls get another
answer:

| The booking | The call | Before | After |
|---|---|---|---|
| 20 passengers | `confirm_booking(booking_id: id, bikes: 0, meals: 9)` | `:invalid_input` | `:full` |
| 2 passengers | `confirm_booking(booking_id: id, bikes: 9, meals: 0)` | `:full` | `:invalid_input` |
| 7 passengers | `confirm_booking(booking_id: id, bikes: 0, meals: 0)` | ok | ok |

So `pnk diff` says that it is breaking. The command isn't built yet. This is what the comparison behind it says, with
the names of the parts shortened and three lines about other orders left out. The wording may change:

```text
breaking    Crossings: confirm_booking: two of its parts that refuse with different codes changed places,
            so a call that both refuse gets another code
not_judged  Crossings: confirm_booking: its parts were ShowBooking, ReserveDeck, OrderMeals, and are now ShowBooking,
            OrderMeals, ReserveDeck: the same call may now mean something else
```

*A call stops at the first part that refuses it, so the order of the parts picks the code:*

```mermaid
sequenceDiagram
  participant Caller
  participant Flow as ConfirmBooking
  participant Deck as ReserveDeck
  participant Meals as OrderMeals
  Caller->>Flow: 20 passengers, no bikes, 9 meals
  alt before
    Flow->>Deck: 20 passengers, no bikes
    Deck-->>Flow: invalid_input, at most 10 passengers
    Flow-->>Caller: invalid_input
  else after
    Flow->>Meals: 20 passengers, 9 meals
    Meals-->>Flow: full, at most 4 meals
    Flow-->>Caller: full
  end
```

### When it is breaking

**The flow judges the caller's own values first,** before any part runs: their types, their limits and the kinds of
their ids. One that doesn't fit is refused with `:invalid_input`, whatever the order of the parts. Then the call is
judged part by part, and the first refusal is its answer. So the comparison follows each thing that a part can refuse:

| What is refused | What it is known by |
|---|---|
| a value that an earlier part answered and that doesn't fit, `:invalid_input` | which answer it is, and what is asked of it: its type, the kind of an id, `min:` or `max:` with its number |
| an id that isn't found, `:not_found` | where the id comes from |
| what a guard or a machine refuses | the part, and the code |

When several parts would refuse the same thing, the first one does.

**The new order is breaking** when two of these have different codes, are in two different parts, are there both
before and after, and have changed places. **Otherwise it is shown as "not judged":** no refusal has moved past
another, and the new order may still change what a call does.

| Two parts change places | A real call | Judged |
|---|---|---|
| They ask for other limits of one value that an earlier part answered, with one guard code (the example) | `:invalid_input` → `:full` | breaking |
| They take one id that an earlier part answered as the ids of two kinds of aggregate, with one guard code | `:full` → `:invalid_input` | breaking |
| They act on two aggregates, and each can say `:not_found` and then `:full` | `:full` → `:not_found` | breaking |
| One takes a number from the caller, with `min: 1`, and the other looks for the caller's id | both bad: `:invalid_input` → `:invalid_input` | not judged |
| One reads a fare, and the other raises it | the ticket costs 4250 → 4887 | not judged |
| Any of these, undone | | the same |

The other rules of RFC 0019 stay: a value that comes from somewhere else is breaking, whatever the order.

### A gap to name

RFC 0019 names a part whose operation was renamed. **An input of a part that is renamed and moved in one edit is the
same gap.** Say that `Sell` took `cents` from the caller's `fare`, and now takes `price` from the caller's `total`:

| The edit | The ticket costs | Judged |
|---|---|---|
| only moved, to `total` | 3 → 5 | breaking |
| only renamed, to `price` | 3 → 3 | not judged |
| both | 3 → 5 | not judged |

The comparison sees one input gone and one new. It can't tell a rename from a new input, so it doesn't call the pair
breaking. It says for each that the same call may now mean something else, and only a reviewer can tell. Two edits,
each with its own `pnk diff`, show the move.

### What it costs

**It can report a swap that changes no call.** The file doesn't hold what a guard's block says. When a stricter guard
on the same aggregate comes first, the later part never refuses, and moving it past another part is still called
breaking. In an app's own changes that is a report, and the app decides (RFC 0008).

### What it leaves out

**The flow's own meaning.** That the ticket costs 4887 and not 4250 is for a rule of the flow, or a test. The
comparison only says that the order changed.

## Contract changes

- `pnk diff`: a new order of a flow's parts is breaking when a call that two parts refuse gets another code — the list
  of codes can look the same. *Compatible*: the command isn't built yet.

## Rule changes

None. How a flow runs doesn't change.

## Migration path

None. No app has a contract file yet.

## Prior art

- **RFC 0008** already calls a refusal code "judged in a different order" breaking. This says how to see it in a flow.
- **Orders of small sets of parts were compared,** with real calls on both sides: 2,592 pairs of orders with parts
  that ask different things of one value, and 3,080 without. With this rule, no pair where a call got another code
  went without a breaking line. When what is asked of a value was left out of the comparison, 32 of the 2,592 did. The
  rule called 62 of the first and 84 of the second breaking where no call that was tried got another code. The counts
  are in #260.

## Grounding

- **Meyer, "Applying 'Design by Contract'" (1992).** RFC 0008 takes its kinds of change from him. A refusal code is
  part of what a caller was promised, so another code for the same call breaks it.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 1.** Hyrum's Law: which of two reasons a
  caller is given can be observed, so somebody depends on it. **Departure:** the new total of a ticket can be observed
  too, and it isn't judged here, because the declarations don't show it.

## Alternatives

1. **Do nothing, and read RFC 0019 to the letter.** The swap in the example would be "not judged".
2. **Call every new order breaking.** Simpler, and nothing is missed. But RFC 0019 chose not to, since many swaps
   change nothing, and a report that is often wrong is soon ignored.
3. **Compare only the flow's list of codes.** It is the same list in the example.
4. **Call an input that is gone beside one that is new breaking.** It would close the gap, and report each plain
   rename of a part's input, which changes no call.

## Unresolved questions

None that block acceptance.

## Discussion

### Before this RFC opened

- **The lead who wrote RFC 0019** found the swap while reviewing the code that builds it (#260), and said that the
  sentence meant the order in which a call is judged. A second lead rebuilt it in another app. The same review found
  the gap (#263).
