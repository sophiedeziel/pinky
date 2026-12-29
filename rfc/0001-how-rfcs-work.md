# RFC 0001: How RFCs work

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#1
- **History:** draft 2026-12-24 · discussion 2026-12-24 (revised after the first round of comments,
  2026-12-24, and after the second round, 2026-12-24) · accepted 2026-12-24 (merged in da0e662, PR #1) ·
  amended 2026-12-24 by RFC 0008 (two formats are provisional in v0.1.0) ·
  amended 2026-12-24 by RFC 0009 (no cross-app gate) ·
  amended 2026-12-25 by RFC 0015 (the established names) ·
  amended 2026-12-29 by RFC 0018 (before 1.0, a new feature bumps the minor version) ·
  amended 2026-12-29 by RFC 0026 (the Scope section)

## Summary

Every lasting decision about Pinky is written down as an RFC: a numbered Markdown file in `rfc/`, opened as a pull
request, discussed in that PR's comments by the people building apps on Pinky, and decided by Sophie, who accepts an
RFC by merging its PR. This RFC defines what needs one, its format and states, how comments work, how an RFC is
decided and implemented, and how versions, releases and breaking changes work.

## Motivation

Pinky's promise is that a rule declared once is enforced, checked and proved. Apps built on Pinky will depend on its
DSL keywords, its contract files, its CLI output and above all its stored events. Every one of those is expensive to
change once an app depends on it. So decisions about them have to be made slowly, in writing, with the people who
will live with them, and before the code is merged.

We don't know yet which apps will be built on Pinky or how they will use it. Some will track `main`, some will pin a
release and upgrade when they choose, some will ask for new features and some will only report problems. Whatever
they are, they need one place to propose, argue and find out what was decided and why. The prototype had no such
place: its reasons lived in specs, inbox items and agent memory, and some of them could only be recovered by reading
conversations. Pinky starts fresh, so its history starts here.

## Design

### Roles

| Role | Who | Does |
|---|---|---|
| **Author** | the maintainer or any app lead | writes the RFC, answers comments, revises it |
| **Maintainer** | the Pinky maintainer | numbers the RFC, asks every app lead to review it, keeps its Discussion section current |
| **Reviewers** | each app lead | comments from their app's experience, or says they have no stake |
| **Decider** | Sophie | requests changes on GitHub, accepts by merging the PR, or declines by closing it |

Only Sophie merges an RFC's PR. An agent never approves or merges an RFC in her name.

### What needs an RFC

An RFC is needed for:
- a new part of the **public API**: a DSL keyword, a public class or method apps call or extend, a CLI command or flag, a
  file format apps write (contract files, configuration), a new library;
- any change to a **stored format**: events, ledgers, anything persisted that a later version must still read;
- any **breaking change** (below);
- any change to **what Pinky guarantees**: what the checker explores, what the prover proves, what is enforced at
  runtime;
- a change to **this process**.

No RFC is needed for internal refactors, performance work that changes nothing observable, documentation, tests, and
bug fixes that restore documented behaviour. These are issues and plain PRs. A fix that restores a documented
guarantee ships the same way, but it still goes through Pinky's CI and gets a line under Fixed in the changelog,
because an app may have come to depend on the bug. Before 1.0, when it lowers a level that was wrong or makes a check
that passed fail, it has a line under Breaking too, and it still needs no RFC and no deprecation, unless it
also lowers a level that was right (RFC 0018).

When in doubt, it needs one. A PR that should have been an RFC is closed with a pointer to this section.

### The file

`rfc/NNNN-short-name.md`, written from [`0000-template.md`](0000-template.md). The number is the next free one,
taken when the PR opens, and never reused, even when the RFC is declined or withdrawn.

The header records the status, author, PR and history: each state with the date it was entered.

The sections, in order:

1. **Summary:** one paragraph.
2. **Motivation:** the problem, named in the apps where it hurts, with their own words or code where possible. An
   RFC with no app that needs it is premature.
3. **Scope:** three short lists. *In scope* is what this RFC decides. *Out of scope* is what it could reasonably cover and
   doesn't, each with its reason; it promises nothing. *Follow up* is what we mean to do later, each with its issue
   before the RFC is accepted. "None" is a valid answer for the last two (RFC 0026).
4. **Design:** the proposal, precise enough to implement. Every new name is listed with its meaning, since a name in
   Pinky is a word of its ubiquitous language. The author checks for an established term first, and cites it. A word is
   coined only when none fits, and the RFC says why (RFC 0015).
5. **Contract changes:** every change to the public API, one line each, marked *breaking* or *compatible*, with
   the reason. Written as `` `<subject>`: <change> — <why> ``. Until a tool checks them, the lines are written by
   hand.
6. **Rule changes:** any guarantee of Pinky's itself that is removed, weakened or added.
7. **Migration path:** what each app does to adopt it, and what a codemod (a script that edits the app's code for
   it) does for them. "None" is a valid answer for a compatible change.
8. **Trial** (optional): an app tried the RFC on a branch, with a link and what broke or was awkward.
9. **Prior art:** an extension an app built for it, the prototype's design and incidents (`pinky-shop-sample`, cited
   by file and commit, never copied), and other systems. Good evidence is something a reader can check: code linked
   at a commit; a measurement anyone can reproduce, with its scale stated; and, for a guarantee, which rules are
   proved, which are only searched by the checker and which are only checked at runtime.
