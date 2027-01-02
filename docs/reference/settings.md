# The settings in `pinky.yml`

`pinky.yml` says how far the search of [`pnk check`](pnk.md#pnk-check-module) goes, and what
[`pnk diff BASE --ratchet`](pnk.md#pnk-diff-base---ratchet) lets go backwards. It sits beside `app.rb`. The file is
optional, and so is every line in it. Most apps don't need one: [Choose the bounds of the
search](../how-to/choose-the-bounds.md) says when you do.

```yaml
search:
  states: 300_000 # every module

  modules:
    Crossings: # this module only
      steps: 6
      per_kind: 3
```

## Keys

`search:`, [`ratchet:`](#ratchet) and [`defining:`](#defining) are the keys at the top. These go under `search:`, for
every module, or under a module's name:

| Key | What it sets | Default | Takes |
|---|---|---|---|
| `steps:` | The most calls in a run. | `5` | A whole number, from 1 |
| `per_kind:` | The most aggregates of each kind that exist at once, such as 2 passes and 2 sailings. | `2` | A whole number, from 1 |
| `states:` | The most states that the search explores. When it gets there, it stops early. | `200_000` | A whole number, from 1 |
| `inputs:` | The most inputs that are tried of one call from one state, for each aggregate that the call is made on. A call that has more is [searched in part](pnk.md#a-call-searched-in-part). | `10_000` | A whole number, from 1 |
| `values:` | Which whole numbers an input is given: see [`values:`](#values). | `field_limits_and_samples` | `field_limits_and_samples` or `field_limits` |

One more key goes under `search:` only:

| Key | What it holds |
|---|---|
| `modules:` | The full Ruby name of a module, such as `Crossings`, with its own keys from the first table. |

`steps:`, `per_kind:` and `values:` say what a finished search has covered. `states:` and `inputs:` are caps: `states:` can
stop the search before that, and `inputs:` can leave out some inputs of a call on the way. The report then says so. None of
them limits the time.

**Decided in:** [RFC 0012](../../rfc/0012-search-bounds.md), [RFC 0023](../../rfc/0023-inputs-tried-per-call.md)

## Which value counts

**Each key is looked up on its own:** the module's value, or else the app's, or else Pinky's default. With the file above:

| Module | `steps:` | `per_kind:` | `states:` |
|---|---|---|---|
| `Crossings` | 6 | 3 | 300,000 |
| Any other | 5 | 2 | 300,000 |

**Modules that a flow links are searched together.** If they have different settings, they are searched once for each, and
a rule gets its level from the search with its own module's settings. A run that breaks a rule is a problem in either one.

**Decided in:** [RFC 0012](../../rfc/0012-search-bounds.md)

## `values:`

What an `Integer` input is given:

| Field | `field_limits_and_samples` | `field_limits` |
|---|---|---|
| `min: 1, max: 1000` | 1, 2, 999, 1000 | 1, 1000 |
| `min: -5, max: 5` | -5, -4, -1, 0, 1, 2, 4, 5 | -5, 5 |
| `min: 0` | 0, 1, 2 | the same |
| `min: 1` | 1, 2 | the same |
| no limits | -1, 0, 1, 2 | the same |

With `field_limits`, a search has fewer calls to try, so it can go more steps. It can also miss a bug that needs a number
between two limits.

`values:` changes nothing for the other types. A `String` is given `""` and `"a"`. A `Pinky::Id` is given the id of each
aggregate in the run, and ids that name none.

**Decided in:** [RFC 0012](../../rfc/0012-search-bounds.md), [RFC 0017](../../rfc/0017-search-limit-values.md)

## How to write a value

- The file is in UTF-8, whatever the machine's locale.
- A number is written without quotes. Underscores are allowed: `300_000`.
- Everything is plain YAML. Pinky runs nothing in the file, and refuses quotes around a key or a value, tags and anchors.
- `search:`, `modules:` or a module's name with nothing under it changes nothing.
- `steps:`, `per_kind:`, `states:`, `inputs:` or `values:` without a value is a mistake. To go back to the default, remove the line.

## `ratchet:`

What may go backwards in a module, each with its reason. [`pnk diff BASE --ratchet`](pnk.md#pnk-diff-base---ratchet)
fails on anything else that goes backwards.

```yaml
ratchet:
  Passes:
    retire:
      - { rule: "a pass never has fewer than zero rides left", of: Pass, because: "the bank counts the rides now" }
    lower:
      - { rule: "every ride is paid", of: UseRides, to: searched, because: "the fare table replaces the fixed fare" }
    search: { steps: 4, because: "the fifth step takes ten minutes" }
    tried_values:
      - { input: use_rides.rides, lose: [9, 10], because: "nobody uses more than 8 rides at once" }
      - { input: issue.rides, keep: [9, 10], because: "a book of 10 rides still sells" }
```

A module with a spec names a row of its progress report by its group and its name, as `pnk check` prints them:

```yaml
ratchet:
  Passes:
    retire:
      - { action: UseRides, because: "rides are used at the gate now" }
    lower:
      - { invariant: Passes_1, to: searched, because: "the prover can't follow the fare table" }
```

| Key | What it lets go | Takes |
|---|---|---|
| `retire:` | A rule that is gone, or whose sentence changed | A list of `rule:` (its sentence), `of:` (what declares it) and `because:` |
| `lower:` | A rule's level, down to `to:` and no lower | The same, with `to:`: `proved`, `searched` or `runtime` |
| `retire:` of a row | A row of the spec that is gone, and the same name outside the spec, while the module still has it | One of `action:`, `flow:`, `part:`, `requirement:`, `invariant:`, `postcondition:`, `record:`, `start:` or `environment:`, with the row's name, and `because:` |
| `lower:` of a row | A row's level, down to `to:` and no lower | The same, with `to:`: `proved`, `searched`, `vacuous`, `design_only` or `runtime` |
| `search:` | A lower bound, down to the number given. `steps:` also covers fewer steps covered. `inputs:` also lets a call that goes over it be [searched in part](pnk.md#a-call-searched-in-part) | `steps:`, `per_kind:`, `states:`, `inputs:`, `values: field_limits`, and `because:` |
| `tried_values:` | With `lose:`, values of an input that the search no longer tries, and that `pnk check` no longer remembers. With `keep:`, nothing: the search goes on trying those values | A list of `input:` (the call and its input, as `pnk diff` prints them), `lose:` or `keep:` (whole numbers) and `because:` |

- **Write the names as `pnk diff` prints them:** `of: Pass`, and `input: use_rides.rides`.
- **Write an entry in a change of its own,** which a person approves, before the change that uses it. A change that
  touches `pinky.yml` and the code is refused.
- **A new entry has to fit exactly one rule, one row, or one input, of `BASE`.** Two aggregates with the same sentence need one
  entry each.
- **An entry works once.** While it is there, a change that brings back what it let go fails. Delete it when `pnk diff
  --ratchet` says that its work is done.
- **`because:` is required,** and can't be empty.
- **Commit `pinky.yml`.** `pnk diff BASE --ratchet` refuses one that Git ignores, or is told to take as unchanged: its
  entries would count on your machine, and in no commit.
- **`lose:` also lets `pnk check` forget a value** that it remembered because a limit no longer allowed it.
- **`keep:` gives a value back to its input:** the search tries it beside the values that the limits give, as long as
  the limits allow it. It lets nothing go, so it stays, and its work is never done. It names a call that anyone may call,
  and a whole-number input of it, else `pnk check` stops with exit code 2.
- **A kept value counts as tried only when the search tries it.** When a call has more inputs than `inputs:`, the search
  tries some of them (the chosen inputs), and a kept value may be in none. `pnk diff BASE --ratchet` then says to raise
  `inputs:`.
- **A row that was done and is open again has no entry.** The spec still asks for it, so the code has to do it again.
- **Not built yet** ([#184](https://github.com/sophiedeziel/pinky/issues/184)): `accept:`, and `retire:` of a declaration
  of a spec (`field:`, `status:`, `code:`). Each stops the command with exit code 2, so that it never seems to work.

**Decided in:** [RFC 0016](../../rfc/0016-plan-with-the-spec.md), [RFC 0023](../../rfc/0023-inputs-tried-per-call.md)

## `defining:`

Who approves a change to what is checked, and which more files count as such.

```yaml
defining:
  approvers: ["Marie, who runs the ferries"]
  protected: ["script/land"]
```

- **`approvers:`** are named when `pnk diff BASE --ratchet` finds a defining change. Pinky doesn't check that they
  approved it: the app's own process does.
- **`protected:`** are paths from the app's folder, files or folders, that count as `pinky.yml` does. `spec/`, the
  `Gemfile` and its lock, the `Rakefile`, `bin/` and `.github/` always do, in the app's folder and at the top of the
  repository. A path outside the app's folder starts with `../`, such as `../../script/land`.
- **Both are read from `BASE`,** so a change can't take itself off the list.

**Decided in:** [RFC 0016](../../rfc/0016-plan-with-the-spec.md)

## Who reads it

`pnk check`, `pnk explain` and `pnk export tla` read the `pinky.yml` of the current folder. `pnk diff BASE --ratchet` reads
`ratchet:` and `defining:`, in the folder and in `BASE`. `pnk console` and the app itself
don't. No option and no environment variable changes a setting. A file named `pinky.yaml` stops these commands, since its
settings would seem to be used. A file with any other name isn't read, and nothing says so.

## What a mistake prints

A mistake stops the command with exit code 2, so that it never passes for the default. For a mistake in the file, the
message gives the line:

```text
pinky.yml, line 2: Pinky knows no key step: under search:. Did you mean steps:?
Next: write one of steps:, per_kind:, states:, inputs:, values:, modules:, or remove the line.
```

| Mistake | What Pinky says |
|---|---|
| A key that doesn't exist | `Pinky knows no key step: under search:. Did you mean steps:?` |
| A number that isn't whole, or is under 1 | `steps: is "0", and a bound is a whole number, at least 1.` |
| Another word for `values:` | `values: is "limits", and it can only be field_limits_and_samples or field_limits.` |
| A module that the app doesn't have | `the app has no module Crosings. Did you mean Crossings?` |
| A key written twice | `steps: is written twice under search:, also at line 2.` |
| A value where keys belong | `search: holds "6", and no keys.` |
| A key in quotes | `a key under search: isn't a plain name.` |
| A file named `pinky.yaml` | `Pinky reads pinky.yml, and not pinky.yaml.` |
| A file that isn't YAML | `pinky.yml can't be read as YAML: …, at line 2.` |

**Decided in:** [RFC 0012](../../rfc/0012-search-bounds.md)
