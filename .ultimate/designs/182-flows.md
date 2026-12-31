# #182: flows, the environment and rules about several aggregates, compared with their spec

**Verdict:** build it in four pull requests. The first needs no new engine. It reads what each part of a flow is given, and that catches every flow on the issue's lists. The other three play real calls from shared start states. Together the work is large.

## Size, and what it builds on

**Large, in four pull requests of medium size.** The reading part is small, because Pinky already compares each part alone (#181) and the list of parts. Playing real calls from start states across several aggregates is new. So is the wording of what such a call shows.

- **A patch, not a restart.** It builds on what is on `main` and in review:
  - `Conformance::Parts` compares each `X_allowed` and `X_after` with its operation, by proof. 6a and 6b add real calls when the prover can't follow.
  - `Conformance::Declared#parts` compares the parts and their order. `#stored` finds which parts a new value rests on. `#limits` compares a flow's `invalid_input` conditions with the code's limits, for every number. `#answered` checks the kind of an answered id.
  - `Connection` refuses a branch that takes fewer ids than a caller can give.
  - `Tries` makes real calls from the states that the search reached. `Proof::Reached#systems` keeps whole system states.
  - The open branch "Specs: compare halves of flows" adds a row for half of another module's flow. These pull requests come after it lands. Both touch `parts.rb` and `declared.rb`.
- **What it lets us delete:** the two `FLOW` reasons ("Pinky can't compare a whole flow yet (#182)") in `parts.rb` and `declared.rb`. It also deletes the case in 6b that leaves a rule open for "a flow that changes a record in two parts".
- **A setting or a prompt alone won't do.** Nothing in Pinky reads what a part is given today.

## What is compared

### A flow

A Ruby flow holds only `part` and `ensures`. `FlowRun` plays it the same way every time: it checks the flow's input, plays each part in order, passes on the answers by name, and checks the flow's rules at the end. So a flow's behaviour comes from four things:

1. **Its parts.** Each part is compared alone already, for every state that its module's rules allow (#181).
2. **The list of parts, and their order.** This is compared already (`Declared#parts`).
3. **What each part is given.** This is new, and it is the core of the issue. In the spec, after its `LET`s are put in place, each part's `X_allowed`, `X_after` and answers have to get:
   - **the state of the variable** that the last earlier part changed (`order_1`), or the variable itself when no earlier part changed it (`order`);
   - **for each input,** the flow's parameter of the same name when the code takes it from the caller. When the code takes it from an earlier part's answer (`Slice::Part#takes`), it is that part's answer definition, given that part's state. A part that this spec doesn't have (half of a flow) gives a parameter from an open set, as #186 already requires;
   - **for each variable,** a new value that is the `_after` of the last part that changes it.

   This is compared by reading only, with the same tree on both sides, so it is exact. When it differs, the row names the part, the input and both sides.
4. **The flow's own rules,** in Ruby (`ensures`), and `Flow_ensures` in the spec. These need real calls (see below).

**If the first three agree and the parts are proved, the whole flow does what its action says,** for every state and every input. The reason is that a flow has no code of its own between its parts.

### The environment

`Environment` has three kinds of branch, and each gets its own row:

| Branch of `Environment` | Compared how |
|---|---|
| Another module's operation or flow, written out (tickoff's `Tasks` has five) | Like a flow of this module: its parts, their order, and what each is given |
| `Neighbours_change`, the export's "any record that its rules allow, any number at once" | By reading: every call of another module that writes these records keeps their rules (that module's own rows give the level), and writes nothing else that this spec has. No calls |
| Anything a person wrote by hand, narrower than that | Real calls of each operation and flow of other modules that write these records. The state before and the state after have to satisfy the branch |
| The variables in `Outside` | Not compared. The row says so (RFC 0016) |

A call of another module that writes a record of this spec, and that no branch allows, stays an "outside" row, as today.

### A rule about several aggregates

This covers the requirements and invariants that read more than one variable, rules about a step over several variables, and each `Flow_ensures`. Each is compared **one step at a time**, as RFC 0016 says. From each start state, Pinky plays every call that writes a record of the spec, and checks the rule on the state before and the state after.

## From which states, and with which calls

**One set of start states and calls for each module with a spec, shared by all its rows.** That set has two kinds of state:

1. **Reached:** every system state that the app's own search reached (`Proof::Reached#systems`), with the run that leads to it.
2. **Made from the rules:** records of each kind that the calls touch. Each field gets the values that the search tries, and there are up to `per_kind` ids of each kind, and one id that is in no record. Pinky keeps only the states where the module's rules hold, and the requirements that are compared with the code. When there are more than the budget allows, they are picked with RFC 0023's shuffle, the same on every machine.

