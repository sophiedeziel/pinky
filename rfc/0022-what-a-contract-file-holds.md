# RFC 0022: No secret in a contract file, and where the files go

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#PRNUMBER
- **Amends:** RFC 0016 (which constants have their value in the contract file), RFC 0008 (the folder of the contract
  files is public, and which of their formats stay readable)
- **History:** draft 2026-12-29 · discussion 2026-12-29

## Summary

A contract file records the value of a constant only when the app's code writes that value out. Any other constant is
listed by its name, without its value, so a key read from the environment never gets into a committed file. The files go
in `contracts/`, one per module, such as `contracts/passes.json`. `pnk diff` keeps reading a format that existed only on
`main`.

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
constants assigned at once, or a constant of Ruby's or of a library, such as `Float::MAX`.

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
module. The name is there even when the value is `nil` or a hash. Otherwise the file would still change from one machine
to the next. In the file it looks like this (the format is provisional):

```json
{"name": "KEY", "value": "not written out in the code"},
{"name": "MOST_RIDES", "value": "100"}
```

A text is recorded with its quotes, so a constant that holds those very words can't be mistaken for it.

### What this costs

- **A changed value may never show.** When a constant isn't written out, `pnk diff` can't say that its value changed. It
  shows that the constant is new, is gone, or stopped being written out. This gap joins the ones that `pnk diff` always
  prints.
- **Some harmless constants lose their value.** `ALL = (1 << MATERIALS.size) - 1` is listed by its name, because of
  `.size`.

In four apps, 39 constants have their value recorded today. **38 keep it,** and the one above doesn't. Another 16, such
as hashes and blocks, aren't in the file today and would be listed by name.

### A gap: limits and sentences

**`field :rides, Integer, min: Integer(ENV.fetch("PIN"))` still puts that number in the file.** So does a guard, a rule
or a `because:` whose sentence has a value inserted in it. This RFC doesn't change that, for three reasons:

- **Callers are told most of these.** For an input: `rides must be at least 4321, got 1`. A guard's sentence is in its
  refusal. But nobody is told the limit of an aggregate's or an event's field, or a `because:`. A secret there would
  reach the file with no other sign.
- **The comparison needs them.** A tighter limit of an input is a breaking change, and rules and guards are known by
  their sentences (RFC 0008). Without the number, `pnk diff` would miss a tighter limit, or call every such limit
  breaking.
- **The same rule could cover limits, at a price.** Pinky doesn't know today where a limit was written. It would have to
  find each `field` line and follow what it's given: a constant, a hash shared with `**RIDES`, a method. A limit it
  couldn't follow would then be missing from the contract.

Such an app also gives another file on another machine, and `pnk diff` shows the limit as changed. **The guide has to
say plainly that a module reads nothing from outside.** RFC 0011 asks that already of what `app.rb` loads.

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
- **Commit the folder.** `pnk diff BASE` reads it from the other commit.
- **A passing check of the whole app removes the file of a module that is gone.** Otherwise `pnk diff` would still see
  its promises. `pnk check MODULE` writes that module's file and removes none.
- **Only `.json` files count there.** One that isn't a contract is never removed or overwritten: it gives exit code 2.

### Which formats stay readable

RFC 0008 says that `pnk diff` reads every format "used since the previous minor release". **A format that a command on
`main` wrote counts as one of the next release,** even if no release ever had it. So an app that tracks `main` can
always compare with its last commit, and has as long to move on as one that pins releases.

The count starts with the first commit on `main` whose `pnk check` writes files. Shapes from before that were never in
an app, so nothing reads them.

## Contract changes

- The contract file: a constant that isn't written out in the code is recorded by its name, without its value — a secret
  must not reach a committed file. *Compatible*: no command writes the file yet.
- `contracts/`, and the names of the files in it: new, public — apps commit them, and scripts will name them.
  *Compatible.* Moving them later would be breaking.
- `pnk check`: exit code 2 when two modules would have the same file, or when a `.json` file in `contracts/` isn't a
  contract — nothing is overwritten. *Compatible*: the command isn't built yet.
- `pnk diff`: also reads each format that a command on `main` wrote before the next release — RFC 0009 protects an app
  that tracks `main` in the same way. *Compatible*: the command isn't built yet.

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
