# RFC 0016: The spec comes first: TLA+, the slice, conformance

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#134
- **Amends:** RFC 0007 (an app can have a specification apart from its code), RFC 0008 (two commands, and what the
  contract file records), RFC 0012 (`pinky.yml` gains `spec:`), RFC 0013 (the folder `spec/`)
- **History:** draft 2026-12-28 · discussion 2026-12-28 (rewritten 2026-12-28, after Sophie settled what the spec is)

## Summary

A person writes what a module must do before the module exists, in TLA+, and TLC checks that design. An agent then
writes the Pinky module. From then on, `pnk check` compares the module with its spec, operation by operation, and a
module that does anything else fails. That comparison is called **conformance**, and it is the ratchet: only a change to
the spec can loosen it. A new feature rarely starts from nothing, so `pnk export tla` writes the first version of the
spec from the code, for the state that the feature touches and no more. All of it is planned for v0.1.0.

## Motivation

Sophie: "Humans write the spec first, and agents write the Pinky modules based on the spec." And then: "use that spec as
a ratchet during the development".

Today, Pinky checks a module against the rules written in that same module. Whoever writes the code also writes the
rules, so three things are missing:

- **A design can't be checked before it is built.** One app planned a milestone by building a throwaway model of it on
  Pinky, measuring which rules were proved, and deleting the model.
- **Nothing outside the code says what it should do.** A guard and its rule, loosened together, pass every check. So
  does a constant that both of them read. Three of the four apps have such a constant: raise the limit on a post's
  length from 280 to 500, and the rule still says "at most 280 characters", and is still proved.
- **Pinky can't check what happens over time:** that something good eventually happens, or what a message does when it
  comes late, twice or never.

## Design

### The way of working

| Step | Who | With what |
|---|---|---|
| 1. Pick the state that the feature puts at risk | a person | |
| 2. Get the spec of what exists around it | Pinky | `pnk export tla Crossings::Sailing` |
| 3. Add the feature: its actions, and what must always hold | a person | `spec/Crossings.tla` |
| 4. Correct the design until it holds | a person | `pnk tlc Crossings` |
| 5. Write the module | an agent | the spec, and what `pnk check` says |
| 6. Keep the module to its spec, at every change | Pinky | `pnk check` |

For a module that doesn't exist yet, step 2 is skipped and the spec starts empty.

### New names

| Name | Meaning | Source |
|---|---|---|
| **spec** | What a module must do, written in TLA+: its state, its actions and its invariants. | Lamport's word, shortened |
| **action** | One operation or flow in the spec: when it is allowed, and what it changes. | TLA+ |
| **slice** | The part of an app that concerns one state: what writes it, the rules about it, and what those writers need. | Program slicing (Weiser), and slicing of formal specifications (Oda and Araki) |
| **conformance** | That a module does what its spec says. | The usual word for an implementation against a specification. Each operation *refines* its action (Abadi and Lamport). |
| **environment** | What happens outside the module: other modules, outside systems, time. | TLA+ |

The first draft said "footprint", a term of separation logic for the state that one program accesses. "Slice" is closer:
it is cut out of a larger description, and it can be checked alone.

### An example, from start to end

The ferry company wants to replace the ferry of a sailing while people board. Step 2 writes this file. It is shortened
here: `Schedule` and `Depart` have the same shape as `Board`.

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

In step 5, an agent writes `ChangeFerry` in Ruby. If its guard says `<` where the spec says `<=`, step 6 finds it:

```text
change_ferry: the module refuses with :too_small, and the spec allows it
  from a sailing that is boarding, with capacity 1 and 1 aboard, given capacity: 1
```

A sketch did each of these steps, on this example. See Prior art.

### Where the spec lives

- **`spec/Crossings.tla`,** with TLC's settings beside it in `spec/Crossings.cfg`. TLA+ requires the file to have its
  module's name. A nested module, `Harbour::Crossings`, is `spec/Harbour_Crossings.tla`.
- **One spec for one Pinky module.** With one per feature, two files could describe the same state, and disagree.
- **It may cover only some of the module's aggregates.** The spec answers for each aggregate that it has a variable for.
  Everything that writes one of those has to be in it. `pnk check` lists the aggregates and the modules that have no
  spec, and doesn't fail for them. So an app can start with its riskiest state.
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

**It writes a spec once, and never again.** If the file exists, the export stops with exit code 2. `--to FOLDER` writes
a fresh copy elsewhere, to compare or to copy from. It could have been a generated file that the person's spec extends,
written again at each change. But that file would follow the code: loosen a guard, export again, and the spec has
loosened with it. A ratchet can't be written by the thing it holds.

