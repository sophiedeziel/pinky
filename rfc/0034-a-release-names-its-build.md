# RFC 0034: A release's version names the build that checked a spec

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#501
- **Amends:** RFC 0016 ("Checking a spec": which build of Pinky a saved result of `pnk spec` belongs to)
- **History:** draft 2027-01-01 · discussion 2027-01-01 (revised 2027-01-01, after the first review: a release counts
  only with proof that it came from rubygems.org; revised 2027-01-01, after the second review: only the gem of the
  `ruby` platform; revised 2027-01-01, after the third review: a `Next:` for a deleted `.gem` file, and mirrors)

## Summary

A saved result of `pnk spec` counts only for the exact build of Pinky that made it. RFC 0016 names that build by its Git
revision alone, and says that the version is never used instead. So a Pinky installed from RubyGems, which has no Git
revision, could never pass `pnk check --strict`. This RFC lets the version of a release stand for its build, **but only
with proof that the gems came from rubygems.org:** the app's `Gemfile.lock` locks them there with a checksum, and the
gems that run have that checksum. Only the gem of the plain `ruby` platform counts, since Pinky's gems are pure Ruby.
Any other gem with a release version, such as one built and installed by hand or one built for another platform, is
treated like a build with no revision: its result never counts. A `.dev` version still needs its Git revision.

## Motivation

**An app on the released gem could never pass `--strict`.** Pinky v0.1.0 is to be published on RubyGems (RFC 0031). A gem from
RubyGems has no Git revision that Pinky can establish. RFC 0016 says: "Without a revision that Pinky can establish, the
saved result never counts for `--strict` or `--ratchet`. [...] The version is never used instead." So on every app that
installs Pinky the usual way, a spec could be checked, and its result would never count.

**Why the version was kept out.** An app that follows `main` can get a new checker while the version stays `0.1.0.dev`.
Two such builds would share one version, and a result of the older one would count for the newer one. That is still
true of a `.dev` version.

**A release version alone isn't enough either.** Only rubygems.org refuses to take a version twice. A gem built from a
changed tree with its version set to `0.1.0` and installed by hand, a gem from another gem server, and a folder named
`pinky-core-0.1.0` all show the version `0.1.0`. A maintainer tries a release exactly that way before it is pushed. A
result saved by such a build must not count for the real 0.1.0.

**The first half was decided on issue #180,** after #454 was built, and #472 built it with the version alone. An
accepted RFC changes only through a new RFC (RFC 0001), so this one puts it to the decider.

## Scope

**In scope:**
- which build a saved result belongs to, for a release installed from rubygems.org;
- what counts as proof of that, and what happens without it;
- the `Next:` step when a result never counts.

**Out of scope:**
- **Installed files that someone changed after the install.** Pinky checks the `.gem` file that RubyGems kept, not each
  file unpacked from it. It trusts the unpacking, as it trusts Z3 and its own translation of Ruby (RFC 0007). Checking
  every installed file would cost a read of each one on every `pnk check`, against a risk that the app takes on itself.
- **Gems of Pinky for another platform.** Pinky has no native code, so nothing needs one. If it ever does, a new RFC
  puts the platform into the name of the build.
- **Gem servers other than rubygems.org,** such as a mirror or a company's own. Pinky can't tell whether such a server
  would take a version twice. An app that needs one installs Pinky from Git instead, which has a revision.
- **Where the result is kept.** RFC 0016 keeps it in the contract file. That doesn't change.

**Follow up:** None. Narrowing `Build.released` to this rule is part of building #180.

## Design

### An example, from start to end

The ferry company's app has Pinky 0.1.0 in its `Gemfile`, from rubygems.org. Bundler 4 writes a `CHECKSUMS` section in
the new `Gemfile.lock`. It has a line for each gem, of this shape:

```text
CHECKSUMS
  pinky-core (0.1.0) sha256=…
  pinky-tla (0.1.0) sha256=…
  pnk (0.1.0) sha256=…
```

The app checks its spec:

```sh
bundle exec pnk spec Crossings
```

The saved result names the build by its version:

```text
  "pinky": "0.1.0",
```

With that same Pinky, the result counts. After the app moves to 0.1.1, it doesn't, and Pinky says so. These lines are
what `TLA::Saved` says at `8ec8459`. Since #496 (`d24d27d`), `pnk check` shows the first one after `pnk spec: `:

