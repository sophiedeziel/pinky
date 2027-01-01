# frozen_string_literal: true

# check-examples.rb CLONE BASE WORK: runs Pinky's example apps (examples/) for check-pr.sh, as RFC 0005 and RFC 0009 ask.
# CLONE is a clone whose HEAD is the PR merged into main, and BASE is the commit of main. WORK is an empty folder for the runs.
# Each example of main runs twice, as it is on main: with main's libraries, then with the PR's. The second run starts from
# the contracts of the first, as an app does when it upgrades, and `pnk diff` compares the two. A breaking or weakening
# change fails, unless an accepted RFC on main lists it under Contract changes or Rule changes: its line as pnk diff prints
# it, "Module: where: message", anywhere in those sections. An example that only the PR has runs once, with the PR's
# libraries, and is compared with nothing.
# Each run of the PR's libraries must load them from the PR's folder: a file of Pinky from anywhere else fails it.
# Every command runs in the sandbox that PINKY_SANDBOX names, with no network. bundle install takes the gems that check-pr.sh
# installed already (--local). An empty PINKY_SANDBOX means the sandbox that this script already runs in, as in plant.sh.
# It reads no app's repository: only this clone. The last line starts with "Examples: passed" or "Examples: failed".
require "fileutils"
require "json"

abort "usage: check-examples.rb CLONE BASE WORK" unless ARGV.size == 3
CLONE, WORK = ARGV.values_at(0, 2).map { |path| File.realpath(path) }
BASE = ARGV.fetch(1)
LIMIT = Integer(ENV.fetch("EXAMPLE_LIMIT", "600"))
$stdout.sync = true

def git(*args) = IO.popen(["git", "-C", CLONE, *args], err: File::NULL, &:read)
def examples(ref) = git("ls-tree", "--name-only", "#{ref}:examples").split("\n").select { |name| git("cat-file", "-t", "#{ref}:examples/#{name}/app.rb") == "blob\n" }

# One tree per side: main as it is, and the PR with main's examples in place of its own. Only examples that main lacks
# come from the PR.
def tree(name, ref, paths = [])
  dir = File.join(WORK, name)
  FileUtils.mkdir_p(dir)
  system("git -C #{CLONE} archive #{ref} #{paths.join(" ")} | tar x -C #{dir}", exception: true)
  dir
end

ours = examples(BASE)
theirs = examples("HEAD") - ours
main = tree("main", BASE)
pr = tree("pr", "HEAD")
FileUtils.rm_rf(File.join(pr, "examples"))
tree("pr", BASE, ["examples"]) if ours.any?
tree("pr", "HEAD", theirs.map { |name| "examples/#{name}" }) if theirs.any?

HOOK = File.join(WORK, "loaded.rb")
# Each Ruby that the run starts writes the Pinky files it loaded, so the check sees which code ran.
File.write(HOOK, <<~RUBY)
  at_exit { File.write(ENV.fetch("PINKY_LOADED_TO"), $LOADED_FEATURES.grep(/pinky/i).join("\\n") + "\\n", mode: "a") }
RUBY
CLEAN = ENV.keys.grep(/\A(BUNDLE|BUNDLER|RUBY|GEM)/).to_h { |key| [key, nil] }

# Runs one command in an example's folder, sandboxed and with a time limit. Returns its exit code and its seconds.
def run(folder, log, *command, loaded: nil)
  sandbox = ENV.fetch("PINKY_SANDBOX")
  env = CLEAN.merge("BUNDLE_GEMFILE" => File.join(folder, "Gemfile"), "NO_COLOR" => "1")
  env.merge!("RUBYOPT" => "-r#{HOOK}", "PINKY_LOADED_TO" => loaded) if loaded
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  # An empty sandbox runs the command in the one this script is in already: macOS can't put one sandbox in another.
  system(env, *(["sandbox-exec", "-p", sandbox] unless sandbox.empty?), "timeout", "-k", "2", LIMIT.to_s, *command, chdir: folder, in: File::NULL, out: [log, "a"], err: %i[child out])
  [$?.exitstatus || 128 + $?.termsig, (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1)]
end

# What is wrong with the Pinky files that a run loaded: one from outside the tree, or no library at all.
def foreign(loaded, tree)
  return "it left no list of the files it loaded" unless File.file?(loaded)

  files = File.readlines(loaded, chomp: true).uniq.select { |file| file.match?(%r{/pinky-(core|cli|tla)[^/]*/lib/}) }
  outside = files.map { |file| File.exist?(file) ? File.realpath(file) : file }.reject { |file| file.start_with?("#{tree}/pinky-") }
  return "it loaded #{outside.first}#{" and #{outside.size - 1} more" if outside.size > 1}, which isn't the PR's code" if outside.any?
  return "it loaded no file of pinky-core from #{tree}" unless files.any? { |file| file.include?("/pinky-core/lib/") }
end

