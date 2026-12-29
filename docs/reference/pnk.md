# The `pnk` command

`pnk` is Pinky's command line. It comes in the gem `pinky-cli`, which an app needs only in development. In an app, run
it through Bundler: `bundle exec pnk`.

| Command | What it does |
|---|---|
| [`pnk new NAME`](#pnk-new-name) | Creates an app with one small module. |
| [`pnk console`](#pnk-console) | Opens a Ruby prompt with the app loaded, on an empty store. |
| [`pnk help`](#pnk-help) | Lists the commands. |

No command takes an option. `pnk check`, `pnk explain` and `pnk diff` are coming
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

## `pnk help`

Lists the commands on standard output, with exit code 0. It needs no app. `pnk -h` and `pnk --help` do the same.

```text
pnk new NAME   Create an app with one small module.
pnk console    Open a Ruby prompt with the app loaded, on an empty store.
pnk help       List the commands. Also -h and --help.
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
