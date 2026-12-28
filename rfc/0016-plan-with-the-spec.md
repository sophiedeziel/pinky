# RFC 0016: The spec comes first: TLA+, the slice, conformance

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#134
- **Amends:** RFC 0007 (an app can have a specification apart from its code), RFC 0008 (two commands, and what the
  contract file records), RFC 0012 (`pinky.yml` gains `spec:`), RFC 0013 (the folder `spec/`)
- **History:** draft 2026-12-28 · discussion 2026-12-28 (rewritten 2026-12-28, after Sophie settled what the spec is)

## Summary

Every change to an app starts from its spec: a new feature, an extension of one that exists, or a refactor. The spec
says in TLA+ what the app must do. A person writes the change there first, and TLC checks the design before any code
changes. An agent then writes the code, in new modules or in existing ones. A refactor leaves the spec as it is, and the
code has to go on matching it.

`pnk check` compares the code with the spec, item by item. That comparison is called **conformance**. During the work,
it is a progress report: what is done, what is open, and what isn't built yet. Once an item is done, it is a ratchet:
`pnk diff main --ratchet` fails when a change undoes it, and only a change to the spec can loosen it. Most changes start
from code that exists, so `pnk export tla` writes the first version of the spec from it, for the state that the change
touches and no more. All of it is planned for v0.1.0.

## Motivation

Sophie: "Humans write the spec first, and agents write the code based on the spec using Pinky." And then: "use that spec
as a ratchet during the development".

Today, Pinky checks a module against the rules written in that same module. Whoever writes the code also writes the
rules, so four things are missing:

- **A change can't be checked before it is built.** One app planned a milestone by building a throwaway model of it on
  Pinky, measuring which rules were proved, and deleting the model.
- **Nothing outside the code says what it should do.** A guard and its rule, loosened together, pass every check. So
  does a constant that both of them read. Three of the four apps have such a constant: raise the limit on a post's
  length from 280 to 500, and the rule still says "at most 280 characters", and is still proved.
- **Nothing shows that a refactor kept the behaviour.** The rules still hold after it, but rules don't say everything
  that a call does. Only the app's tests can notice, for the cases they have.
- **Pinky can't check what happens over time:** that something good eventually happens, or what a message does when it
  comes late, twice or never.

**The prototype had an answer to the first of these, called visions.** The product owner wrote rules before their code,
and reserved names for what was to come, each with its meaning. The check said of every rule: can't be evaluated yet,
open, or holds. A ratchet kept what held. This RFC keeps all of that, and changes six things:

| A vision | Here |
|---|---|
| could only name states that existed: the rules about a coupon had to stay in a document | The spec declares its own state. |
| couldn't check a design before the code: until then, every rule read "can't be evaluated yet" | TLC checks the spec alone. |
| judged states, and never what an operation may do | Each operation is compared with its action. |
| judged only the states that a bounded search reached | The proof covers all values, and the level is reported. |
| kept its ratchet in a committed file, which needed a merge driver of its own | The ratchet compares with the base commit. |
| could stay open forever | `pnk check --strict` fails until everything is done. An app runs it before a release. |

## Design

### The way of working

| Step | Who | With what |
|---|---|---|
| 1. Pick the state that the change puts at risk | a person | |
| 2. Get the spec of what exists around it, if there is none yet | Pinky | `pnk export tla Crossings::Sailing` |
| 3. Write the change in the spec: actions, and what must always hold | a person | `spec/Crossings.tla` |
| 4. Correct the design until it holds | a person | `pnk tlc Crossings` |
| 5. Change the code | an agent | the spec, and the progress report of `pnk check` |
| 6. Keep what is done, at every change | Pinky | `pnk diff main --ratchet` |

**The same steps serve every kind of change:**

| | In the spec | In the code | What the report shows |
|---|---|---|---|
| **A new feature** | New actions, fields and invariants, in the spec of an existing module or of a new one | New operations, often in existing modules | New rows, "not built yet" and then done. The rows that were done stay done. |
| **Extending a feature** | An action or an invariant that exists is changed | The operation that exists is changed | That row is open until the code follows. |
| **A refactor** | **Nothing.** Steps 3 and 4 are skipped. | Anything, as long as each call does the same | Every row stays done. |

- **For a refactor of code that has no spec,** step 2 comes first, on the code as it is. The export is then what the new
  code is compared with. What calls answer isn't in a spec, so that part stays with the app's tests.
- **A change across several modules** changes the spec of each. A flow's spec names the parts it takes from another
  module, and both specs are compared with the same operation. So they can't disagree about it.
- **A new module with nothing around it** has nothing to export, and its spec starts empty.

### New names

| Name | Meaning | Source |
|---|---|---|
| **spec** | What the app must do, written in TLA+: its state, its actions and its invariants. One file for each module. | Lamport's word, shortened |
| **action** | One operation or flow in the spec: when it is allowed, and what it changes. | TLA+ |
| **slice** | The part of an app that concerns one state: what writes it, the rules about it, and what those writers need. | Program slicing (Weiser), and slicing of formal specifications (Oda and Araki) |
| **conformance** | That the code does what its spec says. | The usual word for an implementation against a specification. Each operation *refines* its action (Abadi and Lamport). |
| **progress report** | What `pnk check` prints about a module that has a spec: one row for each thing the spec asks for. | Plain words |
| **not built yet**, **open**, **done** | The three statuses of a row. | The prototype's visions, in plain words |
| **`--ratchet`** | The option of `pnk diff` that fails when a row goes backwards. | "Ratchet" is an established name in development tools, such as Spotless's `ratchetFrom 'origin/main'`. |
| **`--strict`** | The option of `pnk check` that fails until every row is done. | Cucumber's `--strict` |
| **`retire:`** | Drops something from a spec on purpose, with a reason. | The prototype's visions |
| **environment** | What happens outside the module: other modules, outside systems, time. | TLA+ |

The first draft said "footprint", a term of separation logic for the state that one program accesses. "Slice" is closer:
it is cut out of a larger description, and it can be checked alone.

### An example, from start to end

This is a new feature in a module that exists. The ferry company wants to replace the ferry of a sailing while people
board. Step 2 writes this file. It is shortened here: `Schedule` and `Depart` have the same shape as `Board`.

