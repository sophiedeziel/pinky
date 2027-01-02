# The keywords of an app

This page lists every keyword that an app writes: what it is, its arguments, an example, and what it refuses.

| In | Keywords |
|---|---|
| [A module](#a-module) | [`extend Pinky::BoundedContext`](#extend-pinkyboundedcontext), [`exposes`](#exposes) |
| [An event](#an-event) | [`field`](#field) |
| [An aggregate](#an-aggregate) | [`field`](#field), [`invariant`](#invariant), [`machine`](#machine) with [`on`](#on-in-a-machine), [`evolve`](#evolve) with [`creates`](#creates-in-evolve) and [`on`](#on-in-evolve) |
| [An operation](#an-operation) | [`creates`, `changes`, `reads`](#creates-changes-reads), [`input`](#input) with [`field`](#field), [`requires`](#requires), [`emits`](#emits), [`decide`](#decide), [`ensures`](#ensures), [`answers`](#answers) |
| [A flow](#a-flow) | [`part`](#part), [`ensures`](#ensures-in-a-flow) |
| [A listing](#a-listing) | [`reads`](#reads-in-a-listing), [`input`](#input) with [`field`](#field), [`where`](#where), [`answers`](#answers) |
| [Options of guards and rules](#options-of-guards-and-rules) | [`refusal:`](#refusal), [`next:`](#next), [`accept:` and `because:`](#accept-and-because) |

The examples are parts of one app, a ferry company. `Passes` sells passes with prepaid rides, `Crossings` boards
passengers on sailings, and `Cards` keeps the numbers of loyalty cards. For what the words mean, see the
[glossary](glossary.md).

**When a mistake shows.** "Refuses" lists what Pinky doesn't accept in a declaration. It raises an `ArgumentError` that
ends with a `Next:` line, at one of two moments:

- **as the app loads,** for what is wrong in one line, and for an operation that `creates` or `changes` and has no `emits`
  or no `decide`;
- **at the first use,** marked "(first use)" below, for lines that don't fit together. The first use is the first call, or
  `pnk check`. For a listing it is the first call or `pnk explain`, since `pnk check` never runs one.

An option that the keyword doesn't have, or a missing sentence or type, gets Ruby's own `ArgumentError`, without a `Next:`
line.

A mistake that only shows while a call runs, such as a guard that gives a number, raises `Pinky::Violation`. Nothing is
stored then.

**No inheritance.** An aggregate, an operation, a flow or a listing can't inherit from another one.

## A module

### `extend Pinky::BoundedContext`

Makes a Ruby module one of the app's modules. Its classes and other constants are private, except the operations, flows and
listings that it exposes. A method of the module itself, written with `def self.`, stays public.

**Arguments:** none.

**Example:** see `exposes`.

**Refuses:** a class, and `include` in place of `extend`. In an app loaded with `Pinky.load_app`, also a module outside
its own file under `app/`, unless it is in `test/`.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md), [RFC 0014](../../rfc/0014-a-pinky-module-outside-app.md)

### `exposes`

Names what others may use. A call takes its name from the class, in small letters: `:show_pass` runs `ShowPass`.

**Arguments:**

| Argument | What it is |
|---|---|
| names | One Symbol or more. |
| `to: :flows` | Optional. Any module's flow may use these operations as parts, and nobody can call them alone. |

Without names, it returns those declared: `Passes.exposes` gives `[:issue, :show_pass]`.

**Example:**

```ruby
module Passes
  extend Pinky::BoundedContext
  exposes :issue, :show_pass
  exposes :use_rides, to: :flows
end
```

**Refuses:**

- a second line of the same form: name everything in one;
- a name that isn't a Symbol in small letters, or that is given twice, in one line or in both;
- a name that every module has as a method already, such as `:name`;
- a name that no operation, flow or listing of the module has;
- a flow or a listing with `to: :flows`;
- any other value of `to:`.

**Four names to avoid:** `method_missing`, `const_added`, `method_added` and `singleton_method_added`. Ruby calls
methods with these names itself, with one Symbol. So a call that is wrongly given one Symbol without a name isn't
refused with `:invalid_input`. If `Passes` exposed `:method_added`, `Passes.method_added(:x)` would give `nil`, and so
would `singleton_method_added`. `method_missing` raises Ruby's `NoMethodError`. `const_added` raises an error, or
gives the module itself when the Symbol names a constant that the module has, such as a limit. With its inputs given
by name, such a call works.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md), [RFC 0015](../../rfc/0015-use-the-established-names.md)

## An event

A class under `Pinky::Event`: something that happened to one aggregate, named in the past tense. Its only keyword is
`field`, and it may have none.

### `field`

Declares one named value. It is written in an event, in an aggregate, and in the `input` block of an operation or a
listing. Every field is required.

**Arguments:**

| Argument | What it is |
|---|---|
| name | A Symbol. |
| type | `Integer`, `String` or `Pinky::Id`: see below. |
| `min:`, `max:` | Optional, for an `Integer` only. Whole numbers. Both limits are allowed values. |

| Type | What it takes |
|---|---|
| `Integer` | A whole number. Not `1.0`, and not `true`. |
| `String` | UTF-8 text, or US-ASCII, which is part of it. An empty text is allowed. It has no limit on length. |
| `Pinky::Id` | The id of an aggregate, of any kind. Pinky makes ids: an app can store, pass and compare them, and nothing more. |

**Example:**

```ruby
class PassengersBoarded < Pinky::Event
  field :passengers, Integer
  field :last_pass_id, Pinky::Id
end
```

**Refuses:**

- a name that isn't a Symbol, or that is declared twice;
- a name that every value has as a method already, such as `:hash` or `:method`;
- any other type;
- `min:` or `max:` on another type than `Integer`, one that isn't a whole number, or a `min:` above the `max:`;
- in an `input`, the name `:pinky`, which is reserved.

**A value that doesn't fit:** in a caller's input, the call is refused with `:invalid_input`. In an event or a state, it is
a bug in the app's code, so it raises `Pinky::Violation`.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md)

## An aggregate

A class under `Pinky::Aggregate`: a thing with an identity, whose rules hold as a whole. Its values are declared with
[`field`](#field). You can add methods of your own, such as `places_left`.

### `invariant`

Declares a rule about one aggregate, which must hold after every call.

**Arguments:**

| Argument | What it is |
|---|---|
| sentence | A String that says the rule. |
| `refusal:`, `next:`, `accept:`, `because:` | Optional: see [Options of guards and rules](#options-of-guards-and-rules). |
| block | Takes the aggregate, and gives `true` or `false`. |

**Give it a `refusal:` when a guard keeps it:** the code of that guard. Otherwise `pnk check` may call the guard too strict.
See [`refusal:`](#refusal).

**Example:**

```ruby
invariant("no more passengers are aboard than the ferry carries", refusal: :full,
          next: "Choose a later sailing.") { |sailing| sailing.aboard <= sailing.capacity }
```

**Refuses:** a blank sentence, a missing block, a block that needs a second value, and the same sentence twice in one
aggregate. To compare with the state before, write an [`ensures`](#ensures) in the operation. A block that gives anything
other than `true` or `false` raises `Pinky::Violation` during the call.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `machine`

Declares the aggregate's status, and which events may happen in each one: a state machine. The aggregate gets a method
with the machine's name, which gives the status as a Symbol. Only the machine writes it.

Pinky derives a guard from it, the **status guard**. When none of the events that an operation emits may happen in the
current status, the call is refused.

A machine needs an [`evolve`](#evolve) with a line for each of its events, even one without a block.

**Arguments:**

| Argument | What it is |
|---|---|
| name | A Symbol, such as `:status`. |
| `refusal:` | Required. The code for a call that comes in the wrong status. |
| `next:`, `accept:`, `because:` | Optional: see [Options of guards and rules](#options-of-guards-and-rules). |
| block | One `on` line or more. |

**Example:**

```ruby
machine :status, refusal: :not_boarding, next: "Choose a sailing that is boarding." do
  on SailingScheduled, to: :boarding
  on PassengersBoarded, from: :boarding
  on SailingDeparted, from: :boarding, to: :departed, refusal: :already_departed
end
```

**Refuses:** a missing `refusal:` or block, a second machine, and a name that the aggregate has as a field or a method
already.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `on`, in a machine

Declares that an event may happen in a status, and where it leads.

**Arguments:**

| Argument | What it is |
|---|---|
| event | The event's class. |
| `from:` | The status it may happen in, a Symbol. Left out for an event that creates the aggregate. For several statuses, write one line each. |
| `to:` | The status it leads to, a Symbol. Left out when the status stays the same. |
| `refusal:`, `next:` | Optional. They replace the machine's own when a call is refused because this event may not happen. With either one here, the machine's `next:` isn't used. |

**Example:** see `machine`. A sailing that has departed can't depart again:

```ruby
Crossings.depart(sailing_id: sailing)
# refused :already_departed: needs: the sailing is boarding (it is departed)
```

**Refuses:**

- a line with neither `from:` nor `to:`, or a status that isn't a Symbol;
- two lines for one event from the same status: an event leads to one status;
- `refusal:` or `next:` on an event that creates, or on two lines of the same event;
- (first use) an event that `evolve` has and the machine doesn't, or the reverse;
- (first use) `from:` on an event that creates, or none on one that doesn't;
- (first use) a `from:` that no event leads to.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `evolve`

Says what each event does to the aggregate, with one `creates` or `on` line per event. The blocks must have no side
effects.

**Arguments:** a block with the lines.

**Example:**

```ruby
evolve do
  creates(SailingScheduled) { |event| new(name: event.name, capacity: event.capacity, aboard: 0) }
  on(PassengersBoarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
  on SailingDeparted
end
```

**Refuses:** a line for something that isn't an event, and two lines for one event.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `creates`, in `evolve`

Makes the aggregate from its first event.

**Arguments:** the event's class, and a block that takes the event. The block ends with `new(…)`, with a value for every
field.

**Example:** see `evolve`.

**Refuses:** a missing block. A block that gives something other than the aggregate, or a value that doesn't fit a field,
raises `Pinky::Violation` during the call.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md)

### `on`, in `evolve`

Says what an event does to an aggregate that exists.

**Arguments:** the event's class, and an optional block that takes the aggregate, then the event. The block ends with
`with(…)`, which makes a copy with the fields you name changed. Without a block, the fields stay as they are.

**Example:** see `evolve`.

**Refuses:** the same as `creates`, except that the block may be missing.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md)

## An operation

A class under `Pinky::Operation`: the only way to act on an aggregate.

| | `creates` | `changes` | `reads` |
|---|---|---|---|
| The caller passes | the input | the aggregate's id and the input | the aggregate's id and the input |
| `emits` and `decide` | required | required | refused |
| `requires` | optional | optional | optional |
| `ensures` | optional | optional | refused |
| `answers` | optional | optional | required |
| The answer holds | the new id, and what `answers` names | the id, and what `answers` names | what `answers` names |

**A call is judged in this order,** and the first "no" is the answer: the input (`:invalid_input`), whether the aggregate
exists (`:not_found`), its status, then the guards as they are written.

### `creates`, `changes`, `reads`

Say what the operation does, and to which aggregate. An operation has exactly one of them.

**The id is named after the aggregate,** and nobody declares it: `changes Sailing` takes `sailing_id`, and
`creates Sailing` answers with it.

**Arguments:** the aggregate's class.

**Example:**

```ruby
class Depart < Pinky::Operation
  changes Sailing
  emits SailingDeparted

  def decide(_sailing, _input) = [SailingDeparted.new]
end
```

**Refuses:**

- a second one: an operation acts on one aggregate, and a flow on several;
- something that isn't an aggregate;
- (first use) none of the three;
- (first use) with `creates`, no event that creates the aggregate. With `changes`, one that does.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `input`

Declares the values that the caller passes, in an operation or a listing. A flow has none of its own: it asks for what its
parts need. Without `input`, there are no values to pass, apart from the id.

**Arguments:** a block with one [`field`](#field) line per value.

**Example:**

```ruby
input do
  field :name, String
  field :capacity, Integer, min: 1, max: 500
end
```

**Refuses:** what `field` refuses, and (first use) the id of the operation's own aggregate, which Pinky adds.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md)

### `requires`

Declares a **guard**: a condition under which the call may go ahead. Otherwise the call is refused, which is a normal
answer and not an error.

**Arguments:**

| Argument | What it is |
|---|---|
| sentence | A String that says what must be true. |
| `refusal:` | Required: see [`refusal:`](#refusal). |
| `next:` | Optional: see [`next:`](#next). |
| block | Gives `true` or `false`. It must have no side effects. |

**What the block takes** depends on the operation:

| Operation | Block |
|---|---|
| `changes` or `reads` | `\|record, input\|`: the aggregate first, then the input |
| `creates` | `\|input\|`: there is no aggregate yet |

With `changes` or `reads`, a block that takes one value gets the **aggregate**, whatever you call it. So
`{ |input| input.passengers … }` reads a field of the sailing. If the sailing has a field with that name, nothing raises,
and the guard tests the wrong value.

**Example:**

```ruby
requires("the pass has enough rides", refusal: :not_enough_rides,
         next: "Buy more rides, or board fewer passengers.") { |pass, input| input.rides <= pass.rides_left }
```

**Write the sentence as something that must be true.** A refusal shows it after `needs:`

| Sentence | What the caller reads |
|---|---|
| "the pass has enough rides" | needs: the pass has enough rides |
| "not enough rides" | needs: not enough rides |

The second says the opposite of what it means.

**Refuses:**

- a blank sentence, a missing `refusal:` or block, and the same sentence twice in one operation;
- `accept:` and `because:`, which are for rules;
- (first use) a block that asks for more values than it gets.

A block that gives anything other than `true` or `false` raises `Pinky::Violation` during the call.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `emits`

Names every event that `decide` may give.

**Arguments:** one event class or more.

**The order can matter.** When none of the events may happen in the current status, the first one gives the refusal: its own
`refusal:` and `next:` in the [machine](#on-in-a-machine), or else the machine's.

**Example:** `emits PassengersBoarded`

**Refuses:**

- something that isn't an event, or a second `emits` line;
- none, in an operation that `creates` or `changes`;
- (first use) an event that the aggregate's `evolve` has no line for;
- (first use) any, in an operation that `reads`.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `decide`

A method that you write: it gives the events that happen, as an array. It runs once every guard has said yes, and must have
no side effects.

**Arguments:** the aggregate, then the input, with `changes`. The input alone, with `creates`. Write them all, also those
you don't use.

**Example:**

```ruby
def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
```

**Refuses:**

- none, in an operation that `creates` or `changes`;
- (first use) one that can't take these arguments, or any in an operation that `reads`.

During the call, `Pinky::Violation` is raised for something that isn't an array, for an event that `emits` doesn't name,
for one that the machine doesn't allow, and for no event at all in an operation that `creates`. One that `changes` may
give an empty array: the call is accepted, and nothing changes.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `ensures`

Declares a **postcondition**: a rule about what is true after the call, compared with before.

**Arguments:** the same as [`invariant`](#invariant), except for what the block takes:

| Operation | Block |
|---|---|
| `changes` | `\|before, after, input\|` |
| `creates` | `\|after, input\|` |

**Give it a `refusal:` when a guard keeps it:** the code of that guard. Otherwise `pnk check` may call the guard too strict.
See [`refusal:`](#refusal).

**Example:**

```ruby
ensures("boarding takes exactly the places asked for") do |before, after, input|
  after.places_left == before.places_left - input.passengers
end
```

**Refuses:**

- a blank sentence, a missing block, and the same sentence twice in one operation;
- (first use) a block that asks for more values than it gets;
- (first use) any, in an operation that `reads`.

A block that gives anything other than `true` or `false` raises `Pinky::Violation` during the call.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `answers`

Names the values that the call gives back. It means something else in an operation that changes something than in one that
reads.

**Arguments:**

| In | A name alone | A name with a type, such as `places_left: Integer` |
|---|---|---|
| An operation that `reads`, or a listing | A field of the aggregate, or its machine's status | A method of the aggregate. The type is one that `field` takes. |
| An operation that `creates` or `changes` | A field of an event that it emits. If several events have it, the last one gives the value. | Refused |

**Example,** in a read:

```ruby
class ShowSailing < Pinky::Operation
  reads Sailing
  answers :name, :status, places_left: Integer
end
```

```ruby
Crossings.show_sailing(sailing_id: sailing)
# ok {name: "Morning", status: :boarding, places_left: 2}
```

**Refuses:**

- a second `answers` line, a name that isn't a Symbol, and the same name twice;
- (first use) none, in a read or a listing;
- (first use) a name that isn't a field, a status, or a method with its type;
- (first use) the id, where the answer holds it already: when creating or changing, and in a listing.

During the call, `Pinky::Violation` is raised for a method that gives another type, and for a call that `creates` or
`changes` and decides no event with the value.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md)

## A flow

A class under `Pinky::Flow`: several operations run in order as one transaction. All of them happen, or none does.

It has no `input` and no `requires` of its own. It asks the caller for whatever its parts need that no earlier part
answered. It answers with everything that its parts answer. The first part that refuses gives the flow's refusal.

### `part`

Adds an operation to the flow. The parts run in the order they are written.

**Arguments:**

| Argument | What it is |
|---|---|
| operation | The operation's class: one of the flow's own module, or one that another module exposes to flows. |
| `theirs: :ours` | Optional, once per name. Gives a value of the part another name in the flow. `theirs` is something the part takes or answers, its id included. |

Two parts that ask for the same name get the same value.

**Example:** the flow's `passengers` is the `rides` of `UseRides`:

```ruby
class BoardWithPass < Pinky::Flow
  part Passes::UseRides, rides: :passengers
  part Board

  ensures("every passenger who boards uses one ride") do |before, after, _input|
    before.pass.rides_left - after.pass.rides_left == after.sailing.aboard - before.sailing.aboard
  end
end
```

**Refuses:**

- something that isn't an operation;
- a new name that isn't a Symbol, that is `:pinky`, or that another rename of the same part uses;
- (first use) a flow without a part;
- (first use) a rename of a name that the part neither takes nor answers;
- (first use) another module's operation that isn't exposed to flows;
- (first use) two parts that ask for one name with different types or limits;
- (first use) two parts that create an aggregate under the same id name. Rename one, such as
  `pass_id: :second_pass_id`;
- two modules that use each other, as the app loads: a flow of each one has a part of the other, directly or through
  other modules. The message names each flow that closes the circle, and which to move. A flow that the app didn't load,
  or that got a part later, is checked at its first use.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md),
[RFC 0019](../../rfc/0019-where-a-flows-values-come-from.md), [RFC 0036](../../rfc/0036-no-circles-between-modules.md)

### `ensures`, in a flow

Declares a rule about the whole flow. It is checked after the last part, and never sees what is between two parts.

**Arguments:** the same as [`invariant`](#invariant), except that the block takes `|before, after, input|`. `before` and
`after` hold each aggregate under its id's name in the flow, without `_id`: `after.sailing`. An aggregate that the flow
creates is `nil` in `before`.

**Of another module's aggregate,** the block sees only what that module's operations that `reads` answer, those it exposes to
everyone. A listing doesn't count. Here, `before.pass.rides_left` works because `Passes` exposes `show_pass`.

**Give it a `refusal:` when a guard keeps it:** the code of that guard. Otherwise `pnk check` may call the guard too strict.
See [`refusal:`](#refusal).

**Example:** see `part`.

**Refuses:**

- a blank sentence, a missing block, and the same sentence twice in one flow;
- (first use) a block that asks for more than three values;
- (first use) a rule about another module's aggregate that no exposed read answers about.

A block raises `Pinky::Violation` during the call when it asks for an aggregate that isn't in the flow, or for a value that
another module's aggregate has and that no read exposed to everyone answers. It does too when it gives anything other than
`true` or `false`. A name that the aggregate doesn't have at all, such as a misspelled one, raises Ruby's `NoMethodError`,
also during the call.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

## A listing

A class under `Pinky::Listing`: a read over many aggregates of one kind. Its value is an array with one hash per aggregate:
the id, and what [`answers`](#answers) names.

**The order of the rows isn't promised.** Sort them yourself if you need an order.

```ruby
class SailingsWithRoom < Pinky::Listing
  reads Sailing
  input { field :passengers, Integer, min: 1 }
  where { |sailing, input| sailing.status == :boarding && sailing.places_left >= input.passengers }
  answers :name, places_left: Integer
end
```

### `reads`, in a listing

Says which kind of aggregate it lists.

**Arguments:** the aggregate's class.

**Example:** see above.

**Refuses:** something that isn't an aggregate, a second `reads` line, and (first use) none.

**Decided in:** [RFC 0006](../../rfc/0006-the-store.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `where`

Says which aggregates are listed. Without it, all of them are.

**Arguments:** a block that takes the aggregate, then the input if the listing has one. It gives `true` or `false`, and
must have no side effects.

**Example:** see above.

**Refuses:** a second `where` line, and (first use) a block that asks for an input when the listing has none. A block that
gives anything other than `true` or `false` raises `Pinky::Violation` during the call.

**Decided in:** [RFC 0006](../../rfc/0006-the-store.md), [RFC 0008](../../rfc/0008-public-surface.md)

## Options of guards and rules

| Option | `requires` | `invariant`, `ensures` | `machine` | `on`, in a machine |
|---|---|---|---|---|
| `refusal:` | required | optional | required | optional |
| `next:` | optional | optional, with `refusal:` | optional | optional |
| `accept:`, `because:` | refused | optional | optional | refused |

### `refusal:`

A code for programs, which the caller reads as `answer.refusal.code`.

**On a guard or a machine,** it is the code of the refusal. **On a rule,** it says which guards keep the rule: those that
refuse with the same code. `pnk check` uses it to find a guard that is too strict: one that refuses a call that would have
broken no rule with its code. Two guards need no rule with their code:

- one that keeps a value within a field's `min:` or `max:`;
- one on an operation that `reads`, when it is called on its own. As a part of a flow, it is judged: give the flow an
  [`ensures`](#ensures-in-a-flow) with its code.

**Takes:** a Symbol of your choice.

**Example:** in `Crossings`, the invariant above and this guard of `Board` share `:full`:

```ruby
requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.passengers <= sailing.places_left }
```

**Refuses:** something that isn't a Symbol, and Pinky's own two codes, `:invalid_input` and `:not_found`.

**Decided in:** [RFC 0004](../../rfc/0004-domain-model.md), [RFC 0008](../../rfc/0008-public-surface.md)

### `next:`

What the caller can do about a refusal, for people. The caller reads it as `answer.refusal.next`.

**A guard without a `next:`** takes the one of a rule with the same code: an invariant or the machine of its aggregate, or
an `ensures` of its operation.

**Example:** the guard of `Board` above has none, so it gives the invariant's:

```ruby
Crossings.board_with_pass(sailing_id: sailing, pass_id: pass, passengers: 3)
# refused :full: in Board: needs: everyone boarding has a place (Next: Choose a later sailing.)
```

The `next:` of a flow's `ensures` isn't passed on to the guards of its parts.

**Takes:** a String.

**Refuses:** a `next:` on an invariant or an `ensures` that has no `refusal:`.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md)

### `accept:` and `because:`

`pnk check` expects each rule to reach the highest level that Pinky can give it, and fails otherwise. `accept:` settles for
a lower level, for one rule. `because:` says why, and `pnk check` prints it.

**Takes:**

| Option | What it is |
|---|---|
| `accept:` | The lowest level that you accept: `:proved`, `:searched` or `:runtime`. |
| `because:` | A String with the reason. |

**Example:**

```ruby
invariant("the digits of a card's number add up to a multiple of 10", refusal: :wrong_number,
          accept: :searched, because: "the proof can't follow digits") { |card| card.number.digits.sum % 10 == 0 }
```

`pnk check` then passes, and says:

```text
Searched up to 5 steps, with 2 of each kind and a few sample values per field, and not proved:
  - the digits of a card's number add up to a multiple of 10 (Cards::Card)
  The app accepts it, because: the proof can't follow digits
  The prover can't follow this code: Integer#digits can't be translated for an unknown value, at app/cards/operations/register.rb:10.
  To raise it: write it with +, -, *, /, %, abs and comparisons.
```

- **A rule below the level you accept fails the check.** One above it passes, and the check says to remove the two options.
- **Code that the proof can't follow has a wider cost.** Here, `digits` also takes the proof away from the other rules of the
  module, and of those that flows link to it.
- **A flow's `ensures` doesn't need them.** Pinky can't prove one yet, so it expects only `:searched`.

[How strongly a rule holds](../explanation/how-strongly-a-rule-holds.md) says when to accept less.

**Refuses:** any other level, and `because:` without `accept:`. `pnk check` fails on an `accept:` whose `because:` is
missing or empty, even when the rule reaches a higher level.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md)

## Read more

- [Every operation is a contract](../explanation/every-operation-is-a-contract.md): the main keywords together, and what
  each check gives you
- [Why Pinky declares with a DSL](../explanation/why-a-dsl.md): what each declaration makes possible
- [Move an app to the file layout](../how-to/move-to-the-file-layout.md): which file each class goes in
