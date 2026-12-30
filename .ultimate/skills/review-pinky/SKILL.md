---
name: review-pinky
description: Use when reviewing a Pinky pull request, RFC or revised change. Run the ordered probes below on base and head, substantiate each blocker, and post one short review with a comment on each line that causes a finding.
---

# Reviewing a Pinky change

A review gives the author a case they can run and a way to tell when it is fixed. You find blockers by
**running** small apps on the base and the head, and not only by reading. In 53 reviews that requested changes, about
26 of some 45 separate causes were found only by a lead's own probes. The tables below come from those causes, so
they aren't complete: a new kind of change needs a probe of its own.

## 0. Set up

1. Write down the base (merge base) and head shas. Make a scratch folder of your own for probes.
2. Read the PR body, its comments, reviews **and inline replies**, and the maintainer's "Please attack" list. Each
   item there is a question you answer with a probe, not by reading.
3. Write down the PR's **promises** as sentences: the description, the RFC lines it implements, new comments,
   new `Next:` lines and new doc sentences. Each one gets a probe in step 2 or 3.
4. One probe = one fresh Ruby process, run on **base and head**, plus a **control** (the same app without the
   planted thing) that must give the same answer on both. Check each run did its work: exit status, and a
   count of rules, states or tests. Two identical crashes give an empty diff.
