# RFC 0001: How RFCs work

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#1
- **Apps affected:** storefront, chirp, tickoff (all of them: this is the process they use)
- **History:** draft 2026-12-24 · discussion 2026-12-24

## Summary

Every lasting decision about Pinky is written down as an RFC: a numbered Markdown file in `rfc/`, opened as a pull
request, discussed in that PR's comments by the apps that use Pinky, and decided by Sophie. This RFC defines what
needs one, its format and states, the comment period, how Sophie approves, how an extension built inside an app
becomes part of Pinky, and how versions, releases and breaking changes work.

## Motivation

Pinky's promise is that a rule declared once is enforced, checked and proved. Apps will build on its DSL keywords,
its contract files, its CLI output and above all its stored events. Every one of those is expensive to change once
an app depends on it. So decisions about them have to be made slowly, in writing, with the people who will live with
them, and before the code is merged.

Three apps start on Pinky at once, and each one pulls differently:
- **storefront** uses only native Pinky and pushes RFCs all the way to framework PRs;
- **chirp** builds its own extensions when Pinky says no, and argues from them;
- **tickoff** uses releases only, comments and files issues.

They need one place to propose, argue and find out what was decided and why. The prototype had no such place: its
reasons lived in specs, cards and agent memory, and some of them could only be recovered by reading conversations.
Pinky starts fresh, so its history starts here.

## Design

### Roles

| Role | Who | Does |
|---|---|---|
| **Author** | anyone: the maintainer or an app lead | writes the RFC, answers comments, revises it |
| **Maintainer** | the Pinky maintainer | numbers the RFC, keeps its Discussion section, posts the recommendation, merges |
| **Reviewers** | each app lead | comments from their app's experience, or says they have no stake |
| **Decider** | Sophie | approves, declines or postpones, on a card |

The maintainer recommends and Sophie decides. An agent never approves, and never records an approval, in Sophie's
name.

### What needs an RFC

An RFC is needed for:
- a new **public surface**: a DSL keyword, a public class or method apps call or extend, a CLI command or flag, a
  file format apps write (contract files, configuration), a new library;
- any change to a **stored format**: events, ledgers, anything persisted that a later version must still read;
- any **breaking change** (below);
- any change to **what Pinky guarantees**: what the checker explores, what the prover proves, what is enforced at
  runtime;
- a change to **this process**.

No RFC is needed for bug fixes that restore documented behaviour, internal refactors, performance work that changes
nothing observable, documentation, and tests. These are issues and plain PRs.

When in doubt, it needs one. A PR that should have been an RFC is closed with a pointer to this section.

### The file

`rfc/NNNN-short-name.md`, written from [`0000-template.md`](0000-template.md). The number is the next free one,
taken when the PR opens, and never reused, even when the RFC is declined or withdrawn.

The header records the status, author, PR, the apps affected and the history: each state with the date it was
entered. The weekly measure "time from RFC to merge" is read from this history.

The sections, in order:

1. **Summary:** one paragraph.
2. **Motivation:** the problem, named in the apps where it hurts, with their own words or code where possible. An
   RFC with no app that needs it is premature.
3. **Design:** the proposal, precise enough to implement. Every new name is listed with its meaning, since a name in
   Pinky is a word of its ubiquitous language.
4. **Contract changes:** every change to the public surface, one line each, marked *breaking* or *compatible*, with
   the reason. Written as `` `<subject>`: <change> — <why> ``. RFC 0003 will define the exact surfaces and the line
   format a tool checks against; until then the lines are written by hand.
5. **Rule changes:** any guarantee of Pinky's itself that is removed, weakened or added.
6. **Migration path:** what each app does to adopt it, and what a codemod does for them. "None" is a valid answer
   for a compatible change.
7. **Prior art:** the extension an app built for it, the prototype's design and incidents
   (`pinky-shop-sample`, cited by file and commit, never copied), and other systems.
8. **Grounding:** the books of the engineering canon it draws on, by author and chapter or pattern, and where it
   departs from them and why.
9. **Alternatives:** at least one, including doing nothing.
10. **Unresolved questions:** what the discussion must settle before approval, and what is deliberately left for
    later.
11. **Discussion:** the maintainer's summary of the PR comments, kept current: each point raised, by whom, and how
    the RFC answered it. Readers should never need the comment thread to know why the RFC says what it says.

### States

```mermaid
stateDiagram-v2
  [*] --> draft
  draft --> discussion: ready for review
  discussion --> final_comment: maintainer posts recommendation
  final_comment --> discussion: a new objection changes the RFC
  final_comment --> approved: Sophie's card
  final_comment --> declined: Sophie's card
  final_comment --> postponed: Sophie's card
  approved --> implemented: framework PR merged
  implemented --> released: tag
  draft --> withdrawn
  discussion --> withdrawn
  postponed --> discussion: reopened
  released --> [*]
```