10. **Grounding:** the books of the engineering canon it draws on, by author and chapter or pattern, and where it
    departs from them and why.
11. **Alternatives:** at least one, including doing nothing.
12. **Unresolved questions:** what the discussion must settle before the RFC is accepted.
13. **Discussion:** the maintainer's summary of the PR comments, kept current: each point raised, by whom, and how
    the RFC answered it. Readers should never need the comment thread to know why the RFC says what it says.

### States

```mermaid
stateDiagram-v2
  [*] --> draft
  draft --> discussion: ready for review
  discussion --> discussion: comments, revisions
  discussion --> accepted: Sophie merges the PR
  discussion --> declined: Sophie closes the PR
  draft --> withdrawn
  discussion --> withdrawn
  accepted --> implemented: last implementing PR merged
  implemented --> released: tag
  released --> [*]
```

- **draft:** the PR is open as a GitHub draft. The author is still writing; comments are welcome but not expected.
- **discussion:** the PR is ready for review, and the maintainer asks every app lead to comment. There are as many
  rounds of comments as needed, in any order. The author revises the RFC in place; the maintainer keeps the
  Discussion section current.
- **accepted:** Sophie merged the PR. The merge records the exact commit she accepted.
- **declined:** Sophie closed the PR unmerged. The reasons stay in the PR; the number stays taken.
- **withdrawn:** the author dropped it before a decision. The PR is closed unmerged; the number stays taken.
- **implemented:** the work it describes is merged. It may take many PRs over many steps; the RFC lists them, and is
  implemented when the last one merges.
- **released:** the first tag that contains the whole implementation.

The index, [`rfc/README.md`](README.md), lists declined and withdrawn RFCs too, one row each, with a link to the closed
PR, so a "no" can be found in `rfc/` as easily as a "yes". The maintainer adds the row with a plain PR; the RFC's file
itself is not merged.

After a merge, the maintainer updates the header (status and the date in its history) with a plain PR, and again as
the RFC becomes implemented and released.

An accepted RFC changes only through a new RFC that amends or supersedes it, named in both headers. Small
corrections that change no decision (a typo, a broken link, the header updates above) are plain PRs.

### Commenting

There is no time limit on a discussion, and no fixed number of rounds. Sophie alone decides what merges. To keep
the rounds few, reviewers:

- give the best feedback they can in each comment, rather than a little at a time;
- say clearly which of their points they don't consider blockers;
- mark a comment as their final one when they are reasonably satisfied with the state of the RFC.

Authors, for their part, don't push to a PR under review without saying so in a comment.

### Deciding

Sophie reads the RFC and its comments on GitHub. She asks for changes there, accepts by merging the PR when she is
satisfied with how the comments were addressed, or declines by closing it unmerged. Her merge or her close is the
decision; nothing else is.

### Implementing

Any contributor, the RFC's author included, may open the PRs that implement an accepted RFC. Each links back to the
RFC and passes the same CI as every other framework PR.

### Versions and releases

- **One version for every library in the monorepo**, tagged `vX.Y.Z` on `main`. An app built on Pinky either pins a
  released tag through Bundler or tracks `main`.
- **Semantic versioning.** Before 1.0, a breaking change, a new feature or a deprecation bumps the minor version
  (0.y.0), and only a fix bumps the patch (RFC 0018). From 1.0, a breaking change bumps the major version, and there
  should be very few.
