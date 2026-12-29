# RFC 0018: Before 1.0, a new feature bumps the minor version

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#197
- **Amends:** RFC 0001 (which number a release bumps before 1.0, and what a changelog entry says)
- **History:** draft 2026-12-29 · discussion 2026-12-29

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

Work that changes nothing an app can observe has no line, so it never calls for a minor version. A fix that also
breaks something has a line under Breaking, so it isn't a patch. The formats that RFC 0008 calls provisional are
outside this rule, as they were: they may change in any release.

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
fix in between, such as `0.2.1`, doesn't count. RFC 0001's fourth alternative turns down "one release between
deprecation and removal", which could be read as ruling out this sequence. It means a removal one minor release later,
here in `0.3.0`.

### What it costs

- **A minor version no longer means "breaking".** `0.3.0` above breaks nothing, and `0.4.0` does. So the changelog
  entry of every minor release after the first has either a Breaking section or the line "No breaking changes". The
  GitHub release carries it (RFC 0001). `pnk diff` will show what changed in an app's contracts (#29, not built yet),
  but it can't see what is outside them (RFC 0009), so the changelog stays the full list.
- **Two minor releases can come sooner.** The window counts releases, not weeks, and features now move it. An app that
  skips releases relies on the removal's error and the Upgrading section, as before.
- **`pnk diff` reaches less far back.** It reads the contract file formats used since the previous minor release (RFC
  0008), and that release is now more recent. An app that skips one is more likely to need RFC 0009's answer: upgrade
  one minor release at a time.

### From 1.0

Nothing changes. As Semantic Versioning says, a breaking change bumps the major version, a feature or a deprecation
the minor, and a fix the patch.

## Contract changes

None. No release exists yet, so no version number changes meaning for an app.

## Rule changes

None of Pinky's guarantees changes. The two-minor window stays as it is.

## Migration path

None. RFC 0001 and `docs/explanation/why-apps-pin-pinky.md` are edited in this pull request, so both read as the
current rule.

## Prior art

None in Pinky: nothing has been released or deprecated.

## Grounding

- **Preston-Werner, *Semantic Versioning 2.0.0*.** Rules 6 and 7 are the ones used here: fixes alone bump the patch,
  and a feature or a deprecation bumps the minor version. **Departure:** they apply from 1.0, and rule 4 lets anything
  change before it. Pinky applies them earlier, because its apps rely on a deprecation window from the first release.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 21.** A version number only claims
  compatibility. Here it claims less than before, so what breaks is written down, and each app's own checks confirm
  it.

## Alternatives

1. **Do nothing:** a deprecated form stays until releases that break for other reasons have opened the window. The
   minor version keeps meaning "breaking", but the old form could stay for years, and removing it would depend on
   unrelated breaks. Sophie turned it down.

## Unresolved questions

None.

## Discussion

No comments yet.
