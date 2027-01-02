# RFC 0031: Releases are published on RubyGems

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#446
- **Amends:** RFC 0005 (how an app depends on Pinky: a release comes from RubyGems, and unreleased code from Git), RFC
  0016 ("Java, for the checks only": no gem holds TLC, SANY or Java, and `pnk spec --fetch-java` goes), RFC 0008 (the
  gem of `pnk` is called `pnk`)
- **History:** draft 2026-12-31 · discussion 2026-12-31 (revised 2027-01-01, after Sophie's review; revised 2027-01-01:
  the command's gem is called `pnk`) · accepted 2027-01-01 (merged as PR #446)

## Summary

From v0.1.0, every release of Pinky is published on RubyGems as three gems: `pinky-core`, `pnk` and `pinky-tla`.
They all have the same version and depend on each other at exactly that version. Someone starts with
`gem install pnk`, then `pnk new todo`. The app's `Gemfile` then names the release's version, and no Git source.
Only the project's owner pushes a release, from an account with multi-factor authentication (MFA), with a task she runs
herself. A broken release is followed by a new one. It is yanked only when it harms the people who install it. Git stays
the way to use code that isn't released yet.

No gem holds a program that RubyGems can't install. TLC and SANY (the file `tla2tools.jar` of TLA+ Tools 1.8.0), Java,
Z3 and Git are installed by hand, as the installation guide says. `pnk` finds the jar in one known place, or where
`PINKY_TLA2TOOLS` says, and checks its fingerprint before each run. `pnk new` also starts a Git repository in the new
app, with a `.gitignore` and a `README.md`.

## Motivation

Today, the first step of the tutorial is to write a `Gemfile` by hand, with a `git` block, and to have access to a
private repository. Only then does `pnk new` exist. A Rails developer expects two commands instead: install the
command, then create the app.

The product owner decided on 2026-12-30 that v0.1.0 is on RubyGems. On 2027-01-01 she decided that the command's gem is
called `pnk`, like the command, and that people install it with `gem install pnk`. `pnk new` already
writes the app's `Gemfile` and runs `bundle install` (#357). But for a release it writes a `git` block with a tag. A
`pnk` built as 0.1.0 from a local copy of the gems writes this, and its `bundle install` fails, because the tag doesn't
exist yet:

```ruby
git "https://github.com/sophiedeziel/pinky.git", tag: "v0.1.0" do
  gem "pinky-core"
  gem "pinky-cli", group: :development, require: false
end
```

RFC 0005 chose the Git source, and left a gem server for later (its third alternative). Changing that needs this RFC.
The block above names the command's gem `pinky-cli`, as RFC 0008 did. This RFC renames it.

**Today `pinky-tla` holds a copy of TLC and SANY,** 4.4 MB with their licences, in `pinky-tla/tla2tools/`. RFC 0016
decided on it, and on `pnk spec --fetch-java`, which downloads a Java for Pinky alone. The owner decided on 2027-01-01
that no gem bundles a program that RubyGems can't install: "It should be in the installation guide as a strict
dependency." Publishing `pinky-tla` with the copy would put TLC on RubyGems, so this RFC decides how the jar gets to a
machine instead.

**A new app also has no Git repository.** `pnk diff` and the ratchet (RFC 0016) compare commits, and `pnk check` tells
people to commit `contracts/` and `sig/pinky/`. Today each person runs `git init` and writes a `.gitignore` by hand.

## Scope

**In scope:**
- which gems are published, their names, and how they pin each other, with the command's gem renamed to `pnk`;
- what the `Gemfile` that `pnk new` writes says, for a release and for `main`;
- what stays supported from Git;
- who may push a release, and how;
- what happens to a broken release, and when a release is yanked;
- what the gems' links point to while the repository is private;
- which programs no gem holds, how the installation guide names them, and what a command says when one is missing;
- how `pnk` finds TLC and SANY, and which file it accepts;
- the Git repository, the `.gitignore` and the `README.md` that `pnk new` creates.

All of it is built in #447.

**Out of scope:**
- **Making the repository public.** It is the owner's decision, and it doesn't depend on this RFC. A published gem is
  public, with all its code, from the first push. The owner knows that.
- **Publishing from Pinky's CI** (RubyGems' trusted publishing). Pinky's checks run on the maintainer's machine, and
  RFC 0005 left how CI runs to a later RFC. Without CI that runs on GitHub, there is nothing to trust.
