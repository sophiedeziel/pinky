# RFC 0019: A flow's contract says where each value comes from

- **Status:** accepted
- **Author:** chirp (lead)
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#205
- **Amends:** RFC 0008 (what the contract file records for a flow, and how a change to a flow is judged)
- **History:** draft 2026-12-29 · discussion 2026-12-29 (revised after the first round of reviews, 2026-12-29) ·
  accepted 2026-12-29 (merged as PR #205) ·
  amended 2026-12-29 by RFC 0024 (when a new order of the parts is breaking) ·
  amended 2026-12-29 by RFC 0025 (what is gone from a flow, and renames)

## Summary

RFC 0008 calls a value added to an answer compatible. In a flow it may not be: a later part can start using the new
answer in place of what it used before. So the contract file records where each value in a flow comes from, and a value
that comes from somewhere else is a breaking change. The file also records the order of the flow's parts, and a changed
order is shown, not judged. Nothing new is refused when an app loads.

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

### An example

This is the second row of the motivation, in code. The quote, the order, their events, the read `ShowOrder` and the
`exposes` line are left out:

```ruby
module Shop
  class Lookup < Pinky::Operation
    reads Quote
    input { field :rate, Integer, min: 1 }
    requires("the rate is no higher than the quote's", refusal: :too_high) { |quote, input| input.rate <= quote.rate }
    answers :merchant # the change: answers :merchant, :rate
  end

  class Place < Pinky::Operation
    creates Order
    emits OrderPlaced
    input { field :rate, Integer, min: 1 }
    def decide(input) = [OrderPlaced.new(rate: input.rate)]
  end

  class Checkout < Pinky::Flow
    part Lookup
    part Place
  end
end
```

The call is the same before and after the change, and is accepted both times:

```ruby
order = Shop.checkout(quote_id: quote, rate: 3).value[:order_id]
Shop.show_order(order_id: order).value # {rate: 3} before the change, {rate: 7} after it
```

The caller sends the same call, and `Place` gets its `rate` from somewhere else:

```mermaid
sequenceDiagram
  participant Caller
  participant Flow as Checkout (flow)
  participant Lookup
  participant Place
  Caller->>Flow: checkout(quote_id: q, rate: 3)
  Flow->>Lookup: quote_id: q, rate: 3
  alt before: Lookup answers :merchant
    Lookup-->>Flow: merchant
    Flow->>Place: rate: 3, from the caller
    Note over Place: The order stores 3.
  else after: Lookup answers :merchant, :rate
    Lookup-->>Flow: merchant, rate: 7
    Flow->>Place: rate: 7, from Lookup's answer
    Note over Place: The order stores 7.
  end
  Place-->>Flow: accepted
  Flow-->>Caller: accepted, both times
```

### What the contract file records

For each flow, the contract file records its parts, in order, and where these values come from:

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
| **breaking** | An input is gone, or its type no longer accepts what it did. In a flow, a value that a part takes, or that the flow answers, comes from somewhere else than before, an input that a part took is gone, or a part is gone (RFC 0025). |
| **compatible** | A value is added to an answer, and every value in the module's own flows comes from where it did. |

It doesn't matter which way a value moves: from the caller to a part, from a part to the caller, from one part to
another, or from one input to another. Each can make the same call mean something else.

**A changed order of the parts is shown as "not judged":** neither breaking nor compatible. It is breaking when two of
their refusals with different codes changed places (RFC 0024). Many swaps change nothing, but some do, with every value
still coming from where it did. One flow reads a region's tax rate, changes it, and places an order. With the change
before the read, the same call's total goes from 4250 to 4887.

**`--ratchet` doesn't fail on a moved value:** this RFC doesn't change RFC 0016's list of what goes backwards, so an app
that wants one to fail also runs `pnk diff BASE` without `--ratchet`.

**The change shows in the module that has the flow,** even when the operation that changed is in another module. In
the operation's own module, the change only adds an answer, which is compatible.

**It can report a change that makes no difference.** A part may answer the very value it was given, so that later parts
can use it. The declarations don't say that the two are equal, so `pnk diff` reports the move as breaking. In an app's
own changes that is a report, and the app decides (RFC 0008).

**A part whose operation was renamed counts as one gone and one new,** so it is breaking, unless the old one is still
there, as `deprecated_by` the new one (RFC 0025). Without that, what later parts and the flow's answer take from the
renamed part is reported as moved too, although nothing changed. And when one of several parts with the same operation
is added or removed, the others change place, so a move can be reported that isn't one.

**A source doesn't tell what the value is:** an operation can decide another value under the same name, and only a rule
catches that.

### What `pnk diff` says

It names the flow, the value, and both places it came from. For the first row of the motivation, beside the input that
is gone (the wording may change):

```
breaking  Shop.checkout: Place takes rate from Lookup's answer. It came from the caller.
          The same call may now mean something else.
Next: to keep the caller's rate, rename Lookup's in the flow: part Lookup, rate: :another_name. If the two are always
equal, say so in the pull request.
```

When a part's new answer moved the value, the `Next:` says where to rename it, which depends on what that part takes:

- **The part doesn't take that name:** at the flow's `part` line, offered first. With `part Lookup, rate: :quoted_rate`,
  the flow takes the caller's `rate` again.
- **The part takes it too,** as in the second row: in the operation's `answers`. The `part` line would rename what
  `Lookup` takes as well, so the flow would ask for a new input, `quoted_rate`, which is breaking too. An operation that
  emits answers only fields of its events, so there the event's field has to be renamed too.

### Nothing new is refused at load

- **A part may answer a name that the flow already has,** as today. The latest answer is the one used.
- **A name may stand for two aggregates in one call,** as today. That happens when an earlier part used an id's name,
  such as `order_id`, for its aggregate, and a part answers another id under it. If a later part then acts on that other
  id, a flow's rule that asks for `order`, the name without `_id`, raises `Pinky::Violation`. If none does, the rule
  sees the first order, and the flow answers the other id as `order_id`.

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
| An input of a part, or a part, is gone or renamed | breaking, unless the old name is there as `deprecated_by` the new one, and the value comes from where it did (RFC 0025) |
| `Lookup` starts answering `merchant`, which no part takes and the flow didn't answer | compatible |
| Two parts change places, every value comes from where it did, and no two refusals with different codes changed places (RFC 0024) | not judged: the new order is shown |

They are the tests of the comparison, which is #27's work.

## Contract changes

- The contract file: records a flow's parts in order, and where each value in it comes from — comparing a flow's
  inputs can't show the change. *Compatible*: the file isn't built yet, and its format is provisional.
- `pnk diff`: a value in a flow that comes from somewhere else is breaking — the same call may mean something else.
  *Compatible*: the command isn't built yet.
- `pnk diff`: a changed order of a flow's parts is shown as "not judged" — it may change what a call does, and often
  doesn't. *Compatible*: the command isn't built yet.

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
     now. Adding it after the first tag would be a breaking change, and dropping it later wouldn't be.
   - **Its cost:** the one flow needs one rename, at its `part` line. That adds a value to what the flow answers, so one
     of its app's tests, which compares the whole answer, has to change. The rename is also breaking under this RFC: the
     flow still answers the old name, but from an earlier part.
4. **Judge only a value that moves from the caller to a part.** It is what #149 first asked for. It would call the 107
   and the 207 of the motivation compatible.

## Unresolved questions

None is left open. This RFC refuses nothing new at load, and merging it settles that. Alternative 3 has the case for
refusing an answer under a name that an earlier part used for its aggregate's id. Before the first tag is the cheapest
time to change this.

## Discussion

### First round

Two leads reviewed `0f2d923` against their own apps' flows. Both approve, and both reviews are final.

**Both leads agree that nothing new should be refused at load.** One of them had preferred alternative 3, and the counts
changed their mind: it would refuse one working flow and find no mistake. The lead whose app has that flow confirmed the
count.

**Taken:**
- **The order of the parts.** A lead swapped two parts and got another total, with every value coming from where it did.
  The order is now recorded, and shown without being judged, since many swaps change nothing.
- **`--ratchet`.** It doesn't fail on a moved value, and the text now says what to run instead.
- **Where to rename.** Both leads found the `Next:` line unclear about it. It now has two cases.
- **What a source can't tell.** Both reviews raised an operation that decides another value under the same name.
- **A renamed operation** also reports moves in what comes after it. The gap now says so.
- **The cost of alternative 3:** its rename is itself breaking under this RFC.
- **A name for two aggregates:** the text now says which name is the id's, and which one a rule asks for.

**Left to other issues:**
- Whether `--ratchet` should fail on a moved value (#29).
- A note from `pnk check` when a part answers another id under a name already used for an aggregate (#29).
