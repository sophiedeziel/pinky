# RFC 0003: Rules over unbounded collections

- **Status:** discussion
- **Author:** chirp (lead)
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#5
- **History:** draft 2026-12-24 · discussion 2026-12-24

## Summary

Some collections have no size limit: an account's followers, a post's likes, a home timeline. This RFC lets an app
declare rules over them that hold **at every size**, so they never need a `max:`. Only three shapes of rule are
allowed, because each can be proved by induction on one step and enforced at runtime at a cost that depends on the
change, not on the collection's size:

- **pair rules** over two members that share a key (k-local with k = 2);
- **aggregates** that Pinky keeps equal to the collection (a count, or a sum of an integer field);
- **selections**, ordered and paged reads whose rules hold by how they are built.

The checker searches small instances of each collection with every rule recomputed in full. An `audit` command
recomputes everything offline, outside the write path. Delivering a notification to every follower exactly once is
split in two: "at most once" is a pair rule in this RFC, and "at least once" belongs to background jobs, outside it.

## Motivation

chirp is a Twitter clone: accounts, posts, follows, a home timeline, likes, replies and notifications. Its lists
grow without limit. Its roadmap (`chirp/docs/roadmap.md`, adopted 2026-12-24) names the rules it needs proved:

- An account's follower count equals the number of its followers, for any number of followers.
- A timeline holds only posts by people the owner follows, newest first, with no duplicates, at any length.
- A post's like count equals its likes, and each account likes a post at most once.
- Every follower gets each notification exactly once, even when a job retries.

Pinky's prototype proved rules over lists only up to a bound: a list field declared with `max:` was tried at every
length from 1 to `max:`, and a rule across entities was proved for k entities and labelled "for any 2 …", whether or
not it really was k-local. A follower list can't have a `max:`. A cap of 10,000 followers is a product limit that
exists only to make the proof easy, and a cap at 1M makes the prover's work grow with the cap.

Runtime has the same problem. A rule checked by rereading the collection costs O(n) per write. At 1M followers, one
follow would scan 1M rows.

chirp has **no extension and no production numbers**: Pinky has no code and no release, and chirp builds nothing
before one. The scale this RFC has to meet is chirp's roadmap targets. They are targets, not measurements:

| Operation | Target |
|---|---|
| Home timeline, first page of 50 | p99 < 50 ms with 1,000 followees and 10M posts |
| Follow / unfollow | p99 < 20 ms at 1M followers |
| Fan-out of one post to 1M followers | every follower notified within 60 s |
| `check` on the whole app | under 60 s |

Any app with a list that grows with its users hits the same wall.

## Design

### An example

A ferry company publishes timetables, and passengers subscribe to one with their pass. A timetable can have any number
of subscriptions. The company wants to show how many there are, and to count no pass twice.

This part is ordinary Pinky, and runs today. Each subscription is an aggregate of its own. `Passes` is the module that
`pnk new` creates. The operation `Publish` and the event `TimetablePublished` are left out:

```ruby
module Timetables
  extend Pinky::Module
  exposes :publish, :subscribe, :show_timetable

  class Subscribed < Pinky::Event
    field :timetable_id, Pinky::Id
    field :pass_id, Pinky::Id
  end

  class Subscription < Pinky::Aggregate
    field :timetable_id, Pinky::Id
    field :pass_id, Pinky::Id

    evolve do
      creates(Subscribed) { |event| new(timetable_id: event.timetable_id, pass_id: event.pass_id) }
    end
  end

  class Subscribe < Pinky::Operation
    creates Subscription
    emits Subscribed
    input do
      field :timetable_id, Pinky::Id
      field :pass_id, Pinky::Id
    end

    def decide(input) = [Subscribed.new(timetable_id: input.timetable_id, pass_id: input.pass_id)]
  end
end
```

The timetable then declares its subscriptions, their count and the rule. `collection`, `count` and `rule` with
`pairs:` are what this RFC adds, and aren't built yet:

