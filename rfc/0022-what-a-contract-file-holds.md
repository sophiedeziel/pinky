# RFC 0022: Which constants a contract file records, and where the files go

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#224
- **Amends:** RFC 0016 (which constants have their value in the contract file), RFC 0008 (the folder of the contract
  files is public, and which of their formats stay readable)
- **History:** draft 2026-12-29 · discussion 2026-12-29 (revised after the first round of reviews, 2026-12-29) ·
  accepted 2026-12-29 (merged as PR #224) · corrected the Summary and the gaps: what the
  code declares only on a condition (PR #301)

## Summary

A contract file records the value of a constant only when the app's code writes that value out. Any other constant
that is assigned is listed by its name, so no constant's value gets in from outside the code. A value can still get in
by other ways, such as a field's limit: see "The gaps". The files go in `contracts/`, one per module, such as
`contracts/passes.json`. `pnk diff` keeps reading a format that existed only on `main`.

No command writes these files yet. All three have to be settled before the first one does.

## Motivation

RFC 0016 has the contract file record "the value of each constant of the module that is a number, a text, or a list of
those". The file is committed (RFC 0008). So this puts a real key in the repository:

```ruby
module Payments
  extend Pinky::Module
  KEY = ENV.fetch("STRIPE_KEY", "sk_test")
end
```

A shop's lead found it while reviewing the code that makes these files. Tried on Pinky at `2970b02`, in the app that
`pnk new` creates:

| In the module | With `STRIPE_KEY=sk_live_A`, the file says |
|---|---|
| `KEY = ENV.fetch("STRIPE_KEY", "sk_test")` | `sk_live_A` |
| `ALIAS = KEY` | `sk_live_A` |
| `LIST = [KEY, "x"]` | `sk_live_A`, `x` |
| `PIN = Integer(ENV.fetch("PIN", "1"))` | the number that was in `PIN` |

It also breaks a promise of RFC 0008, that the same code gives the same file on any machine. With
`KEY = ENV["STRIPE_KEY"]`, the constant isn't even in the file on a machine without the key, since it is `nil` there.

RFC 0008 calls file names public, and no RFC says where these files go. It also leaves open whether a format that no
release had stays readable.

## Design

### An example, from start to end

A ferry company sells passes. Its module has five constants:

```ruby
# app/passes.rb
module Passes
  extend Pinky::Module
  exposes :issue, :use_rides, :show_pass

  MOST_RIDES = 100
  SEASON_DAYS = 26 * 7
  MOST_GROUP_RIDES = MOST_RIDES * 10
  HELP_EMAIL = ENV.fetch("HELP_EMAIL", "help@ferry.example")
  PIERS = ["North"]
  PIERS << "South"
end
```

**1. You run `pnk check`, and commit the file it writes.** This is the constants' part of `contracts/passes.json`:

```json
"constants": [
  {"name": "HELP_EMAIL", "value": "not written out in the code"},
  {"name": "MOST_GROUP_RIDES", "value": "1000"},
  {"name": "MOST_RIDES", "value": "100"},
  {"name": "PIERS", "value": "not written out in the code"},
  {"name": "SEASON_DAYS", "value": "182"}
]
```

Three values can be worked out from the text of the code. `HELP_EMAIL` comes from the environment, and `PIERS` no
longer holds what its line says. So the file has only their names.

**2. You change `MOST_RIDES` to 120 on a branch,** and run `pnk check`, then `pnk diff main`:

```
shown  Passes: the constant MOST_GROUP_RIDES was 1000, and is now 1200
shown  Passes: the constant MOST_RIDES was 100, and is now 120
```

`MOST_GROUP_RIDES` has a line too, since its value follows. Neither is judged: a reviewer decides whether it was meant.

**3. Someone sets `HELP_EMAIL=boss@ferry.example` on their machine,** and runs `pnk check`. The file is the same,
byte for byte, so there is nothing to commit, and `pnk diff` shows no change. **It also shows none when you change the
default, `"help@ferry.example"`, in the code.** That is what the rule costs.

The same example, for `MOST_RIDES` and `HELP_EMAIL`:

```mermaid
sequenceDiagram
  actor You
  participant pnk
  participant Code as app/passes.rb
  participant File as contracts/passes.json
  participant Main as the same file on main
  You->>pnk: pnk check
  pnk->>Code: load the app, search and prove
  pnk->>Code: when all is well, read the text of the file
  Code-->>pnk: MOST_RIDES = 120, HELP_EMAIL = ENV.fetch(…)
  pnk->>File: write MOST_RIDES with 120, HELP_EMAIL by name only
  You->>pnk: pnk diff main
  pnk->>File: read
  File-->>pnk: MOST_RIDES is 120
  pnk->>Main: read
  Main-->>pnk: MOST_RIDES is 100
  pnk-->>You: MOST_RIDES was 100, and is now 120
```

**None of this is built yet.** The values come from running a sketch of the rule on this module, and the changes from
the comparison that is on `main`. How `pnk diff` prints them may change, and it also prints what it can't show.

### New names

| Name | Meaning | Source |
|---|---|---|
| **written out in the code** | Said of a constant whose value can be read from the text of the app's code, without running it. | Plain words. "Literal" is Ruby's term for `5` or `"a"`, and this also covers arithmetic on literals and other constants. |
| **`contracts/`** | The folder of the contract files, in the app's top folder. | "Contract file" is RFC 0008's term. |

### Which constants have their value recorded

**A constant is written out in the code when its value is one of these:**

| | Examples |
|---|---|
| a number, or a text with nothing inserted | `280`, `1.5`, `"kg"`, a heredoc |
| arithmetic on numbers that are written out: `+ - * / % **`, `<< >> & \| ^ ~`, and a sign | `(1 << 53) - 1` |
| another constant that is itself written out | `Limits::MOST * 2` |
| a list of those | `[1, 2, MOST]`, `%w[kg g]` |
| any of them with `.freeze` | `%w[kg g].freeze` |

**Everything else isn't,** whatever it gives: any other method call, a text with `#{…}`, a condition, `||=`, two
constants assigned at once, `__FILE__`, or a constant of Ruby's or of a library, such as `Float::MAX`.

Three more conditions keep it safe:

- **The constant is assigned in a file under `app/`,** right in the body of a module or a class. So is every constant
  that it names. A file elsewhere may be one that Git ignores, such as `config/secrets.rb`.
- **Pinky can find and read that line.** When it can't, as for a constant made by `const_set` or in an `eval`, the
  constant isn't written out.
- **The constant still holds what the code says.** A text or a list can be changed after it is assigned, as with
  `KEYS = []` and then `KEYS << ENV["KEY"]`.

**The recorded value is worked out from the text of the file, and never taken from the running program.** So a mistake
in this rule can leave a value out, but can't let one in from outside the code.

**Every other constant of the module is recorded by its name alone,** whatever it holds, unless it is a class or a
module. Once the constant is assigned, its name is there even when the value is `nil` or a hash. Otherwise the file
would change from one machine to the next whenever such a value does. Some cases where it still can are in "The gaps".
In the file it looks like this (the format is provisional):

```json
{"name": "KEY", "value": "not written out in the code"},
{"name": "MOST_RIDES", "value": "100"}
```

A text is recorded with its quotes, so a constant that holds those very words can't be mistaken for it.

### What this costs

- **A changed value may never show.** When a constant isn't written out, `pnk diff` can't say that its value changed. It
  shows that the constant is new, is gone, or stopped being written out. This gap joins the ones that `pnk diff` always
  prints. The first time a constant isn't written out, `pnk diff` says that its value may come from outside the code,
  and that there is nothing to do unless it should be written out.
- **Some harmless constants lose their value.** `ALL = (1 << MATERIALS.size) - 1` is listed by its name, because of
  `.size`. So is a constant that names one from `lib/`. Shared limits keep theirs in `app/limits.rb` (RFC 0013).

In four apps, 39 constants have their value recorded today. **38 keep it,** and the one above doesn't. Another 16, such
as hashes and blocks, aren't in the file today and would be listed by name.

### The gaps

**A module that reads the environment can still put a value in the file in other ways:**

| In the code | In the file |
|---|---|
| a field's `min:` or `max:` | the limit, and the values the search tried: `"min": 4321, "tried": [4321, 4322]` |
| the same, corrected to `min: 5000` | `"not_allowed": [4321, 4322]`, for as long as the new limits don't allow them |
| a sentence or a `because:` with a value inserted, a refusal code, or the name given to `const_set` | that text |
| `KEY = "sk_live_A"` in a file under `app/` that isn't committed as it is | the key: it is written out |

**A list that is changed only when the environment has a value can still make the file differ between machines.** With
`PIERS = ["North"]` and then `PIERS << ENV["PIER"] if ENV["PIER"]`, it is recorded with its value, `["North"]`, on a
machine without `PIER`, and by its name alone on one that has it. The value of `PIER` itself never gets in.

**So can anything else that the code declares only on a condition.** A constant, a class, a call, a field, a guard or
a rule is in the file only on a machine where the condition holds. With `GUARDED = 5 if ENV["SK"]`, the constant is
listed by its name on a machine that has `SK`, and is missing on one that hasn't. For a call, an input, a guard or a
rule, comparing the two files can report a breaking change or a weakening, although the code is the same.

The same goes for a condition that decides what a constant holds, such as a class or a second value, or whether it is
private or removed in an inner class. `PICKED = ENV["SK"] ? 5 : 6` is no such case: it is listed by its name on both
machines.

**The rule isn't extended to limits and sentences.** The comparison needs them: a tighter limit is a breaking change,
and rules and guards are known by their sentences (RFC 0008). Pinky also doesn't know where a limit was written, so it
would have to follow what each `field` line is given. A limit it couldn't follow would be missing from the contract.

**Pinky doesn't ask Git about a file under `app/`.** The same code has to give the same file outside a repository too.
And Git's answer isn't enough: after `git update-index --skip-worktree`, a changed file is neither shown as changed nor
called ignored.

**The guide has to say that a module reads nothing from outside,** as RFC 0011 asks of what `app.rb` loads, and that
what isn't committed stays out of `app/`.

**To take such a number out,** correct the code first. It can be in the files of several modules, since a flow's file
also records the inputs of a part from another module. Then:

- **If the base commit's contract files don't have it,** take from there the file of each module that has it now, and
  run `pnk check` again. Nothing is lost.
- **If they do,** delete the contract file of each module that has it, and run `pnk check` again. Those files then
  forget every value they remembered (RFC 0016, "The ratchet"). `pnk diff BASE --ratchet` fails on that change, and its
  way out, `lose: [4321, 4322]`, would write the number in `pinky.yml`. So a person has to let that one change through
  without `--ratchet`.
- **Replace a secret that was committed.** Git keeps it either way.

### Where the files go

**One file per module, in `contracts/`,** named as the module's own file is (RFC 0013):

| Module | Its code | Its contract |
|---|---|---|
| `Passes` | `app/passes.rb` | `contracts/passes.json` |
| `PDFExport` | `app/pdf_export.rb` | `contracts/pdf_export.json` |
| `Harbour::Crossings` | in an app that doesn't use `load_app`, since RFC 0014 refuses it otherwise | `contracts/harbour/crossings.json` |

- **A nested module has a folder of its own,** so `Harbour::Crossings` and `HarbourCrossings` have two files. Names are
  in small letters, so no two files differ only by case, which some disks ignore.
- **Two modules that would share a file are refused.** `PDFExport` and `PdfExport` are both `pdf_export`. `pnk check`
  then gives exit code 2 before it searches anything, and `Next:` says to rename one.
- **Commit the folder.** `pnk diff BASE` reads it from the other commit. A tool that merges first and checks after has
  to land the files of the merged result (RFC 0016, "The ratchet").
- **A passing check of the whole app removes the file of a module that is gone.** Otherwise `pnk diff` would still see
  its promises. `pnk check MODULE` writes that module's file and removes none.
- **Only `.json` files count there.** One that isn't a contract is never removed or overwritten: it gives exit code 2.

### Which formats stay readable

RFC 0008 says that `pnk diff` reads every format "used since the previous minor release". **A format that a command on
`main` wrote counts as one of the next release,** even if no release ever had it. So an app that tracks `main` can
always compare with its last commit, and has as long to move on as one that pins releases.

**`pnk check` reads the same formats,** for the values that the file remembers, and writes the newest one. An older
format isn't an error there.

The count starts with the first commit on `main` whose `pnk check` writes files. Shapes from before that were never in
an app, so nothing reads them.

## Contract changes

- The contract file: a constant that isn't written out in the code is recorded by its name, without its value — no
  constant's value may get in from outside the code. *Compatible*: no command writes the file yet.
- `contracts/`, and the names of the files in it: new, public — apps commit them, and scripts will name them.
  *Compatible.* Moving them later would be breaking.
- `pnk check`: exit code 2 when two modules would have the same file, or when a `.json` file in `contracts/` isn't a
  contract — nothing is overwritten. *Compatible*: the command isn't built yet.
- `pnk check` and `pnk diff`: also read each format that a command on `main` wrote before the next release — RFC 0009
  protects an app that tracks `main` in the same way. *Compatible*: neither command is built yet.

## Rule changes

None is removed or weakened. What `pnk diff` can show gets smaller: see "What this costs". It never judged a constant.

## Migration path

None: no app has a contract file yet.

## Prior art

- **The prototype** (`pinky-shop-sample` at `8759418`; read for reasons, no code taken) keeps each contract beside its
  module, as `app/sales/contract.yml`. **Changed:** `Pinky.load_app` refuses a file under `app/` that isn't Ruby.
- **Rails' `db/schema.rb`** is written by a tool, committed, and reviewed in the same change as the code, as these are.
- **A throwaway sketch** of this rule, with Prism, the parser that comes with Ruby. On 3.3.6, 3.4.4 and 4.0.9 it gave
  the same answers for 33 constants: 10 written out, and 23 that aren't. It also gave the counts above. The script is in
  the pull request.

## Grounding

- **Saltzer and Schroeder, "The Protection of Information in Computer Systems" (1975), fail-safe defaults.** Decide by
  what is permitted, not by what is excluded: a mistake then refuses something harmless, and is noticed. Hence a short
  list of what is recorded, and not a list of what looks like a secret.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 1.** Hyrum's Law: scripts will name these files
  as soon as they exist. So the folder is settled first.
- **Evans, *Domain-Driven Design*, published language.** The contract is what a module says to others. **Departure:** a
  module's constants are private to it, and RFC 0016 records them all the same, for its reviewers.

## Alternatives

For secrets:

1. **Do nothing, and warn in the guide.** The first app that misses the warning commits a key, and Git keeps it.
2. **Record a fingerprint of each value.** A change would show. But a short secret can be guessed from its fingerprint,
   and the file still differs between machines.
3. **Record numbers only.** A number can be a secret too, and harmless texts would be lost.
4. **Leave out what isn't written out, without a word.** Shorter files. But nobody would see that Pinky doesn't follow a
   constant.

For the folder:

5. **`contracts/Passes.json`,** named after the module, as the files in `spec/` are (RFC 0016). A TLA+ file has to have
   its module's name, and a contract doesn't. `PDFExport.json` and `PdfExport.json` would be one file on some disks.
6. **`sig/pinky/`,** beside the generated signatures (RFC 0010). One folder for all that Pinky writes. But that folder
   is for type checkers, and a contract is for reviewers.

For formats:

7. **Only released formats stay readable.** Less code to keep. But an app that tracks `main` would get "can't read" from
   its own last commit.

## Unresolved questions

None that block acceptance.

## Discussion

### Before this RFC opened

- **The shop's lead** found that a constant read from the environment is written into the file.
- **Issue #29** asked where the files go, and which formats stay readable, before the first command writes one.

### First round

- **The shop's lead** asked for changes. Taken:
  - the title and the Summary promised that no secret gets in, and the rule only keeps out the value of a constant;
  - a number from the environment stays under `not_allowed` after the code is corrected, and `lose:` would write it
    again;
  - Git's own answer about a file isn't enough;
  - `__FILE__`, a constant from `lib/`, the formats that `pnk check` reads, and what a landing tool commits.
- **The to-do app's lead** approves. Taken: `pnk diff` says whether there is anything to do.
- **The maintainer** found that a file under `app/` can be ignored by Git too. It is a named limit.
- **The shop's lead** then looked at its two changes, tried the steps that take a number out, and approves. Taken: the
  number can be in more than one module's file, and `lose:` would name the value beside it too.

### After it was accepted

- **Sophie** asked for an example of using what is proposed, and for a call diagram. Both are at the start of the
  Design. No decision changed.
- **The author,** writing that example, found that a list changed only when the environment has a value can make the
  file differ between machines. It is a named gap, and the rule is the same.
- **The maintainer** found that a constant assigned only on a condition also makes the file differ. The print farm's
  lead and the social network's lead found more such cases, for constants and for calls, inputs, guards and rules. The
  gap now says what they have in common. The rule is the same.