```tla
---- MODULE Crossings ----
EXTENDS Integers, TLC
CONSTANT SailingIds
VARIABLE sailing

Sailing == [capacity: 1..500, aboard: Nat, status: {"boarding", "departed"}]
Board_passengers == 1..500

Init == sailing = <<>>

Board(sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..500
  /\ not_found:: sailing_id \in DOMAIN sailing
  /\ not_boarding:: sailing[sailing_id].status \in {"boarding"}
  \* everyone boarding has a place
  /\ full:: sailing[sailing_id].capacity - sailing[sailing_id].aboard >= passengers
  /\ sailing' = [sailing EXCEPT ![sailing_id].aboard = sailing[sailing_id].aboard + passengers]

Operations ==
  \/ \E sailing_id \in SailingIds, passengers \in Board_passengers : Board(sailing_id, passengers)
Environment == FALSE
Next == Operations \/ Environment

Fields == \A sailing_id \in DOMAIN sailing : sailing[sailing_id] \in Sailing
\* no more passengers are aboard than the ferry carries
Sailing_1 == \A sailing_id \in DOMAIN sailing : sailing[sailing_id].capacity >= sailing[sailing_id].aboard
====
```

In step 3, a person adds one action, and its line in `Operations`:

```tla
ChangeFerry(sailing_id, capacity) ==
  /\ invalid_input:: capacity \in 1..500
  /\ not_found:: sailing_id \in DOMAIN sailing
  /\ not_boarding:: sailing[sailing_id].status = "boarding"
  /\ sailing' = [sailing EXCEPT ![sailing_id].capacity = capacity]
```

In step 4, TLC finds the design mistake, with no Ruby written:

```text
Error: Invariant Sailing_1 is violated.
sailing = (s1 :> [capacity |-> 2, aboard |-> 0, status |-> "boarding"])
sailing = (s1 :> [capacity |-> 2, aboard |-> 2, status |-> "boarding"])
sailing = (s1 :> [capacity |-> 1, aboard |-> 2, status |-> "boarding"])
```

The new ferry can be too small for those already aboard. The person decides that this is refused, and adds one line. TLC
then finds nothing:

```tla
  /\ too_small:: sailing[sailing_id].aboard <= capacity
```

In step 5, an agent writes `ChangeFerry` in Ruby. If its guard says `<` where the spec says `<=`, the report says so:

```text
change_ferry: the module refuses with :too_small, and the spec allows it
  from a sailing that is boarding, with capacity 1 and 1 aboard, given capacity: 1
```

**Extending a feature:** later, one place on each ferry is kept for the crew. The person changes one line of `Board` in
the spec, to `… - 1 >= passengers`. The row `Board` is then open: the module accepts one passenger more than the spec
allows. The agent changes the guard, and it is done again.

**A refactor:** the event of boarding now records the new total instead of the number who boarded, and the guard and the
rule share one method. The spec doesn't change, and every operation is proved the same as before. With a slip in the
shared method, `<` for `<=`, the report says that the module refuses what the spec allows.

A sketch did each of these three, on this example. See Prior art.

### Where the spec lives

- **`spec/Crossings.tla`,** with TLC's settings beside it in `spec/Crossings.cfg`. TLA+ requires the file to have its
  module's name. A nested module, `Harbour::Crossings`, is `spec/Harbour_Crossings.tla`.
- **One spec for one Pinky module.** With one per feature, two files could describe the same state, and disagree.
- **It may cover only some of the module's aggregates.** The spec answers for each aggregate that it has a variable for.
  Everything that writes one of those has to be in it. `pnk check` lists the aggregates and the modules that have no
  spec, and doesn't fail for them. So an app can start with its riskiest state, and add others when a change touches
  them.
- **`Pinky.load_app` never reads `spec/`,** and production doesn't need it.

### The part of TLA+ that Pinky reads

TLA+ can say far more than a Pinky module can do. Pinky reads this much:

| In the spec | In Pinky |
|---|---|
| A variable, such as `sailing`: a function from ids to records | The aggregate `Sailing` |
| The set of records `Sailing`, with a set for each field | The fields, their types and limits, and the statuses |
| `Board(sailing_id, passengers)` | The operation `Board`, its id and its inputs |
| A condition with a label, `full:: …` | When the call is refused, and with which code. The first one that is false gives the code. |
| `sailing' = …` | The state after `decide` and `evolve` |
| Several of these actions joined with `/\` | A flow and its parts, as one step |
| `\A sailing_id \in DOMAIN sailing : …` | An invariant |

**Inside them:** whole numbers with `+ - * \div %`, comparisons, `/\ \/ ~ =>`, `IF`, `CASE`, `LET`, `\in` with a range
or a listed set, records, `EXCEPT` and `@`, `UNCHANGED`, texts compared with `=`, `Len`, and definitions made of these.

**A label is standard TLA+** (Lamport, *TLA+ Version 2: A Preliminary Guide*, §6.1). Two in one action can't share a
name, so a second guard with the same code is written `full__2::`.

**Names link the two, and nothing else does.** `sailing` is `Sailing`, `ChangeFerry` is `ChangeFerry`, a field is the
field of that name. What belongs to another module carries its name: `Passes_UseRides`, `passes_pass`. A mapping in a
file could link any names, but it would be one more thing to read and to get wrong. The export writes these names, and
an agent that starts from a spec takes them from there.

**A name can come before the code.** `ChangeFerry`, the field `capacity` or the code `:too_small` may be in the spec
while no module has them. Each is then "not built yet". The comment above it is its **meaning**, and the report prints
it, so whoever builds it reads what was meant:

```tla
\* Staff put another ferry on the sailing.
ChangeFerry(sailing_id, capacity) ==
  /\ …
  \* The new ferry must hold everyone aboard.
  /\ too_small:: sailing[sailing_id].aboard <= capacity
