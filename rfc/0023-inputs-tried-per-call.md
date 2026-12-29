# RFC 0023: A call with too many inputs is tried in part

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#255
- **Amends:** RFC 0012 (a new bound, what "exhausted" and "steps covered" mean, and what the contract records), RFC 0017
  (which values count as tried), RFC 0008 (one more weakening), RFC 0016 (what `search:` and `keep:` under `ratchet:` do)
- **History:** draft 2026-12-29 · discussion 2026-12-29 (revised after the first round of reviews, 2026-12-29) ·
  accepted 2026-12-29 (merged as PR #255)

## Summary

The search tries at most 10,000 inputs of one call from one state. A call that has more gets 10,000 of them, chosen in a
fixed way that is the same on every machine. An app can change the number with `inputs:` in `pinky.yml`. A search that
left inputs out never reads like one that finished: every level, the report and the contract file say so. A call with
10,000 inputs or fewer is tried as before.

## Motivation

An app for 3D printers registers a printer with 14 fields. With the values that the search tries for each field, that is
250,000,000 inputs from the empty system. The search builds them all in memory before it makes the first call. `pnk check`
was stopped after 32 minutes, at up to 18.7 GB, with no result (#233).

**Nothing in `pinky.yml` helps:**
- one step still builds the whole list;
- `states:` counts states, not calls. RFC 0012 named this gap;
- `values: field_limits` leaves 16,384 inputs, and none of them registers a printer. A temperature has to be above 0 and
  below its cut-off, and both fields are given only 0 and 500.

So the app tests its other calls through an operation that exists only for the tests, and `pnk check` can't do that.

## Scope

**In scope:**
- how many inputs of one call the search tries from one state, and the setting that changes it, `inputs:`;
- which inputs it chooses when there are more, the same on every machine;
- what the report, the levels, the contract file, `pnk diff` and `ratchet:` say about a call that was tried in part.

**Out of scope:**
- **A limit on the whole search, in calls or in time.** One number of calls doesn't fit every app, and a time limit gives
  another result on another machine (see Alternatives). `states:` stays the bound on a whole search.
- **A bound for one operation or for one field.** `inputs:` is set for the app or for a module, and it changes nothing for
  the calls under it. No app has shown that it needs a finer one.
- **Values that an app adds for one field.** They would change which values are tried, and this RFC is about how many
  combinations of them are.

**Follow up:**
- An app names the inputs that one call is searched with (#257).
- A search of only some calls (#140).
- A proof whose time grows more slowly (#226). In the app above, the proof takes nearly all of the check.

## Design

### An example

A ferry company sells cabins on its night ferry. In the app that `pnk new` creates, someone adds a module, `Cabins`. Its
flow has one part, and a rule that says the same as the part's first guard. Not shown are the module's own file, the event,
and the aggregate `Booking`, which has the rule "a cabin holds four people". The example is here because it is small, and
not as a model: "Before raising `inputs:`" shows two better ways to write this call.

```ruby
module Cabins
  class Book < Pinky::Operation
    creates Booking
    emits CabinBooked
    input do
      field :adults, Integer, min: 0, max: 9
      field :seniors, Integer, min: 0, max: 9
      field :students, Integer, min: 0, max: 9
      field :children, Integer, min: 0, max: 9
      field :infants, Integer, min: 0, max: 9
      field :crew, Integer, min: 0, max: 9
    end

    requires("someone travels", refusal: :nobody, next: "Add a traveller.") { |input| people(input).positive? }
    requires("the cabin is large enough", refusal: :cabin_full, next: "Book a second cabin.") { |input| people(input) <= 4 }

    def self.people(input) = input.adults + input.seniors + input.students + input.children + input.infants + input.crew

    def decide(input) = [CabinBooked.new(people: Book.people(input))]
  end

  class Reserve < Pinky::Flow
    part Book

    ensures("a reserved cabin has someone in it", refusal: :nobody) { |_before, after, _input| after.booking.people.positive? }
  end
end
```

**How many inputs `Cabins.reserve` has.** The search gives each field the values 0, 1, 2, 8 and 9 (RFC 0012):

| `adults` | `seniors` | `students` | `children` | `infants` | `crew` | Inputs |
|---|---|---|---|---|---|---|
| 5 | × 5 | × 5 | × 5 | × 5 | × 5 | = 15,625 |

That is more than 10,000, so 10,000 of them are tried from each state it can be called in. They run
`pnk check Cabins`. **This isn't built yet. It will say,** with the lines about cost, the proof and the contract file left
out here:

```text
Cabins: 2 rules, 1 proved, 1 searched
  Searched in part, up to 5 steps, with 2 of each kind and a few sample values per field, and 10,000 of the 15,625
  inputs of Cabins::Reserve.

searched in part: some inputs were left out
  Cabins::Reserve: 10,000 of 15,625 inputs were tried.
  Every state reachable in up to 5 steps with the inputs tried was checked, with at most 2 aggregates of each kind.
  Next: to try more, raise inputs: above 10,000 in pinky.yml.

Never seen within the search's bounds: the guard "someone travels" of Cabins::Book never refused a call.
Next: raise inputs: above 10,000 in pinky.yml, since Cabins::Reserve was tried in part.

The check passed, with 1 thing that no run reached and 1 call searched in part, listed above.
```

The guard works. Only a call with six zeros makes it refuse, and that one was left out. So they follow the `Next:`, and
write in `pinky.yml`:

```yaml
search:
  modules:
    Cabins:
      inputs: 15_625 # all of them: only six zeros make "someone travels" refuse
```

They run `pnk check Cabins` again. Every input is tried, so it says what it says today, with the same lines left out:

```text
Cabins: 2 rules, 1 proved, 1 searched
  Searched up to 5 steps, with 2 of each kind and a few sample values per field.

The check passed.
```

The first of the two checks, call by call. The proof is left out, since this RFC doesn't change it:

```mermaid
sequenceDiagram
  actor You
  participant pnk as pnk check
  participant yml as pinky.yml
  participant search as The search
  participant app as Cabins
  You->>pnk: pnk check Cabins
  pnk->>yml: is there an inputs: for Cabins?
  yml-->>pnk: no, so 10,000
  pnk->>search: search Cabins, at most 10,000 inputs of a call
  loop from each state it can be called in
    search->>search: count the inputs of reserve: 15,625
    search->>search: choose 10,000, always the same
    loop for each chosen input
      search->>app: Cabins.reserve with that input
      app-->>search: accepted, or refused with a code
    end
  end
  search-->>pnk: no rule broke, 10,000 of 15,625 inputs tried
  pnk-->>You: passed, with 1 guard never seen to refuse<br/>and 1 call searched in part
```

### New names

| Name | Meaning |
|---|---|
| **`inputs:`** | The most inputs of one call that the search tries from one state. A bound, beside `steps:`, `per_kind:` and `states:`. "Input" is Pinky's word for what a call is given. |
| **chosen inputs** | The inputs that are tried when a call has more than `inputs:`. |
| **searched in part** | Said of a search that left inputs out, whether it stopped early or not. Not "sampled": the report already says "sample values" for the numbers given to a field. |

### The limit

**An input is one value for each field of the call.** The number of inputs is the product of how many values each field
is given. When it is at most `inputs:`, all of them are tried. When it is more, exactly `inputs:` of them are.

- **For an operation that changes or reads an aggregate, the limit is for each aggregate.** The aggregate's own id isn't
  counted. So a state with 3 ferries gets up to 30,000 calls of such an operation. The limit doesn't bound the calls of a
  whole state, or of a search.
- **For a flow, the limit is for each state.** The ids it asks for are fields like any other.
- **It is counted in each state.** A field that takes an id has more values when more aggregates exist, so a call can be
  over the limit in some states only.
- **A plain `Pinky::Id` field gets one more value for each kind of aggregate in the search:** an id of that kind that
  doesn't exist. So a new aggregate, in any module of the search, can take a call over the limit though nothing in the
  call changed.

The limit holds for every search that `pnk check` makes, the ones for the proof and for conformance (RFC 0016)
included.

### Setting it

**Most apps never set it.**

```yaml
search:
  modules:
    Fleet:
      inputs: 50_000 # RegisterFerry has 14 fields, and 10,000 inputs didn't reach a ferry with two decks
      states: 2_000
```

It is set and looked up like the other bounds (RFC 0012, "Setting them"): a whole number, at least 1, for the app or for
one module.

**Raising it only adds inputs to a call.** The first 10,000 of 50,000 are the same 10,000, because each
draw below depends on the count and on the draws before it, and never on the limit. But more inputs can reach more
states, so the search may meet `states:` sooner and cover fewer steps. The report then says so.

### Before raising `inputs:`

The search multiplies the values of all the fields in one call. So a call over the limit may be asking for too much at
once. Look at the call first. The cabin example can be written in two other ways, and neither comes near the limit.

**1. Ask only for what the rules need.** A booking keeps only the number of people, so the call can take just that:

```ruby
class Book < Pinky::Operation
  creates Booking
  emits CabinBooked
  input { field :people, Integer, min: 0, max: 54 }

  requires("someone travels", refusal: :nobody, next: "Add a traveller.") { |input| input.people.positive? }
  requires("the cabin is large enough", refusal: :cabin_full, next: "Book a second cabin.") { |input| input.people <= 4 }

  def decide(input) = [CabinBooked.new(people: input.people)]
end
```

**2. If each kind of traveller matters, add one kind at a time.** The booking then keeps the six counts, and `people` is
their sum. It is opened with one adult, and each kind has a call like this one. The search adds up the values of the six
calls, and no longer multiplies them:

```ruby
class AddSeniors < Pinky::Operation
  changes Booking
  emits SeniorsJoined
  input { field :count, Integer, min: 1, max: 9 }

  requires("the cabin is large enough", refusal: :cabin_full, next: "Book a second cabin.") do |booking, input|
    booking.people + input.count <= 4
  end

  def decide(_booking, input) = [SeniorsJoined.new(count: input.count)]
end
```

Without the flow, with 5 steps and 2 of each kind, every input tried, and the rule "a cabin holds four people" proved in all
three:

| Design | Inputs of the largest call | Calls in the whole search | The guard loosened to 5 people |
|---|---|---|---|
| six fields in one call | 15,625 | 78,125 | found by the search |
| one field | 5 | 15 | found by the proof only |
| one kind at a time | 4 | 15,109 | found by the search, with the calls that lead to it |

**What each one costs:**
- **One field gives the search fewer numbers.** It tries 0, 1, 2, 53 and 54 people, and never 5. The proof covers the
  others for a rule of the aggregate. It doesn't cover a rule of a flow: with the rule about four people on `Reserve` only,
  and the guard loosened, the check passed. So such a rule needs a test at its limit.
- **One kind at a time creates a booking before everyone is in it.** That has to make sense in the domain. A run also takes
  more steps to reach the same booking.

**When neither fits, raise `inputs:`.** The printer in the Motivation is such a case. Its 14 fields describe one thing and
arrive together, and its rules compare some of them. Splitting the call would create printers that aren't complete, only to
suit the checker (Alternative 8).

### Which inputs are chosen

The choice is part of what Pinky guarantees, so it is written here in full. **Changing it needs an RFC.**

**1. Every input has a place,** from 0 to the count less one. The fields are in the order they are declared, and the last
one varies fastest. That is the order in which the search makes inputs today. A field's values are in the order in which
the search gives them: integers from the lowest, strings `""` then `"a"`, and ids in the order of creation, then the ones
that don't exist.

**2. The places are shuffled, and the first `inputs:` of them are taken.** The shuffle is Fisher and Yates's, stopped
once it has enough:

```ruby
# The nth output of SplitMix64, from the seed 0.
def word(n)
  z = ((n + 1) * 0x9E3779B97F4A7C15) & 0xFFFFFFFFFFFFFFFF
  z = ((z ^ (z >> 30)) * 0xBF58476D1CE4E5B9) & 0xFFFFFFFFFFFFFFFF
  z = ((z ^ (z >> 27)) * 0x94D049BB133111EB) & 0xFFFFFFFFFFFFFFFF
  z ^ (z >> 31)
end

# `limit` different places among `count`.
def places(count, limit)
  words = (count.bit_length + 63) / 64 + 1
  moved = {}
  (0...limit).map do |i|
    number = (0...words).reduce(0) { |all, w| (all << 64) | word(i * words + w) }
    at = i + number % (count - i)
    place = moved.fetch(at, at)
    moved[at] = moved.fetch(i, i)
    place
  end
end
```

`word(0)` is `0xE220A8397B1DCDAF`, and `places(250_000_000, 3)` is `[213382260, 62826837, 138310848]`.

- **The same everywhere.** It uses whole numbers only, and nothing of the machine, the clock or Ruby's own `Random`. The
  10,000 places among 250,000,000 are the same on Ruby 3.3.6, 3.4.4 and 4.0.9.
- **No input is drawn twice,** so the cost doesn't depend on how close the count is to the limit. 10,000 places took 20 to
  50 ms, among 10,001 as among 9 × 10²⁷. They are worked out once for each count and kept.
- **Memory stays low.** An input is made from its place when its call is made, so the whole list never exists. For
  250,000,000 inputs, choosing 10,000 places took about 0.6 MB, and the list that is kept takes 87 KB.
- **States with the same count get the same places.** So a longer run doesn't try the inputs that were left out. Only a
  higher `inputs:` does.

### What "searched" then means

RFC 0012 defines two words that would be false for such a search. They become:

| Word | Meaning |
|---|---|
| **exhausted** | The search reached every state within its bounds, **and left no input out**. |
| **steps covered** | The last level that the search completed: every state reachable in that many steps **with the inputs that were tried** was reached and checked. |

For a search that left nothing out, both mean what they meant.

**"Stopped early" keeps its one meaning:** the search met `states:`. A search that left inputs out has words of its own:

```text
searched in part: some inputs were left out
  Fleet::RegisterFerry: 10,000 of 250,000,000 inputs were tried.
  Every state reachable in up to 5 steps with the inputs tried was checked, with at most 1 aggregate of each kind.
  Next: to try more, raise inputs: above 10,000 in pinky.yml.
```

- **Every call over the limit is listed,** with the largest count it had in a state.
- **When the search also stopped early, the report says both,** and "with the inputs tried" stands in both. Its `Next:`
  line about lowering `steps:` no longer says that the search then finishes. It says that it no longer stops early.
- **The check doesn't fail for it,** for RFC 0012's reason: no rule broke in any run explored, and the smaller claim is
  the one recorded.
- **The last line of `pnk check` counts these calls,** whether the check passes or fails, since many people read only that
  line: "The check passed, with 1 call searched in part, listed above."

**Every rule that is "searched" by that search says it,** and not only the rules of the call. Another rule may break only
in a state that a left-out input leads to.

> searched in part, up to 5 steps, with 1 of each kind and a few sample values per field, and 10,000 of the 250,000,000
> inputs of Fleet::RegisterFerry

It is no new guarantee level (RFC 0007). The level is still `:searched`, with a smaller claim beside it, and
`accept: :searched` accepts it.

With several such calls, a level names the one with the most inputs, and says how many others there are. A rule that is
proved doesn't change: a proof covers every input.

### The values that count as tried

RFC 0012, RFC 0016 and RFC 0017 record the values that each input was given. For a call over the limit, **the contract
records only the values that some chosen input had,** in any state.

Pinky could instead make sure that each value is in at least one chosen input. It doesn't, for three reasons:
- it can't hold for every setting, since `inputs: 3` can't try five values of a field;
- it would add a second rule to the choice, for something that hardly happens at the default. In the call with 250,000,000
  inputs, every one of the 59 values was in a chosen input;
- being tried once says little, when ten other fields have to be right in the same call. It would look like more than it
  is.

RFC 0016's rule stays: a value that was tried, is still allowed and is no longer tried is a weakening. `keep:` under
`tried_values:` gives a value back to its field, but not to a chosen input. If no chosen input has it, it doesn't count
as tried, and `Next:` says to raise `inputs:`.

### When something was never seen

This holds for everything that the check reports as never seen: a call never accepted, a guard that never refused, an
aggregate never created, a status never reached, and a line of a machine never taken. The input that shows it may be one
that was left out.

**When a call that could have shown it is over the limit, `Next:` names `inputs:` first,** with that call, and then the
other settings that may have hidden it. It doesn't say that no higher bound helps, and it doesn't say to remove the guard.

**Which calls could have shown it:** the call itself, or the flow it is a part of, and every other call of the same
search, since a left-out input can lead to a state that the call needed. `Next:` names the call itself when it is over
the limit, and otherwise the ones that are.

**Why it matters most for a guard.** A flow takes six whole numbers from 0 to 100, so it has 15,625 inputs. A guard of its
part asks that the basket has a unit in it, and a rule of the flow says the same. Only six zeros make the guard refuse, and
they aren't among the 10,000 chosen inputs. With today's words, the check says that the guard never refused, that no higher
bound helps, and to remove it. Without the guard, the check still passes, though six zeros now break the rule. No proof
covers a flow's rule, so nothing else would notice. The report has to say this instead:

```text
the guard "the basket has a unit in it" of Baskets::Fill never refused a call
Next: raise inputs: above 10,000 in pinky.yml, since Baskets::Order was tried in part.
```

Two things don't change. A rule that needs a call that was never accepted isn't "searched" (RFC 0007). And when the prover shows that
no text the search tries gets past a guard, `Next:` still says that, since no bound helps.

An unconfirmed case of the proof names `inputs:` too, as one reason why no run reached it.

### In the contract, and in `pnk diff`

The contract file records `inputs:` with the other bounds. For each call over the limit, it records its fields in their
order, and how many values each one was given. How many ids there are depends on the state, so a field that takes an id
has no number. The count of inputs is in the report, and not in the file.

**For every call that the search made, over the limit or not, a plain `Pinky::Id` field has the names of the kinds it is
given,** in the search's order. Their number alone wouldn't show that one kind took the place of another. And a call under
the limit needs them too, so that a later file can show that a kind is new. The price is that a new kind of aggregate
changes the contract file of each module in the search that has such a call.

`exhausted` is false, also when all the steps are covered.

| Change | `pnk diff` |
|---|---|
| `inputs:` is lower | **weakening**, as for every bound |
| A call that was tried whole is now over the limit, and what it is given changed: a field, the number of values of a field, or the kinds of a plain id | **weakening**, even if it gets more inputs than before, and also when a bound is higher too |
| A call that was tried whole is now over the limit, and what it is given is the same, as after a higher `steps:` or `per_kind:` | shown |
| A value that is still allowed is in no chosen input any more | **weakening** (RFC 0016) |
| A call over the limit has a new field, a new value, or its fields in another order | shown |
| `values:` goes from `field_limits` to `field_limits_and_samples`, for a call over the limit before and after | shown. For a call under the limit before and after, it stays compatible (RFC 0017) |
| The search has another kind of aggregate, or its kinds in another order, for a call over the limit with a plain `Pinky::Id` field | shown |
| A call over the limit is new, or the search made it for the first time | shown |

**Why a higher `steps:` or `per_kind:` isn't a weakening here.** What a call is given depends on the call and on the state,
and not on those bounds. So from each state that the smaller search reached, the call has the same inputs as before. Only
new states, with more ids, take it over the limit. Every run that was played still is, which is RFC 0012's reason for not
calling a higher bound a weakening. If the search now stops earlier and covers fewer steps, that is still one.

**How `pnk diff` tells them apart.** It compares the call in the two files: the same fields, as many values for each, and
the same kinds for each plain id. For a call that was tried whole, the number of values is that of the values tried, which
RFC 0016 already records. When all of that is the same, only the states can have more ids, whatever the reason. When
something differs, or a file doesn't say, it is a weakening.

**One small change can replace nearly every chosen input, or all of them.** In the call with 250,000,000 inputs, this many
of the 10,000 stayed the same:

| Change | The same |
|---|---|
| one more value in one field | 2 |
| a new last field, with 2 values, or with 5 | 0, or 1 |
| the first field moved to the end | 0 |
| two fields with 5 values each change places | 2,000 |
| `values:` goes from `field_limits` to `field_limits_and_samples` | 0 |

For a new field, "the same" means the same values in the 14 fields that were there. **So a finding can go away though
the code is no better,** and one can appear though it is no worse.

**That is shown, and isn't a weakening.** Neither choice contains the other, so neither one claims more. If it counted as a
weakening, every new field in such a call would be one, and the author could do nothing about it. What a reader sees is:

```text
Fleet::RegisterFerry is tried in part, and its chosen inputs changed: it has the new field deck_count.
  The inputs tried before may not be tried any more. A run that broke a rule can be gone without a correction.
Next: if a search found a run with this call that broke a rule, write that run as a test.
```

The test keeps the input that the next choice may lose. The message ends with the same `Next:` whatever changed the choice.

**Under `ratchet:`,** `search:` takes `inputs:`, as it takes `steps:`. It lets calls with more than that many inputs be
tried in part, once and with a reason. Without it, a call could never gain the field that takes it over the limit. A call
that goes over it only because a bound was raised needs no entry, since that isn't a weakening.

```yaml
ratchet:
  Fleet:
    search: { inputs: 10_000, because: "a ferry now has two decks, and RegisterFerry has 14 fields" }
```

### What it amends

| Where | What changes |
|---|---|
| RFC 0012, "New names" and "Setting them" | A fourth bound, `inputs:`. "Exhausted" and "steps covered" as defined above. |
| RFC 0012, "The defaults" | `inputs:` is 10,000. An operation with 15,625 inputs on one aggregate is now tried in part. |
| RFC 0012, "A search that stops" | A search can be incomplete without stopping early, and has its own words. |
| RFC 0012, "In the contract" | The bounds include `inputs:`. A call that goes over it because what it is given changed is a weakening. |
| RFC 0012, "Left to later RFCs" | "A cap on calls" is answered for one call. A cap on a whole search isn't added. |
| RFC 0017, "The level says it" | The sentence also says which inputs were left out. `values:` is applied first, and the inputs are counted after it. |
| RFC 0017, "A finding names `values:`" | When a call that could have shown it is over the limit, `inputs:` is named before `values:`. |
| RFC 0017, "In `pnk diff`" | For a call over the limit, only the values in a chosen input count as tried, and going back to samples is shown. |
| RFC 0008, "Comparing two contracts" | A call that goes over the limit because what it is given changed is a weakening. |
| RFC 0008, "The contract file" | It also records the kinds of each plain id field. |
| RFC 0016, "Loosening it" | `search:` takes `inputs:`. A value under `keep:` counts as tried only when a chosen input has it. |

### What this costs

- **A bug that needs a rare combination can be missed.** The app's register call accepts 1 input in 1,085. A call that
  accepts 1 in 1,000,000 would most likely have none among 10,000, and the report would say that it was never accepted.
- **A large app still has to lower `states:`.** The limit bounds one call from one state. The app above made 10,000 calls
  of its second large operation for each printer in each state. At the default of 200,000 states, we expect hours.
- **The proof takes as long as before.** For that app, it is nearly all of the check.

## Contract changes

- `pinky.yml`: takes `inputs:` under `search:` and each module — an app can try more of a call, or less. *Compatible.*
- `pinky.yml`: `search:` under `ratchet:` takes `inputs:` — a call may go over the limit on purpose. *Compatible.*
- The contract file: records `inputs:`, for each call over the limit its fields and how many values they had, and for
  every plain id field the kinds it is given — it is part of the claim. *Compatible*: the format is provisional.
- The contract file: `exhausted` can be false with every step covered — inputs were left out. *Compatible*, for the same
  reason.
- `pnk diff`: a call that goes over the limit because what it is given changed is a weakening — it was tried whole, and
  isn't any more. *Compatible*: no release
  has the command.

## Rule changes

- **Weaker:** a call with more than 10,000 inputs that a search could finish is now tried in part. RFC 0012's example, six
  integer fields with five values each, has 15,625. `inputs: 15_625` gives the old search back.
- **Stronger:** an app with a call that no search could finish now gets its rules searched, in part.

From the first release, a change to the default or to the choice changes what Pinky guarantees, and needs an RFC.

## Migration path

None: nothing is released. An app with a call over the limit reads it in the report, and can raise `inputs:`.

## Prior art

**Measurements,** made with throwaway changes to the search, on Pinky at `795cd70`, Ruby 3.4.4, on a shared 10-core Mac.
Each search ran once. The scripts are in the pull request. Every number that depends on the choice is from the one
written above, except those of two runs marked **earlier choice**. They used a first version, which drew places from the
same generator and drew again when one came twice. They show time, and nothing here rests on which inputs it chose.

**The register call, from the empty system.** It has 14 fields and 250,000,000 inputs, and accepts 230,400 of them.

| Inputs tried | How many | Printers registered |
|---|---|---|
| this RFC's | 10,000 | **7** |
| this RFC's, worked out without a search | 1,000 | 2 |
| the first ones, in today's order | 10,000 | 0 |
| `values: field_limits`, all | 16,384 | 0 |
| every pair of values at least once | 46 | 0 |

**The properties of the choice,** checked by running it: the 10,000 places are all different, the 5,000 places for a limit
of 5,000 are the first 5,000 of them, and Ruby 3.3.6, 3.4.4 and 4.0.9 give the same list.

**Why 10,000.** The same choice was worked out from 200 other starting points, without a search. With 1,000 inputs, 82 of
them registered no printer. With 3,000, 10 of them. With 10,000, each registered at least 3.

**A bug it finds.** The guard was loosened on purpose, to allow a temperature equal to its cut-off. A search of one step
found the broken rule.

**What it covers.** The 10,000 inputs contain every pair, every triple and every group of four values that the 14 fields
can have. So no value is in no chosen input. The same holds for the app's second large call, with
50,000,000 inputs: each of its 54 values was in one.

**The module, with 1 printer:**

| Bounds | Result | Time | Memory | Load |
|---|---|---|---|---|
| 2 steps | every step covered, 4,215 states | 15 s | 61 MB | 35 |
| 5 steps, 5,000 states | stopped early, 2 steps covered, **every operation accepted** | 251 s | 99 MB | 36 falling to 22 |

**The whole check, earlier choice,** ran once, at 3 steps and 2,000 states: 2,516 s and
482 MB. The proof took about 2,390 s of it, and proved all 70 rules. The proof doesn't use the choice.

**Three other apps,** and the same app's second module, have no call over the limit with the settings they were run with.
Their largest had 7,938 inputs. So their searches don't change, whatever the choice is.

**A higher bound loses no run.** The limit was set to 5,000 for one app, so that its largest call goes over it only in the
larger search. From 3 steps to 4, and from 1 of each kind to 2, every call from every state of the smaller search was in
the larger one, with the same inputs: 884 and 1,240 pairs of a call and a state. With 2 of each kind and `states: 200`, the
larger search stopped early, covered 3 steps in place of 4, and 767 of the 1,240 were gone.

## Grounding

- **Kuhn, Wallace and Gallo, "Software Fault Interactions and Implications for Software Testing" (2004).** In the systems
  they studied, a failure needed at most six conditions together, and most needed one or two. Combinatorial testing, such
  as pairwise testing (Cohen and others, "The AETG System", 1997), rests on that kind of result. **Departure:** we don't
  build a set of inputs that covers every pair. Their result is about what makes a call fail once it runs. Here a guard
  refuses a call before that, unless 11 of its 14 fields are right together. The 46 inputs that cover every pair register
  no printer. A larger, scattered choice got past the guards, and in this call it covers the groups of four as well.
- **Claessen and Hughes, "QuickCheck" (2000).** Random inputs find bugs at low cost, and the user has to see how they were
  spread. **Departure:** the seed is fixed, so that the same code gives the same contract (RFC 0008). The price is that
  another run doesn't try anything new.
- **Jackson, *Software Abstractions*, the small scope hypothesis.** It speaks of a small scope searched to the end. This
  search isn't, so it may not borrow the words. Hence "in part", and `exhausted: false`.
- **Biere, Cimatti, Clarke and Zhu, "Symbolic Model Checking without BDDs".** A bounded check speaks only of runs up to
  its bound. "Steps covered" now names both of its bounds: the steps, and the inputs.
- **Ousterhout, *A Philosophy of Software Design*, ch. 8.** A setting pushes a decision onto the user. This one has a
  default that most apps never meet, and the report names it only when it matters.
- **Steele, Lea and Flood, "Fast Splittable Pseudorandom Number Generators" (2014),** for SplitMix64, and **Knuth, *The
  Art of Computer Programming*, vol. 2, section 3.4.2,** for the shuffle. Both are established and short enough to write
  out here. Ruby's own `Random` isn't used, because its results would then be part of Pinky's promise.

## Alternatives

1. **Do nothing.** An app with one such call gets no answer for the whole module.
2. **Don't make a call that is over the limit, and say so.** It is less code, and there is no choice to explain. But no
   printer would ever exist in the search, so nothing after it would be searched, and a guard that refuses too much would
   go unseen.
3. **The first inputs in today's order.** The first 125,000,000 all have an empty name, which a guard refuses.
4. **Every pair of values at least once.** 46 inputs, and no printer. See Grounding.
5. **A cap on the calls of the whole search.** It would follow time more closely. But one number doesn't fit both kinds of
   app: a search that another app relies on makes 61 million calls, and this app took 888 s for its first 10 million
   (earlier choice). It also doesn't say which inputs to try first.
6. **A limit on time.** The result would depend on the machine (RFC 0008).
7. **Search only the calls that an app names (#140).** Without the register call, there is no printer. With it, the problem
   is the same. It stays a separate need.
8. **Ask the app for smaller calls.** The domain registers a printer with all its data at once. Splitting that would create
   printers that aren't complete, only to suit the checker.
9. **A default of 20,000.** More room below the limit, for up to twice the calls in the app that needs it. 10,000 already
   registered a printer from every starting point tried.
10. **Choose other inputs in each state.** Longer runs would then try more of them. But a call that is made again from an
    equal aggregate, in another state, would rarely be the same call, and the search makes such a call only once today.
    Which inputs were tried would also be harder to say.

## Unresolved questions

None that block acceptance.

## Discussion

### First round

The leads of a to-do app and of a shop reviewed, and those of a social network and of the app for 3D printers commented.
The to-do app's lead approves. The shop's lead asked for one change, the only blocker.

**A shop's lead:**
- **Blocker:** the draft spoke only of calls that were never accepted. For a guard that never refused, today's words would
  tell an app to remove a guard that works. It ran one, on six numbers, with this RFC's
  limit and choice put over the search. Taken: the section now holds for everything
  never seen, and its example is there.
- Going from `field_limits` to samples also replaces the chosen inputs, and so does a new kind of aggregate where a field
  is a plain id. Taken: both are shown. It suggested recording how many kinds there are. The file records their names, so
  that another kind in the same place shows too.
- It agrees that a changed choice is shown and isn't a weakening.

**A to-do app's lead:**
- The last line of `pnk check` has to count the calls searched in part, because a newcomer stops reading at "The check
  passed". Taken. The shop's lead seconded it.
- `pnk diff` should say to write the run as a test, at the moment it matters. Taken, as its `Next:`. The shop's
  lead seconded it.

**A social network's lead:**
- 10,000 is fine as the default, though one more text field would take its largest call over. The default stays.
- A plain id field gets a value for each kind, so a call can cross the limit with no change of its own. Taken, under "The
  limit".

**The lead of the app for 3D printers:**
- An answer that needs a lower `states:` is better than none, and doesn't replace its own search tests: they cover 5
  steps. It guessed that the search spends its states on seven registered printers. The maintainer ran the prototype once
  with `inputs: 210`: all 5 steps were covered in 1,156 states, with one printer. But its second large call was then never
  accepted, so that is a smaller claim in another way.
- It would like an app to name the inputs that one call is tried with. That is left for after v0.1.0.

**The maintainer:** a higher `steps:` or `per_kind:` that takes a call over the limit loses no run. The revised draft
called it a weakening. Corrected: it is shown, and the contract file records what tells it apart.

**Second look:** the shop's lead approves, by reading: the blocker is settled.

**Sophie (decider)** asked for an example of someone using what is proposed, and for a diagram of the calls. Both are at the
start of Design. They change no decision. She also asked for a Scope section (RFC 0026). It takes in what "Unresolved
questions" listed as not decided here.

She then asked how the app could be written to avoid so many inputs, since the example looks like a bad design. Taken:
"Before raising `inputs:`" shows two ways, with what each costs, and the example says that it isn't a model. No rule changes.