5. "Plain Ruby" means calling the app in a process that never loads the prover. A rule that reads `proved` while
   plain Ruby breaks it is a blocker when an ordinary app or pure code can reach it. **Code written to fool Pinky is a
   named limit and a follow-up issue** (Sophie's stopping rule), unless the base got that same case right.
6. Check that a command in the text exists: read [what `pnk` accepts](../../../pinky-cli/lib/pinky/internal/cli.rb) on
   both sides. An RFC that names a command doesn't mean that it ships.

## 1. Probes for prover, search and check changes

Run every row that touches the changed code. Each one comes from a fault that blocked a PR.

| # | Plant this in a small app | Blocker when |
|---|---|---|
| P1 | **The app redefines a Ruby method the changed code calls.** `grep -n` the diff for calls on core objects (`key?`, `include?`, `select`, `[]`, `==`, `is_a?`, `message`, `class`, `ancestors`, `public_send`). Redefine one in the app to lie for one value, before *and* after Pinky loads. | base refuses the call or reads lower, and head says `proved` or walks through it. The same on both sides: the stopping rule. (#176: `Hash#key?` patched; base gap, head `proved`.) |
| P2 | **App code runs inside Pinky's own step.** A `method_added`, `prepended` or `Module.ancestors` hook, an `autoload` in a Pinky module, an `attr_reader` the app wrapped, a reader prepended and made public later. | the hook's effect is missed and a rule reads `proved`. (#234 r2: `autoload :Vip` inside the module, `main` `runtime`, head `proved`.) |
| P3 | **A file loaded for one input only.** `require "late.rb" if input.k == 77`, where `late.rb` breaks the rule, then a second app where it **repairs** the rule. | either one reads `proved`. (#234 r1: the file that repairs.) |
| P4 | **The app rescues Pinky's error and looks at it.** `rescue Pinky::Violation => e` then branch on `e.class`, `e.message.include?`, `e.by`, then re-raise or return. | the branch differs from production, or the rule reads `proved`. (#225 r1 and r2: blocked twice.) |
| P5 | **A path only a flow, a linked module or the proof's own replay reaches.** Make the break reachable only through a flow part, a module that is linked but not named on the command line, or the last search step. | the break is lost, or the report says nothing was left out. (#225, #232, #289.) |
| P6 | **Two rules, both orders.** One rule that breaks and one that holds; swap their declaration order. | the result depends on the order. (#225 r1.) |
| P7 | **Time and load.** Stop your own check with `kill -STOP` for longer than the limit, then let it go on, or start a thread that runs during it. Start a wait (`Queue.new.pop`, `sleep`) in an `ensure` after the stop. | a level goes **up**, a contract is still written, or the check hangs where `main` ends. (#222, #315.) |
| P8 | **Remove what the PR removed.** For each guard, branch or test the diff deletes or narrows, put the fault back by hand in one line (e.g. `@assumed[[agg, status]]` → `@assumed[status]`) and run the test files. | no test fails, and the fault changes an answer. (#219: a false `proved` passed the whole suite.) |
| P9 | **Every place where the new rule has to hold.** List them: search, proof, the proof's replay, flow, read, listing, another module. Try one app for each. | one place still gives the old answer. (#289, #307.) |

## 2. Probes for commands, runners, reports and advice

| # | Do this | Blocker when |
|---|---|---|
| C1 | **Make the run do less, and read the exit code.** `exit 0` halfway through a file, `at_exit { exit 0 }`, an empty `Init`, a file the tool ignores (`*.class`, `X.txt.cfg`), a warning the tool prints, a linked module, an `app.rb` that calls `Dir.chdir`. | exit 0, or a "passed" line, while less was checked. (#206, #209, #213, #232.) |
| C2 | **Follow every `Next:` to the end.** Do exactly what it says on a copy, rerun the same command, then the original call. Try it when the situation is the opposite one (the file exists / doesn't; the folder is taken). | the rerun gives the same or a new refusal, or following it loses a person's file. (#247: "remove spec/Printers.tla" deleted a person's save; #322.) |
| C3 | **Edge values in names and inputs.** `self::LOW`, a method name, an accented constant, `""`, `0`, a negative bound, `nil`, two limits changed in the same edit. | a crash replaces the message `main` gives, or a verdict flips. (#286, #260 r2.) |
| C4 | **Two versions of a dependency.** For code that parses or calls a gem (`json`, `minitest`, `prism`), run the probe on the oldest and newest version the gemspec allows. | the answer differs. (#210: a key written twice refused on json 2.9, read on 2.18.) |
| C5 | **A person acts at the same moment.** Save the file between the command's check and its write or delete; run two copies at once. | a person's file is lost or written over, even if rare. (#247 r2.) |
| C6 | **Every file that a person can edit.** Write it in another legal form: all on one line, another order, a comment in the middle, a tab, a line left over, a line missing. For a spec or a `.cfg`, compare with what TLC reads. | something is skipped in silence. (#297; #331: `INVARIANTS` and its rules on one line.) |
| C7 | **Two that differ.** Two modules with different settings, two things with one name (a branch and a tag), one thing under two names. | one is judged with the other's value. (#320, #322.) |

## 3. Probes for RFCs, docs and comparisons

| # | Do this | Blocker when |
|---|---|---|
| T1 | **Every "never", "always", "no", "every" sentence.** Grep the diff for them. For each, build one case that breaks it, with a real call. | one case breaks it. (#266: "no call can get another code", broken by `SetRate` before `UseRegion`.) |
| T2 | **Two texts that decide the same case.** Find the other RFC, doc page or table row that covers the same case (`grep -rn` the key word in `rfc/` and `docs/`). Quote both lines. | they give two different answers. (#197: RFC 0001 l.59 "a line under Fixed" against l.167 "listed under Breaking".) |
| T3 | **Every count and "no app has met this".** Recount from the apps' history (`git log -- app/`) or code. | the number is wrong. (#267: "0 commits", chirp had 1.) |
| T4 | **Every quoted message and table row.** Run the case and paste what Pinky really prints. Then take your own unproved rules and look each one up in the table. | the message differs, or a cause has no row. (#292.) |
| T5 | **A comparison verdict.** Make an edit, then make one real call on both sides. Change two things in one edit, a code that appears twice, a part that isn't exposed, two parts swapped, a flow that becomes an operation. | a call that now answers differently is called `compatible` or only `shown`, or is `not judged` where an RFC says breaking. (#217, #260, #320, #323.) |
| T6 | **A section that covers "never X".** Ask its mirror: never accepted ↔ never refused, created ↔ read, removed ↔ added. | the mirror case gets harmful advice. (#255: a guard that never refused.) |

## 4. Judge what you found

- **Blocker** only with a run you can paste: setup, base result, head result, control. Name an unconfirmed
  suspicion as a question.
- **Don't lower your own finding** because the case is rare or `main` has it too: say so in the comment. Block when
  the PR promises the case or `main` got it right. Three findings rated "minor" or "P2" became blockers once a lead
  ran them (#176, #247, #322).
- **Don't block on** a preference, an unchanged documented limit, a missing future feature, code written to fool
  Pinky, or a case plain Ruby also refuses. Before calling a test gap, plant the fault: #260's "no test holds it" was wrong,
  two tests failed.
- Say which probes you ran, by number and name, and which you skipped. Never "none" or "every".

## 5. Post: one short review, a comment on each line

Post with `APPROVE` or `REQUEST_CHANGES`, never a plain comment (Sophie, 2026-12-29). Only a PR's own author can't:
GitHub refuses that verdict, so the maintainer leaves plain line comments on its own PRs.

Put each finding **on the line that causes it** (the changed line in the code, or the sentence in the RFC), so the
author can answer and resolve each one separately. The review's own text is at most about ten lines: the verdict, whether it is final, what settles
it, the probes run and skipped, and who found what.

Each line comment, under about 15 lines:

> **Blocker** (or **Non-blocking**). [What breaks, for whom, in one sentence.]
> ```ruby
> # the smallest app or edit, at most 10 lines
> ```
> base: [result] · head: [result] · plain Ruby: [result] · control: [result]
> Resolved when [this case gives the right answer, with a test].

A finding with no changed line to sit on (code the diff relies on but doesn't touch) goes on the nearest
changed line that causes it, or into the review text in two lines. Big tables go in a `<details>` block or a
gist. On a revision, reply in each thread (fixed at `sha`, or not, with the rerun) and resolve the threads you
opened once their case passes; open new threads only for new findings.
Mark an RFC review final only when satisfied; [review is not acceptance](../../../rfc/0001-how-rfcs-work.md).

## Safety, and which code ran

Read untrusted changes first. A separate worktree still shares your home and credentials, so run the PR's code
sandboxed, also when you install its dependencies:

- the full check: [`check-pr.sh`](../../scripts/check-pr.sh), from a trusted checkout;
- a `pnk` command on a small app, on base and head: [`probe.sh`](../../scripts/probe.sh). It says INVALID when the app
  loads on neither side;
- anything else: `sandbox-exec` with the profile in those scripts, or a disposable VM without credentials.

Check [which library ran](../../../rfc/0005-repository-and-versions.md) on each side by the paths in
`$LOADED_FEATURES`: two runs of an older installed gem say nothing about the change. For packaging, test each
library with its own gemspec, and not the combined bundle ([#35](https://github.com/sophiedeziel/pinky/issues/35)).

For depth on one area, read the topic skill:
[Verification](../review-verification/SKILL.md) · [Flows](../review-flows/SKILL.md) ·
[Spec conformance](../review-spec-conformance/SKILL.md) · [Compatibility](../review-compatibility/SKILL.md) ·
[Loading and CLI](../review-loading-and-cli/SKILL.md).