```

SANY keeps the comment above a definition. For a field or a condition, Pinky reads the line above it in the file.

**What only TLC checks:** `Environment`, fairness, everything under `PROPERTIES`, and every variable listed in a
definition called `Outside`, such as messages on their way. An operation may change such a variable, and Pinky skips
that line. `pnk check` names each thing it skipped.

**Anything else is an error, never a guess.** An operation that uses a construct Pinky doesn't read, or a variable that
is neither an aggregate nor in `Outside`, is exit code 2, with the line.

### Exporting a slice

`pnk export tla Crossings::Sailing` writes `spec/Crossings.tla` and its `.cfg`. It loads the app and runs none of its
calls. The state is named by its aggregate.

**What goes in:**

1. the aggregate, with its fields, its statuses and its invariants;
2. every operation and flow that writes it;
3. the other aggregates that those flows read or write;
4. the same again for each of those, until nothing new comes. It stops at the module's boundary.

**Why it stops there.** Without a stop, it brings in nearly everything. A sketch counted both on four apps:

| App | Aggregates | Reached with no stop | Reached inside the module | Other modules' aggregates at its boundary |
|---|---|---|---|---|
| print farm | 3 | 1 to 2 | 1 to 2 | 0 |
| shop | 5 | 5, except one that no flow uses | 1 to 2 | 0 to 4 |
| social network | 8 | 4 to 5 | 1 to 3 | 1 to 3 |
| to-do | 11 | **11, from any of them** | 1 to 2 | 1 to 7 |

`--depth 1` goes one module further, and `--depth 2` two.

**At the boundary, anything can happen that the other module's rules allow.** The parts that belong to this module's
flows are exported as they are. Whatever else the other module does becomes one action of the environment:

```tla
\* Passes is outside this slice. Its other operations are replaced by: a pass changes to any state its rules allow.
\*   "a pass never has fewer than zero rides left"   proved
Passes_Pass_changes == \E id \in PassIds, any \in Passes_Pass_any : …
```

The comment gives each rule's level, because "what its rules allow" is a weaker promise when a rule is only searched.

**How code becomes TLA+.** The prover already follows guards, rules, `decide` and `evolve` with unknown values, and
writes what it finds for Z3 (RFC 0007). The export writes the same terms in TLA+.

| | Exported as |
|---|---|
| Fields, limits, statuses, inputs, refusal codes, parts of a flow | what is declared |
| A machine | the statuses each action is allowed from, and the one it leads to |
| Guards, invariants, effects | what the prover followed, one case for each path. The sentence is a comment above it. |
| An effect it can't follow | any value within the field's limits that keeps the rules, under `\* not followed: board.rb:12` |
| A guard it can't follow | `\* not followed`, and a condition that may be true or false. A person has to write it before the spec is of use. |
| An invariant it can't follow | left out, and listed at the top of the file |
| Reads, listings, answers, events | left out: they change no state |

In the four apps, the prover followed all 61 invariants, 110 guards and 103 effects that were tried, each in one status.
Seven of them split into more than 20 cases. **That is the export's weak side:** a long rule comes back as a list of
cases, correct and hard to read. A person rewrites it, and conformance says whether the new wording still means the
same.

**The values that TLC tries** are in the `.cfg`, and they are the ones that Pinky's search tries (RFC 0012). The limits
themselves stay in the `.tla`. Conformance reads only the `.tla`, so making TLC faster never weakens the promise.

**It writes a spec once, and never again.** If the file exists, the export stops with exit code 2. The next change edits
the file that is there. When that change touches an aggregate that the spec doesn't have yet, `--to FOLDER` writes the
export elsewhere, and a person copies in what is missing. It could have been a generated file that the person's spec
extends, written again at each change. But that file would follow the code: loosen a guard, export again, and the spec
has loosened with it. A ratchet can't be written by the thing it holds.

**Two properties hold for every export,** and Pinky's tests check them on its example apps:

1. **The round trip:** a module conforms to its own export.
2. **TLC agrees with the search:** when nothing in the slice was replaced or not followed, TLC with the same bounds
   finds a broken rule exactly when Pinky's search does.

When something was replaced, TLC may find a run that the whole app can't do. The comments say where to look, and
`--depth` brings in the real thing.

### Conformance

`pnk check` runs it for every module that has a spec. Three things have to hold. The next section says how they are
reported.

**1. Each operation does what its action says.** From every state that the module's rules allow, and with every input:

- where the action is allowed, the operation accepts, and the state after is one that the action allows;
- where it isn't, the operation refuses, with the code of the first condition that is false.

The prover shows this for all values, by running the operation and reading the action on the same unknowns. An operation
that it can't follow is compared by the search instead, and is then **searched**, not proved. Someone has to accept that
(see "The ratchet"). So is a flow, since Pinky has no proof of flows yet (RFC 0007). Its parts are compared one by one,
and proved.

**2. Each invariant of the spec follows from the module's own rules.** Pinky asks Z3 whether a state can satisfy all the
module's rules and break the spec's. This way the invariant is also enforced at runtime, because the module's rules are.
Its level is the lowest among the rules of that aggregate. The search also counts the states that break it. An invariant
about several aggregates can't be a module's rule (RFC 0004), so the search checks it.

**3. Nothing is on one side only.** Every action has its operation, and every operation or flow that writes a specified
aggregate has its action. Fields, limits, inputs and statuses are the same. A module may have more rules than its spec:
if one changes what a call does, the first point finds it.

**What the sketch found,** on the ferry's spec, after one change to the module:

| Change to the module | Pinky's search and proof, without the spec | Conformance |
|---|---|---|
| none | pass | the three operations are proved the same |
| the guard and its rule, both loosened by one | **pass** | the module accepts, and the spec refuses with `:full` |
| a constant behind the limits, from 500 to 600 | **pass** | the module accepts 501, and the spec refuses it |
| boarding also allowed after departure | **pass** | the module refuses with `:full`, and the spec with `:not_boarding` |
| an operation nobody asked for | **pass** | it isn't in the spec |
| a guard that refuses one too many | a finding | the module refuses, and the spec allows it |
| the wrong number added | a finding | `aboard` isn't what the spec says |
| the rule alone, loosened by one | a finding | the spec's invariant doesn't follow |

The first four mistakes are those that only a reviewer could catch until now.

### The progress report

`pnk check` prints it for each module that has a spec. This is the ferry's spec with `ChangeFerry`, and a module in the
middle of the work. An agent hasn't written `ChangeFerry` yet, and broke `Board` on the way:

```text
Conformance of Crossings to spec/Crossings.tla: 3 of 6 done, and 1 thing outside the spec

Open
  invariant  Sailing_1      316 of 1,256 states break it
             No more passengers are aboard than the ferry carries.
               1. Crossings.schedule(capacity: 1)
               2. Crossings.board(sailing_id: sailing, passengers: 2)
  action     Board          887 of 9,824 calls do something else
             The module accepts, and the spec refuses with :full.
               1. Crossings.schedule(capacity: 1)
               2. Crossings.board(sailing_id: sailing, passengers: 2)
  outside    Cancel         an operation that writes Sailing, and isn't in the spec

Not built yet
  action     ChangeFerry    no operation Crossings::ChangeFerry
             Staff put another ferry on the sailing.

Done
  invariant  Fields         the same fields, limits and statuses
  action     Schedule       proved
  action     Depart         proved