```ruby
module Timetables
  class Timetable < Pinky::Aggregate
    field :crossings_a_day, Integer, min: 1

    collection :subscriptions, of: Subscription, by: :timetable_id
    count :subscription_count, of: :subscriptions

    rule "a pass subscribes to a timetable at most once", pairs: :subscriptions, key: :pass_id do |a, b|
      a.id == b.id
    end

    evolve do
      creates(TimetablePublished) { |event| new(crossings_a_day: event.crossings_a_day) }
    end
  end

  class ShowTimetable < Pinky::Operation
    reads Timetable
    answers :crossings_a_day, :subscription_count
  end
end
```

The rule reads: two subscriptions to the same timetable, with the same pass, are one and the same. No code adds to
`subscription_count`, because Pinky does. This is what the calls will answer:

```ruby
timetable = Timetables.publish(crossings_a_day: 6).value[:timetable_id]
pass = Passes.issue(rides: 10).value[:pass_id]

Timetables.subscribe(timetable_id: timetable, pass_id: pass).ok?  # true
Timetables.show_timetable(timetable_id: timetable).value          # {crossings_a_day: 6, subscription_count: 1}
```

A second subscription with the same pass won't be stored, and the count will stay at 1. Without the rule, as today, both
are stored.

This is what `pnk check` will say of the two rules, the one written above and the one that `count` declares. The
wording may change:

```text
Timetables: 2 rules, 2 proved for any size
  a pass subscribes to a timetable at most once: compares subscriptions with the same pass_id
  subscription_count equals the number of subscriptions
```

However many subscriptions a timetable has, a new one makes Pinky read only those with the same pass, and add 1 to the
count:

```mermaid
sequenceDiagram
  participant Caller
  participant Module as Timetables
  participant Store as The store
  Caller->>Module: subscribe(timetable_id: t, pass_id: p)
  Module->>Store: start a transaction
  Module->>Store: append Subscribed(timetable_id: t, pass_id: p)
  Module->>Store: which other subscriptions to t have pass p?
  Store-->>Module: none, found through an index
  Note over Module: The rule holds.<br/>No other subscription is read.
  Module->>Store: add 1 to the subscription_count of t
  Module->>Store: commit
  Module-->>Caller: accepted, with the subscription's id
  Caller->>Module: show_timetable(timetable_id: t)
  Module-->>Caller: crossings_a_day: 6, subscription_count: 1
```

**The likely mistake** is to write the rule as Ruby would say it of a list:

```ruby
invariant("a pass subscribes to a timetable at most once") do |timetable|
  timetable.subscriptions.map(&:pass_id).uniq.size == timetable.subscriptions.size
end
```

It would read every subscription on each write. Pinky will refuse it when the app loads. This is what it will say, and
the wording may change:

```text
The rule "a pass subscribes to a timetable at most once" reads the whole collection subscriptions, which has no limit.
A rule over it has one of three shapes: a pair rule (rule with pairs:), a count or a sum, or a selection.
Next: bound the collection with max: instead.
```

Here no bound is needed: the first shape says the same thing, as in the timetable above.

### Names

