---
name: engineering-canon
description: The software engineering books and papers the Pinky maintainer works from, with each one's core ideas in our own words and when to reach for it. Use when writing or reviewing an RFC, designing a public API, DSL keyword or stored format, naming a concept, deciding whether a change is breaking, or changing the checker or the prover.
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

**Scott Wlaschin, *Domain Modeling Made Functional* (2018).** DDD with pure functions and types: workflows as
pipelines, and illegal states made unrepresentable. It is the closest book to `decide`/`evolve`. Read it with the
Types RFC, and before any change to how a state or an input is shaped.

**David L. Parnas, "On the Criteria To Be Used in Decomposing Systems into Modules" (CACM, 1972).** Split a
system along the decisions likely to change, and hide each one in a module. This is the reason for module boundaries,
`offers` against `exposes`, and `Pinky::Internal`.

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

**Martin Fowler, *Domain-Specific Languages* (2010).** An internal DSL is a thin layer that builds a **semantic
model**: plain data the rest of the system reads. Pinky's declarations are exactly that. The checker, the prover, the
contract file and generated signatures all read the model, never the Ruby. Read it before adding a keyword.

**Paolo Perrotta, *Metaprogramming Ruby 2* (2014).** The object model, `class << self`, `define_method`,
`instance_exec`, hooks. The core's DSL is built from these. Read it before writing one, and prefer the plainest tool
that works.

## Data and distribution

**Martin Kleppmann, *Designing Data-Intensive Applications* (2017).**
- Reliability, scalability and maintainability as explicit goals.
- Storage and encoding, and schema evolution: forward and backward compatibility of stored data.
- Replication, partitioning, transactions and isolation levels, and the trouble with distributed systems (clocks,
  partial failure).
- Stream processing and derived data: a ledger as the source of truth, projections derived from it.

Read it before any persistence, migration, concurrency or multi-machine RFC.

**Greg Young, *Versioning in an Event Sourced System* (2017).** How stored events change shape over the years: weak
schemas, upcasting (old records read in the new shape), copy-and-replace. Read it before the on-disk event format and
every migration RFC.

**Hal Berenson et al., "A Critique of ANSI SQL Isolation Levels" (SIGMOD, 1995).** The anomalies that each
isolation level allows: lost updates, write skew, phantoms. It is the precise meaning of "as if it ran alone"
(RFC 0004). Read it before any store that more than one process shares.

**Jérémie Chassaing, "Functional Event Sourcing Decider" (blog post, 2021).** Names the `decide`/`evolve` pattern:
initial state, decide, evolve, with nothing else. Cite it where Pinky's operations follow it.

**Michael Nygard, *Release It!* (2nd ed., 2018).** Production-readiness: stability patterns (timeouts, circuit
breakers, bulkheads, steady state, fail fast) and antipatterns (integration points, cascading failures, unbounded
result sets). Read it for jobs, outside systems and anything an app runs in production.

## Correctness

**Leslie Lamport, *Specifying Systems* (2002), linked in `books/README.md`.** Systems as state machines: a
specification is an initial condition plus a next-state relation; safety ("nothing bad happens") against liveness
("something good eventually happens"); invariants; refinement. Pinky's checker and prover live here: keep its
vocabulary exact. The reference for RFC 0016's TLA+ and TLC work (temporal properties, fairness, refinement). On
Sophie's machine, a local copy that is never committed is at
`/Users/sophiedeziel/dev/pinky/books/local/specifying-systems.pdf`, with a searchable text copy beside it
(`specifying-systems.txt`, marked `=== page N ===`; open the PDF for formulas). Cite chapter and page, and quote at
most a short passage.

**Bertrand Meyer, *Object-Oriented Software Construction* (2nd ed., 1997).** Design by Contract: preconditions,
postconditions and class invariants as part of the interface, and who is to blame when one breaks. `requires`,
`ensures` and `invariant` are Meyer's, made checkable. Also see his short article, "Applying 'Design by Contract'"
(IEEE Computer, 1992), the one to hand a lead who asks why rules are written twice. Read it before changing what a
rule or a guard means.

**C. A. R. Hoare, "An Axiomatic Basis for Computer Programming" (CACM, 1969).** Preconditions, postconditions
and proof rules for programs: the root of every contract Pinky checks.

**Daniel Jackson, *Software Abstractions* (2nd ed., 2012),** and his paper "Alloy: A Lightweight Object Modelling
Notation" (2002). The **small scope hypothesis**: most bugs show up in small instances, so an exhaustive search
within small bounds finds them. This is why Pinky's search is bounded and still worth running. Read it before setting
or changing the search's bounds.

