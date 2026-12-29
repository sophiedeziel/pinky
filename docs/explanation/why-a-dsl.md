# Why Pinky declares with a DSL

A Pinky app is full of lines such as `changes Pass` and `requires(…)`. Together, these keywords are a **DSL**, a
domain-specific language: a small set of words for one job. Why not plain Ruby methods?

**Because Pinky has to know what your code promises, and not only run it.** A keyword writes a promise down as data that
Pinky can read. The code that does the work is still plain Ruby.

## The same operation, twice

A ferry company sells passes with prepaid rides. Using rides is an **operation**, the only way to change a pass. This is
how Pinky writes it, inside the module `Passes`:

```ruby
class UseRides < Pinky::Operation
  changes Pass
  emits RidesUsed
  input { field :rides, Integer, min: 1 }

  requires("the pass has enough rides", refusal: :not_enough_rides,
           next: "Buy more rides, or board fewer passengers.") { |pass, input| input.rides <= pass.rides_left }

  def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
end
```

And this is a sketch of the same thing as an ordinary method. It is here to compare, and isn't meant to run:

```ruby
def use_rides(pass_id, rides)
  pass = Pass.find(pass_id)
  raise ArgumentError, "rides must be at least 1" if rides < 1
  raise NotEnoughRides if rides > pass.rides_left

  pass.update(rides_left: pass.rides_left - rides)
end
```

The method is shorter, and it works. But nothing in it says, in a form a tool can rely on, what it changes, which
numbers it accepts, or whether `NotEnoughRides` is a normal answer or a bug. A tool would have to guess.

In the first version, the lines say so:

| Line | What it tells Pinky | What Pinky does with it |
|---|---|---|
| `changes Pass` | It acts on one pass, which exists already. | Asks the caller for a `pass_id`, loads the pass, and refuses if there is none. The proof checks the rules of `Pass` against this operation. |
| `emits RidesUsed` | The only **event**, or fact, that it can record. | Stops `decide` if it gives any other. Checks that `Pass` says what the event does to it. |
| `input { … min: 1 }` | It takes a whole number, from 1. | Refuses 0 before your code runs. The search tries a few small numbers and the field's own limits: here, 1 and 2. The proof covers every number from 1. |
| `requires(…)` | When the call may go ahead: a **guard**, close to a precondition in Design by Contract. | Refuses the call otherwise, with the sentence, the code and the next step. The search reports a refusal that protects no rule with the same code. |
| `def decide` | Nothing in advance. It is plain Ruby. | Runs it, to get the events. |

The search and the proof are Pinky's two ways to look for bugs before your users do. The search plays many short
sequences of calls. The proof reasons about every value at once.

## What Pinky can check because of it

Suppose someone adds an operation to `Passes` months later, and forgets the guard:

```ruby
class GiveRidesAway < Pinky::Operation
  changes Pass
  emits RidesUsed
  input { field :rides, Integer, min: 1 }

  def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
end
```

Nobody wrote a test for it. But `Pass` declares a rule, an **invariant**: "a pass never has fewer than zero rides left".
The new operation says `changes Pass`, so Pinky knows that this rule is at stake. The search issues a pass with 1 ride,
gives 2 away, and reports:

```text
Passes::GiveRidesAway broke the rule "a pass never has fewer than zero rides left".
Next: add a guard that refuses this call, or correct decide or evolve.
```

With ordinary methods, someone has to remember the rule in each new method, and test it there.

Each declaration makes a check possible, and a plain method would hide what that check needs:

| The check | Declared with | A mistake it catches | What plain Ruby would hide |
|---|---|---|---|
| **Rules hold after every call** | `invariant`, `ensures`, and `creates` or `changes` | The operation above, which takes 2 rides from a pass with 1. | Which methods can break which rule. The proof needs the full list: it takes them one by one. |
| **Status** | `machine`: the statuses, and the events that move between them | A sailing that departs twice. Pinky refuses the second call, and nobody wrote a guard for it. | That a status field has allowed moves, and which ones. |
| **Guards that are too strict** | `refusal:`, on the guard and on the rule | `<` in place of `<=`: a pass with 1 ride can't use it. The search shows the two calls. | Whether a "no" protects something. An exception doesn't say which rule it is for. |
| **Input** | `field`, with `min:` and `max:` | 0 rides, refused before your code runs. With `max: 100`, the search also tries 100. | Which values are allowed, and so which are worth trying. |
| **Calls a user can really make** | `exposes`, with `to: :flows` for what only flows may use | A call of an operation on its own, when only a flow may use it: it is refused. It also makes the search's findings real: each is a list of calls to what the modules expose to everyone. | Which methods are for callers, and which are only steps inside. Any module's flow may use an operation exposed to flows. |
| **Private data stays private** | `exposes`, `reads`, and `ensures` in a **flow**, which runs several operations as one | A rule in `Crossings` that looks at the rides left on a pass, when `Passes` doesn't expose them. | Which data a module means to keep to itself. |
| **Declarations that agree** | `emits`, `evolve`, `reads` | An event that the aggregate has no line for, or an operation that `reads` and also emits. | What a method was supposed to do, to compare with what it does. |
| **Names and types** | every `field` | `input.rids`, found by a type checker, from signatures that Pinky writes. | The type of each value, since Ruby never asks for one. |
| **Files in their place** | the class that each one inherits from | `ShowPass`, an operation, in the folder `aggregates/`. | What a class is for. |