| Name | Meaning |
|---|---|
| **collection** | The members of one state class that share an owner key, such as every `Follow` whose `followee_id` is an account's id. A collection is declared on its owner. It has no `max:`, so its size is unbounded. |
| **owner** | The state the collection belongs to (the account, for `followers`). |
| **member** | One state in the collection. Each member is its own aggregate, in Evans's sense: it is written in its own transaction and refers to its owner by id. |
| **owner key** | The member field that names the owner (`followee_id`). |
| **pair rule** | A rule about any two members of one collection that share a **match key**: `rule "…", pairs: :collection, key: …`. Its body sees exactly two members and nothing else. |
| **match key** | The fields that two members must share for a pair rule to apply to them. Pinky keeps an index on them. |
| **k-local** | A rule that is a conjunction over every k-tuple of members, with k fixed. Pair rules are k-local with k = 2. A single member's own invariant is k = 1 and needs nothing new. |
| **aggregate** | An integer field on the owner that Pinky keeps equal to a fold over the collection: `count :name, of: :collection`, or `sum :name, of: :collection, field: :f`. The app never writes it. |
| **delta** | How much one member change moves an aggregate: +1 or −1 for a count; the new value minus the old one for a sum. |
| **aggregate rule** | The statement an aggregate declares: `name == fold(collection)`. Pinky generates it. |
| **selection** | A read of an owner's view of another class, defined by a **where** (a membership test through one of the owner's collections), an **order key** and a **page** size. |
| **order key** | The fields a selection sorts by. It must end in a unique field, so no two items tie. |
| **cursor** | The order key of the last item on a page. The next page holds the items strictly after it (keyset paging). |
| **search size** | The largest collection the checker builds, 3 members by default, set per collection with `search:`. |
| **audit** | `pinky audit`: recomputes every aggregate and every pair rule from the stored members, offline, and reports any difference as drift. |
| **pending** | The state of a rule or aggregate added over members already stored, from when it is declared until the audit has shown that it holds on them. |
| **for any size** | The label `check` gives a rule that is proved for collections of every size. A rule proved only up to a bound says "for sizes 1 to N". |

### Declaring a collection

The state-class and operation syntax shown here follows the prototype's model. This RFC decides the keywords below
and what they guarantee. The surrounding DSL belongs to the RFC that defines state classes.

```ruby
class Follow < Pinky::State          # one member: its own aggregate
  field :follower_id, :account_id
  field :followee_id, :account_id
  invariant("you never follow yourself") { follower_id != followee_id }   # k = 1, nothing new
end

class Like < Pinky::State
  field :post_id, :post_id
  field :account_id, :account_id
end

class Account < Pinky::State
  collection :followers, of: Follow, by: :followee_id
  collection :following, of: Follow, by: :follower_id
  count :follower_count, of: :followers
  count :following_count, of: :following

  rule "you follow someone at most once", pairs: :following, key: :followee_id do |a, b|
    a.id == b.id
  end

  selection :home, of: Post,
    where: { author_id: through(:following, :followee_id) },
    order: [[:created_at, :desc], [:id, :desc]],
    page: 50
end

class Post < Pinky::State
  collection :likes, of: Like, by: :post_id
  count :like_count, of: :likes
  rule "an account likes a post at most once", pairs: :likes, key: :account_id do |a, b|
    a.id == b.id
  end
end
```

Members are created, changed and deleted only through operations on the member class. Pinky owns the tables. The
store refuses writes to members and aggregates that don't come through an operation, and nothing in the DSL or the
store's API lets an app set an aggregate.

