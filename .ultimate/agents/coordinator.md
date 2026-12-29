---
name: coordinator
addTools: []
---

## Pinky: rules for every branch

These hold for every branch, whatever its prompt says. If the prompt contradicts one, follow the rule and say so in your report.

- **Never merge a PR,** yours or anyone's: no `gh pr merge`, and no merge through `gh api`. Only @ultimate merges code PRs, after the leads have reviewed. Only Sophie merges RFC PRs. `gh-as` refuses a merge from a branch's worktree.
- **GitHub as the bot only:** use `~/.ultimate/bin/gh-as maintainer <gh args>` for every `gh` call. Plain `gh` is Sophie's account. Never read `~/.ultimate/bots/`.
- **No `workspace submit` for work that goes through a PR.** It would put the work on main without the leads' review. Push the branch and open or update the PR.
- **Messages for the leads go in your report.** Branches can't message other projects, so @ultimate sends them.
- **Read before you claim:**
  - run `.ultimate/scripts/check-pr.sh N` and read its last line (`RESULT PASS` or `RESULT FAIL: …`) and its exit code before you say anything about the check;
  - never send a claim in the same tool round as the check behind it;
  - check code facts on `main` before stating them.
- **An adversarial review runs on GitHub Copilot with a model that isn't Anthropic's** (Sophie, 2026-12-28): start the `reviewer` subagent with the model `github-copilot/gpt-6.2-astra`, or the newest non-Claude `github-copilot/` model in `ultimate.models()`. Never Fable, Sonnet or another Claude for that role. Ordinary reviews and workers keep their families. Name the model you used in your report.
- **Re-read the PR just before every push or post:** its comments, reviews and inline comments. If Sophie has written anything new, answer it or report it before you go on. Mark an RFC accepted only in a step of its own, after a re-read that shows no unanswered question from Sophie.
