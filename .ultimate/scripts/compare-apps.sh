#!/usr/bin/env bash
# compare-apps.sh [--short-searches] [--runs N] [--with-printers] REF [APP...]
# Says whether REF gives the apps the same levels and reasons as main, and what it costs in CPU.
# Each app is a copy of its committed HEAD (git archive), checked as `pnk check` checks it, with its own pinky.yml, once
# against main and once against REF, in alternating order. Nothing is written in the apps' folders.
#   --short-searches  steps 2 and 1 of each kind: faster, for levels only, never a cost.
#   --runs N          runs of each side (default 2, so that each goes first once).
#   --with-printers   also check printfarm's Printers. Its one long run took 85 minutes and then crashed (#220), so raise
#                     TIMEOUT too.
# Env: PINKY_REPO (default ~/dev/pinky), BASE (default: where REF left origin/main, so that newer changes of main don't count as REF's), APPS_DIR (default ~/dev), TIMEOUT (seconds for one
# check of one app, default 2400).
# The last line is RESULT SAME (exit 0), RESULT DIFFERENT (exit 1) or RESULT FAIL: why (exit 2).
# Not compared: which guards never refused a call, which can change from one run to the next (#235).
set -uo pipefail

repo=${PINKY_REPO:-$HOME/dev/pinky}
base_ref=${BASE:-}
apps_dir=${APPS_DIR:-$HOME/dev}
limit=${TIMEOUT:-2400}
short=0 runs=2 printers=0 work="" verdict=""
failures=()

finish() {
  local code=$?
  [ -n "$work" ] && rm -rf "$work/apps" "$work/main" "$work/ref"
  case $verdict in
    SAME) rm -rf "$work"; echo "RESULT SAME"; exit 0 ;;
    DIFFERENT) echo "The facts and logs are in $work/out."; echo "RESULT DIFFERENT"; exit 1 ;;
    FAIL*) [ -n "$work" ] && echo "The facts and logs are in $work/out."; echo "RESULT $verdict"; exit 2 ;;
    *) echo "RESULT FAIL: stopped early (exit $code)"; exit 2 ;;
  esac
}
trap finish EXIT
fail() { verdict="FAIL: $1"; exit 2; }

while [ $# -gt 0 ]; do
  case $1 in
    --short-searches) short=1 ;;
    --runs) runs=${2:?--runs takes a number}; shift ;;
    --with-printers) printers=1 ;;
    -*) fail "no option $1" ;;
    *) break ;;
  esac
  shift