- **A release is a tag on a green `main`**: every library's checks pass, and so do the checks and proofs of Pinky's own
  example apps. The maintainer tags when there is something worth releasing; there is no fixed cadence.
- **`CHANGELOG.md`** lists each release under Breaking, Deprecated, Added and Fixed. Each line links its RFC or PR.
  Every weakened guarantee is listed under Breaking. So is a weaker promise of the store, or a change to how a call is
  judged or decided again, even when no contract changes. Before 1.0, a minor release after the first that breaks
  nothing says "No breaking changes". A change to a provisional format (RFC 0008) always has a line under Fixed that
  says what to regenerate or change (RFC 0018). A release with a breaking change has an **Upgrading** section:
  the steps, in order, with the codemod to run. It covers every removal since the oldest version that still had the old
  form, so upgrading across several releases at once is one page to read.
- **Announcing:** the GitHub release carries the changelog section, and the maintainer tells the lead of every app
  built on Pinky, with the Upgrading section for a breaking release.

### Breaking changes

**What counts as breaking.** Anything an app can observe, unless the documented contract says it may change. With
enough users, every observable behaviour is depended on by someone, so the public API is kept small and named
explicitly: the public API above, the stored formats, refusal codes, `--json` output and exit codes are all
covered. Human-readable messages and anything under an internal namespace are not. An app that depends on Pinky's
internals, or reopens its classes, gets no compatibility promise: a change may break it, and that risk is the app's.

**Weakened guarantees are breaking.** Any change by Pinky that removes or weakens a guarantee is a breaking change
and is listed in the RFC, for example a rule that moves from proved to only searched, or to only checked at runtime.
An app that lowers one of its own rules on purpose is making the app's choice, and needs no RFC.

**A program must be able to detect a weakened guarantee, so that it doesn't depend on a reviewer noticing it.** Pinky
makes the level of each rule's guarantee (proved, searched, or checked only at runtime) observable. It is compared in two
places:

- **On Pinky's side,** CI checks Pinky's own example apps and test domains on every framework PR, and compares their
  levels with those on `main`. The PR can't change those apps to hide a weakening (RFC 0005).
- **On the app's side,** `pnk diff` compares the app's contract files after an upgrade with the ones it kept from before
  (RFC 0008).

An app that lowers its own rule records that choice in its own code, which tells it apart from a lowering Pinky caused.

**How one ships.** In three steps, each of them its own PR:

1. **Announce.** The accepted RFC lists the change under Contract changes, with its Migration path.
2. **Deprecate.** The new form ships beside the old one, compatibly. The old one is marked deprecated: in
   development and test it warns once per process, with a `Next:` line saying what to change. The release notes
   say so. A patch release never deprecates anything (RFC 0018).
3. **Remove.** The old form is removed at least two minor releases after the one that deprecated it; patch
   releases don't count. Before 1.0 the removal ships in a minor release, from 1.0 in a major one. Using a removed
   form fails with a clear error that names the version that removed it and gives the `Next:` step.

**Each app chooses when to upgrade.** A removal waits for its two minor releases, and not for any app. Until an app
upgrades, its pinned version keeps working as it did. When it does upgrade, the Upgrading section and the error of the
removed form carry it across. Migrating its code is the app's work, and making that work small and clear is Pinky's.

**Stored data never breaks silently.** A change to a stored format ships with its migration: it rewrites existing
data, or upcasts it (converts old records to the new shape when they are read). Stored history must keep reading
after an upgrade, without the app writing code for it, and the migrated history must still satisfy every invariant
the app declares. An RFC that changes a stored format says how the migrated history is shown to satisfy those invariants,
or states plainly that it isn't yet.

## Contract changes

None. This RFC defines the process; it adds no code.

## Rule changes

None.

## Migration path

None: there is no code and no app yet.

## Prior art

- **The prototype's contract change gate** (`pinky-shop-sample`, `docs/design/contract-changes.md`, built
  2026-12-23): it defined breaking against compatible for operations, flows, routes, tools, pages and events, and
  refused a breaking change unless an approved spec listed it in a `## Contract changes` section, one line per
  change with its reason. This RFC keeps the idea (breaking changes are listed in an accepted document first) and
  the line shape.
- **The prototype's spec approvals** (`docs/design/approvals/*.yml`, `pinky-cli` `specs --approve --item`): each
  approval recorded the content hash and who approved. After an agent once recorded an approval in Sophie's name,
  approving from an agent session was made to require Sophie's own answer. That incident is why this RFC says only
  Sophie merges an RFC, and an agent never approves in her name.
