# RFC 0009: Releases protect apps: no cross-app gate

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#NN
- **Amends:** RFC 0001, RFC 0005, RFC 0007 and RFC 0008 (the cross-app gate is removed)
- **History:** draft 2026-12-24 · discussion 2026-12-24

## Summary

Pinky's CI never runs an app's repository, and a framework PR never waits for an app. Apps are protected by releases:
they pin a version, choose when to upgrade, and migrate their own code. Pinky's CI checks its libraries and its own
example apps. A weakened guarantee is caught there, listed in the changelog, and shown to each app by `pnk diff` when it
upgrades.

## Motivation

RFC 0001 made every framework PR run each app's `main`, and made a removal wait until every app had moved off the old
form. RFC 0005 turned that into a list of registered apps, with read access to their repositories. Sophie, the product
owner, rejected it on 2026-12-24:

> We don't want that! Versions and pinning a commit exist specifically for that. Apps are responsible for upgrading and
> migrate their code to newest versions.

The gate undid what a pin is for. An app that pinned a version still had to move its `main` before Pinky could move on,
and one app that couldn't move held up the framework for all the others.

## Design

The four RFCs are edited in this pull request, so each still reads as the current text. Their Discussion sections keep
the word "gate", because they record what was said at the time.

| RFC | Removed | In its place |
|---|---|---|
| 0001, Breaking changes | A removal waits for every app's `main` | It comes at least two minor releases after the deprecation, as already decided. Each app chooses when to upgrade. |
| 0001, Breaking changes | The gate detects a weakened guarantee | Pinky's CI detects it on its example apps, and `pnk diff` in each app |
| 0001, Versions and releases | A release needs every app's checks | It needs the checks of the libraries and of Pinky's example apps |
| 0005 | "The gate" section, and the name "registered app" | "Pinky's CI", and the name "example app" |
| 0007 | The gate reads guarantee levels | A comparison of two versions reads them |
| 0008 | "The gate, in principle" | `pnk diff` across a change of Pinky's version, in an app or in Pinky's CI |

**Catching a weakened guarantee** takes three steps, none of which reads an app's repository:

1. **Pinky's CI** compares the contracts of its example apps and test domains between `main` and the PR. A weakening that
   no accepted RFC lists refuses the PR.
2. **The changelog** lists every weakening under Breaking.
3. **The app** updates Pinky, runs `pnk check`, then runs `pnk diff` against the contract files it kept from before.

**A gap to name:** a weakening that no example app shows can reach a release unlisted. An app that runs `pnk
diff` on upgrade then finds it before shipping the new version, and can stay on its pin. An unlisted weakening is a bug in Pinky, and the case that
showed it joins Pinky's examples or tests.

**A second gap:** the contract file's format is provisional (RFC 0008). If a release changes it, `pnk diff` may be
unable to read the old file. It then says so and exits with code 2, and the changelog is what the app has left.

**An app that tracks `main` is protected the same way.** Bundler's lockfile records a commit, so the app moves only when
it updates.

## Contract changes

- `pnk diff`: exit code 2 also covers a contract file it can't read — an unread file must not look like "no difference".
  *Compatible*: the command isn't built yet.

## Rule changes

No rule of an app gets weaker. One promise of the process is removed: a framework change may now merge, and be released,
although it breaks some app's `main`.

## Migration path

None. The gate was never built.

## Prior art

**The first draft of RFC 0001** (`806723d`) already said "Apps pin a tag through Bundler", and set the gate beside it. The
two were in conflict from the start.

## Grounding

- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 21 (dependency management).** The ways it
  compares to manage dependencies differ in who pays for an upgrade. Living at head asks the provider to test its changes
  against its users before they ship. Pinning lets each user pay when it chooses, and the price is version skew. RFC 0001
  weighed the two, let apps pin, and then used the gate to keep most of living at head. **This RFC returns to the pinning
  model.** The chapter also warns that a version number is only an estimate of compatibility. That is why an app has
  `pnk diff` as well as a number.
- **Evans, *Domain-Driven Design*, customer/supplier teams.** **Departure:** the customers' tests no longer run in the
  supplier's build. Their needs still shape the plan, through RFCs.

## Alternatives

1. **Keep the gate** (do nothing). It would show the cost of a change before release. Rejected for Sophie's reason:
   versions and pins exist for that, and upgrading is the app's responsibility. It also needs access to private
   repositories.
2. **Run the apps' checks without blocking the PR.** Rejected: it needs the same access, and Pinky's CI would still be
   running code that belongs to the apps.

## Unresolved questions

None.

## Discussion

No comments yet.
