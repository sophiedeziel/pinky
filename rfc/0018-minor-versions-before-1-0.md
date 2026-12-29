# RFC 0018: Before 1.0, a new feature bumps the minor version

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#197
- **Amends:** RFC 0001 (which number a release bumps before 1.0, and what a changelog entry says), RFC 0008 and RFC 0009
  (Pinky's CI lets a fix correct a wrong level without an RFC)
- **History:** draft 2026-12-29 · discussion 2026-12-29 (revised after the first round of comments,
  2026-12-29, and after the second round, 2026-12-29) · accepted 2026-12-29 (merged as PR #197)

## Summary

Before 1.0, a release that adds a feature, deprecates something or breaks something bumps the minor version. Only a
fix bumps the patch. So a deprecated form can be removed after two more minor releases, even when nothing else breaks.
The price is that a new minor version no longer means "this breaks", so the changelog has to say it.

## Motivation

RFC 0001 has two rules that don't work together before 1.0 (#163):

- a breaking change bumps the minor version, and anything else the patch;
- a deprecated form is removed at least two minor releases later, and patch releases don't count.

Deprecate a form in `0.1.1`, then ship only features and fixes. Every release is `0.1.x`, so the two minor releases
never come. The removal would be the first breaking change, and it can't ship. Sophie decided on 2026-12-29 that a new
feature bumps the minor version.

## Design

**The changelog's sections decide the number, before 1.0:**

| The release has a line under | It bumps |
|---|---|
| Breaking, Deprecated or Added | the minor version |
| Fixed only | the patch |

Work that changes nothing an app can observe has no line, so it never calls for a minor version.

**A fix that corrects a wrong answer can also have a line under Breaking.** Before 1.0:

- **A fix that lowers the level Pinky reports for a rule, or makes a check that passed fail, has a line under Breaking
  as well as under Fixed,** even when the old answer was wrong. So it bumps the minor version.
- **A fix that only corrects wrong levels still ships at once,** as a plain pull request, with no RFC and no
  deprecation. RFC 0001 already says so of a fix that restores a documented guarantee. The guarantee isn't weakened,
  since it was never there. The line under Breaking is for the app, whose check may now fail.
- **Lowering a level that was right is a weakening, and needs an RFC as before,** even when the same change also
  corrects a wrong one. The author splits the change when that is possible, and the correction ships at once. When it
  can't be split, the whole change waits for the RFC, and the wrong level stays until then.
- **A new check that can fail an app that passed has a line under Breaking too,** as well as under Added. It isn't a
  fix, so it needs an RFC like any breaking change.

RFC 0008 and RFC 0009 have Pinky's CI refuse a pull request that lowers a level in an example app, unless an accepted
RFC lists it. That would make such a fix wait. So there is now one exception: for each rule whose level drops, the pull
request has a test that shows its old level was wrong, and the change has its line under Breaking. Any other drop needs
an RFC, as before. CI still reports each lower level, and whoever merges judges the tests.

**A change to a provisional format always has a changelog line, under Fixed.** RFC 0008 lets the contract file,
`--json` output and signatures change in any release, a patch included, and that stays. The line starts with
"Provisional format:" and says what to regenerate or change. It has no line under Breaking, even when a check that
compares generated files fails until they are regenerated. It is under Fixed even when it fixes nothing, so that there
is one place to look, and so that it doesn't call for a minor version.

**A deprecation never ships in a patch release,** even when the new form already exists and the release adds nothing
else. An app takes a patch for its fixes and shouldn't get a new warning with them. Semantic Versioning asks the same
from 1.0.

### A worked sequence

| Release | What it has | The old form |
|---|---|---|
| `0.1.0` | the first release | works |
| `0.1.1` | a fix | works |
| `0.2.0` | adds the new form, deprecates the old one | works, and warns |
| `0.3.0` | another feature: the first minor release after the deprecation | works, and warns |
| `0.4.0` | the second one: **the earliest removal**, a breaking change | fails, with an error that gives the `Next:` step |

RFC 0001 counts from the release that deprecated the form: "at least two minor releases after" `0.2.0` is `0.4.0`. A
fix in between, such as `0.2.1`, doesn't count.

### What it costs

- **A minor version no longer means "breaking".** `0.3.0` above breaks nothing, and `0.4.0` does. So the changelog
  entry of every minor release after the first has either a Breaking section or the line "No breaking changes", which
  covers levels and checks too. The GitHub release carries it (RFC 0001). `pnk diff` will show what changed in an
  app's contracts (#29, not built yet), but it can't see what is outside them (RFC 0009), so the changelog stays the
  full list.
- **Two minor releases can come sooner.** The window counts releases, not weeks, and features now move it. An app that
  skips releases relies on the removal's error and the Upgrading section, as before.
- **`pnk diff` reaches less far back.** It reads the contract file formats used since the previous minor release (RFC
  0008), and that release is now more recent. An app that skips one is more likely to need RFC 0009's answer: upgrade
  one minor release at a time.

### From 1.0

Nothing changes. As Semantic Versioning says, a breaking change bumps the major version, a feature or a deprecation
the minor, and a fix the patch.

**One question stays open:** which number a fix bumps when it corrects a wrong level. Its line under Breaking is only
for releases before 1.0. Kept after it, every such fix would be a major version. An RFC settles it before 1.0. Either
way, a fix that only corrects wrong levels ships at once, and CI's exception stays.

## Contract changes

None. No release exists yet, so no version number changes meaning for an app.

## Rule changes

None of Pinky's guarantees changes, and the two-minor window stays as it is. Pinky's CI gets the one exception above: a
fix may lower a level that was wrong without an RFC that lists it.

## Migration path

None. RFC 0001, RFC 0008, RFC 0009 and `docs/explanation/why-apps-pin-pinky.md` are edited in this pull request, so they
read as the current rule.

## Prior art

Nothing has been released or deprecated yet. But a fix that lowers a level has already happened: #167 (`b3eddd6`). Two
leads each ran a small module on both sides of it, with an invariant that compares a field with itself. Its level went
from `proved` to `runtime`, and its check from passing to failing. It isn't a clean case: #167 also lowered a rule whose
old level looks right, which this RFC would call a weakening.

## Grounding

- **Preston-Werner, *Semantic Versioning 2.0.0*.** Rules 6 and 7 are the ones used here: fixes alone bump the patch,
  and a feature or a deprecation bumps the minor version. **Departure:** they apply from 1.0, and rule 4 lets anything
  change before it. Pinky applies them earlier, because its apps rely on a deprecation window from the first release.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 21.** A version number only claims
  compatibility. Here it claims less than before, so what breaks is written down, and each app's own checks confirm it.
- **Hyrum's Law (same book, ch. 1).** Somebody depends on every behaviour that can be observed, a wrong `proved`
  included. That is why its correction is listed under Breaking.

## Alternatives

1. **Do nothing:** a deprecated form stays until releases that break for other reasons have opened the window. The
   minor version keeps meaning "breaking", but the old form could stay for years, and removing it would depend on
   unrelated breaks. Sophie turned it down.
2. **List the correction of a wrong level under Fixed only,** and tell apps to read those lines too. Then "No breaking
   changes" wouldn't cover the levels, which are what Pinky is for.

## Unresolved questions

None that block acceptance. Two are left for an RFC before 1.0:

- which number a fix that corrects a wrong level bumps from 1.0;
- whether `1.0.0` counts as one of the two minor releases, for a form deprecated just before it.

## Discussion

### First round

Three app leads reviewed it. All three found that the minor bump, the window and the worked sequence hold.

- **A fix that lowers a level had two possible numbers** (two leads, a blocker for both). Taken: it has a line under
  Breaking too. One of them asked for the same for a new, stricter check. Taken.
- **A patch isn't "only fixes" while some formats are provisional** (two leads, a blocker for one). Taken: such a change
  always has a line under Fixed, and the docs page names the exception.
- **RFC 0001's fourth alternative could be misread** (all three). Taken: it is reworded there, and no longer explained
  here.
- **The docs page left out deprecations** (one lead). Taken.
- **An app pinned to a commit has no changelog to read** (all three). The docs page says where to look today. An
  "Unreleased" section is for #32.
- **Does `1.0.0` count as a minor release?** (one lead). Left open, above.
- **Must `pnk diff` read formats that existed only on `main`?** (one lead). It is older than this RFC, and goes to #27.

### Second round

- **One test for each pull request could have hidden a real weakening beside a corrected level** (both leads who
  reviewed this round, not a blocker). Taken: CI's exception asks for a test for each rule whose level drops, and any
  other drop needs an RFC.
- **The RFC promised that a wrong `proved` never waits** (the author, while answering that point). That isn't true when
  the same change also lowers a level that was right. Corrected: only a fix that does nothing but correct wrong levels is
  sure to ship at once.