A rule over an unbounded collection that is not one of the three shapes (a minimum, a maximum, "at most 5 members
created today", any rule that reads the whole collection) is refused when it is declared. The error names the three
shapes, and its `Next:` line says to bound the collection with `max:` instead. Nothing is left unproved without a
label, because such a rule can't be declared at all.

### Pair rules

**Shape.** `rule "…", pairs: :c, key: [fields] do |a, b| … end` states: for every two members `a`, `b` of `c`
(including `a` = `b`) with equal match keys, the body is true. The body is a pure function of two member values. It
receives no owner, no collection and no store handle, and the purity lint applies to it.

**Proof, for any size.** One step changes at most one member `m` of a collection, by creating, changing or deleting
it. A conjunction over pairs stays true after a step as soon as every pair that contains `m` is true: the other pairs
didn't change. So the prover:

1. assumes the rule for two symbolic members `x`, `y` and the step's member before it changed, `m₀`;
2. runs the step, which gives `m₁`;
3. proves the body for (`m₁`, `x`), (`x`, `m₁`) and (`m₁`, `m₁`) whenever the match keys are equal.

Deletion can't break a pair rule, and the prover still runs the deletion case. The base case, the empty collection,
holds trivially. This is the prototype's one-step induction on `scope` entities, made sound by its shape: since the
body can only see two members, a sum or a count can't be written as a pair rule.

**Runtime, O(log n + m).** Before the transaction commits, Pinky reads the members that share `m₁`'s match key
through the index and checks each pair with `m₁`. Here `m` is the number of members sharing the key. For a
uniqueness rule (`a.id == b.id`) `m` is at most 1 once the rule holds, and Pinky uses a unique index, so two
concurrent writers can't both pass. `check` prints each pair rule's match key. A key that many members share makes
each write read them all, and `check` warns when the body is not a uniqueness rule.

### Aggregates

**Shape.** `count :n, of: :c` and `sum :n, of: :c, field: :f` (with `f` an integer field) declare an integer field on
the owner and generate the aggregate rule `n == c.size` or `n == c.sum(&:f)`. These are the only folds. Count and
sum can be undone on delete, so each change has an exact delta. Minimum and maximum can't, and are refused.

**Maintenance.** In the same transaction as each member change, Pinky applies the delta to the owner's aggregate as
an atomic increment (`n = n + δ`), never as a read followed by a write, so two concurrent follows can't lose one.
Moving a member to another owner (changing its owner key) is a delete from one and an insert into the other. A
summed field that changes applies `new − old`. Both are O(1) per change.

**Proof, for any size.** The aggregate rule is an inductive invariant, in Lamport's sense: it holds on the empty
collection (`n = 0`), and if it holds before a change, it holds after the delta. Pinky proves that once per fold, in
its own test suite, over a symbolic collection and change. In an app, the prover treats an aggregate as an ordinary
integer field with the facts its fold gives it (a count is ≥ 0, and it moves by exactly the delta of the step's
change). The app's own rules that read it ("a post with no likes shows 0") are then proved like any other rule.

**What the proof trusts:** every member write goes through an operation (the store enforces this), each step is a
serializable transaction, and the increment is atomic. These three join the trusted base. Each one gets a
conformance test in the store adapter.

### Selections

**Shape.** `selection :s, of: C, where: { f: through(:c, :g) }, order: [...], page: p` reads the members of `C` whose
`f` equals the `g` of some member of the owner's collection `c`, sorted by the order key, `p` at a time, with keyset
paging by cursor. The `where` is a membership test through one collection. There are no free-form filters.

**What holds, for any size, by construction.** For every page of every selection, Pinky states three rules:

- **membership:** every item satisfies the `where`, as of the snapshot the page was read in;
- **order:** items are in strictly decreasing (or increasing) order of the order key;
- **no duplicates:** no item appears twice, on one page or across pages read with the cursor. The order key ends in
  a unique field, and each page starts strictly after the cursor. A post created while someone is paging sorts
  before the cursor, so it can't appear on a later page.

For chirp these are exactly "only posts by people the owner follows, newest first, no duplicates". They are proved
about the selection's definition, so the app has no code to prove. The query engine that runs a selection joins the
trusted base. A conformance test compares its output with a naive filter, sort and slice on every small instance the
checker builds.

**Not in this RFC:** a stored, materialised timeline (fan-out on write). Keeping one equal to the selection costs
O(followers) per post and O(posts) per unfollow. That is an unbounded write, and it needs background jobs.

### Notifications: exactly once, split in two

- **At most once** is a pair rule: a `Notification` member keyed by `(recipient_id, event_id)`, with "a recipient
  gets each event at most once" as a uniqueness rule. A retried job that inserts it again is refused by the unique
  index. That is in this RFC, proved for any size.
- **At least once** is a liveness property of the job runner: every follower eventually gets the notification, even
  when a worker dies. That is not in this RFC. It belongs to the RFC that defines background jobs, along with the
  60 s fan-out target.

### Checker

For each collection the checker builds every collection size from 0 to the search size (3 by default), with
members drawn from its usual samples. In every state it reached, it **recomputes each aggregate and each pair rule in
full** and compares the result with the maintained value. This finds a wrong delta or a missed write path at small
sizes, which the proof assumes away. Selections are searched with their page shrunk to 2, so page boundaries and
the cursor are crossed. The checker's cost depends on the search size, not on real sizes, so `check` stays as fast
as it is for bounded state. That is a design goal, not a measured fact.

### Audit and rules added to existing data

`pinky audit` reads every stored collection, recomputes every aggregate and every pair rule, and reports each
difference with the owner, the stored value and the recomputed one. It runs offline, never in a request, so it costs
O(n) without slowing down any write. `pinky audit --repair` sets a drifted aggregate to its recomputed value and
records that it did. Drift is a bug in Pinky or in the trusted base: the report is filed as one.

A rule or aggregate declared over members that already exist starts **pending**: it is maintained from that moment,
and the audit backfills it and shows that it holds. Until then `check` reports it as pending, and the runtime does
not treat it as part of the induction hypothesis. A store migration that touches members recomputes their owners'
aggregates as part of the migration, as RFC 0001 requires: the migrated history must still satisfy every invariant.

## Contract changes

All compatible: Pinky has no public surface yet.

- `` `collection :name, of: Class, by: :field` ``: new DSL keyword on a state class — declares an unbounded
  collection and its owner key. *compatible*
- `` `rule "…", pairs: :collection, key: [...] { |a, b| … }` ``: new rule form — the only k-local rule form over a
  collection; the body sees two members. *compatible*
- `` `count :name, of: :collection` `` and `` `sum :name, of: :collection, field: :f` ``: new DSL keywords —
  aggregates that Pinky maintains, read-only to the app. *compatible*
- `` `selection :name, of: Class, where: { f: through(:c, :g) }, order: [...], page: n` ``: new DSL keyword —
  ordered, keyset-paged reads, with membership, order and no duplicates proved by construction. *compatible*
- `` `collection …, search: n` ``: new option — the checker's search size for one collection, 3 by default.
  *compatible*
- `` `pinky audit [--repair]` ``: new CLI command — offline recomputation and drift report. *compatible*
- `` `check` output ``: new guarantee labels "for any size", "for sizes 1 to N" and "pending", per rule.
  *compatible*
- Refusal at declaration: a rule over an unbounded collection that is not a pair rule, an aggregate or a selection
  is refused, with a `Next:` line. *compatible*
- Store adapter contract: refuses member and aggregate writes outside an operation; atomic increment; unique index
  for uniqueness pair rules. *compatible*

## Rule changes

Pinky has no code yet, so nothing is removed or weakened. Compared with the prototype, and with bounded `max:` lists:

**Newly proved, for any size:**
- pair rules over a collection, by one-step induction on the changed member and two others;
- aggregate rules (count, sum), by induction over member changes, once per fold;
- a selection's membership, order and no-duplicates rules, by construction;
- "at most once" for keyed deliveries, as a uniqueness pair rule.

**Only searched, at the search size:**
- that every write path really applies the delta (the checker recomputes in full; the proof assumes it);
- paging behaviour as executed by the query engine, against a naive version (conformance, small instances).

**Only checked at runtime or offline:**
- the trusted base: serializable steps, atomic increments, unique indexes, the query engine; these have
  conformance tests in the store adapter;
- drift on stored data, found by `pinky audit`, outside the write path.

**Not guaranteed by this RFC:**
- "at least once" delivery and the fan-out time (background jobs);
- any rule over a whole collection that isn't one of the three shapes: such a rule is refused, never proved by
  mistake;
- that the scale targets are met: they are unmeasured.

The prototype's `across:` rules were labelled "for any 2 …" whether or not they were k-local. This RFC makes that
label impossible to get wrong, because the shape is in the signature.

## Migration path

None: there is no code and no app yet. Once it ships, chirp declares `followers`, `following`, `likes`, the two
counts, the two uniqueness rules and `home` as above, and declares no `max:` on any of them.

## Prior art

- **The prototype's `across:` rules** (`pinky-shop-sample`, `docs/design/proofs.md` §6 and its Limits, commit
  `263f489`): one-step induction on `scope` entities, "sound only for rules that are a conjunction over k-tuples";
  a sum-like rule "is not told apart from a k-local one … that judgement stays with whoever writes the rule". This
  RFC keeps the induction and replaces that judgement with a signature.
