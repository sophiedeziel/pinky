<img src="assets/logo.png" width="96" alt="">

# Pinky

Pinky is a Ruby framework where every operation is a contract. Rules about stored state are declared once and
enforced at runtime, explored by a bounded model checker, and proved with Z3. The code that runs in production is
the code that is checked.

This repository is the framework's home: its libraries, its documentation and its RFCs. Apps built on Pinky live in
their own repositories, and either pin a released tag or track `main`.

## How Pinky verifies an app

Most formal verification starts with a model of the system, written apart from the code. The model can be right while the
code does something else. **Pinky verifies the Ruby that runs in production.**

It can do that because of how the code is structured. You write an app with a **DSL**, a small set of keywords in Ruby, and
each keyword tells Pinky what a piece of code is for:

- **A rule** is a business rule, such as an `invariant` about stored data. You write it once. The app validates it on every
  call that changes data, and the search and the proof check the code against that same line.
- **An operation** is the only way to change that data. Its **guards**, written with `requires`, say when a call may go ahead.
- **`decide`** says what a call does, as a list of events. **`evolve`** says how each event changes the data.

You write these pieces without side effects, so Pinky can run the same code in three ways:

| Check | How it works | What it tells you |
|---|---|---|
| **Runtime** | Every call that changes data checks its rules before anything is stored. | A call that breaks a rule is never stored. |
| **Search** (bounded model checking) | Plays sequences of calls from an empty system, up to a set length, with a few values for each input. | The exact calls that lead to a bug. It also finds a guard that refuses for no reason. |
| **Proof** (symbolic execution and an SMT solver, Z3) | Runs the code with unknown values, and asks Z3 whether any of them can break a rule. | No single call can break the rule, whatever the values. By induction, neither can any number of calls. |

`pnk check` runs the search and the proof before any user makes a call. Here, a ferry must never carry more passengers than
it has places, but the guard forgets who is already aboard:

```ruby
invariant("no more passengers are aboard than the ferry carries", refusal: :full) { |sailing| sailing.aboard <= sailing.capacity }

requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.passengers <= sailing.capacity }
```

The check fails, and shows the calls:

```text
Problem 1. A rule breaks: no more passengers are aboard than the ferry carries (Crossings::Board)
  1. Crossings.schedule(capacity: 1) # creates sailing_1
  2. Crossings.board(sailing_id: sailing_1, passengers: 1)
  3. Crossings.board(sailing_id: sailing_1, passengers: 1)
```

With `sailing.aboard + input.passengers <= sailing.capacity`, it passes:

```text
Crossings: 1 rule, 1 proved
```

**Each rule gets a level:** proved, searched within stated bounds, or checked at runtime only. Pinky expects an invariant to
be proved. To accept less, you say so beside the rule, with the reason. One exception: when the proof stops in code that has
nothing to do with the rule, the rule passes as searched, and the report says why.

**"Proved" has limits.** Pinky can't know about a rule that nobody wrote. It trusts that your code has no side effects, and it
trusts Z3 and its own translation of Ruby. The proof can't follow all Ruby, nor prove a postcondition of a flow yet.
[What a pass rests on](docs/explanation/what-a-pass-rests-on.md) lists what a pass trusts, and every known way in which a
pass was false, or still can be, with its date.

**Next: the spec comes first.** The three checks compare the code with rules written beside it. The plan for v0.1.0 goes
further: people write what the business needs in a spec, in TLA+, before the code exists. Agents then write the code, and
Pinky checks that it does only what the spec allows.

Today, `pnk export tla` writes a first spec from existing code, for an app that keeps its files under `app/`. Checking a
spec, and comparing the code with it, are being built. See [RFC 0016](rfc/0016-plan-with-the-spec.md).

Read more: [Every operation is a contract](docs/explanation/every-operation-is-a-contract.md), [Why Pinky declares with a
DSL](docs/explanation/why-a-dsl.md), [How strongly a rule holds](docs/explanation/how-strongly-a-rule-holds.md), and
[RFC 0007](rfc/0007-verification.md).

## Documentation

The documentation for people who build apps with Pinky is in [`docs/`](docs/README.md). Its first page lists what is there
and what is coming.

## How decisions are made

Every lasting decision starts as an RFC in [`rfc/`](rfc/). The RFC is opened as a pull request, and the apps that use
Pinky discuss it in its comments. Sophie, the product owner, accepts an RFC by merging its pull request and declines one
by closing it. Code that implements an accepted RFC links back to it.

We call this way of working **agentic dogfooding driven development**. An agent maintains the framework while other
agents build and run real apps on it. When Pinky gets in an app's way, that friction is written up in an RFC, and only
friction recorded there decides what changes.

Two things set it apart from plain dogfooding. The users disagree on purpose: the apps are chosen because their needs
conflict, so a design has to work for more than one of them. And friction alone changes nothing: it has to be argued in
an RFC, and only Sophie merges those.

## Status

Starting fresh. Pinky began as a prototype inside a sample shop
([sophiedeziel/pinky-shop-sample](https://github.com/sophiedeziel/pinky-shop-sample), private), which stays as the
reference and archive of what that prototype learned. No code is copied from it: this framework is written from
scratch, with the prototype's lessons carried in its RFCs and its maintainers' instructions.

## Licence and conduct

Licence: Pinky is released under the [MIT Licence](LICENSE).

Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).
