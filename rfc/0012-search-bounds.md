# RFC 0012: Search bounds an app can set

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#75
- **Amends:** RFC 0007 (how bounds are set, and which values the search tries), RFC 0008 (`pinky.yml`
  joins the public API, and the contract file records how far a search got)
- **History:** draft 2026-12-24 · discussion 2026-12-24 (revised after the first round of comments,
  2026-12-24, and after Sophie's question on where the bounds are written, 2026-12-24, and her question on
  how to choose them, 2026-12-24) · accepted 2026-12-24 (merged as PR #75) ·
  amended 2026-12-25 by RFC 0015 (the established names) ·
  amended 2026-12-28 by RFC 0016 (`ratchet:` and `defining:` in `pinky.yml`) ·
  amended 2026-12-28 by RFC 0017 (`values: field_limits`) ·
  amended 2026-12-29 by RFC 0023 (`inputs:`, and a search in part)

## Summary

An app can set three bounds on Pinky's search: the steps in a run, the aggregates of each kind, and the number of
states. It writes them in one optional file, `pinky.yml`, checked in beside `app.rb`. The app's own code says nothing
about them. An app without the file gets Pinky's defaults: 5 steps, 2 aggregates per kind, 200,000 states. The search
tries the integers it tries today, and the ones at each field's own limits. A search that stops at its cap says that it
stopped early, and how many steps it covered.

## Motivation

RFC 0007 and RFC 0008 left the bounds open until there were real domains to measure. Now there are two. With the bounds
fixed in Pinky today, which include a cap of 10,000 states:

- a to-do app, with 13 calls in two modules, is searched to the end in 320 states;
- a shop, with 7 calls in two modules, needs 41,203. Its search stops at the cap, and the app can do nothing about it.

Bounds are part of the claim (RFC 0007), so how an app writes them is part of the public API. `pnk check` needs that
settled before it can report anything.

## Design

### New names

| Name | Meaning |
|---|---|
| **settings file** | `pinky.yml`, in the app's top folder. It says how Pinky checks the app. Optional. RFC 0016 adds `ratchet:` and `defining:` to it. |
| **`search:`** | The part of it that sets how far the search goes, for the app and for single modules. |
| **`steps:`** | The most steps in a run. |
| **`per_kind:`** | The most aggregates of each kind that exist at once. |
| **`states:`** | The most system states explored. Also called the **cap**. |
| **exhausted** | Said of a search that finished: it reached every state within its bounds. The contract file and `--json` use the word; what a person reads says "stopped early" when it didn't. |
| **steps covered** | The last level the search completed. It goes breadth-first, one step further at each level, so every state reachable in that many steps was reached and checked. For an exhausted search, it is `steps:`. Model checkers call it the depth of the search, and some count states instead of steps. |

### Setting them

In `pinky.yml`, beside `app.rb`:

```yaml
search:
  states: 300_000 # every module

  modules:
    Crossings: # this module only
      steps: 6
      per_kind: 3
```

- **The file is optional, and so is every line in it.** Most apps never create it, and `pnk new` doesn't.
- **Each bound is looked up on its own:** the module's, else the app's, else Pinky's. `Crossings` above is searched with 6
  steps, 3 per kind and 300,000 states.
- **A module goes by its full Ruby name,** such as `Crossings` or `Harbour::Crossings`.
- **Each bound is a whole number, at least 1.** Anything else stops `pnk check` with exit code 2 and a `Next:` line. So
  does a key that Pinky doesn't know, a key written twice, or a module that the app doesn't have. A misspelled bound
  must not quietly leave the default in place.
- **`pnk check` reads the `pinky.yml` of the current folder,** where it finds `app.rb` (RFC 0011). It looks nowhere else. No
  option names another file or changes a bound, and no environment variable does. So every machine reads the same bounds.
- **Only `pnk` reads it.** The core doesn't, and an app in production doesn't need the file.

The bounds go from the file to the search, and then into the contract, beside what the search covered. With the file
above, for `Crossings`. On 2026-12-29, `pnk check` doesn't write the contract file yet:

```mermaid
sequenceDiagram
  actor Dev as Developer
  participant Check as pnk check
  participant File as pinky.yml
  participant Search as The search
  participant Contract as Crossings' contract file
  Dev->>Check: run it
  Check->>File: which bounds for Crossings?
  File-->>Check: its own steps: 6 and per_kind: 3, the app's states: 300,000
  Check->>Search: search Crossings, with Passes, which its flow uses
  Search-->>Check: no rule broke, finished or stopped early, steps covered
  Check->>Contract: the check passes: the bounds, whether it finished, the steps covered
  Check-->>Dev: the same, in words
```

### Why a file, and not the code

Bounds have to be **in the repository**. They are half of what "searched" claims: "held in every state reachable in 5 steps"
is weaker with 3. A change to them must show in review, and every `pnk check` must read the same ones.

They don't have to be **in the app's code**. Nothing in the domain reads them: no guard, `decide` or rule depends on "6
steps". A module says what a ferry does, not how hard Pinky looks at it. The two change at different times and for different
reasons. So the DSL has no word for the bounds, and RFC 0011's `app.rb` keeps its one job, loading the app. It stays free of
checking concerns.

**Why `pinky.yml`:**

- **YAML is only data.** `pnk` reads one file of the app's today, `app.rb`, and runs it as Ruby, because it is the app.
  A Ruby settings file would be run too, so it could read the clock or the environment and give other bounds on another
  machine. Data can't. `pnk` reads plain values only, and evaluates nothing.
- **It needs no new dependency.** Ruby comes with a YAML parser. It has none for TOML. It has one for JSON, which has no
  comments, and a bound often deserves one that says why.
- **The name says whose file it is,** and `.yml` is what Ruby tools such as RuboCop use. It isn't a hidden file, because
  it is part of what the app claims.

Its place comes from the Steepfile, which an app that wants types keeps beside its code. Its format doesn't, for the first
reason above.

### One search per module

A flow can join modules, so a module can't always be searched alone. In the ferry company, only the flow in `Crossings`
uses `Passes::UseRides`, and it needs a pass that only `Passes` can issue.

**A module is searched together with every module that flows link it to, directly or through others, under its own
bounds.** Its rules get their level from that search. Linked modules with the same bounds share one search, so an app that
sets nothing for single modules pays once per linked group. Modules that no flow links don't multiply each other's states.

**An id field alone is not a link.** Say `Crossings` kept the id of a pass, and no flow joined it to `Passes`. It would be
searched alone. That is sound, since its rules can't read the pass. But no pass exists in that search, so the field is only
given ids of the module's own aggregates, and ids of aggregates that don't exist. Nobody should read the result as a search
of the two modules together.

### The values it tries

**Integers are the union of two sets,** both kept within the field's limits:

- **-1, 0, 1 and 2,** the values the search tries today;
- **the values at the field's own limits:** each limit, and the value one inside it.

| Field | Values tried |
|---|---|
| `min: 1, max: 1000` | 1, 2, 999, 1000 |
| `min: 0, max: 100` | 0, 1, 2, 99, 100 |
| `min: -5, max: 5` | -5, -4, -1, 0, 1, 2, 4, 5 |
| `min: 0` | 0, 1, 2 |
| `min: 1` | 1, 2 |
| no limits | -1, 0, 1, 2 |

**Why both sets.** Limits alone would miss a common bug. A print farm queues `copies, Integer, min: 0` on a printer. The
invariant is "a printer has at most one active job". The guard checks that the printer is idle, and forgets that `copies`
can be more than 1.

| Values tried for `copies` | States | The overload |
|---|---|---|
| 0, 1: the limit and its neighbour | 7 | missed |
| 0, 1, 2: the union | 7 | **found**: 2 copies on an idle printer |

Two is the first number that a guard written for one gets wrong. And the fixed values alone would never try 999.

A value past a limit isn't tried: the call would be refused as `:invalid_input` before any guard runs, and change nothing.

**Strings** follow the same rule once text can have limits. Until then, the search tries `""` and `"a"`. **Ids** don't
change: every aggregate in the run, and one that doesn't exist.

**A gap to name:** a threshold in the middle of a range, such as free shipping from 10 units, isn't tried. Seeing it is the
proof's part (RFC 0007). So "exhausted" never means "nothing left to find", and the report says in words which values were
tried.

### The defaults

| Bound | Default | Today |
|---|---|---|
| `steps:` | 5 | 5 |
| `per_kind:` | 2 | 2 |
| `states:` | 200,000 | 10,000 |

**The cap is one fixed number, not a function of the number of operations.** The measurements rule that function out: 13
calls gave 320 states, and 7 calls gave 41,203. What counts is how many values each call takes and how many aggregates it
combines. A cap that followed the operations would also drop when one is removed, and `pnk diff` would report a weakening
nobody chose.

**Why 200,000:** the shop needs 158,178 states with the values above, and it should pass without a setting. At 100,000 it
would stop with 4 of its 5 steps covered. A small app never gets near the cap, so a high one costs it nothing.

**The cap limits states, not time.** Two costs escape it:

- **a call with many fields.** Six integer fields with five values each make 15,625 calls on one aggregate. In a sketch, a
  search of 3 steps played 890,681 calls and found 165 states;
- **a flow.** Each call to one copies the event streams of the whole state, so its cost grows with the events in it.

**So an app can be far below its cap and still wait too long.** A social network heavy on flows took 14 ms per state (see
Prior art). At that speed, the default cap would take over 45 minutes. Such an app has two choices, and both are honest:

- **lower `steps:`.** It claims less, and the search finishes;
- **set a smaller `states:`** that fits the time it has, and accept "stopped early". The report and the contract say how many
  steps were covered.

Neither one is a limit on time. That is a gap, listed under "Left to later RFCs".

So the report gives the calls played and the time, for each operation and each flow. The time is never written in the
contract file, since it differs between machines.

### Choosing the bounds

**Most apps never set a number, and those that do rarely change it.** The defaults search the to-do app and the shop below to
the end, with no file at all.

1. **Start with nothing.** Don't create `pinky.yml` until a check gives a reason to.
2. **When `pnk check` says "stopped early", read two things:** which module, and how many steps it covered.
3. **Raise `states:` first,** for that module. It costs time, not meaning: the search plays the same runs, and gets
   further. If the time is too long, choose between the two ways out under "The defaults".
4. **Raise `steps:` or `per_kind:` only for a bug you can describe,** such as "it needs 3 orders". Either one multiplies the
   states, so `states:` may have to go up too. Otherwise the search can cover fewer steps than before.
5. **Write the reason beside the number,** as a comment:

   ```yaml
   search:
     modules:
       Deliveries:
         per_kind: 3 # needs 3 orders: two fill the van, and the third overloads it
         states: 600_000 # with 3 per kind, the search stopped early at the default
   ```

6. **Look at it again only when a module gains operations, flows or input fields.** `pnk check` says when it matters: a
   search that used to finish now stops early.

**What makes the numbers move.** The two kinds of bound follow different things:

- **`states:` follows the shape of the domain.** Every input field, operation and flow adds calls to try at each step,
  and they multiply. It doesn't follow the amount of data. A shop with a million orders is searched with at most 2,
  because `per_kind:` caps them. So a shop that adds payments may pass the cap, and one that sells more products won't.
- **`steps:` and `per_kind:` follow the shortest run that shows a bug,** not the size of the app. Two orders that
  compete for the last unit need 2 orders and a few steps, in a small shop or a large one. Raising them is a decision
  about the domain, and a rare one.

### A search that stops

A search that reaches its cap must never read like one that finished. That gets a line of its own, in plain words:

```text
searched: no rule broke
stopped early: at 200,000 states, before the search was finished
  Every state reachable in up to 5 steps was checked, with at most 2 aggregates of each kind. Some of 6 steps were too.
  Next: to look further, raise states: in pinky.yml.
        If 5 steps are enough for this module, set steps: to 5, to claim only what was covered. The search then finishes.
```

The wording can change. The facts can't be left out: that it stopped early, at how many states, the steps covered, and why
someone would lower `steps:`. The words "not exhausted" don't appear here. With `--json`, `exhausted` is false.

The check doesn't fail for it. The rules did hold in every run explored, which is what "searched" means (RFC 0004), and the
contract records the smaller claim. If a later change makes the search cover less, `pnk diff` fails.

### In the contract

Each module's contract file records the three bounds its search used, whether they come from `pinky.yml` or are Pinky's
defaults, whether it was exhausted, and the steps it covered. So a bound changed in `pinky.yml` shows in the contract
too. Three things are a **weakening**:

- **a bound is lower.** RFC 0008 already says so;
- **fewer steps are covered,** even with the same bounds. A new operation can cause it, by using up the states sooner;
- **a value that is still allowed is no longer tried,** as when a field's limit is raised (RFC 0016).

Raising `steps:` from 5 to 6 is not a weakening when the search then stops with 5 covered: every run it played before is
still played. The number of states explored isn't recorded, because it changes with almost any edit.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Symmetry reduction: states equal up to renamed ids count as one | It makes a search cheaper and changes no claim. |
| Time budgets | The cap on states doesn't bound time, and an app may need that. But a time limit gives different results on different machines, and the contract has to be the same everywhere (RFC 0008). |
| A cap on calls | It follows time more closely than a cap on states, and gives the same result everywhere. It needs more measurements. |
| Bounds for one operation | No app has needed them yet. |
| Values an app adds for one field | The proof covers thresholds first. RFC 0016 lets an app keep the values that a new limit would drop. |

## Contract changes

- `pinky.yml`: new, public — its name, its place, and `search:` with `steps:`, `per_kind:`, `states:` and `modules:`. An app
  sets how far it is searched. *Compatible.* Renaming it or a key later would be breaking.
- `pnk check`: exit code 2 when it can't use `pinky.yml` — a mistake in it must not read as the defaults. *Compatible*: the
  command isn't built yet.
- The contract file: also records whether the search was exhausted and the steps covered — a search that stopped is a
  smaller claim. *Compatible*: the file isn't built yet.
- `pnk diff`: fewer steps covered is a weakening — otherwise a search could shrink under unchanged bounds. *Compatible*: the
  command isn't built yet.

## Rule changes

- **Stronger:** the default cap goes from 10,000 states to 200,000.
- **Stronger:** the value one inside each limit is now tried. Every value tried today still is, so no field tries fewer.

More values use up the states sooner. With the cap left at 10,000, the shop would cover 3 steps. With the new default, it is
searched to the end.

From the first release, a change to a default or to the values tried changes what Pinky guarantees, and needs an RFC.

## Migration path

None: nothing is released. An app that runs the internal search in its tests moves to `pnk check` when it exists.

## Prior art

**Measurements,** on Pinky at `9d5d6b4` with 5 steps and 2 per kind. The script is in the pull request.

| App | Calls exposed | Values tried | States | Calls played | Result |
|---|---|---|---|---|---|
| to-do | 11 operations, 2 flows | today's | 320 | 3,027 | exhausted |
| to-do | the same | this RFC's | 320 | 3,027 | exhausted |
| shop | 6 operations, 1 flow | today's | 41,203 | 222,703 | exhausted, cap raised |
| shop | the same | this RFC's | 158,178 | 804,274 | exhausted |

With the limits and their neighbours but without 2, the shop needed 72,619. Trying 2 wherever it is in range costs it about
twice the states.

The same shop, with this RFC's values:

| Bounds | States | Result | Time |
|---|---|---|---|
| 3 steps, 2 per kind | 3,303 | exhausted | 1 s |
| 4 steps, 2 per kind | 21,023 | exhausted | 11 s |
| 5 steps, 2 per kind | 158,178 | exhausted | 116 s and 170 s |
| 5 steps, 2 per kind, cap of 10,000 | 10,000 | stopped, 3 steps covered | 5 s |
| 6 steps, 2 per kind, cap of 200,000 | 200,000 | stopped, 5 steps covered | 129 s |
| 5 steps, 3 per kind, cap of 200,000 | 200,000 | stopped, 4 steps covered | 67 s |

**Time is less certain than states.** The machine has 10 cores and was busy with other work. Its load average was about 14
during the 116 seconds, and fell from 49 to 22 during the 170. So expect a shop like this one to take two to three minutes at
the defaults.

**Flows cost the most time.** A social network with 5 operations and 2 flows, where every write is a flow, stops at a cap of
10,000 states. Its developers measured 140 seconds, about 14 ms per state. On our machine, less busy by then, the same cap
took 41 seconds with this RFC's values, about 4 ms per state. The shop took about 1 ms per state. So the same cap can mean
several times the time. Giving the flows their store once per state, instead of once per call, is planned (#77).

**TLC,** the model checker for TLA+, takes the size of the model from a configuration file kept beside the specification.

**Ruby tools** keep their settings the same way: one checked-in file at the root of the project, such as Steep's `Steepfile`
or RuboCop's `.rubocop.yml`. The code they check doesn't name them.

## Grounding

- **Jackson, *Software Abstractions*, the small scope hypothesis.** Most bugs show up in small instances. That is why the
  defaults stay at 5 steps and 2 per kind, and why the cap is raised instead: a small scope is worth most when it is searched
  to the end.
- **Biere, Cimatti, Clarke and Zhu, "Symbolic Model Checking without BDDs".** A bounded check speaks only of runs up to its
  bound. Hence "steps covered", the bound that a stopped search really reached.
- **Lamport, *Specifying Systems*, ch. 14 (TLC).** Checking a finite model is not checking the specification.
  TLC keeps the size of the model in a file apart from the specification, and so does this RFC. **Departure:** the bounds a
  search used also go in the contract, because they are part of what a module claims.
- **Martin, *Clean Architecture*, the dependency rule.** What the business does must not know about the details around
  it. How a tool checks a module is such a detail, so the tool knows the module, and the module doesn't know the tool's
  settings.
- **Claessen and Hughes, "QuickCheck".** The choice of test data decides what a test can find, and there the user controls
  it. **Departure:** we choose a few small values and the ones at the limits, not random ones, so that the same
  code gives the same result, and the user controls them only through the field's limits.
- **Ousterhout, *A Philosophy of Software Design*, ch. 8.** A setting pushes a decision onto the user. So there are three,
  with defaults meant to be enough for most apps.

## Alternatives

1. **Do nothing.** The first real shop can't be searched to the end, and can't fix it.
2. **A keyword in the module,** `search_bounds steps: 6`, with `Pinky.search_bounds` in `app.rb` for the whole app. This was
   the first draft. The bounds would sit beside the rules they qualify, and show in review. Rejected, because it puts a
   question about checking inside the domain. Sophie asked why it wasn't configuration outside the code, and three leads
   agreed that it should be:
   - nothing in the domain reads the bounds (printfarm);
   - how much time to spend on a check and what a post is change for different reasons, at different times, and for
     different people (chirp);
   - a keyword makes every reader of every module wonder whether they should write one (tickoff).

   A checked-in file shows in review just as well. It also leaves the name `search_bounds` free for an app's own call.
3. **Only bounds for the whole app,** with no entries for modules. Simpler, and there would be no question of whose
   bounds apply. But one large module would then set the cost of searching all the others.
4. **Options of `pnk check`.** Handy for a quick look. But the contract would depend on how the command was typed.
5. **A settings file in Ruby,** such as a `Pinkyfile`. It would look like the rest of the app. But it would be run, so it
   could give other bounds on another machine.
6. **Fail the check when a search stops.** Nobody could miss it. But raising `steps:` to look further would then turn a
   passing check into a failing one, though it covers no less.

## Unresolved questions

None that block acceptance. Both questions this RFC opened with are answered under "Discussion".

## Discussion

### Before this RFC opened

- **storefront (lead)** raised the need (#69) and measured its shop, first without flows and then with them (#70). It asked
  for bounds an app can set, or a cap that follows the number of operations. The first is taken. The second isn't, for the
  reason under "The defaults". It also suggested setting the integers for each field, which is left to a later RFC, and asked
  that the report say in words which values were tried (#61). Taken.
- **printfarm (lead)** co-wrote the search (#61, #70), and measured the to-do app with flows.
- **chirp (lead)** reviewed the search's cost (#61, #70). Taken: a stopped search never reads as exhausted, the report counts
  calls and time for each operation and flow, and this RFC names what a flow costs. Its strings from the field's limits are
  taken for when those limits exist, except the one past the limit, for the reason under "The values it tries".
- **tickoff (lead)** said that a beginner can't tell whether 5 steps is a lot (#61). Taken: the report says which runs were
  played.

### First round of comments

**All four leads** agree that a stopped search doesn't fail the check. An app that wants it to can decide so in its own
checks.

**printfarm (lead):**
- Taking integers only from the limits drops 2 for `min: 0`, and hides a real bug. It showed one, and asked for the
  union with today's values. This was its blocker. Taken, with its case as the example under "The values it tries".
  Nothing is weaker now. chirp asked for the same.
- A module linked to another only by an id field is searched alone, and the RFC should say so. Taken.
- "Every run was played" says more than the search does, since equal states are visited once. Taken: steps covered is
  the last level completed, and the report speaks of states reached.

**tickoff (lead):**
- "Not exhausted" is hard to understand, and a stopped search needs a line of its own. Taken: "stopped early".
- Why would anyone claim less? Taken: the `Next:` line gives the reason to lower `steps:`.
- Show progress during a long search. This goes with the output of `pnk check` (#29).

**chirp (lead):**
- Its app, heavy on flows, takes 14 ms per state, and belongs in the measurements. Taken: it is the social network in Prior
  art.
- Give the flows their store once per state. Taken as later work (#77), since it changes the cost and no guarantee.

**storefront (lead):**
- 100,000 is the right default, at one to two minutes, because the shop then passes without a setting. The reason is kept and
  the number isn't: with the union, the shop needs 158,178 states, so the default is 200,000, at two to three minutes.
- Name the slowest operation or flow first. This goes with the output of `pnk check` (#29).

**The maintainer:** the cap bounds states, not time. The RFC now says what an app does when the two pull apart, and time
budgets have their own row in "Left to later RFCs".

### Where the bounds are written

**Sophie (decider)** asked whether this RFC encodes verification concerns into the app itself, and why that would be better
than a check configuration outside the code. It did, and it wasn't better.

- **tickoff (lead):** `search_bounds` inside `module Crossings` isn't about crossings. A file in the repository is
  reviewed in the same diff and read the same way on every machine, and most apps never create it.
- **printfarm (lead):** the bounds must be versioned and reviewed, because changing them changes the claim. Nothing in the
  domain reads them, so they don't have to be in a module. It proposed a file at the app's root, with optional entries for
  modules.
- **chirp (lead):** the same, from the app that will set a bound. It wants the place settled before `pnk new` teaches one.

**Decided:** one optional file, `pinky.yml`, beside `app.rb`. The keyword and `Pinky.search_bounds` are gone. Which
bounds there are, their defaults, the values tried, and how a stopped search reads don't change.

**All four leads** approve that revision, name no blocker, and mark their comments as final. storefront measured the same
158,178 states, and confirmed the default of 200,000.

### How to choose the numbers

**Sophie (decider)** said that how to set the right numbers is essential to document, and asked whether they will need to
change often as an app evolves.

**The maintainer:** not often. Most apps never set one. The states grow with the shape of the domain, not with its data,
so an app looks at its cap again when a module gains operations, flows or input fields, and `pnk check` says when. The
steps and the aggregates per kind follow the shortest run that shows a bug, so they change only for a bug someone can
describe. Taken: the section "Choosing the bounds".
