# RFC 0004: The domain model

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#7
- **History:** draft 2026-12-24 · discussion 2026-12-24

## Summary

This RFC decides the words every Pinky app is written in. A **module** is a bounded context. It holds **aggregates**,
whose **state** changes only through **events**. An **operation** acts on one aggregate: its guards refuse a call or let
it through, `decide` says which events happen, and `evolve` says what each event does to the state. **Invariants**, a
**state machine** and **postconditions** say what must stay true. A **flow** runs several operations as one transaction,
and it is the only place where modules meet. A module shows other code only what it **exposes**. Every guarantee has one
of three levels: **proved**, **searched** or **checked at runtime**.

## Motivation

Pinky has no code yet, and everything after this RFC depends on these words: stored events, the checker, the prover,
the contract files, the command line. A word that reaches an app's code, its stored history and its callers is expensive
to change, so the words come first.

Apps need three things from them:

- **One place for each rule.** A shop, a to-do list and a machine controller all have rules such as "never more than
  there is" and "not once it's closed". Scattered over handlers and database constraints, nobody can list them and no
  tool can check them.
- **Code a tool can follow.** Pinky promises that what is proved is what runs. That needs deciding and changing state to
  be pure functions, kept apart from storage and the outside world.
- **Edges.** An app grows by adding modules. If any module can read another's state, every rule depends on everything,
  and neither a person nor a prover can take one module at a time.

The prototype showed that this shape works, and also what it costs when words are added one at a time. Prior art lists
what was retrofitted.

## Design

### A worked example: a ferry

A ferry company runs crossings. Passengers board a sailing with a prepaid pass, and each passenger uses one ride. Two
rules matter: the ferry is never overloaded, and nobody boards without a ride. There are two bounded contexts, because
the people who sell passes and the people who load the ferry use different words.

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

    invariant("a pass never has fewer than zero rides left", refusal: :not_enough_rides) do |pass|
      pass.rides_left >= 0
    end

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

    requires("the pass has a ride for every passenger", refusal: :not_enough_rides) do |pass, input|
      input.rides <= pass.rides_left
    end

    def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
  end

  class ShowPass < Pinky::Operation
    reads Pass
    answers :rides_left
  end