- **Loosening the open-ended dependencies** on `irb`, `prism` and `rexml`. `gem build` warns about them, but they don't
  stop a release. Changing them is a change to what an app can install, with its own reasons.
- **A command that installs TLC or Java for you.** It would bring a program from outside RubyGems, which the owner
  turned down. The installation guide and each `Next:` line give the commands instead.
- **Other versions of TLA+ Tools.** Pinky supports the one file that its tests ran with. A newer release comes with a
  release of Pinky.
- **A first commit in the new app.** It is the person's choice, and it needs their Git name and email.

**Follow up:**
- the page on running an app's checks in CI names Java and the jar, with the commands to install them (#349).

## Design

### Example

Someone with Ruby 3.3 or later, Git and Z3 starts a to-do app. They install the command:

```sh
gem install pnk
```

RubyGems installs `pnk` and the `pinky-core` it depends on, at the same version. Then they create the app:

```sh
pnk new todo
```

`pnk new` writes the app, with its `Gemfile`, `.gitignore` and `README.md`. It runs `git init`, then `bundle install`:

```text
Created todo, with one module: todo/app/passes.rb, a README.md and a .gitignore.
Started a Git repository in todo. Nothing is committed yet.
Installing its gems, with bundle install.
Installed the gems of todo.
Next: cd todo, then bundle exec rake test.
```

The `Gemfile` names the version of the `pnk` that wrote it. This is what it will say once this RFC is built:

```ruby
# frozen_string_literal: true

source "https://rubygems.org"

gem "pinky-core", "~> 0.1.0"
gem "pnk", "~> 0.1.0", group: :development, require: false

gem "minitest"
gem "rake"
```

The `.gitignore` leaves out only what belongs to one machine, and scratch files. `Gemfile.lock`,
`contracts/` and `sig/pinky/` stay in, as `pnk check` says to commit the last two:

```gitignore
# What Bundler keeps for this machine alone.
/.bundle/
/vendor/bundle/
# Scratch files, such as a spec that pnk export tla writes in tmp/spec.
/tmp/
```

The `README.md` says what the app is, what it needs, and the two commands to run. A released `pnk` links to the guide at
its own tag, and a `pnk` from `main` to `main`:

````markdown
# todo

A Pinky app. Its modules are in `app/`, and their tests in `test/`.

## What it needs

