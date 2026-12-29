# RFC 0019: A flow's contract says where each value comes from

- **Status:** discussion
- **Author:** chirp (lead)
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#205
- **Amends:** RFC 0008 (what the contract file records for a flow, and which changes to a flow are breaking)
- **History:** draft 2026-12-29 · discussion 2026-12-29

## Summary

RFC 0008 calls a value added to an answer compatible. In a flow it may not be: a later part can start using the new
answer in place of what it used before. So the contract file records where each value in a flow comes from, and a value
that comes from somewhere else is a breaking change. Nothing new is refused when an app loads.

## Motivation

A flow passes values by name. A part takes a name from the latest earlier part that answered it, or else from the
caller (RFC 0008, "The DSL"). So an operation that answers one more name can change a flow whose own lines didn't
change (#149).

`Checkout` runs `Lookup`, then `Place`. `Lookup` reads a quote whose rate is 7. `Place` takes a `rate` and writes it to
an order. One line changes: `Lookup` goes from `answers :merchant` to `answers :merchant, :rate`. The caller still
sends `checkout(quote_id: q, rate: 3)`.

| `Lookup` takes | Before | After |
|---|---|---|
| `quote_id` | the order stores 3 | the flow no longer takes `rate`, and refuses the call with `:invalid_input` |
| `quote_id` and `rate` | the order stores 3 | the call succeeds, and **the order stores 7** |

In the second row the flow takes the same inputs before and after, so comparing its inputs shows nothing.

The same thing happens in two more places, and no caller's value is involved in either:

| What changes | Before | After |
|---|---|---|
| A part between the two starts answering `rate` too, as 107 | the order stores 7 | the order stores **107** |
| A part after `Place` starts answering `rate` too, as 207 | the flow answers `rate: 7` | the flow answers `rate: 207` |

## Design

This RFC adds no new name.

### What the contract file records

For each flow, the contract file records where these values come from:

- each value that a part takes;
- each value that the flow answers.

A value comes from one of the flow's inputs, or from an earlier part's answer. An input is recorded by its name, so
that a flow that swaps two of its inputs shows too. An answer is recorded with its part and the part's own name for it.
A part is known by its operation, and by its place among the parts with the same operation when there are several.

**The id of the aggregate a part changes or reads keeps the place it came from.** The part acts on that id and doesn't
choose it. A part that creates an aggregate does give a new id, so that id comes from the part.

### How a change is judged

These lines join RFC 0008's table:

| Kind | When |
|---|---|
| **breaking** | An input is gone, or its type no longer accepts what it did. In a flow, a value that a part takes, or that the flow answers, comes from somewhere else than before. |
| **compatible** | A value is added to an answer, and every value in the module's own flows comes from where it did. |

It doesn't matter which way a value moves: from the caller to a part, from a part to the caller, from one part to
another, or from one input to another. Each can make the same call mean something else.

**The change shows in the module that has the flow,** even when the operation that changed is in another module. In
the operation's own module, the change only adds an answer, which is compatible.

**It can report a change that makes no difference.** A part may answer the very value it was given, so that later parts
can use it. The declarations don't say that the two are equal, so `pnk diff` reports the move as breaking. In an app's
own changes that is a report, and the app decides (RFC 0008).

**A gap to name:** a part whose operation was renamed counts as one gone and one new, as a reworded rule does. If what
it takes also comes from somewhere else, the two can't be compared, and only a reviewer can catch it. And when one of
several parts with the same operation is added or removed, the others change place, so a move can be reported that
isn't one.

### What `pnk diff` says

It names the flow, the value, and both places it came from. Its wording may change:

```
breaking  Shop.checkout: Place takes rate from Lookup's answer. It came from the caller.
          The same call may now mean something else.
Next: to keep the caller's rate, have Lookup answer it under another name. If the two are always equal, say so in the
pull request.
```

Renaming at the flow's `part` line isn't always a way out. `part Lookup, rate: :quoted_rate` renames what `Lookup`
answers **and** what it takes. In the first row of the motivation, the flow takes the caller's `rate` again. In the
second, the flow now asks for a new input, `quoted_rate`, which is breaking too. So the `Next:` offers it only when the
part doesn't take that name.

### Nothing new is refused at load

- **A part may answer a name that the flow already has,** as today. The latest answer is the one used.
- **A name may stand for two aggregates in one call,** as today. That happens when a part answers another id under a
  name that an earlier part used for its aggregate. If a later part then acts on that id, a flow's rule that asks for
  the name raises `Pinky::Violation`. If none does, the rule sees the first aggregate, and the flow answers the other
  id.

The reasons are under Alternatives, with what each refusal would cost.

### The cases that hold it

| Case | Judged |
|---|---|
| `Lookup` starts answering `rate`, and takes only `quote_id` | breaking: an input is gone, and `Place` takes `rate` from elsewhere |
| `Lookup` starts answering `rate`, and takes `rate` | breaking: `Place` takes `rate` from elsewhere |
| Either of the two, undone | breaking |
| A part between the two starts answering `rate` too | breaking: `Place` takes it from another part |
| A part after `Place` starts answering `rate` too | breaking: the flow answers it from another part |
| The flow swaps two of its inputs at a `part` line | breaking: the part takes each one from the other input |
| `Lookup` starts answering `merchant`, which no part takes and the flow didn't answer | compatible |

They are the tests of the comparison, which is #27's work.

## Contract changes

- The contract file: records where each value in a flow comes from — comparing a flow's inputs can't show the change.
  *Compatible*: the file isn't built yet, and its format is provisional.
- `pnk diff`: a value in a flow that comes from somewhere else is breaking — the same call may mean something else.
  *Compatible*: the command isn't built yet.

## Rule changes

None. How a flow runs doesn't change.

## Migration path

None. No app has a contract file yet.

## Prior art

**Four apps' flows were counted** from their loaded declarations: 56 flows with 185 parts.

| | Count |
|---|---|
| values taken by a part | 321 |
| of those, from an earlier part's answer | 128 |
| answers that repeat a name the caller gives, and that a later part takes | 15, in 13 flows |
| answers under a name an earlier part used for its aggregate's id | 1 |

The apps' own tests played every one of those 16 answers. Each time, the value was the one the name already had. The
counts by app, and how to repeat them, are in the pull request.

## Grounding

- **Meyer, "Applying 'Design by Contract'" (1992).** RFC 0008 takes its kinds of change from him: a new version may
  promise more. **Departure:** inside a flow, promising more isn't always safe, because parts are joined by name and a
  new promise can take the place of an old one.
- **Aho, Lam, Sethi and Ullman, *Compilers*, ch. 9 (reaching definitions).** Which assignment gives a variable the
  value that is read is a standard question about a program, answered without running it. A flow has no branches, so
  each value has exactly one place it comes from.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 1.** Hyrum's Law: the value an order stores
  can be observed, so somebody depends on it, whether or not the call's signature changed.
- **Ousterhout, *A Philosophy of Software Design*, ch. 10 (define errors out of existence).** **Departure:** refusing
  repeated names would rule the mistake out. It would also rule out flows that work, so we show the change instead.

## Alternatives

1. **Do nothing.** `pnk diff` would call the second row of the motivation compatible, and the order would store another
   number.
2. **Refuse at load an answer that repeats a name the caller gives, and ask for a rename.** One version of a flow shows
   that a name repeats, never that its meaning changed. This would refuse 13 of the 56 flows, and all of them work.
   - In 12 of the 13, the part also takes the name, so a rename at the `part` line would change what callers send.
   - Exempting a part that takes the name would let those 12 through, but also the second row of the motivation, which
     is the silent one.
3. **Refuse at load an answer under a name that an earlier part used for its aggregate's id.** Two leads preferred
   this, because the mistake would show as soon as the app starts. A check at load sees names and not ids, so it can't
   tell a mistake from a part that answers the same id back. It would refuse one of the 56 flows, where both ids are
   always the same, and it would find no mistake. It also wouldn't catch any case in the motivation.
   - **In its favour:** today, nothing reports such an answer when no later part acts on it. The refusal is also cheap
     now. The one flow needs one rename, at its `part` line. That adds a value to what the flow answers, so one of its
     app's tests, which compares the whole answer, has to change. Adding the refusal after the first tag would be a
     breaking change, and dropping it later wouldn't be.
4. **Judge only a value that moves from the caller to a part.** It is what #149 first asked for. It would call the 107
   and the 207 of the motivation compatible.

## Unresolved questions

- **Should a flow be refused at load when a part answers under a name that an earlier part used for its aggregate's
  id** (alternative 3)? This RFC says no. If the answer is to be yes, before the first tag is the cheapest time.

## Discussion

None yet.
