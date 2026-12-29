# The `pnk` command

`pnk` is Pinky's command line. It comes in the gem `pinky-cli`, which an app needs only in development. In an app, run
it through Bundler: `bundle exec pnk`.

| Command | What it does |
|---|---|
| [`pnk new NAME`](#pnk-new-name) | Creates an app with one small module. |
| [`pnk console`](#pnk-console) | Opens a Ruby prompt with the app loaded, on an empty store. |
| [`pnk export tla AGGREGATE`](#pnk-export-tla-aggregate) | Writes the first spec of an aggregate, from the code. |
| `pnk --help` | Lists the commands. |

Only `pnk export` takes an option. `pnk check`, `pnk explain` and `pnk diff` are coming
([#29](https://github.com/sophiedeziel/pinky/issues/29)).

## `pnk new NAME`

Creates an app in a new folder, `NAME`, inside the current one.

**Argument:** `NAME`, required. It starts with a letter, and holds only letters, digits, `-` and `_`.

**Example:**

```sh
bundle exec pnk new ferry
```

```text
Created ferry, with one module: ferry/app/passes.rb.
Next: cd ferry, then bundle install, then bundle exec rake test.
```

**What it creates:**

| File | What it holds |
|---|---|
| `Gemfile` | `pinky-core` and `pinky-cli`, from Pinky's repository, with `minitest` and `rake`. It names the release tag of the `pnk` that created it, or `main` when that `pnk` isn't a release. |
| `app.rb` | The entry file, which loads the app. |
| `app/passes.rb`, `app/passes/` | The module `Passes`, in Pinky's file layout. |
| `test/passes_test.rb`, `Rakefile` | Two tests, and the task that runs them. |
| `Steepfile` | Settings for Steep, a type checker. Optional. |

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

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md),
[RFC 0013](../../rfc/0013-how-an-apps-files-are-laid-out.md)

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

## `pnk export tla AGGREGATE`

Writes the first **spec** of a part of the app: what the code does today, in TLA+, a language for describing systems. It
runs none of the app's calls. A person then corrects what isn't what they meant, and the file is theirs.

**Arguments:**

| Argument | What it is |
|---|---|
| `AGGREGATE` | Required. The full Ruby name of an aggregate, such as `Crossings::Sailing`. |
| `--to FOLDER` | Optional. Where to write, instead of `spec/`. The folder is created if it isn't there. |

**What it needs:** the gem `pinky-tla`, in the app's `Gemfile`, and Z3. It doesn't need Java.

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
| `spec/Crossings.cfg` | The values that TLC, the checker of TLA+, tries for each input: a few, on both sides of each limit. How far it goes comes from `pinky.yml`. |

- **What Pinky can't follow is marked, never left out.** The spec has `NotFollowed("file:line", …)` there, and allows
  more than the code does. The command lists each one, and so does the top of the file.
- **Another module's operations** are replaced by `Neighbours_change`: any of its records change, each to anything that its
  rules allow. The comment above it says which of those rules are proved.
- **A spec with `NotFollowed` or `Blank` can't be checked yet.** Both come with `pnk spec`
  ([#180](https://github.com/sophiedeziel/pinky/issues/180)).

**What it refuses,** each with exit code 2:

- anything else after `export`, or a name that isn't an aggregate of the app;
- a spec that exists already. It is left as it was:

  ```text
  spec/Crossings.tla exists already, and an export never writes over a spec.
  Next: change that file by hand. To copy from a new export, write one elsewhere: pnk export tla Crossings::Sailing --to tmp/spec.
  ```

- a bundle without `pinky-tla`, or a machine without Z3;
- a name that TLA+ can't write, such as a field called `é`;
- a folder without an app, or an app that doesn't load: see below.

**Decided in:** [RFC 0016](../../rfc/0016-plan-with-the-spec.md)

## How `pnk` finds the app

`pnk` loads the `app.rb` of the current folder. It looks in no other folder, and nothing can name another file. Loading
`app.rb` must load the whole app, need nothing from outside, such as a database, and finish.

| Case | What `pnk` prints |
|---|---|
| No `app.rb` in the current folder | `There is no app.rb in this folder.` |
| Loading raises an error | The error, and the app's own file and line |
| The app calls `exit` or `abort` while it loads | That it ends the program, and where |
| The app calls `exit` or `abort` later, from a thread | `The program was ended while pnk was running.` |

Each is exit code 2, and ends with a `Next:` line. For example, with `raise "no database"` at the end of `app.rb`:

```text
The app doesn't load: no database (RuntimeError, at app.rb:8)
Next: correct it, then run this again.
```

**Decided in:** [RFC 0011](../../rfc/0011-how-pnk-finds-an-app.md)

## Exit codes

| Code | Meaning |
|---|---|
| 0 | The command did what you asked. |
| 1 | Not used yet. It will mean that `pnk check` or `pnk diff` found a problem. |
| 2 | The command couldn't do it: a wrong argument, or an app that doesn't load. |

- **Failures go to standard error,** and end with a `Next:` line that says what to do. The wording may change in any
  release. The exit codes and the line itself are public.
- **The app doesn't decide the code.** An `exit 0` in `app.rb` still gives 2. The exceptions are `exit!` and `exec`,
  which end or replace the process before `pnk` can act.
- **Leaving the console gives 0,** even with `exit 3`.

**Decided in:** [RFC 0008](../../rfc/0008-public-surface.md), [RFC 0011](../../rfc/0011-how-pnk-finds-an-app.md)
