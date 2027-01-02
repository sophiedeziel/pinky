# How strongly a rule holds

`pnk check` gives each rule of your app a **level**: how strongly it is known to hold. A rule is an `invariant`, a `machine`
or an `ensures`. This page says what each level tells you, what lowers one, and when to accept less.

## The three levels

| Level | In the report | What is known | What could still go wrong |
|---|---|---|---|
| `:proved` | proved | No call can break it, whatever the values, after any number of calls. | Only what [Pinky trusts](#what-pinky-trusts). |
| `:searched` | searched up to 5 steps, … | No run that the search played broke it. | A longer run, more aggregates, or a value that wasn't tried. |
| `:runtime` | checked at runtime only | Every call checks it before anything is stored. | A user can be the first to find the bug. Their call raises `Pinky::Violation`. |

**Every rule is checked at runtime,** also a proved one. A level says what is known before anyone calls.

**"Searched" always comes with its bounds,** since they are part of what it says. "Searched up to 5 steps" says more than
"searched up to 3 steps". The proof has no bounds.

**It can also be "searched in part".** A call then had too many inputs to try them all, and the level says how many were
tried. A bug that only another input shows may be left. See [A call was searched in
part](../how-to/choose-the-bounds.md#a-call-was-searched-in-part).

**A type isn't a level.** `field :rides_left, Integer` says what a value is. A rule says what must stay true, such as never
fewer than zero rides left. So a type checker that finds nothing wrong says nothing about your rules, and `accept:` takes
only the three levels above.

## Why the proof is stronger than the search

The search plays real runs from an empty store, so whatever it finds really happens. But it can only play so many.

The proof takes one call at a time. It asks: from any state that keeps the rules, can this call lead to one that doesn't? If
no call can, and a new aggregate keeps the rules too, then no run can break them. This is **induction**, and it covers runs
of any length.

So a rule is as strong as its weakest call. If the proof can't follow one operation of an aggregate, the rule isn't proved,
even when all the others are. Code that the proof can't follow also
[costs other rules their proof](#code-that-the-proof-cant-follow).

[Every operation is a contract](every-operation-is-a-contract.md) compares the two checks, and says why you need both.

## What Pinky expects

The check fails when a rule is below the level that Pinky expects of it:

| Rule | Expected |
|---|---|
| An `invariant`, a `machine`, or the `ensures` of an operation | `:proved` |
| The `ensures` of a flow | `:searched`. Pinky can't prove one yet. |

The second is a gap in Pinky, and not something for you to correct. The report says so.

**One exception:** a rule that would be proved, but isn't because the proof stopped in code that has nothing to do with it,
passes as searched. See [Code that the proof can't follow](#code-that-the-proof-cant-follow).

## What lowers a level

| Cause | What the report says | What to do |
|---|---|---|
| The proof can't follow the Ruby, such as `digits` or `start_with?` | `The prover can't follow this code`, with the line | Write it another way, or accept the lower level. |
| The proof stopped in other code of the same search | `Not proved: Pinky stopped following the code at`, with the line | Take out what stops the proof there. |
| The proof can't settle the question, as with some multiplications of unknown numbers | `The solver can't settle the question`, with the reason | Make the arithmetic simpler, or accept the lower level. |
| The proof can't tell whether the rule checks anything | `Not proved: Pinky couldn't tell whether this rule checks anything` | Write it with what the proof follows, such as a comparison of numbers, or accept `:searched`. |
| It finds a state that would break the rule, and no run reached it | `The search didn't reach that state` | See [A case isn't confirmed](../how-to/choose-the-bounds.md#a-case-isnt-confirmed). |
| The rule is the `ensures` of a flow | `Pinky can't prove the postcondition of a flow yet` | Nothing: searched is what Pinky expects of it. |
| The rule is true whatever happens | `protects nothing` | Correct the rule, or remove it. |
| Invariants contradict each other, so no aggregate can keep them all | `shown impossible: no state of … keeps …` | Correct or remove one of them. |
| The search never got to the rule, and the proof doesn't cover it either | `No run of the search accepted …`, or `created …` | See [Something was never seen](../how-to/choose-the-bounds.md#something-was-never-seen). |

The first six leave a rule searched at most. The last three leave it checked at runtime only, since neither check then says
anything about it.

### Code that the proof can't follow

One such place, in one rule or guard, touches every rule that is searched together with it:

- **The rules that the code is part of** aren't proved, and fail the check unless you accept a lower level. For a guard,
  those are the rules that its operation could break.
- **Every other rule** of the module, and of the modules that flows link to it, isn't proved either, even when it never
  uses that code. It still passes, as searched, unless the search never got to it.

Modules that no flow links to it keep their proofs.

**Why the others too:** the proof never saw what comes after that place. It could load a file that changes what the other
rules rest on. [The `pnk` command](../reference/pnk.md#a-file-read-while-the-check-runs) says more.

So start there: when you take out what stops the proof, the others are proved again.

### Code that changes Integer or String

The proof translates Ruby's own methods of Integer and String. So it follows no code at all while the app has one of these:

- a method of Integer or String that the app redefined, or a refinement of one;
- Ruby's own `eql?`, `equal?` or `===` of a value, kept as a `Method`;
- a Hash with `compare_by_identity`, turned into a proc;
- a `method_added`, or a method like it, that isn't written in Ruby, such as `define_singleton_method(:method_added, &:itself)`.
  That counts on Integer, String, an id, and anything they have methods from, such as `Comparable`. Write it with `def`.

**A `Method`, a refinement or a proc that your app is done with doesn't count.** Pinky has Ruby collect its garbage once, and
looks again. One collection isn't always enough: when only a finalizer still holds the object, your rules can read as
searched, or the check gives no answer.

**Code that looks for such an object stops the proof,** through `ObjectSpace.each_object` or an `ObjectSpace::WeakKeyMap`. What
it finds depends on when Ruby collects, and not only on what the code is given.

## Accepting a lower level

Sometimes the code is right, the rule is right, and the proof still can't follow. You can then settle for less, beside the
rule:

```ruby
invariant("the digits of a card's number add up to a multiple of 10", refusal: :wrong_number,
          accept: :searched, because: "the proof can't follow digits") { |card| card.number.digits.sum % 10 == 0 }
```

- **`accept:` is the lowest level that you accept.** The check fails if the rule drops below it.
- **`because:` is the reason.** It is required, and the check prints it. It is for the next person, who has to judge
  whether it still holds.

**Why it is in the code, and not a setting:** you give up something about one rule. Whoever reads the rule should see it
there, and so should whoever reviews the change.

**It doesn't lower the rule itself.** The rule still gets the highest level that it can reach. If it is proved one day,
the check says to remove the two options.

**The code beside it can cost your other rules their proof.** In the example, the proof stops at `digits`. If the module of
the card had another rule, that rule would read as searched too, and so would those of the modules that flows link to it.
`accept:` doesn't bring them back. Before you accept, run the check and count the rules that aren't proved.

**Try something else first.** A lower level accepted to quiet the check can hide a real bug:

- For an unconfirmed case, a missing invariant is more likely than a limit of the proof.
- Often the same condition can be written with `+`, `-`, `*`, `/`, `%` and comparisons, which the proof follows.
- With `accept: :runtime`, the rule passes even when neither check could look at it. The search still tries, and a run that
  breaks the rule still fails the check. Test the rule yourself.

## What Pinky trusts

Even "proved" rests on a few things that Pinky doesn't check. [What a pass rests on](what-a-pass-rests-on.md) has the
whole list, and every known way in which a pass was false, or still can be, each with its date and issue.

- **Your code has no side effects.** Guards, `decide`, `evolve`, rules and the methods they use must depend only on what
  they are given. The search and the proof run that code before any user calls, and take for granted that it does the same
  thing later.
- **You wrote the rule that you meant.** Nothing checks a rule that isn't there.
- **Z3, Pinky's translation of Ruby, and the store** work as they should.

The first one is up to you. This guard reads a global variable:

```ruby
requires("the pass has enough rides", refusal: :not_enough_rides, next: "Buy more rides.") do |pass, input|
  input.rides <= pass.rides_left || !!$promo
end
```

`$promo` isn't set during the check, so "a pass never has fewer than zero rides left" reads as proved. In production,
something sets it, a call uses 5 rides of a pass that has 1, and it raises `Pinky::Violation`. The clock, a random number, a
file or an environment variable do the same. Pass such a value as an input instead: the search and the proof then try it.

**Code that starts another program is never proved.** `system`, `spawn`, backticks, `IO.popen`, `Open3` and `PTY` give an
answer from outside the app. So the proof stops there, and says `it starts another program`. The search still runs the
code, as production would. In Ruby 3, `open` and `IO.read` start one for a name that begins with `|`, and count too.

**The search can miss code that changes its answer.** It usually plays the same input on an aggregate in the same state only
once, and keeps what it gave. A guard that refuses such a call the first time and accepts it the second looks right to it. In
production the guard lets the second call through, and the rule raises `Pinky::Violation`.

## Read more

- [What a pass rests on, and its known holes](what-a-pass-rests-on.md)
- [`accept:` and `because:`](../reference/keywords.md#accept-and-because), in the reference
- [Choose the bounds of the search](../how-to/choose-the-bounds.md)
- [RFC 0004](../../rfc/0004-domain-model.md): the levels
- [RFC 0007](../../rfc/0007-verification.md): how the search and the proof give them
- [RFC 0008](../../rfc/0008-public-surface.md): accepting a lower level
- [RFC 0010](../../rfc/0010-types.md): types, and what they don't say