**Two properties hold for every export,** and Pinky's tests check them on its example apps:

1. **The round trip:** a module conforms to its own export.
2. **TLC agrees with the search:** when nothing in the slice was replaced or not followed, TLC with the same bounds
   finds a broken rule exactly when Pinky's search does.

When something was replaced, TLC may find a run that the whole app can't do. The comments say where to look, and
`--depth` brings in the real thing.

### Conformance: the ratchet

`pnk check` runs it for every module that has a spec. Three things have to hold.

**1. Each operation does what its action says.** From every state that the module's rules allow, and with every input:

- where the action is allowed, the operation accepts, and the state after is one that the action allows;
- where it isn't, the operation refuses, with the code of the first condition that is false.

The prover shows this for all values, by running the operation and reading the action on the same unknowns. An operation
that it can't follow is compared by the search instead, and is then **searched**, not proved. So is a flow, since Pinky
has no proof of flows yet (RFC 0007). Its parts are compared one by one, and proved.

**2. Each invariant of the spec follows from the module's own rules.** Pinky asks Z3 whether a state can satisfy all the
module's rules and break the spec's. This way the invariant is also enforced at runtime, because the module's rules are.
Its level is the lowest among the rules of that aggregate. An invariant about several aggregates can't be a module's
rule (RFC 0004), so the search checks it.

**3. Nothing is on one side only.** An operation or flow that writes a specified aggregate and isn't in the spec fails.
So does an action that no operation carries out. Fields, limits, inputs and statuses have to be the same. A module may
have more rules than its spec: if one changes what a call does, the first point finds it.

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

#### Loosening it

**The way through is to change the spec,** in the same pull request, where a reviewer reads it. There is no option to
skip conformance.

**A lower level is not a different behaviour.** When an operation can only be searched, the check fails until someone
accepts that, as for a rule. A rule has `accept:` beside it (RFC 0008), and that goes on working. An operation has no
such place, so it goes in `pinky.yml`:

```yaml
spec:
  Crossings:
    accept:
      Board: { level: searched, because: "the prover can't follow the fare table" }
```

A flow needs none, since that gap is Pinky's.

**The spec and the module are merged together.** An action without its operation fails the check, so a spec merged alone
would leave `main` failing. The spec is the first commit of the feature's branch. It is reviewed there, before an agent
starts.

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
- **A module without a spec.** There, a constant that changes under the same sentence still passes, as with `MAX_TEXT =
  280`, `HOTEND_CAP_C = 500` or `FREE_SHIPPING_FROM = 10`. See question 3.

### With `pnk check`, the contract file and `pnk diff`

| | With a spec |
|---|---|
| **`pnk check`** | Runs conformance after the search and the proof. A difference is a finding: exit code 1. A spec that can't be read, or no Java, is 2. |
| **The contract file** | Also records each action and invariant of the spec, the level at which the module conforms, and what was skipped. |
| **`pnk diff`** | A lower level of conformance, or an action, an invariant or a whole spec that is gone, is a weakening. One that changed is shown as "the spec changed", and isn't judged: a person reads it. Comments and layout don't count. |

**The spec is what people promised, and the contract is what Pinky found.** The contract file still describes every
module, with or without a spec. In an app's own changes, `pnk diff` stays the report that RFC 0008 made it.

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
| Our own | No Java | The most to build and maintain. TLA+ gives meaning to indentation. |

**SANY, because it is the least to build, and TLC needs Java anyway.** On the ferry's spec, it takes half a second.

**What an app needs:** Java 11 or later on each machine that runs `pnk check`, and only if the app has a spec. The new
library `pinky-tla` holds the export, the reader and conformance, with one version of `tla2tools.jar` inside. So
everyone reads and checks a spec with the same tools. TLC's licence is MIT, and the libraries inside its file come with
theirs. An app adds the library for development only.

**`pnk tlc [MODULE]`** runs that TLC on `spec/`, shows its output, and prints the tests. Exit code 0 when TLC finds
nothing, 1 when it does, 2 when it couldn't tell. Nobody has to use it: the files are plain TLA+, and the TLA+ tools for
editors open them too.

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

Pinky doesn't run agents. It gives one what it needs: the spec, the guide, and `pnk check`, whose findings end with a
`Next:` line. **Done means that `pnk check` exits with 0, and that the agent didn't change `spec/`.** If the spec can't
be built as written, the agent says so, and a person changes it.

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
| 7 | **In `pnk check`, the contract file and `pnk diff`** | 5, #27, #29 | `pnk check` only |
| 8 | **Counterexamples as tests,** Pinky's first, then TLC's | 3, #29 | no |
| 9 | **The guide's chapter** | 2, 3, 5 | yes |