- **draft:** the PR is open as a GitHub draft. The author is still writing; comments are welcome but not expected.
- **discussion:** the PR is ready for review, and the maintainer asks every app lead to comment. The author revises
  the RFC in place; the maintainer keeps the Discussion section current.
- **final comment:** the maintainer posts a recommendation (approve, decline or postpone, with the reasons and the
  numbered decisions still open) as a PR comment, and the period below starts.
- **approved, declined, postponed:** Sophie's disposition. In all three cases the RFC is merged into `rfc/` with
  its status, so the reasoning behind a "no" stays in the repository as well as the reasoning behind a "yes".
- **withdrawn:** the author drops it before a disposition. The PR is closed unmerged; the number stays taken.
- **implemented:** the framework PR that builds it is merged and links back to it. A large RFC may be implemented in
  several PRs; the RFC lists them, and is implemented when the last one merges.
- **released:** the first tag that contains the implementation.

An approved RFC changes only through a new RFC that amends or supersedes it, named in both headers. Small
corrections that change no decision (a typo, a broken link) are plain PRs.

### The comment period

Agents don't wait for a calendar, so the period ends on a condition, with a time limit behind it:

- **Discussion** ends when every app lead has commented or said they have no stake, and at least 24 hours have
  passed since it opened. After 7 days it ends anyway, and the leads who stayed silent are recorded as silent.
- **Final comment** lasts 24 hours. A comment in that time that raises something new sends the RFC back to
  discussion; one that repeats a point already answered does not.
- **Sophie can shorten or extend** either period on any RFC, for example to fast-track a security fix.

New app projects join the reviewers from their first RFC; they never hold up one already in final comment.

### How Sophie approves

1. When the final comment period ends, the maintainer sends Sophie a card: the RFC's summary, the PR link, the
   recommendation, each open decision with its options and the maintainer's pick, and the leads' positions in one
   line each.
2. Sophie answers on the card. Her answer is the decision; nothing else is.
3. The maintainer records it in the RFC (status, the date in its history, and `Decided on card <n>`), posts her
   answer as a PR comment, and merges the PR with the card number in the merge commit message.

Until tooling exists, the record is the merge commit and the header. A later RFC may add a CI check that refuses an
RFC marked approved without a card reference, as the prototype's spec approvals did.

### From an app's extension to native Pinky

Apps will meet gaps before Pinky fills them. The rules for that:

- **Extensions use public extension points only.** An app extends Pinky through documented hooks and its own
  namespace, never by reopening Pinky's classes or depending on internals. When an extension needs a hook that
  doesn't exist, the hook is the RFC.
- **The extension is evidence, not a design.** An RFC that adds the native form cites the extension under Prior
  art: what it does, what it taught, where it hurt. The native design serves every app, so it may differ from the
  extension, and it often will.
- **The framework ships the way across.** The implementing PR includes the Migration path: a guide for each known
  extension, and a codemod when the change is mechanical.
- **The app chooses when to migrate.** The native form ships compatibly beside any extension that uses public
  extension points. The app removes its extension when it is ready, and the weekly report counts it as migrated
  then.

### Versions and releases

- **One version for every library in the monorepo**, tagged `vX.Y.Z` on `main`. Apps pin a tag through Bundler.
- **Semantic versioning.** Before 1.0, a breaking change bumps the minor version (0.y.0) and anything else the
  patch. From 1.0, a breaking change bumps the major version, and there should be very few.
- **A release is a tag on a green `main`**: every library's checks and every app's checks and proofs, as the CI
  gate runs them. The maintainer tags when there is something worth releasing; there is no fixed cadence.
- **`CHANGELOG.md`** lists each release under Breaking, Deprecated, Added and Fixed. Each line links its RFC or PR.
  A release with a breaking change has an **Upgrading** section: the steps, in order, with the codemod to run.
- **Announcing:** the GitHub release carries the changelog section, and the maintainer messages every app's
  @ultimate with the tag and, for a breaking release, the Upgrading section.

### Breaking changes

**What counts as breaking.** Anything an app can observe, unless the documented contract says it may change. With
enough users, every observable behaviour is depended on by someone, so the public surface is kept small and named
explicitly. RFC 0003 writes the precise list. Until then: the public surface above, the stored formats, refusal
codes, `--json` output and exit codes are all covered. Human-readable messages and anything under an internal
namespace are not.

**How one ships.** In three steps, each of them its own PR:

1. **Announce.** The approved RFC lists the change under Contract changes, with its Migration path.
2. **Expand.** The new form ships beside the old one, compatibly. The old one is marked deprecated: in development
   and test it warns once per process, with a `Next:` line saying what to change. The release notes say so.
