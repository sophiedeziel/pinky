# Every operation is a contract

In most apps, a rule such as "never board more passengers than the ferry carries" lives in several places: a check in
the code, a few tests, perhaps a sentence in a document. Nothing keeps them the same.

In Pinky, you declare the rule once, as code. Pinky then uses that declaration, and the code it protects, in every check
it makes.

## The contract

A ferry company boards passengers on sailings. A sailing is an **aggregate**: a thing with an identity, whose rules hold
as a whole. Boarding is an **operation**, the only way to change it.

```ruby
class Sailing < Pinky::Aggregate
  field :capacity, Integer
  field :aboard, Integer

  invariant("no more passengers are aboard than the ferry carries", refusal: :full) { |sailing| sailing.aboard <= sailing.capacity }

  evolve do
    creates(SailingScheduled) { |event| new(capacity: event.capacity, aboard: 0) }
    on(PassengersBoarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
  end

  def places_left = capacity - aboard
end
```

```ruby
class Board < Pinky::Operation
  changes Sailing
  emits PassengersBoarded
  input { field :passengers, Integer, min: 1, max: 50 }

  requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.passengers <= sailing.places_left }

  def decide(_sailing, input) = [PassengersBoarded.new(passengers: input.passengers)]
end
```

The idea is Bertrand Meyer's **Design by Contract**, and so are most of the words:

| In Pinky | Design by Contract | What it says |
|---|---|---|
| `requires`, a guard | close to a precondition | when a call may go ahead. Otherwise it is refused, with a reason |
| `ensures` | postcondition | what is true after the call, compared with before |
| `invariant` | invariant | what is true of the aggregate after every call |

A guard is like a precondition, except that failing it is a normal answer and not a bug.

`Board` has two more parts. `decide` says what happens, as a list of **events**, which are facts such as "3 passengers
boarded". `evolve` says what each event does to the sailing.

A `String` field holds UTF-8 text, and US-ASCII, which is part of it. Text in any other encoding is refused, and the
`Next:` line says to encode it as UTF-8 first. So Pinky never changes a text's encoding for you, and every text it keeps
is in the same one.

**The guard and the invariant look like the same rule written twice.** They aren't. The invariant is what must stay
true. The guard is how this operation keeps it. Because they are separate, Pinky can compare them and find a guard that
is wrong.

## One set of code, three checks

The guard, `decide`, `evolve` and the rules are plain Ruby without side effects: no clock, no database, no network. So
the same code can run in three ways:

1. **At runtime,** on every call. Pinky checks every rule before it stores anything.
2. **In a search,** which starts from an empty system and plays every sequence of calls up to a set length, with a few
   values for each input. The standard name is **bounded model checking**.
3. **In a proof,** which runs the code with unknown values instead of numbers. It asks a solver, Z3, whether any value
   could break a rule.

**The proof covers one step at a time.** It shows that a new sailing keeps the rule, and that any one call on a sailing
that keeps the rules leaves one that still does. So the rule holds after any number of calls. This is **induction**.

**The checks run the code itself.** Some tools ask you to write a model of your app, and check the model. They can
prove the model right while the app does something else. Pinky checks the functions that your app calls in production,
so what a check finds is about the code.

**But the rules are written by whoever writes the code.** A guard and its rule, loosened together, pass every check. So
an app can also have a **spec**: a second description on purpose, in TLA+, that a person writes before the code. The
two then have to be kept the same. Pinky compares the code with its spec, and that comparison is called
**conformance**. Its report in `pnk check` isn't built yet
([#183](https://github.com/sophiedeziel/pinky/issues/183)). [Work from a spec](../how-to/work-from-a-spec.md) shows the
whole way.

This has a price. Only code without side effects can be checked this way, so what the outside world knows, such as the
time, has to come in as input.

## What each check gives you

Suppose the guard on `Board` forgets who is already aboard, and compares with `sailing.capacity`. A ferry has 4 places
and 3 passengers aboard, and 3 more ask to board. The guard says yes. At runtime, the invariant stops the call, with a
`Pinky::Violation`:

```text
Crossings::Board broke the rule "no more passengers are aboard than the ferry carries".
Next: the guard "everyone boarding has a place" let this call through: tighten it.
```

Nothing is stored, so the ferry isn't overloaded. But a user met the bug before you did. The two other checks are there
to find it first.

| Check | What it gives | What it doesn't |
|---|---|---|
| **Runtime** | A call that would break a rule is never stored. | It finds the bug only when someone makes that call. |
| **Search** | The exact calls that lead to the bug. It also finds a guard that is too strict, and refuses for nothing. | It says nothing beyond its bounds, such as a longer sequence of calls or a number it didn't try. |
| **Proof** | The rule holds for every value, not only those tried. | It can't tell that a guard is too strict. It also can't follow all Ruby, and then the rule isn't proved. |

The search and the proof need each other. A ferry that refuses everyone is never overloaded, so a proof is content with
it. The search shows the passenger who was turned away from an empty seat.

**None of them knows what you meant.** If you never write the rule, nothing checks it. The search and the proof also
trust that your code really has no side effects, and the proof trusts Z3 and Pinky's own translation of Ruby.

## What works today

All three do. Every rule is checked at runtime, on every call. [`pnk check`](../reference/pnk.md#pnk-check-module) runs the
search and the proof, and fails when it finds a bug.

The proof covers the rules of an aggregate, and an `ensures` on an operation. It can't prove an `ensures` on a flow, which
runs several operations as one, yet. The search tries those.

The proof follows a text compared with a known one, as in `kind == "ferry"`, or with another one, its length, and
whether it is blank. It can't follow anything else about a text yet, such as `start_with?`. A rule written that way
isn't proved, and Pinky says why. It is still checked at runtime. It can also [cost other rules their
proof](how-strongly-a-rule-holds.md#code-that-the-proof-cant-follow).

To say that a text has something in it, write `!name.strip.match?(/\A[[:space:]]*\z/)`, with the pattern written exactly
so. It counts every Unicode space, such as the no-break space that a paste from a document can carry, and `strip` also
takes the NUL, which isn't a space. `!name.strip.empty?` is followed too, but a name of no-break spaces passes it.

## Read more

- [How strongly a rule holds](how-strongly-a-rule-holds.md): what "proved" and "searched" tell you, and what lowers a level
- [Work from a spec](../how-to/work-from-a-spec.md): a spec in TLA+, written before the code, and checked with it
- [The keywords of an app](../reference/keywords.md): each one's arguments, and what it refuses
- [RFC 0004](../../rfc/0004-domain-model.md): aggregates, operations, guards and rules
- [RFC 0007](../../rfc/0007-verification.md): the search and the proof
- [RFC 0008](../../rfc/0008-public-surface.md): the keywords, and what an app may rely on
