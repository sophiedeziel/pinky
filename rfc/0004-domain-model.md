# RFC 0004: The domain model

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#7
- **History:** draft 2026-12-24 · discussion 2026-12-24 (cut to concepts and boundaries, 2026-12-24)

## Summary

This RFC settles the concepts every Pinky app is written in, and the boundaries between them. A **module** is a bounded
context that holds **aggregates**. An aggregate's **state** changes only through **events**. An **operation** acts on one
aggregate: its **guards** refuse a call or let it through, `decide` says which events happen, and `evolve` says what each
event does to the state. **Invariants**, a **machine** and **postconditions** say what must stay true. A **flow** runs
several operations as one transaction, and is the only place where modules meet. Everything more specific is left to later
RFCs, listed at the end of the Design.

## Motivation

Pinky promises that what is proved is what runs. That needs a model a tool can follow: rules stated in one place, pure
functions for deciding and changing state, and boundaries small enough to reason about one at a time. How events are
kept, how rules are checked and what an app may depend on are all defined in terms of these concepts, so they come first.

Every app needs the same thing from them: a place to say "never more than there is" and "not once it's closed", once,
where it is enforced and can be checked.

## Design

### The concepts

| Name | Meaning |
|---|---|
| **module** | A bounded context: one model, one vocabulary, and the only boundary between parts of an app. |
| **aggregate** | A thing with an identity whose rules hold as a whole. An operation acts on exactly one. |
| **state** | The values of one aggregate at one moment. Immutable, and always the result of folding its events. |
| **event** | Something that happened to one aggregate. Named in the past tense, and never changed. |
| **operation** | The only way to act on an aggregate: it creates, changes or reads one. |
| **input** | The values a caller passes to an operation. |
| **guard** | A condition on the state and the input under which a call may go ahead. |
| **`decide`** | From the state and the input to the events that happen. |
| **`evolve`** | From the state and one event to the next state. |
| **rule** | What must stay true, whatever the code does: an invariant, a machine or a postcondition. |
| **invariant** | A rule about one state of one aggregate. It holds after every step. |
| **machine** | A rule about an aggregate's status: which events may happen in which status, and where each one leads. |
| **postcondition** | A rule about one operation or flow, comparing the state after with the state before and the input. |
| **read** | An operation that answers about one aggregate and changes nothing. |
| **flow** | Several operations run in order as one transaction: all of them happen, or none does. |
| **refusal** | The normal answer "no": a code and a sentence. Nothing changed. |
| **violation** | A call that passed its guards and would break a rule. A bug in the app, never an answer. Nothing is stored. |
| **step** | One move of the system from one state to the next. An accepted operation is one kind of step. |
| **run** | A sequence of steps from the empty system. |

### An example

A ferry company sells passes with prepaid rides, and boards passengers on sailings. The ferry must never be overloaded,
and nobody boards without a ride. Passes and crossings are two modules, because the people who sell passes and the people
who load the ferry use different words. **The spelling is illustrative.** This RFC settles what the words mean, not the
exact syntax.

```ruby
module Crossings
  class Sailing < Pinky::Aggregate
    field :capacity, Integer
    field :aboard, Integer

    invariant("no more passengers are aboard than the ferry carries", refusal: :full) { |s| s.aboard <= s.capacity }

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

  class Board < Pinky::Operation
    changes Sailing
    emits PassengersBoarded
    input { field :passengers, Integer, min: 1 }

    requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.passengers <= sailing.places_left }
    ensures("boarding takes exactly the places asked for") do |before, after, input|
      after.places_left == before.places_left - input.passengers
    end

    def decide(_sailing, input) = [PassengersBoarded.new(passengers: input.passengers)]
  end

  class BoardWithPass < Pinky::Flow
    step Passes::UseRides, rides: :passengers
    step Board
  end
end
```

If the ferry is full, `Board` refuses with `:full`, and the rides that `UseRides` had just taken are given back, because
the flow is one transaction.

