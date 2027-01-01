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

  def test_an_accepted_rfc_on_main_lets_the_weakening_pass
    git "checkout", "-q", "main"
    File.write(File.join(@repo, "rfc", "0099-fewer-steps.md"), format(LISTING, status: "accepted"))
    commit "rfc"
    @base = git("rev-parse", "HEAD").strip
    git "checkout", "-q", "pr"
    git "merge", "-q", "main"
    change SEARCH, *STEPS

    said, passed = check

    assert passed, said
    assert_includes said, "getting-started: weakening  Passes: search: steps covered went from 5 to 4 (listed in rfc/0099-fewer-steps.md)"
  end

  def test_an_rfc_that_the_pr_brings_lets_nothing_pass
    File.write(File.join(@repo, "rfc", "0099-fewer-steps.md"), format(LISTING, status: "accepted"))
    change SEARCH, *STEPS

    said, passed = check

    refute passed, said
    assert_includes said, "(no accepted RFC lists it)"
  end

  def test_an_rfc_on_main_that_isnt_accepted_lets_nothing_pass
    git "checkout", "-q", "main"
    File.write(File.join(@repo, "rfc", "0099-fewer-steps.md"), format(LISTING, status: "discussion"))
    commit "rfc"
    @base = git("rev-parse", "HEAD").strip
    git "checkout", "-q", "pr"
    git "merge", "-q", "main"
    change SEARCH, *STEPS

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

  private

  def git(*args)
    out, status = Open3.capture2e("git", "-C", @repo, "-c", "user.name=test", "-c", "user.email=test@localhost", *args)
    raise "git #{args.join(" ")}: #{out}" unless status.success?

    out
  end

  def commit(message)
    git "add", "-A"
    git "commit", "-q", "-m", message
  end

  def change(file, from, to)
    path = File.join(@repo, file)
    text = File.read(path)
    raise "#{from} isn't in #{file} once" unless text.scan(from).size == 1

    File.write(path, text.sub(from) { to })
    commit "change #{file}"
  end

  # Runs the script outside this test's Bundler, as check-pr.sh does. Returns what it said, and whether it passed.
  def check
    work = File.join(@dir, "work")
    FileUtils.mkdir_p(work)
    env = ENV.keys.grep(/\A(BUNDLE|BUNDLER|RUBY|GEM)/).to_h { |key| [key, nil] }
    env["PINKY_SANDBOX"] = SANDBOX
    said, status = Open3.capture2e(env, RbConfig.ruby, SCRIPT, @repo, @base, work)
    [said, status.success?]
  end
end
