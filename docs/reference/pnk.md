# The `pnk` command

`pnk` is Pinky's command line. It comes in the gem `pinky-cli`, which an app needs only in development. In an app, run
it through Bundler: `bundle exec pnk`.

| Command | What it does |
|---|---|
| [`pnk new NAME`](#pnk-new-name) | Creates an app with one small module. |
| [`pnk check [MODULE] [--strict]`](#pnk-check-module) | Searches and proves the app's rules, says what it found, compares each module with its spec, and writes the app's contracts and signatures. |
| [`pnk explain [MODULE]`](#pnk-explain-module) | Says what a module does, what it refuses, and how strongly its rules hold. |
| [`pnk diff BASE`](#pnk-diff-base) | Compares the app's contracts with those of another commit, and says what is breaking or weaker. With [`--ratchet`](#pnk-diff-base---ratchet), fails when something goes backwards without a reason. |
| [`pnk console`](#pnk-console) | Opens a Ruby prompt with the app loaded, on an empty store. |
| [`pnk export tla [AGGREGATE]`](#pnk-export-tla-aggregate) | Writes the first spec of each module that has none, or of one aggregate, from the code. |
| [`pnk help`](#pnk-help) | Lists the commands. |

`pnk check`, `pnk explain` and `pnk diff` take [`--json`](#--json), and `pnk export` has an option of its own.

## `pnk new NAME`

Creates an app in a new folder, `NAME`, inside the current one, then installs its gems with `bundle install`.

**Argument:** `NAME`, required. It starts with a letter, and holds only letters, digits, `-` and `_`.

**Example:**

```sh
bundle exec pnk new ferry
```

```text
Created ferry, with one module: ferry/app/passes.rb.
Installing its gems, with bundle install.
Installed the gems of ferry.
Next: cd ferry, then bundle exec rake test.
```

The install uses the new app's `Gemfile`, also when `pnk` itself runs with `bundle exec`. It shows only what goes wrong.

**What it creates:**

| File | What it holds |
|---|---|
| `Gemfile` | `pinky-core` and `pinky-cli`, from Pinky's repository, with `minitest` and `rake`. It names the release tag of the `pnk` that created it, or `main` when that `pnk` isn't a release. |
| `app.rb` | The entry file, which loads the app. |
| `app/passes.rb`, `app/passes/` | The module `Passes`, in Pinky's file layout. |
| `test/passes_test.rb`, `Rakefile` | Two tests, and the task that runs them. |
| `Steepfile` | Settings for Steep, a type checker. Optional. It says how to use the [signatures](#the-signatures-it-writes) that `pnk check` writes. |

**What it refuses,** each with exit code 2:

- a missing name, or more than one;
- a name with other characters:

  ```text
  "1st" can't name an app.
  Next: use letters, digits, - and _, and start with a letter.
  ```

- a file or folder that exists already. It is left as it was:

  ```text
  ferry exists already.
  Next: choose another name, or remove it first.
  ```

- a folder that can't be created, for example without permission.

**When the install fails,** for example without network, the exit code is 2 too. The app stays, and `bundle install` says
what went wrong, above:

```text
bundle install ended with exit code 11, so ferry has no gems yet. The app is there.
Next: correct what bundle install said, then cd ferry, then bundle install, then bundle exec rake test.
```

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md),
[RFC 0013](../../rfc/0013-how-an-apps-files-are-laid-out.md)

## `pnk check [MODULE]`

Loads the app in the current folder, plays runs of calls to look for one that breaks a rule (the search), and tries to
show that no call can break one (the proof). It needs [Z3](https://github.com/Z3Prover/z3), the program that settles the
proof's questions.

**Argument:** `MODULE`, optional: the full Ruby name of one module, such as `Passes`. Without it, every module is checked.
A module is always searched together with those that flows link it to. Only those modules are walked, so it can pass
while the check of the whole app gives no answer, since code of another module [reads a file](#a-file-read-while-the-check-runs).

**Option:** `--strict`, optional. It also fails unless each module that has a spec does all that the spec asks for. See
[The progress report](#the-progress-report-of-a-module-with-a-spec).

**Example,** in the app that `pnk new` creates, with the guard of `UseRides` loosened by one ride:

```text
Problem 1. A rule breaks: a pass never has fewer than zero rides left (Passes::UseRides)
  1. Passes.issue(rides: 1) # creates pass_1
  2. Passes.use_rides(pass_id: pass_1, rides: 2)
  Passes::UseRides broke the rule "a pass never has fewer than zero rides left".
  Next: the guard "the pass has enough rides" let this call through: tighten it.

The check failed: 1 problem, listed above.
The signatures weren't compared with the code, since only a check that passes does that.
Next: correct Problem 1, then run pnk check again.
```

**What it prints before that,** for each search: how many rules reached each level, how far the search went, what each
operation and flow cost, what no run reached, and the rules that pass without being proved, with the reason. What no run
reached may come from the same mistake as a problem, so start with Problem 1.

**On standard error,** a check of more than a few seconds shows how far it is. It also warns before it makes a very large
number of calls from one state, which can take very long. Ctrl-C stops it.

**After Ctrl-C,** the check has no answer and writes no contract and no signatures, even when the app's code rescues
`Interrupt`. It says so in two lines, and ends as the signal ends any program: a shell shows exit code 130. Code that
rescues every stop keeps running, so a second Ctrl-C ends `pnk` at once. A Ctrl-C after the check has its answer waits
until its files are written, and then says whether it passed and wrote its signatures and contracts. A Ctrl-C while the
report prints says that the report may be cut short.

| What it finds | Exit code |
|---|---|
| A run that breaks a rule, or code that fails, also in a module that is only linked to the one you name | 1 |
| A guard that refuses a call for no rule, also when every rule passes | 1 |
| A rule below the level that is expected, or that the app accepts. With `MODULE`, only that module's rules are judged by their level, and not those of the modules linked to it. | 1 |
| A Ruby file under `app/` that wasn't required. A file that `app.rb` reads with `load` is reported too. | 1 |
| A constant that the app's code uses, such as `Date`, of a standard library that the app never requires. The app has it only because `pnk` loads that library for itself: without `pnk`, the code raises `NameError`. | 1 |
| [Signatures](#the-signatures-it-writes) in `sig/pinky/` that didn't match the code, when nothing else is wrong. It has brought them up to date, so the next run passes. | 1 |
| A level that may be another one on the next run, since time ran out or another thread got in the way | 2, or 1 when there is a problem too. The report then says both. |
| A [file read while the check runs](#a-file-read-while-the-check-runs) | 2, or 1 when there is a problem too. No rule passes. |
| A search that stopped early, or something that no run reached | 0, when nothing else is wrong. The last lines count what no run reached. |
| A call [searched in part](#a-call-searched-in-part) | 0, when nothing else is wrong. The last lines count these calls. |
| An unconfirmed case, for a rule whose lower level the app accepts, or for a rule of a linked module that isn't judged | 0, when nothing else is wrong. It is marked `UNCONFIRMED`. |
| A module that doesn't do all that its spec asks for yet: a row that isn't done, something outside the spec, or a `pnk spec` result that isn't a pass | 0 when nothing else is wrong. With `--strict`, 1. |
| A spec that can't be read or compared, a machine without Java or TLA+ Tools, or a bundle without `pinky-tla`, for an app with a spec | 2, or 1 when there is a problem too |

**A search that stops early depends on the order of `exposes`.** It tries a module's calls in the order that its
`exposes` line names them, until it reaches its cap on states. So changing that order can change how strongly a rule
holds, in the modules that flows link to it too. A search that finishes doesn't depend on it.

**What it refuses,** each with exit code 2: an app that doesn't load, a mistake in `pinky.yml`, a file named
`pinky.yaml`, a module that the app doesn't have, an app with nothing to check, a machine without Z3, a file in
`sig/pinky/` that Pinky didn't write, where it needs to write one, a `.json` file in `contracts/` that isn't a contract, a
link in place of the folder `sig/`, `sig/pinky/` or `contracts/`, since what is behind it may be another app's, and two
modules whose files would be the same, such as `PDFExport` and `PdfExport`. That is refused with `MODULE` too, whichever
two they are.

### The progress report of a module with a spec

For each module that has a spec, `spec/Crossings.tla` for `Crossings`, the check compares the module with it, and says
how far the module is built: one row for each thing that the spec asks for. An app without a spec prints nothing of it,
and needs neither `pinky-tla` nor Java. With a spec, it needs both, as [`pnk spec`](#pnk-spec-module) does.

**Example,** in the ferry's app, whose spec `pnk export tla Crossings::Sailing` wrote, after someone took out `Depart`:

```text
Conformance of Crossings to spec/Crossings.tla: 12 of 13 done

Not built yet
  action Depart (spec/Crossings.tla:131)
    no operation or flow Depart in Crossings

Done
  flow BoardWithPass (spec/Crossings.tla:92)
    searched up to 5 steps, with 2 of each kind and a few sample values per field
  flow OpenWithPass (spec/Crossings.tla:101)
    searched up to 5 steps, with 2 of each kind and a few sample values per field
  environment Neighbours_change (spec/Crossings.tla:123)
    searched up to 5 steps, with 2 of each kind and a few sample values per field
  and 9 more, all proved (pnk check --json lists every row)

Not compared by Pinky yet: Environment (line 147), Fields (line 153).
Next: build action Depart of spec/Crossings.tla:131 (no operation or flow Depart in Crossings), then run pnk check again.
```

**Each row** starts with what it is: an `action` or a `flow` of `Operations`, a `part` of a flow (`Board_allowed` with
`Board_after`), a `postcondition` (`Board_ensures`), an `invariant` of the spec, a `requirement` of
`CrossingsRequirements.tla`, `environment` for what `Neighbours_change` says of the other modules, or a `record` or the
`start` where the code's fields, statuses or `Init` differ. Then its status:

| Status | What it means |
|---|---|
| **Open** | Something differs, with what and the run that shows it. Or a person still has to write a `NotFollowed`. Or Pinky can't compare it yet: then `Next:` says that the gap is Pinky's. |
| **Not checked** | It needs real calls, and no search gave states to start them from. |
| **Not built yet** | The module doesn't have the operation, the flow, the field or the refusal code that it names. |
| **Done** | At a level: proved; searched, with the bounds and how many calls were compared; checked at runtime only, when it rests on a rule of the module that is; vacuous, when nothing shows that it checks anything; or design only, for what only TLC checks, while the `pnk spec` result passes. |

- **The order is the order of the work:** open, then not checked, then not built, then done. An open action comes before
  an open invariant, since correcting a call usually corrects the state. What only a later Pinky can close comes last.
  `Next:` names the first row.
- **What the module has and the spec doesn't** is in a group of its own, "Outside the spec". It isn't counted.
- **It stays short:** the rows that are proved are one count, and at most 10 rows that aren't done are said in full.
  The others are named on one line each. A searched row always keeps its line, with its bounds. `--json` has every row.
- **"Not compared by Pinky yet"** names what the spec defines and no row compares. It isn't a row.
- **The saved result of `pnk spec`,** `spec/Crossings.result.json`, is said on the second line when it isn't a pass:
  missing, stale, unreadable, without a revision that Pinky can establish, or a design that doesn't hold.

**Progress is no failure:** a module that is half built passes `pnk check`, so it can be merged. **`pnk check --strict`**
is for the end, when someone says that the work is done, and before a release. It also fails, with exit code 1, unless
every row is done, nothing is outside the spec, and the saved `pnk spec` result is current and passed on the spec as it
is now. It then ends with:

```text
The check passed.
The check fails with --strict: spec/Crossings.tla has 12 of 13 done. It is listed above.
Next: build action Depart of spec/Crossings.tla:131 (no operation or flow Depart in Crossings), then run pnk check again.
```

A spec that can't be compared is no answer, exit code 2, with or without `--strict`. The module's own rules still have
their answer, so the check writes its contracts and signatures when they pass.

**Not there yet** ([#183](https://github.com/sophiedeziel/pinky/issues/183), [#184](https://github.com/sophiedeziel/pinky/issues/184)):
the rows in the contract file and the ratchet; how many states break a rule; one row for the rows that differ by the
same definition.

**Decided in:** [RFC 0016](../../rfc/0016-plan-with-the-spec.md), "The progress report"

### The contracts it writes

A **contract file** records what a module promises and how strongly: its calls with their limits and refusals, its rules
with their levels, how far the search got, and more. A check that passes writes one per module, such as
`contracts/passes.json`. **Commit the folder.** A changed promise is then a changed line, for whoever reviews the
change. [`pnk diff`](#pnk-diff-base) compares two versions.

**A constant's value is recorded only when the code writes it out,** so that no key from the environment gets in:

```ruby
MOST_RIDES = 100
MOST_GROUP_RIDES = MOST_RIDES * 10
HELP_EMAIL = ENV.fetch("HELP_EMAIL", "help@ferry.example")
```

```json
{"name": "HELP_EMAIL", "value": "not written out in the code"},
{"name": "MOST_GROUP_RIDES", "value": "1000"},
{"name": "MOST_RIDES", "value": "100"}
```

- **A module should read nothing from outside,** such as an environment variable. The rule above covers constants only.
  A field's `min:` or `max:`, a sentence and a refusal code are recorded as they are, wherever they came from.
- **Write a constant's path on one line.** `Limits::MOST` is followed. With `MOST` on the next line, it counts as not
  written out.
- **A shared limit may change with no line in any contract,** when only a guard or a rule reads it from `app/limits.rb`
  ([#313](https://github.com/sophiedeziel/pinky/issues/313)). Until that is settled, give the module a constant that
  names it, such as `MOST_RIDES = Limits::MOST`. Its value then shows each change.
- **Don't assign a constant on a condition,** as in `GUARDED = 5 if ENV["SK"]`. Its name is then in the file only on a
  machine that has `SK`, so the file differs between machines. No value gets in.
- **Keep what you don't commit out of `app/`.** A key that is written in a file there counts as written out.
- **A changed contract fails nothing.** The last lines name the files that are new, changed or removed.
- **A check that finds a problem or has no answer writes no contract.** Neither does one that finds
  [signatures out of date](#the-signatures-it-writes), since that run fails too. It has updated them, so the next run
  passes and writes the contract.
- **When a call was [searched in part](#a-call-searched-in-part), its contract says so:** the call has `"in_part": true`, and
  each of its fields, except ids, has how many values it was `"given"`. The search has `"exhausted": false`. A module
  that flows link to that call names it under `"linked_in_part"`, when its own search left inputs of it out.
- **`"kinds"` lists the aggregates that a plain `Pinky::Id` was given ids of.** It is in the search's order, and not sorted,
  since that order decides which inputs are tried of a call that has too many.
- **A file that an earlier Pinky wrote is brought up to date once.** It keeps the values that it remembers.
- **With `MODULE`,** only that module's file is written, and none is removed. A check of the whole app removes the file
  of a module that is gone.
- **Don't edit these files.** They also remember the values that a search tried and that a limit no longer allows, so
  take the file of the other commit when a merge can't settle one, and run `pnk check` again.
- **Only contracts may be `.json` files there.** Another one gives exit code 2 before the search, and is left as it is.
- **A folder in `contracts/` that can't be read** gives exit code 2 before the search. A file of a module that is gone could
  stay in it unseen. The same goes for `sig/pinky/`.
- **When a file can't be written,** the exit code is 2, as for the signatures below. The same goes for a Ruby file under
  `app/` that changed while the check ran: the check was of other code than there is now, so no contract is written. Run
  `pnk check` again.
- **No contract is ever half written.** A run that is killed can leave a file such as
  `passes.json.0123456789abcdef.new`. Remove it, so that you don't commit it: Pinky never does.

### The signatures it writes

A **signature** says what a method takes and what it returns. A check that passes writes the signatures of everything the
app declares to `sig/pinky/`, one file per module, in RBS, Ruby's format for them. Editors and type checkers such as
[Steep](https://github.com/soutaro/steep) read them. You don't need either to use Pinky, and `pnk check` never runs Steep.

**Example:** in the app that `pnk new` creates, the first check ends with:

```text
The check passed. Created sig/pinky/passes.rbs, for type checkers and editors. Commit sig/pinky/ with your code. Created contracts/passes.json. Commit contracts/ with your code.
```

After `field :holder, String` is added to `Pass`, every rule still passes, but the file is out of date. The check writes
the new one and fails, since a type checker may have read the old one:

```text
Problem 1. The signatures didn't match the app's code, so this check brought them up to date:
  - sig/pinky/passes.rbs: written again from the code
  Next: review it, for example with git diff sig/pinky, then run pnk check again.

The check failed: 1 problem, listed above. Every rule passes.
Next: review the change in Problem 1, then run pnk check again.
```

- **Commit the folder,** and don't edit the files in it: an edit is written over, and that fails a run too. Run Steep after
  `pnk check`.
- **`git diff` doesn't show a new file,** such as that of a module you renamed. When there is one, the report says to read it.
- **A missing file is written, and fails nothing.** A file whose module is gone is removed, and fails that run.
- **A check that finds another problem, or has no answer, writes nothing.** The report then says that the signatures weren't
  compared, so they may be out of date. Correct the other problem first.
- **With `MODULE`,** only that module's file is compared and written, and none is removed. The files of the other modules
  may then be out of date, and the last lines name those modules. Run `pnk check` without `MODULE` before Steep.
- **Your own files are never changed.** Pinky knows its files by their first line. Write the signatures of your own methods
  in other files in `sig/`.
- **When a file can't be written,** such as on a full disk, the exit code is 2. If some files had changed before that, the
  message names them. It also names a `.new` file that it couldn't remove.
- **No file is ever half written.** A run that is killed can leave one such as `passes.rbs.0123456789abcdef.new`, which you
  can remove.

### A call searched in part

The search tries at most 10,000 inputs of one call from one state, for each aggregate that the call is made on. An input
is one value for each field, so the count is the product: six fields with five values each make 15,625. A call that has
more gets 10,000 of them, always the same ones, on every machine. The report says so:

```text
searched in part: some inputs were left out
  Cabins::Reserve: 10,000 of 15,625 inputs were tried.
  Every state reachable in up to 5 steps with the inputs tried was checked, with at most 2 aggregates of each kind.
  Next: to try more, raise inputs: above 10,000 in pinky.yml.
```

When a rule breaks inside a flow, the proof looks for a run that shows it, and calls the flow by itself. If only those calls
had too many inputs, the report says that too, and that the search itself left none out.

A bug that only a left-out input shows isn't found. So every rule that is searched, and not proved, says it too, and what
no run reached may come from a left-out input. That is why its `Next:` names `inputs:` first.

**To try more,** set the bound in `pinky.yml`, for the app or for one module:

```yaml
search:
  modules:
    Cabins:
      inputs: 15_625
```

A higher number only adds inputs. Before you raise it, look at the call: it may ask for more than its rules need. [Choose the
bounds of the search](../how-to/choose-the-bounds.md#a-call-was-searched-in-part) shows an example.

### Code that runs out of time

Pinky tries some calls without one of their guards. Each such call gets 5 seconds, and runs in a child process of its own.
When the time runs out, Pinky ends that process. Whatever the code changed in memory, such as a global or a constant's
contents, goes with it, so it can't change what the check finds after it
([#398](https://github.com/sophiedeziel/pinky/issues/398)). The call then counts as out of time.

**What to do:** make `decide`, `evolve`, guards and rules end for every value, also one that a guard keeps out.

**What this doesn't see:** what the code does outside Ruby's memory, such as a file it writes, a database or a process it
starts. A file that such a call reads, or a change it makes to `Integer` or `String`, still leaves the check with no
answer, as below.

**On a Ruby without `fork`,** such as on Windows or JRuby, the call runs in the check's own process. When its time runs
out, the check ends at once with exit code 2 and no answer, and names the code that was running.

**The prover's walks get 10 seconds each.** A walk runs the code with values that may be unknown, and no real state may
have them, so code that ends in production can loop for ever there. A walk that runs for more than 10 seconds is stopped
([#175](https://github.com/sophiedeziel/pinky/issues/175)). The walk runs in the check's own process, so what the code
changed before the stop, such as a global, stays there, and the stop can cut the code's own `ensure` short. So the check
then has no answer: it ends with exit code 2, writes no contract, and names the rule whose walk was stopped. A rule that
a run broke is still listed.

```text
No level in this report can be trusted: the code of "the note is numbered" at app/note.rb:9 ran for more than 10 seconds in a walk, maybe only for a value that no real state has, so Pinky stopped it, and what it changed may reach the rest of the check. A very busy machine can also cause this. If so, run the check again when the machine is less busy.
Next: make that code end for every value, also one that no real state has.
```

Code that rescues the stop, as with `rescue Exception`, and still runs 5 seconds later, ends the check at once, also with
exit code 2 and no answer:

```text
No answer: the app's code at app/note.rb:9:in 'block in <class:Note>' ran for more than 5 seconds after Pinky stopped it, in a walk with a value that may be unknown.
Next: make that code end for every value, also one that no real state has, and don't rescue Exception there.
```

**Each call of the search gets 10 seconds.** The search runs `decide`, `evolve`, guards and rules with real values, in the
check's own process. A call that runs for more than 10 seconds ends the check at once
([#475](https://github.com/sophiedeziel/pinky/issues/475)). The check has no answer: it ends with exit code 2 and writes no
contract. The message names the code that was running and the run that leads to the call. This also counts for a call
that the search makes with every guard saying yes, to see whether a refusal protects a rule: a guard around code that
never ends gets no answer either.

```text
No answer: the app's code at app/count.rb:9:in 'block in <class:Count>' ran for more than 10 seconds in the search, in this run: Counter::Open(), then Counter::Set(count_id: #<Pinky::Id Counter::Count 1>, n: -1). A very busy machine can also cause this. If so, run the check again when the machine is less busy.
Next: make that code end for every value that reaches it.
```

**The proof's replays get 10 seconds too.** When Z3 finds values that break a rule, the proof plays them again in
Ruby, with the whole run that leads there ([#492](https://github.com/sophiedeziel/pinky/issues/492)). Such a replay runs
every rule, not only the one that was walked, so it can reach code that no walk and no call of the search reached. It is
stopped in the same way, with the same exit code 2 and no contract:

```text
No answer: the app's code at app/set.rb:7:in 'Integer#>' ran for more than 10 seconds when the proof played again values that Z3 found, in this run: Counter::Open(), then Counter::Set(count_id: #<Pinky::Id Counter::Count 1>, n: 101). A very busy machine can also cause this. If so, run the check again when the machine is less busy.
Next: make that code end for every value that reaches it.
```

### A file read while the check runs

The app's code may load a file while it runs, by `require`, `autoload` or `load`. Such a file can change anything that
was already checked without it, so the check then gives no answer: every rule reads as checked at runtime only, and the
report names the file. It is the same when `Integer` or `String` change while the check runs. What broke a rule is still
listed, but a break that only the file brings about, or takes away, may not be found.

```text
No level in this report can be trusted: it read lib/lazy.rb while it ran, so part of it was made without that file.
Next: require lib/lazy.rb where the app loads its code, with require_relative if it's the app's own file, so that production has it too, and take out any line that loads it again while the code runs.
```

**What to do:** require the file where the app loads its code, so that production has it too. For a file of the app's
own, write `require_relative "lib/lazy.rb"` at the end of `app.rb`: `require "lib/lazy.rb"` doesn't find it. A harmless
file counts too, and so does one of Ruby's own or of a gem, such as `json` or `digest/sha2` required inside a method.
For an encoding's conversion, which is read from a path that differs from one machine to the next, do the conversion
once when the app loads.

**A file left to `autoload` counts too,** also when it holds an operation that a module exposes: the check reads it to
find what to call. Only an app that requires its files by hand can have one, since `Pinky.load_app` refuses such an
`autoload` in a module.

Code that no rule is about counts too: a listing, the guards of a read, a flow's `ensures`, and an operation on an
aggregate with no rules. So `"e".unicode_normalize` or `"e".encode("UTF-16LE")` in a listing's `where` leaves no
answer, since Ruby reads a file of its own for each the first time.

**What this doesn't see:** a data file such as JSON or YAML, a text that is read and given to `eval`, and a file that a
thread is still loading when the check ends. Nor a file that would be loaded after the point where the proof stops
following the code, in code that no rule is about: the guards of a read or a listing, a flow's `ensures`, and an
operation on an aggregate with no rules ([#272](https://github.com/sophiedeziel/pinky/issues/272)). One walk of such
code follows 40,000 paths at most: past them, no rule of the check reads proved, and the reason names what has more.

**Not walked there,** so a file that only this loads isn't seen: a method of a module's own, which isn't a call of
Pinky's; an `ensures` past the point where it rescues the `Pinky::Violation` for a name that stood for two aggregates;
and an input class's own `self.judge`.

**Code there that never ends,** such as `loop {}` in a listing's `where`, never ends the check either, and nothing says
where it is ([#251](https://github.com/sophiedeziel/pinky/issues/251)).

**Where the proof stops following the code,** such as at a call that hands something to another thread, or at an error
after an unknown number was put into words, no other rule of that check reads proved: each reads searched at most. It
still passes, unless the search never reached what it is about. A file that the code would load after that place
was never read, and could change what the other rules rest on. The reason names the place. Taking out what stops the
proof there brings proved back.

**What it doesn't see:**

- **Listings.** They change nothing, so no rule is checked against them. A `where` that raises shows only when it is
  called.

**Known holes:** [What a pass rests on](../explanation/what-a-pass-rests-on.md) lists what a pass trusts, and every known
way in which a pass was false, or still can be, with its date, its issue and its status.

**For a program:** [`--json`](#--json).

**Decided in:** [RFC 0007](../../rfc/0007-verification.md), [RFC 0008](../../rfc/0008-public-surface.md),
[RFC 0010](../../rfc/0010-types.md), [RFC 0011](../../rfc/0011-how-pnk-finds-an-app.md),
[RFC 0012](../../rfc/0012-search-bounds.md), [RFC 0022](../../rfc/0022-what-a-contract-file-holds.md),
[RFC 0023](../../rfc/0023-inputs-tried-per-call.md)

## `pnk explain [MODULE]`

Says in plain language what each module does: what can be called, with which inputs, what a call answers and what it
refuses, the statuses that a machine allows, and how strongly each rule is known to hold. The first lines of a module
count what follows, and say what `:invalid_input` is for.

**Argument:** `MODULE`, optional: the full Ruby name of one module, such as `Passes`. Without it, every module is explained.

**Example,** a part of what it says of the app that `pnk new` creates:

```text
  Passes.use_rides(pass_id:, rides:): changes a pass
    pass_id: the id of a pass
    rides: a whole number, at least 1
    It answers pass_id.
    It refuses, in this order:
      :invalid_input
      :not_found when there is no such pass
      :not_enough_rides unless the pass has enough rides
        Next: Buy more rides.
```

- **For a flow, it lists every refusal of each part,** as the contract does. An earlier part may already rule some of them
  out, and it doesn't work out which.
- **It takes as long as `pnk check`,** and needs Z3 too: how strongly a rule holds is only known once it is searched and
  proved.
- **For a flow, it says where each value comes from:** the caller, or a part. A part that changes something answers the
  id that it was given, so that id is said to come from where it was first. When a part answers another id under
  a name that an earlier part used, this is where it shows. `pnk check` says nothing of it.

| What happens | Exit code |
|---|---|
| The app is explained, also when `pnk check` would fail on it. The last lines then say how many problems it finds. | 0 |
| How strongly the rules hold isn't known: time ran out, another thread got in the way, or [a file was read while the check ran](#a-file-read-while-the-check-runs). The rest is still explained. | 2 |

**What it refuses,** each with exit code 2: an app that doesn't load, a mistake in `pinky.yml`, a file named
`pinky.yaml`, a module that the app doesn't have, an app without a module, and a machine without Z3.

**For a program:** [`--json`](#--json).

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md)

## `pnk diff BASE`

Compares the app's [contracts](#the-contracts-it-writes) with those of another commit, and sorts what changed. It reads the
files in `contracts/` as they are in the folder, committed or not. It doesn't load the app, needs no Z3, and writes nothing.

**Arguments:** a commit, or a branch or a tag that names one, such as `main` or `HEAD~1`.

**Run [`pnk check`](#pnk-check-module) first.** Only a check that passes writes the contracts. If the code has changed since,
`pnk diff` doesn't see it.

**Example:** in the app that `pnk new` creates, the smallest number of rides that a call can use went from 1 to 2:

```text
Compared contracts/ with main (9dc5ec5).

breaking  Passes: use_rides: the input rides had min: 1, and now has min: 2

compatible  Passes: use_rides: the search now tries 3 for the input rides

Some changes don't show here: a guard made stricter or a rule loosened under the same sentence, what an operation does with its inputs and which events it emits, another where in a listing, a refusal's message or its next step, what a method of the app computes for an answer, and another value of a constant that isn't written out in the code. Only a review of the code can find them.

Found 1 breaking change, listed first. This compares contract files, which only a pnk check that passes writes. If the code has changed since, run pnk check first, then this again.
Next: make sure that every caller can take what is breaking. Say why in the pull request, or change the code back.
```

| Kind | What it means | Exit code |
|---|---|---|
| `breaking` | A call that worked may now fail, or mean something else. | 1 |
| `weakening` | A rule is gone or claims less, or the search covers less. | 1 |
| `not judged` | It may change what a call does, and often doesn't. A person has to look. | 0, when nothing else is wrong |
| `shown` | A constant, a field, an event or a status changed. It is never judged. | 0, when nothing else is wrong |
| `compatible` | Anything else, such as a new call. | 0, when nothing else is wrong |

- **Exit code 1 isn't a mistake in itself.** What your app promises its callers is your decision. The code lets a script ask.
- **When `BASE` has commits that yours doesn't have,** what they added reads as gone here. The report says so, with the
  command that compares with the last commit that both have.
- **A module that is new or gone** is compared as all new or all gone.
- **When a change can leave rules weaker,** the first three are named and the others counted.
- **A rule that reads searched has the bounds beside it,** from the contract of that side, in the words of `pnk check`:
  `the invariant "a pass never has fewer than zero rides left" was proved, and is now searched up to 5 steps, with 2 of each
  kind and a few sample values per field`. A contract doesn't record how many inputs a call had, so a search in part names
  only the call.

**What it refuses,** each with exit code 2:

- a `BASE` that isn't a commit here. A clone in CI often has only the last commit: fetch the others first;
- a range such as `main..HEAD`: `BASE` is one commit, and it is compared with the folder;
- a `BASE` that names two things, such as a branch and a tag. The message gives their full names, such as
  `refs/heads/v1`;
- a folder that isn't in a Git repository, or a machine without Git. `GIT_DIR` isn't used: the repository is the one around
  the app, also when a Git hook runs `pnk diff`;
- no contracts in one of the two. An app that has just started with contracts can be compared from the commit that has them
  on;
- a contract that this version of Pinky can't read, on either side. The message names the side;
- a folder in `contracts/` that can't be read;
- a link in `contracts/`, on either side, or a contract that a sparse checkout leaves out;
- a repository whose `core.bare` or `core.worktree` says that the app's folder isn't where it is.

**For a program:** [`--json`](#--json).

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md), [RFC 0019](../../rfc/0019-where-a-flows-values-come-from.md),
[RFC 0022](../../rfc/0022-what-a-contract-file-holds.md), [RFC 0024](../../rfc/0024-when-a-new-order-of-parts-breaks.md)

### `pnk diff BASE --ratchet`

Fails when something goes backwards and `pinky.yml` doesn't allow it. Backwards is what `pnk diff` calls a weakening: a
rule is gone or has a new sentence, a rule's level is lower, the search covers less, or it no longer tries a value that
is still allowed. A person allows one with an entry under [`ratchet:`](settings.md#ratchet), with a reason, in a change
of its own. Run it after `pnk check`, and before the change lands:

```sh
bundle exec pnk check && bundle exec pnk diff origin/main --ratchet
```

**Example:** the limit of `use_rides` went from `max: 10` to `max: 20`, so the search tries 19 and 20, and no longer 9
and 10:

```text
weakening  Passes: use_rides: the search no longer tries 9, 10 for the input rides, which its limits allow
  This may leave 1 rule weaker: "a pass never has fewer than zero rides left" of Passes::Pass.
  This goes backwards, and no entry under ratchet: in pinky.yml lets it.
  Next: to go on trying them, a change of its own adds this under ratchet: Passes: in pinky.yml, and a person approves it: tried_values: [{ input: use_rides.rides, keep: [9, 10], because: "…" }]. If this is meant, the same with lose: [9, 10] in place of keep: lets them go. Else change the code back.
```

With the `keep:` entry merged first, `pnk check` tries 9 and 10 again, the line is gone, and the exit code is 0. With
the `lose:` entry, the same line says `Allowed by pinky.yml, at line 4: …`, and the exit code is 0 too. When the call is
[searched in part](#a-call-searched-in-part) and no chosen input has a kept value, the `Next:` line says to raise
`inputs:`.

**It also fails,** with a line under "The ratchet" and its own `Next:`, when:

- **a change touches both sides:** what is checked (`pinky.yml`, `spec/`, `Gemfile`, `Gemfile.lock`, `Rakefile`, `bin/`,
  `.github/`, and the paths under [`defining:`](settings.md#defining)) and the code (every other file). `contracts/`,
  `sig/pinky/` and Markdown files may be on either side. The files under `defining:` are read from `BASE`. The change
  is every file of the repository that differs from `BASE`, and the new ones that Git doesn't ignore. A file outside the
  app's folder, such as `../../.github/workflows/check.yml` or `../../lib/fares.rb`, is on the side that its path from
  the top of the repository gives;
- **a contract file isn't committed** as it is in the folder: changed, removed, or not added;
- **a contract file remembers other values** than `BASE` and this check give, for example after a limit that was only
  tried on the way. `Next:` says to take the file from `BASE` and run `pnk check` again;
- **an entry is used a second time:** while it is in `pinky.yml`, a change that brings its rule back, raises the level or
  the bound again, or tries a lost value again.

**It doesn't judge a breaking change.** Breaking changes are listed first, and the verdict says how many there are. To
have them fail too, run `pnk diff BASE` without `--ratchet`.

**It says more, and fails nothing,** for a defining change, with who approves it, and for an entry whose work is done:
delete it, in a change of its own.

**A constant, a field, a move or an event** that changed is shown, and never judged.

| Exit code | When |
|---|---|
| 0 | Nothing goes backwards without an entry, and none of the cases above |
| 1 | Something does, or one of the cases above |
| 2 | No answer: what `pnk diff BASE` refuses, a mistake in `ratchet:` or `defining:`, a new entry that fits no rule or input of `BASE`, a `pinky.yml` that Git doesn't see (one that it ignores, or is told to take as unchanged), or a `BASE` with commits that yours doesn't have. Merge it first |

**Not built yet** ([#184](https://github.com/sophiedeziel/pinky/issues/184)): what a spec adds, such as its rows and
`accept:`, and `pnk check` saying that an entry's work is done.

**Decided in:** [RFC 0016](../../rfc/0016-plan-with-the-spec.md), [RFC 0023](../../rfc/0023-inputs-tried-per-call.md)

## `--json`

`pnk check`, `pnk explain` and `pnk diff` take `--json`, before or after their argument. Each then prints one JSON document
on one line, and nothing else on standard output. The exit code is the same as without it.

**The document is provisional:** any release may change it. `format` is then a higher number.

**Example:** the change above, from `pnk diff main --json`, on more lines and without its last two texts:

```json
{
  "format": 1,
  "command": "diff",
  "exit_code": 1,
  "error": null,
  "next": "make sure that every caller can take what is breaking. Say why in the pull request, or change the code back.",
  "base": "main",
  "commit": "7137cc7126e66c0618959e58c027eefc1c2928ea",
  "moved_on": null,
  "changes": [
    {
      "kind": "breaking",
      "module": "Passes",
      "where": "Passes: use_rides",
      "message": "the input rides had min: 1, and now has min: 2",
      "related": [],
      "next": null
    },
    {
      "kind": "compatible",
      "module": "Passes",
      "where": "Passes: use_rides",
      "message": "the search now tries 3 for the input rides",
      "related": [],
      "next": null
    }
  ]
}
```

**Every document starts with:**

| Field | What it holds |
|---|---|
| `format` | The number of this format, now 1 |
| `command` | `check`, `explain` or `diff` |
| `exit_code` | The exit code of the command |
| `error` | Why there is no answer, when `exit_code` is 2. Else `null` |
| `next` | What to do, or `null`. A next step is always in a field of this name, and never inside another text |

**Then, for each command:**

| Command | Field | What it holds |
|---|---|---|
| `check` | `problems` | Each with its kind, modules, title, details, rules, message and next step. `run` has the calls that break something, as text and as data |
| | `searches` | One for each search: its modules, its bounds, how far it got, its rules with their levels, what checks nothing (`vacuous`), what the prover found and no run confirmed (`unconfirmed`), and how many calls and paths were tried (`work`) |
| | `strict` | Whether `--strict` was given |
| | `conformance` | One for each module that has a spec: `module`, `spec`, `done`, `total`, `complete` (what `--strict` needs), `saved` (the `pnk spec` result: `state`, `exit_code`, `pass`, `problem`, `next`), `items`, `outside`, `not_compared`, `error` and `next`. An item has `group`, `name`, `meaning`, `status` (`open`, `not_checked`, `not_built` or `done`), `level`, `broken` (always `null` for now), `tried`, `run`, `reason`, `notes`, `next`, `file` and `line` |
| | `this_run` | What may differ between two runs of the same code: the seconds, and the files that this run wrote |
| `explain` | `problems` | How many problems `pnk check` finds |
| | `modules` | Each with its calls, its machines, its rules with their levels, and its search. These are facts, without the sentences that a person gets |
| `diff` | `base`, `commit` | `BASE` as you wrote it, and the full name of its commit |
| | `moved_on` | `null`, unless `BASE` has commits that yours doesn't have. It then has the last commit that both have (`shared`, or `null` for none), a message and a next step |
| | `changes` | Each change, in the order of the report. `related` has every rule that it may leave weaker, and not only three |
| | `not_shown`, `compares` | What a comparison can't see, and what it compares. Show both beside a verdict |
| | `ratchet` | `null` without `--ratchet`. Else its `findings`, each with its `kind` (`refused`, `done` or `defining`), `where`, `message` and `next`. A weakening then also has `backwards`, `allowed_by` (the entry's `line`, `entry` and `because`, or `null`) and `ratchet_next` |

- **`level` is `null` when the check has no answer.** How strongly a rule holds isn't known then, which
  isn't the same as checked at runtime only.
- **`exhausted` is `true`** when the search reached every state within its bounds.
- **A command that can't answer prints a document too,** also for a wrong argument or an app that doesn't load. It then has
  only the five fields above, unless the check ran and has more to say. The words are on standard error as well.
- **What the app prints goes to standard error,** also from a process that it starts.
- **Read the exit code too.** When `pnk explain` or `pnk diff` loads an app that calls `exit!` or `exec`, there may be no
  document: see [Exit codes](#exit-codes).

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md), [RFC 0012](../../rfc/0012-search-bounds.md)

## `pnk console`

Loads the app in the current folder, and opens a Ruby prompt (irb). The store starts empty, whatever the app stored
while it loaded, and is forgotten when you leave.

**Arguments:** none.

**Example,** in the app that `pnk new` creates:

```text
The app is loaded, on an empty store. What you do here is forgotten when you leave.
irb(main):001> id = Passes.issue(rides: 3).value[:pass_id]
=> #<Pinky::Id Passes::Pass 1>
irb(main):002> Passes.show_pass(pass_id: id)
=> ok {rides_left: 3}
irb(main):003> Passes.use_rides(pass_id: id, rides: 9)
=> refused :not_enough_rides: needs: the pass has enough rides (Next: Buy more rides.)
irb(main):004> exit
```

**What it refuses,** each with exit code 2:

- anything written after `console`;
- a folder without an app, or an app that doesn't load: see below.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md)

## `pnk export tla [AGGREGATE]`

Writes the first **spec** of a part of the app: what the code does today, in TLA+, a language for describing systems. It
runs none of the app's calls. A person then corrects what isn't what they meant, and the file is theirs. Without a name,
it writes the first spec of each module that has none yet: see [Every module at once](#every-module-at-once).

**Arguments:**

| Argument | What it is |
|---|---|
| `AGGREGATE` | Optional. The full Ruby name of an aggregate, such as `Crossings::Sailing`. Without it, every module that has no spec. |
| `--to FOLDER` | Optional. Where to write, instead of `spec/`. The folder is created if it isn't there. |

**What it needs:** the gem `pinky-tla`, in the `git` block of the app's `Gemfile` that has `pinky-cli`, and Z3. It needs
Java 11 or later and TLA+ Tools 1.8.0 only when it connects the spec to another one that is there: see below.

**Example,** in an app with a module `Crossings`:

```sh
bundle exec pnk export tla Crossings::Sailing
```

```text
Created spec/Crossings.tla and spec/Crossings.cfg. An export never writes over them, so from here they are yours.
Next: read spec/Crossings.tla, and correct what isn't what you meant.
```

**What it writes:**

| File | What it holds |
|---|---|
| `spec/Crossings.tla` | The aggregate and its rules, each operation and flow that changes it, and the other aggregates that those flows touch. |
| `spec/Crossings.cfg` | The values that TLC, the checker of TLA+, tries for each input: a few, on both sides of each limit. Its top names each value that isn't tried, since there would be too many calls. It counts the calls of each action from one state, at most 4,096: the values in front of the action, and those that it takes inside, with `\E`, such as the `any_…` of a `NotFollowed` and what a flow leaves open. How far it goes comes from `pinky.yml`. |

- **What Pinky can't follow is marked, never left out.** The spec has `NotFollowed("file:line", …)` there, and allows
  more than the code does. The command lists each one, and so does the top of the file.
- **Code that keeps something between calls is `NotFollowed`.** A guard, a rule, `decide` or `evolve` that keeps a
  state, a number or a status for its next call, and answers from it, is marked so. This counts a status that the code
  copied, such as `$last ||= box.status`, also when it read it with `instance_variable_get`, inside a fiber, or from a
  copy made with `with`, `dup` or `clone`. It counts a state kept in a Hash, a Struct or any other object too. Keep
  nothing between calls there.
- **Code that reads the status past its reader is `NotFollowed`.** Pinky can't tell whether such code keeps the status,
  so it is marked whether it keeps it or not:
  - all the code about an aggregate with its own reader of the status. Use the reader that `machine` gives;
  - code that calls another name for the reader (`alias`), or a method of the aggregate that reads `@status` itself. A
    method that no rule, guard or effect calls, such as a helper for a view, changes nothing. In the code that calls
    one, read the status with the reader that `machine` gives;
  - a block that `instance_eval` or `instance_exec` runs with a state as `self`, and that reads `@status`. So is a text
    that `instance_eval` runs;
  - code that copies a state with `Marshal`, which can't copy the state that Pinky gives it.
- **Pinky trusts the rest of the code to be pure** ([RFC 0007](../../rfc/0007-verification.md)). It doesn't notice a
  status read through a `Binding`, such as `box.instance_exec { binding }.eval("@status")`, or through a method that the
  code adds to the aggregate while it runs. Outside CRuby, it doesn't notice a method that reads `@status` either, since
  only CRuby shows a method's instructions.
- **Another module that has a spec is used, and not written again.** When a flow of `Crossings` uses a pass and
  `Passes.tla` is there, the new spec has `Passes == INSTANCE Passes WITH …`. It takes the parts and the rules from that
  file as it is now, also when you changed it. What `Passes` does by itself is tried with small numbers, and the top of
  the `.cfg` names those left out. Pinky looks for the file in the folder that it writes to, and else in `spec/`.
- **Another module without a spec** is replaced by `Neighbours_change`: any of its records change, each to anything that its
  rules allow. The comment above it says which of those rules are proved.
- **Half of a flow:** a flow that also changes records which the spec doesn't have is there with its other parts. What the
  missing parts answer is left open, and no refusal is assumed, so a rule can look broken here when the whole flow would
  refuse. The top of the file names each such flow. Fewer texts of other modules are tried in such a spec, and the top of
  the `.cfg` names those left out. A text that nothing asks about is tried with one value. Pinky doesn't see it when a
  method of the app reads that text from somewhere else than what it is given: add values to the `.cfg` then.
- **Two modules that use each other** don't load, so nothing is exported until one of them no longer uses the other
  (see [How `pnk` finds the app](#how-pnk-finds-the-app)).
- **Export the specs that others use first.** A spec of `Crossings` exported before `spec/Passes.tla` is there has its own
  copy of passes. Once `spec/Passes.tla` is there, `pnk spec` refuses that copy: export `Crossings` again into another
  folder, and put the new file in the place of the old one.
- **A flow that touches nothing of its own module** is named: no spec has it whole.
- **A spec with `NotFollowed` or `Blank` is checked with `pnk spec`,** which brings their meaning.

### Every module at once

`pnk export tla`, without a name, writes the first spec of each module that has an aggregate and no spec yet. In the
concert app of `examples/`, a flow of `Shows` pays with a voucher:

```sh
bundle exec pnk export tla
```

```text
Vouchers: created spec/Vouchers.tla and spec/Vouchers.cfg.
Shows: created spec/Shows.tla and spec/Shows.cfg.
  It uses what spec/Vouchers.tla says now.
  What other modules do is here from the code, or from their own specs. What these lines say of it isn't used or checked here:
    spec/Vouchers.tla:37: Shows_BuyWithVoucher
  In spec/Shows.cfg:
    Of the values in the .cfg of other modules, not every one is tried here. Left out are:
      Vouchers_Grant_credits: 10, 11
    A call that needs one of these never runs here, so TLC says nothing about it, also when it finds no error.
Created 2 specs. An export never writes over them, so from here they are yours.
Next: read spec/Vouchers.tla, and correct what isn't what you meant. Then read the others in the order above.
```

- **The specs that others use come first.** `Shows` holds vouchers, so `spec/Vouchers.tla` is written first, and
  `spec/Shows.tla` uses it by `INSTANCE`. No two modules use each other (RFC 0036), so there is always such an order.
  It doesn't depend on how the app's files load.
- **Each spec is what `pnk export tla AGGREGATE` writes.** It starts from the aggregate that brings in the most of its
  module, the first by name of those that bring in as many. Its line then says `from` that aggregate. When another module
  needs an aggregate that this spec wouldn't have, it starts from one that brings that in, and the line says which
  module needs it. Without that, the other module's export would stop on every run.
- **When no spec of a module can have all that the others need,** because no flow connects those aggregates, nothing
  is written. The message names the modules and the aggregates. Export the one that the spec should have by name first,
  then run `pnk export tla` again.
- **A spec that is there and lacks what a module needs** stops that module's export, and the line says how to add it.
- **A spec that is there is left alone,** and later specs use it. This holds also for a `.tla` without its `.cfg`, and the
  line says so.
- **Each run names every aggregate that no spec has.** An aggregate is in a spec when the spec of its own module declares
  its variable, such as `sailing` for `Crossings::Sailing`, with `VARIABLE` or `VARIABLES`, over one line or more. A spec
  whose module Pinky can't tell apart, such as one with a module inside it, is named, and counts as a failure. When no
  flow connects two aggregates of a module, its spec has only one of them, and each run names the other:

  ```text
  Blocks: left alone, since spec/Blocks.tla is there already.
    spec/Blocks.tla has no variable for Blocks::Silence, so no spec has that aggregate.
    Next: to add it, export it elsewhere, pnk export tla Blocks::Silence --to tmp/spec, then copy in what is missing.
  1 aggregate is in no spec: Blocks::Silence.
  Next: export Blocks::Silence elsewhere, pnk export tla Blocks::Silence --to tmp/spec, then copy in what is missing.
  ```

- **One failure stops no other export.** It is written on standard error under the module's name, with what
  `pnk export tla AGGREGATE` says for it. A spec that would have used the one that failed is written without it. Only a
  machine without Z3 stops the run, and what was written until then stays.
- **`--to FOLDER`** writes every spec there, and uses those that are there, then those of `spec/`.
- **Run again, it writes nothing,** and says `Every aggregate is in a spec.` when none is left.

**Exit codes:** 0 when every aggregate is in a spec at the end, also when this run wrote none; 1 when an aggregate is in
no spec and nothing failed; 2 when an export failed, or for one of the reasons below.

**What it refuses,** each with exit code 2:

- anything else after `export`, or a name that isn't an aggregate of the app;
- a spec that exists already, or that someone saves while the export runs. It is left as it was:

  ```text
  spec/Crossings.tla exists already, and an export never writes over a spec.
  Next: change that file by hand. To copy from a new export, write one in a folder that has no spec of Crossings and that pnk can write: pnk export tla Crossings::Sailing --to tmp/spec.
  ```

- a folder inside `app/`, where Pinky loads every file: the app wouldn't load with a spec there;
- a folder on a disk that can't make hard links. Each file is written whole under another name first, such as
  `Crossings.tla.0123456789abcdef.new`, and then linked, so that a file saved meanwhile is never written over. A run that is killed
  can leave that other file, which you can remove;
- a bundle without `pinky-tla`, or a machine without Z3;
- another module's spec that it would use and can't: one that TLA+ can't read, that lacks what this spec needs, or that
  has a form Pinky doesn't know. The message names that file, and the line when it knows it;
- a spec that it would use, and that has its own copy of a spec which is there (see `pnk spec`);
- a spec that Pinky can't connect to one that is there yet ([#186](https://github.com/sophiedeziel/pinky/issues/186)):
  when a flow has only parts of other modules and changes records of that spec. Give the flow a part of its own module,
  or move it into a module that it has a part of;
- a machine without Java or TLA+ Tools 1.8.0, when there is a spec to connect to;
- a name that TLA+ can't write, such as a field called `é`;
- a folder without an app, or an app that doesn't load: see below.

**Decided in:** [RFC 0016](../../rfc/0016-plan-with-the-spec.md), [RFC 0036](../../rfc/0036-no-circles-between-modules.md),
and for every module at once [RFC 0035](../../rfc/0035-export-every-module.md)

## `pnk spec [MODULE]`

Checks a module's **spec** against its requirements with TLC, TLA+'s model checker, before or after the module's code
exists. TLC plays every run of the actions with the values of the `.cfg`, the shortest first, and checks each rule on
each state and each step.

**Arguments:**

| Argument | What it is |
|---|---|
| `MODULE` | Optional. The module whose spec to check, such as `Crossings`, or `Harbour::Crossings` for `spec/Harbour_Crossings.tla`. Without it, every spec in `spec/` but the `…Requirements.tla` files. |

**What it needs:** the gem `pinky-tla`, Java 11 or later, TLA+ Tools 1.8.0 (see
[the installation guide](../tutorials/getting-started.md#before-you-start)), and beside each `spec/Crossings.tla` its
`spec/Crossings.cfg`. `pnk` finds TLA+ Tools where `PINKY_TLA2TOOLS` says, or else in
`~/.local/share/pinky/tla2tools-1.8.0/tla2tools.jar`, with `XDG_DATA_HOME` in place of `~/.local/share` when it is set.
A missing file, or another file than the one Pinky supports, is exit code 2, and `Next:` gives the command that
downloads it.
The requirements go in `spec/CrossingsRequirements.tla`, which the spec uses with `INSTANCE CrossingsRequirements`.

**Example,** on the spec that `pnk export tla Crossings::Sailing` wrote:

```sh
bundle exec pnk spec Crossings
```

```text
spec/Crossings.tla: no rule is broken, and every action ran, within 5 steps. TLC saw 3,348 states.
Saved in spec/Crossings.result.json.
Next: commit spec/Crossings.result.json with the spec.
```

**What it checks besides the rules:** from every state that TLC reaches, every call of `Operations` and `Environment`.
As soon as a part of a flow is allowed, its `…_ensures` holds of the state after it, and so do the rules of the spec's
own file that read that state. Then the `…_ensures` of the operation or the flow itself holds, for every call that it
accepts, also one that changes nothing. This is so for another module's operation too, such as `Passes!Cancel` in
`Passes_Cancel`. TLC alone checks only the steps: a part that breaks a rule before a later part refuses, and a deposit
that changes nothing, pass there. With a bound on steps, a call is tried only where one more step is within the bound.

**What it reports:**

- **A rule that is broken,** with the shortest run that breaks it: each step with its action, and the variables that it
  changed. Exit code 1.
- **A call that breaks an `…_ensures`, or a rule after a part of a flow,** with the shortest run to the state where that
  call is made:

  ```text
  spec/Payments.tla: a call of Sales_Pay breaks Capture_ensures after its part Capture, within 3 steps. The shortest run to the state where that call is made:
  ```

  Exit code 1.
- **An action that never ran.** TLC says "no error" then. With a bound on steps, TLC runs again without it for up to 60
  seconds. An action that runs then needs more steps. One that still doesn't, when TLC saw every state, never runs with
  these values: either the design never allows it, or the values in the `.cfg` never let it run. For a call of another
  module, the report adds that it may run in that module's own spec, which tries other values. Exit code 1.
- **Each condition that never refused a call,** with its place. Either the design never lets it refuse, or the values in
  the `.cfg` never go past it. The values have to go past each limit for this to help, as the export's do. It isn't a
  failure. A label around a part, or a condition inside a part, changes nothing of this. A condition with a label inside
  `\/` or `IF` gets no probe, and the report says that Pinky can't tell whether it refused.
- **Each limit that was never tried,** because the `.cfg` gives it a smaller number, such as `Most was checked as 2,
  never as 500, its value in the spec`. It isn't a failure.
- **What the design doesn't check:** `Neighbours_change`, which stands for calls that the spec doesn't describe, the
  rules of other specs that are about records this one doesn't have, and what the connection to them rests on.
- **A rule about "eventually"** is checked again without the bound on steps, since a bound can hide a run that never
  gets there. When that run has no answer in time, Pinky can't tell: exit code 2.
- **A run of TLC that ran out of time,** after 600 seconds. Exit code 2, and nothing saved. The report says how far TLC
  got by its last count, which it makes every minute: the step, the states it found, and the states whose moves it hadn't
  tried yet. It names the actions that made the most moves, and says how much processor time TLC got in those 600
  seconds. On a busy machine, that can be a third of it, and then the report says that other programs had the rest.
  The `Next:` line names the values to lower first, by their line in the `.cfg`, and then the bound on steps:

  ```text
  spec/Likes.tla: TLC was stopped after 600 s, before it had an answer. It got 335 s of processor time in those 600 s.
  At its last count, it had reached step 5 of the 5 that Within_steps allows, with 35,481 states found, and 23,768 whose moves it hadn't tried yet.
  The actions that made the most moves: Blocks_Block (37%), Blocks_Unblock (37%), Neighbours_change (22%).
  Next: give fewer values to Accounts_BlockList_handle (spec/Likes.cfg:49), Accounts_BlockList_blocking (spec/Likes.cfg:50) or Accounts_BlockList_blocked_by (spec/Likes.cfg:51), or lower the bound on steps in Within_steps (spec/Likes.tla:357). Then run pnk spec again.
  ```

  The values come first because each `\E` of an action multiplies its moves by the number of values it takes. See
  [Choosing bounds that finish](../how-to/work-from-a-spec.md#choosing-bounds-that-finish).

**The saved result:** `spec/Crossings.result.json`, after exit code 0 or 1. It names every file that the result depends
on, with its SHA-256: the spec, the specs that it uses, the requirements and the `.cfg`. It also names Pinky's
revision. `pnk check` reads it, and never runs TLC on a design itself. It is stale when one of those files changed, or
with another build of Pinky. Pinky establishes its revision from its own files: in a Git checkout with no change, it is
the commit. A release installed from RubyGems, such as `0.1.0`, has its version instead, since RubyGems never lets a
version be used twice. A checkout with a local change and a `.dev` gem have neither, and their result never counts. The
result also lists the conditions that never refused and the limits that were never tried. Commit the file with the
spec.

**What it refuses,** each with exit code 2, and nothing saved:

- what SANY can't read, a form of TLA+ that Pinky doesn't read, and an `AXIOM`, which TLC never checks;
- a part of a flow in a form that `pnk spec` doesn't check as one. It checks `X_allowed(before, …)` only as a condition
  of its own in the action's `/\` list, with or without a label, and `X_after(before, …)` only as a `LET` without
  parameters or as the next value of a variable, as `pnk export tla` writes them. Inside another definition, a `LET`,
  an `IF` or any other form, a part would not be checked, so it is refused with its line;
- a false `ASSUME` in a spec that this one uses, with the values of this `.cfg`. TLC checks only the `ASSUME`s of the
  spec that it runs. With the same id in `Passes_PassIds` and `Passes_PassIds_elsewhere`, no id would be unknown;
- a `…Requirements.tla` that the spec doesn't use, a rule that the `.cfg` doesn't list, and specs that connect in
  another way than Pinky works out;
- a spec that has another module's records, or one of its parts written out (`Passes_UseRide_allowed`), and doesn't use
  that module's spec, when it is there. It would check its own copy instead of what that module does. `pnk check` says the
  same. A spec exported before the one that it needs is in that case:

  ```text
  spec/Desk.tla has records or parts of Passes, and doesn't use spec/Passes.tla, so it checks its own copy of passes instead of what Passes does.
    spec/Desk.tla:17: passes_pass, the records of Passes::Pass.
  Next: export Desk again into another folder, pnk export tla Desk::Till --to tmp/spec. Then put that file in the place of spec/Desk.tla, with what you changed there by hand.
  ```

  Adding only the `INSTANCE` isn't enough: a part written out, such as `Passes_UseRide_allowed`, is refused beside it too;
- a `Spec` other than `Init /\ [][Next]_vars` with all the variables, and then fairness;
- fairness about a step that `Next` may not have, and fairness outside `Spec`. The action in each `WF_vars(…)` and
  `SF_vars(…)` has to be `Next`, `Operations` or `Environment`, or a step joined to one of them with `/\`, directly or
  through a definition, such as `WF_vars(Settle(id) /\ Next)`. A branch by its name, `\/`, `\E`, `IF` or `LET` on the way,
  or a parameter that stands for `Next`, is refused;
- a rule about a run that isn't made of claims, with only `/\` and `\A` around them. A claim is `<>P`, `[]<>P`, `<>[]P`,
  `P ~> Q` or `[][A]_v`, and `P` and `Q` are each about one state. Such a rule, as `~<>(pass = 1) => <>(pass = 0)`, could
  hold with nothing checked. The check follows each definition that the rule calls, with its arguments, its `LET`s, and
  another module's definitions through `INSTANCE`;
- in the `.cfg`, anything but `INIT Init` and `NEXT Next` or `SPECIFICATION Spec`, the values of the constants, a smaller
  number for a limit (between 0 and the spec's own), one `CONSTRAINT` that is exactly `TLCGet("level") <= N`, `CHECK_DEADLOCK FALSE`, and the rules.
  A `VIEW`, a `SYMMETRY` or another constraint could hide a broken rule;
- a text with a character above U+FFFF, such as an emoji: TLC counts it as two characters, and Ruby as one;
- a machine without Java or TLA+ Tools 1.8.0, and a run of TLC that has no answer.

**Decided in:** [RFC 0016](../../rfc/0016-plan-with-the-spec.md), [RFC 0030](../../rfc/0030-fairness-a-spec-may-assume.md), [RFC 0036](../../rfc/0036-no-circles-between-modules.md)

## `pnk help`

Lists the commands on standard output, with exit code 0. It needs no app. `pnk -h` and `pnk --help` do the same.

```text
pnk new NAME                Create an app with one small module.
pnk check [MODULE]          Search and prove the app's rules, and say what was found.
pnk explain [MODULE]        Say what a module does, what it refuses, and how strongly its rules hold.
pnk diff BASE               Compare the contracts with another commit's, and say what is breaking or weaker.
pnk console                 Open a Ruby prompt with the app loaded, on an empty store.
pnk export tla [AGGREGATE]  Write the first spec of each module, or of one aggregate, in TLA+, from the code.
pnk spec [MODULE]           Check a spec against its requirements with TLC, before or after its code.
pnk help                    List the commands. Also -h and --help.
```

**Decided in:** [RFC 0021](../../rfc/0021-pnk-help-and-shared-constants.md)

## How `pnk` finds the app

`pnk` loads the `app.rb` of the current folder. It looks in no other folder, and nothing can name another file. Loading
`app.rb` must load the whole app, need nothing from outside, such as a database, and finish.

| Case | What `pnk` prints |
|---|---|
| No `app.rb` in the current folder | `There is no app.rb in this folder.` |
| Loading raises an error | The error, and the app's own file and line |
| The app calls `exit` or `abort` while it loads | That it ends the program, and where |
| The app calls `exit` or `abort` later, from a thread | `The program was ended while pnk was running.` |
| Two modules use each other: a flow of each has a part of the other, directly or through other modules | The modules, each flow that closes the circle with its file and line, and which flows to move |

Each is exit code 2, and ends with a `Next:` line. For example, with `raise "no database"` at the end of `app.rb`:

```text
The app doesn't load: no database (RuntimeError, at app.rb:8)
Next: correct it, then run this again.
```

With two modules that use each other, `pnk check`, `pnk explain`, `pnk console`, `pnk export tla` and `pnk spec` all
stop there. No setting turns it off, and the app doesn't load in its tests or in production either:

```text
The app doesn't load: Desk and Passes use each other: a flow of each one has a part of another one. Pinky refuses that. (ArgumentError, at app.rb:5)
  Desk::Ride (app/desk/flows/ride.rb:4) has a part of Passes: Passes::UseRide.
  Desk::Sell (app/desk/flows/sell.rb:4) has a part of Passes: Passes::SellPass.
  Passes::OpenDesk (app/passes/flows/open_desk.rb:4) has a part of Desk: Desk::OpenTill.
Next: move Passes::OpenDesk into Desk, so that Desk uses the others and none of them uses Desk. Then run this again.
```

[RFC 0036, "What to do instead"](../../rfc/0036-no-circles-between-modules.md#what-to-do-instead) shows the other ways.

**Decided in:** [RFC 0011](../../rfc/0011-how-pnk-finds-an-app.md), [RFC 0036](../../rfc/0036-no-circles-between-modules.md)

## Exit codes

| Code | Meaning |
|---|---|
| 0 | The command did what you asked. |
| 1 | `pnk check` found a problem, or signatures that were out of date. With `--strict`, also a module that doesn't do all that its spec asks for. `pnk diff` found a change that is breaking or weaker, or with `--ratchet`, something that goes backwards. `pnk spec` found a broken rule, or an action that never ran. |
| 2 | There is no answer: a wrong argument, an app that doesn't load, or a check that can't be trusted. |

- **Failures go to standard error,** and end with a `Next:` line that says what to do. The wording may change in any
  release. The exit codes and the line itself are public.
- **The app doesn't decide the code.** An `exit 0` in `app.rb` still gives 2. The exceptions are `exit!` and `exec`,
  which end or replace the process before `pnk` can act. `pnk check` refuses them from before the app loads until it
  ends, and also `fork` and `Process.daemon`, which split the process or go on in another one. In `app.rb`, the app
  doesn't load: `The app doesn't load: it calls exit!`. In code that the check tries, such as a guard, the call is a
  problem, with the run that reaches it. In a thread, the check gives 2 and names the call:
  `The program was ended while pnk was running: the app called Process.daemon.` In the app's `at_exit`, after the
  report, the check keeps its code. In `trap(:EXIT)` it does too, except on Ruby 4, where the code is then 2. Other
  commands refuse none of them.
- **The report of `pnk check` reaches the terminal** whatever the app does to `$stdout`, `$stderr` or their file
  descriptors: it goes to copies made before the app loads. What the app prints still goes where the app sends it.
- **A signal ends `pnk`** as it ends any program, also one that the app sends to itself. The shell then sees no 0.
- **Leaving the console gives 0,** even with `exit 3`.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md), [RFC 0011](../../rfc/0011-how-pnk-finds-an-app.md)

## The signatures of `pinky-cli` and `pinky-tla`

Both gems ship RBS signatures of their own code, and those refer to types of `pinky-core`. A type checker that loads one
of them has to load `pinky-core` too. In a `Steepfile`:

```ruby
library "pinky-core", "pinky-cli" # and "pinky-tla", for an app with a spec
```

With `rbs`, it is `rbs -r pinky-core -r pinky-cli validate`, or `rbs -r pinky-core -r pinky-tla validate`. `-r pinky-tla`
alone fails, and so does `-r pinky-cli`. An app needs neither gem's signatures to check its own code: the `Steepfile` that
`pnk new` writes loads only `pinky-core`.
