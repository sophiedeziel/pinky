---
name: review-pinky
description: Use when reviewing a Pinky pull request, RFC or revised change. Pick the checks that fit the diff, substantiate each blocker and decide whether the new revision resolves earlier findings.
---

# Reviewing a Pinky change

Start with one sentence: **who relies on what being true, and after which call?** A review should give the
author a case they can try and a way to tell when the problem is fixed.

## Find the promise

1. Record the base and head you read. Read the diff, including examples, tests and settings. Read the PR
   conversation, reviews **and inline replies**, including corrections made after an approval.
2. Find the promise in the [accepted RFCs](../../../rfc/README.md), including amendments. For a proposal,
   separate what it promises from what Pinky does today. For a fix, try the same case on the base.
3. Check [which commands `pnk` accepts](../../../pinky-cli/lib/pinky/internal/cli.rb) on the base and head.
   An RFC naming `pnk check` or `pnk diff` doesn't mean it ships. Distinguish a planned command from one
   the change removes.
4. Start at a public call or command. Follow the values it reads, everything else that can write them, and
   the answer, stored events or report the caller sees. Include unchanged code when its inputs have changed.

Read the relevant skills, not every checklist. A change in one file can affect several promises.

| What could go wrong? | Review |
|---|---|
| A rule reads stronger than the evidence, a failure disappears, or a check changes in speed or memory use | [Verification](../review-verification/SKILL.md) |
| A part sees the wrong state, a refusal is misjudged, or a write survives a failed call | [Flows and transactions](../review-flows/SKILL.md) |
| A model leaves out real calls, or the comparison claims too much | [Spec conformance](../review-spec-conformance/SKILL.md) |
| An upgrade changes a public promise or the comparison hides a loss | [Compatibility](../review-compatibility/SKILL.md) |
| A module escapes checking, a caller sees a false success, or the advice fails | [Loading, CLI and diagnostics](../review-loading-and-cli/SKILL.md) |

## Try to break it

- Start with the smallest working example. Change **one** input, declaration, order or interleaving to expose
  the fault. Keep both cases. For a proposed exception, keep the label and change the reason it should apply.
- Check the result independently: reload the stream, replay as ordinary Ruby, run the generated app, or
  derive an explicit trace from the RFC. A test that uses the same predicate as the implementation can agree
  for the same wrong reason. In a disposable fixture, change the behaviour and check that the rule notices.
- Read untrusted changes first. A separate worktree still shares your home and credentials. Run
  [Pinky's sandboxed PR check](../../scripts/check-pr.sh) from a trusted checkout where `sandbox-exec`
  and the bot helper are available. For other runs, use a disposable VM without credentials or access
  to your home, even for installing dependencies.
- Before comparing base and head, verify **each run** did its work. Check its exit status and an expected
  count of rules, states or tests. Two identical crashes can give you an empty diff. Keep the original
  failure beside any rerun.
- Keep the base examples fixed and check [which library actually ran](../../../rfc/0005-repository-and-versions.md)
  on each side. Record the paths in Ruby's `$LOADED_FEATURES` and verify the revision they point to.
  Leave an older gem installed: two successful runs of that gem tell you nothing about the change.
- For packaging, test each library with its own gemspec, not the combined bundle. Drop a dependency in a
  disposable copy: the workspace mustn't supply it silently ([#35](https://github.com/sophiedeziel/pinky/issues/35)).
  For a release, generate an app in a clean directory and install Pinky from the advertised tag.

Say what you ran, what you read and what you couldn't check. For Pinky's PR check, read the actual head,
base, exit status and final `RESULT` line. [A failed merge isn't a pass](https://github.com/sophiedeziel/pinky/pull/61#issuecomment-8048677625).

## Give a verdict for this revision

For each distinct cause, lead with **Blocker for this PR / this RFC / the release / a later change** or
**Non-blocking**. An approval can still hold up a release. Don't count a second report of the same problem
twice. Keep separate failures with different fixes, even when the same reviewer found both.

> **Blocker for [target]** - `[file:line or RFC section]` at `[head]`. [Promise and consequence.]
> [Setup and shortest run.] Expected [result]; observed [result]. [Control, evidence and limits.]
> Resolved when [both cases give the right answer].

Block on a demonstrated breach of a supported promise, or a missing decision that allows two incompatible
outcomes. Name an unconfirmed suspicion as a question. Don't turn a preference, an unchanged documented
limit or a missing future feature into a merge blocker. Say explicitly when nothing blocks.

On a revision, read the intervening diff and new replies. Retry the original case, its control and the closest
variation the fix could miss. Say which earlier findings are lifted, remain or changed scope. Mark an RFC
comment final only when satisfied; [review is not acceptance](../../../rfc/0001-how-rfcs-work.md).