Ruby 3.3 or later, and Z3 for `pnk check`. An app with a TLA+ spec also needs Java and TLA+ Tools. Pinky's
[installation guide](https://github.com/sophiedeziel/pinky/blob/v0.1.0/docs/tutorials/getting-started.md#before-you-start)
says how to install each one.

## Run it

```sh
bundle exec rake test
bundle exec pnk check
```

`rake test` runs the tests. `pnk check` checks each operation against its contract.
````

**Without Git,** `pnk new` still creates the app, with its `.gitignore`, and ends with exit code 0. It is the one command
that goes on without a program of the table below, since the app works without Git. It says so in place of the second
line, and the `Next:` line adds what to do:

```text
Created todo, with one module: todo/app/passes.rb, a README.md and a .gitignore.
Git isn't installed, so todo has no Git repository yet.
Installing its gems, with bundle install.
Installed the gems of todo.
Next: cd todo, then bundle exec rake test. Install Git, then run git init in todo.
```

A `git init` that fails says `git init ended with exit code 128, so todo has no Git repository yet.`, with the same
`Next:` line.

**In a folder that is already inside a Git repository,** `pnk new` runs no `git init`. A repository inside another one
would take the app's files out of the outer one, and out of its history. It still writes the `.gitignore`, which Git reads in any
folder. The second line says:

```text
todo is inside the Git repository of /home/ana/work, so it has no repository of its own.
```

**How it tells:** it runs `git rev-parse --show-toplevel` in the new folder. Exit code 0 means inside a repository, and
the output is that repository's folder. Any other exit code, such as 128 outside a repository, means none. Both this command and `git init` run without
`GIT_DIR` and `GIT_WORK_TREE`, which `pnk new` removes from their environment. With `GIT_DIR` set, Git would answer for
that repository instead, in any folder, and `git init` would write there. A linked worktree and a submodule each have
their own `.git` file, so Git finds them, and both count as a repository.

`git init` runs before `bundle install`, so a failed install still leaves the app with its repository.

**The most likely mistake is `gem install pinky`.** That name belongs to an unrelated gem, last released in 2013, and only
for JRuby. On the usual Ruby, RubyGems 3.7.2 answers with exit code 2:

```text
ERROR:  Could not find a valid gem 'pinky' (>= 0) in any repository
ERROR:  Possible alternatives: inky, linky, oinky, picky, pinny
```

That message is RubyGems', so Pinky can't add a `Next:` line to it. The tutorial, Pinky's README and each gem's summary name
`pnk` instead.

*A release reaches a new app through RubyGems twice: once for `pnk`, and once for the app's bundle.*

```mermaid
sequenceDiagram
  actor Person
  participant Gem as gem
  participant RubyGems as rubygems.org
  participant Pnk as pnk
  participant Git as git
  participant Bundler
  Person->>Gem: gem install pnk
  Gem->>RubyGems: the newest pnk, and its pinky-core
  RubyGems-->>Gem: pnk 0.1.0 and pinky-core 0.1.0
  Person->>Pnk: pnk new todo
  Pnk->>Git: git init, unless todo is inside a repository
  Pnk->>Bundler: bundle install, with a Gemfile that names "~> 0.1.0"
  Bundler->>RubyGems: pinky-core and pnk, 0.1.x
  RubyGems-->>Bundler: 0.1.0, written in Gemfile.lock
  Pnk-->>Person: Created todo, then Next: cd todo, then bundle exec rake test
```

### The gems

| Gem | What it holds | Depends on |
|---|---|---|
| `pinky-core` | the core, loaded with `require "pinky"` | no gem |
| `pnk` | the command `pnk`, for development only | `pinky-core` at exactly the same version |
| `pinky-tla` | the check of an app against its TLA+ spec, for development only. It runs TLC and SANY, which are installed apart | `pinky-core` at exactly the same version |

- **All three are published at every release,** even when one didn't change. RFC 0005's one version stays: one tag
  covers them all, and they depend on each other with `=`.
- **`pinky-tla` goes too.** An app that plans with a spec (RFC 0016) needs it for `pnk export`. Without it on RubyGems,
  that app would need a Git source for `pinky-tla`, and its `pinky-core` would come from two places. Without TLC, its
  files take about 0.3 MB once compressed, where the copy of TLC took 4.4 MB.
- **No gem holds or fetches a program from outside RubyGems.** The next section lists them. A gem holds only Pinky's own
  code and the gems it declares. `pinky-tla`'s `libexec/` stays: `only_to_read/Pinky.tla` and `xml_to_data.rb` are
  Pinky's own files, under its MIT licence.
- **`pinky` stays unused.** It is an unrelated gem, so the core keeps the name `pinky-core` (RFC 0005).
- **The command's gem has the command's name, `pnk`.** Only the name on RubyGems changes, with the gemspec's file
  (`pinky-cli/pnk.gemspec`). The folder `pinky-cli/` and `require "pinky-cli"` stay. Nothing outside the gem requires
  it: `exe/pnk` does, and an app's `Gemfile` says `require: false`. Renaming the folder and the file would touch Pinky's
  `Gemfile`, `Rakefile`, tests and scripts, and no app would see it. What an app does see follows the gem's name: the
  `Gemfile` line, and the signatures, which a `Steepfile` loads with `library "pnk"` and `rbs` with `-r pnk`.
- **The name `pnk` is free today, and could be taken before the release.** rubygems.org answered 404 for `pnk`,
  `pinky-core`, `pinky-tla` and `pinky-cli` on 2027-01-01. Anyone can push a gem with a free name first. The owner can
  reserve the three names now, with a first push of each from her account, such as a `0.0.0` that only says Pinky is
  coming. That push is public, and it is her choice: this RFC doesn't make it, and agents push nothing. If she doesn't,
  and `pnk` is taken before v0.1.0, the command's gem goes back to `pinky-cli`, with a new RFC.

### The programs that no gem holds

Each one is a strict dependency: the installation guide (`docs/tutorials/getting-started.md`, "Before you start") lists
it, with a command that shows whether it is there and one that installs it. A command that needs a missing one stops
with exit code 2, and its `Next:` line says how to install it. The one exception is `pnk new`, which goes on without Git
and ends with exit code 0.

| Program | What needs it | Version | How to install it |
|---|---|---|---|
| Git | `pnk diff`, and `pnk new`, which goes on without it (see the example) | any | [git-scm.com](https://git-scm.com/downloads) |
| Z3 | `pnk check` | any | `brew install z3` or `apt-get install z3` |
| Java | `pnk spec`, and `pnk check` and `pnk export tla` on an app with a spec (RFC 0016) | 11 or later | `brew install --cask temurin@21`, `apt-get install openjdk-21-jre-headless`, or [adoptium.net](https://adoptium.net) |
| TLA+ Tools (TLC and SANY) | the same commands as Java | 1.8.0, the one file below | the command below |

The guide lists Java and TLA+ Tools apart, for an app with a spec: an app without one needs neither.

- **Java is found as today:** the one `JAVA_HOME` names, then the first on the `PATH`. `pnk spec --fetch-java` goes, with
  the Java that Pinky fetched into `~/.cache/pinky/`. Its message names the commands of the table instead.
- **Z3 and Git** are found on the `PATH`, as today.

### How `pnk` finds TLC and SANY

The jar has no installer, and no package that puts it in a known place. So the guide installs it with one command, in
the folder where `pnk` looks:

```sh
curl --fail --location --create-dirs --output ~/.local/share/pinky/tla2tools-1.8.0/tla2tools.jar https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar
```

- **`PINKY_TLA2TOOLS`, when it is set, is the only place `pnk` looks.** It is the full path of the jar, for a machine
  that keeps it elsewhere, such as a CI image.
- **Otherwise `pnk` looks in `~/.local/share/pinky/tla2tools-1.8.0/tla2tools.jar`.** When `XDG_DATA_HOME` is set, it takes
  the place of `~/.local/share`. The version is in the folder's name, so the jar of another Pinky release can sit beside
  it.
- **The fingerprint is checked before each run, as today.** `pnk` accepts one file: SHA-256
  `31fe0a81bb10c68f42b1a3fbfb9b3134122e866bfe6191869291b4d41a55191c`, 4,516,775 bytes. Another `.jar` in the same
  folder is refused, as today, since Java would load it beside TLC.
- **A missing jar** stops the command with exit code 2:

  ```text
  pnk spec needs TLA+ Tools 1.8.0, and there is no /home/ana/.local/share/pinky/tla2tools-1.8.0/tla2tools.jar.
  Next: run curl --fail --location --create-dirs --output /home/ana/.local/share/pinky/tla2tools-1.8.0/tla2tools.jar https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar, or set PINKY_TLA2TOOLS to where the jar is.
  ```

- **Another file** stops it with exit code 2 too, and it isn't run:

  ```text
  /home/ana/.local/share/pinky/tla2tools-1.8.0/tla2tools.jar isn't the TLA+ Tools 1.8.0 that Pinky supports, so it wasn't run. Its SHA-256 is 660e7b33…, and Pinky needs 31fe0a81….
  Next: download it again with curl --fail --location --output /home/ana/.local/share/pinky/tla2tools-1.8.0/tla2tools.jar https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar. If it is refused again, the release changed: look for a newer Pinky, or report it at https://github.com/sophiedeziel/pinky/issues.
  ```

  The real message gives both fingerprints whole.

**The release can change under the same number.** GitHub doesn't mark the release as one that can't change. TLA+ Tools
1.8.0 was published again on 2026-12-31 at 14:54 UTC: its tag moved four commits on, and one of them changes TLC's
traces (tlaplus#1574). So the copy in `pinky-tla` today (4,515,185 bytes, SHA-256 `660e7b33…`) can no longer be
downloaded, and this RFC pins the new file. If it changes again, `pnk` refuses the new one with the message above. The
fix is then a patch release of Pinky with the new fingerprint, once Pinky's tests passed with it (RFC 0018).

**Pinky's own tests** replay recorded answers, and once this is built a replay needs neither Java nor the jar. Today it
reads the jar to check it. Recording the answers again, and `rake recorded`, need both, installed as the guide says.

### The `Gemfile` that `pnk new` writes

- **A released `pnk`** writes `"~> X.Y.Z"` for `pinky-core` and `pnk`, with its own version. `bundle update` then
  takes a later patch, which only fixes (RFC 0018). A new minor version may add or break, so the app moves to it by
  editing the `Gemfile`. `Gemfile.lock` keeps the exact version in either case.
- **A `pnk` from `main`** has a version such as `0.2.0.dev`, which is never published. It writes the `git` block with
  `branch: "main"`, as today, with `gem "pnk"` in it.
- **`pnk export`'s message** for an app without `pinky-tla` names the line to add, in the style of the `Gemfile`. A
  released `pnk` 0.1.0 will print:

  ```text
  pnk export needs the gem pinky-tla, which isn't in this app's bundle.
  Next: add gem "pinky-tla", "~> 0.1.0", group: :development, require: false to the Gemfile, then run bundle install.
  ```

  A `pnk` from `main` keeps today's message, which says to add the line in the `git` block that has `pnk`.

### What stays supported from Git

RFC 0005's `git` block keeps working: with `branch: "main"`, with `ref:` and a commit, and with a release's tag, since
every release is still a tag on `main`. It needs access to the repository. A release is installed from RubyGems.
`docs/explanation/why-apps-pin-pinky.md` shows the RubyGems line first, and the Git source for unreleased code.

### Who pushes a release, and how

- **Only the project's owner owns the three gems on RubyGems,** from an account with MFA at the level "UI and API".
  RubyGems then asks for a one-time code at each push, yank and change of owners. Agents hold no key and never push.
- **Each gemspec sets `metadata["rubygems_mfa_required"] = "true"`.** RubyGems then refuses a push from any owner without
  MFA, from that version on.
- **The owner runs one task, `rake publish`, on the tagged commit.** It stops unless the working tree is clean, `HEAD` is
  the tag `vX.Y.Z` on `main`, and the version is `X.Y.Z` with no `.dev`. It builds the three gems and pushes `pinky-core`
  first, then `pinky-tla`, then `pnk`. So `gem install pnk` never finds a `pnk` whose `pinky-core` is
  missing. It skips a gem that RubyGems already has at that version, so it can be run again after a failed push.
  It isn't called `release`, as Bundler's task of that name also tags and pushes to Git.
- **The release steps (#32) become:** the maintainer prepares the release and tags it, as RFC 0001 says. The owner runs
  `rake publish`. Then, from an empty folder and without the repository, `gem install pnk`, `pnk new todo` and the
  new app's tests pass. Only then is the release announced.

### A broken release

- **A broken release is followed by a fixed one,** such as 0.1.1 after 0.1.0, as a tag is never moved (RFC 0005).
  RubyGems refuses a version number that was used before, even a yanked one.
- **A release is yanked only when installing it does harm:** a secret in a gem, or code that destroys an app's data.
  All three gems of that version are yanked together, as they pin each other. A yanked version disappears from installs,
  but an app's `Gemfile.lock` that names it can no longer install.
- **The last version of a gem is never yanked.** A gem whose every version is yanked loses its owners, and someone else
  can push under its name (rubygems.org, `app/models/pusher.rb`, read 2026-12-31). So the fix is pushed first, and the
  harmful version is yanked only once all three gems of the fix are on RubyGems. If `rake publish` stopped after
  `pinky-core`, yanking would remove the last version of `pnk`.
- **A secret pushed in a gem is changed at once,** even after a yank. Mirrors may have copied it already.

### Links while the repository is private

The gemspecs keep `homepage` on the repository. Until it is public, someone without access who follows the link gets
GitHub's "not found" page. A link that will be right later is better than one that has to change. Changing it would
need a release anyway.

## Contract changes

- RubyGems: new supported way to install a release of `pinky-core`, `pnk` and `pinky-tla` — two commands instead of
  a hand-written `Gemfile`. *Compatible:* the Git source still works.
- The command's gem: renamed from `pinky-cli` to `pnk`, in the `Gemfile` and for the signatures (`library "pnk"`) — the
  name people type is the command's. *Breaking* for an app on `main`, which changes `gem "pinky-cli"` to `gem "pnk"` in
  its `git` block. No release has the old name.
- `pnk new`: for a released `pnk`, the `Gemfile` names `"~> X.Y.Z"` instead of a `git` block with a tag — no release
  exists, so no app has the old one. *Compatible.*
- The gems' metadata: `rubygems_mfa_required` set to `"true"` — pushes need MFA. *Compatible.*
- `pinky-tla`: no longer holds TLC and SANY, which are installed by hand — a gem holds only what RubyGems can install.
  *Breaking* for an app on `main` with a spec, which installs the jar once. No release has the copy.
- `pnk spec --fetch-java`: removed — Java is installed by hand, like the other programs. *Breaking* on `main` only.
- `PINKY_TLA2TOOLS`: new — where the jar is, when it isn't in the known folder. *Compatible.*
- `pnk new`: also runs `git init`, unless the folder is inside a repository, and writes `.gitignore` and `README.md` —
  a new app is ready to commit. *Compatible.*

## Rule changes

None.

## Migration path

None for an app: no release exists. An app that tracks `main` keeps its `git` block, and can move to
`gem "pinky-core", "~> 0.1.0"` once v0.1.0 is out.

An app on `main` with a spec installs the jar once, with the command above, when it takes the pull request that removes
the copy. A machine that used `pnk spec --fetch-java` installs a Java, and may delete `~/.cache/pinky/java-21.0.13.1+2/`.
Both commands say so in their `Next:` line.

RFC 0005 and RFC 0016 carry a note that points here, in this pull request. The pull request that builds this RFC also
changes step 1 of the tutorial, its "Before you start", `docs/how-to/work-from-a-spec.md`, `docs/reference/pnk.md` and
`docs/explanation/why-apps-pin-pinky.md`.

## Prior art

- **The gems built from `main` at `973937a`,** with the version set to 0.1.0 by hand, on Ruby 3.4.4 and RubyGems 3.7.2.
  `gem build` builds all three, with three warnings about open-ended dependencies. Sizes: `pinky-core` 167 KB,
  `pinky-cli` 97 KB (now `pnk`), `pinky-tla` 4.5 MB. From a local gem index, `gem install pinky-cli` installed `pinky-core` and
  `pinky-cli`. `pnk new todo` wrote the `git` block with the tag, and `bundle install` failed, as shown under Motivation.
  With the `Gemfile` of the example, `bundle install` resolved both gems at 0.1.0 and the app's tests passed: 2 runs, 0
  failures.
- **RubyGems** (guides.rubygems.org, read 2026-12-31): `gem yank` removes a version from installs, and the gem file. The
  MFA level "UI and API" asks for a code at each push. `rubygems_mfa_required` makes MFA required for every owner from the
  version that sets it. Trusted publishing needs GitHub Actions.
- **TLA+ Tools releases** (api.github.com/repos/tlaplus/tlaplus/releases, read 2027-01-01): v1.8.0 has one
  `tla2tools.jar`, 4,516,775 bytes, SHA-256 `31fe0a81…`, published 2026-12-31T14:54Z and not marked as one that can't
  change. Its tag is at `76957193`, four commits after the `52a6ba2d` that `pinky-tla/tla2tools/README.md` names. The
  file was downloaded and its fingerprint computed again. The copy in `pinky-tla` is `660e7b33…`. There is no other way
  to get the jar itself: Homebrew's cask `tla+-toolbox` 1.8.0 is disabled and installs the Toolbox app, and Maven has only
  snapshots (formulae.brew.sh, and the TLA+ README, read 2027-01-01).
- **Java packages** (formulae.brew.sh and packages.debian.org, read 2027-01-01): Homebrew's cask `temurin@21` is
  21.0.13.1. Debian stable and Ubuntu 24.04 have `openjdk-21-jre-headless`.
- **`rails new`** runs `git init`, and goes on if it fails (railties, `app_generator.rb`, `version_control`, read
  2027-01-01). It doesn't look for an outer repository, and makes no commit. Pinky copies it, and skips `git init`
  inside a repository.
- **Rails** publishes its gems at one version with exact dependencies: `rails` 8.1.4.1 depends on `actionpack` and the
  others with `= 8.1.4.1` (rubygems.org API, read 2026-12-31). Its first step is `gem install rails`, then `rails new`, and
  this RFC copies it.

## Grounding

- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 21 (dependency management).** A version number
  only claims compatibility. Exact dependencies between Pinky's gems keep the one combination that Pinky's checks ran.
  `~>` in the app's `Gemfile` trusts the patch number, and that trust rests on RFC 0018.
- **Preston-Werner, *Semantic Versioning 2.0.0*, rule 3.** A released version is never changed, and a fix is a new
  version. RubyGems enforces it, and a tag is never moved.
- **Nygard, *Release It!*, on integration points.** RubyGems is now an outside system on the first step. Nothing more
  guards it: a failed `bundle install` already keeps the app and says what to do next (#357).

## Alternatives

1. **Do nothing: keep only the Git source.** No public code, and no owner's account to protect. But the first step stays
   a hand-written `Gemfile` and access to a private repository. The owner turned it down on 2026-12-30.
2. **Publish only `pinky-core` and `pnk`.** One public gem less. But an app with a spec mixes two sources for one
   family of gems.
3. **Exact versions in the app's `Gemfile`** (`"0.1.0"`). A fix would need an edit to the `Gemfile`, though RFC 0018 makes
   a patch safe to take. `Gemfile.lock` already keeps the exact version.
4. **A bot account that pushes, with a key.** No one-time code at each release, but a key that can push code that
   anyone may install would sit where agents work.
5. **A private gem server.** It keeps the code private, but each person then needs a credential, as with Git today.
6. **Keep TLC in `pinky-tla`,** as RFC 0016 decided. Nothing to install for the jar, but TLC and its licences would go on
   RubyGems. The owner turned it down on 2027-01-01.
7. **`pnk` downloads the jar and Java itself,** as `--fetch-java` does today. Nothing to type by hand, but a gem would
   still bring a program from outside RubyGems, which is what the owner turned down.
8. **Accept every file that 1.8.0 has had.** It would survive the next change of the release, but Pinky's tests ran with
   one file only.
9. **Only `PINKY_TLA2TOOLS`, with no known folder.** One rule less, but each shell and each CI job has to set it.
10. **Keep the name `pinky-cli`.** It sits beside `pinky-core` and `pinky-tla`. But people type the command's name, so
    `gem install pnk` is the command they already know. The owner chose `pnk` on 2027-01-01.
11. **Rename the folder and the require path to `pnk` too.** One name everywhere, but a larger change that no app sees.
12. **`pnk new` makes a first commit.** The app would start with a clean history. But it needs the person's Git name and
    email, and what goes in the first commit is theirs to choose.

## Unresolved questions

None.

## Discussion

### First round

**tickoff (lead)** approved at `894a7ddf`. It found `"~> X.Y.Z"` right for a new user, and that a push that stops halfway
leaves what an app installs consistent, because the gems pin each other with `=`. Two points, not blockers:

- **A yank while the fix is only partly pushed** could remove the last version of `pinky-cli` (now `pnk`). Taken: the yank waits until all
  three gems of the fix are on RubyGems.
- **The exact line `pnk export` gives for `pinky-tla`.** Taken: it has `"~> X.Y.Z"`, like the other two, and the RFC
  shows it.

### Sophie's review

**Sophie (decider)** commented on 2027-01-01. Both points are taken:

- **"It should also do `git init`, create a gitignore for the project and a readme."** `pnk new` now runs `git init`,
  and writes a `.gitignore` and a `README.md`. The example shows both files, and what happens without Git and inside a
  repository.
- **"I don't want `pinky-tla` (or any other lib) to bundle TLA or TLC or anything that is not installable via rubygems.
  It should be in the installation guide as a strict dependency."** No gem holds TLC, SANY or Java, and
  `--fetch-java` goes. The installation guide lists them with Git and Z3. Looking up the release also showed that it
  changed on 2026-12-31, so the RFC pins the file that GitHub gives now.
- **"I just realized that `pnk` is free on rubygems.org. So, I'd like `gem install pnk` to be the command (and name of the
  CLI gem)."** Taken: the command's gem is `pnk`. Only its name and its gemspec's file change. The RFC says that the name
  could be taken before the release, and that reserving it with a first push is her choice.
