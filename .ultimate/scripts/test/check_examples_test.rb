# frozen_string_literal: true

# Tests check-examples.rb on small PRs, in a repository of its own: main has the libraries and the getting-started example,
# and each test makes the PR. Run it from the top of the repository: ruby .ultimate/scripts/test/check_examples_test.rb
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"

class CheckExamplesTest < Minitest::Test
  ROOT = File.expand_path("../../..", __dir__)
  SCRIPT = File.expand_path("../check-examples.rb", __dir__)
  # Inside plant.sh, which sandboxes the tests already, macOS can't start another sandbox: the commands then run in that one.
  NESTED = !system("sandbox-exec", "-p", "(version 1)(allow default)", "true", out: File::NULL, err: File::NULL)
  SANDBOX = NESTED ? "" : "(version 1)(allow default)(deny network*)(allow network* (local unix))"
  STEPS = ["BOUNDS = Bounds.new(steps: 5,", "BOUNDS = Bounds.new(steps: 4,"].freeze
  SEARCH = "pinky-core/lib/pinky/internal/search.rb"
  LISTING = <<~MARKDOWN
    # RFC 0099: The search takes fewer steps

    - **Status:** %<status>s

    ## Contract changes

    - `Lists: search: steps: went from 5 to 4` and `Lists: search: steps covered went
      from 5 to 4`; `Passes: search: steps: went from 5 to 4`, `Passes: search: steps covered went from 5 to 4`

    ## Migration path

    None.
  MARKDOWN

  # The four weaker lines that 4 steps in place of 5 give the getting-started example.
  WEAKER = %w[Lists Passes].flat_map { |name| ["#{name}: search: steps: went from 5 to 4", "#{name}: search: steps covered went from 5 to 4"] }.freeze

  def setup
    @dir = File.realpath(Dir.mktmpdir("pinky-check-examples-"))
    @repo = File.join(@dir, "repo")
    FileUtils.mkdir_p(File.join(@repo, "examples"))
    %w[pinky-core pinky-cli rfc].each { |folder| FileUtils.cp_r(File.join(ROOT, folder), @repo) }
    FileUtils.cp_r(File.join(ROOT, "examples", "getting-started"), File.join(@repo, "examples"))
    %w[Gemfile.lock contracts sig].each { |made| FileUtils.rm_rf(File.join(@repo, "examples", "getting-started", made)) }
    git "init", "-q", "-b", "main"
    commit "main"
    @base = git("rev-parse", "HEAD").strip
    git "checkout", "-q", "-b", "pr"
    # Stands for gh as the bot: #7 is a bug, #8 an issue with another label, and no other issue exists.
    @gh = File.join(@dir, "gh")
    File.write(@gh, <<~SH)
      #!/bin/sh
      case "$3" in
        7) echo '{"labels":[{"name":"bug"},{"name":"prover"}],"title":"A level too high","author":{"login":"someone"}}';;
        8) echo '{"labels":[{"name":"enhancement"}],"title":"A wish","author":{"login":"someone"}}';;
        *) echo "no issue $3" >&2; exit 1;;
      esac
    SH
    File.chmod(0o755, @gh)
  end

  def teardown = FileUtils.rm_rf(@dir)

  def test_a_pr_that_searches_fewer_steps_fails
    change SEARCH, *STEPS

    said, passed = check

    refute passed, said
    assert_includes said, "getting-started: weakening  Lists: search: steps: went from 5 to 4 (no accepted RFC lists it)"
    assert_match(/^Examples: failed, getting-started\.$/, said)
  end

  def test_a_pr_that_lowers_a_level_fails
    change "pinky-core/lib/pinky/internal/proof/leveling.rb", "proved = claim.proved? &&", "proved = false &&"

    said, passed = check

    refute passed, said
    assert_includes said, "getting-started: FAILED: pnk check with the PR's libraries exited 1"
    assert_includes said, "getting-started:   Problem 1. A rule doesn't reach its level"
  end

  def test_a_pr_that_no_contract_shows_passes
    change SEARCH, STEPS.first, "# A comment that changes nothing.\n      #{STEPS.first}"

    said, passed = check

    assert passed, said
    assert_includes said, "with the PR's libraries, which it loaded. pnk diff with main's contracts: 0 breaking or weaker, 0 other changes."
    assert_match(/^Examples: passed, 1 compared with main\.$/, said)
  end

  def test_an_accepted_rfc_that_a_commit_names_lets_the_weakening_pass
    accepted_on_main LISTING
    change SEARCH, *STEPS, message: "Search 4 steps\n\nImplements RFC 0099."

    said, passed = check

    assert passed, said
    sha = git("rev-parse", "--short", "HEAD").strip
    assert_includes said, "getting-started: weakening  Passes: search: steps covered went from 5 to 4 " \
                          "(listed in rfc/0099-fewer-steps.md, which commit #{sha} of the PR names)"
  end

  # Else an RFC that once permitted a line would permit every later regression to it too: the commit on main that named it
  # was the earlier PR's.
  def test_an_accepted_rfc_that_no_commit_of_the_pr_names_lets_nothing_pass
    accepted_on_main LISTING, message: "The earlier PR\n\nImplements RFC 0099."
    change SEARCH, *STEPS, message: "Search 4 steps, as RFC 0099 says"

    said, passed = check

    refute passed, said
    assert_includes said, "getting-started: weakening  Lists: search: steps: went from 5 to 4 " \
                          "(rfc/0099-fewer-steps.md lists it, but no commit of the PR says \"Implements RFC 0099\")"
  end

  # A quote is the whole line: PlayLists isn't Lists, and a longer message isn't this one.
  def test_a_quote_that_only_contains_the_line_lets_nothing_pass
    accepted_on_main LISTING.gsub("`Lists:", "`PlayLists:").gsub("`Passes: search: steps: went from 5 to 4`", "`Passes: search: steps: went from 5 to 4 and more`")
    change SEARCH, *STEPS, message: "Implements RFC 0099"

    said, passed = check

    refute passed, said
    assert_includes said, "getting-started: weakening  Lists: search: steps: went from 5 to 4 (no accepted RFC lists it)"
    assert_includes said, "getting-started: weakening  Passes: search: steps: went from 5 to 4 (no accepted RFC lists it)"
    assert_includes said, "getting-started: weakening  Passes: search: steps covered went from 5 to 4 (listed in rfc/0099-fewer-steps.md"
  end

  def test_an_rfc_that_the_pr_brings_lets_nothing_pass
    File.write(File.join(@repo, "rfc", "0099-fewer-steps.md"), format(LISTING, status: "accepted"))
    change SEARCH, *STEPS, message: "Implements RFC 0099"

    said, passed = check

    refute passed, said
    assert_includes said, "(no accepted RFC lists it)"
  end

  def test_an_rfc_on_main_that_isnt_accepted_lets_nothing_pass
    accepted_on_main LISTING, status: "discussion"
    change SEARCH, *STEPS, message: "Implements RFC 0099"

    said, passed = check

    refute passed, said
    assert_includes said, "(no accepted RFC lists it)"
  end

  # The PR's own example would hide the weakening: it asks for the 5 steps that the libraries no longer give by default.
  def test_the_examples_of_main_run_and_not_the_prs
    change SEARCH, *STEPS
    File.write(File.join(@repo, "examples", "getting-started", "pinky.yml"), "search:\n  steps: 5\n")
    commit "the example asks for 5 steps"

    said, passed = check

    refute passed, said
    assert_includes said, "getting-started: weakening  Lists: search: steps: went from 5 to 4 (no accepted RFC lists it)"
  end

  def test_an_example_that_loads_other_libraries_fails
    git "checkout", "-q", "main"
    change "examples/getting-started/Gemfile", '"../../pinky-core"', File.join(@dir, "work", "main", "pinky-core").inspect
    @base = git("rev-parse", "HEAD").strip
    git "checkout", "-q", "pr"
    git "merge", "-q", "main"

    said, passed = check

    refute passed, said
    assert_match(%r{getting-started: FAILED: in pnk check, it loaded #{Regexp.escape(@dir)}/work/main/pinky-core/lib/\S+ and \d+ more, which isn't the PR's code}, said)
  end

  def test_a_new_example_runs_once_with_the_prs_libraries
    FileUtils.cp_r(File.join(@repo, "examples", "getting-started"), File.join(@repo, "examples", "second"))
    commit "new example"

    said, passed = check

    assert passed, said
    assert_match(/^second: pnk check passed in [\d.]+ s and rake test in [\d.]+ s, with the PR's libraries\. It is new, so nothing is compared\.$/, said)
    assert_match(/^Examples: passed, 1 compared with main, 1 new\.$/, said)
  end

  def test_a_fix_names_what_it_lowers_with_its_bug
    weaker WEAKER.map { |line| "getting-started #7 #{line}" }
    change SEARCH, *STEPS

    said, passed = check

    assert passed, said
    assert_includes said, "getting-started: weakening  Passes: search: steps covered went from 5 to 4 (accepted in examples/WEAKER, as the fix of bug #7: \"A level too high\", opened by someone)"
    assert_match(/^Weaker on purpose, accepted: 4 lines, for #7 "A level too high", opened by someone\.\nExamples: passed, 1 compared with main\.$/, said)
  end

  def test_an_issue_that_isnt_a_bug_accepts_nothing
    weaker WEAKER.map { |line| "getting-started #8 #{line}" }
    change SEARCH, *STEPS

    said, passed = check

    refute passed, said
    assert_includes said, "examples/WEAKER: FAILED: #8 isn't an issue labelled bug."
    assert_includes said, "(no accepted RFC lists it)"
  end

  def test_an_issue_that_doesnt_exist_accepts_nothing
    weaker WEAKER.map { |line| "getting-started #9 #{line}" }
    change SEARCH, *STEPS

    said, passed = check

    refute passed, said
    assert_includes said, "examples/WEAKER: FAILED: #9 isn't an issue labelled bug."
  end

  def test_a_line_that_matches_no_weakening_fails
    weaker [*WEAKER, "Lists: search: values: went from 3 to 2"].map { |line| "getting-started #7 #{line}" }
    change SEARCH, *STEPS

    said, passed = check

    refute passed, said
    assert_includes said, 'examples/WEAKER: FAILED: no weakening of getting-started is "Lists: search: values: went from 3 to 2".'
    assert_match(/^Examples: failed, examples\/WEAKER\.$/, said)
  end

  def test_a_line_for_another_example_accepts_nothing
    weaker WEAKER.map { |line| "concert-tickets #7 #{line}" }
    change SEARCH, *STEPS

    said, passed = check

    refute passed, said
    assert_match(/^Examples: failed, getting-started, examples\/WEAKER\.$/, said)
  end

  # A new refusal code is breaking, and examples/WEAKER is for weaker levels only: those lines match nothing it accepts.
  def test_a_breaking_change_is_never_accepted_as_weaker
    change "pinky-cli/lib/pinky/internal/contract/declared.rb", ':creates ? [] : ["not_found"]), *codes(operation)])', ':creates ? [] : ["not_found"]), *codes(operation), "surprise"])'
    said, = check
    breaking = said.scan(/^getting-started: breaking  (.+) \(no accepted RFC lists it\)$/).flatten
    refute_empty breaking, said
    weaker breaking.map { |line| "getting-started #7 #{line}" }

    said, passed = check

    refute passed, said
    assert_includes said, "getting-started: breaking  #{breaking.first} (no accepted RFC lists it)"
    assert_includes said, "examples/WEAKER: FAILED: no weakening of getting-started is #{breaking.first.inspect}."
  end

  def test_the_lines_on_main_accept_nothing
    git "checkout", "-q", "main"
    weaker WEAKER.map { |line| "getting-started #7 #{line}" }
    @base = git("rev-parse", "HEAD").strip
    git "checkout", "-q", "pr"
    git "merge", "-q", "main"
    change SEARCH, *STEPS

    said, passed = check

    refute passed, said
    assert_includes said, "getting-started: weakening  Lists: search: steps: went from 5 to 4 (no accepted RFC lists it)"
  end

  private

  # Puts the RFC on main, as an accepted one, and brings it into the PR.
  def accepted_on_main(text, status: "accepted", message: "rfc")
    git "checkout", "-q", "main"
    File.write(File.join(@repo, "rfc", "0099-fewer-steps.md"), format(text, status:))
    commit message
    @base = git("rev-parse", "HEAD").strip
    git "checkout", "-q", "pr"
    git "merge", "-q", "main"
  end

  def weaker(lines)
    File.write(File.join(@repo, "examples", "WEAKER"), lines.map { |line| "#{line}\n" }.join)
    commit "examples/WEAKER"
  end

  def git(*args)
    out, status = Open3.capture2e("git", "-C", @repo, "-c", "user.name=test", "-c", "user.email=test@localhost", *args)
    raise "git #{args.join(" ")}: #{out}" unless status.success?

    out
  end

  def commit(message)
    git "add", "-A"
    git "commit", "-q", "-m", message
  end

  def change(file, from, to, message: "change #{file}")
    path = File.join(@repo, file)
    text = File.read(path)
    raise "#{from} isn't in #{file} once" unless text.scan(from).size == 1

    File.write(path, text.sub(from) { to })
    commit message
  end

  # Runs the script outside this test's Bundler, as check-pr.sh does. Returns what it said, and whether it passed.
  def check
    work = File.join(@dir, "work")
    FileUtils.rm_rf(work)
    FileUtils.mkdir_p(work)
    env = ENV.keys.grep(/\A(BUNDLE|BUNDLER|RUBY|GEM)/).to_h { |key| [key, nil] }
    env.merge!("PINKY_SANDBOX" => SANDBOX, "PINKY_GH" => @gh)
    said, status = Open3.capture2e(env, RbConfig.ruby, SCRIPT, @repo, @base, work)
    [said, status.success?]
  end
end
