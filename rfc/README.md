# RFCs

Every lasting decision about Pinky is an RFC: one file per proposal, `NNNN-short-name.md`, opened as a pull request,
discussed in its comments and accepted when the product owner merges it. [RFC 0001](0001-how-rfcs-work.md) defines the process.
Start a new one from [`0000-template.md`](0000-template.md).

The index also lists declined and withdrawn RFCs, one row each, with a link to the closed PR that holds the reasons.

| RFC | Title | Status |
|---|---|---|
| [0001](0001-how-rfcs-work.md) | How RFCs work | accepted |
| [0004](0004-domain-model.md) | The domain model | accepted |
| [0005](0005-repository-and-versions.md) | Repository and versions | accepted |
| [0006](0006-the-store.md) | The store | accepted |
| [0007](0007-verification.md) | Verification | accepted |
| [0008](0008-public-surface.md) | The public API | accepted |
| [0009](0009-no-cross-app-gate.md) | Releases protect apps: no cross-app gate | accepted |
| [0010](0010-types.md) | Types | accepted |
| [0011](0011-how-pnk-finds-an-app.md) | How `pnk` finds an app | accepted |
| [0012](0012-search-bounds.md) | Search bounds an app can set | accepted |
| [0013](0013-how-an-apps-files-are-laid-out.md) | How an app's files are laid out | accepted |
| [0014](0014-a-pinky-module-outside-app.md) | A Pinky module outside `app/` | accepted |
| [0015](0015-use-the-established-names.md) | Use the established names | accepted |
| [0016](0016-plan-with-the-spec.md) | The spec comes first: requirements, behaviour, conformance | accepted |
| [0017](0017-search-limit-values.md) | An app can search a field's limits only | accepted |
| [0018](0018-minor-versions-before-1-0.md) | Before 1.0, a new feature bumps the minor version | accepted |
| [0019](0019-where-a-flows-values-come-from.md) | A flow's contract says where each value comes from | accepted |
| [0020](0020-what-a-caller-passes.md) | A module says what a caller passes | accepted |
| [0021](0021-pnk-help-and-shared-constants.md) | `pnk help`, and a shared constant left in one class's file | accepted |
| [0022](0022-what-a-contract-file-holds.md) | Which constants a contract file records, and where the files go | accepted |
| [0023](0023-inputs-tried-per-call.md) | A call with too many inputs is tried in part | accepted |
| [0024](0024-when-a-new-order-of-parts-breaks.md) | A new order of a flow's parts is breaking when two of their refusals change places | accepted |
| [0025](0025-deprecated-by.md) | Renaming an input or an operation without breaking its callers | accepted |
| [0026](0026-scope-section.md) | An RFC says what is in scope, out of scope and to follow up | accepted |
| [0029](0029-check-without-the-search.md) | A faster check while you work, without the search | accepted |
| [0030](0030-fairness-a-spec-may-assume.md) | Fairness is only about a step that `Next` has | accepted |
| [0031](0031-pinky-on-rubygems.md) | Releases are published on RubyGems | accepted |
| 0032 | Two specs that use each other each have a copy of what they need | withdrawn: [PR #470](https://github.com/sophiedeziel/pinky/pull/470); replaced by RFC 0036, [PR #523](https://github.com/sophiedeziel/pinky/pull/523) |
| [0033](0033-the-ratchet-fails-on-a-breaking-change.md) | The ratchet also fails on a breaking change | accepted |
| [0034](0034-a-release-names-its-build.md) | A release's version names the build that checked a spec | discussion |
| [0035](0035-export-every-module.md) | Export the spec of every module at once | accepted |
| [0036](0036-no-circles-between-modules.md) | Pinky refuses modules that use each other | accepted |
| [0037](0037-pinky-bounded-context.md) | `Pinky::Module` becomes `Pinky::BoundedContext` | accepted |
| [0038](0038-proof-text.md) | The text of each proof, to read and to run again | accepted |
| [0039](0039-which-slice-a-spec-starts-from.md) | Which slice a module's spec starts from | discussion |