### Boundaries

**Between modules.** A module shows the operations and flows it chooses to expose, and nothing else. Its states, its
events and its other operations stay inside. It may also offer an operation to other modules' flows without letting
anyone call it alone: `Passes` offers `UseRides` that way, so a ride is only ever used by boarding. A flow's step is the
only place where one module names another, so the flows show every dependency between modules. Of another module's
aggregates, a flow's rules see only what that module's exposed reads answer.

**Between aggregates.** An aggregate refers to another by its id and never holds it. No guard, `decide`, `evolve` or
invariant can load a second aggregate. A relation between two is stated by the flow that changes both, as a postcondition
of that flow. It says nothing about the system as a whole.

**Between deciding and changing.** `decide` makes the choices, and its events record them. `evolve` makes none, because it
runs again on every replay. Each operation names the events it may emit, and `evolve` has one line for each event.

**Between Pinky and the outside.** Guards, `decide`, `evolve` and rules are pure: no clock, no randomness, no storage and
no calls. What the outside knows, such as the time, comes in as input.

**Between changing and reading.** A read can't emit an event. What it answers is part of the module's contract, and the
rest of the state is private.

### Guards and rules

A guard is how the code keeps a rule. The rule is what the code must keep. They are written separately so that they can
be compared: a guard that is too weak lets through a call that breaks a rule, and one that is too strict refuses a call
that would have broken nothing. A refusal is **justified** when the call would have broken a rule that names the same
code, as `:full` does above.

Two guards are not written twice, because a second copy could only catch a typing error: a limit on one input alone, and
the **status guard**, which Pinky derives from the machine. If no event the operation emits may happen in the current
status, the call is refused with the machine's code.

In a machine, an event leads from a given status to **one** status. If something could end in two places, `decide` picks
between two events, and the history says which happened. The machine alone writes the status.

A call is judged in a fixed order: its input, whether the aggregate exists, its status, then its guards as written. The
first "no" is the answer, so a call that is wrong in two ways always gets the same code. An accepted call runs `decide`
and `evolve`, every rule is checked, and only then is anything stored.

### Levels of guarantee

| Level | Meaning |
|---|---|
| **proved** | Holds for every input and every state the invariants allow. Shown for creation and for one step, so it holds in every run. |
| **searched** | Held in every run explored, within bounds that are always reported. |
| **checked at runtime** | Tested on every call that passes its guards. A failure is a violation. |

A later RFC may add a level between these. The model is shaped so that each rule can reach the level below. Nothing
checks or proves them yet: until that is built, every one is only checked at runtime.

| Guarantee | Can reach | Why |
|---|---|---|
| Invariants, machines and operations' postconditions hold | proved | One aggregate, one step |
| A flow's postcondition holds | proved | A fixed list of steps over a fixed number of aggregates |
| Every refusal by a guard is justified | searched | Only a state that can really be reached makes a guard too strict |
| Every guard can refuse, and every move of a machine can happen | searched | It takes a run to show it |
| An input has its declared type and limits | checked at runtime | It comes from outside |

All of this assumes that the code above is pure, that a call or a flow is stored whole or not at all, as if it ran alone,
and that the app wrote the rules it means. A rule nobody wrote is invisible at every level.

### Left to later RFCs

Two constraints on this model, so that nothing here has to be undone:

- **It doesn't rule out a state kept equal to a collection.** A field that Pinky maintains can be added beside the fields
  `evolve` writes, and rules can read it like any other.
- **It doesn't rule out effects that leave the system.** They start from a stored event, after the transaction, and what
  comes back is another operation.

Everything else that is specific waits, with the reason:

| Topic | Why it waits |
|---|---|
| Exact DSL syntax | The concepts have to be agreed before their spelling. It needs its own decision before the first tag. |
| Ids, stored events, adding fields over time | They depend on how events are kept. |
| Types, limits, defaults, money, dates, lists of records | They depend on what the checker and the prover can follow. |
| Rules over collections, and reads that list many aggregates | They need more than one aggregate at a time. |
| Outside systems, jobs, concurrency, time passing | Each adds a kind of step, and the first kind has to exist. |
| Who may call an operation, the web layer, MCP | They sit on top of what a module exposes. |

