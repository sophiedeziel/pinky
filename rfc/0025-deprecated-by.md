# RFC 0025: Renaming an input or an operation without breaking its callers

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#267
- **Amends:** RFC 0019 (what is gone from a flow), RFC 0008 (the table of the kinds of change, one keyword, and what a
  `part` line may name), RFC 0010 (the old names in the generated signatures), RFC 0020 (one key in `inputs`)
- **History:** draft 2026-12-29 · discussion 2026-12-29 (a new design after the first round of reviews, 2026-12-29;
  the mark moved to the old name after Sophie's review, 2026-12-29) · accepted 2026-12-29 (merged as PR #267)

## Summary

A name that goes is a breaking change, inside a flow too. `deprecated_by:` makes it a smooth one: **what goes away
carries the mark, and names what replaces it.** The new name is there first, the old one still works and warns, and it
goes in a later version, when its line is deleted. While both are there, giving both is refused. Since the code says
which name replaces which, `pnk diff` can also tell a plain rename from one that moves a value.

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
- **Announcing that something goes with nothing in its place.** `deprecated_by` always names what to use instead. No
  app has asked for the other.
- **Renaming an answer.** Both names can be answered for a while, since a new one breaks nobody.
- **Renaming an aggregate,** and with it an operation's own id. The id's name is also in the answers, and in the
  stored ids.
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

**1. The new name is there, and the old one says what replaces it.** This is the version to publish first:

```ruby
input do
  field :price, Integer, min: 1
  field :cents, Integer, min: 1, deprecated_by: :price
end

def decide(input) = [TicketSold.new(cost: input.price)]
```

What a caller gets, with that version:

| The call | The answer |
|---|---|
| `Crossings.sell(price: 3)` | ok |
| `Crossings.sell(cents: 3)` | ok, and a warning, once |
| `Crossings.sell(cents: 3, price: 3)` | refused, `:invalid_input` |

```text
Crossings.sell was given cents, which is deprecated.
Next: write price: in place of cents:. The old name goes in a later version.
```

**2. The callers change,** the flow's `part` line among them:

```ruby
part Sell, price: :fare
```

**3. In a later version, the old name goes:** delete the line of `cents`. A call that still gives it is refused.

**The mistake to catch** is a slip in step 2:

```ruby
part Sell, price: :total
```

`sell_crossing(fare: 3, total: 5)` now sells a ticket for 5. `pnk diff` isn't built yet. This is what it will say, and
the wording may change:

```text
breaking  Crossings.sell_crossing: Sell takes price, which replaces cents, from the caller's total. It came from the
          caller's fare. The same call may now mean something else.
Next: give it the value it had: part Sell, price: :fare.
```

*What happens to each call, while both names are there:*

```mermaid
sequenceDiagram
  actor Caller
  participant Crossings
  participant Sell
  Caller->>Crossings: sell(cents: 3)
  Crossings-->>Caller: warning, cents is deprecated by price
  Crossings->>Sell: price: 3
  Sell-->>Caller: ok
  Caller->>Crossings: sell(price: 3)
  Crossings->>Sell: price: 3
  Sell-->>Caller: ok
  Caller->>Crossings: sell(cents: 3, price: 3)
  Crossings-->>Caller: refused, both were given
```

### New names

| Name | Where | Meaning |
|---|---|---|
| **`deprecated_by:`** | on a `field` of an `input` | This input goes, and the one named replaces it. |
| **`deprecated_by :set_price`** | alone in an operation, a flow or a listing | This call goes, and the one named replaces it. |
| **`deprecated_by cents: :fee`** | a line of a flow | The flow's own input `cents` goes, and `fee` replaces it. A flow has no `field` lines. |

"Deprecated" is the usual word, in GraphQL, OpenAPI and Rails.

### The two lines are one input

- **The old name is turned into the new one first,** before anything is judged. `decide`, the guards, the rules and
  the refusals only know `price`: "price must be at least 1, got 0".
- **It is one required input.** Giving neither is refused: "price is missing". So neither name has to be made
  optional.
- **Every line of one input has the same type and limits.** Otherwise the app doesn't load, and `Next:` says to give
  them the same. To change a limit, change every line. A tighter one is breaking, as today.
- **Giving two of its names is refused with `:invalid_input`,** even with equal values: "cents and price are one
  input, and only one of its names can be given". `Next:` names the one to give.
- **A second rename only marks one more line.** When `price` becomes `amount`, `price` says `deprecated_by: :amount`,
  and the line of `cents` stays as it is. A call that gives any one of the three works, and the warning names
  `amount`. Any two of them together are refused, `cents` and `price` too. Each name replaces one other, so deleting
  `price` while `cents` still names it is refused. Either delete `cents` first, or point it at `amount`. The `Next:`
  says to name an input that is still there.

### An operation, a flow or a listing

The old class stays, with one line in it. Its file stays where it is:

```ruby
# app/tickets/operations/price.rb
module Tickets
  class Price < Pinky::Operation
    deprecated_by :set_price
  end
end
```

`SetPrice` has everything else. **The two are exposed alike:** if `exposes` names `:price`, to everyone or to flows,
it names `:set_price` there too.

- **Exposed to everyone,** `Tickets.price(…)` runs `SetPrice`, takes what it takes, and warns.
- **Exposed to flows,** `part Tickets::Price` in another module's flow runs `SetPrice`, and the warning gives the line
  to write.
- **A flow of the same module** may name the old class either way, as it may name any class of its module.

Old classes chain as inputs do: `Price` by `SetPrice`, and `SetPrice` by `ChangePrice`. To end the rename, delete the
file and its name after `exposes`.

**A flow's own input** works like an operation's. A flow asks for whatever its parts need, so the new name is on a
`part` line, and the flow marks the old one:

```ruby
class SellCrossing < Pinky::Flow
  deprecated_by cents: :fee
  part Sell, price: :fee
end
```

If the flow also answers with that name, as with an id that it renames, the answer is renamed at once, and that is
breaking.

**It can have to wait for its part's rename.** `WriteReply` takes `post_id` and `parent_id`, and answers both. A flow
that gives them one value can't rename its own `post_id`: the line `post_id: :thread_id, parent_id: :thread_id` would
give two answers one name, which is refused. Once `WriteReply`'s input is called `root_id`, the line is `root_id:
:thread_id, parent_id: :thread_id`, and it loads.

### The `part` line

- **While the old name is there, a line that hasn't changed means what it meant.** `part Sell, cents: :fare` gives the
  fare. A bare `part Sell` still asks for `cents`, also when an earlier part answers `price`. Both warn, with the
  whole line to write. When two old names are left, a bare line still asks for the oldest.
- **Change each line that warns before you delete the oldest name.** A bare line then means the next name of the
  chain, and Pinky can't know what it meant when it was written. The warning goes on, with a line that keeps the wrong
  value. After that, follow `pnk diff`, which calls it breaking and names both sources.
- **Undoing a rename changes a line that is still bare.** `cents` became `price`, and now `price` says `deprecated_by:
  :cents`. A bare `part Sell` then asks for `price`, and takes it from an earlier part that answers it: it can sell
  for 9 where it sold for 3. `pnk diff` calls that breaking, and the line that the warning gives, `cents: :price`,
  keeps the 9. So before the mark turns, write `part Sell, cents: :cents`. It keeps 3 at each step. A new flow with a
  bare line asks for `cents` too, so it needs a line of its own as well: `cents: :cents`, or `price: :price` to take
  `price`.
- **Both names on one line** raise `ArgumentError`, unless the old name is also an answer (below).
- **After the old name is gone,** a line that still says `cents:` is refused when the flow is first used, unless
  `cents` is also an answer. A bare line loads. The flow then takes `price` from an earlier part that answers it, or
  else asks its caller, and `pnk diff` calls both breaking.

| A bare `part Sell`, and a call that gives `cents: 7` | While `cents` is there | After it is gone |
|---|---|---|
| an earlier part answers `price`, 99, and another part takes `cents` too | 7 | **99**, without a word |
| the same, and `price` is itself deprecated by `amount` | 7 | **99**, and the warning gives `amount: :price`, which keeps it |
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

**To give the input and the answer one new name,** end the rename of the input first. Then rename the answer, in one
change with the line, which becomes `count: :wanted`. That is breaking, as renaming an answer is today, and 7 is still
stored. A flow with a bare `part TakeCopies` writes `count: :copies`, and keeps that line. Going back to the bare one
stores 2, and `pnk diff` calls it breaking.

### What is refused

| When | What |
|---|---|
| the app loads | an input that is replaced by one that isn't there |
| | two inputs that are replaced by the same one, or a chain that comes back to itself |
| | an input whose type or limits differ from those of the other names in its chain |
| | an old class that names a class that isn't there or is of another kind, or a chain of them that comes back to itself |
| | an old class with lines of its own |
| | an old class that is exposed to everyone or to flows, while the new one isn't exposed there too |
| the operation or the flow is first used | a new name that the operation answers already: one name on a `part` line would then rename both, and no line could keep what the old one meant |
| | a flow's old input that its parts still ask for, or whose last name they don't |
| | a `part` line that names what its part neither takes nor answers, as today |

### In `pnk diff`

**Gone is breaking:** an input that a part no longer takes, and a part that is gone from a flow. What is new beside it
doesn't matter. Parts are matched by their operation, and several with one operation by their place among them (RFC
0019).

| In one change, with no mark | A real call | The flow |
|---|---|---|
| `cents` is renamed to `price` | 3 → 3 | breaking |
| the same, and its value comes from `total` | 3 → 5 | breaking |
| `cents` is removed, and `tip`, which was there already, is now the price | 3 → 5 | breaking |
| `tip` is removed | 3 → 3 | breaking |
| `tip` is added | 3 → 3 | not judged, as today |
| `Price` becomes `SetPrice` | 3 → 3 | breaking |
| the same, and its value comes from `total` | 3 → 5 | breaking |
| the part `Stamp` is removed | 3 → 3 | breaking |
| the part `Stamp` is added | 3 → 3 | not judged, as today |

What an addition brings with it can be breaking, as today: a new input for the caller, or a new guard.

**With the mark, BASE is read with the new names,** and then compared as always. So the source of a value, and the
guards, postconditions, levels and place of a renamed operation, are compared with what they were:

| In one change | A real call | The flow | A call to the operation alone |
|---|---|---|---|
| `cents` is deprecated by `price`, whether the `part` line changed or not | 3 → 3 | compatible | compatible |
| the same, and `price` comes from `total` | 3 → 5 | breaking | compatible |
| the line of `cents` is deleted, and the `part` line says `price:` | 3 → 3 | nothing to say | **breaking,** and announced |
| the same, and `price` now comes from `total` | 3 → 5 | breaking | the same |
| the line of `cents` is deleted, and the `part` line is bare | see "The `part` line" | breaking | the same |
| `Price` is deprecated by `SetPrice`, whether the `part` line changed or not | 3 → 3 | compatible | compatible |
| the same, and its value comes from `total` | 3 → 5 | breaking | compatible |
| the class `Price` is deleted | 3 → 3 | nothing to say | **breaking,** and announced |

- **Deleting the old name is breaking even when it was announced,** with exit code 1: a caller who didn't change is
  refused. The report says "announced" when BASE had the mark. What isn't exposed has no caller outside, so nothing is
  reported for it.
- **A mark between two inputs that were both there is breaking.** If `tip` becomes deprecated by `cents`, a call that
  gives both, as each had to, is refused.

### The warning

- **It goes through Ruby's `warn` with `category: :deprecated`,** to standard error, once per process for each call
  and old name, and for each `part` line. Ruby doesn't limit it, so Pinky does.
- **So it shows in tests and not in production.** Ruby leaves that category out unless it is asked for. `-w` and
  Minitest ask for it. An app turns it on with `Warning[:deprecated] = true`, and can send it elsewhere by defining
  `Warning.warn`.
- **`pnk check` turns it on, before `app.rb` loads,** since `part` lines warn as they are read.
- **It never changes an answer.**

### The search, the proof and the files

- **The search and the proof only use the new names,** since the old ones give the same calls. So a rename adds no
  input to try (RFC 0023), and changes no level.
- **The contract file** records each old name beside what replaces it. Its format is provisional (RFC 0008).
- **The generated signatures** (RFC 0010) have the old names for as long as the code does: the class, the call, and a
  second form of a call whose input has two names. Without them, Steep reports each caller that hasn't changed. With
  them, it still reports a call that gives both.
- **`inputs`** (RFC 0020) gives the new name, also for the old call, with one more key: `price: {type: Integer, min:
  1, deprecated: [:cents]}`. It lists every older name of a chain: `amount` has `deprecated: [:price, :cents]`. So a
  form that is built from it moves by itself, and a test that compares its names fails at step 1. Code that keeps only
  what a call takes, from what a client sent, has to keep the names in `deprecated` too. With the keys alone, `cents`
  is dropped, and the call is refused: "price is missing". For a flow with a bare `part Sell`, `inputs` gives `cents`,
  since that is what the flow asks for.

### What it costs

- **While both are there, the old line is a copy.** Its type and limits are written twice, and an old class is a file
  with one line. That is what makes the end of a rename a plain deletion.
- **A harmless change to a flow is reported more often.** Removing a part that nobody would miss is breaking. In an
  app's own changes that is a report, and the app decides (RFC 0008).
- **How often:** in the 64 commits of four apps that touch `app/`, two have such an edit. One moved five operations to
  another aggregate: 11 parts in 8 flows lost an input, and none of 558 real calls differed. The other renamed an
  operation in two flows. In no commit was an input or a part only removed.
- **Two inputs that exchange names inside the operation are missed,** when the `part` line is forgotten: 3 → 5, and
  `pnk diff` says nothing at all. No name is gone, and the file doesn't say what an operation does with a value.
- **Pinky believes the mark.** It compares where the two values come from, and can't see that `price` means something
  else than `cents` did inside the operation.
- **A caller outside the app never sees the warning.** It goes to the app's own output, and not into the answer. A
  client of its HTTP API or an agent has to be told in another way before the old name goes.
- **An old name can stay for good.** Nothing in Pinky says that it is time to remove it.

### When it is built

**"Gone is breaking" comes first, in v0.1.0:** it is a small change to the comparison, and a rename can't be judged
without it. `deprecated_by` comes right after. Until then a rename is breaking, with no smooth way.

**None of this is built yet.** A throwaway version gave the answers in the tables, the warnings, the signatures and
what Steep says of them, with one old name and with two in a row. There, `pnk diff`'s comparison took the marks from
the code of each side. Not run: the contract file with the old names in it, and the report's own words, "announced"
among them.

### Pinky's own names

RFC 0001 has the same steps for Pinky's keywords and commands: announce, deprecate, remove, with at least two minor
releases in between. That is a promise of Pinky to its apps. It doesn't bind an app, which may have no releases at
all: there, "a later version" is any later deploy, once its callers have changed. The tools for Pinky's own names
(#85) can use the same warning.

## Contract changes

- `pnk diff`: an input that a part no longer takes, and a part gone from a flow, are breaking — the old rule hid
  values that moved. *Compatible*: the command isn't built yet.
- `deprecated_by:` on a `field` of an `input`, and `deprecated_by` in an operation, a flow or a listing: new — a
  rename in steps. *Compatible*.
- `part`: several inputs, and one answer, may be given one name — a renamed input can need it. *Compatible*: it was
  refused.
- The generated signatures: the old names, while they work. *Compatible*.
- `Pinky::Module#inputs`: a key `deprecated`, with the old names of an input that has any. *Compatible* (RFC 0020).
- The contract file: the old names. Its format is provisional.

## Rule changes

None. How a call is decided doesn't change.

## Migration path

None. No app has a contract file yet, and `deprecated_by` is new.

## Prior art

- **[Parallel change](https://martinfowler.com/bliki/ParallelChange.html),** also called expand and contract: first
  both the old and the new, then the callers move, then the old one goes. These are the steps here.
- **Most tools mark the old one, as here.**
  [Rails](https://api.rubyonrails.org/classes/ActiveSupport/Deprecation/MethodWrapper.html) takes
  `deprecate_methods(Fred, bbb: :zzz)`: the old method works, and warns "use zzz instead".
  [GraphQL](https://spec.graphql.org/draft/) has `@deprecated(reason: "Use `newField`.")`, and
  [Terraform](https://developer.hashicorp.com/terraform/plugin/sdkv2/best-practices/deprecations) a message on the old
  attribute. There the new name is only in a sentence. Here it is a name that Pinky can check and compare.
- **GraphQL and Terraform want a required input made optional first.** Pinky's inputs are all required, and one input
  with two names stays required.
- **[TypeSpec](https://typespec.io/docs/libraries/versioning/reference/decorators/)** marks the new one, with
  `@renamedFrom`, the version and the old name.

## Grounding

- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 15 (deprecation).** A warning has to say what
  to do, and reach someone who can do it. Hence the new name in every message, and Ruby's channel, which test runs
  already show.
- **Evans, *Domain-Driven Design*, ubiquitous language.** Names improve as the model is understood better. A rename
  that costs less is made more often.
- **Ousterhout, *A Philosophy of Software Design*, information hiding.** Only the edge of the operation knows the old
  name. `decide`, the guards and the rules don't.

## Alternatives

1. **Do nothing.** A rename breaks every caller at once, and a moved value inside a flow stays "not judged".
2. **Mark the new name: `field :price, Integer, renamed_from: :cents`.** The second design of this RFC. One line
   instead of two, and no copy of the type and limits. But Sophie would rather have the mark on what is going to be
   removed. The end of a rename is then a deletion, and what stays never carries a trace of it.
3. **Judge only a name that is gone beside one that is new.** That was this RFC's first design. It misses an input
   that takes over from a removed one, and a rename split over two changes. "Gone is breaking" is simpler, and catches
   both.
4. **Let the two lines have their own types or limits.** Then one input has two truths, and the operation would have
   to know which name was given.
5. **Keep the old class whole.** Its `decide`, guards and rules would be a second copy, and could come to differ from
   the new ones.
6. **Let the new name win when both are given.** A caller who gives two different values would never learn that one
   was dropped.
7. **Raise when both are given.** A web form that sends both would make a page fail, where a refusal can be shown.
8. **Pinky decides when the old name goes,** with a date or a version. An app may have no versions, and Pinky doesn't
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

The first design called an input breaking when it was gone beside a new one, and left renamed operations as a
question.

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

### After the second round

- **Sophie (decider)** read the accepted text, and would rather have the mark on the field that is going to be
  removed: `field :cents, Integer, min: 1, deprecated_by: :price`. Taken, and carried through: an old class, a flow's
  old input, the `part` line, `pnk diff`, the signatures and `inputs` all start from what goes away. Several old names
  can now be left at once, and an old class's warning says the new name.
- **The maintainer,** reading that text, found that a bare `part` line stopped working at a second rename, and that
  code which filters by `inputs` would drop an old name. Taken: a mark names what replaced that name, and not always
  the last one, and `inputs` lists the old names.

### Third round

- **The print farm's lead** ran the rules on its own app, and asked for changes. Taken: undoing a rename changes a
  line that is still bare, old classes chain too, an old and a new class are exposed alike, and what `inputs` gives
  for a flow with a bare line.
- **The social network's lead** renamed inputs, operations and a listing in its own app, with its tests, and approves.
  Taken: change each line that warns before the oldest name goes, a flow's input that has to wait for its part's, the
  way to delete a middle name first, the line for a new flow, and refusals that follow the chain.
