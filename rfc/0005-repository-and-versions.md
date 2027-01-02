# RFC 0005: Repository and versions

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#8
- **History:** draft 2026-12-24 · discussion 2026-12-24 (revised after the first round of comments,
  2026-12-24) · accepted 2026-12-24 (merged in e140702, PR #8) ·
  amended 2026-12-24 by RFC 0009 (no cross-app gate) ·
  amended 2026-12-31 by RFC 0031 (releases are published on RubyGems)

## Summary

Pinky is one repository with one gem per library, and dependencies point inward to a core that depends on no other gem.
All libraries share one version. Apps pin a release tag or track `main`. Before a framework PR can merge, every
library's checks and the checks of Pinky's own example apps must pass against its code.

## Motivation

There is no code yet, and the first implementing PR needs somewhere to go. RFC 0001 also relies on two things that
don't exist: a tag that covers every library, and CI that checks every framework PR.

This RFC settles only the shape of these. An app writes the repository's address and the gem names in its Gemfile, so
they are hard to change later. The rest can wait for code.

## Design

### Names

| Name | Meaning |
|---|---|
| **library** | One gem, in a top-level folder that has the gem's name. |
| **the core** | The library `pinky-core`, loaded with `require "pinky"` or `require "pinky-core"`. The gem name `pinky` belongs to an unrelated gem on rubygems.org. |
| **Pinky's CI** | The run that decides whether a framework PR may merge. |
| **example app** | A small app kept in this repository, whose checks Pinky's CI runs. |

### Libraries

- **The core knows nothing of Rack, SQL or MCP,** and has no runtime gem dependency. Code that talks to the outside is
  an adapter, in its own library, and depends on the core. This is never a reason to make a number inexact: Ruby's
  `Integer` and `Rational` are built in and exact.
- **Dependencies between libraries have no cycles, and each one is declared** in the library's gemspec.
- **A part becomes its own library when it brings an outside dependency, or when some apps need it and others don't.**

This RFC creates only `pinky-core`. Each other library arrives with the RFC that designs it.

### One version

Every library has the same version, and depends on the others at exactly that version. A release is one tag, `vX.Y.Z`,
on a commit of `main` that passed Pinky's CI. A tag is never moved: a bad release is followed by a new one.

### How an app depends on Pinky

**Amended by RFC 0031:** a release is installed from RubyGems. The block below stays the way to use code that isn't
released yet.

```ruby
git "https://github.com/sophiedeziel/pinky.git", tag: "v0.1.0" do
  gem "pinky-core"
end
```

An app that tracks `main` writes `branch: "main"` instead of the tag. To try unreleased code, it names that branch, or
points Bundler at a local checkout with `bundle config local.pinky-core <path>`. The getting-started guide that ships with
v0.1.0 opens with this block, ready to copy, and the `require` beside it.

### Pinky's CI

For every framework PR, Pinky's CI runs each library's own checks, then the checks of Pinky's own example apps, proofs
included, and reports how long each took. If anything fails, the PR can't merge. It never runs an app from another
repository. The examples come from more than one domain, and at least one runs a flow and has threads racing for one
aggregate. Three principles hold however CI is built:

- **A check confirms which code it loaded.** Before CI counts an example app's pass, it confirms that the example loaded
  the PR's code and not a released version. Otherwise, testing the wrong code would look like success.
- **A PR can't hide a weakening by editing an example.** CI runs the example apps and test domains as they are on `main`
  against the PR's libraries, and compares their contracts (RFC 0008). A PR that changes a library may add an example or
  a test domain, but a change to an existing one goes in a PR of its own.
- **A failure is never erased.** A re-run is recorded on the PR beside the run that failed, and the failure is explained
  there before the PR merges. A check that fails now and then may have found a real race.

### Left to a later RFC

| Topic | Why not now |
|---|---|
| Which Ruby and Z3 versions are supported | It is a promise to apps, best made when there is code to test on each version. |
| How Pinky's CI runs: runners, cost | It depends on how long real checks take, and nothing can be measured yet. |
| Strict mode and types: which tool, which rules | It should be tried on real core code. It comes early, because types are cheapest from the first commits. |
| Checks on the maintainer's machine before a PR | They repeat the checks of Pinky's CI, so CI comes first. |

## Contract changes

- `pinky-core`: new library, loaded with `require "pinky"` or `require "pinky-core"` — the core needs a name and a home.
  *Compatible.*
- Git source, with each gem in a top-level folder: new supported way to install — folder and gem names become public.
  *Compatible.*

## Rule changes

None.

## Migration path

None: there is no code yet.

## Prior art

- **Separate versions in the prototype** (`pinky-shop-sample` at `412fa8a`): `pinky-rack` was at 0.3.0, `pinky-rest`
  at 0.1.1 and the others at 0.1.0, though they were only ever used together.
- **An undeclared dependency** (same commit): `vendor/pinky-sql/pinky-sql.gemspec` declares none, but
  `lib/pinky/sql.rb` raises a `LoadError` unless the core is already loaded.
- **Bundler, tried for this RFC** (2.7.2, a scratch repository with two gems). The Gemfile block works with a tag and
  with `main`, and Bundler refuses two libraries at different versions. A local override works with both too, but with a
  tag it also needs `disable_local_branch_check`. An override for a gem the Gemfile doesn't list is ignored without an
  error, and the pinned release is loaded. That is why a check must confirm which code it loaded.
- **Tried again for the first revision** (same version). Bundler finds gemspecs in top-level folders by itself, so the
  block needs no `glob`. A wrong gem name, or a missing `git` line, stops `bundle install` with an error that names the
  gem. But if `pinky-core` could only be loaded as `pinky`, `Bundler.require` would load nothing and say nothing. With a
  file of each name, it loads the core.

## Grounding

- **Martin, *Clean Architecture*: the dependency rule and the component principles.** Dependencies point toward the
  domain and have no cycles. Every library leans on the core, so the core must be the most stable. **Departure:** his
  common reuse principle says not to make users take releases they don't need. With one shared version, a fix in one
  library bumps them all. We accept that, because Pinky's CI tests one combination and can only vouch for that one.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 21 (dependency management).** A version number
  only claims compatibility, while running the dependants' tests gives evidence of it. Pinky runs those of its own example
  apps, and each app runs its own when it upgrades (RFC 0009). One version also rules out two Pinky libraries that
  need different cores (the diamond dependency).
- **Evans, *Domain-Driven Design*, customer/supplier teams.** **Departure:** the customers' acceptance tests run in their
  own build and not in the supplier's (RFC 0009).

## Alternatives

1. **Do nothing:** let the first code PR decide. The gem names and the Gemfile block would become public without review.
2. **A version per library.** Smaller upgrades, but many combinations that nobody tests.
3. **Publish to a gem server.** Shorter Gemfiles, but more to run. It can be added later without breaking the git
   source.
4. **Apps inside this repository.** One CI run could check them all, but apps would lose their own history, releases and
   privacy.

## Unresolved questions

None that block acceptance. What is left out is listed under "Left to a later RFC".

## Discussion

### First round

All four leads approve, at `0094a3f`, and name no blocker.

**tickoff (lead):**
- The Gemfile block has a `glob` that nobody could write from memory. Taken further than asked: it isn't needed, so it is
  gone.
- The guide should give the exact block, with the gem name next to the `require`. Taken.
- A wrong block should fail with an error that says what to change. Partly taken. Bundler reports a wrong gem name or
  source itself, before any of Pinky's code runs, so the wording isn't ours. The one silent case we found,
  `Bundler.require` loading nothing, is removed by letting `require "pinky-core"` work too.
- Can an app join the gate before it has code? It can join as soon as its command loads Pinky. Before that, a pass would
  prove nothing.

**printfarm (lead):**
- A failed check must not be re-run until it passes without leaving a record. Taken as a fourth principle of the gate.
- Will the gate read guarantee levels from the registered command? That is the aim, and it waits for a report that a
  program can read. Taken as a line under "Left to a later RFC".

**chirp (lead):**
- The gate reports how long each app's checks take. Taken.
- chirp will register only deterministic checks, and run its benchmarks in its own CI, so that noise doesn't block
  others. Nothing to change: each app chooses its command.

**storefront (lead):**
- `bigdecimal` isn't built into Ruby any more, and a core without dependencies must not push anyone toward floats. Taken
  as one sentence. A type that needs a declared dependency would have to argue for that exception in its own RFC.
