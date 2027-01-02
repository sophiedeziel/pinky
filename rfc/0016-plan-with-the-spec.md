# RFC 0016: The spec comes first: requirements, behaviour, conformance

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#134
- **Amends:** RFC 0007 (an app can have a specification apart from its code), RFC 0008 (two commands, three options, and
  what the contract file records), RFC 0012 (`pinky.yml` gains `ratchet:` and `defining:`), RFC 0013 (the folder
  `spec/`)
- **History:** draft 2026-12-28 · discussion 2026-12-28 (rewritten 2026-12-28, after Sophie settled what the spec is;
  revised 2026-12-28, after the trials, her decisions and her review; revised 2026-12-28, after her last answers and
  issues; revised 2026-12-28, after her second review; revised 2026-12-28, after her third review and the adversarial
  ones; revised 2026-12-28, after the leads' reviews; revised 2026-12-28, after Sophie chose one rule for how specs
  connect) · accepted 2026-12-28 (merged as PR #134) · corrected the next step for a build with no Git revision (PR
  #193) · amended 2026-12-29 by RFC 0022 (a constant's value is recorded only when the code writes it out) ·
  amended 2026-12-29 by RFC 0023 (`inputs:` under `ratchet:`) · corrected which flows a slice has (issue #186) ·
  corrected when an export needs Java (issue #186) · corrected what conformance can't see (issue #181) ·
  amended 2026-12-31 by RFC 0030 (fairness is only about a step that `Next` has, and a rule assumes nothing) ·
  amended 2027-01-01 by RFC 0033 (`--ratchet` also fails on a breaking change) ·
  amended 2027-01-01 by RFC 0035 (`pnk export tla` without a name exports every module) ·
  amended 2027-01-01 by RFC 0031 (no gem holds TLC, SANY or Java, and `--fetch-java` goes) ·
  amended 2027-01-01 by RFC 0036 (Pinky refuses modules that use each other, and a spec uses the spec of a module whose
  records it has) ·
  amended 2027-01-01 by RFC 0034 (a release's version names the build that checked a spec)

## Summary

Every change to an app starts from what the business needs, and not from the operation that someone thinks needs
changing. There are three layers: the **requirements**, the **behaviour**, and the **model** that Pinky derives from the
Ruby code. The first two are the spec, in TLA+. Pinky checks each layer against the next one.

**Defining the spec and implementing it are two separate changes, made by two different parties.** A person writes the
requirements, and approves every change to the spec first. An agent then writes the code, in new modules or in existing
ones, and it can't change the spec.

`pnk check` compares the code with the spec. That comparison is called **conformance**. During the work, it is a
progress report: what is done, what is open, and what isn't built yet. Once an item is done, it is a ratchet: `pnk diff
main --ratchet` fails when a change undoes it. The ratchet also holds the rules of modules that have no spec. A refactor
leaves the spec as it is. Most changes start from code that exists, so `pnk export tla` writes the first version of the
behaviour from it, for the state that the change touches and no more. TLC checks a spec, so an app that has one needs
Java for its checks, and for an export that connects a new spec to one that is there, but never in production. The core
of this is planned for v0.1.0. What can wait is listed under "Implementation".

## Motivation

Sophie: "Humans write the spec first, and agents write the code based on the spec using Pinky." And then: "use that spec
as a ratchet during the development".

Today, Pinky checks a module against the rules written in that same module. Whoever writes the code also writes the
rules, so six things are missing:

- **A change can't be checked before it is built.** One app planned a milestone by building a throwaway model of it on
  Pinky, measuring which rules were proved, and deleting the model.
- **Nothing outside the code says what it should do.** A guard and its rule, loosened together, pass every check. So
  does a constant that both of them read. Three of the four apps have such a constant: raise the limit on a post's
  length from 280 to 500, and the rule still says "at most 280 characters", and is still proved.
- **Whoever implements a change can also change what is asked.** It is like a test that is edited until it passes, when
  it was there to prevent a regression.
- **A change starts from an operation, and misses the others.** To keep a place for the crew, one changes `Board`, and
  forgets that a smaller ferry can take that place away.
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
| couldn't check a design before the code: until then, every rule read "can't be evaluated yet" | `pnk spec` checks the spec alone. |
| judged states, and never what an operation may do | Each operation is compared with its action. |
| judged only the states that a bounded search reached | An operation is proved for all values where the prover can follow it. A flow is searched. The level is reported. |
| kept its ratchet in a committed file, which needed a merge driver of its own | The ratchet compares with the base commit. |
| could stay open forever | `pnk check --strict` fails until everything is done. An app runs it before a release. |

## Design

### Three layers

| Layer | What it holds | Where | Who writes it |
|---|---|---|---|
| **Requirements** | What must always be true for the business, whatever the operations are | `spec/CrossingsRequirements.tla` | **Only a person** |
| **Behaviour** | The actions, the flows, what is refused, and the environment | `spec/Crossings.tla` | Exported at first, then kept by people. An agent may draft a change, and a person approves it. |
| **Model** | What the Ruby code really does | nowhere: Pinky derives it from the code each time | Nobody |

| Check | What it shows | Command |
|---|---|---|
| **Behaviour against requirements** | No run of the actions breaks a requirement. | `pnk spec` |
| **Model against behaviour** | Every step of the code is a step that the behaviour allows (conformance). | `pnk check` |
| **Model against requirements,** as well | The same requirements, on the code itself | `pnk check` |

If the first two held for all values, the third would follow from them. But `pnk spec` tries only a few values. So Pinky
also compares the requirements with the code, where it can.

**The requirements never say how.** They hold rules about a state, such as "the crew always has a place", and rules
about a step, such as "a sailing that has departed never changes". An action in that file is an error. Otherwise the
requirements would become a second implementation.

**Who wrote a line is a working rule.** Pinky can't tell whether a person or an agent typed a requirement. The approval
is what can be checked, and in v0.1.0 only by the app's own process (see "Defining and implementing are separate").

**What the export writes isn't a requirement.** It comes from the code, so it repeats the code's mistakes. The export
never writes the requirements file.

### The way of working

| Step | Who | With what |
|---|---|---|
| 1. **Write what the business needs** | a person | `spec/CrossingsRequirements.tla` |
| 2. Get the behaviour that exists around it, if there is none yet | Pinky | `pnk export tla Crossings::Sailing` |
| 3. See which actions break the requirement | Pinky | `pnk spec Crossings` |
| 4. Change the actions, or add some, until nothing does | a person, or an agent that drafts it | `spec/Crossings.tla` |
| 5. **Approve the spec, and merge it** | **a person** | the change itself, and what `pnk diff` says of it |
| 6. Change the code | an agent, never the one that drafted the change | the spec, and the progress report of `pnk check` |
| 7. Keep what is done, at every change | Pinky | `pnk diff main --ratchet` |

**The same steps serve every kind of change:**

| | In the spec | In the code | What the report shows |
|---|---|---|---|
| **A new feature** | New requirements, actions and fields, in the spec of an existing module or of a new one | New operations, often in existing modules | New rows, "not built yet" and then done. The rows that were done stay done. |
| **Extending a feature** | A requirement is added or changed, then every action that breaks it | Each operation behind those actions | Those rows are open until the code follows. |
| **A refactor** | **Nothing.** Only steps 6 and 7 apply. | Anything, as long as each call does the same | Every row stays done. |

- **A change across several modules** changes the spec of each. A flow is in the spec of the module that declares it.
- **A new module with nothing around it** has nothing to export, and its behaviour starts empty.

### Defining and implementing are separate

| A change that is | May change | Can't change |
|---|---|---|
| **defining** | all of `spec/`: requirements, actions, `Init`, `Environment`, and the values in the `.cfg`. All of `pinky.yml`. The protected files. | the app's code and its tests |
| **implementing** | the app's code and its tests: `app.rb`, `app/`, `lib/` and `test/` | everything above |

- **All of `spec/`,** because each part can loosen a check. A narrower environment, or smaller values, can make a spec
  pass just as a deleted rule does, and it looks like a way to make the check faster. `pnk diff` lists a change to
  `Init`, `Environment` or the `.cfg` apart, as "an assumption changed".
- **All of `pinky.yml`,** even a setting that makes a check stronger. One rule for the whole file is easier to enforce
  than one for each setting.
- **The protected files** are those that run the checks: the `Gemfile` and its lock, the `Rakefile`, `bin/` and
  `.github/`. An app adds its own, such as the tool that lands its changes:

  ```yaml
  defining:
    approvers: ["Marie, who runs the ferries"]
    protected: ["script/land"]
  ```

What Pinky writes itself, such as the contract files, can be in both. So can documents. **Every other file is on the
implementing side,** such as `web/` or `config.ru`, unless the app protects it.

**An upgrade of Pinky is a defining change,** since the `Gemfile` is protected. The code follows in a change of its own.
That works because a form is deprecated before it is removed (RFC 0001): the new version still loads the old code, as
long as the app doesn't skip the releases in between.

**Only a person writes the requirements.** They are few and short, and a wrong one is hard to notice later. **An agent
may draft the behaviour,** and a person approves it. It is never the agent that implements it. **"It can't be built as
written" is a result, and not a failure.** The implementing agent stops and says why. Someone else changes the spec, in
a change of its own.

**What Pinky enforces in v0.1.0:** `pnk diff BASE --ratchet` fails when one change touches both sides, and names the
files. It reads the protected files and the approvers from the base commit, so a change can't take itself off the list.
For a defining change, it prints what changed and who has to approve it.

**What Pinky can't verify in v0.1.0: that a person approved a defining change.** This is a gap, and it has a
consequence. An agent could make two changes in a row, first one to the spec and then one to the code, and both would
pass. So the app has to close it with a rule of its own: **something that the implementer can't change decides which
side a change is on, runs the checks, and holds a defining change until a person approves it.** Two ways to do it:

- **A tool that lands changes** without pull requests, which waits for a person when the change is a defining one.
- **A required review from code owners** on GitHub, with the agent on an account that isn't an owner and can't bypass
  the rule.

Giving the implementing agent `spec/` as read-only helps too. It stops a mistake early, and no more: an agent with a
shell may find a way around it. A signed approval closes the gap later (see "Later: a signed approval").

**The code is always judged by the spec at the base commit, never by the branch's own.** The contract file says which
spec its rows were compared with. For an implementing change, `pnk diff BASE --ratchet` reads the spec at `BASE`, and
counts the rows only if they were compared with that one. So a spec that was edited on the branch helps nobody, even if
the edit isn't noticed. The checks run on the change merged with `main`, so the spec is the latest one that was
approved.

**The price is a time in between.** When a feature is extended, `main` doesn't do what its spec says until the second
change is merged. The report shows that row as open, and `--strict` stops a release. **An open row isn't held by the
ratchet.** While `Board` waits for the crew's place, a change that drops another of its guards leaves the row open, as
before. The module's own rules still hold. The rest is seen when the row has to be done again, so the second change
should follow soon.

### A refactor

**A refactor is an implementing change that moves no row.** In v0.1.0, conformance and the ratchet hold it to the spec,
and to the module's own rules.

**That doesn't show that every call does the same as before.** A spec can leave a choice open, such as "any fare up to
10". Two modules that charge different fares both conform to it, and a refactor could turn one into the other. Only the
app's tests can notice, as today.

**After v0.1.0, `pnk diff BASE --refactor`** compares the new code with the model of the code at `BASE`, and needs no
spec. Each call has to accept or refuse the same, with the same code, leave the same state, and give the same answer.

| Exit code | What it means |
|---|---|
| **0** | Every call is shown to do the same: proved, or every possible call was compared. |
| **1** | A call does something else. It is shown. |
| **2** | It can't tell. That includes a search that found no difference, with the values it tried. |

**A search that finds nothing is never "the same".** One flow stores the units that it is given. Another does the same,
except that it stores 9 when it is given 10. On the values that the search tries for 1 to 20, which are 1, 2, 19 and 20,
they agree. That is exit code 2. Comparing 10 as well gives exit code 1. Flows are only searched, so a refactor of a
flow gives exit code 2, and a person looks at it.

### New names

| Name | Meaning | Source |
|---|---|---|
| **spec** | What the app must do, written in TLA+: the requirements and the behaviour. | Lamport's word, shortened |
| **requirements**, **behaviour** | What must be true for the business, and the actions that keep it true. | "Requirement" is the usual word. TLA+ calls a run of a system a behaviour. |
| **model** | What the code does, as Pinky derives it. | The usual word in model checking |
| **action** | One operation or flow in the spec: when it is allowed, and what it changes. | TLA+ |
| **slice** | The part of an app that concerns one state: what writes it, the rules about it, and what those writers need. | Program slicing (Weiser), and slicing of formal specifications (Oda and Araki) |
| **conformance** | That the code does what its spec says. | The usual word for an implementation against a specification. Each operation *refines* its action (Abadi and Lamport). |
| **progress report** | What `pnk check` prints about a module that has a spec: one row for each thing the spec asks for. | Plain words |
| **not built yet**, **open**, **done** | The three statuses of a row. | The prototype's visions, in plain words |
| **defining change**, **implementing change** | A change to what is asked, and a change to the code that does it. | Plain words |
| **`pnk spec`** | Checks a spec, before or after its code exists. | Plain words |
| **`--ratchet`** | The option of `pnk diff` that fails when something goes backwards. | "Ratchet" is an established name in development tools, such as Spotless's `ratchetFrom 'origin/main'`. |
| **`--refactor`** | After v0.1.0: the option of `pnk diff` that says whether every call still does the same. | Fowler: a change that keeps the observable behaviour |
| **`--strict`** | The option of `pnk check` that fails until every row is done. | Cucumber's `--strict` |
| **`ratchet:`** | The part of `pinky.yml` that says what may go backwards, and why. | After the option |
| **`defining:`** | The part of `pinky.yml` that says who approves a defining change, and which other files are on that side. | After the kind of change |
| **not compared** | Said of a part of the spec that Pinky checks in the design, and not against the code. A person approved it, with a reason. | Plain words |
| **`retire:`** | In it: drops something on purpose, with a reason. | The prototype's visions |
| **environment** | What happens outside the module: other modules, outside systems, time. | TLA+ |

The first draft said "footprint", a term of separation logic for the state that one program accesses. "Slice" is closer:
it is cut out of a larger description, and it can be checked alone.

### An example, from start to end

**A new feature, in a module that exists.** The ferry company wants to replace the ferry of a sailing while people
board. What it needs is already a rule: no more passengers are aboard than the ferry carries. Step 2 writes this file.
It is shortened here. `Depart` has the same shape as `Board`. `Schedule` creates, which "The numbers allowed, compared
and tried" shows.

```tla
---- MODULE Crossings ----
EXTENDS Integers, TLC
CONSTANTS SailingIds, SailingIds_elsewhere, Board_passengers
ASSUME SailingIds \cap SailingIds_elsewhere = {}
ASSUME Board_passengers \subseteq Int
VARIABLE sailing

Sailing == [capacity: 1..500, aboard: Nat, status: {"boarding", "departed"}]

SailingIds_given == DOMAIN sailing \cup SailingIds_elsewhere

Init == sailing = <<>>

Board(sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..500
  /\ not_found:: sailing_id \in DOMAIN sailing
  /\ not_boarding:: sailing[sailing_id].status \in {"boarding"}
  \* everyone boarding has a place
  /\ full:: sailing[sailing_id].capacity - sailing[sailing_id].aboard >= passengers
  /\ sailing' = [sailing EXCEPT ![sailing_id].aboard = sailing[sailing_id].aboard + passengers]

Operations ==
  \/ \E sailing_id \in SailingIds_given, passengers \in Board_passengers : Board(sailing_id, passengers)
Environment == FALSE
Next == Operations \/ Environment

Fields == \A sailing_id \in DOMAIN sailing : sailing[sailing_id] \in Sailing
\* no more passengers are aboard than the ferry carries
Sailing_1 == \A sailing_id \in DOMAIN sailing : sailing[sailing_id].capacity >= sailing[sailing_id].aboard
====
```

**`Board_passengers` is the numbers that TLC tries, and not the numbers that are allowed.** The allowed ones are in the
condition `invalid_input`, and nowhere else. The `.cfg` tries some on both sides of each limit:

```text
Board_passengers = {0, 1, 2, 500, 501}
```

So TLC sees that 0 and 501 are refused. See "The numbers allowed, compared and tried".

In step 4, someone adds one action, its line in `Operations`, and the constant `ChangeFerry_capacity`:

```tla
ChangeFerry(sailing_id, capacity) ==
  /\ invalid_input:: capacity \in 1..500
  /\ not_found:: sailing_id \in DOMAIN sailing
  /\ not_boarding:: sailing[sailing_id].status = "boarding"
  /\ sailing' = [sailing EXCEPT ![sailing_id].capacity = capacity]
```

`pnk spec` finds the design mistake, with no Ruby written:

```text
Sailing_1 is broken: no more passengers are aboard than the ferry carries.
  1. Schedule      s1: capacity 2, aboard 0, boarding
  2. Board         s1: capacity 2, aboard 2, boarding
  3. ChangeFerry   s1: capacity 1, aboard 2, boarding
Next: change ChangeFerry so that it refuses this, or change Sailing_1.
```

The new ferry can be too small for those already aboard. The person decides that this is refused, and adds one line.
`pnk spec` then finds nothing:

```tla
  /\ too_small:: sailing[sailing_id].aboard <= capacity
```

A person approves the spec, and it is merged. In step 6, an agent writes `ChangeFerry` in Ruby. Its event is left out
here, and so are the event's lines in the `evolve` and the machine of `Sailing`:

```ruby
class ChangeFerry < Pinky::Operation
  changes Sailing
  emits FerryChanged
  input { field :capacity, Integer, min: 1, max: 500 }

  requires("the new ferry holds everyone aboard", refusal: :too_small) { |sailing, input| sailing.aboard <= input.capacity }
  ensures("nobody aboard loses their place", refusal: :too_small) { |_before, after, _input| after.aboard <= after.capacity }

  def decide(_sailing, input) = [FerryChanged.new(capacity: input.capacity)]
end
```

If its guard says `<` where the spec says `<=`, the report says so:

```text
change_ferry: the module refuses with :too_small, and the spec allows it
  from a sailing that is boarding, with capacity 1 and 1 aboard, given capacity: 1
```

**The design is corrected and approved before any Ruby is written,** and the code is then compared with it. The feature
above, in order. On 2026-12-29, neither `pnk spec` nor the comparison in `pnk check` is built yet:

```mermaid
sequenceDiagram
  actor Person
  actor Agent
  participant Pnk as pnk
  participant TLC
  Person->>Pnk: pnk spec Crossings, with ChangeFerry added
  Pnk->>TLC: play every run, within the values of the .cfg, the shortest first
  TLC-->>Pnk: Schedule, Board, ChangeFerry breaks Sailing_1
  Pnk-->>Person: that run. Exit code 1
  Person->>Pnk: pnk spec Crossings, with the line too_small
  Pnk-->>Person: no rule is broken. Exit code 0
  Note over Person,Agent: The person approves the spec, and it is merged.<br/>Then an agent writes the code.
  Agent->>Pnk: pnk check, with ChangeFerry in Ruby
  Pnk-->>Agent: the module refuses with :too_small, and the spec allows it
  Agent->>Pnk: pnk check, with the guard corrected
  Pnk-->>Agent: the row ChangeFerry is done
```

**Extending a feature, from the requirement.** Later, the crew needs one place on each ferry. It is tempting to change
`Board`. The person writes what is needed instead, and names no operation:

```tla
---- MODULE CrossingsRequirements ----
EXTENDS Integers
VARIABLE sailing
\* The crew always has one place.
CrewSeat == \A id \in DOMAIN sailing : sailing[id].aboard + 1 <= sailing[id].capacity
\* A sailing that has departed never changes.
DepartedIsFinal ==
  [][\A id \in DOMAIN sailing : sailing[id].status = "departed" => sailing'[id] = sailing[id]]_sailing
====
```

`pnk spec` first shows that `Board` breaks it. Once `Board` keeps a place free, it shows another action that nobody had
thought of:

```text
CrewSeat is broken: the crew always has one place.
  1. Schedule      s1: capacity 2, aboard 0, boarding
  2. Board         s1: capacity 2, aboard 1, boarding
  3. ChangeFerry   s1: capacity 1, aboard 1, boarding
Next: change ChangeFerry so that it refuses this, or change CrewSeat.
```

With both corrected, nothing breaks it. **Had only `Board` been changed, with no requirement written, every check would
have passed.** Once the spec is approved and merged, the rows `Board` and `ChangeFerry` are open, and an implementing
change follows.

**The two guards aren't enough in Ruby.** Pinky's search also asks that a refusal protects a rule with the same code
(RFC 0007). With only the guards changed, it reports two refusals that no rule explains: `Schedule(1)` then `Board(1)`,
and `Schedule(2)`, `Board(1)` then `ChangeFerry(1)`. So the same change adds two rules, and the old ones stay:

```ruby
# in Sailing
invariant("the crew has a place", refusal: :full) { |sailing| sailing.aboard + 1 <= sailing.capacity }
# in ChangeFerry
ensures("the crew keeps its place", refusal: :too_small) { |_before, after, _input| after.aboard + 1 <= after.capacity }
```

**A refactor:** the event of boarding now records the new total instead of the number who boarded, and the guard and the
rule share one method. The spec doesn't change. The code before it conformed to this spec, and so does the new code:
every operation is proved to do what its action says. With a slip in the shared method, `<` for `<=`, `Board` refuses a
call that the spec allows.

Each of these was tried on this example, with TLC and a sketch. See Prior art.

### Where the spec lives

- **`spec/CrossingsRequirements.tla`** holds the requirements. `spec/Crossings.tla` uses them, with `INSTANCE
  CrossingsRequirements`. A requirement that `pnk spec` isn't told to check is an error.
- **`spec/Crossings.tla`** holds the behaviour, with the values to try beside it in `spec/Crossings.cfg`, TLC's own
  format. TLA+ requires the file to have its module's name. A nested module, `Harbour::Crossings`, is
  `spec/Harbour_Crossings.tla`.
- **One pair of files for one Pinky module.** With one per feature, two files could describe the same state, and
  disagree.
- **It may cover only some of the module's aggregates.** The spec answers for each aggregate that it has a variable for.
  Everything that writes one of those has to be in it. `pnk check` lists the aggregates and the modules that have no
  spec, and doesn't fail for them. So an app can start with its riskiest state, and add others when a change touches
  them. The report says which aggregates the spec answers for. What writes only the others isn't "outside".
- **`Pinky.load_app` never reads `spec/`,** and production doesn't need it.

### The part of TLA+ that Pinky reads

TLA+ can say far more than a Pinky module can do. Pinky reads this much:

| In the spec | In Pinky |
|---|---|
| A variable, such as `sailing`: a function from ids to records | The aggregate `Sailing` |
| The set of records `Sailing`, with a set for each field | The fields, their types and limits, and the statuses |
| `Board(sailing_id, passengers)` | The operation `Board`, its id and its inputs |
| A constant `Board_passengers`, with its `ASSUME` | The input `passengers`, and its type |
| A condition with a label, `full:: …` | When the call is refused, and with which code. The first one that is false gives the code. |
| `sailing' = …` | The state after `decide` and `evolve` |
| `Board_allowed(before, …)` and `Board_after(before, …)` | A part of a flow: when it is allowed, and the state after it (see "Flows") |
| `Lookup_rate(before, …)` | What a part answers, when a later part uses it |
| `Board_ensures(before, after, …)` | A postcondition |
| `\A sailing_id \in DOMAIN sailing : …` | An invariant |
| `Passes!UseRides_after(…)` | A part from another module, from that module's own spec |

**Inside them:** whole numbers with `+ - * \div %`, comparisons, `/\ \/ ~ =>`, `\A` and `\E`, `IF`, `CASE`, `LET`, `\in`
with a range or a listed set, records, `DOMAIN`, `\`, `SUBSET`, `\cup`, `\cap`, `\subseteq`, `\notin`, `@@` and `:>`,
functions such as `[ids -> …]`, `EXCEPT` and `@`, `UNCHANGED`, texts compared with `=`, `Len`, `Blank`, `Sum`, `Count`,
`TRUE`, `FALSE` and `<<>>`, and definitions made of these. Around them: `EXTENDS`, `CONSTANTS`, `VARIABLES`, `ASSUME`,
`INSTANCE … WITH`, and for rules, `[][…]_vars`, `<>`, `[]<>`, `<>[]`, `~>` and fairness (RFC 0030). A set of yes-or-no values, such as the materials that
a printer takes, is written as a number, and read with `\div` and `%`.

**`\div` and `%` need a divisor above 0.** With one below 0, Ruby answers and TLC stops: `5 % -2` is -1 in Ruby, and an
error in TLC. So conformance asks, for every value, whether the divisor is above 0 wherever the spec divides. If it may
not be, the row is open and shows the value. It is never "proved" by giving the spec Ruby's meaning. For code that
divides by a negative number, the export writes the same result with a positive divisor, as the prover does.

**`Sum` and `Count` come with Pinky,** for rules such as "every cent that an order says it was paid is on one of its
payments". TLA+ needs a recursive definition for them, which is hard to write and to read.

**`Blank(text)` comes with Pinky,** because TLA+ can't say "nothing but spaces" in a short way. It means the same in the
spec, in the prover and in Ruby. Issue #135 decides which characters count.

**`Len` is only for texts that TLC and Ruby count alike.** TLC counts two for most emoji, and Ruby one. So a rule such
as "at least two characters" passes for "🚢" in TLC, and is broken in Ruby. `pnk spec` stops with exit code 2 when a text
in the spec or the `.cfg` has such a character (above U+FFFF), and names it. The export never picks one. The code is
still compared with Ruby's count, for every text.

**A label is standard TLA+** (Lamport, *TLA+ Version 2: A Preliminary Guide*, §6.1). Two in one action can't share a
name, so a second guard with the same code is written `full__2::`.

**Names link the two, and nothing else does.** `sailing` is `Sailing`, `ChangeFerry` is `ChangeFerry`, a field is the
field of that name. What belongs to another module carries its name: `Passes!UseRides_after`, `passes_pass`. A mapping
in a file could link any names, but it would be one more thing to read and to get wrong. The export writes these names,
and an agent that starts from a spec takes them from there.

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

#### The numbers allowed, compared and tried

Three sets of values are easy to mix up. Each one has its own place:

| | For `passengers` | Where it is |
|---|---|---|
| **What can be asked:** every value of the input's type | every whole number | `ASSUME Board_passengers \subseteq Int`. For a text, it is `STRING`. Anything narrower, such as `Nat`, is exit code 2. |
| **What is allowed** | 1 to 500 | the condition `invalid_input:: passengers \in 1..500` |
| **What TLC tries** | 0, 1, 2, 500 and 501 | the constant `Board_passengers`, in the `.cfg` |

- **Conformance compares every value that can be asked.** In `Operations`, it reads `passengers \in Board_passengers` as
  "any whole number", and never looks at the `.cfg`. So fewer values to try never weaken the promise. A limit that is
  off by one in the code is found: when the code allows 501, it answers `:full` where the spec says `:invalid_input`.
- **A flow is only searched, so its limits are compared apart.** The limits of its input are declared in Ruby, on its
  parts. Pinky compares them with the flow's `invalid_input` conditions, for every number, and runs nothing. The search
  also tries a value past each limit, of the code and of the spec. Without this, a flow that allows 10 units would agree
  with a spec that allows 11: the search of today tries 1, 2, 9 and 10.
- **TLC tries the values of the `.cfg`,** and they should go past each limit. In a set of 1 to 500, no call would ever
  be refused as `:invalid_input`, and nobody would notice.
- **A branch can't narrow an input.** `passengers \in 1..500` in `Operations`, a fixed value, or one value for two
  inputs, is exit code 2, with the line. What isn't allowed has to be refused by a condition with a label.
- **TLC's `.cfg` can't hold a negative number.** For a limit of 0, the values are a definition in the `.tla`,
  `Board_passengers_tried == {-1, 0, 1}`, and the `.cfg` says `Board_passengers <- Board_passengers_tried`.
- **Ids are different, since the store makes them.** A caller can give an id that exists, or one from another store. It
  can't give one that this store hasn't made yet. So there are two sets, with nothing in common: `SailingIds`, which
  this store makes, and `SailingIds_elsewhere`. A branch takes the caller's id from `SailingIds_given`, which is those
  that exist and those from elsewhere. The latter are refused with `:not_found`. Conformance takes any id that a caller
  can give, and TLC a few.
- **This matters when a call creates and takes an id too.** A flow creates a node under a parent that the caller names.
  If the parent could be any id, TLC would find a node that is its own parent, which no app can do.
- **An operation that creates takes an id that isn't used yet.** The caller doesn't give it, so nothing is refused:

  ```tla
  \/ \E sailing_id \in SailingIds \ DOMAIN sailing, capacity \in Schedule_capacity : Schedule(sailing_id, capacity)
  ```

  `\ DOMAIN sailing` is the one narrowing that a branch may have, and an operation that creates must have it. A flow
  that creates two takes two different ids: `second_id \in (SailingIds \ DOMAIN sailing) \ {first_id}`. Conformance
  gives the new record the id that the code made.
- **A call with a missing input, or one of another type,** isn't in the spec. When a call asks for a sailing's id, a
  pass's id is another type.
- **A plain id can be of any kind,** since `field :target, Pinky::Id` takes them all. "Plain ids", below, has the rule.

**Plain ids have one rule, in three parts.** Take a bookmark on a sailing or on a pass, with `field :target, Pinky::Id`:

```tla
AnyId == SailingIds \cup SailingIds_elsewhere \cup PassIds \cup PassIds_elsewhere \cup OtherKinds
AnyId_given == SailingIds_given \cup PassIds_given \cup OtherKinds
```

1. **No two sets share an id.** That goes for the two sets of every aggregate in the spec, those of the specs that it
   uses, and `OtherKinds`, which has a few ids of kinds that the spec doesn't have. The export writes an `ASSUME` for
   it.
2. **A field with a plain id takes `AnyId`,** and an input with a plain id takes `AnyId_given`. An input that a part
   needs as its own id isn't plain: the flow asks for that kind.
3. **A part that gets its own id from an earlier part checks the kind first,** `invalid_input:: sailing_id \in
   SailingIds \cup SailingIds_elsewhere`, and then `not_found:: sailing_id \in DOMAIN before`. That is what Pinky
   answers when a flow follows a bookmark on a pass.

- **The field takes every kind because a flow can store first and check after.** A reply is stored, and only then does a
  part look for its post. In between, the reply may name anything, and the app is correct. With fewer ids in the field,
  the check on calls would report it. That the post exists is a rule of its own, and it is still found broken when the
  flow forgets the check.
- **It costs states.** On a reduced spec of one app's payments, one id from elsewhere and one of another kind take TLC
  from 367,350 to 995,382 states generated, even though every later part checks the id. In a small model of replies, it
  generates 1,689 either way.


#### A call and a step

**A step is a change that was stored. A call is everything that led to it, or to a refusal.** Pinky sees calls. TLA+
sees steps, and has no word for the rest. So some mistakes are visible in Ruby and not in a spec that is only made of
steps:

| What happens in a call | In a spec made of steps |
|---|---|
| A part of a flow breaks a rule, and a later part refuses | nothing: the whole step is gone |
| A call is accepted and changes nothing | the same as no call. `[][…]_sailing` lets it pass. |
| A call is refused | nothing. Conformance compares each refusal and its code (see "Conformance"). |

**So `pnk spec` checks calls too, apart from the steps.** From every state that it reaches, it tries every call of
`Operations`. It follows the parts of a flow in order. As soon as a part is allowed, it checks the state after it,
before it looks at the next part: the invariants of that aggregate, and the part's `_ensures`. The flow's own `_ensures`
comes after the last part.

**Every operation and flow of another module is checked the same way,** wherever it is written, also one of a single
step. In a shop, only flows of `Sales` capture a payment. The spec of `Payments` has them in its environment. An order
of 1 has a payment authorized for 3. `Pay(2)` wrongly captures 3, and then the order refuses with `:overpaid`. Checking
only `Operations` finds nothing, and checking the parts of `Pay` finds that `Capture_ensures` is broken. It is checked
with the states and the values of this spec. Checking `Payments` alone isn't enough, since its own `.cfg` may try fewer
values. **An action such as `Neighbours_change` stands for calls that the spec doesn't describe,** so there is nothing
to check in it. The report names it, and says that the calls behind it aren't checked on the design.

In a shop, `Checkout(2)` wrongly stores 3 units, and then a check on the shipping refuses more than 2. `Checkout(1)`
works, so the action did run. For this flow, the check is:

```tla
\A order_id \in OrderIds \ DOMAIN order, units \in Checkout_units :
  LET order_1 == Place_after(order, order_id, units)
  IN (units \in 1..10 /\ Place_allowed(order, order_id, units)) => Place_ensures(order, order_1, order_id, units)
```

The flow's own input is judged first, so a call with 11 units isn't blamed for what it would store. The check on the
shipping isn't in it, since it comes later. TLC finds the 3 this way, and doesn't when it looks at steps only. It also
finds a deposit that leaves the balance as it was.

- **Pinky writes these checks itself, each time that `pnk spec` runs,** from the actions and the `_ensures` in the spec.
  Nobody has to write them, or to change them with a flow.
- **A requirement is about what is stored.** So it is checked on states and steps, and never between two parts: nobody
  can see that state. "A deposit raises the balance" is about a call, so it is written as `Deposit_ensures`, in the
  behaviour. A person can add one that the code doesn't have. Conformance then checks it on the code too (see
  "Conformance").
- **With a bound on steps,** a call is only tried where one more step is within the bound.
- **A bound that is too small finds nothing, and looks the same as a good spec.** On one app's spec, 5 steps missed two
  planted mistakes, and 9 found both. So the bound should be at least the longest run that the requirements speak of,
  such as sign up twice, post, block and reply. To check it, break one guard on purpose and see that it is found. `pnk
  spec` always prints the bound with its result.

#### Flows

**A flow isn't its parts joined with `/\`.** In Pinky, each part sees what the parts before it did, and one refusal
undoes them all. In TLA+, `Board(3) /\ Board(3)` reads the same first state twice: on a ferry with five places, both are
allowed, and three passengers are aboard after it. Pinky refuses the second group, and nobody is aboard.

So an operation that is a part of a flow is written as two definitions, which take the state that they start from:

```tla
Board_allowed(before, sailing_id, passengers) ==
  /\ not_found:: sailing_id \in DOMAIN before
  /\ not_boarding:: before[sailing_id].status \in {"boarding"}
  /\ full:: before[sailing_id].capacity - before[sailing_id].aboard >= passengers
Board_after(before, sailing_id, passengers) == [before EXCEPT ![sailing_id].aboard = @ + passengers]

BoardTwice(sailing_id, first, second) ==
  LET sailing_1 == Board_after(sailing, sailing_id, first)
      sailing_2 == Board_after(sailing_1, sailing_id, second)
  IN /\ invalid_input:: first \in 1..500
     /\ invalid_input__2:: second \in 1..500
     /\ Board_allowed(sailing, sailing_id, first)
     /\ Board_allowed(sailing_1, sailing_id, second)
     /\ sailing' = sailing_2
     /\ UNCHANGED passes_pass
```

- **Each part starts from the state that the one before it left:** `sailing`, then `sailing_1`. That is also how one
  part's value reaches the next.
- **All the conditions have to hold, or nothing happens.** So a refusal undoes everything. The first one that is false
  gives the code.
- **What the caller gives is checked first,** as Pinky does it. So the flow's own `invalid_input` conditions come before
  its parts.
- **What an earlier part answered is checked by the part that takes it,** as the first condition of its `_allowed`. Take
  a closed quote that has a rate out of limits. Pinky refuses with `:closed`, because the part that looks at the quote
  comes first. With all input checked at the start, the spec would say `:invalid_input`.
- **A read can be a part,** such as a check that a pass is active. It has its `_allowed`, and no `_after`.
- **An answer that a later part uses has a definition of its own,** because it decides what is stored. It is taken where
  the part produces it, from the state at that point. It has the part's own name for the answer, and the flow renames it
  in its `LET`:

  ```tla
  Lookup_rate(before, quote_id) == before[quote_id].rate
  …
    LET quoted_rate == Lookup_rate(quote, quote_id)
    IN …
       /\ order' = Place_after(order, order_id, units, quoted_rate)
  ```

  So a flow can use one operation twice: `blocker_handle == CheckAccount_handle(account, blocker_id)`, and
  `blockee_handle == CheckAccount_handle(account, blockee_id)`. The names are those of the flow's own renames in Ruby.

  If the code later answers `rate + 1`, the read is allowed in the same cases and changes nothing, and yet the order
  stores 8 for 7. Comparing this definition finds it. When Pinky can't follow the value, the flow's row says so. It is
  never turned into an input from the caller.

  Most often the answer is a plain field, and it still decides a lot. In a to-do app, a member adds a task, and the
  caller never says to which project. It comes from what the first part answers about the membership. That part changes
  its aggregate, so it answers with a field of its event, and not of the state after it. `decide` made that event from
  the state that the part was given, and so does the definition.
- **Every action says what happens to every variable,** with `UNCHANGED` for the rest. The two definitions of a part
  never do, so they fit in any flow.

**A flow across two modules is in the spec of the module that declares it.** That spec uses the other one, and nothing
is copied:

```tla
CONSTANTS Passes_PassIds, Passes_PassIds_elsewhere, Passes_UseRides_rides
Passes == INSTANCE Passes WITH pass <- passes_pass, PassIds <- Passes_PassIds,
            PassIds_elsewhere <- Passes_PassIds_elsewhere, UseRides_rides <- Passes_UseRides_rides
…
     /\ Passes!UseRides_allowed(passes_pass, pass_id, passengers)
     /\ passes_pass' = Passes!UseRides_after(passes_pass, pass_id, passengers)
```

**Pinky works out how the specs connect,** also when one uses another that uses a third. There is one rule: **the spec
that is checked has one variable for each aggregate, and each operation and flow that changes its records once, whole,
with its own ids.** A flow that also changes records this spec doesn't have is there with its parts that touch the
records it has. What the other parts would answer or refuse is left open: an answer can be any value the input allows,
and no refusal is assumed. So a rule can look broken here when the whole flow would refuse. The report names the flow,
and a spec that has all its records checks it whole.

- **The export writes the lines that connect them,** such as `INSTANCE … WITH` above. `pnk spec` compares them with what
  it works out, and a difference is exit code 2, with what it expected.
- **Pinky checks that each aggregate has one variable across every spec this one reaches, directly or not, and names a
  second one: exit code 2.**
- **What Pinky can't work out is exit code 2 too, with the reason.** It never guesses.

A smaller limit for the other spec is `MaxRides =[Passes] 3` in the `.cfg`. Written `MaxRides = 3`, it doesn't reach
that spec.

**`pnk spec` checks the `ASSUME`s of every spec that this one uses, directly or not, with the values given here.** TLC
doesn't: it checks only those of the spec that it runs. Give the same id to `Passes_PassIds` and
`Passes_PassIds_elsewhere`, and no id is unknown any more, so a mistake with unknown ids is missed. Pinky stops with
exit code 2 instead, and names the `ASSUME`.

The other module's report says where the flow is, and doesn't call it "outside". If the other module has no spec, its
parts are written in this one, as `Passes_UseRides_after`. TLA+ doesn't let two files use each other, and Pinky refuses
two modules that use each other (RFC 0036). Every copy is compared with the operation, so it can't drift.

#### What is checked on the spec, and what is compared with the code

| In the spec | `pnk spec` checks it | Conformance compares it with the code |
|---|---|---|
| Actions, fields, and rules about a state of one aggregate | yes | yes, by proof where it can |
| Flows, and rules about several aggregates | yes | yes, by the search |
| A rule about a step: `[][…]_sailing` | yes | yes: as a promise of each operation about the state before and after, and by the search for flows |
| A sum or a count over several aggregates, such as an order's payments added up | yes | one step at a time, from the states that were tried (see "Conformance") |
| `Init`, and what `Environment` says of other modules of the app | it starts from them | yes: the code may do nothing that they leave out |
| What `Environment` says of outside systems, and the variables in a definition called `Outside`, such as messages on their way | it starts from them | no: Pinky has no concept for them |
| "Eventually", and fairness | yes, when every state was reached (see "Checking a spec") | no |
| A postcondition, `…_ensures`, exported or written by a person | yes, on every call, with the values tried | yes: each call of the code has to keep it, by proof where it can |
| What is marked `NotCompared` | yes | no. The rest of its row is. |

**Whatever isn't checked or compared is named, with the reason.** It never counts as done. A rule that only TLC checks,
such as one about "eventually", is **"design only"**. The report lists it apart, with the last answer of `pnk spec`.
`--strict` accepts it only when that answer is exit code 0.

**When the part that Pinky reads can't say something, the spec names it.** One app keeps a list of names in a text, and
asks whether a name is in it. Seven flows check that:

```tla
CheckNoBlock_allowed(before, list_id, actor, author) ==
  blocked:: NotCompared("a list kept in a text", {actor, author} \notin apart)
```

- **`NotCompared(reason, value)` comes with Pinky.** TLC uses the value as it is written, so the design is still
  checked.
- **Only that value isn't compared.** The other guards, the order of the refusal codes, the state after, and whether the
  flow has this part at all, are.
- **The row reads "done, except `:blocked`",** with the reason, and never "proved". `--strict` accepts it, since a
  person approved it with the spec.
- **The code must have a guard with that code,** and the search must see it refuse a call and let one through, at least
  once in the app. Without that, a guard that was removed, or that always refuses, would pass.
- **A gap stays, and the row names it:** a guard that refuses the wrong calls. Only the app's tests can find that.

**A field can be marked too.** The spec can then say what the field means, and not how the code keeps it:

```tla
BlockList == [blocking:   NotCompared("a list kept in a text", SUBSET Handles),
              blocked_by: NotCompared("a list kept in a text", SUBSET Handles)]
```

- **The module has a field of that name, of any type.** Its type and its value aren't compared. A field that is missing
  is "not built yet", as usual.
- **Whatever reads or changes it is checked in the design only, for that part.** What an action writes to it isn't
  compared, and the rest of the state after is. A guard that reads it is treated as if it were marked.
- **A requirement or an invariant that reads it is "design only".** The report lists each one by name, with the reason.
  It doesn't count as compared. `--strict` accepts it when `pnk spec` found it to hold.
- **A postcondition that reads it is "design only" too,** and the others of the same operation or flow are still
  compared.
- **The gap is wider than for a guard:** code that forgets to write the field passes. Only the app's tests can find
  that.

**Anything else is an error, never a guess.** A form that Pinky doesn't read, or a variable that is neither an aggregate
nor in `Outside`, is exit code 2, with the line. Pinky never says "no error" about something it didn't read.

### Exporting a slice

`pnk export tla Crossings::Sailing` writes `spec/Crossings.tla` and its `.cfg`. It loads the app and runs none of its
calls. The state is named by its aggregate. Without a name, it writes the spec of each module that has none, the
specs that others use first (RFC 0035).

**What goes in:**

1. the aggregate, with its fields, its statuses and its invariants;
2. every operation and flow that writes it, and every flow of its own module that reads it and writes something, and only
   in other modules: a flow is in the spec of the module that declares it (see "Flows"), and there it is always whole;
3. the other aggregates that those flows read or write;
4. the same again for each of those, until nothing new comes. It stops at the module's boundary.

**Why it stops there.** Without a stop, it brings in nearly everything. A sketch counted both on four apps:

| App | Aggregates | Reached with no stop | Reached inside the module | Other modules' aggregates at its boundary |
|---|---|---|---|---|
| print farm | 3 | 1 to 2 | 1 to 2 | 0 |
| shop | 5 | 5, except one that no flow uses | 1 to 2 | 0 to 4 |
| social network | 8 | 4 to 5 | 1 to 3 | 1 to 3 |
| to-do | 11 | **11, from any of them** | 1 to 2 | 1 to 7 |

After v0.1.0, `--depth 1` goes one module further, and `--depth 2` two.

**At the boundary, there are two cases:**

- **The other module has a spec.** This one uses it, and what else changes its records is in `Environment`, by the rule
  in "Flows": the other module's own operations and flows, and those of a third module. A spec that has the other
  module's records and doesn't use its spec is refused (RFC 0036).
- **It has none.** The parts that belong to this module's flows are exported as they are. Whatever else the other
  modules do becomes one action of the environment, for all their records together:

  ```tla
  \* Passes has no spec. Its other calls are replaced by: any passes change at once, each to any state its rules allow.
  \*   "a pass never has fewer than zero rides left"   proved
  Neighbours_change == \E ids \in SUBSET PassIds : \E new \in [ids -> Passes_Pass_any] : …
  ```

  The comment gives each rule's level, because "what its rules allow" is a weaker promise when a rule is only searched.
  It also says that this may be too loose: when an order's paid amount has to match its payments, no rule of the order
  alone says so. A person then writes the real actions.

**Several records change at once, because one flow can do that.** A flow that uses two passes takes both from 1 ride to
0 in one step. If the environment changed one pass at a time, it would reach the same state in two steps, and the rule
"at most one pass changes in a step" would hold in the design and not in the app. A record can also come to be this way,
with an id that wasn't used before, since `Init` is empty.

- **A flow that changes this module's records and others together is exported as an action of its own,** even when
  another module declares it.
- **It costs more calls,** since each set of records is tried with each value. A record with 20 fields, at two values
  each, already has a million states. So the export counts these too, and says when there are too many. On one app's
  spec, both ways reach the same 2,125,437 states, and TLC generates 37.9 million states instead of 29.4 million, which
  is 29% more. A person can make the environment narrower, for example one pass at a time. Conformance then compares it
  with what the other modules really do, and finds the flow that uses two.
- **When that comparison can't be made,** each rule about a step that reads those records says "not established", with
  the reason. It isn't done.

**The same separation holds for the other modules' records.** `Passes_Pass_any` takes each field from a constant, such
as `Passes_Pass_rides`, and keeps the records that the rules allow. TLC tries the values of the `.cfg`, and conformance
takes every number.

**`Init` is the empty system, since that is how an app starts.** The other module's records come to be through the
environment. The `.cfg` gives a few of them to try, such as one active pass and one that has ended. With none, a flow
that needs one would never run.

**How code becomes TLA+.** The prover already follows guards, rules, `decide` and `evolve` with unknown values, and
writes what it finds for Z3 (RFC 0007). The export writes the same terms in TLA+.

| | Exported as |
|---|---|
| Fields, limits, statuses, inputs, refusal codes, parts of a flow, reads among them | what is declared |
| A machine | the statuses each action is allowed from, and the one it leads to |
| Guards, invariants, effects | what the prover followed, one case for each path. The sentence is a comment above it. |
| An effect it can't follow | `NotFollowed("board.rb:12", …)` around any value within the field's limits that keeps the rules |
| A guard it can't follow | `full:: NotFollowed("board.rb:12", TRUE)`, which refuses nothing. A person has to write it before the spec is of use. |
| An invariant it can't follow | `Sailing_1 == NotFollowed("sailing.rb:12", TRUE)`, and listed at the top of the file |
| Postconditions, of operations and flows | `Board_ensures(before, after, …)`, checked on every call (see "A call and a step"). One that can't be followed is a `NotFollowed` too. |
| An operation that is a part of a flow | its `_allowed` and its `_after` |
| An answer that a later part of a flow uses | a definition, such as `Lookup_rate` |
| Reads that are a part of no flow, listings, other answers, events | left out: they change no state |

**What the export couldn't follow stays open until a person writes it.** `NotFollowed(where, value)` comes with Pinky,
and TLC uses the value. With it, the spec allows more than the code does: a printer that takes the wrong material would
fit. So the row is **open**, with the line of the code, and `--strict` fails. It is never "done", even when nothing else
differs. `Next:` says that whoever defines the spec has to write the condition, or mark it `NotCompared` with a reason,
which a person approves. An invariant or a postcondition can also be taken out before the first spec is approved: the
module still has the rule, at its own level.

**A postcondition is checked, and is never a condition of the action.** An action says what the code does. A
postcondition says, apart from it, what should be true afterwards. When an order for 1 is stored as 2, the action says
so faithfully, and only the postcondition shows the mistake. Joined to the action, it would remove the faulty step
instead of showing it. It still isn't a requirement: it comes from the code.

In the four apps, the prover followed all 61 invariants, 110 guards and 103 effects that were tried, each in one status.
Seven of them split into more than 20 cases. **That is the export's weak side:** a long rule comes back as a list of
cases, correct and hard to read. A person rewrites it, and conformance says whether the new wording still means the
same.

**The values to try** are in the `.cfg`. Taking all those of Pinky's search (RFC 0012) doesn't work: for one operation
with 14 inputs, it means 250 million calls. So the export takes few, and the right ones:

- on both sides of each limit, and of each constant that the code compares with;
- enough for each action to run at least once, such as an amount that pays for an order that it opens;
- short texts, with the text limits made small to match.

It counts the calls first, and says when there are too many. A person can change the values.

**The export writes one constant for each input,** with its `ASSUME`, and its values in the `.cfg`. Nobody would by
hand: one of the apps has 26 inputs in two operations.

**Values past the limits cost calls, and no states,** since a refused call changes nothing. But the calls multiply with
each input. On that app's spec:

| Values past the limits | Calls of the largest operation, from one state | TLC |
|---|---|---|
| for no input | 2,048 | 2,193 states, 14 seconds |
| below and above, for one input of each operation | 4,096 | the same 2,193 states, 17 seconds |
| above only, for every input with limits | 472,392 | stopped after 2 minutes, not finished |

So when there are too many calls, the export leaves some of these values out, and `pnk spec` names the limits that it
never went past. Conformance compares them all the same.

**How well the export can choose the values isn't tested yet.** When it chooses badly, `pnk spec` says which actions
never ran.

**It writes a spec once, and never again.** If the file exists, the export stops with exit code 2. The next change edits
the file that is there. When that change touches an aggregate that the spec doesn't have yet, `--to FOLDER` writes the
export elsewhere, and a person copies in what is missing. It could have been a generated file that the person's spec
extends, written again at each change. But that file would follow the code: loosen a guard, export again, and the spec
has loosened with it. A ratchet can't be written by the thing it holds.

**Two properties hold for every export,** and Pinky's tests check them on its example apps:

1. **The round trip:** a module conforms to its own export, except for the rows with a `NotFollowed`, which are open.
2. **The two searches agree on what was exported:** when nothing in the slice was replaced, left out or not followed,
   and with the same bounds and values, `pnk spec` finds a call that breaks a rule or a postcondition exactly when the
   search of the module does. This holds because both check each part of each call. It says nothing of what only the
   Ruby search reports, such as a refusal that no rule explains, a move that a machine doesn't allow between two events
   of one call, or code that raises. The file lists at its top whatever makes this not hold. A bound of 5 steps is the
   constraint `TLCGet("level") <= 5`. TLC checks a state before it applies the constraint, so with 6 it would report a
   sixth step.

When something was replaced, `pnk spec` may find a run that the whole app can't do. The comments say where to look.

### Checking a spec

`pnk spec [MODULE]` checks the behaviour against the requirements, with no code needed. It runs TLC, which plays every
run of the actions within the values of the `.cfg`, the shortest first. TLC checks each rule about a state on every
state, the first ones included, and each rule about a step on every step.

| Exit code | When |
|---|---|
| **0** | No rule is broken, and every action ran at least once. |
| **1** | A rule is broken: the shortest run is shown. Or an action never ran: it is named, with the two possible causes, the design and the values. |
| **2** | There is no answer: a form that Pinky doesn't read, with its line, a number or a text that TLC can't hold or count, a rule about "eventually" without every state, a false `ASSUME` in this spec or in one that it uses, specs that connect in another way than Pinky works out, or in one that it can't work out, no Java, or a run that was stopped. |

- **It lists each condition that never refused.** That can be a mistake in the design: a size limited to 10 MB as an
  input can never be refused as `:too_big` later. Or the values never put it to the test. It isn't a failure. **The
  values have to go past the range of an input for this to help.** With only 1 and 10 MB, a good spec and one with a
  dead `:too_big` look the same. With one byte more, only the dead one is listed. So the export takes values on both
  sides of each limit.
- **It names each limit that was never tried,** because the `.cfg` makes it smaller, and the progress report repeats it
  on every row that rests on it: "the design was checked with at most 3, never with 9,007,199,254,740,991". The proof
  covers the real limits in the code, and not in the design.
- **An app that can stop isn't a mistake.** TLC calls it a deadlock. The export's `.cfg` turns that off.

**The `.cfg` can only say how much is tried.** TLC lets it do more, and some of it hides mistakes. With `VIEW`, TLC
treats different states as one: it says that a payment always settles, when it can be stuck. A line can also put another
definition in the place of a rule, or leave a rule out. So the `.cfg` may hold `Init` and `Next`, or `Spec` for a rule
about "eventually", the values of the constants, a smaller number for a limit such as `MaxKey`, also in a spec that this
one uses, a bound on steps, and `CHECK_DEADLOCK FALSE`. The bound has one form, a constraint that is exactly
`TLCGet("level") <= N`. Any other constraint can cut states out: with `aboard < 3`, TLC never sees a full ferry. The
`.cfg` has to list every rule of the spec. Anything else, such as `VIEW`, `SYMMETRY` or an action that is replaced, is
exit code 2, with the line.

**`Spec` is `Init /\ [][Next]_vars`, where `vars` is all the variables, and fairness. Anything else is exit code 2.** A
narrower one hides mistakes. Say that `Deposit` adds 1 or 2, and that a requirement says "never more than 1". With
`Init` and `Next`, TLC finds it broken. With a `Spec` made of `Next /\ balance' <= 1`, it finds nothing, and `Deposit`
did run. Conformance wouldn't show it, since it reads `Next`. **In the same way, `Next` is exactly `Operations \/
Environment`.** A filter beside them, `(Operations \/ Environment) /\ …`, hides the same mistake, and is exit code 2
too. **The fairness is only about a step that `Next` has:** its action is `Next`, `Operations` or `Environment`, or a
conjunction with one of them. Fairness stands in `Spec` only, and a rule assumes nothing: it is made of `<>P`, `[]<>P`,
`<>[]P`, `P ~> Q` and `[][…]_v`, with `P` and `Q` each about one state, and only `/\` and `\A` around them. Anything else
is exit code 2 (RFC 0030).
Each result of a rule about a run names the fairness it holds under, and says that Pinky hasn't checked it against the
app. A `P ~> Q` whose `P` no run reaches is exit code 1, as an action that never ran (RFC 0030).

**"Eventually" needs every state, and never a bound on steps.** A payment either settles at once, or waits five times
and is then stuck forever. With a bound of five steps, TLC says that every payment settles, because it never sees the
end of the wait. With every state, it finds the stuck one. So `pnk spec` checks these rules in a run with no bound. When
the `.cfg` has a constraint, or the run was stopped, or the states never end, the answer for that rule is "can't tell",
with exit code 2. Even a full answer only covers the values of the `.cfg`, and the fairness that the spec assumes.

**A spec is checked again only when it changes.** The result depends on the spec, its values and Pinky itself, and not
on the code. So `pnk check` never runs `pnk spec`. The contract file keeps the result, with a fingerprint of all three.
**For Pinky, that is the exact build, and not only its version.** An app that follows `main` can get a new checker while
the version stays `0.1.0.dev`, so the fingerprint has the Git revision. **A release from rubygems.org has its version
instead,** when the app's `Gemfile.lock` locks its gems of the `ruby` platform there, with a checksum that the gems
that run have (RFC 0034).
**Without a revision, or a release version from rubygems.org that Pinky can establish, the saved result never counts**
for `--strict` or `--ratchet`. That is so for a local checkout with a change, for a gem of a `.dev` version, and for a
gem with a release version that was built or installed by hand. Such a version is never used instead. Running
`pnk spec` again on such a build can't help, so the next step is to install a release from rubygems.org with Bundler,
or Pinky from Git, unchanged.

**The fingerprint covers every spec that this one uses,** through `INSTANCE` or `EXTENDS`, directly or not. When
`Passes` changes what using a ride does, `Crossings` can break without a change to its own files. Its saved result then
no longer matches, even if only `pnk spec Passes` was run. `pnk diff` names both: the definition that changed, and the
modules that use it.

When a result doesn't match, `pnk check` says so, and how many states the last run played. `pnk check --strict` fails,
and so does `pnk diff BASE --ratchet` on any defining change. That includes a change of the `Gemfile` alone that moves
Pinky's version: `pnk spec` has to run again with the new one. **Both also fail when the saved result isn't exit code
0:** a rule that is broken in the design, or "can't tell", is never accepted. This matters most for what only TLC
checks, since no row of the code would show it. An implementing change can't touch a saved result.

#### Java, for the checks only

**TLC needs Java 11 or later, and so does `pnk check` on an app with a spec,** since Pinky reads the spec with SANY,
TLC's own parser. So Java is on the machines that check the app, such as the one that runs CI. Production never needs
it, and an app without a spec never does. **`pnk export tla` needs it only to connect the new spec to one that is
there,** since it reads that spec the same way.

- **Java and TLA+ Tools are installed by hand, since RFC 0031.** The installation guide lists both, for an app with a
  spec. Pinky uses the Java that is there, and the jar of TLC and SANY in a known folder, after checking its
  fingerprint. Without one, a command that needs it stops with exit code 2, and its `Next:` line says how to install it.
- **TLC stops at numbers above 32 bits,** even one that nothing uses. A larger limit is a definition of its own, written
  as a product, such as `MaxKey == 67108864 * 134217728 - 1`. The `.cfg` puts a small one in its place, `MaxKey = 3`,
  for TLC only. So a shop's real amounts aren't tried on the design. They are proved on the code, and the report says so
  on each row.
- **A new library, `pinky-tla`,** holds the export, `pnk spec` and conformance. It runs TLC, which no gem holds since
  RFC 0031. An app adds it for development only.

### Conformance

`pnk check` runs it for every module that has a spec. **What it has to show is that every run of the code is a run of
the spec.** Comparing the actions one by one isn't enough: a system is where it starts, and every step that it can take.
So there are four parts. The next section says how they are reported.

**1. The code starts where the spec starts.** The empty store is one of the states of `Init`.

**2. Every step of the code is a step of `Next`.** From every state that the module's rules allow, and with every input
that can be asked, allowed or not:

- where the spec allows the call, the operation accepts, and **the whole state** after it is one that the spec allows,
  with everything else unchanged;
- where it doesn't, the operation refuses, with the code of the first condition that is false, and nothing changes.

**The call is compared with its own branch of `Operations`:** the same action, id and inputs. It isn't enough that
`Next` allows the same change. If `Operations` offers `Mark(1)` only, and the code accepts `Mark(2)` with the same
effect, `Next` holds for that change, through `Mark(1)`. Comparing `Mark(2)` with its own branch finds it.

**When only the branch leaves a call out, and no labelled condition is false,** the spec doesn't say how to refuse it.
That is a spec that Pinky can't compare: exit code 2, with the line. So a branch takes each input from its own constant,
and a condition with a label says what is refused (see "The numbers allowed, compared and tried").

Starting from every state that the rules allow covers every state that a run can reach, since the rules hold after each
step. That is the proof's reasoning, over all values. The search tries only some.

**3. No step is left out.** Every action has its operation. Everything in the app that writes a specified aggregate is a
step of `Next`: this module's operations and flows are in `Operations`, and what other modules do is allowed by
`Environment`. So an environment that was made too narrow is found too, by the search, with the values that it tries.
Fields, limits, inputs and statuses are the same.

**What can be called alone is compared, in both directions.** `Operations` has one branch for each operation and flow
that the module exposes to callers and that writes. An operation that only flows can use, such as one with `exposes …,
to: :flows`, has its `_allowed` and `_after`, and no branch. This matters as much as a guard. In a ledger, `Transfer`
debits and credits, and both totals are always equal. Expose `Debit` too, and one call makes them differ, with no other
line changed.

- **Exposed to callers, with no branch:** the operation is "outside the spec", even when a flow of the spec uses it.
  That is backwards.
- **A branch, and not exposed to callers:** the row is open.
- **Without a spec,** `pnk diff` shows what is newly exposed to callers, and doesn't judge it.

**A flow has the same parts as its action, in the same order,** except those that touch only records this spec doesn't
have (see "Flows"). Pinky reads both lists, and runs nothing. So a flow that drops a check is found, however deep the
search would have to go to notice.

**4. The requirements hold in the code.** For a rule about a state of one aggregate, Pinky asks Z3 whether a state can
satisfy all the module's rules and break it. This way it is also enforced at runtime, because the module's rules are. A
rule about a step is compared with what each operation does. The level is the lowest among what it rests on. For the
rest, the search says how many states break it. When no run could have broken it, the row says so.

**Each `_ensures` of the spec is checked on the code itself.** Agreeing with the action isn't enough, since the action
can have the same mistake. Say that boarding adds nobody when 10 people board, in the action and in the code. TLC tries
1, 2, 19 and 20, and finds nothing. The code does what the action says for every number, so that comparison is proved.
And yet "everyone boarding is aboard" is false for 10. So Pinky asks the same of the code, for every value: from any
state that the rules allow, an accepted call keeps the `_ensures`. That finds the 10. For a flow, it is searched, and
the row gives the calls that were tried.

**A requirement about several aggregates is compared one step at a time.** In a shop, one rule guards the money: an
order's payments add up to what the order says it was paid. No run of the search is long enough to break it. So the
search starts from small states where the rules, and the requirements that are compared with the code, already hold,
plays one call, and looks whether they still do.

**What that shows is exactly that, and no more:** one step, from the states that were tried, with the calls that were
tried. The row gives all three. It doesn't cover every run. A bug that only happens at 3 is missed when no start has a
3, even though a run would get there.

**When all the states fit in the budget, it starts from every one of them.** When it also tries every call within these
limits from each state, it does cover every run that stays within them, and the row says so: the empty system keeps the
requirements, and no call from any state breaks them. A model of the shop's money did this, with 2 orders, 2 payments
and amounts up to 2. It has 793 such states, and takes seconds. It leaves out orders with a total of 1: with them, there
are 1,551. It also leaves out tax and items, which would multiply the states. When they don't all fit, the row says that
they were sampled.

**Only what the code keeps can be taken as true at the start.** A "design only" requirement isn't checked on the code,
so it never limits the states to start from. Otherwise it could hide a mistake in another rule. Say that a design-only
quota allows 1 at most, and that the code stores 2, and then makes it 3. A second requirement says "never more than 2".
Starting only from states that keep the quota, no step breaks it. Without the quota, two do. In the same way, when a
requirement is open, those that started from it aren't done either.

**A requirement often needs another one to support it.** In that model, the rule about payments alone was broken by
1,580 steps of correct code. They all started from a payment that names an order which doesn't exist yet. No run gets
there, and nobody had written that it can't happen. With a second requirement, "a payment that captured anything names
an order that exists", there were none, and two planted mistakes were still found.

So when a requirement breaks only from a state that no run is known to reach, the row is **open, and unconfirmed,** as
in RFC 0007. It shows that state, and `Next:` gives both causes: the code is wrong, or a requirement is missing, which
only a person can write.

**How strong the answer is.** The prover shows a thing for all values, by running the operation and reading the action
on the same unknowns. An operation that it can't follow is compared by the search instead, and is then **searched**, not
proved. Someone has to accept that (see "The ratchet"). As a whole, conformance is as strong as its weakest row. It says
nothing about "eventually": an app that does nothing breaks no rule.

**A flow is searched,** since Pinky has no proof of flows yet (RFC 0007). Its parts are compared one by one, and proved.
The flow itself is compared **from any states that the rules of its aggregates allow, reached or not.** Many flows are
too deep for the search: a refund over two payments takes about nine steps. The level says how many states and calls
were tried. When the difference shows only in a state that no run is known to reach, the row is open and unconfirmed, in
the same way. A flow that no tried call got through isn't done.

**The comparison has a budget of its own,** in calls and not in seconds, so that the same code gives the same answer on
any machine. What it should be isn't measured yet.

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

The first four mistakes are those that only a reviewer could catch until now. **The sketch compared operations and
invariants only.** Parts 1 and 3, whole states of several aggregates, and rules about a step aren't tried yet.

### The progress report

`pnk check` prints it for each module that has a spec. This is the ferry's spec with `ChangeFerry`, and a module in the
middle of the work. The spec with `ChangeFerry` is approved and merged. An agent hasn't written it yet, and broke
`Board` on the way:

```text
Conformance of Crossings to spec/Crossings.tla: 3 of 6 done, and 1 thing outside the spec

Open
  action     Board          887 of 9,824 calls do something else
             The module accepts, and the spec refuses with :full.
               1. Crossings.schedule(capacity: 1)
               2. Crossings.board(sailing_id: sailing, passengers: 2)
  invariant  Sailing_1      316 of 1,256 states break it, first by the same run
             No more passengers are aboard than the ferry carries.
  outside    Cancel         an operation that writes Sailing, and isn't in the spec

Not built yet
  action     ChangeFerry    no operation Crossings::ChangeFerry
             Staff put another ferry on the sailing.

Done: 3, all proved (--all lists them)

Not compared: what calls answer to their caller, reads on their own, listings, who may call.
Next: make Crossings::Board refuse with :full when more passengers board than there are places.
      If the spec is what's wrong, stop and say so: it changes on its own, with a person's approval.
```

**One row for each thing the spec asks for,** in three groups: its requirements, the behaviour's own invariants and
postconditions, and its actions. `Init` has a row only when the code does something that it leaves out. **`Environment`
always has one when it says something of other modules,** with its level and the values tried, since their flows are
only searched. A rule that reads their records can't have a higher level than that row. Another group, "outside", holds
what the module has and the spec doesn't: an operation or a flow that writes a specified aggregate, a field, a status or
a refusal code. It isn't part of the count.

| Status | A requirement, an invariant or a postcondition | An action |
|---|---|---|
| **not built yet** | It reads a field or an aggregate that the module doesn't have. | Its operation or flow is missing, or a field or a refusal code that it names. |
| **open** | A reached state breaks it: how many, and the shortest run. Or none does, but no rule of the module promises it: the report shows a state that the module's rules allow and the spec doesn't. Or it is still a `NotFollowed`. | A call does something else than the spec says: how many, the first one, and what differs. Or the prover can't follow it, and nobody has accepted that yet. Or the spec still has a `NotFollowed`. Or no call got through. |
| **done** | It holds, at the level shown: proved, or searched with its bounds. | The operation does what the action says, at the level shown. |

What is outside the spec is always **open**: take it out of the module, or have it added to the spec.

- **Open comes first, then what isn't built, then what is done.** So the next thing to do is at the top, and the one
  `Next:` line names it. An open action comes before an open invariant there, because correcting a call usually corrects
  the state.
- **The counts are of what the search tried,** within its bounds. They help to see whether a change moved in the right
  direction. The status never rests on a count when there is a proof.
- **A run is one numbered call per line,** the shortest first found.
- **One cause is one row.** When five actions differ because of the same definition, such as `Blank`, that definition is
  the row, and the five are named in it.
- **A flow shows its parts,** with the level of each, so that "searched" doesn't hide what is proved.
- **What isn't compared is on the row,** such as "done, except `:blocked`: a list kept in a text". So nobody reads a
  pass as covering it.
- **`Next:` says who can act:** the implementer, whoever defines the spec, or Pinky, when the gap is Pinky's.
- **With `--json`,** each module has `spec`, `done`, `total` and `items`. An item has `group`, `name`, `meaning`,
  `status` (`not_built`, `open` or `done`), `level`, `broken`, `tried`, `run`, `reason` and `next`. The format is
  provisional (RFC 0008).

#### Which command fails, and when

| Command | 0 | 1 | 2 |
|---|---|---|---|
| **`pnk check`** | The module's own rules and guards pass, **however far the spec is built**. | A finding in the module itself, as today. | There is no answer: a spec that can't be read or compared, or no Java. |
| **`pnk check --strict`** | Also, every row is done, nothing is outside, and `pnk spec` gave exit code 0 on the spec as it is now. | Also, one of those isn't so. | The same |
| **`pnk diff BASE --ratchet`** | Nothing went backwards, and the change doesn't mix the two sides. If it is a defining change, `pnk spec` gave exit code 0 on every spec as it is now. The contract files in the commit are those that `pnk check` wrote. | Something did, or it mixes them. Or a breaking change that no entry allows (RFC 0033). Or a defining change has a `pnk spec` that didn't pass. Or a contract file isn't in the commit as `pnk check` wrote it. | There is no answer: no such commit, or a contract file that can't be read. |

- **Progress is not a failure.** An agent runs `pnk check` many times on the way, and a half-built module can be merged.
- **`--strict` is for the end:** for an agent, when it says that it is done, and for an app, before it releases. Without
  that limit, a row could stay open forever. In the prototype, 32 of 39 planned rules still can't be evaluated, and one
  is broken by all 4,543 states that its search reached.
- **A module's own bugs still fail `pnk check`.** A spec takes nothing away from RFC 0007.

#### The ratchet

Every change is checked with both commands:

```sh
bundle exec pnk check && bundle exec pnk diff origin/main --ratchet
```

The first writes each row's status to the contract file. The second compares it with the file at the base commit. So the
ratchet has no file of its own to keep or to merge.

**The contract file that lands has to be the one that was checked.** If a change raises a limit and its new contract
file isn't committed, the checks pass, and `main` keeps the old list of values. The next change is then compared with
that list. So `--ratchet` also fails when a contract file isn't in the commit as `pnk check` wrote it: different,
missing, or not added. `Next:` says to commit it. A tool that merges first and checks after has to land the files of the
merged result.

Before this change, `main` had 5 rows done, and `ChangeFerry` not built yet. So the module above gives:

```text
Conformance of Crossings to spec/Crossings.tla: 3 of 6 done (-2 since origin/main)

Backwards
  action     Board          was proved, and is open
  invariant  Sailing_1      was proved, and is open
  outside    Cancel         new, and not in the spec
Next: make Crossings::Board refuse with :full when more passengers board than there are places.
```

**It covers every module, with or without a spec.** So an app has a ratchet before anyone writes TLA+. Something goes
backwards when:

| | |
|---|---|
| **in every module** | a rule is gone; a rule's level is lower; the search covers less (RFC 0012); **the search no longer tries a value that is still allowed** |
| **in every module, since RFC 0033** | a breaking change that `pnk diff` shows, unless `breaking:` under `ratchet:` allows it |
| **in a module with a spec, also** | a row that was done is open or not built; its level is lower, or its search covers less; something that was compared is now marked `NotCompared`; the module gains something outside the spec |

**A search can lose values with no bound changed.** It tries the values at a field's limits, so they move with the
limits. An order takes from 1 to 10 units, a flow has the rule "the order has the units asked for", and the code stores
9 for 10:

| Code | `max:` | Values tried | The flow's rule |
|---|---|---|---|
| correct | 10 | 1, 2, 9, 10 | searched, passes |
| wrong at 10 | 10 | 1, 2, 9, 10 | fails |
| wrong at 10 | 20 | 1, 2, 19, 20 | **searched, passes** |

No proof covers a flow, so nothing else would notice. So the contract file records the values tried for each input,
field by field. A value that was tried, and that the new limits still allow, may not disappear. That holds even when the
change is compatible for callers. The report names the field and the values, and under it the rules of every module
whose search was linked to this one. Nothing is flagged when every value is kept, or when the new limits no longer allow
it.

**The contract file remembers a value that the limits no longer allow.** Otherwise two changes could lose it with no
word. From 10 to 2, the values 9 and 10 go, since they aren't allowed. From 2 to 20, the search tries 1, 2, 19 and 20,
and nothing is lost compared with the change before. But 10 is allowed again, and nobody tries it. So `pnk check` keeps
such a value in the list, marked as not allowed, until `lose:` drops it. Once it is allowed again, it has to be tried.
The ratchet compares the whole list with the base commit's, so taking a value out of the file is seen.

**What is remembered comes from the base commit, and not from what someone tried on the way.** Say that `main` has a
limit of 2. On a branch, someone tries 10, runs `pnk check`, and goes back to 2. The file on the branch now remembers 9
and 10, which `main` never had. So `--ratchet` works the list out again: the base commit's, with what this check tried,
less what a `lose:` drops. When the file has another list, it fails, and `Next:` says to take the contract file of the
base commit and run `pnk check` again. The same is done after a merge conflict in that file.

When an input itself is gone, or has a new name, its list goes with it. `pnk diff` shows that it is gone. Issue #149
says what that means for callers.

**Nearly every raised limit loses a value this way,** so `Next:` says what to do: keep trying the old ones, or accept
the loss.

**A new feature can make a search cover less.** More operations use up its states sooner, so 5 steps can become 4. That
is backwards too, and the implementer can't settle it, because `pinky.yml` is on the other side. `Next:` says that it
takes a defining change, and gives the choices in this order: raise `states:`, which costs time, or accept fewer steps.

A rule whose sentence changes counts as gone, since Pinky can't tell whether it means the same.

**In an implementing change, nothing may go backwards,** unless a defining change allowed it before. That includes
`accept:` beside a rule (RFC 0008). As in `pinky.yml`, it says that a level is enough, and it can't lower a rule that
was proved.

**A defining change may reopen rows,** and `pnk diff` lists them, with the old and the new text. Pinky doesn't judge
whether the new text asks for less: the person who approves it does. But nothing may disappear without a reason. A new
`NotCompared` has its reason in the spec itself, so it needs no entry in `pinky.yml`. `pnk diff` lists it as something
that is no longer compared.

- **A new feature** adds rows. The code can follow in several changes.
- **Extending a feature** reopens a row, and the code follows.
- **A refactor** moves no row. A new name for an operation, a field or a refusal code needs a defining change first,
  since callers see it. Events, helpers and files can change freely.

#### Loosening it

Whatever may be dropped or lowered is written in `pinky.yml`, with its reason. That is a defining change, so a person
approves it.

```yaml
ratchet:
  Crossings:
    retire:
      - { action: ChangeFerry, because: "the company sold its second ferry" }
      - { field: Sailing.captain, because: "it is called skipper now" }
      - { rule: "a sailing has a captain", of: Sailing, because: "the crew is planned elsewhere now" }
    lower:
      - { action: Board, to: searched, because: "the fare table replaces the fixed fare" }
    search: { steps: 4, because: "the fifth step takes ten minutes" }
    accept:
      - { action: Board, level: searched, because: "the prover can't follow the fare table" }
    tried_values:
      - { input: Schedule.capacity, keep: [499, 500] }
      - { input: Board.passengers, lose: [499, 500], because: "no group is that large" }
```

- **`retire:`** lets a row of the spec go, or a rule, or one declaration: a field, a status or a refusal code. A rule is
  named by its sentence and by what declares it, an aggregate, an operation or a flow. Two aggregates of a module can
  have the same sentence, "never negative", and an approval for one says nothing about the other. A new entry has to fit
  exactly one row, rule or declaration of the base commit. Otherwise it is exit code 2. Deleting a spec file drops all
  its rows, and each needs its entry.
- **`lower:`** lets a level go down, once.
- **`accept:`** says that a level is enough, for as long as the entry is there. An operation that the prover can't
  follow needs it: without it, its row stays open. It doesn't let a level go down. So an operation that was proved, and
  no longer can be, needs both. A flow needs no `accept:`, since that gap is Pinky's.
- **`search:`** lets the search cover less.
- **`breaking:`** lets one breaking change through, quoted as `pnk diff` prints it (RFC 0033).
- **`tried_values:`** says what happens to the values that a new limit would drop. **`keep:`** has the search go on
  trying them, and `Next:` offers it first. Each one makes the search larger. **`lose:`** lets them go.
- **It takes effect once it is merged.** For a row of the spec, that is the change that drops it. The rest is in the
  code, so an implementing change follows.
- **`retire:` covers what the spec dropped, until the code doesn't have it any more.** The spec drops `ChangeFerry`
  first, and the module still has it. It is then "outside the spec", and that isn't backwards for this one operation.
  The report says "retired, still in the code", and `--strict` fails until an implementing change removes it. Then the
  entry has to go too. A rule that the operation declares needs an entry of its own.
- **An operation can stop being callable and stay a part of flows.** The spec then drops only its branch in
  `Operations`, and keeps its `_allowed` and `_after`. The entry has done its work when the module no longer exposes it
  to callers. Its class stays, and the flows are still compared. When a module's whole spec is dropped, nothing is
  outside it any more, so the entries have done their work once that is merged.
- **A field, a status or a refusal code is retired in the same way,** with `field:`, `status:` or `code:`, and what
  declares it. The spec has the new name first, and the entry covers the old one until its code is gone. So a new name
  is an old one that is retired, and a new one that isn't built yet. Each entry names one declaration, and is used once.
- **`retire:`, `lower:`, `search:` and `lose:` are permissions, and work once.** While such an entry is still there, a
  change that brings the rule back is refused, and so is one that raises the level or the steps again, or that makes the
  search try a lost value again. Otherwise a limit that goes from 3 to 5, back to 3 and to 5 again could use one `lose:`
  twice. `Next:` says to delete the entry first. After that, dropping the rule again takes a new approval. Nothing has
  to be saved for this: Pinky compares the entry with the base commit.
- **A permission that was used has to go.** `pnk check` says so, and `--strict` fails while it is there.
- **`accept:` and `keep:` stay.** An `accept:` has to go only once its row is proved, for the same reason: nobody should
  be able to use it later.
- **Every reason is required,** and a mistake here is exit code 2, as everywhere in `pinky.yml`.

#### Constants and limits, without a spec

A constant can change under a sentence that doesn't: `MAX_TEXT = 280`, `HOTEND_CAP_C = 500`, `FREE_SHIPPING_FROM = 10`.
With a spec, conformance finds it. Without one, the contract file records the value of each constant of the module that
is a number, a text, or a list of those, when the code writes that value out, and only the name of any other (RFC 0022).
It also records the limits of its fields and the moves of its machines. **`pnk diff` shows what changed, and never judges
it,** with or without `--ratchet`.

#### What conformance can't see

- **A wrong requirement.** Only a person knows what was meant. Of nine mistakes that one trial planted in its spec, TLC
  found three: the others broke nothing that was written down.
- **A need that nobody wrote as a requirement.** The code and the spec can agree and both miss it.
- **A choice that the code never takes.** When the spec allows several states after a call and the code always gives the
  same one, the action is done, and its row says that the spec allows more.
- **The words of a refusal.** Its code is compared, and so is the order of the codes. The message and its next step
  aren't. An implementing agent can change them, and the test that checks them, so a reviewer has to look.
- **What is marked `NotCompared`,** and the requirements that read such a field. The report names each one, with its
  reason.
- **A sum over several aggregates, at real amounts.** It is compared one step at a time, with small amounts, and never
  proved. TLC can't try the real ones either. An app keeps its own tests for such a rule. A rule about one aggregate,
  such as a tax, is proved on the code for every value, where the prover can follow it.
- **The whole of what was asked.** Comparing the requirements with what was asked for, in plain words, is the most
  important review, and a person's work.
- **What a call answers to its caller, reads and listings.** They change no state, so the spec doesn't have them, except
  an answer that a later part of a flow uses. `pnk check` says so.
- **Whether the environment behaves as described.** If the spec says that a message comes at most twice, nothing checks
  the sender.
- **What must eventually happen, in the running app.** TLC can show it for the design, if the app keeps calling its
  operations.
- **That operations are atomic.** The spec says so, and the store promises it (RFC 0006).
- **Code written to fool Pinky.** Like the proof, it trusts that the app's code is pure (RFC 0007).
- **Who wrote a change, and who approved it.** Pinky sees the files. In v0.1.0, the app's own process says the rest.
- **Who may call.** Whether this member or that one may make a call isn't in the spec, unless a guard says it. What can
  be called at all is compared.
- **Code outside the modules,** such as a web route, or an export in `lib/` that only calls reads. A feature made only
  of that has no rows.

### With `pnk check`, the contract file and `pnk diff`

| | With a spec |
|---|---|
| **`pnk check`** | Runs conformance after the search and the proof, and prints the progress report. |
| **The contract file** | Also records each row: its text in the spec, its status and its level, what was skipped, which spec it was compared with, the last result of `pnk spec`, and the values tried for each input. Not the counts: they change with almost any edit. |
| **`pnk diff BASE`** | Lists the rows that changed, with those that went backwards as weakenings. Comments and layout in the spec don't count. With `--ratchet`, what goes backwards decides the exit code, with a mixed change, a defining change whose `pnk spec` didn't pass, and a contract file that isn't in the commit as it was checked. |

**The spec is what people promised, and the contract is what Pinky found.** The contract file still describes every
module, with or without a spec. Without `--ratchet`, `pnk diff` stays what RFC 0008 made it.

### Later: counterexamples become tests

This comes after v0.1.0. Until then, a counterexample is a list of calls. Then `pnk check` and `pnk spec` print each one
as a test, ready to paste. The tests go in the implementing change. This is the one from above:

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
- **A step of the environment can't be called.** It is printed as a comment, and the test is marked incomplete.
- **An unconfirmed case** (RFC 0007) gives no test, since no run is known to lead there.

### Later: a signed approval

This is the design for closing the gap of v0.1.0, and it comes after it. An app that lands changes without pull requests
then gets a proof that a person approved the spec, and doesn't have to build one.

- **`pnk approve`** shows a person what a defining change does, and signs it. The signature covers what `spec/`,
  `pinky.yml` and the protected files were at the base commit, and what they become.
- **`pnk diff BASE --ratchet` checks it,** with the approvers' public keys, read from the base commit.

| Change, in a small trial | Result |
|---|---|
| only code | no approval needed |
| the spec, not signed | refused |
| the spec, signed by the agent | refused |
| the spec, signed by the person | approved |
| the spec, edited again after the approval | refused |
| the agent adds its own key to the approvers | refused |

- **It has to be signed.** An agent could write a plain file, or a line in a commit message, by itself.
- **The key has to need the person each time,** such as a touch. Agents often run under the person's own account, where
  they could use any key that doesn't.
- **A touch doesn't show what is being signed.** An agent could ask for a signature at a moment when the person expects
  one. `pnk approve` shows the change first, but an agent could go around it.
- **What checks the signature has to be out of the implementer's reach,** as in v0.1.0.

Which key to use is for the RFC or the issue that builds this.

### What people have to learn

TLA+ is hard to learn for most people, and this RFC asks them to. Four things make it smaller:

- **Nobody starts from an empty page** when the app exists. The export shows the person their own domain in TLA+.
- **The guide teaches only the part that Pinky reads,** on the ferry: a record, `'`, `EXCEPT`, labels, `\A` and `\E`,
  and how to read what `pnk spec` prints.
- **It starts with what stopped people in the trials:** the shape of a spec; that labels are refusal codes, and that
  their order is the order of the checks; values on both sides of each limit; that a machine can stand for a rule about
  a step; that `@@` keeps the value on its left; and a guard that reads another module.
- **For the rest, it points elsewhere:** [Learn TLA+](https://learntla.com) by Hillel Wayne, and Lamport's [video
  course](https://lamport.azurewebsites.net/video/videos.html).

**`pnk spec` tries few values, and Pinky's proof tries all of them.** So a spec can pass with a mistake in its
arithmetic that shows only at 10 units, or at a rounding. If the module does the same as such a spec, the mistake is
found when Pinky tries to prove the module's rules.

### Agents

Pinky doesn't run agents. It gives one what it needs: the spec with its meanings, the guide, and the progress report.
**The report is the agent's list of tasks,** in order, and its `Next:` line is the first of them.

**Done means two things:** `pnk check --strict` exits with 0, and so does `pnk diff origin/main --ratchet`. The ratchet
fails if the agent touched `spec/` or `pinky.yml` beside the code.

## Implementation

**v0.1.0 has the core loop:** the export, the check of a spec with TLC, conformance with its report, and the ratchet.
Each is one issue for one person, after those that it needs.

| # | Issue | Needs |
|---|---|---|
| 1 | **The slice:** what it holds, from the declarations, with its boundary | — |
| 2 | **The export:** from the prover's terms to TLA+, with the answers that later parts use, the postconditions, a constant for each input, and the `.cfg` | 1 |
| 3 | **`pinky-tla`:** TLC and SANY, finding Java (and `--fetch-java`, which RFC 0031 removes), and reading SANY's XML into plain data, with an error and its line for anything outside the part that Pinky reads | — |
| 4 | **`pnk spec`:** the requirements, the actions that never ran, the conditions that never refused, the checks on each call, "eventually" with every state, the saved result with its fingerprint, and `Blank`, `Sum`, `Count` and `NotCompared` | 3, 10, #135 |
| 5 | **Conformance of operations and requirements,** by proof: `Init`, each call with its own branch of `Operations`, for every value that can be asked, what is exposed, each `_ensures`, and rules about a step, with the round trip as its test | 2, 3 |
| 6 | **Conformance of flows:** their parts, then one step from the states that the rules allow. The same steps check the environment and the requirements about several aggregates. | 5 |
| 7 | **The progress report** in `pnk check`, with the meanings and `--strict` | 4, 5, #29 |
| 8 | **The ratchet,** in every module: rules, levels, the search and its values, constants, `ratchet:` and `defining:` in `pinky.yml`, and refusing a mixed change | 7, #27 |
| 9 | **The guide's chapter,** with how an app holds a defining change until a person approves it, with and without pull requests, and how to choose a bound on steps. And `docs/explanation/every-operation-is-a-contract.md` corrected: it says that there is no second description to keep up to date. | 2, 4, 7, 8 |
| 10 | **How specs connect,** worked out from the specs and the modules, and refused when it can't be | 2, 3 |

The part of issue 8 for modules without a spec needs nothing from issues 1 to 7, so it can come first.

**Moved after v0.1.0,** since the loop works without them:

| # | Issue | What an app does until then |
|---|---|---|
| 11 | **`pnk diff --refactor`** | Conformance and the ratchet hold a refactor to the spec. The app's tests cover the rest. |
| 12 | **Counterexamples as tests** | A counterexample is a list of calls. |
| 13 | **`--depth`** for the export | A person exports the other module by itself. |
| 14 | **Keeping what SANY read,** so that only whoever changes a spec needs Java | `pnk check` needs Java where there is a spec. |
| 15 | **Where each value of a flow comes from,** as a hint in the report | The comparison of flows covers it, within what it tries. |
| 16 | **A signed approval:** `pnk approve`, and its check in `--ratchet` | The app's own process holds a defining change. |

**Each of the issues for v0.1.0 gets an adversarial review of its code,** and every finding becomes a regression test.

**What the sketch taught, for whoever builds it.** One evaluator of TLA+ expressions is enough: given real values it
serves the search, and given the prover's unknowns it serves the proof. SANY's XML has to be read in a process of its
own, since Ruby's XML library changes `Integer` and the prover then follows nothing. That XML can't hold some
characters, such as a form feed, which is one more reason for `Blank` to come with Pinky.

**The cases that Sophie's issues give are regression tests:** a wrong value beside a widened limit (#145), a read that
answers 7 and then 8 (#151), a postcondition broken by one (#152), a bug that only happens at 3 (#153), `Mark(2)` beside
`Mark(1)` (#159), two flows that differ at 10 (#160, with `--refactor`), two rules with one sentence (#161), and a
change in an imported spec (#162). So are those of her second review: a part that breaks a rule before a later refusal,
a deposit that changes nothing, an operation that is newly exposed, a flow that changes two passes, and a payment that
is stuck after five steps. And that of her third: 0 and 501 passengers are refused as `:invalid_input` by TLC, by
conformance and by the app, and a limit moved by one is found. Another is a mistake at 10 that the action and the code
share, with an `_ensures` that says otherwise. Another is a limit that goes from 10 to 2, and then to 20. The last are
those of the adversarial review: a negative divisor, a design-only rule that hides another, a `VIEW`, a contract file
that isn't committed, a node that is its own parent, a `lose:` used twice, and a sailing that has departed. Two come
from the leads: `Pay(2)`, whose mistake is in a flow of another module, and a guard that the export couldn't follow. So
do ten more: a narrower `Spec`, a reply stored before its post is checked, a flow that uses one operation twice, a field
that holds ids of two aggregates, a payment that names an order of another spec, or an item of a third one, a spec whose
`Payments` has the order ids already, a filter in `Next`, an account that two specs reach, a second variable for it
along a chain, and a link that is added through a spec in between. Each comes with its correct twin.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Checking what a running app stored against the spec: its states against the invariants, and its events against the actions | It needs a store on disk (RFC 0006). The prototype checked its planned rules on every stored state, and reported how many broke each one, with their ids and no values. |
| Starting a slice from one field or one status | A rule can tie any two fields of an aggregate, so leaving some out isn't safe without more work. |
| Outside systems in the module itself | Pinky has no concept for them. In the spec, they are the environment. |
| Proofs of flows | RFC 0007 leaves them for later. Conformance gains from them when they come. |

## Contract changes

All are *compatible*: nothing here is built or released.

- `pnk export tla AGGREGATE`, with `--to`: new — a spec can start from what exists.
- `pnk spec [MODULE]`: new — a design is checked against the requirements, before its code. (It had `--fetch-java`
  until RFC 0031.)
- `spec/<Module>Requirements.tla`, `spec/<Module>.tla` and its `.cfg`, the names that link them to a module, and the
  part of TLA+ that Pinky reads: new, public — people write them.
- `pnk check`: compares a module with its spec and prints the progress report — people and agents see what is left.
  `--strict`: new — it fails until all is done.
- `pnk diff`: takes `--ratchet` — what is done stays done, in every module, and a change can't mix the spec and the
  code. It also shows the constants, limits, moves and assumptions that changed.
- `pinky.yml`: takes `ratchet:`, with `retire:`, `lower:`, `accept:`, `search:` and `tried_values:` — a person approves
  what is dropped or lowered, and sees why. And `defining:`, with `approvers:` and `protected:` — a change can't take
  itself off the list.
- The contract file: records each row of the spec, with its status and level, the last result of `pnk spec`, the values
  that the search tried, and the module's constants — `pnk diff` compares them.
- After v0.1.0: `pnk diff --refactor`, `pnk approve` and `--depth` — all additions.
- `pinky-tla`: a new library — an app without a spec needs neither it nor Java.

## Rule changes

None is removed or weakened. Two are added:

- With `--ratchet`, a rule that is in `main` can't be dropped or lowered by the change that would profit from it.
- Where a row of the spec is done, the module does what the spec says, at a level that is always reported.

## Migration path

None is needed: a module without a spec is checked as before, and an app adds `--ratchet` when it wants it. To give one
to an existing module, when a change first touches it, export it, read it, and correct what isn't what you meant. The
export passes conformance on the first day, except for what couldn't be followed.

## Trial

The four apps tried it by hand on 2026-12-28. Each took one slice or one new module, wrote its spec, and built one
action from it. The tools don't exist yet, so conformance was judged by reading, or with a script.

| App | What it tried | What it showed |
|---|---|---|
| **social network** | Replies, then editing one | The spec was written in 11 minutes, and the code in 6. A limit raised from 280 to 500 was found. "Blank" couldn't be written as the code means it. |
| **to-do** | Attachments, a new module from an empty spec | An error message that a beginner couldn't read: "deadlock". A guard that could never refuse, and TLC said "no error". Two rules of the plan were missing from the spec, and so from the code. |
| **shop** | A refund over two payments | An agent built it from the spec alone in 13 minutes, with no difference in 32,256 calls. TLC said "no error" when an action never ran, and when no order was ever paid. It stopped on the tax of a 360.00 order. |
| **print farm** | Assigning a job to a printer | The flow needed 80 lines copied from the other module. TLC refused limits of 2^53−1. A wrong factor, shared by a guard and its rule, stayed proved: only conformance would find it. |

**A checker in Ruby, beside TLC.** A sketch read and checked the ferry's spec and the five that the apps wrote.

- **It reached the same number of states as TLC on all six,** up to 4.1 million. On thirteen variants, most with one
  guard removed or changed, both gave the same verdict.
- **It was wrong twice.** It took an action as possible that TLC rightly found impossible. And it didn't check the rules
  on the initial states, which Sophie found in her review. Both are corrected. The runs above had not shown the second
  one.
- **It is slower.** The largest spec took 15 min 31 s with one worker. TLC took 3 min 14 s with four, as its author
  reported.

**What was tried after that,** each on a small case written by hand:

- With TLC: an answer that a later part uses, postconditions checked on each step, one step from chosen states, a call
  compared with its own branch, an imported spec that changes, and `NotCompared`.
- On Pinky: the values that a raised limit drops, two flows that agree on every value the search tries, and the parts of
  a real flow with six parts compared with its spec. Dropping, adding and swapping a part were found.

**What Sophie's second review found was tried again,** with TLC for the spec, and Pinky for what the code does. The
wrong `Checkout`, the deposit that changes nothing, the two passes, the stuck payment and the emoji all gave her result.
So did the new forms, each with a correct twin that passes. On Pinky, the ledger, the crew's guards and the closed quote
did too.

**What wasn't tried on Pinky itself:** writing the checks on calls from a spec, the export and its choice of values,
conformance of whole flows, of sums, of `Init` and of the environment, that a guard marked `NotCompared` was seen to
refuse, and an app's process for holding a defining change.

**What Sophie's third review found was tried too.** With the constant, TLC refuses 2,026 of the 5,065 calls of `Board`
that it tries as `:invalid_input`, which are those with 0 and 501. The sketch of conformance was changed to take every
whole number. It proves that the ferry does the same as its spec, and finds a limit of 499, of 501, or none. The app
itself refuses -1, 0 and 501 with that code. The sketch takes the inputs from the Ruby operation. It doesn't read the
`ASSUME` or the branches of `Operations` yet. With the mistake at 10 in both the action and the code, TLC and the
comparison of the action found nothing, and checking the `_ensures` on the code found it. The sketch checks one or the
other, and not both at once. Conformance has to do both: with a correct module and a wrong action, only the comparison
of the action finds the difference.

**The apps' trial specs need a change to be compared.** Each input needs its constant. Three of the four apps took some
ranges from the `.cfg` alone, and the fourth fixed some inputs.

## Prior art

**The sketch.** It has 75 lines for the export, 20 to read SANY's XML and 89 for conformance, on Pinky at `5723913`,
with TLC and SANY 1.8.0. At first it read TLA+ through SANY. It covers one aggregate, whole numbers and operations, and
nothing else: no flow, no text, no slice of several aggregates, and of the report only its counts and runs. The scripts
are in the pull request.

- **The round trip holds:** the three operations of the ferry are proved the same as their export, in 0.2 seconds.
- **TLC agrees with Pinky's search:** with one sailing, both reach 49 states. With two, the search reaches 941, and so
  does TLC when the ids are taken in order. With ids in any order, TLC reaches 989. The constraint for these counts was
  one step too long: TLC then counts the same states, but also checks the rules one step further.
- **The other two kinds of change** were tried on the same module. The refactor and its slip were compared with the
  export of the code before it. The extension was tried with TLC: with only `Board` changed and no requirement, it
  passes.
- **Reading and checking TLA+ in Ruby** was a second sketch, on Ruby 3.4 without YJIT, on a machine in use. It takes 274
  lines, 110 of them for the reader. It knows nothing of "eventually", and can't read a text with an emoji yet. It
  doesn't read `INSTANCE` yet.
- **The report's numbers** come from a module with three planted mistakes. Its layout and its `Next:` line were written
  by hand.
- **An invariant can hold everywhere and still be open.** With the ferry's rule loosened and its guard intact, no
  reached state breaks the spec's invariant. But the module's rules allow a sailing with 1 place and 2 aboard.
- **The forms not in the sketch** were written by hand and run through TLC: a flow whose second part starts from the
  state after the first, a flow that uses another module's spec through `INSTANCE`, requirements in a file of their own,
  the environment, an effect not followed, texts, and "every sailing eventually departs".

The table of slices and the count of what the prover follows come from the four apps at `be98474` (print farm),
`95823e0` (shop), `331cfd9` (social network) and `587e471` (to-do).

**The prototype's visions** (`pinky-shop-sample` at `8759418`; read for reasons, no code taken).

- **Kept:** the three statuses, and a name reserved with its meaning (`vendor/pinky/lib/pinky/vision_report.rb`,
  `app/visions/coupons.rb`); the count of states that break a rule; `retire` with the ratchet; and a report that isn't a
  failure (`vendor/pinky-visions/README.md`).
- **Changed:** see the table under Motivation. The coupon rules that had to stay in a document are mentioned at the top
  of `app/visions/coupons.rb`, and the merge driver is in `.gitattributes`.
- **Changed:** `retire` took only a name, in the file that the rules were in. Here it needs a reason and an approval.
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
check a spec for all values, where `pnk spec` tries a few. Nothing here prevents an app from using it.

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
- **Lamport, *Specifying Systems*, on what a check can miss.** A step that changes nothing is a stuttering step (§2.2,
  p. 17), and a formula shouldn't depend on whether there are some (§8.1, p. 90). So a call that changes nothing needs a
  check of its own. One spec implements another when each of its steps is a step there, or changes nothing there ("step
  simulation", §5.8, p. 63). So an environment has to allow each step that really happens. Weak fairness says that an
  action that stays possible forever has to happen (§8.4, p. 98). With a constraint, TLC may miss a broken "eventually"
  (§14.3.5, p. 247), and with a view, it "may stop before it has found all reachable states" (§14.3.3, p. 244).
- **Abadi and Lamport, "The Existence of Refinement Mappings" (Theoretical Computer Science 82(2), 1991).** To show that
  a system implements a specification, map its states to the specification's, and show that each step is a step there.
  The three layers are two such steps. Here the mapping is by name, one to one. **Departure:** for them, a system that
  does less still implements its specification, as far as safety goes. Here, an operation that refuses what the spec
  allows is open, because a ferry that turns everyone away is no use.
- **Newcombe and others, "How Amazon Web Services Uses Formal Methods" (CACM 58(4), 2015),** read in the authors'
  version of 2014. An engineer added a feature to an existing specification, and the model checker found a subtle bug in
  the first design. That is steps 3 and 4. **Departure:** they check the design and not the code. Step 7 adds the code.
- **Lamport, *Specifying Systems*, on composition:** a system's specification is its initial states and its next-state
  relation together. So conformance compares both, and not only the actions.
- **Meyer, "Applying 'Design by Contract'" (1992).** The spec is a contract that somebody else wrote. An implementation
  may not ask more of its caller, nor promise less.
- **Saltzer and Schroeder, "The Protection of Information in Computer Systems" (Proceedings of the IEEE 63(9), 1975),
  separation of privilege.** A mechanism that needs two keys is stronger than one that needs a single key, since the two
  can be given to different people. Here the keys are the spec and the code.
- **Jackson, *Software Abstractions*, the small scope hypothesis.** It is why checking a spec with a few values is worth
  it.
- **Evans, *Domain-Driven Design*, bounded contexts.** A model is only consistent inside its boundary. So the slice
  stops there, and a spec covers one module.

## Alternatives

1. **Do nothing.** The rules stay in the code that they judge, and whoever changes one can change both.
2. **A spec in Pinky's own words,** with an export to TLA+. Easier to learn, and Pinky could prove it for all values.
   But it would be a new language with one tool. TLA+ has a reference, books, and a checker that already does time and
   messages. It could also read the module's own constants, and both would move together. Sophie considered this one
   first, and chose TLA+.
3. **Only one layer of spec,** with the actions and what must hold in the same file. One file fewer. But whoever changes
   an action then edits the rule beside it, and nothing starts from the need.
4. **The spec and the code in one change.** `main` would always do what its spec says. But whoever writes the code could
   then change what is asked, in the same change.
5. **Pinky's own checker for TLA+, instead of TLC.** No Java, and no limit of 32 bits, so a shop's real amounts could be
   tried on the design. A sketch of 275 lines reached the same number of states as TLC on six specs. But it was wrong
   twice: it took an impossible action as possible, and it didn't check the initial states. The comparisons with TLC had
   not shown the second one. A checker that might say "no error" where TLC finds one is a worse price than installing
   Java.
6. **An agent may draft the requirements too,** and a person approves. Less to write. But a wrong requirement that is
   approved too quickly is hard to notice later.
7. **Signing in v0.1.0.** It would close the gap from the start. Sophie found it too much for a first version.
8. **Alloy.** Lighter, with a good way to show counterexamples. TLA+ fits better, because an action has the shape of an
   operation.
9. **Only a ratchet on the module's own rules,** the first draft of this RFC. It compares a module with its own past, so
   it misses a guard and its rule loosened together. And it can't say anything about code that isn't written. It is now
   the part that covers modules without a spec.
10. **Check traces instead of proving.** It works for any code. But it sees only the runs that happened.
11. **Fail `pnk check` until the spec is all built.** One command fewer to know. But then nothing half built could be
    merged, and an agent would see the same exit code from its first line to its last.
12. **Generate the module from the spec.** `decide` and `evolve` could be, for simple actions. But names, messages,
    events and answers aren't in the spec, and generated code is one more thing to maintain.
13. **Rules that people follow to connect the specs.** Earlier versions of this RFC had seven. Reviews still found five
    ways for a mistake to pass or a correct app to fail: a second variable along a chain, the other branches of a spec
    in between, a flow that another spec sees only half of, a copied part with another limit, and a branch that someone
    forgot.

## Unresolved questions

None blocks this RFC. Two are answered by building it:

1. **Can the export choose good values?** Issue 2 measures it on the four apps. If it can't, a person writes them, and
   `pnk spec` says which actions never ran.
2. **What does comparing flows cost?** Issue 6 measures it on an app where every write is a flow, and sets the budget.

## Discussion

### The first draft

The first draft (`9def329`) treated the module as the spec, and put the ratchet on `pnk diff`. **Sophie (decider)** then
made clear that people write the spec before any module exists. She chose TLA+ checked by TLC, asked that Pinky export
the part of an existing system that concerns a state, and put all of it in v0.1.0. The RFC was rewritten.

All four leads had approved the first draft, none of them as final. What they said still counts here:

- **chirp (lead)** changed a constant from 280 to 500 on its real app. No sentence and no rule changed, and every proof
  still passed. **printfarm (lead)** and **storefront (lead)** have the same case. This is now the main argument for
  conformance, which finds it: the number is in the spec. For modules without a spec, `pnk diff` shows the constant.
- **printfarm (lead)** wanted a machine that allows more to show, and widened limits too. Taken: both are compared with
  a spec, and shown without one.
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
leads' own specs.

### The trials, and Sophie's decisions

**All four leads first preferred Pinky's own checker,** with two conditions: a spec is checked again only when it
changes (raised by chirp), and Pinky refuses what it can't read and never guesses (raised by tickoff). storefront asked
that Pinky's tests compare it with TLC on real specs. All taken.

**Sophie (decider)** settled three more points:

- **The ratchet covers every module,** with or without a spec. printfarm asked for it: its search had been made smaller
  on a branch, and only a reader noticed.
- **A changed constant is shown, and never judged,** where there is no spec. storefront and tickoff asked for it.
- **Defining the spec is separate from implementing it.** In her words: "This is a guarantee that the agents are not
  'cheating' the specs". Until then, an extension changed both in one pull request. An agent may draft a change to the
  spec, a person approves it, and it is never the agent that implements it.

**What the leads found, and what changed:**

| Finding | From | Now |
|---|---|---|
| "No error" when an action never ran | storefront, printfarm | `pnk spec` fails, and names it |
| A guard that can never refuse | tickoff | `pnk spec` lists it |
| Numbers above 32 bits | storefront, printfarm | A limit of TLC. The report names each limit that was never tried. |
| Too many values to try, or the wrong ones | printfarm, storefront, chirp, tickoff | The export chooses few, around the limits. Not tested yet. |
| Nothing says how another module's records start | printfarm | Through the environment, with a few to try |
| "Any state its rules allow" is too loose for orders | storefront | The export says so, or uses the other module's spec |
| A flow across two modules has no home | printfarm, storefront | In the module that declares it, through `INSTANCE` |
| A flow that the search can't reach | storefront, chirp, printfarm | Compared from the states that the rules allow |
| Two parts on one aggregate | storefront | Each starts from the state before it |
| `UNCHANGED` in a part, and `ensures` | printfarm | Both have a rule |
| A read in a flow was left out | chirp, tickoff | Exported and compared |
| "Blank" | chirp, tickoff | Comes with Pinky |
| A lower level didn't count | printfarm | It goes backwards |
| A rule that the plan has and the spec doesn't | tickoff | Named under "What conformance can't see" |
| Who may call | printfarm | Named as not compared |
| The report: one row per cause, fewer done rows, a `Next:` that can point at the spec | all four | Taken |

**Not taken:** finding which reads answer a field, a dry run of a call, and rules checked against a table of cases
(tickoff). None compares code with a spec.

### Sophie's review

**Sophie (decider)** asked for changes before accepting. All of her findings were right, and all are taken:

| Her finding | Now |
|---|---|
| Joining actions isn't running them in order | Each part of a flow starts from the state that the one before it left. |
| Comparing actions doesn't show that the code satisfies `Init` and `Next` | Conformance has four parts, and compares whole steps. |
| Two implementations of one loose spec can differ | `pnk diff BASE --refactor` compares the code with the code before it. |
| Proved to searched isn't backwards | It is, in every module. |
| The constraint for TLC allowed one step too many | It is `TLCGet("level") <= 5` for 5 steps. |
| The crew's place: changing `Board` alone passed, and `ChangeFerry` broke the need | The example now starts from the requirement. |
| Three explicit layers | See "Three layers". |

**The leads agreed, each with something from its trial:**

- **chirp** and **storefront** saw a spec loosened without a rule being touched: a narrower environment, a different
  `Init`, smaller values. So all of these are on the defining side, and are shown apart.
- **chirp** asked that rules about a step reach the code: its two most useful ones were of that sort. They do now.
- **storefront** showed that the one rule that guards its money is a sum, which the code was never compared with. It is
  now, one step at a time.
- **tickoff** pointed out that its lost rules were requirements that nobody had written, one of them about which refusal
  a person sees.
- **printfarm** proposed that only a person writes the requirements. Sophie chose this.

### Her last answers and issues

**Sophie (decider)** settled what was still open:

- **TLC checks a spec,** with Java kept to the checks. She had chosen Pinky's own checker first, and TLC in her review.
  Three leads had moved to TLC by then, and storefront accepts it: its real amounts are proved on the code.
- **Only a person writes the requirements.** An agent may draft the behaviour.
- **When a raised limit drops values,** `pinky.yml` can keep them, or accept the loss with a reason.
- **A signed approval is the design, but not for v0.1.0.** In her words: "This is a lot for a 0.1.0 version. Let's skip
  the signing for now but we still want to plan for it eventually." Everything else that the core loop doesn't need
  moved out of v0.1.0 as well.

**She also filed eight issues on this RFC.** All were right:

| Issue | Where it is answered |
|---|---|
| #145: a raised limit drops values that the search tried | "The ratchet" and "Loosening it" |
| #151: a read's answer can decide what a later part stores | "Flows", and the table of the export |
| #152: a postcondition exported as a comment is lost | "Exporting a slice" |
| #153: one step from some states isn't every run | "Conformance" |
| #159: another argument can satisfy `Next` | "Conformance" |
| #160: a search that finds nothing isn't the same | "A refactor" |
| #161: a sentence doesn't name one rule | "Loosening it" |
| #162: a change in an imported spec | "Checking a spec" |

**The leads' last points:**

- **chirp** had a blocker: a guard that the part of TLA+ can't express would keep seven flows open for good.
  `NotCompared` answers it. chirp asked that the guard be seen to refuse once in the app, and not in each flow, since
  six of its flows never reach a refusal. It then asked for the same for a field, and for the requirements that read it.
  Both taken.
- **storefront** found that its rule about payments needs a second requirement, and asked that a break from an unreached
  state read as unconfirmed. Both taken. Its model also starts from every state and not from some, which is now how the
  comparison works when they fit.
- **tickoff** gave a real flow where an answer decides where a task goes (#151). It is the second example under "Flows".
- **printfarm** asked what the implementer does when a new feature makes the search cover less, and that the `Rakefile`
  and `bin/` be protected. Both taken. It also tried a definition for each input on its own spec, and found that only
  the export could write so many. They are constants now (see "Sophie's third review").
- **tickoff** pointed out that a refusal's code is compared, and only its words aren't. Taken. It also noted that an
  input's limits can hide a dead guard, which is why the list of conditions that never refused matters.
- **storefront** asked that the limit on its sum be named once. Taken, under "What conformance can't see".
- **All four** land their changes without pull requests. So the guarantee is no longer worded in terms of them.

### Sophie's second review

She asked for changes again, on the version that the leads had approved. **Every finding was right.** The maintainer and
the leads had missed them, except for one: the text said that a newly exposed operation isn't compared, and they had
accepted that as a limit. In her words: "The most important remaining problem is the distinction between a call and a
state transition."

| Her finding | What changed | Where |
|---|---|---|
| A postcondition can still disappear | Every call is checked, part by part, and not only the steps | "A call and a step" |
| Exposing an operation changes what can happen | What can be called alone is compared, in both directions | "Conformance" |
| The environment can hide what really happens | It changes any number of records at once | "Exporting a slice" |
| A bound on steps can't show "eventually" | Such a rule needs every state, or the answer is "can't tell" | "Checking a spec" |
| An approval has to stay and to go | `accept:` stays, and `lower:` works once | "Loosening it" |
| The crew's seat needs more than two guards | The example adds the two rules | "An example, from start to end" |
| An answer isn't input from the caller | The part that takes it checks it | "Flows" |
| TLC and Ruby count an emoji differently | Such a text is refused | "The part of TLA+ that Pinky reads" |

### Sophie's third review

She found one more blocking problem. The text gave each input a definition, `Board_passengers == 1..500`, for three
things at once: what can be asked, what is allowed, and what TLC tries. So no call was ever out of range, and
`:invalid_input` could never be seen. She asked for three separate things: "the full raw input universe", "the labelled
valid-range predicate" and "a declared finite sampling constant". **All three taken,** in "The numbers allowed, compared
and tried". The maintainer had written the definition to answer #159, and the leads had approved it.

Copilot's review of the same version found another gap: an `_ensures` was only checked by TLC, with the values it tries.
**Taken:** it is checked on the code too, under "Conformance".

**Two reviews meant to break the text** came next. The first found five more places where a check could pass and its
promise be false: a design that TLC found broken could pass `--strict`, a flow's limits were only searched, two changes
could lose a tried value, an environment had no level, and nothing said how an operation that creates is written.

The second looked at those corrections too, and found seven more. **All taken:**

| Finding | Where it is answered |
|---|---|
| Ruby and TLA+ divide differently by a negative number | "The part of TLA+ that Pinky reads" |
| A design-only requirement could hide a mistake in another one | "Conformance" |
| A `.cfg` can merge states, and so hide a stuck payment | "Checking a spec" |
| The contract file that was checked may not be the one that lands | "The ratchet" |
| A caller can't give an id that isn't made yet | "The numbers allowed, compared and tried" |
| One `lose:` could be used twice | "Loosening it" |
| `BoardTwice` boarded a sailing that had departed | "Flows" |

**Three leads then asked for changes,** each after a review by another model. All are taken:

| Finding | From | Where it is answered |
|---|---|---|
| The parts of another module's flow weren't checked | storefront | "A call and a step" |
| Two sentences disagreed on when `--ratchet` needs `pnk spec` | storefront | "Checking a spec" |
| Retiring an operation had no order that passes | storefront | "Loosening it" |
| A guard that the export couldn't follow could be "done" | printfarm | "Exporting a slice" |
| The form that uses another module's spec didn't run | printfarm | "Flows" |
| A narrower `Spec` could hide a mistake | storefront | "Checking a spec" |
| An id from another store broke a correct spec | chirp | "The numbers allowed, compared and tried" |
| One part's answer could need several names | chirp | "Flows" |
| A new name for a field or a status had no order that passes | chirp | "Loosening it" |

**A third review meant to break the text** looked only at those corrections. It found eight more places. **All taken:**

| Finding | Where it is answered |
|---|---|
| TLC doesn't check the `ASSUME`s of a spec that another one uses | "Flows" |
| An operation of an imported spec wasn't checked with this spec's values | "A call and a step" |
| A plain id can be of another kind | "The numbers allowed, compared and tried" |
| A new build of Pinky could keep the old build's result | "Checking a spec" |
| Retiring a public operation could ask to delete a part that a flow needs | "Loosening it" |
| A contract file could remember what was only tried on the way | "The ratchet" |
| A rule that the export couldn't follow had no open row | "Exporting a slice" |
| The contract file also depends on the last result of `pnk spec` | RFC 0008, "The contract file" |

**Two leads then found that the text gave a plain id two different sets,** and that neither was enough. It has one rule
now:

| Finding | From | Where it is answered |
|---|---|---|
| A field can hold ids of two aggregates of the same spec | chirp | "The numbers allowed, compared and tried" |
| An id of another aggregate got `:not_found` instead of `:invalid_input` | chirp | "The numbers allowed, compared and tried" |
| A payment that names an order broke a correct shop | storefront | "The numbers allowed, compared and tried", "Flows" |
| An id of a third spec, or one that the other spec has already, broke a correct shop | storefront | "Flows" |
| A filter in `Next` could hide a mistake | storefront | "Checking a spec" |
| A saved result with no Git revision could count for another build | tickoff | "Checking a spec" |

**A fourth review meant to break the text** looked only at the rules on ids. **Both findings are taken:**

| Finding | Where it is answered |
|---|---|
| Two specs that reach the same aggregate could each have their own records | "Flows" |
| A branch that a spec in between writes out was lost, or took ids that aren't made yet | "Flows" |

**Sophie then chose one rule for how specs connect,** in place of those that people would follow. tickoff had found that
nothing checked for a second variable along a chain, and its sentence is in "Flows". The other open points are in the
build issues.
