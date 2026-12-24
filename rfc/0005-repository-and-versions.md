# RFC 0005: Repository and versions

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#8
- **History:** draft 2026-12-24 · discussion 2026-12-24

## Summary

Pinky is one repository with one gem per library, and dependencies point inward to a core that depends on no other gem.
All libraries share one version. Apps pin a release tag or track `main`. Before a framework PR can merge, every
library's checks and every registered app's checks must pass against its code.

## Motivation

There is no code yet, and the first implementing PR needs somewhere to go. RFC 0001 also relies on two things that
don't exist: a tag that covers every library, and a gate that runs each app's `main` against a PR.

This RFC settles only the shape of these. An app writes the repository's address and the gem names in its Gemfile, so
they are hard to change later. The rest can wait for code.

## Design

### Names

| Name | Meaning |
|---|---|
| **library** | One gem, in a top-level folder that has the gem's name. |
| **the core** | The library `pinky-core`, loaded with `require "pinky"`. The gem name `pinky` belongs to an unrelated gem on rubygems.org. |
| **the gate** | The CI run that decides whether a framework PR may merge. |
| **registered app** | An app on the list of apps whose checks the gate runs. |

### Libraries

- **The core knows nothing of Rack, SQL or MCP,** and has no runtime gem dependency. Code that talks to the outside is
  an adapter, in its own library, and depends on the core.
- **Dependencies between libraries have no cycles, and each one is declared** in the library's gemspec.
- **A part becomes its own library when it brings an outside dependency, or when some apps need it and others don't.**

This RFC creates only `pinky-core`. Each other library arrives with the RFC that designs it.

### One version

Every library has the same version, and depends on the others at exactly that version. A release is one tag, `vX.Y.Z`,
on a commit of `main` that passed the gate. A tag is never moved: a bad release is followed by a new one.

### How an app depends on Pinky

```ruby
git "https://github.com/sophiedeziel/pinky.git", tag: "v0.1.0", glob: "*/*.gemspec" do
  gem "pinky-core"
end
```

An app that tracks `main` writes `branch: "main"` instead of the tag. To try unreleased code, it names that branch, or
points Bundler at a local checkout with `bundle config local.pinky-core <path>`.

### The gate

For every framework PR, the gate runs:

1. each library's own checks;
2. each registered app's checks, proofs included, on the app's `main`, with its Pinky dependency replaced by the PR's
   code.

If anything fails, the PR can't merge. Three principles hold however it is built:

- **It proves what it tested.** The gate confirms that an app really loaded the PR's code before it counts a pass, and
  it reports which apps ran. A replacement that silently failed would otherwise look like success.
- **Joining is one small PR.** An app registers its repository and the command that runs its checks. A PR can't remove
  an app from the list to get itself through.
- **It only reads.** Apps may be private, so the gate has read-only access to the registered repositories and writes
  nothing back.

### Left to a later RFC

| Topic | Why not now |
|---|---|
| Which Ruby and Z3 versions are supported | It is a promise to apps, best made when there is code to test on each version. |
| How the gate runs: runners, credentials, cost | It depends on how long real checks take, and nothing can be measured yet. |
| Strict mode and types: which tool, which rules | It should be tried on real core code. It comes early, because types are cheapest from the first commits. |
| Checks on the maintainer's machine before a PR | They repeat the gate's checks, so the gate comes first. |

## Contract changes

- `pinky-core`: new library, loaded with `require "pinky"` — the core needs a name and a home. *Compatible.*
- Git source with `glob: "*/*.gemspec"`: new supported way to install — folder and gem names become public.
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
  error, and the pinned release is loaded. That is why the gate must prove what it tested.

## Grounding

- **Martin, *Clean Architecture*: the dependency rule and the component principles.** Dependencies point toward the
  domain and have no cycles. Every library leans on the core, so the core must be the most stable. **Departure:** his
  common reuse principle says not to make users take releases they don't need. With one shared version, a fix in one
  library bumps them all. We accept that, because the gate tests one combination and can only vouch for that one.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 21 (dependency management).** A version number
  only claims compatibility, while running the dependants' tests gives evidence of it. One version also rules out two
  Pinky libraries that need different cores (the diamond dependency).
- **Evans, *Domain-Driven Design*, customer/supplier teams.** The customers' acceptance tests run in the supplier's
  build.

## Alternatives

1. **Do nothing:** let the first code PR decide. The gem names and the Gemfile block would become public without review.
2. **A version per library.** Smaller upgrades, but many combinations that nobody tests.
3. **Publish to a gem server.** Shorter Gemfiles, but more to run. It can be added later without breaking the git
   source.
4. **Apps inside this repository.** The simplest gate, but apps would lose their own history, releases and privacy.

## Unresolved questions

None that block acceptance. What is left out is listed under "Left to a later RFC".

## Discussion

None yet.