Not compared: what calls answer, reads, listings.
Next: make Crossings::Board refuse with :full when more passengers board than there are places.
```

**One row for each thing the spec asks for,** in two groups: its invariants and its actions. A third group, "outside",
holds what the module has and the spec doesn't: an operation or a flow that writes a specified aggregate, a field or a
status. It isn't part of the count.

| Status | An invariant | An action |
|---|---|---|
| **not built yet** | It reads a field or an aggregate that the module doesn't have. | Its operation or flow is missing, or a field or a refusal code that it names. |
| **open** | A reached state breaks it: how many, and the shortest run. Or none does, but no rule of the module promises it: the report shows a state that the module's rules allow and the spec doesn't. | A call does something else than the spec says: how many, the first one, and what differs. Or the prover can't follow it, and nobody has accepted that yet. |
| **done** | It holds, at the level shown: proved, or searched with its bounds. | The operation does what the action says, at the level shown. |

What is outside the spec is always **open**: take it out of the module, or add it to the spec.

- **Open comes first, then what isn't built, then what is done.** So the next thing to do is at the top, and the one
  `Next:` line names it. An open action comes before an open invariant there, because correcting a call usually corrects
  the state.
- **The counts are of what the search tried,** within its bounds. They help to see whether a change moved in the right
  direction. The status never rests on a count when there is a proof.
- **A run is one numbered call per line,** the shortest first found.
- **With `--json`,** each module has `spec`, `done`, `total` and `items`. An item has `group`, `name`, `meaning`,
  `status` (`not_built`, `open` or `done`), `level`, `broken`, `tried`, `run`, `reason` and `next`. The format is
  provisional (RFC 0008).

#### Which command fails, and when

| Command | 0 | 1 | 2 |
|---|---|---|---|
| **`pnk check`** | The module's own rules and guards pass, **however far the spec is built**. | A finding in the module itself, as today. | There is no answer: a spec that can't be read, or no Java. |
| **`pnk check --strict`** | Also, every row is done and nothing is outside the spec. | Also, something isn't done, or is outside. | The same |
| **`pnk diff BASE --ratchet`** | No row went backwards. | A row went backwards. | There is no answer: no such commit, or a contract file that can't be read. |

- **Progress is not a failure.** An agent runs `pnk check` many times on the way, and a half-built module can be merged.
- **`--strict` is for the end:** for an agent, when it says that it is done, and for an app, before it releases. Without
  that limit, a row could stay open forever. In the prototype, 32 of 39 planned rules still can't be evaluated, and one
  is broken by all 4,543 states that its search reached.
- **A module's own bugs still fail `pnk check`.** A spec takes nothing away from RFC 0007.

#### The ratchet

A pull request is checked with both commands:

```sh
bundle exec pnk check && bundle exec pnk diff origin/main --ratchet
```

The first writes each row's status to the contract file. The second compares it with the file at the commit where the
branch left `main`. So the ratchet has no state of its own to keep or to merge.

Before this change, `main` had 5 rows, all done. So the module above gives:

```text
Conformance of Crossings to spec/Crossings.tla: 3 of 6 done (-2 since origin/main)

Backwards
  invariant  Sailing_1      was proved, and is open
  action     Board          was proved, and is open
  outside    Cancel         new, and not in the spec
Next: make Crossings::Board refuse with :full when more passengers board than there are places.
```

`ChangeFerry` isn't listed: it is new, so it can't have gone backwards.

**A row goes backwards when:**

- it was done, and is now open or not built;
- it is still done, and its search covers less (RFC 0012);
- it is gone from the spec, and nobody retired it;
- the module gains something outside the spec. There was nothing there before, and that was a promise too.

A row that is new, or that wasn't done, can have any status. For each kind of change:

- **A new feature** adds rows. So its spec can be merged first, and the code can follow in several pull requests.
- **Extending a feature** changes a row that is done. The spec and the code change in the same pull request, so that
  `main` never does something else than its spec says.
- **A refactor** moves no row. If one goes backwards, the refactor changed what the app does. A new name for an
  operation, a field or a refusal code is a change to the spec, since callers see it: the old name is retired. Events,
  helpers and files can change freely.

#### Loosening it

**The way through is to change the spec,** where a reviewer reads it. A row whose text changed is listed as "the spec
changed", with its old and new text. Pinky doesn't judge whether the new one asks for less: a person does.

**To drop something, retire it.** Taking it out of the spec could be a slip, so the reason goes in `pinky.yml`:

```yaml
spec:
  Crossings:
    retire:
      ChangeFerry: "the company sold its second ferry"
    accept:
      Board: { level: searched, because: "the prover can't follow the fare table" }
```

- **`retire:` counts only in the change that adds it.** An old entry can't let the same name go a second time. An app
  may keep its entries as a record, or delete them.
- **`accept:` is for an operation that the prover can't follow.** A rule has `accept:` beside it (RFC 0008), and that
  goes on working. An operation has no such place. Without the line, the row is open. With it, the row is done, and
  reads "searched". A flow needs none, since that gap is Pinky's.
- **Both reasons are required,** and a mistake in either is exit code 2, as everywhere in `pinky.yml`.

#### What conformance can't see

- **A wrong spec.** TLC finds contradictions in it, and only a person knows what was meant.
- **What a call answers, reads and listings.** They change no state, so the spec doesn't have them. `pnk check` says so.
- **Whether the environment behaves as described.** If the spec says that a message comes at most twice, nothing checks
  the sender.
- **What must eventually happen, in the running app.** TLC shows it for the design, if the app keeps calling its
  operations.
- **That operations are atomic.** The spec says so, and the store promises it (RFC 0006).
- **Code written to fool Pinky.** Like the proof, it trusts that the app's code is pure (RFC 0007).
- **Who changed the spec.** An agent can edit it too. `pnk diff` shows it, and a repository can require a person's
  review for `spec/`.
- **Code outside the modules,** such as a web route, or an export in `lib/` that only calls reads. A feature made only
  of that has no rows.
- **A module without a spec.** There, a constant that changes under the same sentence still passes, as with `MAX_TEXT =
  280`, `HOTEND_CAP_C = 500` or `FREE_SHIPPING_FROM = 10`. See question 3.

### With `pnk check`, the contract file and `pnk diff`

| | With a spec |
|---|---|
| **`pnk check`** | Runs conformance after the search and the proof, and prints the progress report. |
| **The contract file** | Also records each row: its text in the spec, its status and its level, and what was skipped. Not the counts: they change with almost any edit. |
| **`pnk diff BASE`** | Lists the rows that changed, with those that went backwards as weakenings. Comments and layout in the spec don't count. With `--ratchet`, only those rows decide the exit code. |

**The spec is what people promised, and the contract is what Pinky found.** The contract file still describes every
module, with or without a spec. Without `--ratchet`, `pnk diff` stays what RFC 0008 made it.

### Counterexamples become tests

`pnk check` and `pnk tlc` print each counterexample as a test, ready to paste. This is the one that TLC found above:

```ruby
def test_change_ferry_is_refused_with_too_small
  Pinky.from_empty do
    sailing_id = Crossings.schedule(capacity: 2).value[:sailing_id]
    Crossings.board(sailing_id:, passengers: 2)
    answer = Crossings.change_ferry(sailing_id:, capacity: 1)

    assert_equal :too_small, answer.refusal&.code
  end
