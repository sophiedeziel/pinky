# Why apps pin Pinky's version

Your app chooses which version of Pinky it runs, and when to change it. Pinky never upgrades an app, and never waits for
one. This page says why.

## Three ways to choose a version

An app names Pinky's repository in its `Gemfile`. It can **pin a release**, by its tag:

```ruby
git "https://github.com/sophiedeziel/pinky.git", tag: "v0.1.0" do
  gem "pinky-core"
end
```

It can **pin a commit**, with `ref:` and the commit's id in place of the tag:

```ruby
git "https://github.com/sophiedeziel/pinky.git", ref: "035200fb667cfb35bef3ca6f8d50c43cea953742" do
  gem "pinky-core"
end
```

Or it can **track `main`**, the newest code, with `branch: "main"` in place of the tag. Even then, nothing moves by
itself: Bundler writes the exact commit in `Gemfile.lock`, and the app stays on it until you update.

Pin a release if you want each upgrade described before you take it. Pin a commit if you need work that isn't released,
and want to move only on purpose. Track `main` if you want new work each time you update.

**There is no release yet.** The first will be `v0.1.0`
([#32](https://github.com/sophiedeziel/pinky/issues/32)). Until then, pin a commit or track `main`. `pnk new` writes
`branch: "main"`.

## One version for every library

Pinky is several gems: the core, the command line, and more to come. They all share one version, and one tag covers them
all.

The other choice was a version per gem. Upgrades would be smaller, but apps would run combinations that nobody had
tested. With one version, the combination you run is the one that Pinky's own checks ran on. The price is that a fix in
one gem gives them all a new version.

## Why Pinky doesn't test your app

An early plan was to run every app's checks before each change to Pinky, and refuse a change that broke one. It sounds
safer. It was dropped, because it made a circle: the apps depend on Pinky, and Pinky's changes would have waited on
them. One app that couldn't move would have held back all the others, and pinning a version would have protected nobody.

So dependencies point one way, from apps to Pinky. Pinky tests its own libraries, and will test small example apps of
its own ([#37](https://github.com/sophiedeziel/pinky/issues/37)). It never runs yours.

## Your app owns its upgrade

This gives you control, and some work. Nobody changes your app for you, and nobody else knows whether a new version
suits it. Pinky's part is to keep that work small and clear:

- **Releases say what breaks.** Before 1.0, the second number goes up for a new feature or a deprecation as well as
  for a breaking change, so going from 0.2 to 0.3 doesn't tell you whether anything breaks. The changelog does, and an
  Upgrading section gives the steps. When only the third number goes up, as from 0.2.0 to 0.2.1, the release has only
  fixes, with one exception: the formats that are still provisional can change in any release. They are the contract
  file, `--json` output and signatures. The changelog then says what to regenerate or change.
- **Removals come late.** Something deprecated in 0.2, which means it will be removed, still works in 0.3. The earliest
  release that can remove it is 0.4.
- **Between two commits, read the pull requests.** There is no changelog yet
  ([#32](https://github.com/sophiedeziel/pinky/issues/32)). If your app pins a commit, the pull requests merged since
  that commit say what changed.
- **Your own tests have the last word on behaviour.** Run them on every upgrade.

## When a guarantee gets weaker

A new version could break something quieter than a call: a rule that Pinky used to prove for every value might now only
be checked for some. Your tests would still pass. Pinky counts this as a breaking change, and lists it in the changelog.

You don't have to rely on that list. After the upgrade, run `pnk check`, then
[`pnk diff`](../reference/pnk.md#pnk-diff-base) with the commit before it. It compares what your app's rules were known to
guarantee before and after, and shows each one that got weaker. If you don't like what it shows, stay on your pin.

## Read more

- [RFC 0005](../../rfc/0005-repository-and-versions.md): one repository, one version
- [RFC 0009](../../rfc/0009-no-cross-app-gate.md): why no app can hold back a release
- [RFC 0001](../../rfc/0001-how-rfcs-work.md): what counts as breaking, and how a removal ships
- [RFC 0018](../../rfc/0018-minor-versions-before-1-0.md): which number goes up before 1.0
