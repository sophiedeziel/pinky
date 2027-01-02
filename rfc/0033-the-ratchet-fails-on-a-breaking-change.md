# RFC 0033: The ratchet also fails on a breaking change

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#485
- **Amends:** RFC 0016 ("The ratchet", "Loosening it", and the exit codes of `pnk diff BASE --ratchet`), RFC 0019
  ("`--ratchet` doesn't fail on a moved value")
- **History:** draft 2027-01-01 · discussion 2027-01-01 (revised 2027-01-01, after the first review)
  · accepted 2027-01-01 (merged as PR #485)

## Summary

`pnk diff BASE --ratchet` fails on a breaking change, as `pnk diff BASE` already does. A person can allow one breaking
change, with a reason, under `ratchet:` in `pinky.yml`. The entry quotes the line that `pnk diff` prints. Like the other
permissions of RFC 0016, it works once, and then has to go. Without this, an app that allows a weakening has no command
that fails on a breaking change.

## Motivation

**RFC 0016 lists what goes backwards, and a breaking change isn't on the list.** So `--ratchet` prints a breaking change
and gives exit code 0. RFC 0019 says so of a value in a flow that comes from somewhere else, and tells an app that wants
it to fail to also run `pnk diff BASE` without `--ratchet`.

**That advice doesn't work for an app that allows a weakening.** `pnk diff BASE` fails on every weakening, also on one
that a person allowed under `ratchet:`. So it fails on every such change, and can't tell an allowed weakening from a
broken caller. The app is left with no command that fails only on a breaking change.

This was tried on the getting-started app, with the ratchet of PR #483 (at `e9329f9`). One commit allows the search to
stop trying 9 and 10 rides for `issue`. The next raises that limit, and makes `use_rides` refuse a single ride:

| The change | `pnk diff BASE` | `pnk diff BASE --ratchet` |
|---|---|---|
| the allowed weakening alone | 1 | 0 |
| the allowed weakening, and the breaking change | 1 | **0** |

A shop's lead raised the question on RFC 0019 (#205). It moved to #184, where the ratchet is built.

## Scope

**In scope:** whether `--ratchet` fails on a breaking change, and how `pinky.yml` allows one.

**Out of scope:**
- **What counts as breaking.** That stays as RFC 0008, RFC 0019, RFC 0024 and RFC 0025 say. This RFC only decides what
  `--ratchet` does with it.
- **What is shown and never judged.** A changed constant or a new order of a flow's parts that isn't breaking (RFC
  0016, RFC 0024) still doesn't decide the exit code.
- **`pnk diff BASE` without `--ratchet`.** It stays a report, with exit code 1 for a breaking change or a weakening.

**Follow up:** None. It is built after the first pull request of the ratchet (#184).

## Design

### An example, from start to end

**A breaking change needs the same two steps as a weakening: a person allows it, then the code changes.**

The getting-started app sells ride passes. Single rides are now sold at the gate, so `use_rides` should take at least
2 rides. A person writes the entry first, in a change of its own, and approves it:

```yaml
ratchet:
  Passes:
    breaking:
      - { change: "use_rides: the input rides had min: 1, and now has min: 2", because: "single rides are sold at the gate now" }
```

Then the code changes, in a second change:

```ruby
input { field :rides, Integer, min: 2 }
```

`pnk diff origin/main --ratchet` gives exit code 0. This isn't built yet, so this is what it will say on 2027-01-01.
The first line is what `pnk diff` prints today:

```text
breaking  Passes: use_rides: the input rides had min: 1, and now has min: 2
  Allowed by pinky.yml, at line 4: breaking: use_rides: the input rides had min: 1, and now has min: 2, because: single rides are sold at the gate now
```

**Without the entry, it fails** with exit code 1, and `Next:` gives the entry to write:

```text
breaking  Passes: use_rides: the input rides had min: 1, and now has min: 2
  This breaks a caller, and no entry under ratchet: in pinky.yml lets it.
  Next: if this is meant, a change of its own adds this under ratchet: Passes: in pinky.yml, and a person approves it: breaking: [{ change: "use_rides: the input rides had min: 1, and now has min: 2", because: "…" }]. Else change the code back.
```

**The most likely mistake is to write the entry and the code in one change.** The ratchet of PR #483 already refuses
that, with exit code 1. This is what it says today:

```text
refused  the change: it changes both what is checked (pinky.yml) and the code (app/passes/operations/use_rides.rb)
  Next: split it. First a change to pinky.yml alone, which a person approves. Then the code, in a change of its own.
```

*The ratchet reads the entry from the base commit, so the code can't allow its own break.*

```mermaid
sequenceDiagram
  actor Person
  actor Agent
  participant Pnk as pnk diff origin/main --ratchet
  participant Base as origin/main
  Person->>Base: merges pinky.yml with breaking: and its reason
  Agent->>Pnk: the new min: 2 of use_rides
  Pnk->>Base: reads the contract files and pinky.yml
  Base-->>Pnk: min: 1, and the entry that quotes the line
  Pnk-->>Agent: breaking, allowed by pinky.yml at line 4. Exit code 0
```

### The rules

- **`--ratchet` fails on a breaking line,** as it does on a weakening, unless an entry allows it. It is one more kind
  that decides the exit code, in the list of RFC 0016, "The ratchet".
- **`breaking:` takes a list,** under a module in `ratchet:`. Each entry has `change:` and `because:`, and both are
  required. A mistake is exit code 2, as everywhere in `pinky.yml`.
- **`change:` is the line as `pnk diff` prints it,** without its kind and without the module, since the module is the
  key above it. Runs of spaces count as one. It must be the whole line. So an entry allows this one change, and not a
  later one that reads almost the same. `check-examples.rb` permits a change of Pinky's own example apps in the same
  way: an accepted RFC quotes the whole line.
- **Which entries count** stays as RFC 0016 says: in an implementing change, those of the base commit; in a defining
  change, also its own, for what it changes itself. A new version of Pinky in the `Gemfile` is such a change.
- **It works once.** It has done its work once a commit of the base made that change. To see it, Pinky compares each
  commit with the commit before it, along the base's first parents, from the commit that added the entry, that one
  included. So an entry that lands with its break, in one defining change, has done its work there. And a limit that
  goes from 1 to 2, back to 1, and to 2 again can't use one entry twice. The lines are those that the Pinky that runs
  now prints for each pair of commits, from their contract files. After that, a change that prints the same
  line again fails, and `Next:` says to delete the entry first. An entry whose work is done is listed as `done`, with
  the others (RFC 0016, "Loosening it").
- **`--json`** gives a breaking change the same `backwards`, `allowed_by` and `ratchet_next` as a weakening.

| Case | `--ratchet` |
|---|---|
| A breaking line, and no entry | 1, and `Next:` gives the entry |
| A breaking line, and an entry in the base commit that quotes it | 0 |
| An entry with a typo, with the module in front, or with words that a new version of Pinky changed | the break fails as if there were no entry, and `Next:` gives the exact text |
| An entry that quotes a weakening | the weakening fails as before: it needs its own entry (RFC 0016) |
| The same line again, after the entry was used | 1, and `Next:` says to delete the entry |
| The same line again, after the limit went back and forth | 1: an earlier commit used the entry |
| The entry and the code in one change | 1: a mixed change |
| A break that a new version of Pinky makes, with its entry in the same change | 0: a defining change may use its own entries |

### What it costs

- **An app that wants breaking changes without a question has to write an entry for each.** That is the point: someone
  who calls the module has to be thought of. An app that doesn't want this doesn't use `--ratchet`.
- **An entry can't be checked when it is written,** since the break comes in a later change. A typo shows only then, as
  a failure whose `Next:` gives the right text. An entry that never matches stays until someone deletes it.
- **A new version of Pinky can reword a line,** since the words of `pnk diff` may change in any release. Then an entry
  that quotes the old words allows nothing, and the break fails, as for a typo. `Next:` gives the new text. An old entry
  that was used can then read as not used, but it still allows only a line with its exact words.
- **A break that `pnk diff` doesn't see still passes,** such as a stricter guard under the same sentence. `pnk diff`
  lists those, and only a review finds them.
- **"It works once" reads the history,** so it isn't a guarantee. It reads the contract files of each commit since the
  entry was added, once for each entry. If the base's history was rewritten, by a force push or by squashing a
  long-lived branch, the commits that used the entry can be gone. Then an entry that was used can allow the same break
  a second time. A squash merge of each pull request into `main` is fine: the entry's change and the code's change are
  each one commit on the first-parent line.

## Contract changes

- `pnk diff BASE --ratchet`: fails with exit code 1 on a breaking change that no entry allows — so that an app that
  allows a weakening still has a gate for breaking changes. *Compatible*: `--ratchet` isn't released yet.
- `pinky.yml`: `breaking:` under `ratchet:`, with `change:` and `because:` — a person allows one breaking change.
  *Compatible*: a new key.

## Rule changes

**Added:** in an app that uses `--ratchet`, a breaking change that `pnk diff` sees needs a person's approval, once.

## Migration path

None. No app uses `--ratchet` yet.

## Prior art

- **Pinky's own gate,** `check-examples.rb` (#467), fails on a breaking change and on a weakening of its example apps.
  It permits one by the whole line that `pnk diff` prints, quoted in an accepted RFC. This RFC gives apps the same gate.
- **[API Extractor](https://api-extractor.com/pages/setup/configure_api_report/)** (read on 2027-01-01) keeps a report
  of a TypeScript package's public API in Git. A production build doesn't update the report, so a changed API shows
  as a diff in the pull request, and a `CODEOWNERS` file can ask named people to approve it. Good: the approval is
  part of the change. Less good: it asks for no reason, and any change of the API needs it, breaking or not.

## Grounding

- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 1.** Hyrum's Law: any observable change is
  depended on by somebody. So a break is never silent, and a person says why.
- **Meyer, "Applying 'Design by Contract'" (1992).** RFC 0008 takes its kinds of change from him. A breaking change
  takes away what a caller was promised, which is as serious as a weaker guarantee. **Departure:** Meyer treats a
  change of contract as a new contract. Here the old one ends only when a person allows it.

## Alternatives

1. **Do nothing, and say how an app gates breaking changes.** It could read `pnk diff BASE --json` and fail on
   `"kind": "breaking"`. That works, but each app writes its own script, and the `--json` format is provisional (RFC
   0008). The approval would have no place and no reason.
2. **A separate option,** `--ratchet --breaking`. Simpler to turn off, but every app has to know it exists. An app that
   reads "nothing goes backwards" on `--ratchet` would still miss a broken caller. One more option to learn for one
   kind of change.
3. **Fail on a breaking change with no way to allow it.** Then an app could never make one with `--ratchet` on.

## Unresolved questions

None that block acceptance.

## Discussion

### First round

- **A print farm's lead** approves, with three points that don't block. Each is taken:
  - **Whether the commit that adds the entry counts.** It does. So an entry that lands with its break, in one defining
    change, has done its work there.
  - **A rewritten history.** What it costs now says that a used entry can then allow the same break a second time, and
    that a squash merge of each pull request is fine.
  - **A reworded line.** What it costs now says that a new version of Pinky fails closed, as a typo does. "It works
    once" says that it uses the words of the Pinky that runs now, for each pair of commits.