- **The prototype's ghost aggregates** (same file, §6 and §12, projections): a sum carried by a projection row and
  proved by induction over events. It was designed and never built. Here the aggregate is a real field, maintained
  in the same transaction, so a rule can read it before commit.
- **The prototype's bounded lists** (`docs/design/line-items.md`, "Proof", same commit): `max:` lists tried at every
  length from 1 to `max:`, with `find`/`all?`/`sum` followed. This RFC leaves them as they are: lists inside one
  aggregate stay bounded.
- **Rails `counter_cache`**: a count kept on the parent by callbacks. It drifts whenever a write skips the callbacks
  (`update_all`, `delete_all`, raw SQL), and Rails ships `reset_counters` to repair it. That is why here the store,
  not callbacks, owns member writes, and why `audit --repair` exists and drift counts as a bug.
- **Database unique indexes and incremental maintenance of derived data:** a unique index enforces a uniqueness
  pair rule in O(log n) under concurrency, and an index is the original O(change) derived structure.
- **Daniel Jackson, *Software Abstractions* (Alloy), the small scope hypothesis:** most bugs show up in small
  instances. It is the checker's bet, and the reason the checker recomputes in full where it can afford to.
- **Evidence from chirp: none yet.** No extension, no benchmark, no trial. The numbers in Motivation are targets.