done
[ $# -ge 1 ] || fail "usage: compare-apps.sh [--short-searches] [--runs N] [--with-printers] REF [APP...]"
ref=$1; shift
if [ $# -gt 0 ]; then apps=("$@"); else apps=(chirp tickoff storefront printfarm); fi
case $runs in ''|*[!0-9]*|0) fail "--runs takes a number from 1" ;; esac

export PATH=/opt/homebrew/bin:$PATH
unset BUNDLE_GEMFILE BUNDLE_APP_CONFIG RUBYOPT RUBYLIB
command -v z3 >/dev/null || fail "no z3"

[ -n "$base_ref" ] || base_ref=$(git -C "$repo" merge-base origin/main "$ref") || fail "$ref and origin/main have no common commit"
base_sha=$(git -C "$repo" rev-parse -q --verify "$base_ref^{commit}") || fail "$repo has no commit $base_ref"
ref_sha=$(git -C "$repo" rev-parse -q --verify "$ref^{commit}") || fail "$repo has no commit $ref"
work=$(mktemp -d /tmp/compare-apps.XXXXXX) || fail "no temporary folder"
mkdir -p "$work/main" "$work/ref" "$work/apps" "$work/out"
git -C "$repo" archive "$base_sha" | tar -x -C "$work/main" || fail "could not copy $base_ref"
git -C "$repo" archive "$ref_sha" | tar -x -C "$work/ref" || fail "could not copy $ref"
echo "main: $base_ref at ${base_sha:0:7}"
echo "ref:  $ref at ${ref_sha:0:7}"
if [ $short = 1 ]; then echo "SHORT SEARCHES (steps 2, 1 of each kind): levels only, not a cost."
else echo "Each app's own settings (pinky.yml)."; fi

# The check of one app, as data: one line for each rule, vacuity finding, claim and finding of the search.
cat > "$work/facts.rb" <<'RUBY'
require "json"
require "pinky-cli"
out, lib = ARGV
short = ENV["SHORT"] == "1"
check = Pinky::Internal::CLI::Check
check.load_app
planned = check.planned(nil)
planned = planned.reject { |one| one.together.any? { |mod| mod.name == "Printers" } } if ENV["PRINTERS"] == "0"
planned = planned.map { |one| one.with(bounds: one.bounds.with(steps: 2, per_kind: 1)) } if short
cpu = -> { Process.times.then { |t| t.utime + t.stime + t.cutime + t.cstime } }
from = cpu.call
checked = check.results(planned)
spent = cpu.call - from
clean = ->(text) { text.to_s.gsub(Dir.pwd, "APP").gsub(lib, "PINKY").gsub(/#<[^>]*0x\h+[^>]*>/, "#<>") }
lines = []
never = []
checked.each do |one|
  at = one.together.map(&:name).join(",")
  levels = one.levels
  levels.rules.each do |g|
    lines << ["rule", at, g.on.name, clean[g.sentence], g.level, g.expected, g.pinkys, g.pass?, clean[g.reason],
              g.problems.map { |p| clean[p] }, g.notes.map { |n| clean[n] }]
  end
  levels.vacuous.each do |v|
    (v.what == :never_refuses ? never : lines) << ["vacuous", at, v.what, v.on.name, clean[v.message]]
  end
  one.proof.claims.each do |c|
    steps = c.steps.map { |s| [s.operation&.name, s.findings.map { |f| [f.kind, clean[f.message]] }, s.gaps.map { |g| clean[g.message] }] }
    lines << ["claim", at, c.on.name, c.proved?, steps.sort_by(&:to_s)]
  end
  search = one.search
  lines << ["search", at, search.states, search.exhausted, search.steps_covered, search.findings.map { |f| [f.kind, clean[f.message]] }.sort_by(&:to_s)]
  lines << ["no answer", at, clean[levels.unsteady.reason]] if levels.unsteady
end
File.write("#{out}.facts", lines.map { |line| "#{JSON.generate(line)}\n" }.sort.join)
File.write("#{out}.never", never.map { |line| "#{JSON.generate(line)}\n" }.sort.join)
# Written last: a check that stopped has none.
File.write("#{out}.done", "#{lines.count { |line| line.first == "rule" }} #{spent.round(1)}\n")
RUBY

load_now() { uptime | sed 's/.*averages*: //'; }

# Copies an app, and points its Gemfile at one side's Pinky.
prepare() { # app side
  local from=$apps_dir/$1 to=$work/apps/$1-$2
  mkdir -p "$to" && git -C "$from" archive HEAD | tar -x -C "$to" || return 1
  ruby -e 'file, pinky = ARGV
    text = File.read(file)
    paths = "gem \"pinky-core\", path: \"#{pinky}/pinky-core\"\ngem \"pinky-cli\", path: \"#{pinky}/pinky-cli\", require: false\n"
    text.sub!(/^git "https:\/\/github\.com\/sophiedeziel\/pinky\.git".*?^end\n/m, paths) or abort "no git block for Pinky in the Gemfile"
    File.write(file, text)' "$to/Gemfile" "$work/$2" || return 1
  (cd "$to" && bundle install --quiet)
}

different=0
turn=0
for app in "${apps[@]}"; do
  echo
  if ! git -C "$apps_dir/$app" rev-parse -q --verify HEAD >/dev/null 2>&1; then
    echo "$app: no repository at $apps_dir/$app"; failures+=("$app has no repository"); continue
  fi
  dirty=$(git --no-optional-locks -C "$apps_dir/$app" status --porcelain | wc -l | tr -d ' ')
  echo "$app at $(git -C "$apps_dir/$app" log -1 --format=%h)$([ "$dirty" != 0 ] && echo " (its $dirty uncommitted changes are left out)")"
  [ "$app" = printfarm ] && [ $printers = 0 ] && echo "  printfarm's Printers is LEFT OUT: it takes more than an hour, and crashed once (#220). --with-printers checks it."
  ready=1
  for side in main ref; do
    prepare "$app" $side > "$work/out/$app-$side.bundle.log" 2>&1 || { echo "  $side: could not prepare the copy: $(tail -2 "$work/out/$app-$side.bundle.log")"; ready=0; }
  done
  [ $ready = 1 ] || { failures+=("$app could not be prepared"); continue; }
  broken=0
  for run in $(seq 1 "$runs"); do
    if [ $((turn % 2)) = 0 ]; then order="main ref"; else order="ref main"; fi
    turn=$((turn + 1))
    for side in $order; do
      out=$work/out/$app-$side-$run
      { (cd "$work/apps/$app-$side" && SHORT=$short PRINTERS=$printers perl -e 'alarm shift; exec @ARGV' "$limit" \
           bundle exec ruby "$work/facts.rb" "$out" "$work/$side") > "$out.log" 2>&1; } 2>/dev/null
      code=$?
      if [ $code != 0 ] || [ ! -f "$out.done" ]; then
        why="exit $code"; [ $code = 142 ] && why="still running after $limit s"
        said=$(grep -m2 -E "Error|doesn't load|^Next:" "$out.log") || said=$(grep -v '^[[:space:]]*$' "$out.log" | tail -3)
        echo "  run $run $side: DID NOT FINISH ($why)"
        [ -n "$said" ] && cut -c1-200 <<< "$said" | sed 's/^/    /'
        broken=1
        continue
      fi
      read -r rules cpu < "$out.done"
      if [ $short = 1 ]; then echo "  run $run $side: $rules rules (levels only, not a cost)"
      else echo "  run $run $side: $rules rules, $cpu s CPU, load $(load_now)"; fi
      if grep -q '^\["no answer"' "$out.facts"; then
        echo "  run $run $side: NO ANSWER: $(grep -m1 '^\["no answer"' "$out.facts" | cut -c1-200)"; broken=1
      fi
    done
    [ $broken = 0 ] || break
    a=$work/out/$app-main-$run b=$work/out/$app-ref-$run
    count_a=$(cut -d' ' -f1 "$a.done") count_b=$(cut -d' ' -f1 "$b.done")
    if [ "$count_a" = 0 ] || [ "$count_a" != "$count_b" ]; then
      echo "  run $run: RULE COUNTS DIFFER OR ARE ZERO: main $count_a, ref $count_b"; broken=1
    fi
    if ! cmp -s "$a.facts" "$b.facts"; then
      different=1
      echo "  run $run: DIFFERENT ($(diff "$a.facts" "$b.facts" | grep -c '^<') lines of main, $(diff "$a.facts" "$b.facts" | grep -c '^>') of ref):"
      diff "$a.facts" "$b.facts" | grep '^[<>]' | head -12 | cut -c1-260 | sed 's/^/    /'
    fi
    cmp -s "$a.never" "$b.never" || echo "  run $run: note, the guards that never refused differ (#235, not counted)"
    [ $broken = 0 ] || break
  done
  if [ $broken = 1 ]; then failures+=("$app"); continue; fi
  [ $short = 1 ] && continue
  ruby -e 'out, app = ARGV
    main, ref = %w[main ref].map { |side| Dir["#{out}/#{app}-#{side}-*.done"].map { |f| File.read(f).split.last.to_f } }
    said = ->(all) { all.minmax.uniq.join(" to ") }
    mean = ->(all) { all.sum / all.size }
    printf "  CPU: main %s s, ref %s s (%+.0f%%)\n", said[main], said[ref], 100 * (mean[ref] / mean[main] - 1)' "$work/out" "$app"
done

echo
if [ ${#failures[@]} -gt 0 ]; then verdict="FAIL: $(IFS=';'; echo "${failures[*]}")"
elif [ $different = 1 ]; then verdict=DIFFERENT
else verdict=SAME; fi
