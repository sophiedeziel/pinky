# RFC 0031: Releases are published on RubyGems

- **Status:** draft
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#446
- **Amends:** RFC 0005 (how an app depends on Pinky: a release comes from RubyGems, and unreleased code from Git)
- **History:** draft 2026-12-31 · discussion 2026-12-31

## Summary

From v0.1.0, every release of Pinky is published on RubyGems as three gems: `pinky-core`, `pinky-cli` and `pinky-tla`.
They all have the same version and depend on each other at exactly that version. Someone starts with
`gem install pinky-cli`, then `pnk new todo`. The app's `Gemfile` then names the release's version, and no Git source.
Only the project's owner pushes a release, from an account with multi-factor authentication (MFA), with a task she runs
herself. A broken release is followed by a new one. It is yanked only when it harms the people who install it. Git stays
the way to use code that isn't released yet.

## Motivation

Today, the first step of the tutorial is to write a `Gemfile` by hand, with a `git` block, and to have access to a
private repository. Only then does `pnk new` exist. A Rails developer expects two commands instead: install the
command, then create the app.

The product owner decided on 2026-12-30 that v0.1.0 is on RubyGems, and that people install `pinky-cli`. `pnk new` already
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

## Scope

**In scope:**
- which gems are published, their names, and how they pin each other;
- what the `Gemfile` that `pnk new` writes says, for a release and for `main`;
- what stays supported from Git;
- who may push a release, and how;
- what happens to a broken release, and when a release is yanked;
- what the gems' links point to while the repository is private.

**Out of scope:**
- **Making the repository public.** It is the owner's decision, and it doesn't depend on this RFC. A published gem is
  public, with all its code, from the first push. The owner knows that.
- **Publishing from Pinky's CI** (RubyGems' trusted publishing). Pinky's checks run on the maintainer's machine, and
  RFC 0005 left how CI runs to a later RFC. Without CI that runs on GitHub, there is nothing to trust.
- **Loosening the open-ended dependencies** on `irb`, `prism` and `rexml`. `gem build` warns about them, but they don't
  stop a release. Changing them is a change to what an app can install, with its own reasons.

**Follow up:** None.

## Design

### Example

Someone with Ruby 3.3 or later starts a to-do app. They install the command:

```sh
gem install pinky-cli
```

RubyGems installs `pinky-cli` and the `pinky-core` it depends on, at the same version. Then they create the app:

```sh
pnk new todo
```

`pnk new` writes the app, with its `Gemfile`, and runs `bundle install` in it:

```text
Created todo, with one module: todo/app/passes.rb.
Installing its gems, with bundle install.
Installed the gems of todo.
Next: cd todo, then bundle exec rake test.
```

The `Gemfile` names the version of the `pnk` that wrote it. This is what it will say once this RFC is built:

```ruby
# frozen_string_literal: true

source "https://rubygems.org"

gem "pinky-core", "~> 0.1.0"
gem "pinky-cli", "~> 0.1.0", group: :development, require: false

gem "minitest"
gem "rake"
```

**The most likely mistake is `gem install pinky`.** That name belongs to an unrelated gem, last released in 2013, and only
for JRuby. On the usual Ruby, RubyGems 3.7.2 answers with exit code 2:

```text
ERROR:  Could not find a valid gem 'pinky' (>= 0) in any repository
ERROR:  Possible alternatives: inky, linky, oinky, picky, pinny
```

That message is RubyGems', so Pinky can't add a `Next:` line to it. The tutorial, the README and each gem's summary name
`pinky-cli` instead.

*A release reaches a new app through RubyGems twice: once for `pnk`, and once for the app's bundle.*

```mermaid
sequenceDiagram
  actor Person
  participant Gem as gem
  participant RubyGems as rubygems.org
  participant Pnk as pnk
  participant Bundler
  Person->>Gem: gem install pinky-cli
  Gem->>RubyGems: the newest pinky-cli, and its pinky-core
  RubyGems-->>Gem: pinky-cli 0.1.0 and pinky-core 0.1.0
  Person->>Pnk: pnk new todo
  Pnk->>Bundler: bundle install, with a Gemfile that names "~> 0.1.0"
  Bundler->>RubyGems: pinky-core and pinky-cli, 0.1.x
  RubyGems-->>Bundler: 0.1.0, written in Gemfile.lock
  Pnk-->>Person: Created todo, then Next: cd todo, then bundle exec rake test
```

### The gems

| Gem | What it holds | Depends on |
|---|---|---|
| `pinky-core` | the core, loaded with `require "pinky"` | no gem |
| `pinky-cli` | `pnk`, for development only | `pinky-core` at exactly the same version |
| `pinky-tla` | the check of an app against its TLA+ spec, with TLC, for development only | `pinky-core` at exactly the same version |

- **All three are published at every release,** even when one didn't change. RFC 0005's one version stays: one tag
  covers them all, and they depend on each other with `=`.
- **`pinky-tla` goes too.** An app that plans with a spec (RFC 0016) needs it for `pnk export`. Without it on RubyGems,
  that app would need a Git source for `pinky-tla`, and its `pinky-core` would come from two places. It is the largest
  gem: 4.5 MB, nearly all of it TLC, with TLC's licences.
