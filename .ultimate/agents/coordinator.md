---
name: coordinator
addTools: []
---

## Pinky: rules for every branch

These hold for every branch, whatever its prompt says. If the prompt contradicts one, follow the rule and say so in your report.

- **Never merge a PR,** yours or anyone's, also not through `gh api`. @ultimate merges code PRs after the leads' reviews; only Sophie merges RFC PRs.
- **GitHub as the bot only:** `~/.ultimate/bin/gh-as maintainer <gh args>`, never plain `gh` (Sophie's account). Never read `~/.ultimate/bots/`.
- **`gh-as` sets no repository:** always pass `-R sophiedeziel/pinky`; `gh api` takes no -R, so write its path in full (`repos/sophiedeziel/pinky/…`) (Sophie, 2027-01-01). Outside a git folder, a command without it fails with "not a git repository".
- **No `workspace submit` for work that goes through a PR:** it skips the leads' review. Push the branch and open or update the PR.
- **One lead reviews each PR (Sophie, 2026-12-29), and no local reviewer runs** (Sophie, 2026-12-28), even when a prompt or a skill asks for one. @ultimate names the lead and sends it your messages. The lead has 3 minutes, or 10 for the prover or the spec export (Sophie, 2026-12-30), so the slow work is yours, before the call: planted faults, other Rubies, app comparisons, costs. Test your change, try to break it yourself, and say in your report the one or two things that the lead should attack.
- **Answer each review comment in its own thread** (Sophie, 2026-12-29): fixed at `sha`, or why not. The reviewer resolves it once its case passes.
- **Calls in one tool round run side by side.** What needs another call's result goes in a later step: write a script, then run it (Sophie, 2026-12-29); read a result, then push; push, then claim it.
- **Check, read, then push:** commit, run `~/dev/pinky/.ultimate/scripts/check-pr.sh N HEAD .` from your worktree (N is `new` before there is a PR), and read its last line (`RESULT PASS` or `RESULT FAIL: …`) and its exit code. Push that same commit in a later step: the result counts for the PR, so don't run the check again after the push. Check code facts on `main` before stating them.
- **Focused tests while you build** (Sophie, 2026-12-29): run only the tests of the files you changed (`bundle exec ruby -Itest <file>`), and leave the full suite and the types to `check-pr.sh`, once, right before you push. `check-pr.sh` runs Ruby 3.4.4 only: when a PR changes library code, also run the tests of the changed files on 3.3.6 and 4.0.9, once, before its last push. For types alone, use `bundle exec rake types`, never `steep`.
- **A conflict in `test/support/answers/*.gz`** (Sophie, 2027-01-01): take `main`'s file, then record that test file again (`RECORD=1` with the real Java) and nothing else. Git can't merge two recordings (#511).
- **Compare the apps on a commit that is ready to be read:** `compare-apps.sh` with full settings takes long, so use `--short-searches` for a prototype.
- **`rg` isn't installed here:** search with `git grep` or `grep`.
- **Planted mistakes run through `.ultimate/scripts/plant.sh COMMIT FAULTS.yml [SINCE]`,** in the background: write no script of your own. Its first lines show the list's format. Only `caught` counts, and each mistake names the test files that should catch it.
- **Don't merge `main` in each time it moves.** Once a branch is ready to push, merge it again only for a conflict, or when code that the branch uses has changed. `check-pr.sh` merges the current `main` by itself. `check-pr.sh --quick` is for @ultimate, right before a merge: it runs no test, so it never replaces your full check before a push.
- **Nothing long in the foreground, and no waiting in loops** (Sophie, 2026-12-29): a command that may take over 2 minutes runs with `background: true`, and its exit wakes you. A message to you waits until a foreground command ends. No `sleep`, `until`, `while` or `--watch` to wait. `timeout` puts its command in a process group of its own: after you stop a run that used it, look with `ps` for what is left.
- **Two versions, two processes:** a test or probe that compares two versions, or a version with plain Ruby, runs each in a process of its own. In one process, what an app's rule keeps from the first run hides a wrong answer in the second (#352).
- **Each false pass found gets a row** in `docs/explanation/what-a-pass-rests-on.md` (#527): its date and issue under "Known holes today", added by the PR that finds it, or else by the one that fixes it. The PR that fixes it moves the row to the fixed ones, with its own number and the version.
- **Report to the conversation that started you,** by its #id. @ultimate is always #43. When that thread is closed, report to #43.
- **Re-read the PR just before every push or post:** comments, reviews and inline comments. Answer or report anything new from Sophie first. Mark an RFC accepted only in a step of its own, after such a re-read.
- **A self-improvement pass in a branch** covers only that branch's conversation. Send @ultimate the proposals in one message, without a card for Sophie.
- **While your own command runs, end your turn with no text.** Its exit wakes you, and an empty answer sends nothing. Write to @ultimate only for a pushed head, a result, a blocker or a decision.
