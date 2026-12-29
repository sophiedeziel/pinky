---
name: coordinator
addTools: []
---

## Pinky: rules for every branch

These hold for every branch, whatever its prompt says. If the prompt contradicts one, follow the rule and say so in your report.

- **Never merge a PR,** yours or anyone's: no `gh pr merge`, and no merge through `gh api`. Only @ultimate merges code PRs, after the leads have reviewed. Only Sophie merges RFC PRs. `gh-as` refuses a merge from a branch's worktree.
- **GitHub as the bot only:** use `~/.ultimate/bin/gh-as maintainer <gh args>` for every `gh` call. Plain `gh` is Sophie's account. Never read `~/.ultimate/bots/`.
- **No `workspace submit` for work that goes through a PR.** It would put the work on main without the leads' review. Push the branch and open or update the PR.
- **A new PR asks two leads for a review, not four** (Sophie, 2026-12-28). They take turns, round-robin, and @ultimate names the two. In your report, say what they should attack.
- **Messages for the leads go in your report.** Branches can't message other projects, so @ultimate sends them.
- **Read before you claim:**
  - run `.ultimate/scripts/check-pr.sh N` and read its last line (`RESULT PASS` or `RESULT FAIL: …`) and its exit code before you say anything about the check;
  - never send a claim in the same tool round as the check behind it;
  - check code facts on `main` before stating them.
- **Write a script, then run it** (Sophie, 2026-12-29): start it in the same command that writes it, or in a later step. Never
  write and start it in two calls of one tool round: they run side by side, and the old or missing file runs.
- **Focused tests while you build** (Sophie, 2026-12-29): after an edit, run only the tests of the files you changed
  (`bundle exec ruby -Itest <file>`). Run the full suite once, right before you push, and not after every edit.
  Check types with `bundle exec rake types`, never with `steep` alone: it checks more.
- **Don't merge `main` in each time it moves.** Once a branch is ready to push, merge it again only for a conflict, or when
  code that the branch uses has changed. `check-pr.sh` merges the current `main` by itself.
- **Never wait in a loop** (Sophie, 2026-12-29): no `sleep`, `until …; do`, `while …` or `--watch` to wait for something. Start a long
  command with `background: true`: its exit wakes you. `check-pr.sh` waits for its turn by itself. Do other work meanwhile, or
  end your turn.
- **Don't run a local reviewer** (Sophie, 2026-12-28): no `reviewer` subagent, adversarial or ordinary, even when a prompt or a skill asks for one. The app leads review every PR. Test your own change, try to break it yourself, and say in your report which risks the leads should attack.
- **Re-read the PR just before every push or post:** its comments, reviews and inline comments. If Sophie has written anything new, answer it or report it before you go on. Mark an RFC accepted only in a step of its own, after a re-read that shows no unanswered question from Sophie.
