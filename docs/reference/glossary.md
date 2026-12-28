# Glossary

Pinky uses established names where one means the same thing. Where its own word differs, this page gives the usual term,
so that you can recognise the idea or look it up.

| In Pinky | What it is | Usual term |
|---|---|---|
| **answer** | What a call gives back when it is accepted, named with `answers`. | Result, as in a Result type. |
| **event stream** | All the events of one aggregate, in order. Not event *streaming*, as in Kafka. | The same, in event sourcing. |
| **exposed to flows** | An operation that only flows may use: `exposes …, to: :flows`. | Qualified export, as in Java's `exports … to …`. |
| **flow** | Several operations run as one transaction. | None exact. A saga runs separate transactions, and undoes them if it stops halfway. A flow is one transaction, so there is nothing to undo. |
| **guard** | The condition, written with `requires`, under which a call may go ahead. Failing it is a normal answer. | Guard, as in Dijkstra's guarded commands. Close to a precondition in Design by Contract, where failing one is a bug in the caller. |
| **kind** | An aggregate's class, such as `Pass`, as in `per_kind:`. | Aggregate type. |
| **listing** | A read over many aggregates of one kind. | A query. A query is the family; a read and a listing are its members. |
| **module** | The Ruby module that holds one part of your app: its events, aggregates, operations, flows and listings. | Bounded context, in Domain-Driven Design (DDD). Not DDD's "module", a grouping inside one. |
| **operation** | A class that creates, changes or reads one aggregate, with its guards and, for a change, `decide`. | Command, for one that creates or changes. But a command is usually only a name and its data. |
| **part** | One operation inside a flow. | Step, in a saga. In Pinky, a step is a move of a run. |
| **public API** | Everything an app may rely on, as listed in [RFC 0008](../../rfc/0008-public-surface.md). | The same, in Semantic Versioning. |
| **read** | An operation that changes nothing, declared with `reads`. | Query. |
| **refusal** | What a call gives back when it may not go ahead: a reason and a next step. | Rejection. |
| **run** | A sequence of steps, starting from an empty system. | The same; also trace. |
| **searched** | A rule that held in every run the search tried, within its bounds. It is not a proof. | Bounded model checking. |
| **step** | One call of an operation or a flow, in a run. | The same; also transition. |
| **steps covered** | The longest run length for which the search checked every reachable state. | Depth, in model checkers such as TLC. TLC counts states, so its number is one higher. |
| **unconfirmed case** | A state from which one step would break a rule, which the search didn't reach. | Close to a counterexample to induction (CTI), which includes the states the search did reach. |
