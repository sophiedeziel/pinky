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

With ordinary methods, someone has to remember the rule in each new method, and test it there. Here, the declarations
give Pinky the list of what to check:

| What you declare | What Pinky can check with it |
|---|---|
| What each operation creates or changes, and the rules of each aggregate | Every rule against every operation that could break it, including one added tomorrow. |
| The input's fields and limits | Which calls to try, without you listing test cases. |
| The refusal code of each guard and rule | Whether a guard is too strict: it refuses a call that would have broken no rule with its code. |
| Each event, and what it does to the aggregate | Whether the parts fit: for example, an operation that emits an event the aggregate has no line for. |
| A `machine`: the statuses, and the events that move between them | Whether an event may happen now. Nobody writes a guard to refuse a second departure of the same sailing. Pinky also reports a status that no event leads to. |
| What a flow, several operations run as one, `ensures` | What must hold across them, such as "every passenger who boards uses one ride". |

**When each check happens:** the parts are compared when an operation is first used. The rules and the machine are
checked on every call. The search and the proof look for trouble before any user calls. They exist inside Pinky, but no
command runs them yet: that is the job of `pnk check`, which is coming
([#29](https://github.com/sophiedeziel/pinky/issues/29)). [Every operation is a
contract](every-operation-is-a-contract.md) says what each one can and can't find.

## Written once, read by everything

**Each line is written once, and every part of Pinky reads the same one:** the runtime, the search and the proof.
Later, `pnk check` will also use these lines to write each module's **contract file**, a record of what the module
promises, so that you can compare two versions of it ([#27](https://github.com/sophiedeziel/pinky/issues/27)).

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
reviewed them all, and renames one, `offers` ([#110](https://github.com/sophiedeziel/pinky/issues/110)).

**You can declare something wrong.** Pinky checks each line as the file loads, and says what to do. Without its
`refusal:`, the guard above stops the app from loading:

```text
"the pass has enough rides" has no refusal:.
Next: add refusal: :your_code, for the caller's program.
```

Two mistakes look different. A line that is missing altogether, such as `emits`, is reported when the operation is first
used, because the lines can come in any order. And a misspelled keyword, such as `changs`, gets Ruby's own error, an
undefined method. `pnk console` adds a `Next:` line to it, and plain `ruby` doesn't.

**You learn some rules by meeting them.** For example, an operation that `reads` has to answer something, and `decide`
takes the aggregate first, then the input. Nothing on the line says so. The message does, when you get it wrong.

**A call takes its name from a class.** `exposes :use_rides` runs `UseRides`. So an operation called `Follow` and an
aggregate called `Follow` can't be in the same module, and one of them needs another name.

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

- [RFC 0004](../../rfc/0004-domain-model.md): what each concept means, and why a tool has to be able to follow it
- [RFC 0007](../../rfc/0007-verification.md): the search and the proof, over the code that runs
- [RFC 0008](../../rfc/0008-public-surface.md): every keyword, and why each word was chosen
- [RFC 0010](../../rfc/0010-types.md): the signatures
- [RFC 0013](../../rfc/0013-how-an-apps-files-are-laid-out.md): where each file goes, plain Ruby included
