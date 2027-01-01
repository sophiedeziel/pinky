# #184: the ratchet, nothing goes backwards without a reason

**Verdict:** build it in four pull requests. The first covers every module without a spec, and needs nothing from #180.
It judges what `pnk diff` already calls a weakening, so it adds no new list of what goes backwards. The spec part comes
last, once conformance writes rows.

## One list of what goes backwards

**Backwards is what `pnk diff BASE` calls a weakening,** in a module without a spec. That is RFC 0016's list for "every
module": a rule is gone or has a new sentence, a rule's level is lower, the search covers less (a lower bound, fewer steps
covered, `values: field_limits`, a call newly tried in part), and a value that was tried and is still allowed is no
longer tried or remembered. `check-examples.rb` fails on the same lines, so the ratchet and Pinky's own gate agree.

- **`--ratchet` fails on a weakening unless an entry under `ratchet:` allows it.** The line stays as `pnk diff` prints it,
  with one more line under it: `Allowed by pinky.yml, at line 4: …, because: …`, or `This goes backwards` and a `Next:`
  that gives the entry to write.
- **Breaking changes are shown, and don't decide the exit code** (see "The breaking-change question").
- **Constants, fields, moves and events stay `shown`,** with or without `--ratchet` (RFC 0016, "Constants and limits").

## `ratchet:` in `pinky.yml`

```yaml
ratchet:
  Passes:
    retire:
      - { rule: "a pass never has fewer than zero rides left", of: Pass, because: "rides are counted by the bank now" }
    lower:
      - { rule: "every ride is paid", of: UseRides, to: searched, because: "the fare table replaces the fixed fare" }
    search: { steps: 4, inputs: 5_000, because: "the fifth step takes ten minutes" }
    tried_values:
      - { input: use_rides.rides, lose: [9, 10], because: "nobody uses more than 8 rides at once" }
```