# The text of the Contract changes and Rule changes sections of every accepted RFC on main, without backticks and breaks.
LISTED = Dir[File.join(main, "rfc", "*.md")].sort.filter_map do |file|
  text = File.read(file)
  next unless text.match?(/^- \*\*Status:\*\* accepted/)

  sections = text.scan(/^## (?:Contract changes|Rule changes)\n(.*?)(?=^## |\z)/m).join(" ")
  [File.basename(file), sections.delete("`").split.join(" ")]
end

def listed(change)
  line = "#{change.fetch("where")}: #{change.fetch("message")}".split.join(" ")
  LISTED.find { |_, text| text.include?(line) }&.first
end

failed = []
timings = []
(ours + theirs).each do |name|
  log = ->(step) { File.join(WORK, "#{name}-#{step}.log") }
  said = ->(text) { puts "#{name}: #{text}" }
  # A failed pnk check also gives the titles of its problems, which say what to read in its log.
  fail = lambda do |why, step|
    failed << name
    said.("FAILED: #{why}. Log: #{log.(step)}")
    File.foreach(log.(step)).grep(/^Problem \d+\. /).first(3).each { |line| said.("  #{line.chomp}") } if step.end_with?("check")
  end
  after = File.join(pr, "examples", name)
  if ours.include?(name)
    before = File.join(main, "examples", name)
    code, = run(before, log.("main-install"), "bundle", "install", "--quiet", "--local")
    next fail.("bundle install with main's libraries exited #{code}", "main-install") unless code.zero?

    code, took = run(before, log.("main-check"), "bundle", "exec", "pnk", "check")
    timings << "#{name} #{took} s on main"
    next fail.("pnk check with main's libraries exited #{code} after #{took} s, so there is nothing to compare with", "main-check") unless code.zero?

    # The contracts of main, committed where pnk diff finds them.
    FileUtils.cp_r(File.join(before, "contracts"), after)
    git = ->(*args) { system("git", "-C", after, "-c", "user.name=check", "-c", "user.email=check@localhost", *args, out: File::NULL, exception: true) }
    git.("init", "-q")
    git.("add", "contracts")
    git.("commit", "-q", "-m", "main's contracts")
  end
  code, = run(after, log.("install"), "bundle", "install", "--quiet", "--local")
  next fail.("bundle install with the PR's libraries exited #{code}", "install") unless code.zero?

  checked = File.join(WORK, "#{name}-check.loaded")
  code, took = run(after, log.("check"), "bundle", "exec", "pnk", "check", loaded: checked)
  timings << "#{name} #{took} s with the PR"
  next fail.("pnk check with the PR's libraries exited #{code} after #{took} s", "check") unless code.zero?
  next fail.("in pnk check, #{foreign(checked, pr)}", "check") if foreign(checked, pr)

  tested = File.join(WORK, "#{name}-test.loaded")
  code, tests = run(after, log.("test"), "bundle", "exec", "rake", "test", loaded: tested)
  next fail.("rake test with the PR's libraries exited #{code} after #{tests} s", "test") unless code.zero?
  next fail.("in rake test, #{foreign(tested, pr)}", "test") if foreign(tested, pr)

  unless ours.include?(name)
    said.("pnk check passed in #{took} s and rake test in #{tests} s, with the PR's libraries. It is new, so nothing is compared.")
    next
  end
  code, = run(after, log.("diff"), "bundle", "exec", "pnk", "diff", "HEAD")
  diffed = File.join(WORK, "#{name}-diff.json")
  json, = run(after, diffed, "bundle", "exec", "pnk", "diff", "HEAD", "--json")
  document = JSON.parse(File.read(diffed).lines.last.to_s) rescue nil
  next fail.("pnk diff exited #{code}, and #{json} with --json", "diff") unless document && [0, 1].include?(code) && code == json

  weaker = document.fetch("changes").select { |change| %w[breaking weakening].include?(change.fetch("kind")) }
  unlisted = weaker.reject { |change| listed(change) }
  weaker.each do |change|
    said.("#{change["kind"]}  #{change["where"]}: #{change["message"]} (#{listed(change)&.then { "listed in rfc/#{_1}" } || "no accepted RFC lists it"})")
  end
  others = document.fetch("changes").size - weaker.size
  summary = "#{weaker.size} breaking or weaker, #{others} other #{others == 1 ? "change" : "changes"}"
  next fail.("pnk diff found #{unlisted.size} breaking or weaker #{unlisted.size == 1 ? "change" : "changes"} that no accepted RFC lists (#{summary})", "diff") if unlisted.any?

  said.("pnk check passed in #{took} s and rake test in #{tests} s, with the PR's libraries, which it loaded. pnk diff with main's contracts: #{summary}.")
end

puts "Time of pnk check: #{timings.join(", ")}." if timings.any?
if failed.empty?
  puts "Examples: passed, #{ours.size} compared with main#{", #{theirs.size} new" if theirs.any?}."
else
  puts "Next: read the log of each, and fix the PR. A breaking or weaker change needs an accepted RFC that lists it, or a change back."
  puts "Examples: failed, #{failed.join(", ")}."
  exit 1
end
