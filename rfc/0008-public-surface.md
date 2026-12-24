# RFC 0008: The public surface

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#12
- **History:** draft 2026-12-24 · discussion 2026-12-24

## Summary

This RFC settles what an app writes and what it may depend on. It gives each concept of the domain model one spelling.
It names the **public surface**, so that "breaking" can be judged, and calls everything else internal. Each module
gets a **contract file** that records what it promises and how strongly. Comparing two versions of that file shows
whether a change breaks a caller or weakens a guarantee. The command line, `pnk`, starts with five commands. Exact
formats are left to later RFCs.

The concepts are those of RFC 0004 (the domain model), RFC 0005 (repository and versions), RFC 0006 (the store, in
discussion) and RFC 0007 (verification, in discussion). If a name changes in the last two, this RFC follows.

## Motivation

The other foundation RFCs say what the words mean, but nobody can write an app until the words have a spelling. RFC
0001 makes any change to the public surface expensive, so the surface has to be small and written down before the
first tag. RFC 0001 also asks for a gate that catches a weakened guarantee, and the gate needs something to compare.

## Design

### New names

| Name | Meaning |
|---|---|
| **public surface** | Everything an app may depend on. A change to it follows RFC 0001's steps. |
| **contract file** | One file per module, written by Pinky: what the module promises, and how strongly each rule is known to hold. |
| **answer** | What every call returns: a value or a refusal. |
| **offered** | Said of an operation that other modules' flows may use and nobody can call alone. |

### The DSL

The two modules of RFC 0004's ferry company. `Sailing` and `Board` are left out because they are written exactly as in
that RFC. The events, `Schedule` and `Depart` are left out because they look like those of `Passes`. The full program
is in the pull request.

```ruby
module Passes
  extend Pinky::Module
  exposes :issue, :show_pass
  offers :use_rides

  class PassIssued < Pinky::Event
    field :rides, Integer
  end

  class RidesUsed < Pinky::Event
    field :rides, Integer
  end

  class Pass < Pinky::Aggregate
    field :rides_left, Integer

    invariant("a pass never has fewer than zero rides left", refusal: :not_enough_rides) { |pass| pass.rides_left >= 0 }

    evolve do
      creates(PassIssued) { |event| new(rides_left: event.rides) }
      on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
    end
  end

  class Issue < Pinky::Operation
    creates Pass
    emits PassIssued
    input { field :rides, Integer, min: 1 }

    def decide(input) = [PassIssued.new(rides: input.rides)]
  end

  class UseRides < Pinky::Operation
    changes Pass
    emits RidesUsed
    input { field :rides, Integer, min: 1 }

    requires("the pass has enough rides", refusal: :not_enough_rides,
             next: "Buy more rides, or board fewer passengers.") { |pass, input| input.rides <= pass.rides_left }

    def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
  end

  class ShowPass < Pinky::Operation
    reads Pass
    answers :rides_left
  end
end

module Crossings
  extend Pinky::Module
  exposes :schedule, :depart, :board_with_pass, :show_sailing, :sailings_with_room

  class BoardWithPass < Pinky::Flow
    step Passes::UseRides, rides: :passengers # the flow's input `passengers` is this step's `rides`
    step Board

    ensures("every passenger who boards uses one ride") do |before, after, _input|
      before.pass.rides_left - after.pass.rides_left == after.sailing.aboard - before.sailing.aboard
    end
  end

  class ShowSailing < Pinky::Operation
    reads Sailing
    answers :status, places_left: Integer # computed by a method, so its type is written
  end

  class SailingsWithRoom < Pinky::Listing
    reads Sailing
    input { field :passengers, Integer, min: 1 }
    where { |sailing, input| sailing.status == :boarding && sailing.places_left >= input.passengers }
    answers :capacity, places_left: Integer
  end
end
```

Each concept has one form. The words are the ones people would use to talk about the domain:

