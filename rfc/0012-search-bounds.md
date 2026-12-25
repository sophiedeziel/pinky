# RFC 0012: Search bounds an app can set

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#75
- **Amends:** RFC 0007 (how bounds are set, and which values the search tries), RFC 0008 (`search_bounds` joins the DSL,
  and the contract file records how far a search got)
- **History:** draft 2026-12-24 · discussion 2026-12-24

## Summary

An app can set three bounds on Pinky's search: the steps in a run, the aggregates of each kind, and the number of states.
It writes them in a module with `search_bounds`, or once for the whole app in `app.rb`. An app that writes nothing gets
Pinky's defaults: 5 steps, 2 aggregates per kind, 100,000 states. The integers the search tries come from each field's own
limits. A search that stops at its cap says so, and says how many steps it covered.

## Motivation

RFC 0007 and RFC 0008 left the bounds open until there were real domains to measure. Now there are two. With the bounds
fixed in Pinky today, which include a cap of 10,000 states:

- a to-do app, with 13 calls in two modules, is searched to the end in 320 states;
- a shop, with 7 calls in two modules, needs 41,203. Its search stops at the cap, and the app can do nothing about it.

Bounds are part of the claim (RFC 0007), so how an app writes them is public surface. `pnk check` needs that settled
before it can report anything.

## Design

### New names

| Name | Meaning |
|---|---|
| **`search_bounds`** | The line that sets how far the search goes, for one module or for the app. |
| **`steps:`** | The most steps in a run. |
| **`per_kind:`** | The most aggregates of each kind that exist at once. |
| **`states:`** | The most system states explored. Also called the **cap**. |
| **exhausted** | Said of a search that played every run within its bounds. |
| **steps covered** | The longest length at which every run was played. For an exhausted search, it is `steps:`. |

### Setting them

In `app.rb`, for every module:

```ruby
require "pinky"

Pinky.search_bounds states: 200_000

require_relative "app/passes"
require_relative "app/crossings"
```

In a module, for that module:

```ruby
module Crossings
  extend Pinky::Module
  exposes :schedule, :depart, :board_with_pass
  search_bounds steps: 6, per_kind: 3
```

- **Each bound is looked up on its own:** the module's, else the app's, else Pinky's. `Crossings` above is searched with 6
  steps, 3 per kind and 200,000 states.
- **Each is a whole number, at least 1.** Anything else, or a second `search_bounds` in the same place, is an error when
  the app loads, with a `Next:` line.
- **They are plain data.** The search reads them when it starts, so the order of the lines doesn't matter, and nothing
  reads them in production.
- **No option of `pnk check` changes them.** The contract file has to follow from the code alone (RFC 0008).

### One search per module

A flow can join modules, so a module can't always be searched alone. In the ferry company, only the flow in `Crossings`
uses `Passes::UseRides`, and it needs a pass that only `Passes` can issue.

**A module is searched together with every module that flows link it to, directly or through others, under its own
bounds.** Its rules get their level from that search. Linked modules with the same bounds share one search, so an app that
sets nothing in its modules pays once per linked group. Modules that no flow links don't multiply each other's states.

### The values it tries

**Integers come from the field's own limits, never from a fixed list.** The search tries each limit, the value one inside
it, and 0 when it is in range. On a side with no limit, it tries the neighbour of 0, when that is in range.

| Field | Values tried |
|---|---|
| `min: 1, max: 1000` | 1, 2, 999, 1000 |
| `min: 0, max: 100` | 0, 1, 99, 100 |
| `min: -5, max: 5` | -5, -4, 0, 4, 5 |
| `min: 1` | 1, 2 |
| no limits | -1, 0, 1 |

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
| `states:` | 100,000 | 10,000 |

**The cap is one fixed number, not a function of the number of operations.** The measurements rule that function out: 13
calls gave 320 states, and 7 calls gave 41,203. What counts is how many values each call takes and how many aggregates it
combines. A cap that followed the operations would also drop when one is removed, and `pnk diff` would report a weakening
nobody chose.

**Why 100,000:** the shop needs 72,619 states with the values above, and it should pass without a setting. A small app never
gets near the cap, so a high one costs it nothing.

**The cap limits states, not time.** Two costs escape it:

- **a call with many fields.** Six integer fields with four values each make 4,096 calls on one aggregate. In a sketch, a
  search of 3 steps played 208,946 calls and found 147 states;
- **a flow.** Each call to one copies the histories of the whole state, so its cost grows with the events in it.

So the report gives the calls played and the time, for each operation and each flow. The time is never written in the
contract file, since it differs between machines.

### A search that stops

A search that reaches its cap must never read like one that finished:

```text
searched, not exhausted: stopped at 100,000 states
  Every run of up to 4 steps was played, and some of 5, with at most 2 aggregates of each kind.
  Next: raise states: in search_bounds, or lower steps: to 4 to claim only what was covered.
```

The wording can change. The facts can't be left out: that it stopped, at how many states, and the steps covered.

The check doesn't fail for it. The rules did hold in every run explored, which is what "searched" means (RFC 0004), and the
contract records the smaller claim. If a later change makes the search cover less, `pnk diff` fails.

### In the contract

Each module's contract file records the three bounds its search used, wherever they were set, whether it was exhausted, and
the steps it covered. Two things are a **weakening**:

