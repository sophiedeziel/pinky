# RFC 0008: The public API

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#12
- **History:** draft 2026-12-24 · discussion 2026-12-24 (revised after the first round of comments,
  2026-12-24) · accepted 2026-12-24 (merged as PR #12) ·
  amended 2026-12-24 by RFC 0009 (no cross-app gate) and RFC 0010 (types) ·
  amended 2026-12-24 by RFC 0011 (how `pnk` finds an app) ·
  amended 2026-12-24 by RFC 0012 (search bounds an app can set) ·
  amended 2026-12-25 by RFC 0013 (how an app's files are laid out) ·
  amended 2026-12-25 by RFC 0015 (the established names) ·
  amended 2026-12-28 by RFC 0016 (the spec comes first) ·
  amended 2026-12-29 by RFC 0018 (a fix may correct a wrong level without an RFC) ·
  amended 2026-12-29 by RFC 0019 (where a flow's values come from) ·
  amended 2026-12-29 by RFC 0020 (what a caller passes) ·
  amended 2026-12-29 by RFC 0021 (`pnk help`) ·
  amended 2026-12-29 by RFC 0022 (which constants a contract file records, and where the files go) ·
  amended 2026-12-29 by RFC 0023 (a call that is tried in part) ·
  amended 2026-12-29 by RFC 0024 (when a new order of a flow's parts is breaking) ·
  amended 2026-12-29 by RFC 0025 (what is gone from a flow, renames, and what a `part` line may name) ·
  amended 2026-12-30 by RFC 0029 (`pnk check --no-search`) ·
  amended 2027-01-01 by RFC 0035 (`pnk export tla` without a name) ·
  amended 2027-01-01 by RFC 0031 (the gem of `pnk` is called `pnk`) ·
  amended 2027-01-01 by RFC 0037 (`Pinky::Module` becomes `Pinky::BoundedContext`) ·
  amended 2027-01-01 by RFC 0038 (the proof text)
- **Amends:** RFC 0004 (a flow's steps are now its parts), RFC 0001 (two formats are provisional in v0.1.0)

## Summary

This RFC settles what an app writes and what it may depend on. It gives each concept of the domain model one spelling.
It names the **public API**, so that "breaking" can be judged, and calls everything else internal. Each module gets a
**contract file** that records what it promises and how strongly. Comparing two versions of that file shows whether a
change breaks a caller or weakens a guarantee. The command line, `pnk`, starts with five commands, and RFC 0016 adds
two. Exact formats are left to later RFCs.

The concepts are those of RFC 0004 (the domain model), RFC 0005 (repository and versions), and RFC 0006 (the store) and
RFC 0007 (verification). If a name changes in the last two, this RFC follows.

## Motivation

The other foundation RFCs say what the words mean, but nobody can write an app until the words have a spelling. RFC
0001 makes any change to the public API expensive, so it has to be small and written down before the
first tag. RFC 0001 also asks that a program catch a weakened guarantee, and that program needs something to compare.

## Design

### New names

| Name | Meaning |
|---|---|
| **public API** | Everything an app may depend on: the Ruby it writes, and also the command line, file names and refusal codes. The term is Semantic Versioning's. A change to it follows RFC 0001's steps. |
| **contract file** | One file per module, written by Pinky: what the module promises, and how strongly each rule is known to hold. |
| **answer** | What every call returns: a value or a refusal. |
| **part** | One operation in a flow's list. RFC 0004 called it a step. A **step** is now only a move of a run, and a whole flow is one step. |
| **exposed to flows** | Said of an operation that other modules' flows may use and nobody can call alone. |

### The DSL

The two modules of RFC 0004's ferry company. `Sailing` and `Board` are left out because they are written exactly as in
that RFC. The events, `Schedule` and `Depart` are left out because they look like those of `Passes`. The full program
is in the pull request.

```ruby
module Passes
  extend Pinky::Module
  exposes :issue, :show_pass
  exposes :use_rides, to: :flows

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
    part Passes::UseRides, rides: :passengers # the flow's input `passengers` is this part's `rides`
    part Board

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
| module | `extend Pinky::Module`, `exposes`, `exposes …, to: :flows` | A Ruby module is already a named boundary. `to: :flows` separates "a flow may use it" from "anyone may call it". |
| aggregate, event | a class under `Pinky::Aggregate` or `Pinky::Event` | They are the nouns of the domain. |
| state, input | `field :name, Type`, and `input { … }` around an operation's | One word for every named value, wherever it is kept. |
| operation | a class under `Pinky::Operation`, with `creates`, `changes` or `reads` | The verb says which of the three it is, and names the aggregate. |
| guard, postcondition | `requires` and `ensures`, each with its sentence | Meyer's words for the two halves of a contract. |
| invariant, machine | `invariant`, and `machine` with `on … from: … to: …` | RFC 0004's words. |
| refusal | `refusal: :code`, and `next:` beside it, on a guard, a rule or a machine | The code is for programs. The sentence, and what to do next, are for people. |
| deciding, changing | `emits`, `def decide`, and `evolve` with `creates` and `on` | `decide` is a method because it is the app's own code. `evolve` is a table, with one line per event. |
| flow | a class under `Pinky::Flow`, with one `part` per operation | A part is less than the whole, and only the whole flow happens or doesn't. |
| listing | a class under `Pinky::Listing`, with `reads`, `where` and `answers` | It is a read over many aggregates, so it shares a read's words. |
| what a call returns | `answers` | It is the only way a value leaves a module. |

A few conventions keep these keywords few:

- **A call uses the class's name.** `exposes :board_with_pass` makes `Crossings.board_with_pass(…)` run
  `BoardWithPass`.
- **An id is named after its aggregate.** `changes Sailing` takes `sailing_id`, and `creates Sailing` answers with it.
  Nobody declares it.
- **A flow asks for whatever its parts need** and no earlier part answered. `part Op, theirs: :ours` renames a value,
  for example when two parts use two passes. Several inputs of a part, and one answer, may be given one name (RFC 0025).
  A flow's `ensures` sees each aggregate under its id's name, without `_id`.
- **An operation that emits can answer with values of its events.** `answers :number` lets a later part use a number
  that an earlier one decided. Nothing else about the event gets out.
- **Every refusal an app declares can say what to do next.** A machine's `next:` goes with the status guard derived from
  it. A rule's goes with any guard that refuses with the rule's code and has no `next:` of its own.
- **The name `pinky` is reserved:** no input may use it, not even one renamed by a flow. A later RFC can then add call
  options, such as a call's identity, under `pinky:`.

**Types.** v0.1.0 has `Integer` with `min:` and `max:`, `String`, and `Pinky::Id` for the id of another aggregate.
Every input is required.

**Accepting a lower level.** A rule is expected to reach the highest level Pinky can give a rule of its sort. An app
that settles for less says so beside the rule, with a reason:

```ruby
invariant("…", accept: :searched, because: "the total multiplies two unknowns") { |order| … }
```

It works the same way on a postcondition and a machine. The levels are spelled `:proved`, `:searched` and `:runtime`, and
a level added later is accepted the same way. This is the record RFC 0001 asks for when an app lowers its own rule, and
without it the check fails (RFC 0007).

- **`because:` is required,** and an empty one fails the check.
- **It can't lower a rule that was already higher,** where an app uses `--ratchet`: that is said in `pinky.yml`
  (RFC 0016).
- **The accepted level is a floor.** The contract file records the level the rule really reaches. If that is higher,
  `check` still passes and says so, with a `Next:` step to remove the line. If it is lower, the check fails.
- **A gap in Pinky is not the app's choice.** A rule Pinky has no proof for yet, such as a flow's postcondition, needs no
  such line, and the reason reported for its level says that the gap is Pinky's. When Pinky learns to prove a new sort of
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

A caller talks to the module only, and a part's refusal comes back as the answer. Here is the call above, for a pass
with 1 ride left:

```mermaid
sequenceDiagram
  participant Caller
  participant Module as Crossings
  participant Flow as BoardWithPass (flow)
  participant Use as Passes::UseRides
  Caller->>Module: board_with_pass(sailing_id:, pass_id:, passengers: 2)
  Module->>Flow: exposed, so run it
  Flow->>Use: first part: pass_id, rides: 2
  Note over Use: requires "the pass has enough rides" fails
  Use-->>Flow: refusal :not_enough_rides, with its next:
  Note over Flow: The second part, Board, never runs.
  Flow-->>Module: the same code and next:
  Module-->>Caller: an answer: ok? is false, refusal.code is :not_enough_rides
```

In tests, `Pinky.from_empty { … }` runs a block on an empty store. Only the block and the threads it starts see that
store. Every other thread keeps its own, so tests can run in parallel.

### What is public

| Public | What an app may rely on |
|---|---|
| **The DSL** | Every spelling above, and what RFC 0004 says it means |
| **Calls** | `ok?`, `value`, `refusal` with its `code`, `message` and `next`, `Pinky::Violation`, `Pinky.from_empty` |
| **A call's inputs** | `inputs`, on every module: what a caller passes to a call that it exposes (RFC 0020) |
| **Refusal codes** | Pinky's two codes, and the order in which a call is judged (RFC 0004) |
| **The contract file** | What it records, and its place: `contracts/<module>.json` (RFC 0022). Its format is provisional |
| **The proof text** | Its place, `proofs/<module>.smt2` and `proofs/<module>.md`, and that each question in it answers `unsat` (RFC 0038). Its form is provisional |
| **The command line** | The commands, their options and exit codes. What `--json` prints is provisional |
| **The entry file** | `app.rb`, in the app's top folder: its name, and that loading it loads the whole app (RFC 0011) |
| **The layout** | `Pinky.load_app`, the names of the folders and files under `app/`, and the order they load in (RFC 0013) |
| **The settings file** | `pinky.yml`, optional, beside `app.rb`: its name, its keys and what they mean (RFC 0012) |
| **The spec** | `spec/<Module>Requirements.tla`, `spec/<Module>.tla` and its `.cfg`, the names that link them to a module, and the part of TLA+ that Pinky reads (RFC 0016) |
| **Guarantee levels** | Their names, and the level each of the app's rules reaches |
| **Signatures** | Those of the DSL, and where an app's own are written (RFC 0010). Provisional |
| **The store's promises** | What RFC 0006 promises to every app: whole transactions, as if alone, in order |

**Provisional in v0.1.0: the format of the contract file, `--json` output, and signatures (RFC 0010).** They may change
in any release, outside RFC 0001's promise on breaking changes, until an RFC after the first tag settles them. Only the
format is provisional: a weakened guarantee is breaking from the first release. `pnk diff` reads every format of the
contract file used since the previous minor release, so that it works across an upgrade from one minor release to the
next. A format that a command on `main` wrote counts as one of the next release (RFC 0022).

**Everything else is internal.** Pinky's own constants outside this list live under `Pinky::Internal`, so that
depending on one is visible in the app's code. Four things are easily mistaken for public:

- **The wording of messages,** in a refusal, an error or a command's output. That a `message` is there is public. Its
  text isn't.
- **The interface between Pinky and a store.** RFC 0006 keeps it internal until a second store exists to judge it by.
- **The form of an id.** It can be stored, passed and compared, and nothing more.
- **The order of a listing.** It isn't promised until a listing can declare one (RFC 0006), and neither the guides nor
  the console may suggest that it is.

A new entry in this list needs an RFC. The first question of "is it breaking?" is then: is it on the list?

### The contract file

Each module has one, in `contracts/` in the app's repository (RFC 0022). It records:

- **what the module exposes, to everyone or to flows:** each operation, flow and listing, with its inputs and their
  limits, what it answers, its guards' sentences, and its refusal codes in the order they are judged;
- **each flow's parts, in order, and where each value in it comes from,** one of its inputs or an earlier part, by what
  it answered or the id it created: each value that a part takes, and each that the flow answers (RFC 0019);
- **its rules:** each one's sentence, where it is declared, its guarantee level, the bounds of the search and
  how far it got (RFC 0012), and any lower level the app accepted, with the reason;
- **its spec, if it has one:** each requirement and action, its status and its level, and the last result of checking it
  (RFC 0016);
- **the values of its constants,** when the code writes them out (RFC 0022), its fields' limits and its machines' moves,
  to show when they change, and the values that the search tried for each input (RFC 0016);
- **its events:** their names and fields. They stay private to the module, but stored history will have to keep
  reading them.

Three principles hold whatever the format:

- **Pinky writes it, from the code, when a check passes.** Nobody edits it, so it can't promise what the code doesn't do.
- **The same code, the same `pinky.yml`, the same spec and the same build of Pinky give the same file,** on any machine.
  A level that varied with the load would look like a weakening. Two things also come from before (RFC 0016): the tried
  values that the base commit's file remembers, and the last result of `pnk spec`. A file made again without that result
  says that it is missing, which is never a pass.
- **It is made to be reviewed.** A changed promise is a small change to this file, in the same pull request.

### Comparing two contracts

A change to a module's contract is one of three kinds:

| Kind | When |
|---|---|
| **breaking** | A call that worked may now fail or mean something else. Something exposed, to everyone or to flows, is gone or renamed. A required input is new, or an input's limits are tighter. An input is gone, or its type no longer accepts what it did. An answered value is gone, or its type changed. In a flow, a value that a part takes, or that the flow answers, comes from somewhere else than before (RFC 0019), or an input that a part took, or a part, is gone (RFC 0025). A guard is new. A refusal code is new, renamed or judged in a different order. |
| **weakening** | A rule is gone, its level or its search bounds are lower, or the search covers fewer steps (RFC 0012). |
| **compatible** | Anything else: something new is exposed, a value is added to an answer and moves no value in the module's own flows, a limit is looser, a refusal is gone, a rule is new or stronger. |

A new refusal code is breaking because a call that used to be accepted is now refused, with a code its caller has never
seen. A new guard under an old code is breaking for the first reason. When a guard or a refusal is gone, `diff` shows
the rules that name its code, since they may have lost their protection. Rules and guards are known by their sentences,
so a reworded one shows as one gone and one new. **A gap to name:** a guard made stricter under the same sentence
doesn't show, and only a reviewer can catch it. Changes to events are shown but not judged until a store keeps history
on disk. A changed order of a flow's parts is shown as "not judged", neither breaking nor compatible (RFC 0019), unless
two of their refusals with different codes changed places. That is breaking (RFC 0024).

**Across a change of Pinky's version.** When an app's code and its `pinky.yml` are the same on both sides and only Pinky
differs, Pinky caused every difference between the two contracts. `pnk diff` shows them in two places:

- **In an app,** on upgrade: read the Upgrading section, update Pinky, run the app's own tests, run `pnk check`, then
  `pnk diff` against the commit before the upgrade. The app can run it in its own CI. `diff` shows what is promised.
  Only the app's tests can catch a change in behaviour that no contract records.
- **In Pinky's CI,** for its own example apps and test domains: the code they have on `main`, run with the libraries
  of `main` and with those of the framework PR. A breaking or weakening difference refuses the PR, unless an RFC lists
  it under Contract changes or Rule changes. That RFC has to be accepted first: a PR can't bring its own permission.
  The one exception is a fix that lowers a level that was wrong: for each rule whose level drops, it needs a test that
  shows its old level was wrong, and the change needs a line under Breaking in the changelog (RFC 0018). Any other drop
  needs an RFC, as before.

On a branch that updates Pinky and nothing else, that is two commands. On 2026-12-29, `pnk diff` isn't built yet, and
`pnk check` doesn't write the contract files yet:

```sh
bundle exec pnk check       # passes, and writes the contract files
bundle exec pnk diff main   # compares them with those of main, which still has the old Pinky
```

A check can pass after an upgrade while a promise got weaker, and `pnk diff` is what shows it. Here, the new Pinky's
search covers fewer steps within the same bounds:

```mermaid
sequenceDiagram
  actor Dev as Developer
  participant Pnk as pnk, with the new Pinky
  participant File as Contract files
  participant Git as The commit before
  Note over Dev: Updates Pinky, then runs the app's own tests.
  Dev->>Pnk: pnk check
  Pnk->>File: the check passes: write what each module promises
  Pnk-->>Dev: exit code 0
  Dev->>Pnk: pnk diff, against the commit before
  Pnk->>File: read
  Pnk->>Git: read the contract files it had
  Note over Pnk: Same code, same pinky.yml:<br/>Pinky caused every difference.
  Pnk-->>Dev: weakening: the search covers fewer steps. Exit code 1
```

A level that `diff` doesn't know is not a pass (RFC 0007). Neither is a contract file it can't read: that is exit
code 2, never "no difference".

**In an app's own changes,** the same comparison is a report. What the app promises its callers is its own decision.
With `--ratchet`, it is a verdict: no rule may be dropped or lowered, and nothing done in a spec undone (RFC 0016).

### The command line

`pnk` comes in its own library, `pinky-cli`, whose gem is called `pnk` since RFC 0031. An app adds it for development
only, so production loads neither the checks nor the solver.

| Command | What it does |
|---|---|
| `pnk new NAME` | Creates an app with one small module that passes its first check. |
| `pnk check [MODULE]` | Runs the search and the proof, reports every finding, and writes the contract file and the app's signatures (RFC 0010) when all is well. For a module with a spec, also says how much of it is done. With `--strict`, fails until all of it is (RFC 0016). With `--no-search`, proves only, and writes nothing (RFC 0029). |
| `pnk explain [MODULE]` | Says in plain language what a module does, what it refuses, and how strongly each rule holds. |
| `pnk diff BASE` | Compares the contract files with those of another commit, and sorts each change into the three kinds. With `--ratchet`, fails when a guarantee goes backwards (RFC 0016). |
| `pnk console` | Opens a Ruby prompt with the app loaded, on an empty store. |
| `pnk export tla [AGGREGATE]` | Writes the first version of a spec, from the code (RFC 0016). Without a name, one for each module that has none (RFC 0035). |
| `pnk spec [MODULE]` | Checks a spec, before or after its code exists (RFC 0016). |
| `pnk help` | Lists the commands, with exit code 0. Also `pnk -h` and `pnk --help` (RFC 0021). |

`diff` is here because it shows an app what an upgrade changed. `console` is here because the in-memory store
forgets everything when the process ends, so trying an app takes several calls in one process. It needs no language of
its own: a call is typed as it is written in Ruby.

**Exit codes:**

| Code | Meaning |
|---|---|
| 0 | The answer is yes: the check passed, or nothing is breaking or weakened. With `pnk check --no-search`, only that no problem was found in what was checked (RFC 0029). |
| 1 | The answer is no: the check has a finding, or a change is breaking or weakening. |
| 2 | There is no answer: a wrong argument, an app that doesn't load, a missing solver, or nothing to check. An app never decides this code (RFC 0011). |

- **Every failure ends with a `Next:` line** that says what to do. That includes a finding with two ways out, such as
  an unconfirmed case (RFC 0007). The line is always there. Its wording may change.
- **`check`, `explain` and `diff` take `--json`.** They then print one JSON document and nothing else on standard
  output, with the next step as a value in it.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Format of the contract file and of `--json` | They follow from what a real check has to report. They are provisional until that RFC, soon after the first tag. |
| Paging and order for a listing | We need real apps first. Both are to arrive as compatible additions: optional inputs, and the same shape of answer. |
| A call's identity | It needs a store that remembers calls. The name `pinky` is reserved for it. |
| More types, optional inputs, defaults, limits on text | They depend on what the prover can follow. Limits on text come early. |
| The spelling of a value for a field that older events lack | No event outlives the process yet. It comes with the on-disk format. |
| The interface for writing a store | It takes a second store to judge it by. |
| Generators beyond `new` | We need to see what people write by hand again and again. |
| REST, MCP, pages, and who may call | They sit on top of what a module exposes, and each adds to the contract. |
| How Pinky's CI finds the RFC that allows a change | It is tooling, and the principle comes first. |

## Contract changes

All are new, so all are *compatible*.

- `Pinky::Module`, `exposes`, and its `to: :flows`: new — a module says what others may use.
- `Pinky::Aggregate`, `Pinky::Event`, `Pinky::Id`, `field`, `invariant`, `machine`, `evolve`: new — the state and its rules.
- `Pinky::Operation`, `creates`, `changes`, `reads`, `emits`, `input`, `requires`, `ensures`, `answers`, `decide`: new
  — what an app can do.
- `Pinky::Flow`, `part`: new — several operations as one.
- `Pinky::Listing`, `where`: new — a read over many aggregates.
- `refusal:`, `next:`: new — a code for programs, and a next step for people.
- `accept:`, `because:`: new — an app records a lower level on purpose.
- `pinky:` in a call: reserved — call options can come later without clashing with an app's inputs.
- Answers, `Pinky::Violation`, `Pinky.from_empty`, `:invalid_input`, `:not_found`: new — how an app is called.
- The contract file: new, its format provisional — what `pnk diff` compares.
- `pinky-cli` (the gem `pnk` since RFC 0031), `pnk` with its five commands, `--json` (its output provisional) and exit codes: new — the command line.

## Rule changes

None. A rule's level becomes part of its module's contract, so a program can see it drop.

## Migration path

None: there is no code and no app yet.

## Prior art

**The prototype** (`pinky-shop-sample` at `5971540`; read for reasons, no code taken).

- **Kept:** a contract file per module, written by a passing check (`docs/guides/contracts.md`, §13), and a comparison
  that refuses a breaking or weakening change unless a document approved earlier lists it
  (`docs/design/contract-changes.md`).
- **Changed:** a new refusal code was compatible if it came last (same file, "Compatible"). Here it is breaking.
- **Changed:** the command line grew to 24 commands (`bin/pnk help`). We start with 5, and each new one needs an RFC.
- **Learned:** with a time limit on the solver, a busy machine left cases undecided (`docs/design/proofs.md`, "A
  deterministic limit"). Hence "the same code gives the same file".

**A throwaway sketch** in the pull request runs every DSL spelling in this RFC. It shows that the spelling holds
together, and nothing about checking, proving or the command line.

## Grounding

- **Ousterhout, *A Philosophy of Software Design*, ch. 4 (deep modules).** The test for each keyword was how much it
  hides. `changes Sailing` stands for loading, the id, the missing case, the status guard, the transaction and storing.
- **Evans, *Domain-Driven Design*, ubiquitous language and published language.** One word, one meaning: hence `part`.
  The contract file is a module's published language, so it leaves out how anything is done.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 1.** Hyrum's Law: whatever can be observed
  will be depended on. Hence a closed list. **Departure:** two observable formats are provisional, and we say so.
- **Bertrand Meyer, "Applying 'Design by Contract'" (1992).** A subcontractor may ask less of the caller and promise
  more, never the reverse. The three kinds of change apply his rule to a module's next version.


## Alternatives

1. **Do nothing, and call public whatever the first release contains.** Hyrum's Law would then write the list for us.
2. **Public unless marked internal.** Less to write, but forgetting a mark would be a promise.
3. **`pnk call` instead of `console`.** Better for scripts, and worth adding once a store outlives the process.

## Unresolved questions

None that block acceptance.

## Discussion

### First round

All four leads approve, at `149a53b`. tickoff marked one change as a blocker, and printfarm two. All three are taken.

**Decided: a flow has parts, and `step` belongs to runs.** The draft used `step` for both, which confused printfarm, chirp
and tickoff. storefront would have kept it in flows, where people write it every day. But RFC 0004 is accepted and defines
a step as a move of the system, and RFC 0007 builds on that.
- **printfarm's blocker** was the danger behind the word: "a crash can fall between steps" would seem to allow one between
  a flow's operations. `part` makes no such claim. Using the rides and boarding are the two parts of one crossing.
- printfarm's own word, `runs`, would give "run" a second meaning. So would chirp's `call`, which is a kind of step.

**printfarm (lead):**
- **Blocker:** reserve room for a call's identity. Taken as a reserved name. The identity itself waits for its own RFC.
- `because:` can't be empty, and an accepted level is a floor. Taken. chirp asked for the first too.
- Show a refusal that is gone beside the rules it protected. Taken.
- `from_empty` must not empty the store under other threads. Taken, for chirp's parallel tests too.

**tickoff (lead):**
- **Blocker:** `next:` on a machine's refusal and on a rule's. Taken. The commonest "no" is a status, and it has to help.
- Don't let the order of a listing look promised. Taken.

**storefront (lead):**
- Say when a rule reaches more than was accepted. Taken, without failing the check, so a better prover breaks no app.
- On RFC 0007: a level held back by Pinky must not read as the app's choice. Taken here, where levels are spelled.

**chirp (lead):**
- A new guard under an old code went unseen. Taken: guards are recorded, and what still can't be seen is named.
- `accept:` takes any level, and paging arrives compatibly. Taken. Limits on text come early, but without a date.

**All four** agree that a new refusal code is breaking. **The maintainer** made the two formats provisional, as decided in
issue #6: fixed before any real check has run, they would be guesses that apps then pay for.