3. **Contract.** The old form is removed in a later minor release (a later major after 1.0), no earlier than one
   release after the deprecation.

**The CI gate makes this order a rule.** Every framework PR runs each app's `main` against the PR's code, and can't
merge while any app fails. So the removal can only merge once every app has moved off the old form. If an app can't
move, the removal waits. That is deliberate: it surfaces the cost of a breaking change before anyone pays it. Sophie
can grant an exception for a single PR on a card, and the exception is recorded in that PR.

**Stored data never breaks silently.** A change to a stored format ships with the migration that rewrites or upcasts
existing data. Stored history must keep reading after an upgrade, without the app writing code for it.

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
  change with its reason. This RFC keeps the idea (breaking changes are listed in an approved document first) and
  the line shape. The precise surfaces and the tooling are RFC 0003's.
- **The prototype's spec approvals** (`docs/design/approvals/*.yml`, `pinky-cli` `specs --approve --item`): each
  approval recorded the content hash, who approved and the inbox item. After an agent recorded an approval in
  Sophie's name (card 1362), approving from an agent session was made to require the item that approved it. That
  incident is why this RFC says that Sophie's card is the only approval, and why the record names the card.
- **The prototype's history** was spread across specs, cards and conversations. Several design docs open with
  "Decisions already made by the user" lists that point to card numbers. This RFC's Discussion section and merged
  declines are the answer to that.

## Grounding

- **Evans, *Domain-Driven Design*, Customer/Supplier development teams (context map).** Pinky is the upstream
  supplier and each app a downstream customer: the customers' needs shape the plan (the Motivation section names
  them), and the downstream team's automated acceptance tests run as part of the upstream build. The cross-app CI
  gate is exactly that. *Published language*: the RFCs, the contract files and the changelog are the shared language
  between the contexts.
- **Evans, *Domain-Driven Design*, ubiquitous language.** Every new name goes through an RFC, listed with its
  meaning, because a word in the DSL becomes a word in every app.
- **Evans, *Domain-Driven Design*, anticorruption layer.** An app's extension sits on its side of the boundary,
  through public extension points, so that the framework's model never bends toward one app.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 1 and ch. 15 (deprecation), ch. 21
  (dependency management).** Hyrum's Law is the definition of breaking above; deprecation is a process, with a
  warning that says what to do; version skew between dependants is a cost to keep small. **Departure:** the book
  argues for living at head. Pinky's apps pin tags instead (Sophie's decision), because the migrator and consumer
  roles only mean something if apps choose when to upgrade. The CI gate gives the framework most of what living at
  head gives: it sees every app's `main` on every PR.
- **Ousterhout, *A Philosophy of Software Design*, strategic programming.** The RFC is where time is spent on a
  design before it compounds. The rule "when in doubt, it needs one" leans strategic on purpose.
- **Fowler, *Refactoring* (small behaviour-preserving steps).** Expand, then contract: a breaking change becomes a
  series of compatible steps, each one releasable, with a codemod where possible.
- **Kleppmann, *Designing Data-Intensive Applications*, ch. 4 (encoding and evolution).** Stored data needs
  backward and forward compatibility across versions, which is why a stored format change always needs an RFC and
  always ships with its migration.

## Alternatives

1. **No RFCs: decide in issues and messages.** Faster at first. But messages between projects are one-way and
   private, and the prototype showed that reasons kept outside the repository are lost or slow to recover.
2. **Approve by GitHub review instead of a card.** Sophie would approve the PR on GitHub. It keeps everything in one
   place, but the cards are where she already decides, with the options and picks laid out. The PR comment quoting
   her answer keeps GitHub complete.
3. **Close declined RFCs unmerged.** The common practice elsewhere. It leaves `rfc/` showing only what was
   accepted, and the reasons for a "no" live in a closed PR. Merging them keeps "why not" next to "why".
4. **Fixed calendar comment periods** (for example 10 days). Agents comment within minutes or not at all, so a long
   fixed period only adds delay. The condition (every lead has spoken) carries the weight, and the 7-day limit stops
   a silent lead from blocking.

## Unresolved questions

To settle in this discussion:
1. **Merging declined RFCs:** merge them with their status (proposed), or close them unmerged?
2. **Comment period:** are 24 hours minimum and 7 days maximum for discussion, and 24 hours for final comment,
   right?
3. **Deprecation window:** one release between deprecation and removal, or two?
4. **Who may open an RFC:** any app lead (proposed), or only through the maintainer?

Left for later RFCs:
- RFC 0002: the repository layout, how the libraries are versioned together, and the cross-app CI gate itself.
- RFC 0003: the precise public surface, the contract change lines and the tool that checks them.
- A CI check on RFC approvals, once there is tooling to hang it on.

## Discussion

Open. The maintainer keeps this section current as comments arrive.
