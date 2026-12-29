# Glossary

Pinky uses established names where one means the same thing. Where its own word differs, this page gives the usual term,
so that you can recognise the idea or look it up.
[Every operation is a contract](../explanation/every-operation-is-a-contract.md) shows the main ones in code, and
[The keywords of an app](keywords.md) lists every keyword.

| In Pinky | What it is | Usual term |
|---|---|---|
| **aggregate** | A thing with an identity, whose rules hold as a whole, such as a `Pass`. | Aggregate, in Domain-Driven Design (DDD). |
| **answer** | What every call gives back: a value, or a refusal. The keyword `answers` names what is in the value. | Result, as in a Result type. |
| **checked at runtime** | A rule tested on every call that passes its guards, before anything is stored. It is the level `:runtime`. | Runtime check. |
| **event stream** | All the events of one aggregate, in order. Not event *streaming*, as in Kafka. | The same, in event sourcing. |
| **exposed to flows** | An operation that only flows may use: `exposes …, to: :flows`. | Qualified export, as in Java's `exports … to …`. |
| **field limits only** | `values: field_limits` in `pinky.yml`: the search gives an integer field that has a `min:` and a `max:` those two numbers only. It can then go more steps, and can miss a bug that needs a number in between. | Close to boundary values, in testing, which usually include the numbers beside each boundary. |
| **flow** | Several operations run as one transaction. | None exact. A saga runs separate transactions, and undoes them if it stops halfway. A flow is one transaction, so there is nothing to undo. |
| **guard** | The condition, written with `requires`, under which a call may go ahead. Failing it is a normal answer. | Guard, as in Dijkstra's guarded commands. Close to a precondition in Design by Contract, where failing one is a bug in the caller. |
| **invariant** | A rule about one aggregate, which holds after every call. | Invariant, in Design by Contract. |
| **kind** | An aggregate's class, such as `Pass`, as in `per_kind:`. | Aggregate type. |
| **listing** | A read over many aggregates of one kind. | A query. A query is the family; a read and a listing are its members. |
| **machine** | A rule about an aggregate's status: which events may happen in each status, and where each one leads. | State machine. |
| **module** | The Ruby module that holds one part of your app: its events, aggregates, operations, flows and listings. | Bounded context, in DDD. Not DDD's "module", a grouping inside one. |
| **module's file** | `app/<module>.rb`, beside the module's folder. It says what the module shows to others, and holds the plain Ruby its classes share. | None: plain words. |
| **never seen** | A finding that the search never saw something happen within its bounds, such as a guard refusing a call, so a rule may check nothing. | Vacuity, in model checking: a check that passes because there was nothing to check. |
| **operation** | A class that creates, changes or reads one aggregate, with its guards and, for a change, `decide`. | Command, for one that creates or changes. But a command is usually only a name and its data. |
| **part** | One operation inside a flow. | Step, in a saga. In Pinky, a step is a move of a run. |
| **postcondition** | A rule about one operation or flow, written with `ensures`: what is true after the call, compared with before. | Postcondition, in Design by Contract. |
| **proved** | A rule that holds for every input and every state the invariants allow, at creation and after any one call, and so in every run. | Proof by induction. |
| **public API** | Everything an app may rely on, as listed in [RFC 0008](../../rfc/0008-public-surface.md). | The same, in Semantic Versioning. |
| **read** | An operation that changes nothing, declared with `reads`. | Query. |
| **refusal** | What a call gives back when it may not go ahead: a reason and a next step. | Rejection. |
| **run** | A sequence of steps, starting from an empty store. | The same; also trace. |
| **searched** | A rule that held in every run the search tried, within its bounds. It is not a proof. | Bounded model checking. |
| **searched in part** | Said of a search that left out some inputs of a call, since it had more than `inputs:` allows. | None exact. A search that tries every input is exhaustive, and this one isn't. |
| **spec** | What the app must do, written in TLA+, apart from its code. | Specification. |
| **step** | One call of an operation or a flow, in a run. | The same; also transition. |
| **steps covered** | The longest run length for which the search checked every state reachable with the inputs it tried. | Depth, in model checkers such as TLC. TLC counts states, so its number is one higher. |
| **unconfirmed case** | A state from which one step would break a rule, which the search didn't reach, so it may be impossible. | Close to a counterexample to induction (CTI), which includes the states the search did reach. |
