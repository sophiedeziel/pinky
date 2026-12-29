# RFC 0009: Releases protect apps: no cross-app gate

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#36
- **Amends:** RFC 0001, RFC 0005, RFC 0007 and RFC 0008 (the cross-app gate is removed)
- **History:** draft 2026-12-24 · discussion 2026-12-24 (revised after the first round of comments,
  2026-12-24) · accepted 2026-12-24 (merged as PR #36) ·
  amended 2026-12-29 by RFC 0018 (a fix may correct a wrong level without an RFC)

## Summary

Pinky's CI never runs an app's repository, and a framework PR never waits for an app. Apps are protected by releases:
they pin a version, choose when to upgrade, and migrate their own code. Pinky's CI checks its libraries and its own
example apps. A weakened guarantee is caught there, listed in the changelog, and shown to each app by `pnk diff` when it
upgrades.

**The principle: dependencies point one way, from apps to Pinky.** The gate made Pinky's merges wait on apps that
themselves depend on Pinky: a cycle, which Sophie called "an example of circular dependency we want to avoid at all
costs." Nothing in Pinky's merges, releases or CI may wait on an app.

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

1. **Pinky's CI** runs its example apps and test domains, as they are on `main`, with the libraries of `main` and with
   those of the PR, and compares the contracts. A weakening that no accepted RFC lists refuses the PR, except a fix
   that corrects a wrong level (RFC 0018). A PR that changes a library can't change an existing example, so it can't
   hide its own weakening.
2. **The changelog** lists every weakening under Breaking.
3. **The app** reads the Upgrading section, updates Pinky, runs its own tests, runs `pnk check`, then runs `pnk diff`
   against the contract files it kept from before.

**Three gaps to name:**

- **A weakening that no example app shows** can reach a release unlisted. An app that runs `pnk diff` on upgrade then
  finds it before shipping the new version, and can stay on its pin. An unlisted weakening is a bug in Pinky, and the
  case that showed it joins Pinky's examples or tests.
- **What Pinky does at runtime** is mostly not in a contract: the store's promises, deciding a call again, and how a call
  is judged, beyond the order of its refusal codes. Pinky's own tests cover these, and `pnk diff` can't. So a weaker
  promise or a change there is listed under Breaking, even when no contract changes. Behaviour that Pinky doesn't promise
  is caught only by the app's own tests.
- **An upgrade that skips a minor release** may cross a change of the contract file's format. `pnk diff` reads the
  formats used since the previous minor release, and may not read an older one. It then exits with code 2, and the app
  can upgrade one minor release at a time.

**An app that tracks `main` is protected the same way.** Bundler's lockfile records a commit, so the app moves only when
it updates.

## Contract changes

- `pnk diff`: exit code 2 also covers a contract file it can't read — an unread file must not look like "no difference".
  *Compatible*: the command isn't built yet.
- `pnk diff`: reads every contract file format used since the previous minor release — it has to work across an upgrade.
  *Compatible*.

## Rule changes

No rule of an app gets weaker. One promise of the process is removed: a framework change may now merge, and be released,
although it breaks some app's `main`.

## Migration path

None. The gate was never built.

## Prior art

**The first draft of RFC 0001** (`806723d`) already said "Apps pin a tag through Bundler", and set the gate beside it. The
two were in conflict from the start.

## Grounding

- **Martin, *Clean Architecture*, the acyclic dependencies principle and the dependency rule.** RFC 0005 already
  makes dependencies point inward between Pinky's libraries. This RFC applies the same rule between Pinky and its users:
  apps depend on Pinky, and Pinky depends on no app, not even through CI. A cycle there would make every release wait on
  the slowest app to migrate.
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

### First round

All four leads accept the decision, at `a6b65a3`. chirp, tickoff and storefront approve, with nothing blocking. printfarm
approves with one change, which it marks as a blocker.

**printfarm (lead):**
- **Blocker:** a PR could hide its own weakening by editing the example that shows it. Taken: CI runs the examples of `main`
  against the PR's libraries, and a change to an existing example goes in its own PR. A PR may still add one, because a new
  example hides nothing.
- `pnk diff` can't see the store's promises, or how a call is judged. Taken as a named gap and a changelog rule.
- Keep an example that races threads and runs a flow. Taken.

**chirp (lead):**
- Behaviour outside the promise is caught only by the app's own tests. Taken.
- Report how long each example's check takes. Taken: it is where a slowdown would show before a release.

**tickoff (lead):**
- A release that changes the contract format should read the previous one, or say so and list the weakenings by hand. Taken
  as the first, which storefront asked for too. It also lets Pinky's CI compare across that change.
- Put the upgrade steps in one page of the docs. Agreed, as documentation and not in this RFC. Their order is in RFC 0008.
- Examples should cover more than one shape of app. Taken: they come from more than one domain.

**storefront (lead):**
- Name the app's own tests in the upgrade steps. Taken.

**chirp and storefront** each offered a small example app. Both are welcome after v0.1.0, each through its own issue,
written fresh for Pinky.