| Concept | Spelling | Why this word |
|---|---|---|
| module | `extend Pinky::Module`, `exposes`, `offers` | A Ruby module is already a named boundary. The two verbs separate "anyone may call it" from "a flow may use it". |
| aggregate, event | a class under `Pinky::Aggregate` or `Pinky::Event` | They are the nouns of the domain. |
| state, input | `field :name, Type`, and `input { … }` around an operation's | One word for every named value, wherever it is kept. |
| operation | a class under `Pinky::Operation`, with `creates`, `changes` or `reads` | The verb says which of the three it is, and names the aggregate. |
| guard, postcondition | `requires` and `ensures`, each with its sentence | Meyer's words for the two halves of a contract. |
| invariant, machine | `invariant`, and `machine` with `on … from: … to: …` | RFC 0004's words. |
| refusal | `refusal: :code`, on a guard, a rule or a machine; `next:` on a guard | The code is for programs. The sentence, and what to do next, are for people. |
| deciding, changing | `emits`, `def decide`, and `evolve` with `creates` and `on` | `decide` is a method because it is the app's own code. `evolve` is a table, with one line per event. |
| flow | a class under `Pinky::Flow`, with one `step` per operation | A flow reads as its list of steps. |
| listing | a class under `Pinky::Listing`, with `reads`, `where` and `answers` | It is a read over many aggregates, so it shares a read's words. |
| what a call returns | `answers` | It is the only way a value leaves a module. |

A few conventions keep these keywords few:

- **A call uses the class's name.** `exposes :board_with_pass` makes `Crossings.board_with_pass(…)` run
  `BoardWithPass`.
- **An id is named after its aggregate.** `changes Sailing` takes `sailing_id`, and `creates Sailing` answers with it.
  Nobody declares it.
- **A flow asks for whatever its steps need** and no earlier step answered. `step Op, theirs: :ours` renames a value,
  for example when two steps use two passes. A flow's `ensures` sees each aggregate under its id's name, without
  `_id`.
- **An operation that emits can answer with values of its events.** `answers :number` lets a later step use a number
  that an earlier one decided. Nothing else about the event gets out.

**Types.** v0.1.0 has `Integer` with `min:` and `max:`, `String`, and `Pinky::Id` for the id of another aggregate.
Every input is required.

**Accepting a lower level.** A rule is expected to reach the highest level Pinky can give a rule of its sort. An app
that settles for less says so beside the rule, with a reason:

```ruby
invariant("…", accept: :searched, because: "the total multiplies two unknowns") { |order| … }
```

It works the same way on a postcondition and a machine. The levels are spelled `:proved`, `:searched` and `:runtime`.
This is the record RFC 0001 asks for when an app lowers its own rule, and without it the check fails (RFC 0007). A rule
Pinky has no proof for yet, such as a flow's postcondition, needs no such line. When Pinky learns to prove a new sort of
rule, expecting that proof from existing apps is a breaking change.

### Calling an app

```ruby
answer = Crossings.board_with_pass(sailing_id: sailing, pass_id: pass, passengers: 2)
answer.ok?             # false
answer.refusal.code    # :not_enough_rides
answer.refusal.next    # "Buy more rides, or board fewer passengers."
```

When `ok?` is true, `value` is a hash of what the call answers, or a list of them for a listing. A refusal is never
raised. A violation is a bug, so it raises `Pinky::Violation`. Pinky has two refusal codes of its own,
`:invalid_input` and `:not_found`. All the others belong to the app.

In tests, `Pinky.from_empty { … }` runs a block on an empty store and then puts the previous one back.

### What is public

| Public | What an app may rely on |
|---|---|
| **The DSL** | Every spelling above, and what RFC 0004 says it means |
| **Calls** | `ok?`, `value`, `refusal` with its `code`, `message` and `next`, `Pinky::Violation`, `Pinky.from_empty` |
| **Refusal codes** | Pinky's two codes, and the order in which a call is judged (RFC 0004) |
| **The contract file** | What it records, and its format once a later RFC settles it |
| **The command line** | The commands, their options, `--json` output and exit codes |
| **Guarantee levels** | Their names, and the level each of the app's rules reaches |
| **The store's promises** | What RFC 0006 promises to every app: whole transactions, as if alone, in order |

**Everything else is internal.** Pinky's own constants outside this list live under `Pinky::Internal`, so that
depending on one is visible in the app's code. Four things are easily mistaken for public:

- **The wording of messages,** in a refusal, an error or a command's output. That a `message` is there is public. Its
  text isn't.
- **The interface between Pinky and a store.** RFC 0006 keeps it internal until a second store exists to judge it by.
- **The form of an id.** It can be stored, passed and compared, and nothing more.
- **The order of a listing.** It isn't promised until a listing can declare one (RFC 0006).

A new entry in this list needs an RFC. So "is it breaking?" has a first question with a clear answer: is it on the
list?

### The contract file

Each module has one, kept in the app's repository. It records:

