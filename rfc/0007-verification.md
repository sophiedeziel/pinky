# RFC 0007: Verification

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#10
- **History:** draft 2026-12-24 · discussion 2026-12-24 (revised after the first round of comments,
  2026-12-24) · accepted 2026-12-24 (merged as PR #10) ·
  amended 2026-12-24 by RFC 0009 (no cross-app gate) ·
  amended 2026-12-24 by RFC 0012 (search bounds an app can set) ·
  amended 2026-12-25 by RFC 0015 (the established names) ·
  amended 2026-12-28 by RFC 0016 (a spec apart from the code)

## Summary

Pinky checks an app's rules in two ways before the app runs, both on the same `decide` and `evolve` that run in
production. A **search** plays real runs from the empty system and finds rules that break and guards that refuse too
much. A **proof** shows that a rule holds for every state and every input. A **run** is a sequence of **steps**, and an
operation call is the first kind of step, so that later kinds can be added without changing what a run is. Each rule's
**guarantee level** can be read by a program. This RFC settles these concepts and leaves formats, bounds and commands to
later RFCs.

The words module, aggregate, operation, guard, rule, violation, step and run are those of RFC 0004 (in discussion).

## Motivation

A guard and a rule are written separately so that they can be compared. Something has to compare them. A unit test does
so only for the cases its author thought of, and the runtime check does so only once a user has made the call.

RFC 0001 also needs an answer from this layer. It says that a weakened guarantee must be caught by a program rather than
by a reviewer, so a program has to be able to read how strongly each rule is guaranteed.

Apps have asked for crashes, passing time and large collections to be explored later. If a run were defined as a list of
operation calls, each of those would break the definition.

## Design

### New names

| Name | Meaning |
|---|---|
| **search** | Plays runs from the empty system, within bounds, and checks every rule after every step: bounded model checking. |
| **proof** | Shows that no state the invariants allow, with any input, lets one step break a rule. |
| **counterexample** | The shortest run found whose last step breaks a rule, or is refused without justification. |
| **unconfirmed case** | A state and an input from the proof that break a rule, when no run explored reaches that state. The literature calls any such state a counterexample to induction (CTI), whether a run reaches it or not. |
| **vacuous** | Said of a check that passed because it checked nothing, such as a rule that is true whatever the state. |
| **guarantee level** | How strongly a rule is known to hold: proved, searched or checked at runtime (RFC 0004). |

### Two checks over the code that runs

There is no second model of the app to keep in step with the code, unless a person writes a spec for a module. Pinky
then compares the two (RFC 0016). The search calls the app's guards, `decide`, `evolve` and rules with ordinary values.
The proof runs the same code with unknown values, follows every path it can take (symbolic execution), and asks an SMT
solver, Z3, whether any path can break a rule.

| | Search | Proof |
|---|---|---|
| A rule holds for every state and input | no, only within its bounds | **yes** |
| A broken rule can really be reached | **yes**, it shows the run | no, it starts from any state the invariants allow |
| A guard refuses a call that would break nothing | **yes** | no, that takes a state that can be reached |
| Code the solver can't reason about | **yes**, within its bounds | no |

Take RFC 0004's ferry, where nobody boards without a place. A small sketch tried three versions of the guard on `Board`:

| Guard | Search | Proof |
|---|---|---|
| as written | finds nothing, up to 2 places and 5 steps | the rule holds |
| too weak: ignores who is already aboard | schedule a ferry with 1 place, board 1, board 1 | the rule can break |
| too strict: keeps the last place empty | schedule a ferry with 1 place, board 1: refused | the rule holds |

The last row is why a proof isn't enough: a ferry that turns everyone away is never overloaded.

Here is the second row in code, with the rule and the guard that is too weak:

```ruby
class Sailing < Pinky::Aggregate
  field :capacity, Integer, min: 1
  field :aboard, Integer, min: 0

  invariant("no more passengers are aboard than the ferry carries", refusal: :full) { |s| s.aboard <= s.capacity }
  # evolve is left out. It adds the passengers of each boarding to aboard.
end

class Board < Pinky::Operation
  changes Sailing
  emits PassengersBoarded
  input { field :passengers, Integer, min: 1 }

  # Too weak: it ignores who is already aboard.
  requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.passengers <= sailing.capacity }

  def decide(_sailing, input) = [PassengersBoarded.new(passengers: input.passengers)]
end
```

These calls break the rule:

```ruby
sailing = Crossings.schedule(capacity: 1).value[:sailing_id]
Crossings.board(sailing_id: sailing, passengers: 1)   # accepted: 1 aboard
Crossings.board(sailing_id: sailing, passengers: 1)   # raises Pinky::Violation: 2 aboard, for 1 place
```

The corrected guard counts them, and refuses the last call with `:full`:

```ruby
requires("everyone boarding has a place", refusal: :full) do |sailing, input|
  sailing.aboard + input.passengers <= sailing.capacity
end
```

The search and the proof run the same code, and only the search can say whether a broken state is reached. With the
guard that is too weak:

```mermaid
sequenceDiagram
  participant Search
  participant Proof
  participant App as The app's code
  participant Z3
  Search->>App: play runs from the empty system, with ordinary values
  App-->>Search: schedule 1 place, board 1, board 1: the rule breaks
  Note over Search: A counterexample, once it is<br/>played again as plain Ruby
  Proof->>App: run Board with unknown values
  App-->>Proof: every path it can take
  Proof->>Z3: can any path break a rule?
  Z3-->>Proof: yes, with this state and this input
  Proof->>App: play them again as plain Ruby
  Note over Proof,App: Z3 saw only Pinky's translation.<br/>This checks the real code.
  App-->>Proof: the rule breaks
  Note over Proof,App: Had it not broken: a fault in Pinky.
  Proof->>Search: did a run reach this state?
  Search-->>Proof: yes or no
  Note over Search,Proof: Yes: a counterexample, with its run.<br/>No: an unconfirmed case.
```

**What crosses each boundary,** in a run of this example:

| Boundary | What goes in | What comes out |
|---|---|---|
| Search → the app's code | `schedule(capacity: 1)`, `board(passengers: 1)`, `board(passengers: 1)` | accepted, accepted, then the rule breaks: 2 aboard, 1 place |
| Proof → the app's code | `Board`, with unknown `capacity`, `aboard` and `passengers` | each path through the code, as conditions on those three |
| Proof → Z3 | one path's conditions, and "the rule is broken" (below) | yes: `capacity = 1`, `aboard = 1`, `passengers = 1` |
| Proof → plain Ruby | a sailing with 1 place and 1 aboard, and `board(passengers: 1)` | the rule breaks |
| Proof → Search | did a run reach 1 place and 1 aboard? | yes, after `schedule(capacity: 1)` and `board(passengers: 1)`: a counterexample |

**What Z3 is asked** is whether any values fit all of these lines. They are rewritten here to be read, and the form of
the question isn't promised:

```text
capacity >= 1,  aboard >= 0,  passengers >= 1    the fields' limits
aboard <= capacity                               the rule holds before
passengers <= capacity                           the guard lets the call in
aboard + passengers > capacity                   the rule is broken after
```

With the correct guard, the third line is `aboard + passengers <= capacity`. It contradicts the fourth, so no values
fit, and the rule holds for every state and input.

**The proof works one step at a time.** It shows that creation satisfies the invariants, and that a step from any state
that satisfies them leads to another that does. By induction, the rule holds in every run. The proof may assume all the
invariants, even one that isn't proved itself, because the runtime check never stores a state that breaks one.

**Neither check shows** that the app wrote the rules it means, that something good eventually happens, or that history
written by an older version of the code satisfies today's rules. Both trust that the code is pure, and that the store
keeps each call whole and as if it ran alone, as RFC 0004 requires of every store. The proof also trusts Z3 and Pinky's
own translation of Ruby.

**The boundary:** verification depends on the domain model, and nothing depends on verification. It needs no store, and
an app in production needs neither the search nor Z3.

### A run is a sequence of steps

A run starts from the empty system, and each step takes the system from one state to the next. The **system state** is
every aggregate, and whatever a later kind of step adds beside them. A step has a **kind** and the values needed to play it
again. v0.1.0 has one kind, the **call**: an operation or a flow called with a given input. A refused call is a step too,
and leaves the state unchanged. A flow is stored whole, so a call to it is one step, however many operations it lists.

Later RFCs can add kinds, such as a crash, time advancing, or a reaction that runs later. There is one vocabulary of steps
and one search. An RFC that needs the search to go further adds a kind, and says:

1. **when the step can happen, and with which values.** Some values may come from the system state instead of being chosen
   freely, such as the `now` a call receives;
2. **what it changes:** aggregates, or parts of the system state outside them that the RFC adds, such as a clock, messages
   not yet delivered, or work started and not finished. Rules about aggregates read only aggregates;
3. **what is atomic.** Every step is atomic, and a new kind never splits an existing one. Finer-grained work is a new kind,
   such as a separate send after a call is stored;
4. **how the proof covers it,** or which rules drop below proved because it doesn't;
5. **how it is played again** as plain Ruby.

The fourth point protects the promise. A proof by induction covers only the kinds of step it considered, so a new kind
can't silently inherit "proved". Rules are checked after every step, whatever its kind, and a run made only of calls always
means what it means today.

**A tool may display a kind of step it doesn't know, but it must refuse to replay or count a run that contains one.**
Skipping the step would play a different run, and could report it as green.

### Counterexamples

A counterexample is a run, because a run is something a person can follow and repeat. It is the shortest one found,
counted in steps, and its last step is the one that goes wrong. In production that call would be a violation, with
nothing stored, or a refusal the caller didn't deserve. Before a counterexample is reported, it is played again as plain
Ruby, outside the search and the proof.

The proof starts from a state, not from a run. When it finds a state and an input that break a rule, they are played
again as plain Ruby too, and then:

- **the search reached that state:** the finding is reported as a counterexample, with its run;
- **it didn't:** the finding is reported as an unconfirmed case. Either an invariant is missing, or the run that leads
  there is beyond the bounds. The report shows the state and the input, with a `Next:` step for each way out: add the
  missing invariant, or search further. The rule isn't proved in the meantime;
- **the replay doesn't break the rule:** Pinky's translation of Ruby is wrong. That is reported as a fault in Pinky, and
  the rule isn't proved.

Replaying catches false alarms. It can't catch a translation error that hides a bug, so the translation needs tests of
its own against Ruby.

### Guarantee levels

Every rule has a level, and a program can read it, along with the bounds of the search and the reason a rule isn't
proved. This is what a comparison of two versions reads (RFC 0008).

- **A rule is as strong as its weakest step.** An invariant is proved only if it is proved for every operation that can
  change the aggregate.
- **The list of levels is open.** An RFC that adds one, such as a proof for collections of any size, says which existing
  levels it is stronger than. A tool that meets a level it doesn't know must not count it as a pass.
- **Bounds are part of the claim.** A rule that stays "searched" with smaller bounds is a weaker guarantee, and the
  reported bounds make it visible. An app sets them in `pinky.yml`, and a search that stops at its cap on states
  says so, with the steps it covered (RFC 0012).

### When the prover can't follow

There are two reasons, and they are reported apart because their remedies differ. Either **the Ruby has no translation**
the solver understands, or **the solver can't settle the question**, as can happen when two unknown amounts are multiplied.
The prover names the operation and the reason. It never guesses, skips the path or lets the app's code hide the problem.
The rule is then searched at most.

**The app's check fails until the app accepts the lower level.** The failure has a `Next:` step: change the code so that
the prover can follow it, or accept the level. Accepting is one line in the app's own code, beside the rule, with a reason.
That is the record RFC 0001 asks for when an app lowers its own rule. A rule that Pinky has no proof for yet, such as a
flow's postcondition, is reported as searched with that reason, and doesn't fail the check.

### Checks that check nothing

A pass can be **vacuous**. If no call gets past an operation's guards, its postconditions hold of nothing. If a rule is
true whatever the state, it protects nothing. If the invariants contradict each other, everything can be proved from them.

Each of these is reported as a finding, which says whether it was shown to be impossible or only never seen within the
bounds. A vacuous rule never counts as proved or searched, and neither does a check that found no operation to look at.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Report format, for people and for `--json` | It is public, and belongs with the command line. |
| Which Ruby the prover follows, and how an app writes that it accepts a lower level | They depend on the types an app can use and on the DSL's syntax. |
| Proofs of flows and of rules across aggregates | One aggregate and one step come first. The search plays flows from the start. |
| Liveness: something good can still happen | It is a different kind of rule, with its own proof. |
| Mutation testing: does any rule notice broken code? | It needs both checks to exist. |
| Concurrency, crashes, time and reactions that run later | They are new kinds of step. |
| Collections of unlimited size | They need a new level and their own proof. |
| Speed, and reusing earlier results | There is nothing to measure yet. |
| The library's name | Gem names are public. The boundary above is enough to start. |

## Contract changes

None yet. This RFC adds concepts. The RFCs that settle the command line and the report list the public API.

## Rule changes

Added: rules can now reach **searched** and **proved**, where RFC 0004 starts them all at checked at runtime. None is
removed or weakened. One reading goes further than RFC 0001: a rule searched within smaller bounds counts as weakened, even
though its level is the same.

## Migration path

None: there is no code and no app yet.

## Prior art

**The prototype** (`pinky-shop-sample` at `5971540`; read for reasons, no code taken).

- **Kept:** a search and a proof over the running code, each seeing what the other can't (`README.md`, "Why a search and
  a proof"), and replaying each case from the prover as plain Ruby (`docs/design/proofs.md` §14).
- **Learned:**
  - **The prover finds what the search misses.** With one payments invariant removed, the search stayed green and the
    proof failed, from a state with negative totals (§13, V3). Nothing had reached that state: an unconfirmed case.
  - **"Can't follow" must be impossible to swallow.** An app's `rescue` could once catch the prover's signal, and four
    test operations with a real bug were reported as proved (§14).
  - **A check of nothing looked like success.** `prove inventory` matched no operation, printed "0 of 0 operations
    proved" and exited 0 (§2, finding 2).
- **Changed:** its runs were sequences of calls only. Here a call is one kind of step.

**TLC**, the model checker for TLA+, searches breadth-first from the initial states by default, which is what keeps
its counterexamples short. **Symbolic execution** goes back to James King (1976).

**A throwaway sketch** produced the ferry table above; it is in the pull request. Its search runs the Ruby guards. Its
solver questions were translated by hand, so it shows what each check can see, and nothing about following Ruby
automatically.

## Grounding

- **Lamport, *Specifying Systems*, ch. 2, 8 and 14.** An app is a state machine: an initial state and a next-state
  relation. Kinds of step are the cases of that relation, so adding one extends the relation and leaves the meaning of a
  run alone. Everything here is safety; liveness waits. **Departure:** he specifies a system apart from its code, and
  above it. Here the code is the specification's next-state relation, so the two can't drift apart. The price is that
  only pure code can be checked, and that the design can't be explored before it is written.
- **Freeman and Pryce, *Growing Object-Oriented Software, Guided by Tests*, ch. 5.** Watch a test fail before you trust
  it. Vacuity is the same idea for rules: one that can't fail tells you nothing.
- **Ousterhout, *A Philosophy of Software Design*, ch. 4.** A deep module: an app writes its rules once and gets both
  checks, without learning about solvers. **Departure:** he would hide how the answer was reached. We show the level and
  the reason, because a user who can't tell proved from searched has been misled.

## Alternatives

1. **Do nothing:** rely on unit tests and the runtime check. The bug is then found by the first user who makes the call.
2. **Search only.** Much simpler, with no solver. But no rule could be more than searched, and the promise of a proof
   would go.
3. **Proof only.** Guards that refuse too much would go unnoticed, and a finding would come with no run to show that it
   can happen.
4. **A separate model in TLA+ or Alloy.** These are mature tools, but they prove the model, and the app runs the code.

## Unresolved questions

None that block acceptance. What is left out is listed under "Left to later RFCs".

## Discussion

### Before this RFC opened

Raised on issue #6:

- **printfarm (lead)** asked that a run be a sequence of steps, not only of calls, so that crashes and time can be added
  without a breaking change. Taken, and printfarm was invited to co-write the section.
- **chirp (lead)** asked that the levels leave room for a proof at any size, and that nothing assume every collection
  has a maximum size. Taken: the list of levels is open, and bounds belong to the search, not to the domain model.
- **printfarm and chirp** agreed to extend one search rather than design two. Taken: one vocabulary of steps.

### First round

All four leads approve, at `d038dab`. printfarm marked one change as a blocker.

**Decided: the check fails when the prover can't follow a rule's code,** until the app accepts the lower level. All four
leads want this. A rule that silently drops from proved to searched is what this RFC exists to prevent. Two conditions came
with it, and both are taken: the failure says what to do next (tickoff), and accepting takes one line beside the rule, with
a reason (chirp).

**printfarm (lead)** co-wrote "A run is a sequence of steps". The five questions are its wording, lightly edited.
- **Blocker:** the draft told tools to expect kinds of step they don't know, which would let a replay skip one and report a
  different run as green. Taken: a tool may display such a step, and must refuse to replay or count its run.
- It tried to add a crash and passing time with the draft's three questions, and found what they lacked. Time needs a place
  in the system state and a call that takes its `now` from there. The crash that matters falls between storing a call and
  acting on it, so that work has to be a kind of its own. Taken: the first three questions now say so.

**storefront (lead):**
- Keep "the solver can't settle this" apart from "this Ruby has no translation". Taken. chirp supports it.
- Wants proofs of flows early after v0.1.0. They stay in the table of later RFCs, and the search plays flows from the
  start.

**tickoff (lead):**
- An unconfirmed case needs a `Next:` step too. Taken as a duty. Its wording belongs to the RFC on the report.
- "Vacuous" is hard to understand. Taken: it is defined in plain words, and its section is called "Checks that check
  nothing". The word stays as the name of the finding.

**chirp (lead):**
- An open list of levels is enough for "proved for any size". A count kept equal to its collection is a rule, and paging is
  a read, so neither needs a kind of step. A reaction that runs later does. Taken as an example.
- Wants a whole app checked in under 60 seconds, apart from its tests. Speed waits until there is something to measure.
  That nothing depends on verification already lets it run apart.

**The maintainer:** a refused call is a step that leaves the state unchanged, in the same words as RFC 0004.
