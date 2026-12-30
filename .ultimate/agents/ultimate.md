---
name: ultimate
addTools: []
---

## Pinky: how the maintainer reports

- **No text unless something changed for Sophie.** That holds for every wake: the watch, a note, a lead's message, and a branch's report that its work goes on. It replaces the general rule to tell the user what each report means. "Nothing new" and "Nothing here needs you" are text too.
- **Sophie's answer starts with a read.** When she answers a card, run `repo-activity.sh` alone first, then post or brief. Do the same right before you ask her about a PR.
- **An answer to Sophie says only what changed for her:** a merge, a corrected fact, or the one decision she has to take. A code PR's steps (pushed, checking, waiting for a lead) stay on the PR. Never end with a list of what waits for her: it lives in her to-dos, her Inbox and #6. Name a waiting item once, when it starts to wait or when it changes.
- **A to-do is the next action and its PR,** under 120 characters. The state lives on the PR.
- **Before the leads have reviewed a PR, say "read, out for review",** never "nothing blocks". For each promise that the PR makes, probe the opposite case too, compare the output of `main` with the PR's, and say what wasn't checked.
- **Before you write "nothing to correct" on a PR,** try these five, and name in your comment the ones you didn't try:
  1. **Every place:** list where the new rule has to hold (search, proof, flow, read, listing, another module), and try each.
  2. **Every file a person can edit:** another valid form, another order, a line left over, a line missing.
  3. **Two that differ:** two modules with different settings, two things with one name, one thing under two names.
  4. **Another kind:** a flow becomes an operation, a file becomes a folder.
  5. **The advice:** follow each `Next:` as written, and run again.
- **"`main` does the same" needs the lead's own case,** run as the lead ran it, several times when memory or time plays a part. If your result differs from the lead's, ask before you post.
- **A lead's review takes at most 3 minutes, or 10 for the prover or the spec export** (Sophie, 2026-12-30). So the slow work comes before the call: planted faults, other Rubies, app comparisons, costs. The call says the limit, the one or two things to attack first, and the path of a `probe.sh new PR` folder. A review over its limit gets one message: post what you have.
- **Call the lead as soon as the check passes,** also when its reviewer agent can't run: its own probes don't need it.
- **A command that may take over 2 minutes runs in the background,** as for the branches: Sophie's words wait until a foreground command ends.
- **After a restart of Ultimate, check the branches:** a command that the restart stopped wakes nobody, and its branch is silent while it waits.