- **what the module exposes and offers:** each operation, flow and listing, with its inputs and their limits, what it
  answers, and its refusal codes in the order they are judged;
- **its rules:** each one's sentence, where it is declared, its guarantee level, the bounds of the search, and any
  lower level the app accepted, with the reason;
- **its events:** their names and fields. They stay private to the module, but stored history will have to keep
  reading them.

Three principles hold whatever the format:

- **Pinky writes it, from the code, when a check passes.** Nobody edits it, so it can't promise what the code doesn't
  do.
- **The same code gives the same file,** on any machine. A level that depended on how busy the machine was would look
  like a weakening.
- **It is made to be reviewed.** A change to a promise shows up as a small change to this file, in the same pull
  request.

### Comparing two contracts

A change to a module's contract is one of three kinds:

| Kind | When |
|---|---|
| **breaking** | A call that worked may now fail or mean something else. Something exposed or offered is gone or renamed. An input is new, or its limits are tighter. An answered value is gone, or its type changed. A refusal code is new, renamed or judged in a different order. |
| **weakening** | A rule is gone, or its level or its search bounds are lower. |
| **compatible** | Anything else: something new is exposed, a value is added to an answer, a limit is looser, a refusal is gone, a rule is new or stronger. |

A new refusal code counts as breaking because a call that used to be accepted is now refused. A rule is known by its
sentence, so a reworded rule shows as one gone and one new. Changes to events are shown but not judged until a store
keeps history on disk, since no older event exists before that.

**The gate, in principle.** For a framework PR, each registered app's code is the same on both sides, and only Pinky
differs. So every difference between the two contracts was caused by Pinky. The gate refuses the PR if a difference
is breaking or weakening and no accepted RFC lists it, under Contract changes or Rule changes. The RFC has to be
accepted first: a PR can't bring its own permission. A level the gate doesn't know is not a pass (RFC 0007).

**In an app's own changes,** the same comparison is a report. The app decides what to promise its own callers, and
needs no RFC from anyone.

### The command line

`pnk` comes in its own library, `pinky-cli`. An app adds it for development only, so production loads neither the
checks nor the solver.

| Command | What it does |
|---|---|
| `pnk new NAME` | Creates an app with one small module that passes its first check. |
| `pnk check [MODULE]` | Runs the search and the proof, reports every finding, and writes the contract file when all is well. |
| `pnk explain [MODULE]` | Says in plain language what a module does, what it refuses, and how strongly each rule holds. |
| `pnk diff BASE` | Compares the contract files with those of another commit, and sorts each change into the three kinds. |
| `pnk console` | Opens a Ruby prompt with the app loaded, on an empty store. |

`diff` is here because the gate is built on it. `console` is here because the in-memory store forgets everything when
the process ends, so trying an app takes several calls in one process. It needs no language of its own: a call is
typed as it is written in Ruby.

**Exit codes:**

| Code | Meaning |
|---|---|
| 0 | The answer is yes: the check passed, or nothing is breaking or weakened. |
| 1 | The answer is no: the check has a finding, or a change is breaking or weakening. |
| 2 | There is no answer: a wrong argument, an app that doesn't load, a missing solver, or nothing to check. |

- **Every failure ends with a `Next:` line** that says what to do. That includes a finding with two ways out, such as
  an unconfirmed case (RFC 0007). The line is always there. Its wording may change.
- **`check`, `explain` and `diff` take `--json`.** They then print one JSON document and nothing else on standard
  output, with the next step as a value in it. New values may be added, so a program ignores those it doesn't know.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Format of the contract file and of `--json` | They follow from what a real check has to report. **Needed before the first tag,** since both are public from then on. |
| More types, optional inputs, defaults, limits on text | They depend on what the prover can follow. |
| The spelling of a value for a field that older events lack | No event outlives the process yet. It comes with the on-disk format. |
| The interface for writing a store | It takes a second store to judge it by. |
| Generators beyond `new` | We need to see what people write by hand again and again. |
| How `check` is given its bounds | They need real domains to measure (RFC 0007). |
| REST, MCP, pages, and who may call | They sit on top of what a module exposes, and each adds to the contract. |
| How the gate finds the RFC that allows a change | It is tooling, and the principle comes first. |

## Contract changes

All are new, so all are *compatible*.

