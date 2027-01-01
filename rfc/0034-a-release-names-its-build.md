# RFC 0034: A release's version names the build that checked a spec

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#501
- **Amends:** RFC 0016 ("Checking a spec": which build of Pinky a saved result of `pnk spec` belongs to)
- **History:** draft 2027-01-01 · discussion 2027-01-01

## Summary

A saved result of `pnk spec` counts only for the exact build of Pinky that made it. RFC 0016 names that build by its Git
revision alone, and says that the version is never used instead. So a Pinky installed from RubyGems, which has no Git
revision, could never pass `pnk check --strict`. This RFC lets the version of a release stand for its build, since
RubyGems never gives one version number to two different sets of files. A `.dev` version still needs its Git revision.
What is built already does this, since #472.

## Motivation

**An app on the released gem could never pass `--strict`.** Pinky v0.1.0 is to be published on RubyGems. A gem from RubyGems has no Git
revision that Pinky can establish. RFC 0016 says: "Without a revision that Pinky can establish, the saved result never
counts for `--strict` or `--ratchet`. [...] The version is never used instead." So on every app that installs Pinky the
usual way, a spec could be checked, and its result would never count.

**Why the version was kept out.** An app that follows `main` can get a new checker while the version stays `0.1.0.dev`.
Two such builds would share one version, and a result of the older one would count for the newer one. That is still
true of a `.dev` version. It isn't true of a release.

**The decision was taken on issue #180,** after #454 was built, and #472 built it. An accepted RFC
changes only through a new RFC (RFC 0001), so this one puts it to the decider.

## Scope

**In scope:**
- which build a saved result belongs to, for a release installed from RubyGems;
- the `Next:` step when a result never counts.

**Out of scope:**
- **Installed files that someone changed after the install.** Pinky trusts what RubyGems installed, as it trusts Z3 and
  its own translation of Ruby (RFC 0007). Checking every installed file against the gem would cost a read of each file
  on every `pnk check`, against a risk that the app takes on itself.
- **Where the result is kept.** RFC 0016 keeps it in the contract file. That doesn't change.

**Follow up:** None.

## Design

### An example, from start to end

The ferry company's app installs Pinky 0.1.0 from RubyGems, and checks its spec:

```sh
pnk spec Crossings
```

The saved result names the build by its version:

```text
  "pinky": "0.1.0",
```

With that same Pinky, the result counts. After the app moves to 0.1.1, it doesn't, and Pinky says so. These lines are
what `TLA::Saved` says at `8ec8459`. `pnk check` shows them once #183 is built:

```text
spec/Crossings.result.json was checked with another build of Pinky (0.1.0).
Next: run pnk spec Crossings again.
```

**The mistake to expect: Pinky from a local checkout with a change in it.** Such a build has no revision that Pinky can
establish, and a `.dev` version names no release. Its result is saved with `"pinky": null`, and never counts:

```text
spec/Crossings.result.json never counts: it was checked with a Pinky that has neither a release version nor a Git revision that Pinky can establish, so nobody can tell which build checked the spec.
Next: install a release of Pinky from RubyGems, or Pinky from Git, unchanged, as Bundler does with a git: source. Then run pnk spec again.
```

The three blocks of messages were run on `8ec8459` with `TLA::Saved`, through a small Ruby script, on a spec of one empty
module. No call is worth drawing: one program compares two names.

### The rule

**The build that a result belongs to is one of two names:**

| Pinky that runs | The name of its build | A result counts for |
|---|---|---|
| A Git checkout, with nothing changed in its libraries | the Git revision, such as `8ec84594…` | that revision |
| A release from RubyGems, such as `0.1.0`, with each library from the gem of that version | the version, `0.1.0` | that version |
| A `.dev` version from a gem | none | nothing |
| A checkout with a change, a file that Git doesn't track, or libraries from two places | none | nothing |

**Why a release's version is enough.** RubyGems refuses to take a version number a second time, even once it has been
yanked ([`app/models/pusher.rb`](https://github.com/rubygems/rubygems.org/blob/537429e0af365728ca670e71b4ff402c5f4f17e1/app/models/pusher.rb#L150-L156),
read on 2027-01-01). So a released version names exactly one set of files.

**This changes one paragraph of RFC 0016,** in "Checking a spec", and this pull request edits it there:
- "Without a revision that Pinky can establish, the saved result never counts" now reads: without a revision or a
  release version that Pinky can establish.
- "The version is never used instead" now holds only for a version that isn't a release.
- The next step is to install a release, or Pinky from Git, unchanged.

**The rest of RFC 0016 stays.** A change of the `Gemfile` alone that moves Pinky's version still means that `pnk spec`
has to run again with the new one: the new version is another build.

### What this costs

- **A gem and a checkout of the same tag are two builds.** A result made with the gem 0.1.0 doesn't count for a checkout
  of `v0.1.0`, and the other way round, although the files are the same. `pnk spec` has to run again after such a
  switch. It is rare, and the message says what to do.
- **A changed installed file goes unseen.** Someone who edits the installed gem gets a result that counts. That is the
  trust named under Out of scope.

## Contract changes

- `pnk check --strict` and `pnk diff BASE --ratchet`: a saved result made with a release from RubyGems counts for that
  release — *compatible*: a result that never counted now can. Nothing that counted before stops counting.
- The result file's `pinky` value is a Git revision, a release version or `null` — *compatible*: the format is
  provisional (RFC 0008).

## Rule changes

None. What a result says about the design doesn't change. Only the name of the build that made it does.

## Migration path

None. An app that installed a release runs `pnk spec` once with it.

## Prior art

- **Bundler's lockfile** pins a gem from RubyGems by its name and version, and a `git:` source by its revision.
- **#472** built this rule (merged as `8ec8459`), in `pinky-tla/lib/pinky/internal/tla/build.rb`, with its tests in
  `pinky-tla/test/build_test.rb`. #454 (merged as `03f9e3d`) had built the Git revision alone.

## Grounding

- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 21 (dependency management).** A version is a
  promise about what it names, and it is worth only as much as the system that hands it out. RubyGems keeps that promise
  for a release, and nothing keeps it for a `.dev` version. **Departure:** the book leans towards pinning by content.
  Pinky pins a release by its version, and trusts RubyGems for the content, to avoid reading every installed file.

## Alternatives

1. **Do nothing.** No app on the released gem could pass `--strict`, and the gem would be of little use for a spec.
2. **A fingerprint of every installed file,** in place of the version. It would see a changed gem too. It costs a read
   of the 423 files of the three gems on each `pnk check`, and it departs from how Pinky trusts the rest of what is installed.
3. **Write the Git revision into the gem when it is built.** Pinky would believe what the gem says of itself. A gem built
   from a revision with a local patch would then count for that revision. RFC 0016 ruled that out, and #454 and #472 kept it so.

## Unresolved questions

None.

## Discussion

None yet.