- **A rule is named by its sentence and by `of:`,** the aggregate, operation or flow that declares it, as `pnk diff`
  prints it. Two aggregates with the sentence "never negative" need two entries (#161).
- **`input:` is the call and the input as `pnk diff` prints them** (`use_rides.rides`). The contract keeps the exposed
  name, not the class name of RFC 0016's example (`Board.passengers`), and `pnk diff` doesn't load the app.
- **`search:` takes `steps:`, `per_kind:`, `states:`, `inputs:` and `values:`.** A bound allows the search to go down
  to that number. `steps:` also covers fewer steps covered. `inputs:` also allows a call that goes over it to be tried in
  part (RFC 0023).
- **Every entry needs `because:`.** A mistake is exit code 2, in `pnk check` and in `pnk diff`. A new entry must fit
  exactly one rule or input of the base commit's contract.
- **PR 1 refuses with exit code 2 what it can't judge yet:** `retire:` of an `action:`, `field:`, `status:` or `code:`,
  `accept:`, and `keep:`. Each says which later pull request brings it. None reads as if it worked. PR 2 brings `keep:`:
  it names a call that anyone may call and a whole-number input of it, needs `because:` as every entry does, and is
  never done.

**Which entries count.** `pinky.yml` is on the defining side. In an implementing change it is the base commit's, so a
change can't allow itself anything. A defining change may use its own new entries, for what it changes itself, such as
`steps: 4` in `search:`. So the entries of `pinky.yml` as it is now count, and a change that touches both sides is refused.

**A permission works once.** While an entry is there, a change that brings its rule back, raises its level or its bound
above the base commit's, or has the search try a lost value again, fails. `Next:` says to delete the entry first, in a
defining change. An entry whose work is done (its rule is gone, its level or bound is at or below it, its values are
neither tried nor remembered) is listed under "Entries whose work is done", and fails nothing in PR 1. `pnk check`
saying so, and `--strict` failing on it, come with `--strict` (#180, issue 7).

## `defining:`, and a mixed change

```yaml
defining:
  approvers: ["Marie, who runs the ferries"]
  protected: ["script/land"]
```

- **The change** is every file of the repository that differs between `BASE` and the folder, committed or not, and the
  new files that Git doesn't ignore (#486). A `pinky.yml` that Git doesn't see, because it ignores it or is told to take
  it as unchanged, is refused with exit code 2: its entries would count on one machine only.
- **Defining:** `spec/`, `pinky.yml`, `Gemfile`, `Gemfile.lock`, `Rakefile`, `bin/`, `.github/`, and the paths under
  `protected:`. **Either side:** `contracts/`, `sig/pinky/`, and Markdown files. **Implementing:** everything else.
- **`approvers:` and `protected:` are read from the base commit,** so a change can't take itself off the list.
- **A mixed change fails,** and names the first files of each side. **A defining change** prints who approves it, from
  `approvers:`.

## The remembered values, worked out again

For each input of a call on both sides, with the same type, `--ratchet` works out what the contract file should
remember: the base commit's tried and remembered values, less what this check tried, less what a `lose:` drops, kept
only where the new limits don't allow them. `pnk check` writes the same, since it reads the file there is and the same
`lose:`. If the file remembers another list, because someone tried a limit on the way or resolved a merge conflict by
hand, `--ratchet` fails. `Next:` says to take the file from the base commit, run `pnk check`, and commit it.

**The contract files must be committed as `pnk check` wrote them.** `--ratchet` fails when a file in `contracts/`
differs from the current commit, isn't added, or is missing. It compares the folder with `HEAD`, since `pnk check` has
just written the folder.

**`BASE` must not have commits that the current one lacks.** What they added would read as gone. `--ratchet` gives exit
code 2, and `Next:` says to merge `BASE` first. Without `--ratchet`, this stays a warning.

## Exit codes and output

| Code | `pnk diff BASE --ratchet` |
|---|---|
| 0 | No weakening without an entry, no entry used twice, remembered values as worked out, contracts committed as checked, and no mixed change. Breaking changes may be listed. |
| 1 | One of those isn't so. Each is a line under "The ratchet", with its own `Next:`. |
| 2 | No answer: what `pnk diff` refuses, a mistake in `ratchet:` or `defining:`, or a `BASE` with commits that this one lacks. |

From the getting-started app, with `max: 10` raised to `max: 20` (run on this branch):

```text
weakening  Passes: use_rides: the search no longer tries 9, 10 for the input rides, which its limits allow
  This may leave 1 rule weaker: "a pass never has fewer than zero rides left" of Passes::Pass.
  This goes backwards, and no entry under ratchet: in pinky.yml lets it.
  Next: to go on trying them, a change of its own adds this under ratchet: Passes: in pinky.yml, and a person approves it: tried_values: [{ input: use_rides.rides, keep: [9, 10], because: "…" }]. If this is meant, the same with lose: [9, 10] in place of keep: lets them go. Else change the code back.
…
The ratchet fails: 1 weakening that no entry in pinky.yml lets go, listed above. …
Next: do what the Next: line of each one says, from the first.
```

What isn't a line of `pnk diff` (a mixed change, a contract file not committed, a remembered list that differs, an entry
used twice, an entry whose work is done, a defining change) is a line under the heading "The ratchet", as `refused`,
`done` or `defining`, each with its `Next:`. `--json` gets `ratchet: { findings }`, and `backwards`, `allowed_by` and
`ratchet_next` on each weakening.

## The breaking-change question (from #29)

**RFC 0016's text decides it: `--ratchet` doesn't fail on a breaking change.** Its list of what goes backwards has none,
and RFC 0019 says so of a moved value: "an app that wants one to fail also runs `pnk diff BASE` without `--ratchet`."
PR 1 builds that.

**Answering it changes a decision, in one place.** An app that allows a weakening under `ratchet:` can no longer use
`pnk diff BASE` to stop breaking changes: it fails on the weakening that a person allowed. So such an app has no gate on
breaking changes. Pinky's own gate (`check-examples.rb`) fails on both. The amending RFC's paragraph, for Sophie:

> **`--ratchet` also fails on a breaking change,** as `pnk diff BASE` does. A breaking change is allowed once, with a
> reason, in a defining change: `ratchet: Passes: breaking: [{ change: "use_rides: the input rides had max: 10, and now has max: 20", because: "…" }]`.
> The change is the line as `pnk diff` prints it, without the module, as `check-examples.rb` quotes it from an RFC.
> Like the other permissions, it works once and then has to go. This amends RFC 0016, "The ratchet", and RFC 0019,
> "`--ratchet` doesn't fail on a moved value".

If it is accepted, it is a small pull request after PR 1: one more entry, and one more kind that decides the code.

## The pull requests

| PR | What | Needs |
|---|---|---|
| **1** | `--ratchet` for modules without a spec: weakenings and their entries (`retire:` and `lower:` of a rule, `search:`, `lose:`), permissions that work once, entries whose work is done, remembered values worked out again, contracts committed as checked, `defining:` and a mixed change refused | #27 (merged) |
| **2** | `keep:` under `tried_values:`: the search tries the kept values again, and one that no chosen input has doesn't count as tried (RFC 0023) | 1 |
| **3** | `pnk check` says an entry's work is done, and `--strict` fails on it | 1, #180 issue 7 |
| **4** | The spec part: rows, `retire:` of `action:`, `field:`, `status:` and `code:`, `accept:`, `NotCompared`, outside rows, the spec at `BASE`, `pnk spec` for a defining change, a saved result without a Git revision refused, and a `Gemfile` change that needs `pnk spec` again | 1, #180 issues 4 to 7 |
| (5) | The breaking-change amendment, if Sophie accepts it | 1, its RFC |

**Regression tests in PR 1,** each with its twin: a wrong value beside a widened limit (#145); a limit from 10 to 2,
then to 20; two rules with one sentence (#161); a contract file that isn't committed; one that remembers what was only
tried on the way; a `lose:` used twice; a new field that takes a call over `inputs:`, with and without the entry; a
higher `steps:` that does the same, without one; a `search:` entry used twice. The others go with PR 2 (`keep:`) and
PR 4 (retired operations and new names, the `Gemfile`, the saved result without a revision).

## Risks

- **A person can still make two changes in a row,** one defining and one implementing (RFC 0016's gap for v0.1.0). The
  app's own process has to hold the first.
- **An app in a folder of its repository** reads the change from the whole repository (#486). A file outside the app's
  folder is on the side that its path from the top gives: `.github/` there is defining, and a shared `lib/` is code. So
  a change to another app's `pinky.yml` counts as code here, and a change to both apps is refused until it is split.
- **`of:` and `input:` use the contract's names,** so a renamed operation needs a new entry. That is right: a new name
  is a rule gone and a new one.