## Contract changes

None yet. This RFC adds vocabulary. The RFC that settles the syntax lists each keyword here.

## Rule changes

Added: the guarantees above, each checked at runtime until a later RFC builds more. None is removed or weakened.

## Migration path

None: there is no code and no app yet.

## Prior art

**The prototype** (`pinky-shop-sample` at `412fa8a`; read for reasons, no code taken).

- **Kept:**
  - `decide` and `evolve` shared by production, the search and the proof (`README.md`, "Why events instead of rows");
  - one line per event in `evolve`, and status moves in the machine (`docs/design/evolve.md`);
  - rules written twice. A loosened stock guard passed the module's 10 unit tests, and the search found the three calls
    that break the invariant (`README.md`, "Why: a rule written twice").
- **Changed:**
  - **Status guards** were written by hand: 16 of the shop's 45 guards test only the status, which the machine already
    governs. Now derived.
  - **An event could lead to several statuses.** 2 of 26 machine lines used it, and it needed a rule for who picks the
    status and a check that was skipped on replay. Now one.
  - **Emitted events** were read from an operation's compiled code (`vendor/pinky/lib/pinky/machine.rb`), because nothing
    declared them. Now named.
  - **Refusal codes** had an app-wide ranking that every module had to agree on (`domain.rb`, `refusal_order`). Now the
    written order of the guards decides.

**The decider pattern** (Jérémie Chassaing, "Functional Event Sourcing Decider", 2021): `decide`, `evolve` and an initial
state. Here the creation event takes the place of the initial state.

**A throwaway sketch** runs the full ferry example; it is in the pull request. With the guard on `Board` loosened, a small
search over one sailing finds the overload in three steps. It shows that the concepts fit together, and nothing about
proofs, storage or speed.

## Grounding

- **Evans, *Domain-Driven Design*.** Bounded context (module), aggregate, domain event and ubiquitous language are his.
  In supple design, `decide` and `evolve` are side-effect-free functions, and rules are assertions.
- **Vernon, *Implementing Domain-Driven Design*, ch. 10.** Small aggregates, references by identity, one aggregate per
  transaction. **Departure:** a flow changes several in one transaction, where he would make them eventually consistent.
  A half-finished flow ("the ride is used, nobody boarded") has no name in the domain, and each app would have to write
  its own repair. The price is that everything a flow touches must share one store.
- **Ousterhout, *A Philosophy of Software Design*.** Deep modules: a caller sees operations, and never states or events.
  **Departure:** writing a guard and its rule separately is duplication he would remove. Comparing the two is what finds
  the bug.
- **Lamport, *Specifying Systems*, ch. 2.** An initial condition and a next-state relation: creation gives the first,
  accepted operations the second, and a refusal is a stuttering step. An invariant is true at the start and kept by every
  step.

## Alternatives

1. **Do nothing, and let each layer define the words it needs.** That is how the prototype grew, and the "Changed" list
   above is the result.
2. **State as rows, with rules as validations.** More familiar. But an update carries no reason, so there is no step to
   state a rule about.
3. **Derive every guard from the rules.** No duplication. But a wrong rule would refuse wrongly with nothing to disagree
   with it.
4. **No flows, only eventual consistency between modules.** Closer to Evans and Vernon. It can be added later, for work
   that crosses stores.

## Unresolved questions

1. **One status per event and starting status:** is there a domain where splitting the event gives a name nobody would
   say? One convincing example brings several back.

## Discussion

App leads asked on issue #6, before this RFC opened, that it leave room for counts kept equal to a collection, and that a
run be a sequence of steps rather than only of calls. Both are taken. Lists of records, ids and adding fields over time
are left to later RFCs, as listed above.
