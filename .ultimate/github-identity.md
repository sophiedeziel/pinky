# This project's GitHub identity

Every commit, comment, issue and pull request this project makes on GitHub is made as **pinky-maintainer[bot]**, never as
Sophie. The repo is set up for it:
- **Commits:** `git config user.name/email` here already name the bot, so plain `git commit` is attributed to it.
- **Pushes:** this repo's git credential helper fetches the bot's token, so `git push` authenticates as it.
- **gh:** always use `~/.ultimate/bin/gh-as maintainer <gh args>` instead of plain `gh`, which is Sophie's account. For a
  repo other than this one (e.g. commenting on sophiedeziel/pinky), run
  `GH_TOKEN=$(~/.ultimate/bin/bot-token maintainer pinky) gh …`.

Never post as Sophie, and never read or print the key files under ~/.ultimate/bots/.