- **A "design only" requirement never limits the start states.** A requirement that is open doesn't either. Both rules come from RFC 0016.
- **The calls from each start** are every branch of `Operations`, and every operation and flow of another module that writes a record of the spec. Their inputs are the ids of the start, an id from elsewhere, an id of another kind, the values that the search tries, and one value past each limit.
- **The code is played,** through `Transition` and `FlowRun`. A flow plays on a store that holds the records of the start state. This is a version of 6a's `Call::Kept` with several records. The spec's action is evaluated only where a part isn't proved, since evaluating is about 40 times slower than playing (see "Cost").
- **Because all rows share the same states and calls,** a rule that rests on another one was always tried on the same states and calls.

## What each row says

| Row | When |
|---|---|
| **done, "every run within these limits"** | The app's search reached all its states: its last step found no new state, and it left no input out. The rule was checked after every call from every one of those states. The row then gives the limits: how many records of each kind, and which values of each input |
| **done, searched, "one step from S states, C calls"** | No tried call breaks it, but the states don't cover every run. The row says how many states were reached by a run and how many were made from the rules. It never says "every run" |
| **open** | A call from a reached state breaks it. The row shows the run |
| **open, unconfirmed** | A call breaks it only from a state that was made from the rules, which no known run reaches. The row shows that state. `Next:` gives both causes: the code is wrong, or a requirement is missing, which only a person can write (RFC 0016) |
| **open** | No tried call got through, or the spec has no value for a real call |

- **"Every run" never rests on values that were left out.** In #153, the states 0, 1, 2, 4 and 5 miss the 3. The search from the empty store does reach 3, so with no step limit it finds the break. With a step limit too short to reach 3, the row says "one step from …" and nothing more.
- **Today, only printfarm's `PrintQueue` gets "every run".** I measured each app with 1 record of each kind and up to 50,000 states. `PrintQueue` was the only one whose search found all its states: 42 states, 12 steps. tickoff stopped after 7 steps, chirp after 6 and storefront after 3.

## How a flow's row rests on its parts' rows

**A flow's level is the lowest level of what it rests on,** as decided:

- **each of its parts:** proved, or searched by real calls (6a);
- **what each part is given:** read and exact, so it never lowers the level. If it differs, the row is open;
- **its limits and kinds** (`Declared`): read;
- **the flow's own Ruby rules,** at the level that the app's search gives them, which is searched;
- **its spec `Flow_ensures`,** by the real calls above.

**The level is "searched" in all cases.** RFC 0016 says so ("A flow is searched"), and 50 of the 56 flows have Ruby rules, which are only searched. The row still shows each part with its own level, so that "searched" doesn't hide what is proved.

If a part is open or not built, the flow is open or not built, and the row names that part. Until all of this is built, the row stays open and says that its parts are the same, as decided.

## The shapes of the four apps

These counts come from the apps' code, loaded from read-only copies. The column "fit" gives the flows whose every start state, with one record of each kind and the default values, fits in 20,000 calls.

| App | Flows | Over several aggregates | Over several modules | Same record changed twice | With Ruby `ensures` (rules) | Most parts | Fit |
|---|---|---|---|---|---|---|---|
| storefront | 9 | 8 | 8 | 2 | 8 (22) | 4 | 1 |
| chirp | 28 | 28 | 24 | 0 | 28 (62) | 9 | 16 |
| tickoff | 18 | 18 | 18 | 1 | 13 (29) | 5 | 11 |
| printfarm | 1 | 1 | 0 | 0 | 1 (1) | 2 | 1 |

- **Rules about several aggregates in the code** are the flows' `ensures`: 114 in all. The export writes them as `Flow_ensures`.
- **Requirements about several aggregates, written by people:**
  - chirp's trial spec has 2 rules about a state (`Reply_3`, `Reply_4`) and 3 rules about a step (`AnswersLive`, `OnlyAuthorChanges`, `NoReplyAcrossBlock`).
  - tickoff's has none.
  - storefront's money rule and the requirement that supports it are in RFC 0016's trial, and not in its repository.
  - printfarm has none.