- `Pinky::Module`, `exposes`, `offers`: new — a module says what others may use.
- `Pinky::Aggregate`, `Pinky::Event`, `field`, `invariant`, `machine`, `evolve`: new — the state and its rules.
- `Pinky::Operation`, `creates`, `changes`, `reads`, `emits`, `input`, `requires`, `ensures`, `answers`, `decide`: new
  — what an app can do.
- `Pinky::Flow`, `step`: new — several operations as one.
- `Pinky::Listing`, `where`: new — a read over many aggregates.
- `accept:`, `because:`: new — an app records a lower level on purpose.
- `Pinky::Id`: new — the type of a reference to another aggregate.
- Answers, `Pinky::Violation`, `Pinky.from_empty`, `:invalid_input`, `:not_found`: new — how an app is called.
- The contract file: new — what the gate compares.
- `pinky-cli`, with `pnk new`, `check`, `explain`, `diff`, `console`, `--json` and exit codes 0, 1 and 2: new — the
  command line.

## Rule changes

None. A rule's level becomes part of its module's contract, so a program can see it drop.

## Migration path

None: there is no code and no app yet.

## Prior art

**The prototype** (`pinky-shop-sample` at `5971540`; read for reasons, no code taken).

- **Kept:**
  - a contract file per module, generated by a passing check and never edited (`docs/guides/contracts.md`, §13);
  - a comparison that refuses a breaking or weakening change unless an approved document, already on the base, lists
    it (`README.md`, "Rule changes are gated"; `docs/design/contract-changes.md`);
  - `requires` and `ensures`, and exit code 2 for "nothing to check".
- **Changed:**
  - **A new refusal code was compatible** if it came last (`contract-changes.md`, "Compatible"). Here it is breaking.
  - **Its command line grew to 24 commands** (`bin/pnk help`, itself included). We start with 5, and each new
    one needs an RFC.
  - **An operation's kind took up to three lines** (`aggregate`, `effect`, `creates`). Now it takes one verb.
  - **Verdicts once depended on the machine.** With a time limit on the solver, a busy machine left cases undecided
    (`docs/design/proofs.md`, "A deterministic limit"). Hence "the same code gives the same file".

**A throwaway sketch** runs every DSL spelling in this RFC, and lists each module's operations, refusal codes, events
and rules from the classes alone. It is in the pull request. It shows that the spelling holds together, and nothing
about checking, proving or the command line.

**Bundler, tried for this RFC** (2.7.2, a scratch repository): an app that names `pinky-core`, and `pinky-cli` for
development only, also gets the libraries `pinky-cli` depends on. So the app never has to name the verification
library.

## Grounding

- **Ousterhout, *A Philosophy of Software Design*, ch. 4 (deep modules).** The test for each keyword was how much it
  hides. `changes Sailing` stands for loading, the id, the missing case, the status guard, the transaction and
  storing.
- **Evans, *Domain-Driven Design*, ubiquitous language and published language.** The DSL uses RFC 0004's words. The
  contract file is a module's published language, which is why it leaves out how anything is done.
- **Metz, *Practical Object-Oriented Design in Ruby*, ch. 4 (flexible interfaces).** A public interface is explicit,
  small and stable, and says what it does rather than how. **Departure:** she is wary of inheritance, and apps inherit
  from our classes here. The hierarchy is one level deep, and an app never calls `super`.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 1.** Hyrum's Law: whatever can be observed
  will be depended on. Hence a closed list, and a namespace that makes stepping outside it visible.
- **Bertrand Meyer, "Applying 'Design by Contract'" (1992).** A subcontractor may ask less of the caller and promise
  more, never the reverse. We apply his rule to the next version of a module, and the three kinds of change follow
  from it.

## Alternatives

1. **Do nothing, and call public whatever the first release contains.** Hyrum's Law would then write the list for us.
2. **Configuration files instead of a Ruby DSL.** Easier for other tools to read. But guards and rules are code, and
   the code that is proved must be the code that runs.
3. **Public unless marked internal.** Less to write, but forgetting a mark would be a promise.
4. **Keep the contract in memory and compare by running both versions.** No file to commit. But a reviewer would no
   longer see a promise change.
5. **`pnk call` instead of `console`.** Better for scripts, and worth adding once a store outlives the process.

## Unresolved questions

1. **`step` means two things.** In a flow it is one operation of the list. In a run it is one move of the whole
   system, and a flow is a single one. I kept RFC 0004's word for both. If that confuses a reader, the flow's keyword
   should change, and it has to change before the first tag.

## Discussion

None yet.
