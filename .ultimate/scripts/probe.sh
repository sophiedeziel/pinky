#!/usr/bin/env bash
# probe.sh new PR        makes a folder with main/ and head/ (the PR merged with main), and prints its path.
# probe.sh new --commit SHA   the same for a commit that isn't pushed, from any worktree of ~/dev/pinky.
# probe.sh run DIR APP COMMAND...   runs `pnk COMMAND` on a copy of APP, on each side, and prints exit code and output.
# An app that loads on neither side, or that has no module, is INVALID (exit 3): its runs show nothing.
# When it loads on one side only, that is said, and may be the finding.
# The PR's code runs sandboxed as in check-pr.sh: no keys, no network. LIMIT is the seconds for one run (default 60),
# RUNS how often each side runs, each time on a new copy of APP (default 1), and RUBY the ruby to use (default: the repo's).
set -euo pipefail
ruby=${RUBY:-$(cd "$HOME/dev/pinky" && ruby -e 'print RbConfig.ruby')}
case ${1:-} in
new)
  n=${2:?usage: probe.sh new PR}; cd "$HOME/dev/pinky"
  ref=refs/tmp/probe-$n-$$; trap 'git update-ref -d "$ref"' EXIT
  git fetch -q origin main
  if [ "$n" = --commit ]; then n=$(git rev-parse --short "${3:?usage: probe.sh new --commit SHA}^{commit}"); git update-ref "$ref" "$n"
  else git fetch -q origin "+pull/$n/head:$ref"; fi
  main=$(git rev-parse origin/main); head=$(git rev-parse "$ref")
  tree=$(git merge-tree --write-tree "$main" "$head") || { echo "INVALID: #$n conflicts with main"; exit 3; }
  dir=$(mktemp -d "/tmp/pinky-probe-$n.XXXXXX"); mkdir "$dir/main" "$dir/head"
  git archive "$main" | tar x -C "$dir/main"; git archive "$tree" | tar x -C "$dir/head"
  echo "#$n at ${head:0:7}, merged with main at ${main:0:7}"; echo "$dir" ;;
run)
  dir=$(cd "${2:?usage: probe.sh run DIR APP COMMAND...}" && pwd -P); app=$(cd "${3:?no app}" && pwd -P); shift 3
  profile="(version 1)(allow default)(deny network*)(allow network* (local unix))(deny file-read* (subpath \"$HOME/.ultimate/bots\") (subpath \"$HOME/.ssh\") (subpath \"$HOME/.config/gh\") (literal \"$HOME/.local/share/gem/credentials\") (subpath \"$HOME/.gem\"))"
  work=$(mktemp -d "$dir/run.XXXXXX")
  on() { # side command...
    local side=$1; shift
    (cd "$work/$side" && env -u RUBYOPT -u BUNDLE_GEMFILE RUBYLIB="$dir/$side/pinky-core/lib:$dir/$side/pinky-cli/lib:$dir/$side/pinky-tla/lib" \
      sandbox-exec -p "$profile" timeout -k 2 "${LIMIT:-60}" "$ruby" "$@" 2>&1)
  }
  loads=""
  for side in main head; do
    cp -R "$app" "$work/$side"
    if said=$(on $side -e 'require "pinky-cli"; c = Pinky::Internal::CLI::Check; c.load_app; abort "no module" if c.planned(nil).empty?'); then loads="$loads $side"
    elif [ $? -ge 124 ]; then echo "[$side] HANGS OR IS KILLED while it loads (limit ${LIMIT:-60} s)"
    else echo "[$side] doesn't load: $(head -3 <<< "$said" | cut -c1-240)"; fi
  done
  [ -n "$loads" ] || { echo "INVALID: the app loads on neither side"; exit 3; }
  [ "$loads" = " main head" ] || echo "LOADS ONLY ON$loads"
  for run in $(seq "${RUNS:-1}"); do for side in $loads; do
    rm -rf "${work:?}/$side"; cp -R "$app" "$work/$side"
    code=0; on $side "$dir/$side/pinky-cli/exe/pnk" "$@" > "$work/$side-$run.out" || code=$?
    why=""; case $code in 124|137) why=" (stopped after ${LIMIT:-60} s)" ;; esac
    echo "[$side] run $run exit $code$why: $work/$side-$run.out"; tail -n 6 "$work/$side-$run.out" | cut -c1-240
  done; done ;;
*) echo "usage: probe.sh new PR | probe.sh run DIR APP COMMAND..."; exit 2 ;;
esac