- **A fresh export of one aggregate per app** gives these flows:
  - storefront `Sales`: 8 flows, with `Neighbours_change`;
  - chirp `Posts`: 9 flows, with `Neighbours_change`;
  - tickoff `Tasks`: 6 of its own, and 5 of other modules written into `Environment`;
  - printfarm `PrintQueue`: 1 flow, with `Environment == FALSE`.

  Every exported flow has the form above: `LET`, then the flow's own `invalid_input`, then each `_allowed` in order, then `var' =`. So what each part is given can be read in every one of them.
- **Some records have too many possible states to try every one.** One storefront `Order` has 17 fields, so the values that the search tries make 125,000,000,000 records. One printfarm `Printer` has 2,800,000,000,000. For these, the start states are always a sample.

## What can't be followed, and what the row says then

| Case | Row |
|---|---|
| A spec flow that isn't in the export's form, such as chirp's trial spec with `accounts_session[session_id].account_id` in its `LET` | open: "Pinky can't read what each part is given here", with the line. `Next:` says to write it as the export does (decision 4) |
| A part that the prover can't follow | the part is searched (6a), so the flow is searched |
| `NotFollowed` or `NotCompared` in a part | as for the part: open, or "done, except …" |
| An answer whose value Pinky can't follow | open, with the answer's name. It is never turned into an input from the caller (RFC 0016) |
| Half of a flow | its parts here are compared. What the other parts answer or refuse is open, so a break is unconfirmed (#186) |
| Code that isn't pure, such as a `decide` that reads the store | not seen. Pinky assumes pure code (RFC 0007), and the report already says so |
| A sum over several aggregates, at real amounts | one step with small amounts, never proved (RFC 0016) |
| `Outside`, "eventually" | not compared, or "design only", as today |

## Cost, measured

These were measured on this machine while other work ran (load 9 to 21). The scripts stay out of the commit.

- **Reading what each part is given** costs about as much as `Declared` costs today. Nothing runs.
- **Playing the code:**
  - flows: 48,837 to 64,481 calls a second;
  - operations: 20,925 to 123,418 calls a second.

  These rates come from each app's own search, with 1 record of each kind and up to 50,000 states.
- **Evaluating the spec for a real call** is far slower. 6a's test compared 744 calls of `Board` in 0.86 s, and 858 in 0.94 s, both with the proof's own attempt. That is about 1,400 extra calls a second, for an action on one variable. So the spec is evaluated only where a part isn't proved. A rule is evaluated once for each different state after a call, and not once for each call.
- **Estimate:** a budget of 20,000 calls for each flow and for each writer from another module. A spec of these apps has about 10 to 25 flows and writers, which is my count from the exports and not a measurement. Playing their calls takes about 10 s at most. Evaluating the rules takes at most 20,000 / 1,400 ≈ 14 s for each rule, and less where calls lead to the same states. This is an estimate, not a measurement. PR 3 measures it on the four exports above and sets the budget, as RFC 0016 asks ("Issue 6 measures it … and sets the budget").

## The simplest version that is still good, and an easier one

**The simplest good version is PR 1 alone, then PRs 2 to 4 in order.** PR 1 already catches every flow on storefront's list and the case from #181's trial. With PR 1, the flow rows can be done at "searched", with the Ruby rules resting on the app's own search. Until PR 3 lands, `Flow_ensures` and the requirements about several aggregates stay open.

**The much easier alternative is to compare whole flows by real calls only,** from the states that the search reached, as 6a does. It needs no reading of what each part is given. It gives up a lot:
- what is found stops at what the search reaches. storefront's search covers only 3 steps, and placing an order takes 4;
- each call costs an evaluation of the spec, about 40 times slower;
- a mistake in what a part is given shows only when a tried call happens to make the two sides differ.

## Risks, and what people will see

- **People will see** new open rows on flows whose spec gives a part the wrong state or input, and new rows for the environment and the rules about several aggregates. The progress report gets no new group or word, except "one step from …" and "every run within these limits".
- **Some correct specs will be read as different.** A spec can give the same value in another way, for example a parameter that equals an answer. Pinky can't tell, so the row is open where the code might be right. The fix is to write it as the export does. It never makes a wrong flow look done.
- **The budget may be too small for storefront.** Its start states are always a sample, so it never gets "every run". That is honest, and the row says so.
- **Unconfirmed breaks may be noisy.** The trial in RFC 0016 had 1,580 of them before a supporting requirement was written. The rows show the state, and `Next:` names the missing requirement.

## Pull requests

| # | What | Size | Needs |
|---|---|---|---|
| 1 | **What each part is given:** the state, the inputs and the answers, read through the `LET`s, for own flows, halves and flows written into `Environment`. The flow's row rests on its parts and its Ruby rules. The two `FLOW` reasons go. Tests: storefront's list, #181's trial, and a flow whose limits differ by one | medium, about 300 lines and tests | "Specs: compare halves of flows" landed |
| 2 | **Start states and real calls of whole flows:** a store with several records, reached and made states, the shuffle, and a flow compared by real calls where a part isn't proved | medium | 1, 6b landed |
| 3 | **Rules about several aggregates and `Flow_ensures`, one step at a time:** what the row says ("every run" only from a search that found all its states), unconfirmed breaks, design-only never limiting the starts, what each rule rests on. The budget is measured on the four apps | large | 2 |
| 4 | **The environment:** a row for each branch, `Neighbours_change` by reading, hand-written branches by real calls | medium | 2 |

Before each one merges, the app leads review it with `review-spec-conformance`, and each finding becomes a regression test, as the issue asks.

## Decisions for @ultimate

1. **The level of a flow whose parts are all proved, and whose parts get what the spec gives them.**
   - a) "Searched", as RFC 0016 says. Almost every flow is searched anyway, because of its Ruby rules. **My pick.**
   - b) "Proved", by reading. This needs a new RFC that changes "A flow is searched". It would help 6 of the 56 flows.
2. **Where start states come from.**
   - a) The states that the app's search reached, plus states made from the rules, one set for each module. **My pick.**
   - b) Only the reached states, as in 6a. This is simpler, but deep flows never start: storefront doesn't place an order within its search.
   - c) Ask TLC to list the states of the spec, and map them back to the code. That needs Java, and a mapping from spec states back to Ruby records.
3. **When a row may say "every run within these limits".**
   - a) Only when the app's search found all its states. This uses what the search records today. **My pick.**
   - b) Also when the states made from the rules, together with every state their calls lead to, are all tried. That gives the claim to more flows, but it is a second search.
4. **A spec flow whose form Pinky can't read.**
   - a) An open row with the line, and the other flows are still compared. **My pick.**
   - b) Exit code 2, as for an action that Pinky can't read. This stops the whole module.
5. **The budget.**
   - a) A fixed number of calls, measured in PR 3, with no setting in `pinky.yml` for v0.1.0. **My pick.**
   - b) A new key in `pinky.yml`. That changes RFC 0012's settings.

## Against the regression tests on the issue

| Test (each with its correct twin) | Where it is caught | PR |
|---|---|---|
| A bug that only happens at 3 (#153) | The search from the empty store reaches 3, and the step after it breaks the rule: open, with the run. Twin: with a step limit too short to reach 3, the row says "one step from …" and never "every run" | 3 |
| A flow that changes two passes at once | Own flow: the spec gives the second part `pass` instead of `pass_1`, and what each part is given differs. Another module's flow: an `Environment` that changes one record at a time doesn't allow the step. Twin: `Neighbours_change` allows it | 1, 4 |
| A design-only rule that hides another | Design-only rules never limit the start states, so the "never more than 2" break shows. Twin: the same quota, compared with the code, limits them | 3 |
| A flow whose limits differ from the spec's by one | `Declared#limits` compares the flow's `invalid_input` for every number. The test is added if it is missing, and the real calls try one value past each limit | 1, 2 |
| A rule that rests on another, both tried on the same states and calls | One set of start states and calls for each module. The row names what it rests on. Breaking the second rule leaves the first one not done | 3 |
| #181's trial: a part given the wrong earlier state | What each part is given: the state differs | 1 |
| storefront: price and tax rate swapped in `PlaceOrder_after`, or the rate replaced by 0 | What each part is given: the inputs differ | 1 |
| storefront: `Pay` where the caller names the order | The input is a parameter, where the code takes `Capture`'s answer | 1 |
| storefront: `Refund` that captures, `Checkout` that releases units, `Charge` without `Capture` | The parts, or their order, differ (`Declared#parts`) | 1 (test only) |
| storefront: `Return` that takes the units back twice | The parts differ | 1 (test only) |
| storefront: `Return` that refunds the quantity as cents | What each part is given: the input differs | 1 |
| storefront: `CancelAndRefund` that asks `CancelOrder_allowed` of the state before the refund | What each part is given: the state differs | 1 |
| storefront: `Charge` that takes only ids of orders | `Connection` refuses a branch that takes fewer ids than a caller can give | 1 (test only) |
| storefront: a flow without `RecordPayment_allowed`, or without the read `FindOrder` | The parts differ | 1 (test only) |