- **The prototype's history** was spread across specs, inbox items and conversations. Several design docs open with
  "Decisions already made by the user" lists that point elsewhere for their reasons. This RFC's Discussion section
  is the answer to that.

## Grounding

- **Evans, *Domain-Driven Design*, Customer/Supplier development teams (context map).** Pinky is the upstream
  supplier and each app a downstream customer: the customers' needs shape the plan (an RFC's Motivation names
  them). **Departure:** in Evans's pattern, the downstream teams' acceptance tests run in the upstream build. Here each
  app runs its own, when it upgrades (RFC 0009). *Published language*: the RFCs, the contract files and the changelog are
  the shared language between the contexts.
- **Evans, *Domain-Driven Design*, ubiquitous language.** Every new name goes through an RFC, listed with its
  meaning, because a word in the DSL becomes a word in every app. It is also why the breaking-change steps are
  called Deprecate and Remove rather than the usual expand and contract: in Pinky, "contract" already means
  something.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 1 and ch. 15 (deprecation), ch. 21
  (dependency management).** Hyrum's Law ("with enough users, every observable behaviour is depended on by
  someone") is the definition of breaking above; deprecation is a process, with a warning that says what to do;
  version skew between dependants is a cost to keep small. **Departure:** the book argues for living at head.
  Pinky lets each app choose between tracking `main` and pinning a released tag, because some apps need to choose
  when to upgrade. So Pinky doesn't see what a change does to an app before it is released (RFC 0009). The Upgrading
  section covering every removal since the old form existed is the price of letting apps skip releases.
- **Ousterhout, *A Philosophy of Software Design*, strategic programming.** The RFC is where time is spent on a
  design before it compounds. The rule "when in doubt, it needs one" leans strategic on purpose.
- **Fowler, *Refactoring* (small behaviour-preserving steps), and the parallel change (expand/contract) pattern.**
  Announce, deprecate, remove: a breaking change becomes a series of compatible steps, each one releasable, with a
  codemod where possible.
- **Kleppmann, *Designing Data-Intensive Applications*, ch. 4 (encoding and evolution).** Stored data needs
  backward and forward compatibility across versions, which is why a stored format change always needs an RFC and
  always ships with its migration. **Addition:** Kleppmann's concern is that old data stays readable; Pinky also
  requires that it stays valid, since every invariant an app declares must still hold over its migrated history.
- **The maintainer's first value, integrity of the promise.** What Pinky says it proves, it proves: a guarantee is never
  weakened quietly, and a gap is always named. That is why a program, and not a reviewer's attention, has to catch
  a weakened guarantee, and why an RFC says so when a migration isn't yet shown to keep an app's invariants.

## Alternatives

1. **No RFCs: decide in issues and messages.** Faster at first. But messages between projects are one-way and
   private, and the prototype showed that reasons kept outside the repository are lost or slow to recover.
2. **Merge declined RFCs into `rfc/`** with their status, so the reasons for a "no" sit next to the "yes". Declined:
   `rfc/` holds the text of what Pinky decided to do, and a declined RFC's reasons stay in its closed PR, linked from
   the index.
3. **Fixed comment periods** (for example a minimum and a maximum number of days per state). Declined: a deadline
   doesn't make feedback better. Sophie merges when she is satisfied that the comments are addressed, and reviewers
   help by marking their final comment.
4. **Removal in the first minor release after the deprecation.** Faster for the framework, but an app that pins a tag
   and skips a release could miss the warning entirely. Two minor releases, with the removal error and the Upgrading
   section, make that rare and tell the app what to do when it happens.

## Unresolved questions

None. The four questions of the first draft were decided by Sophie and are now part of the Design: declined RFCs
are closed unmerged; comments have no time bound; the deprecation window is two minor releases; any app lead may
open an RFC.

## Discussion

### First round

The first round of comments came from the four app leads and from Sophie's review.

**Sophie's review** (binding):
- Name no apps in the process: we don't know how the ecosystem will evolve. The RFC now speaks of apps built on
  Pinky in general, and the "Apps affected" header field is gone from the RFC and the template.
- Approval is Sophie merging the PR; she requests changes directly on GitHub. The separate approval step and the
  planned CI check on approvals are gone.
- Implementation may take many PRs over many steps (States).
- Comments take as many rounds as needed, in any order, with no time limit. The comment periods and the final
  comment state are gone. Sophie's guidance to reviewers is in Commenting.