## Grounding

- **Lamport, *Specifying Systems*, ch. 2–5 (invariants and the next-state relation).** An inductive invariant holds
  initially and is preserved by every step. Pair rules and aggregate rules are chosen so that the inductive step
  only looks at the change. The trusted base is the assumption that every step really is one of the declared next
  states.
- **Evans, *Domain-Driven Design*, aggregates.** A follower list of 1M is not part of the Account aggregate. Each
  `Follow` is its own small aggregate referring to its owner by id, and the collection is a query over them.
  **Departure:** Evans, and Vernon (*Implementing Domain-Driven Design*, "modify one aggregate per transaction"),
  would update the count on Account eventually. Pinky updates it in the same transaction as the member, because the
  count is derived data, like an index, rather than a decision Account makes. The cost is contention on a hot
  owner's row, listed under Unresolved questions.
- **Kleppmann, *Designing Data-Intensive Applications*, ch. 1 (Twitter's home timeline as the scaling example),
  ch. 3 (indexes as derived data maintained on write), ch. 7 (lost updates and atomic increments), ch. 12 (auditing
  derived data, "trust, but verify").** Respectively: the fan-out tradeoff this RFC leaves to jobs, the O(change)
  maintenance, the atomic delta, and `pinky audit`.
- **Nygard, *Release It!*, unbounded result sets.** A selection always has a page size. There is no "read the whole
  collection" form.
- **Ousterhout, *A Philosophy of Software Design*, deep modules and defining errors out of existence.** One keyword
  per shape, with Pinky doing the delta, so an app can't write a counter that drifts. Rules that can't be proved at
  any size can't be declared, instead of being declared and labelled weaker.

## Alternatives

1. **Do nothing: apps cap collections with `max:`.** It works today in the prototype's design. For chirp the cap is
   a product limit nobody asked for ("you can't have more than N followers"), and the bounded prover's cost grows
   with N.
2. **Bigger bounds** (`max: 1_000_000`, tried symbolically). The prover enumerates every length up to the bound.
   The prototype measured a 10-line order at 15,930 paths. A million is out of reach, and still a cap.
3. **Allow any rule over an unbounded collection, labelled "searched" or "runtime only".** More expressive. But the
   runtime check is a full scan on every write, and a gate that only compares labels lets apps pile up rules that
   are never proved. Declined in favour of refusing them, with the question open below.
4. **Eventually consistent aggregates** (a projection folded from events, as in the prototype). No hot-row
   contention. But "count equals followers" then holds only after the projection catches up, so no rule can read
   it before commit. It could be added later as a separate keyword.
5. **Fan-out on write for timelines now.** It reads faster at 1,000 followees, but every post becomes an unbounded
   write. It waits for jobs.

## Unresolved questions

1. **Hot owners.** An account gaining followers fast takes an atomic increment on one row per follow. Should Pinky
   allow a sharded counter (n rows whose sum is the aggregate) as a storage choice that keeps the same aggregate
   rule? Unmeasured, and the follow target depends on it.
2. **Whole-collection rules.** Refuse them outright (this draft), or allow them as "searched only, audited"?
3. **Wide match keys.** A pair rule whose key many members share reads them all on each write. Warn (this draft) or
   refuse when the body is not a uniqueness rule?
4. **Deleting an owner with 1M members.** One transaction, or a job? Until background jobs exist, this draft says one
   transaction and states its cost.
5. **Materialised selections.** A stored timeline proved equal to its selection, maintained by jobs, is left to a
   later RFC.

Deliberately out of scope: background jobs, retries and at-least-once delivery; search; ranking; anything that isn't
a count, a sum, a keyed pair or a keyset selection.

## Discussion

No comments yet.

### What printfarm would break

chirp's lead wrote this section before filing, to answer the rigour objections up front. It is chirp's own reading
of what a rigour-first reviewer would attack, not a summary of comments.

1. **"Your induction is only sound for k-local rules, and you'll label a sum 'for any size'."** That was the
   prototype's gap. Here the shape is in the signature: a pair rule's body receives two member values and nothing
   else (no owner, no collection, no store handle), so a count or sum can't be written in it. Any other rule over an
   unbounded collection is refused when it is declared. The remaining hole is the purity lint, which works by name:
   a helper method could reach a global. The body gets values, not records that can load other records. A helper
   that reads the store from a global is a lint escape like those the prototype listed, and it stays in the trusted
   base.
2. **"Your aggregate drifts: raw SQL, bulk deletes, migrations, concurrent writers."** Raw writes: the store refuses
   member and aggregate writes outside an operation. Bulk: there is no bulk write; a delete of many members is many
   changes, each with its delta. Migrations: they recompute affected aggregates, as RFC 0001 requires. Concurrency:
   the delta is an atomic increment, not a read followed by a write. And it is caught when it happens anyway: the
   checker recomputes in full in every state it reached, and `pinky audit` does the same on real data. Drift is
   filed as a bug, not fixed quietly.
3. **"Your runtime check skips the full scan, so it only works if the rule already held."** True, and that is the
   design: the incremental check is exactly the proof's induction step, which assumes the rule held before. What
   breaks the assumption is data the induction never saw: a rule added to existing members, a bad migration, a
   store bug. The first is **pending** until the audit has shown it holds. The second must recompute. The third is
   what the audit and the conformance tests are for. The full scan exists; it runs offline.
4. **"Small instances miss what only happens at scale."** Overflow: aggregates are 64-bit integers, a limit the
   adapter states. Page boundaries: the checker shrinks the page to 2. Ties in sort order: the order key must end
   in a unique field. Beyond that, a shape is accepted only if it is proved for any size, so the search is a second
   net and not the only one.
5. **"'Proved by construction' just moves the trust into a query engine you haven't written."** Yes. The selection
   engine, unique indexes, atomic increments and serializable steps are named in the trusted base under Rule changes,
   each with a conformance test. This RFC doesn't claim more than that.
6. **"Exactly once isn't proved."** Right. At most once is, as a uniqueness rule. At least once is liveness, and it
   belongs to jobs. The RFC says so instead of claiming the whole rule.
7. **"You have no numbers."** Right. chirp has no extension and no measurements, and the scale targets are targets.
   The guarantees in this RFC don't depend on them. The performance claims (O(log n + m) per pair rule, O(1) per
   delta) are complexity, not latency. chirp will bring benchmarks against the targets as soon as there is code to
   measure.
