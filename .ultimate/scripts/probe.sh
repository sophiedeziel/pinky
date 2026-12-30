#!/usr/bin/env bash
# probe.sh new PR        makes a folder with main/ and head/ (the PR merged with main), and prints its path.
# probe.sh run DIR APP COMMAND...   runs `pnk COMMAND` on a copy of APP, on each side, and prints exit code and output.
# An app that loads on neither side, or that has no module, is INVALID (exit 3): its runs show nothing.
# When it loads on one side only, that is said, and may be the finding.
# The PR's code runs sandboxed as in check-pr.sh: no keys, no network. LIMIT is the seconds for one run (default 60).
set -euo pipefail
ruby=$(cd "$HOME/dev/pinky" && ruby -e 'print RbConfig.ruby')
case ${1:-} in
new)
  n=${2:?usage: probe.sh new PR}; cd "$HOME/dev/pinky"
  ref=refs/tmp/probe-$n-$$; trap 'git update-ref -d "$ref"' EXIT
  git fetch -q origin main; git fetch -q origin "+pull/$n/head:$ref"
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
    else echo "[$side] doesn't load: $(head -3 <<< "$said" | cut -c1-240)"; fi
  done
  [ -n "$loads" ] || { echo "INVALID: the app loads on neither side"; exit 3; }
  [ "$loads" = " main head" ] || echo "LOADS ONLY ON$loads"
  for side in $loads; do
    code=0; on $side "$dir/$side/pinky-cli/exe/pnk" "$@" > "$work/$side.out" || code=$?
    why=""; case $code in 124|137) why=" (stopped after ${LIMIT:-60} s)" ;; esac
    echo "[$side] exit $code$why: $work/$side.out"; tail -n 6 "$work/$side.out" | cut -c1-240
  done ;;
*) echo "usage: probe.sh new PR | probe.sh run DIR APP COMMAND..."; exit 2 ;;
esac