- The section on moving an app's extension into native Pinky is removed: it dictated too much about what apps do.
- Only accepted RFCs may be referenced, so the list of later RFCs and every pointer to them are gone.
- Decided: declined RFCs are closed unmerged; no time bound on comments; the deprecation window is two minor
  releases, and patch releases don't count; any app lead may open an RFC. The postponed state is gone too.

**tickoff (lead):**
- Wanted declined RFCs merged, so a "no" is easy to find. Sophie decided to close them unmerged (Alternatives 2).
- An app that skips releases would never see a deprecation warning. Taken: a removed form fails with an error naming
  the version that removed it and the `Next:` step, and Upgrading covers every removal since the old form existed.
- Wording: "Expand / Contract" read as Pinky's contracts, "upcast", "codemod" and "Hyrum's Law" needed explaining.
  All taken: the steps are now Announce, Deprecate, Remove; upcast and codemod are defined on first use; Hyrum's Law
  is named in Grounding only.
- Asked where the list of reliable refusal codes lives. Answered in Breaking changes; no later RFC is named.
- Dates, time zones and recurrence as a future stored format: noted for that app's own issue; out of scope here.

**printfarm (lead):**
- The approval could land on a revision Sophie never read. Answered by the new process: Sophie merges the exact
  head she reviewed, and the merge records that commit.
- Any weakened guarantee should be breaking. Taken as a principle (Breaking changes). How the output reports rule
  status is left to the RFC that defines it.
- Some apps track `main`. Taken in general terms: an app may pin a released tag or track `main`. The optional Trial
  section is taken into the template.
- Stored-data migrations must keep the app's invariants true. Taken as a principle; no tooling is named.
- A fix that restores a documented guarantee needs no RFC but goes through the CI gate with a Fixed line. Taken.
- Proposed a one-release window with an exception for guarantees apps' proofs depend on. Sophie decided on two
  minor releases.

**storefront (lead):**
- Proposed the removal error and the cumulative Upgrading section for skipped releases. Taken.
- Who builds an accepted RFC. Taken: any contributor, the author included, under the same CI gate.
- Migrated history must satisfy every invariant the app declares. Taken.
- The wording notes. Taken, as above.

**chirp (lead):**
- A short path for RFCs that only add a hook. Left out: there are no time bounds to shorten now, and the section on
  extensions is removed.
- Evidence needs a shape. Taken as a note on good evidence under Prior art (code at a commit, a reproducible
  measurement with its scale, which rules are proved, searched or runtime-only). Supported the Trial section.
- An app may lower its own rule on purpose without an RFC; only Pinky weakening a guarantee is breaking. Taken.
- Checker, prover and latency budgets in an app's checks are caught by the CI gate as designed. No change needed.

### Second round

All four leads approve the RFC as revised at `8b19748`, name no blocker, and mark their comment as their final one.

**tickoff (lead):** approves, with two small changes.
- A "no" still needs to be findable in `rfc/`. Taken: the index lists declined and withdrawn RFCs, each with a link to
  its closed PR (States). chirp asked for the same link.
- What does the gate run for an app that pins a tag? Answered in Breaking changes: the app's `main`, with the PR's code
  in place of the pin. So an app that pins does have to move off the old form before the removal can merge.
- Breaking changes says refusal codes are covered, but not where to find the list. True: the first round's answer
  was incomplete. There is no list until there is code.

**chirp (lead):** approves as is.
- An app that reopens Pinky's classes or depends on internals should be told what it risks. Taken as one sentence
  (Breaking changes).
- Accepts that the hook-only path was left out, and the window of two minor releases.

**storefront (lead):** approves, with one small change.
- An RFC should say how a migrated history is checked against the app's invariants, or that it isn't. Taken (Breaking
  changes, stored data).

**printfarm (lead):** approves, with two small changes.
- A weakening nobody lists stays invisible while every check is green. Taken as a principle (Breaking changes): each
  rule's level of guarantee is observable, and the gate compares it with `main`. The format is left open.
- The merge should pin the head that was reviewed, since a push during the review could be merged unread. Declined: this
  RFC doesn't prescribe how Sophie merges. She reviews on GitHub and decides what she merges, and the merge records the
  exact commit accepted. Authors are asked not to push during a review without saying so (Commenting). This lowers the
  risk but doesn't remove it.
