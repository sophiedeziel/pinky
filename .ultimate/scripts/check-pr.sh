#!/usr/bin/env bash
# check-pr.sh N [HEAD [DIR]]: runs Pinky's checks on PR N, merged with the current main, in a throwaway clone.
# check-pr.sh --quick N HEAD: right before the merge of a PR whose HEAD already has a full PASS (Sophie, 2026-12-30). It only
# checks that HEAD merges cleanly into the current main, `rake alone` and `rake types`. It runs no test and takes no lock.
# Its last line says RESULT QUICK PASS, so that nobody takes it for a full one.
# With HEAD, the commit you mean to check, it fails at once when the PR is at another one.
# With DIR too, it takes HEAD from that checkout instead of GitHub, so one run before the push counts after it as well.
# N is "new" when there is no PR yet.
# Everything that runs the PR's code is sandboxed: it can't read the bots' keys, SSH keys or the gh config.
# bundle install may use the network (to fetch gems); the checks have none.
# A PR that doesn't merge cleanly, or that changes only rfc/ (no test reads it), gets its answer at once, without waiting.
# A skipped test checked nothing, so any skip is a FAIL. The tests of pinky-tla need Java: JAVA_HOME, or else the one below.
# After the tests, check-examples.rb runs Pinky's example apps (examples/) as they are on main, with main's libraries and with
# the PR's, and compares their contracts with pnk diff (RFC 0009). A PR that changes a library and an existing example fails
# at once: the example goes in a PR of its own (RFC 0005).
# A failure is never erased (RFC 0005): every result is kept in ~/.local/share/pinky-check-pr/runs.tsv, and a later run of
# the same head names the earlier failures, just above its RESULT line.
# A fix that lowers a wrong level (RFC 0018) names each weaker line in examples/WEAKER: see check-examples.rb.
# Then follow-working-from-a-spec.py follows the guide's chapter docs/how-to/work-from-a-spec.md: it runs each command that
# the page shows, and compares each output (#185). It needs Java, like the tests of pinky-tla.
# The last line always starts with "RESULT PASS" or "RESULT FAIL: <why>". Read it, and the exit code, before saying anything.
# Read the PR's diff before running it. Prints the result; post it on the PR before merging.
set -euo pipefail
runs="$HOME/.local/share/pinky-check-pr/runs.tsv"
# Keeps a result beside the others of the same head, once the head is known.
record() { [ -n "${full:-}" ] || return 0; mkdir -p "$(dirname "$runs")"; printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M')" "$n" "$full" "$1" "${dir:-}" >> "$runs"; }
fail() { echo "$1"; record "RESULT FAIL: $1"; echo "RESULT FAIL: $1"; exit 1; }
trap 'rc=$?; [ $rc -ne 0 ] && [ -z "${done:-}" ] && record "RESULT FAIL: stopped early (exit $rc)" && echo "RESULT FAIL: check-pr.sh stopped early (exit $rc)"' EXIT
quick=""; if [ "${1:-}" = --quick ]; then quick=1; shift; [ $# -eq 2 ] || { done=1; fail "usage: check-pr.sh --quick PR_NUMBER HEAD"; }; fi
n=${1:?usage: check-pr.sh [--quick] PR_NUMBER [HEAD [DIR]]}
want=${2:-}
local_dir=${3:-}
if [ -n "$local_dir" ]; then local_dir=$(cd "$local_dir" && git rev-parse --show-toplevel); want=$(git -C "$local_dir" rev-parse --verify "$want^{commit}"); set -- "$n" "$want" "$local_dir"; fi
java="$HOME/.cache/pinky-maintainer/probes/0016/jre/jdk-21.0.13.1+2-jre/Contents/Home"
if [ -z "${JAVA_HOME:-}" ] && [ -d "$java" ]; then export JAVA_HOME="$java"; fi
repo=sophiedeziel/pinky
self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
# PINKY_BOT picks whose token reads the repo (default: maintainer), so a lead can run the same check.
export GH_TOKEN=$("$HOME/.ultimate/bin/bot-token" "${PINKY_BOT:-maintainer}" pinky)
# Clones the repo into a new folder and merges the PR into the current main there.
dir=$(mktemp -d /tmp/pinky-pr-$n.XXXXXX)
git clone -q "https://x-access-token:$GH_TOKEN@github.com/$repo.git" "$dir"
cd "$dir"
git remote set-url origin "https://github.com/$repo.git"
if [ -n "$local_dir" ]; then git fetch -q "$local_dir" HEAD:pr
else git fetch -q "https://x-access-token:$GH_TOKEN@github.com/$repo.git" "pull/$n/head:pr"; fi
head=$(git rev-parse --short pr); base=$(git rev-parse --short main); full=$(git rev-parse pr)
if [ -n "$want" ] && [ "$(git rev-parse -q --verify "$want^{commit}" || true)" != "$(git rev-parse pr)" ]; then
  if [ -n "$local_dir" ]; then echo "Next: name the commit that is checked out there."; else echo "Next: push first, then start this in a later step, with the head you pushed."; fi; done=1; fail "${local_dir:-PR #$n} is at $head, not at $want"
fi
git -c user.name=check -c user.email=check@localhost merge -q --no-edit pr || { echo "Next: ask the author to merge main into the branch."; done=1; fail "PR #$n ($head) does not merge cleanly into main ($base)"; }
if [ -z "$quick" ] && [ -z "${PINKY_CHECK_LOCKED:-}" ]; then
  changed=$(git diff --name-only "$base...$head")
  if [ -n "$changed" ] && ! grep -qv '^rfc/' <<< "$changed"; then
    echo "PR #$n at $head, merged with main at $base: only rfc/ changed, so no test was run."
    done=1; record "RESULT PASS (rfc/ only, no tests run)"; echo "RESULT PASS (rfc/ only, no tests run)"; exit 0
  fi
  # A library is a top-level folder with a gemspec of its name (RFC 0005); an existing example is one that main has.
  libraries=$(while read -r file; do top=${file%%/*}; if [ -f "$top/$top.gemspec" ]; then echo "$top"; fi; done <<< "$changed" | sort -u)
  examples=$(sed -nE 's#^examples/([^/]+)/.*#\1#p' <<< "$changed" | sort -u | while read -r name; do if git cat-file -e "$base:examples/$name" 2>/dev/null; then echo "$name"; fi; done)
  if [ -n "$libraries" ] && [ -n "$examples" ]; then
    echo "Next: move the change to examples/ into a pull request of its own, since one that changes a library could hide its own weakening there."
    done=1; fail "PR #$n changes $(echo $libraries | sed 's/ /, /g') and the existing example $(echo $examples | sed 's/ /, /g')"
  fi
  # One full check at a time on this machine, whoever starts it: rake test uses every core, so two at once only slow each
  # other. main can move during the wait, so the check starts again from a new clone once it has the lock.
  cd /; rm -rf "$dir"
  lock=/tmp/pinky-check-pr.lock
  lockf -k -s -t 0 "$lock" true || echo "Another full check is running. This one starts when it ends."
  PINKY_CHECK_LOCKED=1 exec lockf -k "$lock" "$self" "$@"
fi
unset GH_TOKEN PINKY_CHECK_LOCKED
# Ruby's own folder first, not asdf's shims: something on this machine rebuilds them now and then, and while `bundle` is
# missing there, macOS's Ruby 2.6 takes its place.
ruby="$HOME/.asdf/installs/ruby/3.4.4/bin"
[ -x "$ruby/bundle" ] || { done=1; fail "no Ruby 3.4.4 with bundle in $ruby"; }
export PATH="$ruby:$PATH"
secrets="(deny file-read* (subpath \"$HOME/.ultimate/bots\") (subpath \"$HOME/.ssh\") (subpath \"$HOME/.config/gh\") (literal \"$HOME/.local/share/gem/credentials\") (subpath \"$HOME/.gem\"))"
# A Gemfile is Ruby, so installing runs the PR's code: keep the keys out of reach, allow the network for gems.
sandbox-exec -p "(version 1)(allow default)$secrets" bundle install --quiet || { done=1; fail "bundle install failed"; }
profile="(version 1)(allow default)(deny network*)(allow network* (local unix))$secrets"
code=0
summary=""
tasks="test types"; if [ -n "$quick" ]; then tasks="alone types"; fi
for task in $tasks; do
  log="$dir/check-$task.log"
  from=$SECONDS
  if sandbox-exec -p "$profile" bundle exec rake "$task" > "$log" 2>&1; then result=0; else result=$?; code=1; fi
  took=$((SECONDS - from))
  tail -n 25 "$log"
  echo
  summary="$summary${summary:+; }bundle exec rake $task exited $result"
  skips=$(sed -nE 's/^pinky-[a-z]+: .* ([0-9]+) skips.*$/\1/p' "$log" | awk '{ n += $1 } END { print n + 0 }')
  if [ "$skips" -gt 0 ]; then code=1; summary="$summary with $skips skipped tests"; fi
  if [ "$task" = test ]; then
    slowest=$(sed -nE 's/^(ok|FAILED) +([0-9.]+) s +(.*)$/\2 s \3/p' "$log" | sort -rn | head -1 || true)
    echo "Tests took $took s; the slowest file: ${slowest:-not known}. Load now:$(uptime | sed 's/.*averages*://')"
  fi
done
if [ -z "$quick" ]; then
  work="$dir/examples-run"; mkdir "$work"
  from=$SECONDS
  if PINKY_SANDBOX="$profile" PINKY_GH="$HOME/.ultimate/bin/gh-as ${PINKY_BOT:-maintainer}" ruby "$(dirname "$self")/check-examples.rb" "$dir" "$base" "$work" > "$dir/check-examples.log" 2>&1; then result=0; else result=$?; code=1; fi
  cat "$dir/check-examples.log"
  echo "The examples took $((SECONDS - from)) s."
  echo
  summary="$summary; check-examples.rb exited $result"
  from=$SECONDS
  if sandbox-exec -p "$profile" python3 "$(dirname "$self")/follow-working-from-a-spec.py" "$dir" --offline > "$dir/check-chapter.log" 2>&1; then result=0; else result=$?; code=1; fi
  grep -vE '^(ok|ran|wrote|shown) ' "$dir/check-chapter.log" | tail -n 40
  echo "The chapter took $((SECONDS - from)) s."
  echo
  summary="$summary; follow-working-from-a-spec.py exited $result"
fi
# The failures of earlier runs of this same head, so that a pass never hides one.
earlier=0; if [ -f "$runs" ]; then earlier=$(awk -F'\t' -v head="$full" '$3 == head && $4 ~ /^RESULT FAIL/' "$runs" | wc -l | tr -d ' '); fi
if [ "$earlier" -gt 0 ]; then
  echo "Earlier runs of this head that failed: $earlier, in $runs:"
  awk -F'\t' -v head="$full" '$3 == head && $4 ~ /^RESULT FAIL/ { print "  " $1 ": " $4 " (logs: " $5 ")" }' "$runs"
  echo "Next: explain each on the PR before the merge. A check that fails now and then may have found a real race."
fi
echo "PR #$n at $head, merged with main at $base: $summary (sandboxed, no network${local_dir:+; head taken from $local_dir}). Logs: $dir/check-*.log"
# What the PR lowers on purpose (by an RFC or examples/WEAKER), and the earlier failures, stand just above the verdict,
# where whoever merges reads them.
# The verdict itself stays a plain line, which merge scripts compare whole.
if [ -z "$quick" ]; then grep -E '^(Weaker on purpose, accepted|.*accepted in examples/WEAKER|.*listed in rfc/)' "$dir/check-examples.log" || true; fi
if [ "$earlier" -gt 0 ]; then echo "This head failed $earlier earlier $([ "$earlier" -eq 1 ] && echo time || echo times): listed above."; fi
done=1
if [ $code -eq 0 ]; then verdict="RESULT ${quick:+QUICK }PASS"; else verdict="RESULT FAIL: $summary"; fi
record "$verdict"
echo "$verdict"
exit $code
