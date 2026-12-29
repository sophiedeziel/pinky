# RFC 0025: Renaming an input or an operation without breaking its callers

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#267
- **Amends:** RFC 0019 (what is gone from a flow), RFC 0008 (the table of the kinds of change, one keyword, and what a
  `part` line may name), RFC 0010 (the old names in the generated signatures), RFC 0020 (one key in `inputs`)
- **History:** draft 2026-12-29 · discussion 2026-12-29 (a new design after the first round of reviews, 2026-12-29) ·
  accepted 2026-12-29 (merged as PR #267)

## Summary

A name that goes is a breaking change, inside a flow too. `renamed_from:` makes it a smooth one: the new name is there
first, the old one still works and warns, and it goes in a later version. While both are there, giving both is
refused. Since the code says which name replaces which, `pnk diff` can also tell a plain rename from one that moves a
value.

## Motivation

**A rename breaks every caller at once.** Rename an input, and each call that gives the old name is refused from that
moment. Nothing told anyone before.

**And inside a flow it can hide a mistake.** An input is known by its name, so `pnk diff` sees one gone and one new,
both "not judged" (#263). A ticket that cost 3 can then cost 5, with no breaking line. In one app, the same kind of
edit let through a call that a block should have refused.

## Scope

**In scope:**
- what `pnk diff` says of an input or a part that is gone from a flow;
- renaming an input, an operation, a flow or a listing in steps, with a warning in between.

**Out of scope:**
- **Renaming an answer.** Both names can be answered for a while, since a new one breaks nobody. No app has asked for
  a warning.
- **Renaming an aggregate,** which renames its id. An id also holds its aggregate's name, so that is about stored
  data. So **an operation's own id has no smooth rename:** no `field` declares it, and nothing can carry
  `renamed_from:`.
- **An operation that acts on another aggregate.** It takes another id, so nothing is only renamed.
- **How long an old name stays.** The app decides, since only it knows its callers.

**Follow up:** the wording of each `Next:` line, which comes with `pnk diff` itself (#29).

## Design

### An example, from start to end

A ferry company sells a crossing. `Sell` takes `cents`, and everyone can call it. `SellCrossing` uses it too:

```ruby
class Sell < Pinky::Operation
  creates Ticket
  emits TicketSold
  input { field :cents, Integer, min: 1 }

  def decide(input) = [TicketSold.new(cost: input.cents)]
end

class SellCrossing < Pinky::Flow
  part WriteReceipt       # takes fare and total, both with min: 1
  part Sell, cents: :fare
end
```

**1. The new name is there, and says which one it replaces.** This is the version to publish first:

```ruby
input { field :price, Integer, min: 1, renamed_from: :cents }

def decide(input) = [TicketSold.new(cost: input.price)]
```

What a caller gets, with that version:

| The call | The answer |
|---|---|
| `Crossings.sell(price: 3)` | ok |
| `Crossings.sell(cents: 3)` | ok, and a warning, once |
| `Crossings.sell(cents: 3, price: 3)` | refused, `:invalid_input` |

```text
warning: Crossings.sell was given cents, which is now price.
Next: write price: in place of cents:. The old name goes in a later version.
```

**2. The callers change,** the flow's `part` line among them:

```ruby
part Sell, price: :fare
```

**3. In a later version, the old name goes:** remove `renamed_from: :cents`. A call that still gives `cents` is refused.

**The mistake to catch** is a slip in step 2:

```ruby
part Sell, price: :total
```

`sell_crossing(fare: 3, total: 5)` now sells a ticket for 5. `pnk diff` isn't built yet. This is what it will say, and
the wording may change:

```text
breaking  Crossings.sell_crossing: Sell takes price, renamed from cents, from the caller's total. It came from the caller's
          fare. The same call may now mean something else.
Next: give it the value it had: part Sell, price: :fare.
```

*What happens to each call, while both names are there:*

```mermaid
sequenceDiagram
  actor Caller
  participant Crossings
  participant Sell
  Caller->>Crossings: sell(cents: 3)
  Crossings-->>Caller: warning, cents is now price
  Crossings->>Sell: price: 3
  Sell-->>Caller: ok
  Caller->>Crossings: sell(price: 3)
  Crossings->>Sell: price: 3
  Sell-->>Caller: ok
  Caller->>Crossings: sell(cents: 3, price: 3)
  Crossings-->>Caller: refused, both were given
```

### New names

| Name | Meaning | Source |
|---|---|---|
| **`renamed_from:`**, on a `field` of an `input` | The input's name before. A call may still give it. | TypeSpec's `@renamedFrom` |
| **`renamed_from`**, a line of an operation, a flow or a listing | The name of its call before: `renamed_from :price` in `SetPrice`. | The same |
| **`renamed_from`** with names, in a flow | An input of the flow itself, which no `field` declares: `renamed_from price: :cents`. | The same |

### Gone is breaking

**An input that a part no longer takes is breaking, and so is a part that is gone from a flow.** What is new beside it
doesn't matter. Parts are matched by their operation, and several with one operation by their place among them (RFC
0019).

| In one change | A real call | Judged |
|---|---|---|
| `cents` is renamed to `price`, without `renamed_from:` | 3 → 3 | breaking |
| the same, and its value comes from `total` | 3 → 5 | breaking |
| `cents` is removed, and `tip`, which was there already, is now the price | 3 → 5 | breaking |
| `tip` is removed | 3 → 3 | breaking |
| `tip` is added | 3 → 3 | the part: not judged, as today |
| `Price` becomes `SetPrice`, without `renamed_from` | 3 → 3 | breaking |
| the same, and its value comes from `total` | 3 → 5 | breaking |
| the part `Stamp` is removed | 3 → 3 | breaking |
| the part `Stamp` is added | 3 → 3 | the part: not judged, as today |

What an addition brings with it can be breaking, as today: a new input for the caller, or a new guard.

### With `renamed_from`, the two names are compared

`pnk diff` takes the two names for one input, and compares where its value comes from:

| In one change | A real call | The flow | A call to `Sell` alone |
|---|---|---|---|
| `price` is renamed from `cents`, whether the `part` line changed or not | 3 → 3 | compatible | compatible: `cents` still works |
| the same, and it comes from `total` | 3 → 5 | breaking | compatible |
| `renamed_from: :cents` is removed, BASE had it, and the `part` line says `price:` | 3 → 3 | nothing to say | **breaking,** and it says that it was announced |
| the same, and `price` now comes from `total` | 3 → 5 | breaking | the same |
| the same, and the line is still a bare `part Sell` | see "The `part` line" | breaking | the same |
| `SetPrice` is renamed from `Price` | 3 → 3 | compatible | compatible: `price` still works |
| the same, and its value comes from `total` | 3 → 5 | breaking | compatible |

**Removing the old name is breaking even when it was announced,** with exit code 1: a caller who didn't change is
refused. An operation that isn't exposed has no caller outside the module, so nothing is reported for it.

**Everything that is known by the old name is matched with the new one.** `pnk diff` reads BASE with the new names,
and then compares as always. So the guards of a renamed operation or flow, its postconditions with their levels, its
place among the parts, and what others take from it all follow `renamed_from`:

| `Price` becomes `SetPrice`, with two guards and two postconditions | Without `renamed_from` | With it |
|---|---|---|
| nothing else changes | breaking: the part and its guards; weakening: its postconditions | nothing but the new name |
| one guard is new | | breaking |
| one postcondition is gone | | weakening |
| it changes places with a part that refuses with another code | | breaking (RFC 0024) |

**One old name at a time.** `price` was renamed from `cents`, and is now renamed to `amount`, with `renamed_from:
:price`. A call that gives `price` works and warns. One that still gives `cents` is refused, "amount is missing", and
`pnk diff` calls that breaking. So wait until nobody gives `cents` before the second rename.

### The call

- **The old name is turned into the new one first,** before anything is judged. The operation, its guards, its rules
  and its refusals only know `price`: "price must be at least 1, got 0".
- **The input is still required,** so neither name has to be made optional. Giving neither is refused: "price is
  missing".
- **Its limits are those of the new field.** A tighter one is breaking, as today.
- **Both at once is refused with `:invalid_input`,** even with equal values: "cents is the old name of price, and both
  were given".

### The `part` line

- **While `renamed_from:` is there, a line that hasn't changed means what it meant.** `part Sell, cents: :fare` gives
  the fare. A bare `part Sell` still asks for `cents`, also when an earlier part answers `price`. Both warn, when the
  flow is first used, with the whole line to write. That line leaves out a name that stays the same, such as `post_id:
  :post_id`.
- **Both names on one line** raise `ArgumentError`, unless the old name is also an answer (below).
- **After the old name is gone,** a line that wasn't changed no longer names the input. The flow takes `price` from an
  earlier part that answers it, and else asks its caller. A bare line still loads, and `pnk diff` calls both breaking.
  A line that still says `cents:` is refused when the flow is first used, once #278 is built, unless `cents` is also
  an answer.

| A bare `part Sell`, and a call that gives `cents: 7` | With `renamed_from:` | After it is gone |
|---|---|---|
| an earlier part answers `price`, 99, and another part takes `cents` too | 7 | **99**, without a word |
| an earlier part answers `price`, and nothing else takes `cents` | 7 | refused: `cents` is not known |
| no earlier part answers `price` | 7 | refused: `price` is missing |

**One name on a line can stand for two things.** `TakeCopies` takes `copies`, and answers `copies`, what is left. A
later part stores `wanted`. When its input becomes `count`, the line has to name each one:

```ruby
part TakeCopies, copies: :wanted                 # before
part TakeCopies, count: :wanted, copies: :wanted # after
```

`WriteReply` takes `post_id` and `parent_id`, and a flow gives it one value for both. When `post_id` becomes
`thread_id`:

```ruby
part WriteReply, parent_id: :post_id                       # before
part WriteReply, thread_id: :post_id, parent_id: :post_id  # after
```

**So a line may give one name to several inputs, and to one answer.** Today both lines are refused. This holds for
every `part` line, since it has to go on loading once the old name is gone:

- Inputs with one name get one value. If they differ in type or limits, the flow is refused when it is first used, as
  two parts are today.
- When an answer has the name too, later parts get the answer, as when the operation itself uses one name for both.
- Two answers that are given one name on the line stay refused.

| 9 copies, and `assign(wanted: 2)` | What is stored |
|---|---|
| before the rename, or after it with the line unchanged | 7 |
| the line with both names, also after the old one is gone | 7 |
| only `count: :wanted` | 2, and breaking |

**To give the input and the answer one new name,** rename them one after the other:

1. The input is `count`, with `renamed_from: :copies`, and the line has both names.
2. `renamed_from:` is removed, once nobody gives `copies`.
3. The answer is renamed to `count` too, and the line becomes `count: :wanted`. Once #278 is built, the line of step 2
   is refused here, since nothing is called `copies` any more.

7 is stored after each step. Step 3 is breaking, as renaming an answer is today: `pnk diff` can't tell that it is the
same value. A flow with a bare `part TakeCopies` writes `count: :copies` from step 1 on, and keeps it. **A slip to
know:** going back to the bare line at step 3 stores 2, and nothing refuses it. `pnk diff` calls it breaking.

### An operation, a flow or a listing

`SetPrice` says `renamed_from :price`, and its module exposes `:set_price`. `Tickets.price(…)` still works, and warns.
For another module's flow, the constant `Tickets::Price` still names the class, with Ruby's own `deprecate_constant`
for the warning. That one doesn't say the new name, and comes once for each line that uses the constant. `exposes`
lists only the new name.

**A flow's own input** works like an operation's. With `renamed_from price: :cents` in the flow, a call may give
either name, and both at once is refused with `:invalid_input`. `pnk diff` says compatible while `cents` still works,
breaking when a part now takes its value from another input, and breaking when `cents` goes. **A flow that renames an
id renames it in its answer too:** with `renamed_from voucher_id: :ticket_id`, a call that gives `ticket_id` works,
and is answered with `voucher_id`. That is breaking, as for any answer.

### The warning

- **It goes through Ruby's `warn` with `category: :deprecated`,** to standard error, once per process for each call
  and old name. Ruby doesn't limit it, so Pinky does.
- **So it shows in tests and not in production.** Ruby leaves that category out unless it is asked for. `-w` and
  Minitest ask for it. An app turns it on with `Warning[:deprecated] = true`, and can send it elsewhere by defining
  `Warning.warn`.
- **`pnk check` turns it on, before `app.rb` loads:** an old constant warns as its line is read.
- **It never changes an answer.**

### What is refused

- **The old name is still an input,** or still a call of the module: nothing was renamed.
- **So two inputs can't each be renamed from the other.** An exchange takes a third name.
- **The new name is already an answer of the operation.** One name on a `part` line would then rename both, and no
  line could keep what the old one meant: `TakeCopies` would store 2 where it stored 7. The `Next:` line says to
  choose another name for the input. This one is said when the operation is first used, like an input with the name of
  its own id, since `answers` may be written after `input`. `pnk check` says it too, for each operation that it
  checks.

### The search, the proof and the files

- **The search and the proof only use the new name,** since both names give the same call. So a rename adds no input
  to try (RFC 0023), and changes no level.
- **The contract file** records `renamed_from` beside the input, or beside the call. Its format is provisional (RFC
  0008).
- **The generated signatures** (RFC 0010) keep the old names while they work: the constant, the call, and the input.
  Without them, Steep reports each caller that hasn't changed. An input with two names gives two forms of the call, so
  Steep also reports a call that gives both. The keyword `renamed_from` gets a signature in `pinky-core`.
- **`inputs`** (RFC 0020) names the new input, with one more key: `price: {type: Integer, min: 1, renamed_from:
  :cents}`.

### What it costs

- **A harmless change to a flow is reported more often.** Removing a part that nobody would miss is breaking. In an
  app's own changes that is a report, and the app decides (RFC 0008).
- **How often:** in the 64 commits of four apps that touch `app/`, two have such an edit. One moved five operations to
  another aggregate: 11 parts in 8 flows lost an input, and none of 558 real calls differed. The other renamed an
  operation in two flows. In no commit was an input or a part only removed.
- **Two inputs that exchange names inside the operation are missed,** when the `part` line is forgotten: 3 → 5, and
  `pnk diff` says nothing at all. No name is gone, and the file doesn't say what an operation does with a value.
- **Pinky believes `renamed_from`.** It compares where the two values come from, and can't see that `price` means
  something else than `cents` did inside the operation.
- **A caller outside the app never sees the warning.** It goes to the app's own output, and not into the answer. A
  client of its HTTP API or an agent has to be told in another way before the old name goes.
- **An old name can stay for good.** Nothing in Pinky says that it is time to remove it.

### When it is built

**"Gone is breaking" comes first, in v0.1.0:** it is a small change to the comparison, and `renamed_from` can't be
judged without it. `renamed_from` comes right after. Until then a rename is breaking, with no smooth way.

**None of this is built yet.** A throwaway version gave the answers in the tables, and signatures written by hand gave
Steep's. Not run: what the contract file records, "announced" in the report, `pnk check` turning the warning on, the
refusal of a new name that is already an answer, and signatures made by Pinky.

### Pinky's own names

RFC 0001 has the same steps for Pinky's keywords and commands: announce, deprecate, remove, with at least two minor
releases in between. That is a promise of Pinky to its apps. It doesn't bind an app, which may have no releases at
all: there, "a later version" is any later deploy, once its callers have changed. The tools for Pinky's own names
(#85) can use the same warning.

## Contract changes

- `pnk diff`: an input that a part no longer takes, and a part gone from a flow, are breaking — the old rule hid
  values that moved. *Compatible*: the command isn't built yet.
- `renamed_from:` on a `field` of an `input`, and `renamed_from` in an operation, a flow or a listing: new — a rename
  in steps. *Compatible*.
- `part`: several inputs, and one answer, may be given one name — a renamed input can need it. *Compatible*: it was
  refused.
- The generated signatures: the old names, while they work. *Compatible*.
- `Pinky::Module#inputs`: a key `renamed_from`, when there is one. *Compatible* (RFC 0020).
- The contract file: `renamed_from`. Its format is provisional.

## Rule changes

None. How a call is decided doesn't change.

## Migration path

None. No app has a contract file yet, and `renamed_from` is new.

## Prior art

- **[Parallel change](https://martinfowler.com/bliki/ParallelChange.html),** also called expand and contract: first
  both the old and the new, then the callers move, then the old one goes. These are the steps here.
- **[TypeSpec](https://typespec.io/docs/libraries/versioning/reference/decorators/)** has `@renamedFrom`, with the
  version and the old name. Pinky takes the word, and has no version to give.
- **[Rails](https://api.rubyonrails.org/classes/ActiveSupport/Deprecation/MethodWrapper.html)** takes
  `deprecate_methods(Fred, bbb: :zzz)`. The old method works, and warns "use zzz instead".
- **[GraphQL](https://spec.graphql.org/draft/)** doesn't allow `@deprecated` on a required argument: it has to be made
  optional first. **[Terraform](https://developer.hashicorp.com/terraform/plugin/sdkv2/best-practices/deprecations)**
  makes both names of a required attribute optional for a while. Pinky's inputs are all required, and one input with
  two names stays required.

## Grounding

- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 15 (deprecation).** A warning has to say what
  to do, and reach someone who can do it. Hence the new name in Pinky's own messages, and Ruby's channel, which test
  runs already show. **Departure:** Ruby's warning for a constant doesn't say what to do.
- **Evans, *Domain-Driven Design*, ubiquitous language.** Names improve as the model is understood better. A rename
  that costs less is made more often.
- **Ousterhout, *A Philosophy of Software Design*, information hiding.** Only the edge of the operation knows the old
  name. `decide`, the guards and the rules don't.

## Alternatives

1. **Do nothing.** A rename breaks every caller at once, and a moved value inside a flow stays "not judged".
2. **Judge only a name that is gone beside one that is new.** That was this RFC's first design. It misses an input
   that takes over from a removed one, and a rename split over two changes. "Gone is breaking" is simpler, and catches
   both.
3. **Two inputs, both optional, and `deprecated:` on the old one,** as elsewhere. Pinky has no optional input. The
   operation would have to choose between two values, and nothing would say that one replaces the other.
4. **Let the new name win when both are given.** A caller who gives two different values would never learn that one
   was dropped.
5. **Raise when both are given.** A web form that sends both would make a page fail, where a refusal can be shown.
6. **Pinky decides when the old name goes,** with a date or a version. An app may have no versions, and Pinky doesn't
   know its callers.

## Unresolved questions

None that block acceptance.

## Discussion

### Before this RFC opened

- **Sophie (decider),** while reviewing another RFC, decided that a renamed input is breaking, and so is one that is
  renamed and moved. She asked for an RFC of its own on renames.
- **A lead** found the gap while reviewing the code of RFC 0019 (#263), with an edit in its own app that let a call
  through.

### First round, on the first design

The first design called an input breaking when it was gone beside a new one, and left renamed operations as a question.

- **A print farm's lead** found that two inputs can exchange names unseen, and what is hidden when renamed operations
  aren't judged. The first is still a named limit.
- **A social network's lead** corrected the count, and found the input that takes over from a removed one.
- **Sophie (decider)** decided that a renamed operation is breaking too. Then she took the design further: what is
  gone is what breaks, so nothing new needs to be looked for. And the RFC should be about making the change smooth:
  the new name first, a warning that says what to move to, an error when both are given, and the old name gone in the
  next version. That is this design.

### Second round, on this design

- **The print farm's lead** ran the steps on its own flows, and found that following the warning could change a call:
  an input and an answer with one name. It also found that a renamed operation still lost its guards and
  postconditions in `pnk diff`. Both are settled above, with a flow's own input, and the caller outside the app as a
  cost.
- **The social network's lead** tried renames on its own app, with its tests. It found that one value can go to two
  inputs of a part, that an unchanged line can take another value once the old name is gone, and that the signatures
  have to keep the old names. All three are settled above, with its smaller points: the operation's own id, when `pnk
  check` turns the warning on, and what Ruby's warning says.
