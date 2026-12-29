#!/usr/bin/env bash
# Prints GitHub activity on sophiedeziel/pinky since the last run (issues, PRs, comments, reviews), without the
# maintainer's own, and every PR merged since then, whoever opened it. Sophie's comments and reviews come first, in full;
# the leads' are cut at 300 characters.
# State: the last-seen timestamp in ~/.cache/pinky-maintainer/last-seen. Says "Nothing new" when there is no new activity.
# When GitHub fails, it exits non-zero and leaves last-seen as it was, so nothing is skipped on the next run.
# Read its output whole: never filter it with grep.
set -euo pipefail
shopt -s inherit_errexit
repo=sophiedeziel/pinky
me='pinky-maintainer[bot]'
sophie='sophiedeziel'
# Read as the bot, never as Sophie (.ultimate/github-identity.md).
export GH_TOKEN=$("$HOME/.ultimate/bin/bot-token" maintainer pinky)
state="$HOME/.cache/pinky-maintainer/last-seen"
mkdir -p "$(dirname "$state")"
since=$(cat "$state" 2>/dev/null || date -u -v-1d +%Y-%m-%dT%H:%M:%SZ)
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# One line per event, prefixed "S|" for Sophie's and "L|" for everyone else's, so hers can be printed first.
body='(if .user.login == $sophie then .body else (.body|gsub("\n";" ")|.[0:300]) end)'
tag='(if .user.login == $sophie then "S|" else "L|" end)'
events=$(
  gh api "repos/$repo/issues?state=all&since=$since&per_page=100" | jq -r --arg me "$me" --arg sophie "$sophie" \
    ".[] | select(.user.login != \$me) | \"\(${tag})\(if .pull_request then \"PR\" else \"issue\" end) #\(.number) [\(.state)] \(.title) by \(.user.login), updated \(.updated_at)\""
  gh api "repos/$repo/issues/comments?since=$since&per_page=100" | jq -r --arg me "$me" --arg sophie "$sophie" \
    ".[] | select(.user.login != \$me) | \"\(${tag})comment on #\(.issue_url|split(\"/\")|last) by \(.user.login) at \(.created_at): \(${body})\""
  gh api "repos/$repo/pulls/comments?since=$since&per_page=100" | jq -r --arg me "$me" --arg sophie "$sophie" \
    ".[] | select(.user.login != \$me) | \"\(${tag})review comment on #\(.pull_request_url|split(\"/\")|last) \(.path):\(.line // .original_line) by \(.user.login) at \(.created_at): \(${body})\""
  # The PR's own list leaves out the maintainer's, so a merge of one of those would go unseen.
  gh api "repos/$repo/pulls?state=closed&sort=updated&direction=desc&per_page=50" | jq -r --arg since "$since" \
    '.[] | select(.merged_at != null and .merged_at > $since) | "M|#\(.number) \(.merge_commit_sha[0:7]) \(.title) at \(.merged_at)"'
  for n in $(gh pr list --repo "$repo" --state open --json number --jq '.[].number'); do
    gh api "repos/$repo/pulls/$n/reviews" | jq -r --arg me "$me" --arg sophie "$sophie" --arg since "$since" \
      ".[] | select(.user.login != \$me and .submitted_at > \$since) | \"\(${tag})review on #$n by \(.user.login): \(.state) \(${body})\""
  done
)
echo "$now" > "$state"
[ -z "$events" ] && { echo "Nothing new: end the turn with no text."; exit 0; }
printf 'Activity on %s since %s:\n' "$repo" "$since"
s=$(printf '%s\n' "$events" | sed -n 's/^S|//p')
m=$(printf '%s\n' "$events" | sed -n 's/^M|//p')
l=$(printf '%s\n' "$events" | sed -n 's/^L|//p')
[ -n "$s" ] && printf '\n## From Sophie (answer each one)\n%s\n' "$s"
[ -n "$m" ] && printf '\n## Merged\n%s\n' "$m"
[ -n "$l" ] && printf '\n## Others\n%s\n' "$l"
exit 0
