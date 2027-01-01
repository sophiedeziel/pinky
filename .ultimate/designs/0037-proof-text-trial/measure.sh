#!/usr/bin/env bash
# measure.sh PINKY_DIR OUT_DIR APP... : copies each app (git archive of HEAD), points it at PINKY_DIR, runs run_app.rb
# with the Z3 logger. Read-only on the apps.
set -uo pipefail
pinky=$1 out=$2; shift 2
here=$(cd "$(dirname "$0")" && pwd)
export PATH=/opt/homebrew/bin:$PATH
unset BUNDLE_GEMFILE BUNDLE_APP_CONFIG RUBYOPT RUBYLIB
mkdir -p "$out"
for app in "$@"; do
  to=$out/copy-$app; rm -rf "$to"; mkdir -p "$to"
  git -C ~/dev/$app archive HEAD | tar -x -C "$to"
  ruby -e 'file, pinky = ARGV; text = File.read(file)
    paths = "gem \"pinky-core\", path: \"#{pinky}/pinky-core\"\ngem \"pinky-cli\", path: \"#{pinky}/pinky-cli\", require: false\n"
    text.sub!(/^git "https:\/\/github\.com\/sophiedeziel\/pinky\.git".*?^end\n/m, paths) or abort "no git block"
    File.write(file, text)' "$to/Gemfile" "$pinky"
  (cd "$to" && bundle install --quiet) > "$out/$app.bundle.log" 2>&1 || { echo "$app: bundle failed"; continue; }
  rm -f "$out/$app.jsonl"
  start=$(date +%s)
  (cd "$to" && Z3LOG="$out/$app.jsonl" RUBYOPT="-r$here/log_z3.rb" bundle exec ruby "$here/run_app.rb") > "$out/$app.log" 2>&1
  echo "$app at $(git -C ~/dev/$app log -1 --format=%h): exit $? in $(( $(date +%s) - start )) s: $(tail -1 "$out/$app.log")"
done
