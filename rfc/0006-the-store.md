# RFC 0006: The store

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#9
- **History:** draft 2026-12-24 · discussion 2026-12-24 (revised after the first round of comments,
  2026-12-24) · accepted 2026-12-24 (merged as PR #9) ·
  amended 2026-12-25 by RFC 0015 (the established names)

## Summary

A **store** keeps the events of every aggregate, and nothing else is the truth: a state is always the fold of its events
through `evolve`. Every store offers the same five things: create an aggregate, append to its event stream, load that
stream, list all aggregates of a kind, and run a transaction. The first store lives in memory. This RFC also adds the
**listing**, a read over many aggregates, so that an app can answer "list my tasks". Formats, databases, migrations and
speed are left to later RFCs.

## Motivation

RFC 0004 (in discussion) defines aggregates, events, `decide` and `evolve`, but not where events go. It also requires two
things of every store: a call or a flow is kept whole or not at all, and it takes effect as if it ran alone. Verification
comes next, and its claims are only as good as those two promises. So this RFC says how a store keeps them.

Apps need two more things from the start. They must be able to list what they hold, because an app that can only show a
task whose id you already know isn't usable. And a field added next year must not require rewriting this year's events.

## Design

### Names

These add to the names in RFC 0004.

| Name | Meaning |
|---|---|
| **store** | Where an app's events are kept. The only part of Pinky that remembers anything between calls. |
| **event stream** | All the events of one aggregate, in the order they happened. The first is its creation event. "Stream" for short. |
| **kind** | An aggregate's class, such as `Pass` or `Sailing`. Also called the aggregate type. |
| **id** | What tells one aggregate of a kind from another. The store assigns it. |
| **transaction** | A group of reads and appends that is kept whole or not at all. |
| **listing** | A read that answers about every aggregate of one kind, or those that meet a condition: a query over many aggregates. |

### Events are the truth

In the ferry example of RFC 0004, a pass is sold with 10 rides and 3 are used:

```text
stream of pass 1:   PassIssued(rides: 10)   RidesUsed(rides: 3)
its state:          evolve, applied to each event in order  →  7 rides left
```

The store keeps the first line. The second is computed. Three things follow:

- **Appending events is the only way to write.** A state can't be saved, so it can't disagree with its events.
- **The store knows nothing about the domain.** It returns events, and Pinky folds them. A store never runs `evolve`.
- **A stream only grows.** An event is never changed, moved or removed.

A later store may keep computed states to save time. They are copies: deleting them all loses nothing.

### What a store does

| | Given | Result |
|---|---|---|
| **create** | a kind and its first events | a new aggregate, and its id |
| **append** | a kind, an id and new events | the events are added to the end of that stream |
| **load** | a kind and an id | the stream, or nothing if there is no such aggregate |
| **list** | a kind | the id and stream of every aggregate of that kind |
| **transaction** | some work | all of its appends are kept, or none |

The words matter here, not the method names. App code never calls the store: operations, flows and listings do.

Every store promises that:

1. **A transaction is whole.** A refusal, a violation or an error leaves the store as it was.
2. **A transaction runs as if alone.** It sees its own appends, and never those of a transaction that hasn't finished.
   The outcome is one that running the transactions one after another could give. A call or a flow that loses a conflict
   is decided again on the new state, and never refused because of the conflict (RFC 0004, "Between calls").
3. **Order is kept.** A stream is returned in the order it was appended.

Deciding again is safe because `decide` is pure. It is also bounded: a call that keeps losing ends with an error its
caller can see, never with a refusal or a silent wait.

These promises are written as one test suite that every store must pass. It includes threads racing for one aggregate.

### Identity

The store assigns an id when an aggregate is created, and never gives it to another aggregate of that kind. The id is
known at once, so a later step of the same flow can use it, like any other value an earlier step answers with (RFC 0004).
It belongs to the stream and is not a value inside an event.

An id can be stored, passed around and compared for equality. Nothing else about it is promised: not its order, not that
ids have no gaps, and not that they are hard to guess. A number that people read, such as an order number, is a value of
the domain and not an id. One step can take it from a counter and a later step record it. If the flow is refused, the
counter never moved, so no number is lost.

### One transaction, one store

Each operation runs in a transaction, and so does each read or listing. A flow is a single transaction, and its steps
join it. When `BoardWithPass` finds the ferry full, the rides it had just used were never kept.

For the app, that is one call. Pass 1 has 7 rides left, and `sailing` is full:

```ruby
answer = Crossings.board_with_pass(sailing_id: sailing, pass_id: pass, passengers: 2)
answer.ok?                                     # false
answer.refusal.code                            # :full
Passes.show_pass(pass_id: pass).value          # {rides_left: 7}, as before the call
```

The store hands out events and keeps new ones only if the whole flow is accepted. Here is what that call asks of it:

```mermaid
sequenceDiagram
  participant Caller
  participant Flow as BoardWithPass (flow)
  participant Store as The store
  Caller->>Flow: a sailing, pass 1, 2 passengers
  Flow->>Store: start a transaction
  Flow->>Store: load pass 1
  Store-->>Flow: PassIssued(rides: 10), RidesUsed(rides: 3)
  Note over Flow: evolve, event by event: 7 rides left.<br/>UseRides accepts.
  Flow->>Store: append RidesUsed(rides: 2) to pass 1
  Flow->>Store: load the sailing
  Store-->>Flow: its event stream
  Note over Flow: evolve: no place left. Board refuses.
  Flow->>Store: refused, so keep nothing
  Note over Store: Pass 1 still has its first two events.
  Flow-->>Caller: refused with :full
```

The constraint that follows is that **everything a flow touches shares one store**. Any two modules may one day meet in a
flow, so an app has exactly one store. Work across two stores can't be a flow. It would need steps that finish at
different times, and that is a later RFC.

### Listing many aggregates

A read answers about one aggregate. A **listing** answers about many aggregates of one kind. For each aggregate, it
gives the id and the fields the listing names. It may take an input and a condition on each state, which is how "my tasks"
differs from "all tasks". The answer comes from one moment. Its order isn't promised until a later RFC lets
a listing declare one.

- **It keeps RFC 0004's boundaries.** It belongs to a module, lists only that module's aggregates, and is visible outside
  only if the module exposes it. Its condition is pure, like a guard.
- **Nothing is decided from it.** It is not a step of a flow, and no guard, `decide`, `evolve` or rule can use one. So it
  adds nothing to what verification must explore.
- **Its cost grows with everything stored.** It folds every stream of the kind, even to return one line. That is
  acceptable for a first store in memory, and it isn't how a large app should list. Paging, indexes and projections
  answer that later, behind the same concept.

### Adding a field later

Suppose boarding starts to record bikes. Events stored before that don't mention them, and they must keep folding without
being rewritten. The principle has two parts:

- **An event is read with today's definition.** A field it lacks takes a value the app declares for that purpose, such as
  0, or "none" for a task's due date. The value is a constant, so the fold gives the same state every time.
- **A new event field without such a value is a breaking change,** because older events could no longer be read.

A new field on a state needs nothing from the store, since states aren't kept.

**A gap to name:** old events were accepted under old rules. If a rule or `evolve` changes, folding an old stream may
give a different state than it did then, or one that breaks today's rules. No proof about today's code excludes it. In
memory, no stream outlives the code that wrote it, so the gap can't open yet. RFC 0001 requires an answer before a format
is stored, so the first RFC for a store on disk has to give one.

### The in-memory store comes first

It is part of the core and needs nothing installed. It is the reference: where another store keeps a promise differently,
that store is wrong.

**It runs transactions one at a time,** also when several threads call it. A transaction waits for the one before it to
finish, then reads, decides and appends. What it read can't change before its events are kept, so no call ever loses a
conflict or has to be decided again.

**It forgets everything when the process ends.** v0.1.0 ships this store only, so no app should keep data in it that it
can't lose. A store on disk is the first RFC after that tag, together with money.

### Left to later RFCs

Constraints on this design, so that nothing here has to be undone:

- **It leaves room for a value kept equal to a collection.** Such a value is a copy, like any other state: it can always
  be computed again from the streams of the collection's members.
- **It leaves room for effects that leave the system.** The end of a transaction is a definite moment, and what happens
  after it can start from the events just kept.
- **It leaves room for recognising a repeated call.** A call's identity can be kept in the same transaction as its events,
  so that a retry gets the first answer.
- **It leaves room for an id that comes from the input,** such as a pair of other ids. **Create** would be given the id
  instead of assigning it.

| Topic | Why it waits |
|---|---|
| The on-disk format | It is the hardest thing to change, and nothing needs it until data must outlive a process. |
| SQLite and SQL stores | They need that format. |
| Migrations: renaming, removing or splitting what is stored | There is nothing stored to migrate. |
| Projections, indexes, paging | They make listings fast, and we need real apps to see which ones are slow. |
| Values that must be unique or in sequence across the aggregates of a kind, and how a create or a flow relies on them | RFC 0004 can't state such a rule yet, because it spans many aggregates. |
| A create that is safe to retry, keyed by a value the caller chooses | It needs a call's identity, or an id from the input. Until then, a retry creates a second aggregate. The first store that processes share needs it. |
| The order of a listing | It belongs to each listing, and is declared with its syntax. |
| Concurrency between processes: the limit on deciding a call again, and counting conflicts so that they are visible | Only a store that processes share has conflicts. |
| Snapshots | They save time on long streams, and none exists yet. |
| Money | It is a type, and its stored form is decided with it, beside the on-disk format. |
| Which call made an event, and when | No stream outlives the process yet, so nothing is lost. It must be settled with the on-disk format, since it can't be added to old events. |
| Erasing personal data | It conflicts with a stream that only grows. It must be settled with the on-disk format, before any person's data is kept. |

## Contract changes

None yet. **Listing** is new vocabulary, and the RFC that settles the syntax gives it a keyword. The store's interface is
internal to Pinky until a second store exists to judge it by.

## Rule changes

Added: the three promises above. RFC 0004 requires the first two of every store, and this RFC says what they ask. They are
**tested**, by the suite every store must pass, and not proved. Any proof about an operation or a flow relies on them.

## Migration path

None: there is no code and no app yet.

## Prior art

**The prototype** (`pinky-shop-sample` at `412fa8a`; read for reasons, no code taken).

- **Kept:**
  - events as the source of truth (`README.md`, "Why events instead of rows");
  - one transaction for a whole flow, across modules (`docs/design/data.md`, §1, finding 2);
  - an in-memory store as the reference, and one test suite for every store
    (`vendor/pinky/test/support/store_kit/contract.rb`).
- **Changed:**
  - **Every change was written twice.** An operation saved the new state, then appended its events
    (`vendor/pinky/lib/pinky/operation.rb`, lines 505–506). The two could disagree, so the SQL store has a `drift` check
    to find where they do. Now only events are written.
  - **A state could be planted.** The stores had a `force` method that skipped every check, and the tools came to use it.
    Now a test reaches a state the way an app does, through events.
  - **Adding a field broke old data by default.** Reading an event without the new field raised an error (`data.md`, §1,
    finding 3). Defaults were added later. Now it is a principle from the start.

**A throwaway sketch** of these five actions, in 16 lines of Ruby, is in the pull request. A flow refused at its
second step leaves both streams unchanged. Four threads making 160 attempts to use 100 rides end with 0 rides left and
100 passengers aboard. Listing 10,000 aggregates of 10 events took 32 to 37 ms, and of 100 events 338 to 577 ms (three runs,
Ruby 3.4.4 on one busy Mac). The fold was written by hand, so expect Pinky's own to be slower.

## Grounding

- **Kleppmann, *Designing Data-Intensive Applications*.** Ch. 11: the log of events is the record, and state is derived
  from it. It also names the cost taken on here, that erasing is hard. Ch. 4: new code must be able to read old data,
  which is the principle for added fields. Ch. 3: an append-only log is simple to write and slow to search, hence the
  indexes that come later. Ch. 7: "as if alone" is serializability, the strongest isolation. We start there because a
  weaker promise would undercut the proofs.
- **Fowler, *Patterns of Enterprise Application Architecture*, and Evans, *Domain-Driven Design*.** The transaction is
  Fowler's unit of work, without the tracking of changed objects, because `decide` already returns the changes. The store
  with the fold is a repository. **Departure:** the store alone returns events, not aggregates, so that it never depends on
  the domain.
- **Vernon, *Implementing Domain-Driven Design*, ch. 10 and appendix A.** One stream of events per aggregate.
  **Departure:** he changes one aggregate per transaction. RFC 0004 gives the reason a flow changes several, and the
  single store is its price.
- **Nygard, *Release It!*, unbounded result sets.** A listing without a limit is his antipattern. We accept it for the
  in-memory store only, and name it here so that a store on disk doesn't inherit it unnoticed.

## Alternatives

1. **Do nothing, and let verification use whatever store it needs.** The checker would then define what a transaction
   means, and production would have to match it afterwards.
2. **Keep states, with events as an audit trail.** Loading and listing are faster. But then there are two records of the
   truth, and one day they disagree.
3. **Let the app choose ids.** Not now. It would make a retried create safe, and "at most once per pair" a matter of
   identity. But the store would then have to say what creating an id that already exists means, and that belongs with
   uniqueness and repeated calls. Until then the store assigns every id, and the Design keeps the room.
4. **Leave listing to projections.** That is the usual answer with event sourcing, and the right one at scale. But
   v0.1.0 would have no lists until projections were designed.

## Unresolved questions

None that block acceptance. What is left out is listed under "Left to later RFCs".

## Discussion

### Before this RFC opened

App leads asked on issue #6, before this RFC opened, for three things. That the store assign ids is taken. So is that a
field older events lack can be added without a rewrite. That an event record which call produced it is left to the RFC on
the on-disk format, with the reason in the table above.

### First round

All four leads approve, at `e20547d`. storefront first marked one change as a blocker, then made it a wish.

**Decided: one kind per listing.** The draft asked for a screen that one listing can't answer. All four leads can build
their first screens with one kind and a condition. chirp's timeline takes two listings, the second given the answer of the
first as input, and that is acceptable in memory. All four also confirm that one store per app is enough.

**storefront (lead):**
- **First a blocker:** a later step of a flow may use any value an earlier step decided, not only the id, so that order
  numbers have no gaps. Taken. RFC 0004 now decides it: a step answers with the values it names. This RFC follows it
  ("Identity").
- One line for everything unique or in sequence across aggregates, with Alternative 3 as "not now". Taken. A repeated call
  and an id from the input keep their own lines, as in RFC 0004, because each is a promise about this design.
- An old order must not get a different total under this year's rules. Taken: the named gap now covers a changed state, and
  not only a broken rule. The RFC for a store on disk has to answer it.

**chirp (lead):**
- An id may come from the input, so that a follow happens at most once. Taken as room, and Alternative 3 now reads "not
  now". Until then, that rule can't be stated.
- Don't promise the order of a listing. Taken. The other leads can start with oldest first, but none needs it promised,
  and a promise would be hard to take back.
- Erasing has to be settled before anything goes on disk. Taken in the table. tickoff asked for the same.
- On RFC 0004's pull request (#7): limit how often a call is decided again, and count the conflicts. The limit is
  answered under printfarm. Counting is left to the RFC on concurrency between processes, because the in-memory store has
  no conflicts to count.

**tickoff (lead):**
- Does v0.1.0 keep data? No, and the RFC now says so. The first stored format is the one every later version must read, so
  it gets an RFC of its own, right after the tag.
- The same "add task" sent twice makes two tasks. Named as a gap in the table, with printfarm's request.

**printfarm (lead):**
- Name the retried create as a gap, instead of dismissing it in Alternative 3. Taken, as a row of its own.
- The shared test suite should race threads. Taken.
- On #7: a call that keeps losing must end with an error the caller sees, after a limited number of attempts, and never
  with a refusal or a silent wait. Taken as a principle for every store. The limit itself waits for the first store that
  can have a conflict.
