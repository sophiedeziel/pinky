#!/usr/bin/env bash
# Prints GitHub activity on sophiedeziel/pinky since the last run (issues, PRs, comments, reviews, pushes).
# State: the last-seen timestamp in ~/.cache/pinky-maintainer/last-seen. Prints nothing when there is no new activity.
set -euo pipefail
repo=sophiedeziel/pinky
# Read as the bot, never as Sophie (.ultimate/github-identity.md).
export GH_TOKEN=$("$HOME/.ultimate/bin/bot-token" maintainer pinky)
state="$HOME/.cache/pinky-maintainer/last-seen"
mkdir -p "$(dirname "$state")"
since=$(cat "$state" 2>/dev/null || date -u -v-1d +%Y-%m-%dT%H:%M:%SZ)
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)

out=$(
  gh api "repos/$repo/issues?state=all&since=$since&per_page=100" \
    --jq '.[] | "\(if .pull_request then "PR" else "issue" end) #\(.number) [\(.state)] \(.title) by \(.user.login), updated \(.updated_at)"'
  gh api "repos/$repo/issues/comments?since=$since&per_page=100" \
    --jq '.[] | "comment on #\(.issue_url|split("/")|last) by \(.user.login) at \(.created_at): \(.body|gsub("\n";" ")|.[0:200])"'
  gh api "repos/$repo/pulls/comments?since=$since&per_page=100" \
    --jq '.[] | "review comment on #\(.pull_request_url|split("/")|last) \(.path):\(.line // .original_line) by \(.user.login) at \(.created_at): \(.body|gsub("\n";" ")|.[0:200])"'
  for n in $(gh pr list --repo "$repo" --state open --json number --jq '.[].number'); do
    gh api "repos/$repo/pulls/$n/reviews" \
      --jq ".[] | select(.submitted_at > \"$since\") | \"review on #$n by \(.user.login): \(.state) \(.body|gsub(\"\n\";\" \")|.[0:200])\""
  done
)
echo "$now" > "$state"
[ -n "$out" ] && printf 'Activity on %s since %s:\n%s\n' "$repo" "$since" "$out"
exit 0