```text
spec/Crossings.result.json was checked with another build of Pinky (0.1.0).
Next: run pnk spec Crossings again.
```

**The mistake to expect: a `Gemfile.lock` without checksums.** Bundler before 4.0 writes none unless it is asked. Then
Pinky can't show where the gems came from, so it gives them no name. Their result is saved with `"pinky": null`, and
never counts. This is what it will say (2027-01-01: the first line is built, the reason and the `Next:` aren't yet):

```text
spec/Crossings.result.json never counts: it was checked with a Pinky that has neither a release version nor a Git revision that Pinky can establish, so nobody can tell which build checked the spec.
Pinky 0.1.0 is a release only when Gemfile.lock locks it at https://rubygems.org/ with a checksum, and Gemfile.lock has no CHECKSUMS.
Next: run bundle lock --add-checksums, then run pnk spec again.
```

The first two blocks of messages and the first line of the last one were run on `8ec8459` with `TLA::Saved`, through a
small Ruby script, on a spec of one empty module. No call is worth drawing: one program compares names and checksums.

### The rule

**The build that a result belongs to is one of two names:**

| Pinky that runs | The name of its build | A result counts for |
|---|---|---|
| A Git checkout, with nothing changed in its libraries | the Git revision, such as `8ec84594…` | that revision |
| A release, with the proof below | the version, `0.1.0` | that version |
| A release version without that proof: built or installed by hand, from another server, a `path:` source or a copied folder | none | nothing |
| A gem of that version for another platform or Ruby ABI, such as `pinky-tla-0.1.0-java` | none | nothing |
| A `.dev` version from a gem | none | nothing |
| A checkout with a change, a file that Git doesn't track, or libraries from two places | none | nothing |

**A release version counts only when all of these hold:**

1. **Pinky runs under Bundler,** with the app's `Gemfile.lock`: the one that Bundler reads for the `Gemfile` it was
   started with.
2. **Each Pinky library that runs is locked there at that version, for the `ruby` platform,** in a `GEM` section whose
   only remote is `https://rubygems.org/`. That is `pinky-core` and `pinky-tla`, and `pnk`, the command's gem
   (RFC 0031), when the command runs. All of
   them have the same version, as today. The line is exactly `pinky-tla (0.1.0)`: nothing after the version.
3. **The `CHECKSUMS` section has a `sha256` for each of them.**
4. **Each of them runs from the install of that gem,** whose folder is exactly `pinky-tla-0.1.0`, and the `.gem` file
   that RubyGems kept for it in its cache has that `sha256`.

Anything else gets no name, and its result never counts. **Without a `Gemfile.lock`,** for example after
`gem install pnk` and `pnk` run without Bundler, there is nothing to show, so a release never counts. The
`Next:` says to add Pinky to the app's `Gemfile`. **Without its `.gem` file in the cache,** as in an image that deletes
the cache to save space, there is nothing to compare, and the result never counts either. `bundle install` doesn't
bring the file back while the gem is installed, even with `--force`. So the `Next:` says to remove the installed gem,
its folder and its `.gemspec`, and then to run `bundle install`, which fetches the `.gem` file again. An image without
its gems' `.gem` files can't pass `--strict`.

**Where the checksum comes from.** Bundler 2.5.0 (2023-12-15) added the `CHECKSUMS` section, written only when the
setting `lockfile_checksums` is on, or by `bundle lock --add-checksums`. Since Bundler 4.0.0 (2025-12-03, [#8981](https://github.com/ruby/rubygems/pull/8981)),
the setting is on by default, for new lockfiles. Bundler takes the checksums from the source's index when it
publishes them, as rubygems.org does, and else from a `.gem` file on this machine ([`bundle lock`](https://github.com/ruby/rubygems/blob/6e815f1b96af93a5c21e39f875bf1091811da74b/lib/bundler/man/bundle-lock.1.ronn),
[`bundle config`](https://github.com/ruby/rubygems/blob/6e815f1b96af93a5c21e39f875bf1091811da74b/lib/bundler/man/bundle-config.1.ronn),
the [changelog](https://github.com/ruby/rubygems/blob/6e815f1b96af93a5c21e39f875bf1091811da74b/CHANGELOG.md), all read
on 2027-01-01). So an app on an older `Gemfile.lock` runs `bundle lock --add-checksums` once. Pinky reads the file
itself, and needs no Bundler version of its own.

**Why only the `ruby` platform.** rubygems.org can hold several gems of one version: one for each platform and Ruby
ABI, such as `pinky-tla-0.1.0.gem` beside `pinky-tla-0.1.0-java.gem`. Each would meet the other conditions, and both
would save `"pinky": "0.1.0"`. Pinky's gems are pure Ruby: none of the three gemspecs sets a `platform` or has an
extension, so `gem build` makes the gem of the `ruby` platform. RFC 0031 publishes the three gems that `rake publish`
builds from them, so a release has only that one.
So only that one counts, and any other is refused. Bundler and RubyGems show which one it is in two places, both read on
2027-01-01 at the same commit as above:
- **In `Gemfile.lock`,** a gem of the `ruby` platform is locked as `name (version)`, and any other as
  `name (version-platform)` ([`rubygems_ext.rb`](https://github.com/ruby/rubygems/blob/6e815f1b96af93a5c21e39f875bf1091811da74b/lib/bundler/rubygems_ext.rb#L539-L545)).
  The `PLATFORMS` section lists where the lockfile is used, not which gem was taken, so Pinky reads the gem's own line
  ([`Gemfile(5)`, "PLATFORMS"](https://github.com/ruby/rubygems/blob/6e815f1b96af93a5c21e39f875bf1091811da74b/lib/bundler/man/gemfile.5.ronn)).
- **In the gem's folder,** RubyGems writes `name-version` for the `ruby` platform, and adds `-platform`, or the content
  address of a gem built for one Ruby ABI, for any other ([`basic_specification.rb`](https://github.com/ruby/rubygems/blob/6e815f1b96af93a5c21e39f875bf1091811da74b/lib/rubygems/basic_specification.rb#L146-L157)).

**Why a release's version is then enough.** rubygems.org refuses to take a version a second time for the same platform
and Ruby ABI, even once it has been yanked ([`app/models/pusher.rb`](https://github.com/rubygems/rubygems.org/blob/537429e0af365728ca670e71b4ff402c5f4f17e1/app/models/pusher.rb#L150-L156),
read on 2027-01-01). So a version of the `ruby` platform from there names exactly one `.gem` file, and the checksum
shows that it is the one that runs.

**What is still trusted:** rubygems.org itself, its index and the files that it serves, and Bundler, which took each
checksum from that index. **A mirror set in Bundler's configuration is trusted the same way:** `Gemfile.lock` still
says `https://rubygems.org/`, so Pinky can't tell the two apart. A mirror that serves the same files gives the same
build, and one that serves other files with its own checksums would pass. Pinky can't check those without the network. It also trusts that what RubyGems unpacked from
the `.gem` file is what runs (Out of scope).

**This changes one paragraph of RFC 0016,** in "Checking a spec", and this pull request edits it there:
- "Without a revision that Pinky can establish, the saved result never counts" now reads: without a revision, or a
  release version from rubygems.org that Pinky can establish.
- "The version is never used instead" now holds for any version without that proof.
- The next step is to install a release from rubygems.org with Bundler, or Pinky from Git, unchanged.

**The rest of RFC 0016 stays.** A change of the `Gemfile` alone that moves Pinky's version still means that `pnk spec`
has to run again with the new one: the new version is another build.

### What this costs

- **Apps on an older `Gemfile.lock` run one command:** `bundle lock --add-checksums`. Until then, no result counts. The
  message says so.
- **Three files are read on each check:** the `.gem` file of each library, to compute its checksum.
- **A gem and a checkout of the same tag are two builds.** A result made with the gem 0.1.0 doesn't count for a checkout
  of `v0.1.0`, and the other way round, although the files are the same. `pnk spec` has to run again after such a
  switch. It is rare, and the message says what to do.
- **A maintainer who tries a release by hand** before it is pushed gets results that never count. That is on purpose.
- **A changed installed file goes unseen.** Someone who edits the unpacked gem gets a result that counts. That is the
  trust named under Out of scope.

## Contract changes

- `pnk check --strict` and `pnk diff BASE --ratchet`: a saved result made with a release from rubygems.org counts for
  that release, when `Gemfile.lock` shows where it came from — *compatible*: a result that never counted now can.
  Nothing that counted on `main` before #472 stops counting.
- The result file's `pinky` value is a Git revision, a release version or `null` — *compatible*: the format is
  provisional (RFC 0008).

## Rule changes

None. What a result says about the design doesn't change. Only the name of the build that made it does.

## Migration path

An app that installed a release with a `Gemfile.lock` that has no `CHECKSUMS` runs `bundle lock --add-checksums`. Then
it runs `pnk spec` once with that release.

## Prior art

- **Bundler's lockfile** pins a gem from a gem server by its name and version, with its checksum since 2.5.0, and a
  `git:` source by its revision.
- **#472** (merged as `8ec8459`) built the release version in `pinky-tla/lib/pinky/internal/tla/build.rb`. It checks
  only that each library's folder is named `<library>-<version>`, and that the version isn't a prerelease. That is the
  looser rule that the first review found, so it has to narrow to this one. #454 (merged as `03f9e3d`) had built the Git
  revision alone.

## Grounding

- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 21 (dependency management).** A version is a
  promise about what it names, and it is worth only as much as the system that hands it out. rubygems.org keeps that
  promise for a release, and nothing keeps it for a `.dev` version or a gem built by hand. **Departure:** the book leans
  towards pinning by content. Pinky pins a release by its version and by the checksum of its `.gem` file, and not by
  each file unpacked from it.

## Alternatives

1. **Do nothing.** No app on the released gem could pass `--strict`, and the gem would be of little use for a spec.
2. **The version alone,** as #472 built it. Declined after the first review: a gem built by hand with a release version
   would count for the real release.
3. **Trust a gem built by hand, and say so.** The first review offered it, with a `Next:` that says not to set a release
   version by hand. Declined: a rule that a person has to remember is what Pinky checks for them.
4. **Put the platform and the Ruby ABI, or the gem's checksum, into the saved name.** The second review offered it.
   Declined for now: Pinky publishes one gem per version, so that would only add a form that nothing makes. A new RFC
   can add it if Pinky ever has native code.
5. **A fingerprint of every installed file,** in place of the checksum. It would see a changed unpacked gem too. It
   costs a read of the 423 files of the three gems on each `pnk check`, against three.
6. **Write the Git revision into the gem when it is built.** Pinky would believe what the gem says of itself. A gem built
   from a revision with a local patch would then count for that revision. RFC 0016 ruled that out, and #454 and #472 kept
   it so.

## Unresolved questions

None.

## Discussion

### First round

**tickoff (lead), requested changes at `6d46a60`:**
- **Blocker:** two different builds can show the same release version. `Build.released` checks only the folder name and
  that the version isn't a prerelease. So a gem built and installed by hand, a gem from another server, and a `path:`
  source or copied folder all count as the release. **Taken:** a release counts only with proof from `Gemfile.lock`, a
  remote of `https://rubygems.org/` and a checksum that the `.gem` file in the cache has ("The rule"). Anything else is
  treated like a build with no revision. Another server is out of scope, with its reason. tickoff's other option,
  trusting such a gem and saying so, is under Alternatives.
- **A git source pinned to a tag** is fine: Bundler's checkout takes the revision path. No change needed.
- **Non-blocker:** say that every library that runs must be at that version. **Taken**, in point 2 of the rule.

### Second round

**tickoff (lead), requested changes at `5896387`:**
- **Blocker:** one version can be on rubygems.org for several platforms or Ruby ABIs, as `pusher.rb` looks a version up
  by number, platform and ABI. Two official builds would then both save `"pinky": "0.1.0"`. **Taken:** only the gem of
  the `ruby` platform counts, read from its line in `Gemfile.lock` and from its folder, and any other is refused ("Why
  only the `ruby` platform"). tickoff's other option, the platform and ABI or the checksum in the saved name, is
  Alternative 4.

### Third round

**tickoff (lead), approved at `f78e20d`,** with two non-blockers, both taken:
- **A deleted `.gem` file in the cache had no `Next:` that works.** `bundle install`, even with `--force`, leaves it
  missing while the gem is installed. The rule now says what the `Next:` names: remove the installed gem, then run
  `bundle install`.
- **A mirror set in Bundler's configuration** leaves `https://rubygems.org/` in `Gemfile.lock`. "What is still trusted"
  now says that it is trusted like rubygems.org.
