#!/usr/bin/env bash
# plant.sh COMMIT FAULTS.yml [SINCE]: puts each fault into a throwaway copy of exactly COMMIT, one at a time, and says whether
# the tests see it. With SINCE, another commit, it only tries the faults whose file, or a test file of theirs, changed since.
#   tests:                                   # for the faults that name none; each line is a test file, with its options
#     - pinky-cli/test/contract_test.rb -n /linked/
#   faults:
#     - { name: the limit is ignored, file: pinky-cli/lib/a.rb, from: "if over?", to: "if false" }
#     - { name: no bounds, file: pinky-core/lib/b.rb, from: "a", to: "b", tests: [pinky-core/test/b_test.rb] }
# The tests first run without a fault. If one fails, is skipped, or none runs, it stops: "caught" would mean nothing.
# Each fault gets one result, and only the first counts as caught:
#   caught       a test failed, and is named
#   NOT CAUGHT   every test passed
#   NOT APPLIED  `from` isn't in the file exactly once, or the tests stopped without a named failure (it doesn't load, say)
#   TIMEOUT      a test file took over LIMIT seconds (default 300)
#   SKIPPED      no test failed, but one was skipped, so it checked nothing
# The tests run sandboxed as in check-pr.sh (no keys, no network), at the lowest priority, and don't take its lock.
# The last line has the five counts, and how many faults SINCE left out. Exit code: 0 when every fault that was tried is
# caught, 3 when SINCE left none to try, else 1.
set -euo pipefail
[ $# -eq 2 ] || [ $# -eq 3 ] || { echo "usage: plant.sh COMMIT FAULTS.yml [SINCE]"; exit 2; }
faults=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
cd "$HOME/dev/pinky"
commit=$(git rev-parse --verify "$1^{commit}")
java="$HOME/.cache/pinky-maintainer/probes/0016/jre/jdk-21.0.13.1+2-jre/Contents/Home"
if [ -z "${JAVA_HOME:-}" ] && [ -d "$java" ]; then export JAVA_HOME="$java"; fi
dir=$(cd "$(mktemp -d /tmp/pinky-plant.XXXXXX)" && pwd -P); mkdir "$dir/copy"
trap 'rm -rf "$dir/copy"' EXIT
if [ -n "${3:-}" ]; then since=$(git rev-parse --verify "$3^{commit}"); git diff --name-only --no-renames "$since" "$commit" > "$dir/changed"; fi
git archive "$commit" | tar x -C "$dir/copy"
echo "Commit ${commit:0:7}. Logs: $dir/*.log"
export PLANT_PROFILE="(version 1)(allow default)(deny network*)(allow network* (local unix))(deny file-read* (subpath \"$HOME/.ultimate/bots\") (subpath \"$HOME/.ssh\") (subpath \"$HOME/.config/gh\") (literal \"$HOME/.local/share/gem/credentials\") (subpath \"$HOME/.gem\"))"
nice -n 19 ruby - "$dir" "$faults" <<'RUBY'
require "yaml"
require "shellwords"
$stdout.sync = true
DIR, list = ARGV
LIMIT = Integer(ENV.fetch("LIMIT", "300"))
plan = YAML.safe_load_file(list)
all = plan.fetch("faults").map { |fault| fault.merge("tests" => (fault["tests"] || plan["tests"]).to_a.map(&:shellsplit)) }
abort "RESULT FAIL: the list has no fault, or one without a test" if all.empty? || all.any? { |fault| fault["tests"].empty? }
changed = File.readlines("#{DIR}/changed", chomp: true) if File.file?("#{DIR}/changed")
faults = changed ? all.select { |fault| [fault.fetch("file"), *fault["tests"].map(&:first)].intersect?(changed) } : all
left_out = all.size - faults.size
puts "RESULT NONE: no file of the #{all.size} faults changed, so none was tried" or exit 3 if faults.empty?

# Runs the test files in turn, up to the first that doesn't pass. Returns :passed, :failed, :stopped, :timeout or :skipped, and why.
def try(label, tests)
  tests.each_with_index do |(file, *options), index|
    log = "#{DIR}/#{label}-#{index}.log"
    libs = %w[core cli tla].map { |name| "-Ipinky-#{name}/lib" } << "-I#{file[%r{\A.*?test(?=/)}]}"
    system({ "RUBYOPT" => nil, "BUNDLE_GEMFILE" => nil }, "sandbox-exec", "-p", ENV.fetch("PLANT_PROFILE"), "timeout", "-k", "2", LIMIT.to_s,
           "bundle", "exec", "ruby", *libs, file, *options, chdir: "#{DIR}/copy", in: File::NULL, out: log, err: %i[child out])
    code = $?.exitstatus || 128 + $?.termsig
    said = File.read(log).scrub
    return [:timeout, "#{file}, after #{LIMIT} s"] if [124, 137].include?(code)

    failed = said.scan(/^\s*\d+\) (?:Failure|Error):\n([\w:]+#test_[^\s:\[]+)/).flatten.uniq
    return [:failed, failed.join(", ")] if code != 0 && failed.any?
    return [:stopped, "#{file} exited #{code} and named no failed test: #{log}"] if code != 0
    return [:stopped, "#{file} ran no test: #{log}"] unless said.match?(/^[1-9]\d* runs, /)

    skips = said[/^\d+ runs, .* (\d+) skips/, 1].to_i
    return [:skipped, "#{skips} in #{file}: #{log}"] if skips.positive?
  end
  [:passed, nil]
end

started = Time.now
result, why = try("no-fault", faults.flat_map { |fault| fault["tests"] }.uniq)
abort "RESULT FAIL: the tests don't pass without a fault, so none was tried (#{result}: #{why})" unless result == :passed
puts "Without a fault: passed in #{(Time.now - started).round} s"

NAMES = { failed: "caught", passed: "NOT CAUGHT", stopped: "NOT APPLIED", timeout: "TIMEOUT", skipped: "SKIPPED" }.freeze
counts = NAMES.values.to_h { |name| [name, 0] }
faults.each.with_index(1) do |fault, number|
  path = File.join(DIR, "copy", fault.fetch("file"))
  source = File.file?(path) ? File.read(path) : ""
  times = source.scan(fault.fetch("from")).size
  if times == 1
    File.write(path, source.sub(fault["from"]) { fault.fetch("to") })
    result, why = try(number, fault["tests"])
    File.write(path, source)
  else
    result, why = :stopped, "the text is there #{times} times in #{fault["file"]}"
  end
  counts[NAMES.fetch(result)] += 1
  puts "#{number}. #{NAMES.fetch(result)}: #{fault.fetch("name")}#{" (#{why})" if why}"
end
passed = counts["caught"] == faults.size
puts "RESULT #{passed ? "PASS" : "FAIL"}: #{counts.map { |name, count| "#{count} #{name}" }.join(", ")}#{", #{left_out} left out: their files didn't change" if left_out.positive?}"
exit passed
RUBY
