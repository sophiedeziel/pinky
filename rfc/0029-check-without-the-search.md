# RFC 0029: A faster check while you work, without the search

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#385
- **Amends:** RFC 0008 (the options of `pnk check`, and what exit code 0 means)
- **History:** draft 2026-12-30 · discussion 2026-12-30 · accepted 2026-12-31 (merged as PR #385)

## Summary

`pnk check --no-search` proves what it can and skips the search. It says which rules are proved, which ones go wrong, and
which ones it didn't check. It never says that the check passed, and it writes no file. `pnk check` stays as it is, and is
the one to run before a merge or a release.

## Motivation

Sophie asked for it on 2026-12-30, as an optional faster mode for daily work.

`pnk check` plays runs of calls (the search), then proves rules one step at a time (the proof). In an app with many linked
modules, most of the wait can be the search. CPU with each app's own settings, on `main` at `28a3f60`, Ruby 3.4.4, on a busy
machine. Two runs each, and one for the print farm:

| App | Whole check | Proof alone | Rules proved, either way |
|---|---|---|---|
| a social network | 75.2 and 67.9 s | 3.6 and 2.3 s | 40 of 102 |
| a to-do app | 66.6 and 62.6 s | 7.7 and 7.1 s | 29 of 58 |
| a shop | 214.3 and 227.8 s | 65.7 and 80.5 s | 51 of 73 |
| a print farm, one of its two modules | 4.3 s | 6.7 s | 15 of 16 |

The same rules were proved with and without a search, in all four. Someone who edits a guard can have that part of the
answer in seconds. The last row shows the limit: where the search is short, nothing is gained.

**The whole check should get faster too,** once it proves before it searches. In a trial of that order, the shop's took 126.0
and 118.4 s. The option then saves less there. It still skips the search, which is most of the wait of the first two apps.

## Scope

**In scope:**
- the option `--no-search` of `pnk check`: what it runs, what it prints, its exit codes, and what it doesn't write.

**Out of scope:**
- **The order of the proof and the search in a whole check.** Proving first gives the same results in less time. It
  changes nothing that an app can observe, so it needs no RFC.
- **Skipping only the proved rules during the search.** It was measured on the four apps and saves nothing (see
  Alternatives).
- **A setting in `pinky.yml`.** A setting would make the weaker check the usual one, for everyone, without a word.

**Follow up:** None.

## Design

### Example

The ferry company's app sells passes with prepaid rides, as `pnk new` creates it. Someone loosens the guard of `UseRides`
by one ride, and wants a quick answer:

```sh
pnk check --no-search
```

This is what it will say. It isn't built yet (2026-12-30):

```text
Passes: 1 rule, 0 proved

Problem 1. A rule may break: a pass never has fewer than zero rides left (Passes::UseRides)
  From #<Passes::Pass rides_left: 0> with {rides: 1}.
  No search was made, so nothing shows whether a run leads to that state.
  Next: correct the guards of Passes::UseRides, or run pnk check to look for a run.

Not checked without the search: guards that refuse for no rule, and whether a run reaches each call.
1 problem found. This isn't a whole check: run pnk check before you merge.
```

The state and the input are those that the proof gives today for this mistake when no search is made. With the guard
corrected, it will say:

```text
Passes: 1 rule, 1 proved

Not checked without the search: guards that refuse for no rule, and whether a run reaches each call.
No problem found in what was checked. This isn't a whole check: run pnk check before you merge.
```

**The likely mistake is to take this for a pass.** Tighten the guard by one ride instead, so that nobody can use their last
one. The rule still reads proved here, and only `pnk check` finds the guard that refuses too much. That is why the last
line is always there.

*Without the search, the proof has a state but no run that leads to it.*

```mermaid
sequenceDiagram
  actor Person
  participant Pnk as pnk
  participant App as The app's code
  participant Z3
  Person->>Pnk: pnk check --no-search
  Pnk->>App: run UseRides with unknown values
  App-->>Pnk: every path it can take
  Pnk->>Z3: can a path break the rule?
  Z3-->>Pnk: yes, with 0 rides left and 1 used
  Pnk->>App: play that state and input as plain Ruby
  App-->>Pnk: the rule breaks
  Pnk-->>Person: the state and the input, and exit code 1
```

### New names

| Name | Meaning | Source |
|---|---|---|
| `--no-search` | Leave the search out of this check. | "Search" is RFC 0007's word. `--no-` turns a part off, as in `git commit --no-verify`. |
| **not checked** | Said of a rule that this run neither proved nor found broken. | Plain words. It isn't a level. |

### What it finds, and what it misses

Each mistake was planted alone in the app that `pnk new` creates, and checked with a search and with one of no steps:

| Mistake | `pnk check` | `--no-search` |
|---|---|---|
| A guard lets too much through | fails, with the calls | fails, with a state and an input |
| `decide` raises an error | fails, with the calls | fails, with a state and an input |
| A flow breaks its own rule | fails, with the calls | **the rule is not checked** |
| A guard refuses too much | fails, with the calls | **missed: the rule reads proved** |

### The rules

1. **A rule is proved, wrong or not checked.** `proved` means what it means in a whole check. A rule that the proof can't
   settle is "not checked", with the reason. It is never called searched, or checked at runtime only.
2. **A rule that the app accepts at a lower level never fails this check.** The proof may start from a state that no run
   reaches, and only a search can tell. `pnk check` passes such a rule today and marks the case `UNCONFIRMED`. This check
   marks it so too, with exit code 0. The same goes for a rule of a module that is only linked to the one named, whose
   level isn't judged today either. Any other rule that goes wrong is a problem.
3. **What only a search shows is left out,** and the report says so each time: guards that refuse for no rule, and calls
   that no run reached.
4. **It writes nothing:** no contract file and no signatures. A contract records how far a search went (RFC 0008).
5. **It takes a module,** as `pnk check MODULE` does, and it can be used with `--json`. The document then says that no
   search was made, and lists the rules that weren't checked.
6. **The settings of a search in `pinky.yml` have no effect,** and a mistake in that file is still refused.
7. **It is refused together with `--strict`** (RFC 0016), with exit code 2: that option is for the end of the work, and this one
   leaves part of the check out.

| What it finds | Exit code |
|---|---|
| A rule that goes wrong, or code that fails, from some state | 1 |
| The same, for a rule whose lower level the app accepts with `accept:`, or a rule of a linked module that isn't judged | 0, marked `UNCONFIRMED` |
| A Ruby file under `app/` that wasn't required | 1, as today |
| No problem in what was checked | 0 |
| Time that ran out, a file read while it ran, a wrong argument, an app that doesn't load | 2, as today |

**Exit code 0 means that no problem was found in what was checked, and not that the check passed.** RFC 0008 says so for this
option. A script that has to know whether the app passes runs `pnk check`.

### What it costs

- **It can be mistaken for the whole check,** above all in a script that reads only the exit code. The last line helps a
  person, and nothing helps the script. In the shop, 22 of 73 rules aren't checked, those of its money flows among them, and
  the exit code is 0 all the same.
- **A problem may be impossible.** The proof can start from a state that no run reaches. A whole check says so, or shows
  the run. In the modules measured above, no rule is such a case today.
- **A real mistake can end with exit code 0,** when it breaks a rule that the app accepts at a lower level. It is listed as
  `UNCONFIRMED`, and only `pnk check` finds the run.
- **It can be slower than the whole check where the search is short.** The print farm's module took 6.7 s of CPU against
  4.3 s, in one run each.

## Contract changes

- `pnk check --no-search`: new option — a faster answer while someone works. *Compatible.*
- Exit code 0 of `pnk check --no-search`: no problem was found in what was checked — without the option, 0 still means that
  the check passed. *Compatible.*
- `--json` of `pnk check`: says whether a search was made, and lists the rules not checked — its form is provisional (RFC
  0008). *Compatible.*

## Rule changes

None. `pnk check` without the option gives every guarantee that it gives today.

## Migration path

None.

## Prior art

- **RFC 0007 turned down a check with the proof only,** because guards that refuse too much would go unnoticed, and a
  finding would come with no run. Both are true here. That is why this is an option, and why it never reads as a pass.
- **Test runners** have long had a quick run for one file and a full run before a merge.

## Grounding

- **Ousterhout, *A Philosophy of Software Design*, ch. 4.** An option adds to what a person has to learn. It is one word,
  and nobody needs it to be safe.
- **RFC 0007's own departure from Ousterhout holds here too:** the report shows what wasn't checked, because a user who
  can't tell has been misled.

## Alternatives

1. **Do nothing.** Proving first would save some of the time. But the search still has to end before the check answers.
2. **Skip only the proved rules during the search.** Measured on the four apps at `d978f4b`, the search alone took 42.2 and 42.2 s
   against 42.3 and 42.8 s, 21.7 and 21.7 against 22.0 and 21.8, 0.8 and 0.9 against 0.9 and 0.8, and 68.2 and 67.8 against
   67.6 and 69.0. Nothing is saved, and the search would no longer catch a mistake in the proof.
3. **Skip the search by itself when every rule of a module is proved.** Modules that flows link are searched together, and
   in none of the four apps is every rule proved. It would also hide guards that refuse too much, without a word.
4. **Lower the bounds of the search in `pinky.yml`.** It works today. But it changes what the contract files record, and it
   is easy to commit by mistake.
5. **Exit code 2 when a rule wasn't checked.** Safer for a script. But most apps have such a rule, so the option would
   nearly always end as if it had failed. A script couldn't tell it from an app that doesn't load, either.
6. **An exit code of its own, 3,** for "no problem found, and this wasn't a whole check", with 0 only behind another option.
   No script could then take it for a pass. But most tools read any code other than 0 as a failure, so
   `pnk check --no-search && git commit` would never reach the commit. Sophie chose 0.

## Unresolved questions

None.

## Discussion

- **The shop's lead asked for exit code 3** instead of 0, also for a rule that the app accepts at a lower level: RFC 0008 calls
  0 "the check passed", and a script reads only that. Sophie decided on 0 (2026-12-31), after reading that argument and what
  each code costs. Taken from the review: RFC 0008's table now says what 0 means with this option, and "What it costs" says
  what a script can miss.
- **The same lead looked for a sentence that passes this off as a whole check,** and found none.