end
```

```ruby
module Crossings
  extend Pinky::Module

  exposes :schedule, :depart, :show_sailing, :board_with_pass

  class SailingScheduled < Pinky::Event
    field :capacity, Integer
  end

  class PassengersBoarded < Pinky::Event
    field :passengers, Integer
    field :pass_id, Pinky::Id
  end

  class SailingDeparted < Pinky::Event
  end

  class Sailing < Pinky::Aggregate
    field :capacity, Integer
    field :aboard, Integer

    invariant("no more passengers are aboard than the ferry carries", refusal: :full) { |s| s.aboard <= s.capacity }
    invariant("the number aboard is never negative") { |s| s.aboard >= 0 }

    machine :status, refusal: :not_boarding do
      on SailingScheduled, to: :boarding
      on PassengersBoarded, from: :boarding
      on SailingDeparted, from: :boarding, to: :departed
    end

    evolve do
      creates(SailingScheduled) { |event| new(capacity: event.capacity, aboard: 0) }
      on(PassengersBoarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
      on SailingDeparted
    end

    def places_left = capacity - aboard
  end

  class Schedule < Pinky::Operation
    creates Sailing
    emits SailingScheduled
    input { field :capacity, Integer, min: 1 }

    def decide(input) = [SailingScheduled.new(capacity: input.capacity)]
  end

  class Board < Pinky::Operation
    changes Sailing
    emits PassengersBoarded
    input do
      field :passengers, Integer, min: 1
      field :pass_id, Pinky::Id
    end

    requires("everyone boarding has a place", refusal: :full) do |sailing, input|
      input.passengers <= sailing.places_left
    end
    ensures("boarding takes exactly the places asked for") do |before, after, input|
      after.places_left == before.places_left - input.passengers
    end

    def decide(_sailing, input) = [PassengersBoarded.new(passengers: input.passengers, pass_id: input.pass_id)]
  end

  class Depart < Pinky::Operation
    changes Sailing
    emits SailingDeparted

    def decide(_sailing, _input) = [SailingDeparted.new]
  end

  class ShowSailing < Pinky::Operation
    reads Sailing
    answers :status, :places_left
  end

  class BoardWithPass < Pinky::Flow
    step Passes::UseRides, rides: :passengers
    step Board

    ensures("a ride is used for every place taken") do |before, after, _input|
      before[:pass_id].rides_left - after[:pass_id].rides_left ==
        before[:sailing_id].places_left - after[:sailing_id].places_left
    end
  end
end
```

Calling it:

```ruby
Crossings.schedule(capacity: 3)                                            # sailing_id: 1
Passes.issue(rides: 5)                                                     # pass_id: 1
Crossings.board_with_pass(sailing_id: 1, pass_id: 1, passengers: 2)        # accepted
Crossings.board_with_pass(sailing_id: 1, pass_id: 1, passengers: 2)        # refused, :full
Passes.show_pass(pass_id: 1)                                               # rides_left: 3
Crossings.depart(sailing_id: 1)                                            # accepted
Crossings.board_with_pass(sailing_id: 1, pass_id: 1, passengers: 1)        # refused, :not_boarding
```

In the fourth call the first step had already taken two rides. The refusal by the second step gives them back, because a
flow is one transaction. `Passes.use_rides` and `Crossings.board` can't be called at all: a ride is only ever used by
boarding.

### The names

**Concepts.** These words appear in the docs, in error messages and in every later RFC.

| Name | Meaning |
|---|---|
| **module** | A bounded context: one model, one vocabulary, and the only boundary between parts of an app. |
| **aggregate** | A thing with an identity whose rules hold as a whole. The unit of consistency: an operation changes exactly one. |
| **state** | The values of one aggregate at one moment. Immutable, and always the result of folding its events. |
| **id** | The identity of one aggregate. Opaque: it can be compared for equality and passed on, nothing else. |
| **event** | Something that happened to one aggregate, named in the past tense and never changed. |
| **operation** | The only way to act on an aggregate: it creates, changes or reads one. |
| **input** | The typed values a caller passes to an operation, apart from the id. |
| **guard** | A condition on the state and the input under which a call may go ahead. |
| **rule** | What must stay true, whatever the code does: an invariant, a machine's moves, or a postcondition. |
| **invariant** | A rule about one state of one aggregate. It holds after every step. |
| **state machine** | A rule about an aggregate's status: which events may happen in which status, and where each one leads. |
| **postcondition** | A rule about one operation or flow: how the state after relates to the state before and the input. |
| **flow** | Several operations run in order as one transaction. All of them happen, or none does. |
| **refusal** | The normal answer "no": a code and the sentence of the guard. Nothing changed. |
| **violation** | An accepted call that would break a rule. A bug in the app, never an answer: it raises, and nothing is stored. |
| **step** | One move of the system from one state to the next. An accepted operation is one kind of step. |
| **run** | A sequence of steps from the empty system. |

**The DSL.** This is the whole public surface this RFC adds.

| Name | Where | Meaning |
|---|---|---|
| `Pinky::Module` | extended by a module | Makes a Ruby module a bounded context. |
| `exposes :a, :b` | module | The operations and flows other code may call, as methods of the module. |
| `exposes :a, to: :flows` | module | An operation that other modules' flows may use as a step, and nobody may call. |
| `Pinky::Event`, `Pinky::Aggregate`, `Pinky::Operation`, `Pinky::Flow` | superclasses | The four kinds of class a module holds. |
| `Pinky::Id` | field type | A reference to an aggregate. |
| `field :name, Type` | event, aggregate, input | A named, typed value. |
| `invariant "sentence", refusal: :code` | aggregate | An invariant. The code is optional. |
| `machine :field, refusal: :code` | aggregate | The state machine and the status field it owns. |
| `on Event, from:, to:` | `machine` | The statuses an event may happen in, and the one it leads to. No `to:` means the status stays. |
| `evolve` | aggregate | What each event does to the state, one line per event. |
| `creates(Event)`, `on(Event)` | `evolve` | The event that creates the aggregate; any other event. `on` without a block changes only the status. |
| `new(...)`, `state.with(...)` | `evolve` blocks | The first state; a copy with some fields replaced. |
| `creates`, `changes`, `reads` | operation | The one aggregate it acts on, and how. |
| `emits` | operation | The events `decide` may return. |
| `input` | operation | The fields a caller passes. |
| `requires "sentence", refusal: :code` | operation | A guard. |
| `decide` | operation | From the state and the input to a list of events. |
| `ensures "sentence", refusal: :code` | operation, flow | A postcondition. The code is optional, and only an operation's may have one. |
| `answers` | read operation | The fields a caller gets back. |
| `step Operation, theirs: :ours` | flow | One operation to run, with inputs renamed where the two vocabularies differ. |
| `Pinky::Result`: `ok?`, `value`, `refusal` | answer of a call | A hash of ids or answered fields, or a refusal. |
| `Pinky::Refusal`: `code`, `rule` | in a result | The code to act on; the sentence to show a person. |
| `Pinky::Violation` | raised | A broken rule. |
| `:invalid_input`, `:not_found` | refusal codes | The two codes Pinky itself answers with. An app doesn't declare them. |

An id's name follows from the aggregate: a `Sailing` is identified by `sailing_id`, in calls, answers and flows.

### Modules

A module owns its aggregates, events, operations and flows. Code outside it can call what it exposes and nothing else:
not its states, not its events, not an operation it left out. There is no separate facade class. The module is the
facade, and an operation's name and input are its signature.

`exposes` decides what is reachable, not who may reach it. Who may call what belongs to a later RFC.

A module may name another module in one place, a flow's `step`. So the dependencies between modules can be read from the
flows alone.

### Aggregates and ids

An aggregate has one root and no parts with an identity of their own. If a part needs an identity, it is another
aggregate. Aggregates refer to each other by `Pinky::Id`, never by holding one another, and nothing loads a second
aggregate while a rule is being evaluated.

- **The store gives out ids**, at creation. `decide` never sees or chooses the new one. The app can't compute with an
  id or sort by it, so this RFC works with integers, UUIDs or anything else, and with other values the store may assign
  and record at creation. A later RFC on stored events chooses.
- **An id promises little.** A field of type `Pinky::Id` doesn't prove that the aggregate exists. Only an operation or a
  flow that acts on that aggregate finds out, and answers `:not_found` if it doesn't.
- **There is no delete.** An aggregate that is over has a status that says so.

### Events, `decide` and `evolve`

`decide` answers "what happens?" and `evolve` answers "what does that change?". Both are **pure**: the same arguments
give the same answer, with no clock, randomness, storage or outside call. So are guards, invariants and postconditions.
A value the outside world supplies, such as the time, comes in as input.

- `decide` returns a list of events. For a creation the first must be the aggregate's creation event, and the only one
  of its kind. For a change, an empty list means there was nothing to do, and the call succeeds.
- `evolve` has exactly one line per event. It decides nothing: a choice made there would be made again on every replay,
  by whatever code is current then. Choices belong in `decide`, and the event records them.
- The status is written by the machine alone. An `evolve` block that sets it is an error.
- An event's meaning never changes. When the domain learns a new fact, it gets a new event.

**Growing an aggregate.** The state is folded, so a new field needs no change to old events. To give existing
aggregates a due date, add a `due_on` field, start it empty in the `creates` line, and set it in a new `DueDateSet`
event. History written before the change folds to "no due date". That is a compatible change, as long as the old history
also satisfies any rule added with the field (RFC 0001). Adding a field to an *event* changes a stored format, and
belongs to the later RFC on stored events.

### The state machine

A machine lists, for each event, the statuses it may happen in and the one it leads to. The statuses are those the lines
name. The creation line has only `to:`.

**One target per event and status.** An event that could lead to two places hides a decision. A delivery that may be
partial or complete is two events, and `decide` picks. The status then follows from the event's name, for the reader and
for the replay.

**The status guard is derived.** When none of the events an operation emits may happen in the current status, the call is
refused with the machine's code. Nobody writes that guard, so nobody forgets it. An operation that gets past it and then
emits an event its status forbids has broken a rule: a violation, not a refusal.

An aggregate has at most one machine. The machine names its field, so a second one can be allowed later.

### Rules and guards: said twice, on purpose

A guard is how the code keeps a rule. The rule is what the code must keep. They are written separately so that they can
be compared:

- a guard that is **too weak** lets through a call that breaks a rule;
- a guard that is **too strict** refuses a call that would have broken nothing.

`refusal:` joins the two. A refusal is **justified** when letting the call through would have broken a rule that names
the same code. In the ferry, `Board`'s guard says `:full`, and so does the capacity invariant. If the guard compares with
`capacity` instead of `places_left`, the shortest run that shows the mistake has three steps: schedule a sailing for 1,
board 1, board 1.

Two rules are written only once, because a second copy could only catch a typing error:

- the status guard, derived from the machine;
- a limit on one input alone (`min: 1`), which refuses with `:invalid_input`.

An invariant without a code is one that no call is expected to threaten, such as "the number aboard is never negative".
An `ensures` has a code when it is about the call rather than the result, such as "a sailing is only boarded at today's
fare".

### What happens to a call

```mermaid
flowchart TD
  C["a call"] --> I{"input has the right<br/>types and limits?"}
  I -- no --> R1["refused :invalid_input"]
  I -- yes --> F{"aggregate exists?"}
  F -- no --> R2["refused :not_found"]
  F -- yes --> S{"status allows it?"}
  S -- no --> R3["refused, the machine's code"]
  S -- yes --> G{"guards hold,<br/>in written order?"}
  G -- no --> R4["refused, the first failing guard's code"]
  G -- yes --> D["decide, evolve"]
  D --> K{"every rule holds?"}
  K -- no --> V["violation: raised, nothing stored"]
  K -- yes --> E["events stored, call accepted"]
```

The order is fixed and is part of the contract, so a call that is wrong in two ways always gets the same code. Guards
are asked in the order they are written. There is no separate ranking of codes.

An accepted call that creates or changes answers with ids only. To see the result, read it.

### Flows

A flow lists operations as steps. Its input is the union of its steps' inputs and ids, after renaming. Each step runs
exactly as it would alone, with all its guards and rules, on the state the steps before it left. The first refusal is the
flow's refusal, and nothing any step did is kept. When every step is accepted, the flow's own `ensures` are checked, and
then everything is stored at once.

A flow's `ensures` gets `before` and `after`, which map each id to its aggregate. From its own module it sees the whole
state. From another module it sees only the fields that module's exposed read operations answer. If `Passes` stopped
exposing `show_pass`, the flow's rule could no longer read `rides_left`.

A flow's postcondition covers that flow and nothing more. "A ride is used for every place taken" is true of each
`board_with_pass`. It does not state that all rides used and all places taken add up across the whole system.

### Read operations

A read names one aggregate and the fields it answers: declared fields, the status, or a method of the aggregate that
takes no argument, such as `places_left`. It has no `decide` and no events, so it can't change anything. What it answers
is a contract. What it doesn't is private.

A read answers about one aggregate, by id. Reading many is outside this RFC (question 1).

### Three levels of guarantee

| Level | Meaning |
|---|---|
| **proved** | Holds for every input and every state the invariants allow, with no limit on size. Shown for one step and for creation, so by induction it holds in every run. |
| **searched** | Held in every run explored, within bounds that are always reported. Says nothing beyond them. |
| **checked at runtime** | Tested while the app runs. A call that fails the test stores nothing. |

The first two never replace the third: every invariant, machine and postcondition is also checked at runtime, on every
call that passes its guards. These are the levels each rule is **designed** to reach. No checker or prover exists yet. Later RFCs build
them, and until they do every rule here is only checked at runtime.

| Guarantee | Level | Why |
|---|---|---|
| Every accepted step keeps every invariant | proved | One aggregate, one step |
| An event happens only in a status its machine allows | proved | Same |
| An operation's `ensures` holds | proved | Same |
| A flow's `ensures` holds | proved | A fixed list of steps over a fixed number of aggregates |
| `decide` returns only events in `emits` | proved | Same as an invariant |
| Every refusal by a guard is justified | searched | Only a state that can really be reached makes a guard too strict |
| Every guard can refuse, every move of a machine can happen | searched | Needs a run that shows it |
| Input has the declared types and limits | checked at runtime | It comes from outside |

Four things are **assumed**, and everything above rests on them:

- `decide`, `evolve`, guards and rules are pure. Ruby can't enforce that, and a check by reading the code can miss cases.
- The store runs each call and each flow as if it were alone, and keeps all of its events or none.
- Stored events are exactly the ones Pinky wrote.
- The app writes the rules it means. A rule nobody wrote is invisible at every level.

Code the prover can't follow lowers its rule to searched. How that is declared and shown belongs to a later RFC.

### Where later RFCs plug in

None of these is in v0.1.0, except bounded lists of records. Each has a place:

- **Bounded lists of records,** such as the lines of an order, as an input and as a field: part of their aggregate, with
  no identity of their own. A later RFC on types and bounds, also for v0.1.0, specifies the type, its limit and the flow
  step that runs once per element.
- **Commands to outside systems:** decided by an operation, sent from its stored event after the transaction. News
  coming back is another operation, and an outcome not known yet is a status.
- **Unbounded collections:** the members are aggregates that hold their owner's id. An invariant sees one state, so a
  rule over many members needs a word of its own.
- **A count or sum kept equal to a collection:** a new kind of field that Pinky maintains, that `evolve` can't write and
  that rules can read.
- **Concurrency, crashes and time passing:** new kinds of step in a run. The time itself comes in as input.
- **Jobs:** they start from stored events and call operations.
- **The web layer and MCP:** they call what a module exposes, and nothing else.

### Out of scope for v0.1.0

Left out on purpose. Each can be added without breaking an app that uses the words above:

- a second machine on one aggregate, and goals such as "a sailing can always depart";
- a flow inside a flow, a branch or loop in a flow, and a later step using an id an earlier step created;
- modules reacting to each other's events, and everything the section above leaves to a later RFC except bounded lists;
- optional fields, defaults, money, dates and text, which belong to types;
- who may call an operation;
- file layout, the format of stored events, and the contract files.

## Contract changes

All compatible: Pinky has no public surface yet.

- `Pinky::Module`, `exposes`, `exposes to: :flows`: added, compatible — a module's boundary, in one line.
- `Pinky::Event`, `Pinky::Aggregate`, `Pinky::Operation`, `Pinky::Flow`, `Pinky::Id`: added, compatible — the kinds of
  thing a module holds, and references between them.
- `field`: added, compatible — one declaration for events, aggregates and inputs. The set of types and limits belongs to
  a later RFC; `Integer`, `Pinky::Id` and `min:` are used here as the least the example needs.
- `invariant`, `machine`, `evolve`, and `creates` / `on` inside them: added, compatible — an aggregate's rules and its
  fold.
- `creates`, `changes`, `reads`, `emits`, `input`, `requires`, `decide`, `ensures`, `answers`: added, compatible — an
  operation's contract.
- `step`: added, compatible — a flow's contract, with `ensures`.
- `Pinky::Result`, `Pinky::Refusal`, `Pinky::Violation`: added, compatible — the three ways a call can end.
- Refusal codes `:invalid_input` and `:not_found`, and the order in which refusals are decided: added, compatible — a
  caller can rely on them.

## Rule changes

Added: the guarantees of "Three levels of guarantee", at the levels stated there. None is removed or weakened.

## Migration path

None: there is no code and no app yet.

## Prior art

**The prototype** (`pinky-shop-sample` at `412fa8a`; read for reasons, no code taken).

What worked, and is kept:

- **`decide` and `evolve`** shared by production, the search and the proof (`README.md`, "Why events instead of rows").
- **A rule written twice** (`README.md`, "Why: a rule written twice"). A loosened stock guard passed all 10 of the
  module's unit tests, and the search found the three calls that break the invariant.
- **One line per event in `evolve`, status moves in the machine** (`docs/design/evolve.md`). Sophie's picks there stand,
  except for several targets per event and hand-written status guards, both below.
- **Flows** as the only meeting point of modules, in one transaction (`docs/design/proofs.md` §6).

What was retrofitted or hurt, and is changed:

- **`evolve` came late.** It began as one method with a `case`, which gave `nil` for an unknown event in two modules, and
  the status move was written twice (`evolve.md`, "What and why"). Here an event without its line fails at load.
- **An operation's events were read from its compiled code** (`vendor/pinky/lib/pinky/machine.rb`, `emits`), because
  nothing declared them. Hence `emits`.
- **Status guards were written by hand:** 16 of the shop's 45 `requires` test only the status, which the machine
  already governs. They are derived here, Sophie's later preference. Bound guards stay written twice.
- **Several targets per event** served 2 of the shop's 26 machine lines, and cost a rule for who picks the status and
  a check that ran for operations but not on replay (`evolve.md`, "The rules"). Dropped, at the price of a second event
  name in those two cases.
- **Codes had a global ranking.** Each of the shop's five `refusal_order` lists had to give a shared code the same rank
  as the others, with a second list per operation to break ties (`domain.rb`, `operation.rb`). Here the written order of
  the guards is the order.
- **Facades repeated the operations:** 23 `call` lines restating each operation's name and inputs. Hence `exposes`.
- **Inputs were typed by hand three times over,** as a declaration, a reader and a constructor
  (`vendor/pinky/lib/pinky/value.rb`). Sophie's pick was types written by a person rather than inferred, and `field`
  keeps that with one line. How static types follow from it is for the later RFC on types.

**The decider pattern** (Jérémie Chassaing, "Functional Event Sourcing Decider", 2021): `decide`, `evolve` and an initial
state. Pinky's creation event takes the place of the initial state.

**The worked example was run** on a throwaway sketch of these keywords, given in the pull request so that anyone can
repeat it. The calls above gave the answers shown. A search over one sailing of capacity 1 to 3 found every `:full`
refusal justified, and with the guard broken as described it found the three-step run. It shows that the words fit
together. It says nothing about performance, proofs or storage.

## Grounding

- **Evans, *Domain-Driven Design*, ubiquitous language and bounded context.** A module is a context with its own words,
  which is why a flow can rename an input (`rides: :passengers`): that line is the translation between two contexts.
  *Aggregates:* one root, invariants kept inside the boundary, everything else referred to by identity. *Domain events:*
  past tense and immutable. *Supple design:* `decide` and `evolve` are side-effect-free functions, invariants and
  postconditions are his assertions, and sentences on guards and rules are intention-revealing.
- **Vernon, *Implementing Domain-Driven Design*, ch. 10 (aggregates).** Small aggregates, references by identity, one
  aggregate per transaction. **Departure:** a flow changes several aggregates in one transaction, where Vernon and Evans
  would make them eventually consistent. A half-finished flow ("the ride is used, nobody boarded") is a state nobody in
  the domain has a word for, and repairing it is code each app would have to get right. The price is that everything a
  flow touches must be in one store, and that busy aggregates contend. The rule holds everywhere else: an operation
  changes one aggregate, and an invariant sees one.
- **Ousterhout, *A Philosophy of Software Design*, deep modules.** Each keyword had to hide something. `machine` hides
  the status field, its guards and its checks. `exposes` replaced a class. *Information hiding:* a flow sees of another
  module only what that module already answers. *Define errors out of existence:* a read can't write and a status guard
  can't be forgotten. **Departure:** writing a rule and its guard separately is duplication, which Ousterhout would remove.
  It is kept because the comparison is what finds the bug.
- **Lamport, *Specifying Systems*, ch. 2.** A system is an initial condition and a next-state relation. Creation gives the
  first, accepted operations the second, and a refused call is a stuttering step: nothing changes. An invariant is proved
  the way he proves one, as true at the start and kept by every step. That is why invariants see one state and rules
  about a change are postconditions.
- **Meyer, *Object-Oriented Software Construction*:** design by contract (`requires`, `ensures`, `invariant`) and
  command-query separation. An operation changes or answers, and a change gives back only ids. **Departure:** in Meyer's
  contracts a broken precondition is the caller's bug. In Pinky it is a refusal, a normal answer, because callers are
  often people and agents who can't know the state in advance.

## Alternatives

1. **Do nothing: let the checker or the stored events define the words as they need them.** That is how the prototype
   grew, and Prior art lists the result.
2. **State as rows, with rules as validations.** Familiar, and less to learn. But an update carries no reason, so there
   is no step to state a rule about, and the code that changes the row is out of the prover's reach.
3. **Events without `decide`: operations change the state directly and Pinky records the difference.** Shorter. The
   history would then say which fields changed and not what happened, and nobody could read it in the domain's words.
4. **Derive every guard from the rules.** No duplication: try the call, and refuse if a rule breaks. But a wrong rule
   would then refuse wrongly with nothing to disagree with it, and too strict a rule could never be found.
5. **Eventual consistency between modules, no flows.** Closer to Evans and Vernon. Each app would write its own repairs,
   and "a ride is used for every place taken" could be searched but not proved for a single step. It can be added later
   beside flows, for work that crosses stores.
6. **Rank refusal codes for the whole app**, as the prototype did. It catches a guard written in the wrong place. It is
   also a list every module has to agree on, which is what a bounded context exists to avoid.
7. **Call the class `State` rather than `Aggregate`.** Shorter and more familiar. But the class is the thing with an
   identity and rules, while a state is its value at one moment, and rules such as `ensures` need to speak of two states
   of one aggregate.

## Unresolved questions

To settle in the discussion:

1. **Reading many aggregates.** With this RFC alone an app can show one sailing, not today's sailings. Does v0.1.0 need a
   small, always-limited list read? No rule depends on it, so it can come from its own RFC, but an app may not be usable
   without it. The maintainer's view: it is needed early, and belongs in its own RFC.
2. **One target per event and status.** Is there a domain where splitting the event gives two names nobody would say
   aloud? One convincing example would bring several targets back.
3. **Codes across modules.** A flow passes on the refusal code of another module's operation, so its caller sees that
   module's word. Should a flow be able to rename a code as it renames an input? The maintainer's view: not until an app
   needs it. It can be added compatibly.

Everything deliberately left out is under "Out of scope for v0.1.0".

## Discussion

Raised by app leads on issue #6 before this RFC opened:

- **Room for a count kept equal to a collection.** Taken as a place to plug in, not a design.
- **Where bounded lists of records belong,** with a flow step per element. Decided: a later RFC on types and bounds. This
  one says what such a list is: part of its aggregate.
- **Ids and gapless numbers assigned by the store.** Left to a later RFC on stored events. Ids are opaque here, so that
  RFC is free to choose.
- **A run made of steps, not only of calls.** Taken: that is how "run" and "step" are defined.
- **Adding a field to an existing aggregate should be compatible.** It is, under "Growing an aggregate". A field added to
  an event is left to stored events.