end
```

- **When the design is still wrong, nobody has decided the right answer yet.** The test then ends with a line for the
  person to fill in.
- **TLC gives the states of a run, and not the inputs.** Pinky finds them by trying the spec's actions between two
  states.
- **A step of the environment can't be called.** It is printed as a comment, and the test is marked incomplete.
- **An unconfirmed case** (RFC 0007) gives no test, since no run is known to lead there.

### Reading TLA+: SANY

| Parser | For | Against |
|---|---|---|
| **SANY**, the parser of TLC, through its XML output | The reference: Pinky and TLC can't read a file differently. Resolves names and definitions, and keeps labels. In the same 4.5 MB file as TLC. | Needs Java |
| Apalache, through its JSON | A documented format, made for tools | A download of 192 MB, and Java. It types the spec first, and may ask for annotations. |
| tree-sitter-tlaplus | No Java | Gives only the syntax: Pinky would have to resolve names and definitions |
| Our own | No Java | More to build and maintain. TLA+ gives meaning to indentation, and Pinky could read a file differently from TLC. |

**SANY, because it is the least to build, and TLC needs Java anyway.** That holds as long as TLC is what checks a spec.
The next section asks whether it should be. On the ferry's spec, it takes half a second.

**What an app needs:** Java 11 or later on each machine that runs `pnk check`, and only if the app has a spec. The new
library `pinky-tla` holds the export, the reader and conformance, with one version of `tla2tools.jar` inside. So
everyone reads and checks a spec with the same tools. TLC's licence is MIT, and the libraries inside its file come with
theirs. An app adds the library for development only.

**`pnk tlc [MODULE]`** runs that TLC on `spec/`, shows its output, and prints the tests. Exit code 0 when TLC finds
nothing, 1 when it does, 2 when it couldn't tell. Nobody has to use it: the files are plain TLA+, and the TLA+ tools for
editors open them too.

### With or without Java

**This is open, and Sophie decides (question 4).** The rest of this RFC describes option A. No Ruby gem checks a TLA+
spec: those that exist generate one, read its syntax, or process what TLC prints.

| | A. TLA+, checked by TLC | B. TLA+, read and checked by Pinky | C. A spec in Ruby, checked by Pinky's search |
|---|---|---|---|
| **An app installs** | Java 11 or later, on each machine that runs `pnk check` | nothing more | nothing more |
| **It gives up** | A setup of only Ruby | "Eventually", and speed. Whoever wants them can still run TLC on the same file. | TLA+: its books, its tools, and the specs written in the trials |
| **What a spec can say** | All of TLA+. Conformance reads a part of it. | That part, and rules about a step, such as "a deleted reply never changes" | What a module can say today. Rules about a step, or about several aggregates, would be new. |
| **Speed,** on the largest spec of the trials (4.1 million states) | 3 min 14 s, with 4 workers | 15 min 31 s, with 1. Paid when the spec changes, not at every `pnk check`. | Not measured |
| **To build** | The least: finding and running Java, and reading SANY's XML. The sketch's reader of that XML has 20 lines. | More: a reader and a checker, which the sketch does in 274 lines, tests that compare them with TLC, and `pnk tlc` as an option. | A way to write a spec apart from its module, those two new sorts of rule, and an export to Ruby |
| **Numbers** | Up to 32 bits. TLC stops with an error above that. | No limit | No limit |
| **The main risk** | People give up at the installation | Pinky reads a spec differently from TLC. It happened once in the sketch. | The spec and the code share too much |

**What was tried.** B was sketched, and run beside TLC on the ferry and on the five specs of the four leads. It reached
the same number of states on all six. Then thirteen variants were made, most with one guard taken out or changed, and
both gave the same verdict each time. **The third lead's spec first showed a mistake in the sketch:** it took an action
as possible where TLC rightly found it impossible, because two of its parts gave the same variable different values. It
is corrected, and the comparison with TLC is what found it. For conformance, it gave the same tree as SANY for the four
actions of the ferry, and the same answers for five versions of the module. C was tried on one small spec only. In all
three, once the module is built, Pinky's search also reports a guard of the module that never refuses.

**Would the mistakes from the trials still be found?**

| | A | B | C |
|---|---|---|---|
| **A guard that can never refuse** | **Not by TLC,** which found no error. Pinky would have to add it. | Yes, tried: the sketch counts which condition refuses | Yes, tried: Pinky's search already reports it |
| **A constant raised from 280 to 500** | Yes, by conformance: the number is in the spec | Yes, tried on the ferry's constant | Only if the spec writes the number itself. In Ruby, it could read the module's constant, and both would move together. |
| **An action that can never run** | Not unless asked: TLC says "no error", and its `-coverage` option lists the action. Pinky would run it that way. | Yes, tried | Yes: Pinky's search already reports a call that no run had accepted |
| **Tax on an order of 360.00 at 30%** | No: TLC stops, as the number passes 32 bits | Yes, tried, and at the largest price and rate too | Yes: Ruby's numbers have no limit |
| **An order that says it was refunded, when none of its payments was,** or the reverse | Yes, by TLC | Yes, tried | Not today. It is a rule about several aggregates. |
| **Answering a deleted reply,** once its guard is gone | Yes, in under a second | Yes, tried: in under a second | Not today. It is a rule about a step. On the module itself, Pinky's search ran for 493 seconds and didn't reach the case. |

**Two gaps are the same in all three:**

- **Conformance can't read a sum over several aggregates,** such as an order's payments added up. A and B check such a
  rule on the spec, and the report has to name it as not compared with the module.
- **A check only tries the values it is given.** With amounts of 1 and 2 cents and a shipping fee of 500, no order was
  ever paid, and a real rounding mistake passed. Better values find it, whatever does the checking.

**The maintainer recommends B.** It keeps TLA+, which was the choice, and removes the installation, which three of the
four leads said they would need. It also has no limit on numbers, which matters for amounts of money. Naming what never
ran or never refused isn't a reason to choose it, since A can be made to do that too. Four conditions come with it:

- **Anything the reader doesn't know is an error,** exit code 2, with its line. It never says "no error" about something
  it didn't read. One of the leads made this a condition. The sketch isn't strict enough: it accepts two mixes of
  operators without parentheses that SANY refuses.
- **Pinky's own tests compare it with SANY and TLC,** on every example and on the leads' specs. The mistake above shows
  why. So Java is needed where Pinky is built, and nowhere else.
- **"Eventually" is reported as not checked,** never as passed. TLC stays the way to check it. So `pnk tlc` stays too,
  as an option for whoever has Java, and as a second opinion on how Pinky read the spec.
- **Checking a spec is never a part of `pnk check`.** All four leads made this a condition. The result depends only on
  the spec, its values and Pinky's version, and not on the code. So a command of its own checks the spec, when one of
  those changes, and the contract file records the result with a fingerprint of all three. `pnk check` compares the
  fingerprint, which takes no time. When it differs, `pnk check` says that the spec changed since it was last checked,
  and how long that took. With `--strict`, that fails. Conformance depends on the code, so it runs every time, within a
  budget of its own like the search's. None of this is built or measured yet.

**What B costs is time, for Pinky and for whoever edits a spec.** It is one more checker to maintain, about five times
slower than TLC with 4 workers on a large spec. For a spec of 137,517 states, it took 24 seconds where TLC took 16, each
with one worker. If "eventually" or very large specs matter more than the installation, A is the better choice. With B,
the command that checks a spec needs a name, beside `pnk tlc`, and issues 3 and 4 would change.

### What people have to learn

TLA+ is hard to learn for most people, and this RFC asks them to. Three things make it smaller:

- **Nobody starts from an empty page** when the app exists. The export shows the person their own domain in TLA+.
- **The guide teaches only the part that Pinky reads,** on the ferry: a record, `'`, `EXCEPT`, labels, `\A` and `\E`,
  and how to read TLC's output. Then one page on the environment, and one on "eventually".