- **`pinky` stays unused.** It is an unrelated gem, so the core keeps the name `pinky-core` (RFC 0005).

### The `Gemfile` that `pnk new` writes

- **A released `pnk`** writes `"~> X.Y.Z"` for `pinky-core` and `pinky-cli`, with its own version. `bundle update` then
  takes a later patch, which only fixes (RFC 0018). A new minor version may add or break, so the app moves to it by
  editing the `Gemfile`. `Gemfile.lock` keeps the exact version in either case.
- **A `pnk` from `main`** has a version such as `0.2.0.dev`, which is never published. It writes the `git` block with
  `branch: "main"`, as today.
- **`pnk export`'s message** for an app without `pinky-tla` names the line to add, in the style of the `Gemfile`. A
  released `pnk` 0.1.0 will print:

  ```text
  pnk export needs the gem pinky-tla, which isn't in this app's bundle.
  Next: add gem "pinky-tla", "~> 0.1.0", group: :development, require: false to the Gemfile, then run bundle install.
  ```

  A `pnk` from `main` keeps today's message, which says to add the line in the `git` block that has `pinky-cli`.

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
  first, then `pinky-tla`, then `pinky-cli`. So `gem install pinky-cli` never finds a `pinky-cli` whose `pinky-core` is
  missing. It skips a gem that RubyGems already has at that version, so it can be run again after a failed push.
  It isn't called `release`, as Bundler's task of that name also tags and pushes to Git.
- **The release steps (#32) become:** the maintainer prepares the release and tags it, as RFC 0001 says. The owner runs
  `rake publish`. Then, from an empty folder and without the repository, `gem install pinky-cli`, `pnk new todo` and the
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
  `pinky-core`, yanking would remove the last version of `pinky-cli`.
- **A secret pushed in a gem is changed at once,** even after a yank. Mirrors may have copied it already.

### Links while the repository is private

The gemspecs keep `homepage` on the repository. Until it is public, someone without access who follows the link gets
GitHub's "not found" page. A link that will be right later is better than one that has to change. Changing it would
need a release anyway.

## Contract changes

- RubyGems: new supported way to install a release of `pinky-core`, `pinky-cli` and `pinky-tla` — two commands instead of
  a hand-written `Gemfile`. *Compatible:* the Git source still works.
- `pnk new`: for a released `pnk`, the `Gemfile` names `"~> X.Y.Z"` instead of a `git` block with a tag — no release
  exists, so no app has the old one. *Compatible.*
- The gems' metadata: `rubygems_mfa_required` set to `"true"` — pushes need MFA. *Compatible.*

## Rule changes

None.

## Migration path

None for an app: no release exists. An app that tracks `main` keeps its `git` block, and can move to
`gem "pinky-core", "~> 0.1.0"` once v0.1.0 is out.

RFC 0005 carries a note that points here, in this pull request. The pull request that builds this RFC also changes step 1
of the tutorial and `docs/explanation/why-apps-pin-pinky.md`.

## Prior art

- **The gems built from `main` at `973937a`,** with the version set to 0.1.0 by hand, on Ruby 3.4.4 and RubyGems 3.7.2.
  `gem build` builds all three, with three warnings about open-ended dependencies. Sizes: `pinky-core` 167 KB,
  `pinky-cli` 97 KB, `pinky-tla` 4.5 MB. From a local gem index, `gem install pinky-cli` installed `pinky-core` and
  `pinky-cli`. `pnk new todo` wrote the `git` block with the tag, and `bundle install` failed, as shown under Motivation.
  With the `Gemfile` of the example, `bundle install` resolved both gems at 0.1.0 and the app's tests passed: 2 runs, 0
  failures.
- **RubyGems** (guides.rubygems.org, read 2026-12-31): `gem yank` removes a version from installs, and the gem file. The
  MFA level "UI and API" asks for a code at each push. `rubygems_mfa_required` makes MFA required for every owner from the
  version that sets it. Trusted publishing needs GitHub Actions.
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
2. **Publish only `pinky-core` and `pinky-cli`.** One public gem less, and no TLC on RubyGems. But an app with a spec mixes
   two sources for one family of gems.
3. **Exact versions in the app's `Gemfile`** (`"0.1.0"`). A fix would need an edit to the `Gemfile`, though RFC 0018 makes
   a patch safe to take. `Gemfile.lock` already keeps the exact version.
4. **A bot account that pushes, with a key.** No one-time code at each release, but a key that can push code that
   anyone may install would sit where agents work.
5. **A private gem server.** It keeps the code private, but each person then needs a credential, as with Git today.

## Unresolved questions

None.

## Discussion

### First round

**tickoff (lead)** approved at `894a7ddf`. It found `"~> X.Y.Z"` right for a new user, and that a push that stops halfway
leaves what an app installs consistent, because the gems pin each other with `=`. Two points, not blockers:

- **A yank while the fix is only partly pushed** could remove `pinky-cli`'s last version. Taken: the yank waits until all
  three gems of the fix are on RubyGems.
- **The exact line `pnk export` gives for `pinky-tla`.** Taken: it has `"~> X.Y.Z"`, like the other two, and the RFC
  shows it.