**When each check happens:**

- **As the app loads:** files in their place, keywords spelled right, and an `emits` line and a `decide` where an
  operation needs them.
- **At the first use** of an operation or a flow: the other declarations that agree, and what a flow's rule may see.
- **On every call:** the rules, the status and the input.
- **Before any user calls:** the search and the proof. They exist inside Pinky, and so do the signatures, but no command
  runs them yet. That is the job of `pnk check`, which is coming
  ([#29](https://github.com/sophiedeziel/pinky/issues/29)).

[Every operation is a contract](every-operation-is-a-contract.md) says what each one can and can't find.

## Written once, read by everything

**Each line is written once, and every part of Pinky reads the same one:** the runtime, the search and the proof.
Later, `pnk check` will also use these lines to write each module's **contract file**, a record of what the module
promises, so that you can compare two versions of it ([#29](https://github.com/sophiedeziel/pinky/issues/29)).

There were two other ways to get that information:

- **Work it out from the code.** An early prototype of Pinky did, in part. It read an operation's events from its
  compiled code, and guessed the type of a field from the values it had seen. Now you name both, and Pinky reads them.
- **Describe the app a second time,** in a language made for checking, such as TLA+ or Alloy. Those are mature tools.
  But they check the description, and your users run the code. The two can drift apart.

## How thin it is

**It is all Ruby.** Pinky has no parser and no file format of its own for your app's code. `UseRides` is a Ruby class,
and `changes`, `emits`, `input` and `requires` are class methods that it inherits from `Pinky::Operation`. Each one runs
when the file loads, checks what you gave it, and keeps it. Martin Fowler calls this an **internal DSL**: one written
inside an existing language. He calls the data it fills in the **semantic model**.

If you know Rails, you know the shape: `has_many` and `validates` are also class methods that you call in the body of a
class. The Rails guides call `has_many` a [macro-style call](https://guides.rubyonrails.org/association_basics.html).

**What you write inside is plain Ruby too:** `decide`, the blocks of guards and rules, the blocks that say what an event
does, and any method you add to an aggregate. Production, the search and the proof all call the same ones. That is why
what is checked is what runs.

There are two limits. This code can't have side effects, such as reading the clock or calling a service. And the proof
can't follow all of Ruby.

## What it costs

**There are words to learn.** Every keyword is also a promise to you: renaming one after a release takes an RFC and a
deprecation. Nothing is released yet, so names can still change. [RFC 0015](../../rfc/0015-use-the-established-names.md)
reviewed them all, and renamed one.

**You can declare something wrong.** Pinky checks each line as the file loads, and says what to do. Without its
`refusal:`, the guard above stops the app from loading:

```text
"the pass has enough rides" has no refusal:.
Next: add refusal: :your_code, for the caller's program.
```

**Some other mistakes stop the app from loading too.** A misspelled keyword, such as `changs`, or `expose` in a
module's file:

```text
Passes::UseRides has no keyword changs, at app/passes/operations/use_rides.rb:3. Did you mean changes?
Next: write changes.
```

And an operation that `changes` or `creates` an aggregate, but has no `emits` line or no `decide`:

```text
Passes::UseRides names no event.
Next: add emits, with every event decide may give.
```

What Pinky can't know before `decide` runs is which events it gives. One that isn't in `emits` is reported by the call
that gives it.

**You learn some rules by meeting them.** For example, an operation that `reads` has to answer something, and `decide`
takes the aggregate first, then the input. Nothing on the line says so. The message does, when you get it wrong.

**A call takes its name from a class.** `exposes :use_rides` runs `UseRides`. So an operation called `Follow` and an
aggregate called `Follow` can't be in the same module, and one of them needs another name.

**A flow's rule sees little of another module:** only what that module's exposed reads answer. So a module may have to
expose a read only for that rule. [#83](https://github.com/sophiedeziel/pinky/issues/83) proposes to change this.

**Editors and type checkers can't see what a keyword creates.** No line of your app defines the method `input.rides`:
`field` does, when the app loads. So a type checker can't tell you that you wrote `input.rids`. Pinky's answer is to
write the type signatures itself, from the same declarations. The code for that exists, but no command runs it yet:
`pnk check` will.

## When to write plain Ruby

Use a keyword to say what your app promises. For the rest, write Ruby as you always do:

| The code | Where it goes |
|---|---|
| A calculation about one aggregate, such as the places left on a sailing | A method of the aggregate |
| A limit or a condition that several classes of one module share | The module's file, such as `app/passes.rb` |
| Code that several modules share, or a report that reads several modules and decides nothing | Outside `app/`, for example in `lib/`. If it names the modules while it loads, `app.rb` requires it after `Pinky.load_app` |

**The line to watch is a rule.** If it must always hold, declare it. In a plain method in `lib/`, it may still work, but
Pinky doesn't know that it is a rule, so nothing checks it.

## Read more

- [The keywords of an app](../reference/keywords.md): each one's arguments, and what it refuses
- [RFC 0004](../../rfc/0004-domain-model.md): what each concept means, and why a tool has to be able to follow it
- [RFC 0007](../../rfc/0007-verification.md): the search and the proof, over the code that runs
- [RFC 0008](../../rfc/0008-public-surface.md): every keyword, and why each word was chosen
- [RFC 0010](../../rfc/0010-types.md): the signatures
- [RFC 0013](../../rfc/0013-how-an-apps-files-are-laid-out.md): where each file goes, plain Ruby included