- **For the rest, it points elsewhere:** [Learn TLA+](https://learntla.com) by Hillel Wayne, and Lamport's [video
  course](https://lamport.azurewebsites.net/video/videos.html).

**TLC tries few values, and Pinky's proof tries all of them.** So a spec can pass TLC with a mistake in its arithmetic
that shows only at 10 units, or at a rounding. If the module does the same as such a spec, the mistake is found when
Pinky tries to prove the module's rules. TLC also stops with an error when a number passes 32 bits, which amounts in
cents times a tax rate do. The `.cfg` then needs smaller values.

### Agents

Pinky doesn't run agents. It gives one what it needs: the spec with its meanings, the guide, and the progress report.
**The report is the agent's list of tasks,** in order, and its `Next:` line is the first of them.

**Done means three things:** `pnk check --strict` exits with 0, `pnk diff origin/main --ratchet` does too, and the agent
didn't change `spec/`. For a refactor, `spec/` is the same before and after. If the spec can't be built as written, the
agent says so, and a person changes it.

## Implementation

In this order. Each is one issue for one person.

| # | Issue | Needs | In the minimum |
|---|---|---|---|
| 1 | **The slice:** what it holds, from the declarations, with its boundary and `--depth` | — | yes, without `--depth` |
| 2 | **The export:** from the prover's terms to TLA+, and the `.cfg` | 1 | yes |
| 3 | **`pinky-tla` and `pnk tlc`:** the jar, finding Java, exit codes | — | yes |
| 4 | **The reader:** from SANY's XML to plain data, and an error for anything outside the part it reads | 3 | yes |
| 5 | **Conformance of operations and invariants,** by proof, with the round trip as its test | 2, 4, #26 | yes |
| 6 | **Conformance of flows,** by the search, and of invariants about several aggregates | 5 | flows only |
| 7 | **The progress report** in `pnk check`, with the meanings and `--strict` | 5, #29 | yes |
| 8 | **The ratchet:** the rows in the contract file, `pnk diff --ratchet`, `retire:` and `accept:` | 7, #27 | yes |
| 9 | **Counterexamples as tests,** Pinky's first, then TLC's | 3, #29 | no |
| 10 | **The guide's chapter** | 2, 3, 7 | yes |

**The plan is all of it, in v0.1.0.** If the date has to hold, what isn't in the minimum moves to v0.2. The minimum
still covers the whole way of working, from the export to the ratchet.

**Two things the sketch taught, for whoever builds it.** Ruby's XML library, REXML, changes `Integer`, and the prover
then refuses to follow anything. So the XML has to be read in a process of its own. And one evaluator of TLA+
expressions is enough: given real values it serves the search, and given the prover's unknowns it serves the proof.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Checking what a running app stored against the spec: its states against the invariants, and its events against the actions | It needs a store on disk (RFC 0006). The prototype checked its planned rules on every stored state, and reported how many broke each one, with their ids and no values. |
| Starting a slice from one field or one status | A rule can tie any two fields of an aggregate, so leaving some out isn't safe without more work. |
| Outside systems in the module itself | Pinky has no concept for them. In the spec, they are the environment. |
| Proofs of flows | RFC 0007 leaves them for later. Conformance gains from them when they come. |

## Contract changes

All are *compatible*: nothing here is built or released.

- `pnk export tla AGGREGATE`, with `--depth` and `--to`: new — a spec can start from what exists.
- `pnk tlc [MODULE]`: new — everyone checks a design with the same TLC.
- `spec/<Module>.tla` and `.cfg`, the names that link them to a module, and the part of TLA+ that Pinky reads: new,
  public — people write them.
- `pnk check`: compares a module with its spec and prints the progress report — people and agents see what is left.
  `--strict`: new — it fails until all is done.
- `pnk diff`: takes `--ratchet` — what is done stays done.
- `pinky.yml`: takes `spec:`, with `retire:` and `accept:` — a reviewer sees what is dropped, or accepted at a lower
  level, and why.
- The contract file: records each row of the spec, with its status and level — `pnk diff` compares them.
- `pinky-tla`: a new library — an app without a spec needs neither it nor Java.

## Rule changes

None is removed or weakened. One is added: where a row of the spec is done, the module does what the spec says, at a
level that is always reported.

## Migration path

None is needed: a module without a spec is checked as before. To give one to an existing module, when a change first
touches it, export it, read it, and correct what isn't what you meant. The export passes conformance on the first day.

## Trial

Not started. While this RFC is discussed, the four apps try it by hand, on one slice and one new action. What they find
goes here before the RFC is accepted.

## Prior art

**The sketch.** It has 75 lines for the export, 20 to read SANY's XML and 89 for conformance, on Pinky at `5723913`,
with TLC and SANY 1.8.0. It covers one aggregate, whole numbers and operations, and nothing else: no flow, no text, no
slice of several aggregates, and of the report only its counts and runs. The scripts are in the pull request.

- **The round trip holds:** the three operations of the ferry are proved the same as their export, in 0.2 seconds.
- **TLC agrees with the search:** with one sailing, both reach 49 states. With two, the search reaches 941, and so does
  TLC when the ids are taken in order. With ids in any order, TLC reaches 989.
- **The other two kinds of change** were tried on the same module: the refactor and its slip, against the export made
  before it, and the extension.
- **Reading and checking TLA+ in Ruby** was a second sketch, on Ruby 3.4 without YJIT, on a machine in use. It takes 274
  lines, 110 of them for the reader. The last lead's specs used forms that it didn't know yet, such as `CASE`: it
  stopped with an error, and they were added. It knows nothing of "eventually", and can't read a text with an emoji yet.
  TLC's time on the largest spec is the one its author reported.
- **The report's numbers** come from a module with three planted mistakes. Its layout was written by hand, and so were
  its `Fields` row and its `Next:` line.
- **An invariant can hold everywhere and still be open.** With the ferry's rule loosened and its guard intact, no
  reached state breaks the spec's invariant. But the module's rules allow a sailing with 1 place and 2 aboard.
- **The forms not in the sketch** were written by hand and run through TLC: a flow as two actions joined, a part of
  another module, the environment, an effect not followed, texts, and "every sailing eventually departs".

The table of slices and the count of what the prover follows come from the four apps at `be98474` (print farm),
`95823e0` (shop), `331cfd9` (social network) and `587e471` (to-do).

**The prototype's visions** (`pinky-shop-sample` at `8759418`; read for reasons, no code taken).

- **Kept:** the three statuses, and a name reserved with its meaning (`vendor/pinky/lib/pinky/vision_report.rb`,
  `app/visions/coupons.rb`); the count of states that break a rule; `retire` with the ratchet; and a report that isn't a
  failure (`vendor/pinky-visions/README.md`).
- **Changed:** see the table under Motivation. The coupon rules that had to stay in a document are mentioned at the top
  of `app/visions/coupons.rb`, and the merge driver is in `.gitattributes`.
- **Changed:** `retire` took only a name. Here it needs a reason.
- **Learned:** a rule was promoted by writing it again as an invariant of the same name, and then taking it out of the
  vision, so that one copy was left (`app/sales/visions/fulfilment.rb`). Here the spec stays, since it is the promise.

**Tests that aren't expected to pass yet.**
[RSpec](https://rspec.info/features/3-13/rspec-core/pending-and-skipped-examples/pending-examples/) counts pending
examples apart, and they don't fail the run. [TAP](https://testanything.org/tap-version-14-specification.html) calls its
TODO tests an executable "things to do" list: a harness must not treat one that fails as a failure, and should list them
as work to do. Cucumber's
[`--strict`](https://github.com/cucumber/cucumber-ruby/blob/v9.2.0/lib/cucumber/cli/options.rb) fails a run that has
any.

**Ratchets.** [Spotless](https://github.com/diffplug/spotless/blob/main/plugin-gradle/README.md#ratchet) compares with a
branch and keeps no file of its own, as here. [Betterer](https://phenomnomnominal.github.io/betterer/docs/introduction)
keeps its last result in a checked-in file.

**Comparing code with a TLA+ specification:**

- **MongoDB** tried two ways (Davis, Hirschhorn and Schvimer, "eXtreme Modelling in Practice", PVLDB 13(9), 2020).
  Checking traces of the running server against a specification was impractical: the specification was too abstract for
  the code. Generating tests from a specification succeeded.
- **Microsoft's Confidential Consortium Framework** checks traces against TLA+ in its CI, and found six bugs before
  production (Howard, Kuppe, Ashton, Chamayou and Crooks, "Smart Casual Verification of the Confidential Consortium
  Framework", NSDI 2025).
- **Cirstea, Kuppe, Loillier and Merz,** "Validating Traces of Distributed Programs Against TLA+ Specifications" (SEFM
  2024), found differences between the two in every program they tried.
- **Azure Cosmos DB** has a small TLA+ specification of what its users can see (Hackett, Rowe and Kuppe, "Understanding
  Inconsistency in Azure Cosmos DB with TLA+", ICSE-SEIP 2023). It wasn't compared with the code: the authors call trace
  validation impractical at that size.

All of these sample runs of a program. Pinky can compare every value, because an operation is a small pure function, and
because the spec has the same grain as the module. The lesson from MongoDB is the reason for one action per operation.

**Apalache** checks TLA+ with Z3 (Konnov, Kukovec and Tran, "TLA+ Model Checking Made Symbolic", OOPSLA 2019). It could
check a spec for all values, where TLC tries a few. Nothing here prevents an app from using it.

**Specifications first, elsewhere:** in Event-B, a system is built by refining an abstract model step by step (Abrial,
*Modeling in Event-B*, 2010). For web APIs, [Schemathesis](https://schemathesis.readthedocs.io/en/stable/) generates
tests from an OpenAPI description and runs them against the service.

**TLA+ without Java:** [Spectacle](https://github.com/will62794/spectacle) runs TLA+ in the browser, with an interpreter
in JavaScript, to explore a spec by hand. [Quint](https://github.com/informalsystems/quint) is a language close to TLA+.
It tries random runs without Java, and calls Apalache or TLC to check them all.

**Counterexamples as tests:**
[Kani](https://model-checking.github.io/kani/reference/experimental/concrete-playback.html), a model checker for Rust,
prints a failed proof as a unit test.

**Slices:** Weiser, "Program Slicing" (IEEE TSE, 1984), keeps the statements that affect a chosen variable. Oda and
Araki, "Specification Slicing in Formal Methods of Software Development" (COMPSAC 1993), do so for a specification.

## Grounding

- **Lamport, *Specifying Systems*.** Specify the part most likely to have errors (§7.2), while the system is being
  designed (§7.7). Implementation is implication (§5.8). RFC 0007 departed from him by making the code the
  specification, and gave up exploring a design before it is written. **This RFC takes that back** for modules that have
  a spec. The price RFC 0007 avoided, a model that drifts from its code, is paid by conformance.
- **Abadi and Lamport, "The Existence of Refinement Mappings" (Theoretical Computer Science 82(2), 1991).** To show that
  a system implements a specification, map its states to the specification's, and show that each step is a step there.
  Here the mapping is by name, one to one. **Departure:** for them, a system that does less still implements its
  specification, as far as safety goes. Here, an operation that refuses what the spec allows is open, because a ferry
  that turns everyone away is no use.
- **Newcombe and others, "How Amazon Web Services Uses Formal Methods" (CACM 58(4), 2015),** read in the authors'
  version of 2014. An engineer added a feature to an existing specification, and the model checker found a subtle bug in
  the first design. That is steps 3 and 4. **Departure:** they check the design and not the code. Step 6 adds the code.
- **Meyer, "Applying 'Design by Contract'" (1992).** The spec is a contract that somebody else wrote. An implementation
  may not ask more of its caller, nor promise less.
- **Jackson, *Software Abstractions*, the small scope hypothesis.** It is why TLC with a few values is worth running.
- **Evans, *Domain-Driven Design*, bounded contexts.** A model is only consistent inside its boundary. So the slice
  stops there, and a spec covers one module.

## Alternatives

1. **Do nothing.** The rules stay in the code that they judge, and whoever changes one can change both.
2. **A spec in Pinky's own words,** with an export to TLA+. Easier to learn, and Pinky could prove it for all values.
   But it would be a new language with one tool. TLA+ has a reference, books, and a checker that already does time and
   messages. Sophie considered this one first, and chose TLA+. Option C under "With or without Java" is a form of it.
3. **Alloy.** Lighter, with a good way to show counterexamples. TLA+ fits better, because an action has the shape of an
   operation.
4. **A ratchet on the module's own rules,** the first draft of this RFC. A change that weakens a rule would have failed
   until it was recorded. It compares a module with its own past, so it misses what the leads found: a constant raised,
   or a guard and its rule loosened together. And it can't say anything about a module that isn't written.
5. **Check traces instead of proving.** It works for any code. But it sees only the runs that happened.
6. **Fail `pnk check` until the spec is all built.** One command fewer to know. But then nothing half built could be
   merged, and an agent would see the same exit code from its first line to its last.
7. **Generate the module from the spec.** `decide` and `evolve` could be, for simple actions. But names, messages,
   events and answers aren't in the spec, and generated code is one more thing to maintain.

## Unresolved questions

1. **Is a person's spec readable six months later?** The trials say how it reads, and which exported parts had to be
   rewritten.
2. **Is the report the list you would work from?** Is a row missing, or one that nobody would read?
3. **What about modules without a spec?** The contract could also record the constants that a rule reads, a machine's
   moves and the fields' limits, so that `pnk diff` shows them. The maintainer leans towards no: the answer to a rule
   that matters is a spec.
4. **With or without Java?** (A) TLA+ with TLC; (B) TLA+ that Pinky reads and checks itself; (C) a spec in Ruby. The
   maintainer recommends B. See "With or without Java".

## Discussion

### The first draft

The first draft (`9def329`) treated the module as the spec, and put the ratchet on `pnk diff`. **Sophie (decider)** then
made clear that people write the spec before any module exists. She chose TLA+ checked by TLC, asked that Pinky export
the part of an existing system that concerns a state, and put all of it in v0.1.0. The RFC was rewritten.

All four leads had approved the first draft, none of them as final. What they said still counts here:

- **chirp (lead)** changed a constant from 280 to 500 on its real app. No sentence and no rule changed, and every proof
  still passed. **printfarm (lead)** and **storefront (lead)** have the same case. This is now the main argument for
  conformance, which finds it: the number is in the spec. For modules without a spec it is a named gap, and question 3.
- **printfarm (lead)** wanted a machine that allows more to show, and widened limits too. Taken for modules with a spec:
  both are compared.
- **chirp (lead)** asked that the boundary say when another module's rules are only searched. Taken, in the export's
  comments.
- **storefront (lead)** and **printfarm (lead)** each had a search made smaller without anyone noticing. RFC 0008 and
  RFC 0012 already make that a weakening in `pnk diff`, and this doesn't change.
- **tickoff (lead)** asked where an app's known gaps are seen. In the spec: a gap that is known is either allowed by it
  or not.
- **Pending rules,** which tickoff, storefront and printfarm wanted, are now lines of the spec, reported as "not built
  yet" or "open".

### After the rewrite

**Sophie (decider)** likes the report on conformance, and asked that it be a section of its own. It is now "The progress
report". Before that, any difference failed `pnk check`, and a spec had to be merged with its module.

**Sophie (decider)** also found the text too focused on modules, when a change often happens inside existing ones.
Taken: the RFC now covers any change, and says what each step, the report and the ratchet do for a new feature, an
extension and a refactor. Trying the last two showed that a refactor can be proved to accept, refuse and store the same
as before, which the first text didn't say.

**tickoff (lead)** tried the first draft by hand, on an export of a project to a file. It has no state of its own and
lives in `lib/`, so neither a slice nor the ratchet says anything about it. Taken, under "What conformance can't see".
It also asked for a way to find which reads answer a field. That isn't in this RFC.

**Sophie (decider)** then asked whether a Ruby gem could replace TLC, since TLC brings Java. None can. The maintainer
first answered that doing without Java means doing without TLA+. That was wrong: a sketch in Ruby reads and checks the
specs of chirp, tickoff and storefront. "With or without Java" now compares three ways, and the choice is hers.

**The leads' picks on question 4: all four pick B.** They had accepted Java before B and C were in the RFC, so that
didn't count as a pick.

| Lead | Pick | Reason |
|---|---|---|
| **chirp** | **B** | The machine that checks its changes has no Java. |
| **printfarm** | **B** | The same. |
| **storefront** | **B** | Tax: TLC can't count high enough, so its real limits would never be tried. It asks that Pinky's tests compare the two checkers on real specs. |
| **tickoff** | **B** | The machine that checks its changes has no Java, and a beginner would have a second runtime to keep working. |

Two conditions come with these picks, and both are in the recommendation above:

- **A spec is only checked again when it changes** (all four; chirp raised it, and would rather have A without it).
- **B refuses, and never guesses** (tickoff), with `pnk tlc` kept as an option. The sketch doesn't meet this yet. It
  once took an impossible action as possible, which is corrected, and it still accepts two mixes of operators that SANY
  refuses.