- **a bound is lower.** RFC 0008 already says so;
- **fewer steps are covered,** even with the same bounds. A new operation can cause it, by using up the states sooner.

Raising `steps:` from 5 to 6 is not a weakening when the search then stops with 5 covered: every run it played before is
still played. The number of states explored isn't recorded, because it changes with almost any edit.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Symmetry reduction: states equal up to renamed ids count as one | It makes a search cheaper and changes no claim. |
| Time budgets, or a cap on calls | A time limit gives different results on different machines (RFC 0008). A cap on calls wouldn't, but needs more measurements. |
| Bounds for one operation | No app has needed them yet. |
| Values an app adds for one field | The proof covers thresholds first. |

## Contract changes

- `search_bounds` in a module, `Pinky.search_bounds`, with `steps:`, `per_kind:`, `states:`: new — an app sets how far it is
  searched. *Compatible.*
- `search_bounds` as the name of a call: taken — a module can't expose an operation named `SearchBounds`. *Breaking* in
  principle; nothing is released.
- The contract file: also records whether the search was exhausted and the steps covered — a search that stopped is a
  smaller claim. *Compatible*: the file isn't built yet.
- `pnk diff`: fewer steps covered is a weakening — otherwise a search could shrink under unchanged bounds. *Compatible*: the
  command isn't built yet.

## Rule changes

- **Stronger:** the default cap goes from 10,000 states to 100,000.
- **Changed, and weaker in one place:** each limit's neighbour is now tried. But -1, 1 and 2 are no longer tried wherever
  they are in range: a field with no limits, or with `min: 0`, loses 2. A bug that needs exactly 2 in one call can go unseen
  by the search.

From the first release, a change to a default or to the values tried changes what Pinky guarantees, and needs an RFC.

## Migration path

None: nothing is released. An app that runs the internal search in its tests moves to `pnk check` when it exists.

## Prior art

**Measurements,** on Pinky at `69ce0bd` with 5 steps and 2 per kind. The script is in the pull request.

| App | Calls exposed | Values tried | States | Calls played |
|---|---|---|---|---|
| to-do | 11 operations, 2 flows | today's | 320 | 3,027 |
| to-do | the same | this RFC's | 320 | 3,027 |
| shop | 6 operations, 1 flow | today's | 41,203 | 222,703 |
| shop | the same | this RFC's | 72,619 | 350,197 |

The same shop, with this RFC's values:

| Bounds | States | Result |
|---|---|---|
| 3 steps, 2 per kind | 1,483 | exhausted |
| 4 steps, 2 per kind | 9,339 | exhausted |
| 5 steps, 2 per kind | 72,619 | exhausted |
| 5 steps, 2 per kind, cap of 10,000 | 10,000 | stopped, 4 steps covered |
| 6 steps, 2 per kind, cap of 100,000 | 100,000 | stopped, 5 steps covered |
| 5 steps, 3 per kind, cap of 100,000 | 100,000 | stopped, 4 steps covered |

**Time is less certain.** The shop's own developers measured 36 seconds for its 41,203 states. Our runs were on a machine
busy with other work: 75 seconds for the same search, and 128 and 150 for the 72,619 states. So expect a shop like this one
to take minutes rather than seconds at the defaults, until the search gets faster.

**TLC,** the model checker for TLA+, takes the size of the model from a configuration file kept beside the specification.

## Grounding

- **Jackson, *Software Abstractions*, the small scope hypothesis.** Most bugs show up in small instances. That is why the
  defaults stay at 5 steps and 2 per kind, and why the cap is raised instead: a small scope is worth most when it is searched
  to the end.
- **Biere, Cimatti, Clarke and Zhu, "Symbolic Model Checking without BDDs".** A bounded check speaks only of runs up to its
  bound. Hence "steps covered", the bound that a stopped search really reached.
- **Lamport, *Specifying Systems*, ch. 14 (TLC).** Checking a finite model is not checking the specification.
  **Departure:** TLC's model lives in a file of its own. Here the bounds are in the app's code, because they are part of what
  a module claims, and a reviewer should see them change.
- **Claessen and Hughes, "QuickCheck".** The choice of test data decides what a test can find, and there the user controls
  it. **Departure:** we choose values at the limits instead of at random, so that the same code gives the same result, and
  the user controls them only through the field's limits.
- **Ousterhout, *A Philosophy of Software Design*, ch. 8.** A setting pushes a decision onto the user. So there are three,
  with defaults meant to be enough for most apps.

## Alternatives

1. **Do nothing.** The first real shop can't be searched to the end, and can't fix it.
2. **Call it `search`.** Shorter. But a module's keywords can't be the names of its calls, and `search` is a name many apps
   will want for a call.
3. **Only one setting, for the whole app.** Simpler, and there would be no question of whose bounds apply. But one large
   module would then set the cost of searching all the others.
4. **Options of `pnk check`.** Handy for a quick look. But the contract would depend on how the command was typed.
5. **Fail the check when a search stops.** Nobody could miss it. But raising `steps:` to look further would then turn a
   passing check into a failing one, though it covers no less.

## Unresolved questions

1. Should a stopped search fail the check (Alternatives 5)?
2. Is 100,000 the right default, given the time it can take?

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
