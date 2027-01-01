# #183: the progress report in `pnk check`, and `--strict`

RFC 0016, "The progress report" and "Which command fails, and when". It builds on the rows that conformance already makes
(#181, #182, #186), the states that `pnk check` hands over (#456), and the saved result of `pnk spec` (#180, `TLA::Saved`).

## When it shows

For each module that the check judges and that has a spec: `spec/<Module>.tla`, named as `pnk spec` names it
(`Harbour::Crossings` is `spec/Harbour_Crossings.tla`). **An app with no spec prints nothing new,** loads no `pinky-tla`
and needs no Java. With `pnk check MODULE`, only that module's spec.

It runs after the search and the proof, in the check's own process, with the states that the search reached, so what the
prover can't follow is compared by real calls. One Z3 for all the specs.

## The rows and their words

One row for each thing that the spec asks for. The first word says what it is:

| Word | What | From |
|---|---|---|
| `action` | a branch of `Operations` that is an operation | `Calls` |
| `flow` | a branch of `Operations` that is a flow, or half of another module's | `Parts` |
| `part` | a part of a flow, `X_allowed` with `X_after` | `Parts` |
| `requirement` | a rule of `<Spec>Requirements.tla` | `Promises` |
| `invariant` | a rule of the spec itself, about a state or a step | `Promises` |
| `postcondition` | an `X_ensures` | `Promises` |
| `record`, `start` | fields, statuses, or `Init`, where the code differs | `Declared` |
| `environment` | what `Neighbours_change` says of the other modules (#478) | `Environment` |
| `outside` | what the module has and the spec doesn't | `Declared` |

A row has one **status** (RFC 0016's three, and one of RFC 0029):

- **open:** something differs, a person still has to write a `NotFollowed`, or Pinky can't compare it yet. What is outside
  the spec is always open.
- **not checked:** it needs real calls, and no search reached a state (RFC 0029). Said with the prover's reasons.
- **not built yet:** the module doesn't have the operation, the field or the code that it names.
- **done:** at a **level**: `proved`; `searched`, always with its bounds and how many calls were compared (#112, #421);
  `checked at runtime only`, when it rests on a rule that is only checked at runtime; `vacuous`, when nothing shows that it
  checks anything (#172: it is never `proved` then); `design only`, for what only TLC checks (`NotCompared`, or a rule about
  a whole run), and only while the saved `pnk spec` result passes. Otherwise such a row is open, with the saved result's reason.

A done row that rests on the module's own rules is at most the lowest level among them.

## The order

Open first, then not checked, then not built yet, then done (RFC 0016). Among the open rows: actions and flows, then
parts, then the rest, and last those where the gap is Pinky's ("Pinky can't…"), since nobody in the app can act on them.
The first row of the list is what `Next:` names.

## What is printed

```text
Conformance of Crossings to spec/Crossings.tla: 9 of 11 done, and 1 thing outside the spec
pnk spec: spec/Crossings.result.json is about Crossings.tla, which changed since.

Open
  action        Board           the state after isn't the spec's: ...
                                  1. Crossings.schedule(...)
                                  2. Crossings.board(...)
  postcondition BoardWithPass_ensures  Pinky can't compare the postcondition of a flow yet (#182)
  outside       Cancel          an operation that writes Sailing, and isn't in the spec

Done
  flow          BoardWithPass   searched: 1,332 of 1,332 calls tried, and 130 of them got through and were compared, ...
  7 more, all proved (pnk check --json lists every row)

Not compared by Pinky yet: Environment (line 157), Fields (line 163).
Next: make Crossings::Board do what the action Board of spec/Crossings.tla says, then run pnk check again.
      If the spec is what's wrong, stop and say so: it changes on its own, with a person's approval.
```

**How it stays short for an app with many rows:** proved rows are one count. A searched row keeps its own line, since
"searched" is never said without its bounds. At most 10 rows that are not done are shown in full, each with its first
reason and its run. The others are named on one line each. `--json` has every row.

`Not compared by Pinky yet` lists what the spec defines and no row covers (`Declared`'s uncompared definitions, less those
that another row compares). It isn't a row, so it doesn't count.

## `pnk spec`'s saved result

`TLA::Saved.of(spec)` says whether the result is current and passed. The report gives its line only when it isn't a pass.
A missing, stale, unreadable result, or one without a revision, is never a pass. How a release stands for its revision is
#180's (#472): this reads `Saved.of` only.

## Exit codes

| | 0 | 1 | 2 |
|---|---|---|---|
| `pnk check` | the module's own rules pass, however far the spec is built | a problem in the module itself, as before | as before, and: a spec that can't be read or compared, no Java, or no `pinky-tla` in the bundle |
| `pnk check --strict` | also: every row is done, nothing is outside, and the saved `pnk spec` result is current and passed | also: one of those isn't so | the same |

A problem of the module comes first: 1 beats 2, as before. `--strict` of an app with no spec is `pnk check`.

## `--json`

Each search keeps its keys. The document gets `strict` (true or false) and `conformance`, one per spec:
`{ module, spec, done, total, saved: { state, exit_code, pass, problem, next }, items, outside, not_compared, error, next }`.
An item has `group`, `name`, `meaning` (the comment above its definition), `status` (`open`, `not_checked`, `not_built`,
`done`), `level`, `broken` (nil: Pinky doesn't count them yet), `tried`, `run`, `reason`, `next` and `line`. An outside item has
the same keys, in `outside`, and isn't counted. The format stays provisional (RFC 0008).

## Left to later

- The contract file keeps each row's status and the saved result: that is the ratchet's (#184).
- "One cause is one row": rows that differ by the same definition are still one each.
- The count of states that break a rule.
- `--all`: proved rows are listed by `--json` only.
