---
name: engineering-canon
description: The software engineering books the Pinky maintainer works from, with each one's core ideas in our own words and when to reach for it. Use when writing or reviewing an RFC, designing a public API, DSL keyword or stored format, naming a concept, or deciding whether a change is breaking.
---

# The engineering canon

Pinky is judged against the best of the craft, not against the prototype. Before you design, read the entries
below that apply. In every RFC, add a **Grounding** section: the books it draws on (author, chapter or pattern)
and, more important, where it departs from them and why. A departure is fine; an unexamined one is not.

The ideas here are summaries in our own words. Full texts we may keep are in `books/` (see its README). Never
paste long passages from a copyrighted book: cite it, and quote a sentence at most.

## Domain modelling

**Eric Evans, *Domain-Driven Design* (2003); the free *DDD Reference* is in `books/`.**
- **Ubiquitous language:** the code, the docs, the DSL and the error messages all use the words the domain
  experts use. A new name in Pinky is a domain decision, so it goes in the RFC.
- **Bounded contexts:** a model is only consistent inside its boundary. In Pinky a module is a bounded context:
  its states, operations and rules don't leak, and anything crossing a boundary is an explicit contract (a
  facade, an event, a flow).
- **Aggregates:** a consistency boundary with one root; invariants hold within one aggregate per transaction, and
  aggregates refer to each other by id. A Pinky state class is an aggregate, so a rule spanning two of them is a
  flow or eventual consistency, never a hidden join.
- **Domain events:** something that happened, named in the past tense and kept unchanged forever. The stored
  event format is Pinky's most expensive surface to change.
- **Context map, anticorruption layer, published language:** how contexts integrate. Use them when deciding how
  apps or extensions talk to the core.
- **Supple design:** intention-revealing interfaces, side-effect-free functions, assertions, conceptual
  contours. Pinky's contracts are Evans's assertions, made checkable.

**Vaughn Vernon, *Implementing Domain-Driven Design* (2013).** The practical side: small aggregates, reference by
identity, eventual consistency between aggregates, event sourcing, and modelling in practice. Read it before
changing how state classes relate.

## Architecture and API design

**John Ousterhout, *A Philosophy of Software Design* (2018).**
- **Deep modules:** a simple interface hiding a lot of complexity. A DSL keyword should be deep.
- **Information hiding,** and its opposite, information leakage across modules.
- **Define errors out of existence** where you can, so callers need fewer special cases.
- **Strategic over tactical programming:** spend effort now on design, because complexity compounds.

This is the main test for any new public surface.

**Martin Fowler, *Patterns of Enterprise Application Architecture* (2002).** The vocabulary of the layers Pinky
replaces or wraps: domain model against transaction script, unit of work, identity map, repository, data mapper,
optimistic and pessimistic offline lock. Name the pattern when an RFC reinvents one.

**Robert C. Martin, *Clean Architecture* (2017).** The dependency rule: source dependencies point inward, toward
the domain. The core knows nothing of Rack, SQL or MCP; those are adapters. Plus the component principles: stable
dependencies, stable abstractions, acyclic dependencies between libraries.

**Sandi Metz, *Practical Object-Oriented Design in Ruby* (2nd ed., 2018).** Ruby-specific design: single
responsibility, managing dependencies, duck typing, cost-effective tests. Read it before writing Ruby APIs that
apps will extend.

## Data and distribution

**Martin Kleppmann, *Designing Data-Intensive Applications* (2017).**
- Reliability, scalability and maintainability as explicit goals.
- Storage and encoding, and schema evolution: forward and backward compatibility of stored data.
- Replication, partitioning, transactions and isolation levels, and the trouble with distributed systems (clocks,
  partial failure).
- Stream processing and derived data: a ledger as the source of truth, projections derived from it.

Read it before any persistence, migration, concurrency or multi-machine RFC.

**Michael Nygard, *Release It!* (2nd ed., 2018).** Production-readiness: stability patterns (timeouts, circuit
breakers, bulkheads, steady state, fail fast) and antipatterns (integration points, cascading failures, unbounded
result sets). Read it for jobs, outside systems and anything an app runs in production.

## Correctness

**Leslie Lamport, *Specifying Systems* (2002), linked in `books/README.md`.** Systems as state machines: a
specification is an initial condition plus a next-state relation; safety ("nothing bad happens") against liveness
("something good eventually happens"); invariants; refinement. Pinky's checker and prover live here: keep its
vocabulary exact.

**Steve Freeman and Nat Pryce, *Growing Object-Oriented Software, Guided by Tests* (2009).** Walking skeleton,
outside-in, end-to-end tests first, listen to the tests (pain in a test is a design signal), and mock roles, not
objects. Read it before deciding how apps test against Pinky.

## Change and evolution

**Martin Fowler, *Refactoring* (2nd ed., 2018).** Behaviour-preserving steps, small and safe, each one tested. A
framework change that apps must follow should come as a series of refactorings, with a codemod where possible.

**Titus Winters, Tom Manshreck and Hyrum Wright, *Software Engineering at Google* (2020); free online, linked in
`books/README.md`.**
- **Software engineering is programming integrated over time:** design for the lifespan of the code.
- **Hyrum's Law:** with enough users, every observable behaviour of an API will be depended on by somebody. A
  "non-breaking" change to behaviour is still breaking for someone, so the contract surface must be explicit and
  small.
- **Deprecation as a process,** large-scale changes, and the cost of version skew between dependants.

Read it before deciding how breaking changes, releases and deprecations work.

## How to use this list

1. **Design an RFC:** read the sections above that apply and fill the RFC's **Grounding** section.
2. **Review an app's request:** ask which principle it serves or strains. Ousterhout and Evans are usually the
   deciding ones.
3. **Decide "breaking or not":** use Hyrum's Law. Anything observable counts unless the contract says otherwise.
4. **Name a concept:** follow the ubiquitous language. Name it the domain's way, never the implementation's way.