**The plan is all of it, in v0.1.0.** If the date has to hold, what isn't in the minimum moves to v0.2. The minimum
still covers the whole way of working, from the export to the ratchet.

**Two things the sketch taught, for whoever builds it.** Ruby's XML library, REXML, changes `Integer`, and the prover
then refuses to follow anything. So the XML has to be read in a process of its own. And one evaluator of TLA+
expressions is enough: given real values it serves the search, and given the prover's unknowns it serves the proof.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Checking the events of a running app against the spec | It needs a store on disk (RFC 0006). |
| Starting a slice from one field or one status | A rule can tie any two fields of an aggregate, so leaving some out isn't safe without more work. |
| Outside systems in the module itself | Pinky has no concept for them. In the spec, they are the environment. |
| Proofs of flows | RFC 0007 leaves them for later. Conformance gains from them when they come. |

## Contract changes

All are *compatible*: nothing here is built or released.

- `pnk export tla AGGREGATE`, with `--depth` and `--to`: new — a spec can start from what exists.
- `pnk tlc [MODULE]`: new — everyone checks a design with the same TLC.
- `spec/<Module>.tla` and `.cfg`, the names that link them to a module, and the part of TLA+ that Pinky reads: new,
  public — people write them.
- `pnk check`: runs conformance when a module has a spec — it is the ratchet.
- `pinky.yml`: takes `spec:`, with `accept:` for an operation — a lower level is accepted where a reviewer sees it.
- The contract file: records conformance and the spec's definitions — `pnk diff` can then show when either changes.
- `pinky-tla`: a new library — an app without a spec needs neither it nor Java.

## Rule changes

None is removed or weakened. One is added: a module that has a spec does what its spec says, at a level that is always
reported.

## Migration path

None is needed: a module without a spec is checked as before. To give one to an existing module, export it, read it, and
correct what isn't what you meant. The export passes conformance on the first day.

## Trial

Not started. While this RFC is discussed, the four apps try it by hand, on one slice and one new action. What they find
goes here before the RFC is accepted.

## Prior art

**The sketch.** It has 75 lines for the export, 20 to read SANY's XML and 89 for conformance, on Pinky at `5723913`,
with TLC and SANY 1.8.0. It covers one aggregate, whole numbers and operations, and nothing else: no flow, no text, no
slice of several aggregates, and no report for an action without an operation. The scripts are in the pull request.

- **The round trip holds:** the three operations of the ferry are proved the same as their export, in 0.2 seconds.
- **TLC agrees with the search:** with one sailing, both reach 49 states. With two, the search reaches 941, and so does
  TLC when the ids are taken in order. With ids in any order, TLC reaches 989.
- **The forms not in the sketch** were written by hand and run through TLC: a flow as two actions joined, a part of
  another module, the environment, an effect not followed, texts, and "every sailing eventually departs".

The table of slices and the count of what the prover follows come from the four apps at `be98474` (print farm),
`95823e0` (shop), `331cfd9` (social network) and `587e471` (to-do).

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
  specification, as far as safety goes. Here, an operation that refuses what the spec allows fails, because a ferry that
  turns everyone away is no use.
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
   messages. Sophie considered this one first, and chose TLA+.
3. **Alloy.** Lighter, with a good way to show counterexamples. TLA+ fits better, because an action has the shape of an
   operation.
4. **The ratchet on `pnk diff`,** the first draft of this RFC. A change that weakens a rule would have failed until it
   was recorded. It compares a module with its own past, so it misses what the leads found: a constant raised, or a
   guard and its rule loosened together. And it can't say anything about a module that isn't written.
5. **Check traces instead of proving.** It works for any code. But it sees only the runs that happened.
6. **Generate the module from the spec.** `decide` and `evolve` could be, for simple actions. But names, messages,
   events and answers aren't in the spec, and generated code is one more thing to maintain.

## Unresolved questions

1. **Is a person's spec readable six months later?** The trials say how it reads, and which exported parts had to be
   rewritten.
2. **Should an action be allowed to wait for its operation?** Today the spec and the module are merged together. A list
   of planned actions in `pinky.yml` would let a spec be merged first. It could also become a place to hide.
3. **What about modules without a spec?** The contract could also record the constants that a rule reads, a machine's
   moves and the fields' limits, so that `pnk diff` shows them. The maintainer leans towards no: the answer to a rule
   that matters is a spec.
4. **Is Java acceptable** on every machine that checks an app with a spec?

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
- **Pending rules,** which tickoff, storefront and printfarm wanted, are gone. A rule that comes before its code is now
  a line of the spec.
