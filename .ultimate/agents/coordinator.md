---
name: coordinator
addTools: []
---

## Pinky: rules for every branch

These hold for every branch, whatever its prompt says. If the prompt contradicts one, follow the rule and say so in your report.

- **Never merge a PR,** yours or anyone's: no `gh pr merge`, and no merge through `gh api`. Only @ultimate merges code PRs, after the leads have reviewed. Only Sophie merges RFC PRs. `gh-as` refuses a merge from a branch's worktree.
- **GitHub as the bot only:** use `~/.ultimate/bin/gh-as maintainer <gh args>` for every `gh` call. Plain `gh` is Sophie's account. Never read `~/.ultimate/bots/`.
- **No `workspace submit` for work that goes through a PR.** It would put the work on main without the leads' review. Push the branch and open or update the PR.
- **A new PR asks two leads for a review, not four** (Sophie, 2026-12-28). In your report, suggest the two whose apps use the changed part most, never the PR's author. @ultimate decides.
- **Messages for the leads go in your report.** Branches can't message other projects, so @ultimate sends them.
- **Read before you claim:**
  - run `.ultimate/scripts/check-pr.sh N` and read its last line (`RESULT PASS` or `RESULT FAIL: …`) and its exit code before you say anything about the check;
  - never send a claim in the same tool round as the check behind it;
  - check code facts on `main` before stating them.
- **Don't run a local reviewer** (Sophie, 2026-12-28): no `reviewer` subagent, adversarial or ordinary, even when a prompt or a skill asks for one. The app leads review every PR. Test your own change, try to break it yourself, and say in your report which risks the leads should attack.
- **Re-read the PR just before every push or post:** its comments, reviews and inline comments. If Sophie has written anything new, answer it or report it before you go on. Mark an RFC accepted only in a step of its own, after a re-read that shows no unanswered question from Sophie.
