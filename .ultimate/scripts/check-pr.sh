#!/usr/bin/env bash
# check-pr.sh N: runs Pinky's checks on PR N, merged with the current main, in a throwaway clone.
# The checks run sandboxed: they can't read the bots' keys, SSH keys or the gh config, and have no network.
# Read the PR's diff before running it. Prints the result; post it on the PR before merging.
set -euo pipefail
n=${1:?usage: check-pr.sh PR_NUMBER}
repo=sophiedeziel/pinky
# PINKY_BOT picks whose token reads the repo (default: maintainer), so a lead can run the same check.
export GH_TOKEN=$("$HOME/.ultimate/bin/bot-token" "${PINKY_BOT:-maintainer}" pinky)
dir=$(mktemp -d /tmp/pinky-pr-$n.XXXXXX)
git clone -q "https://x-access-token:$GH_TOKEN@github.com/$repo.git" "$dir"
cd "$dir"
git remote set-url origin "https://github.com/$repo.git"
git fetch -q "https://x-access-token:$GH_TOKEN@github.com/$repo.git" "pull/$n/head:pr"
head=$(git rev-parse --short pr); base=$(git rev-parse --short main)
git -c user.name=check -c user.email=check@localhost merge -q --no-edit pr || { echo "PR #$n ($head) does not merge cleanly into main ($base)."; echo "Next: ask the author to merge main into the branch."; exit 1; }
unset GH_TOKEN
bundle install --quiet
profile="(version 1)(allow default)(deny network*)(allow network* (local unix))
(deny file-read* (subpath \"$HOME/.ultimate/bots\") (subpath \"$HOME/.ssh\") (subpath \"$HOME/.config/gh\"))"
code=0
summary=""
for task in test types; do
  log="$dir/check-$task.log"
  if sandbox-exec -p "$profile" bundle exec rake "$task" > "$log" 2>&1; then result=0; else result=$?; code=1; fi
  tail -n 25 "$log"
  echo
  summary="$summary${summary:+; }bundle exec rake $task exited $result"
done
echo "PR #$n at $head, merged with main at $base: $summary (sandboxed, no network). Logs: $dir/check-*.log"
exit $code