**Aaron Bradley and Zohar Manna, *The Calculus of Computation* (2007).** First-order theories, decision
procedures, SMT, and proving invariants by induction. It is the prover's ground. Read it before the prover's
translation or the meaning of "proved" changes.

**James C. King, "Symbolic Execution and Program Testing" (CACM, 1976),** and **Cristian Cadar and Koushik Sen,
"Symbolic Execution for Software Testing: Three Decades Later" (CACM, 2013).** The technique the prover runs on,
and where it stands today: path explosion, solver limits, what can't be followed. Read them with the prover.

**Leonardo de Moura and Nikolaj Bjørner, "Z3: An Efficient SMT Solver" (TACAS, 2008).** The solver Pinky
depends on: what it decides, and when it answers "unknown".

**Koen Claessen and John Hughes, "QuickCheck" (ICFP, 2000),** **John Hughes, "Experiences with QuickCheck:
Testing the Hard Stuff and Staying Sane" (2016),** and **Fred Hebert, *Property-Based Testing with PropEr, Erlang,
and Elixir* (2019).** Generated tests, stateful models, and shrinking to the smallest failure. They are the nearest
relative of Pinky's search and its shortest counterexample. Read them before changing how runs are explored or reported.

**Armin Biere, Alessandro Cimatti, Edmund Clarke and Yunshan Zhu, "Symbolic Model Checking without BDDs"
(TACAS, 1999).** Bounded model checking: the vocabulary behind "searched within bounds".

**Orna Kupferman and Moshe Vardi, "Vacuity Detection in Temporal Model Checking" (2003).** A check that passes
because it checks nothing. This is the formal ground for Pinky's vacuity findings (RFC 0007).

**Richard DeMillo, Richard Lipton and Frederick Sayward, "Hints on Test Data Selection" (IEEE Computer, 1978).**
The start of mutation testing: break the code on purpose, and see whether a rule notices. Read it when an RFC brings
mutation back.

**Bowen Alpern and Fred Schneider, "Defining Liveness" (1985).** Every property is a safety part and a liveness
part. Read it before Pinky checks that something good eventually happens.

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

**Danilo Sato, "Parallel Change" (martinfowler.com, 2014),** and the **Semantic Versioning 2.0.0** specification
(semver.org). Expand, migrate, contract, which is the shape of RFC 0001's announce, deprecate, remove. And the
version-number rules RFC 0001 and 0005 rely on.

## Running the project

**Karl Fogel, *Producing Open Source Software* (2nd ed., version 2.3300, February 2023); the full text is in `books/`.**
Maintainership in practice: governance, how decisions are made in public, handling contributors and their patches,
saying no, releases and communication. Read it when a process question comes up: a lead's contribution, a
disagreement, a release.

**Jared Bhatti, Zachary Sarah Corleissen, Jen Lambourne, David Nunez and Heidi Waterhouse, *Docs for Developers*
(2021).** Understanding the reader, drafting and testing docs, measuring them, and keeping them current. Read it
before writing a guide. tickoff learns Pinky from the docs alone, so it is the test.

**Daniele Procida, *Diátaxis* (diataxis.fr, free online).** Documentation serves four different needs, and a page that
mixes them serves none well: **tutorials** (learning by doing, the teacher in charge), **how-to guides** (a task the
reader already has), **reference** (facts to look up, shaped like the code) and **explanation** (understanding why). Read
it before planning any doc page: decide which of the four it is first. *Docs for Developers* is how to work on docs;
Diátaxis is what shape each page takes. The `writing-docs` skill applies both to Pinky.

**ISO 24495-1:2023, *Plain language, Part 1: Governing principles and guidelines*.** The international
standard for plain language. A text passes when its readers get what they need (**relevant**), find it quickly
(**findable**), understand it on the first read (**understandable**) and can act on it (**usable**). It asks you to
name the readers and their purpose before writing, and to test the text with them after. Sophie made it the rule for
every agent (`~/.ultimate/AGENTS.md`). For Pinky it is the test of each doc page and each message `pnk` prints. The
standard's text is paid for: summarise it, never quote it.

## How to use this list

1. **Design an RFC:** read the sections above that apply and fill the RFC's **Grounding** section.
2. **Review an app's request:** ask which principle it serves or strains. Ousterhout and Evans are usually the
   deciding ones.
3. **Change the checker or the prover:** read the Correctness section. The papers there are the exact vocabulary,
   so cite them instead of inventing a word.
4. **Decide "breaking or not":** use Hyrum's Law. Anything observable counts unless the contract says otherwise.
5. **Name a concept:** follow the ubiquitous language. Name it the domain's way, never the implementation's way.
