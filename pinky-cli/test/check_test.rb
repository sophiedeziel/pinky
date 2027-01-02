# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky-cli"
require "pinky/internal/proof"
require_relative "../../pinky-core/test/support/plain_ruby"
require_relative "support/loaded_pnk"

# `pnk check` (#29; RFC 0007, RFC 0008, RFC 0011, RFC 0012), as a person and as a script see it.
class CheckTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  RUBY = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib"].freeze
  AGGREGATE = "app/passes/aggregates/pass.rb"
  EVENTS = "app/passes/events.rb"
  MODULE = "app/passes.rb"
  SHOW = "app/passes/operations/show_pass.rb"
  USE = "app/passes/operations/use_rides.rb"
  GUARD = "input.rides <= pass.rides_left"
  Internal = Pinky::Internal
  Check = Internal::CLI::Check

  # The app that `pnk new` creates, whose one rule is proved.
  def setup
    @folder = Dir.mktmpdir("pnk-check")
    FileUtils.cp_r("#{ROOT}/pinky-cli/template/.", @folder)
  end

  def teardown = FileUtils.remove_entry(@folder)

  # The tests that start pnk for real, each with what a fork of LoadedPnk may not show.
  FRESH = {
    test_nothing_the_app_does_decides_the_exit_code: "threads, at_exit, and how the program ends",
    test_code_that_ends_the_program_is_a_finding: "how the program ends, and a backtrace",
    test_a_thread_that_ends_the_program_after_the_proofs_leaves_no_answer: "threads, and how the program ends",
    test_nothing_after_the_report_changes_the_exit_code: "at_exit, trap, and how the program ends",
    test_an_app_that_ends_the_program_while_it_loads_has_no_answer: "how the program ends",
    test_a_write_that_fails_changes_nothing_or_names_what_it_changed: "an environment of its own",
    test_there_is_no_answer_without_something_to_check: "an environment of its own",
    test_an_app_that_changes_folder_is_checked_all_the_same: "which files are loaded",
    test_a_file_that_was_not_loaded_fails_the_check: "which files are loaded",
    test_a_harmless_file_is_no_answer_too_until_the_app_requires_it: "a file read during the check, and an environment of its own"
  }.freeze

  def check(*arguments, **)
    FRESH.key?(name.to_sym) ? fresh(*arguments, **) : forked(*arguments, **)
  end

  # It takes no environment: only a program of its own reads all of it.
  def forked(*arguments) = LoadedPnk.run("check", *arguments, folder: @folder, env: { "HOME" => @folder })

  def fresh(*arguments, env: {})
    out, err, status = Open3.capture3({ **PlainRuby::ENVIRONMENT, "HOME" => @folder, **env }, *RUBY, "#{ROOT}/pinky-cli/exe/pnk", "check", *arguments, chdir: @folder)
    [out, err, status.exitstatus]
  end

  # The exit code, what was printed and the files, without what depends on how busy the machine is: the times, the order of the
  # costs, which are sorted by them, and how far a long check is.
  def result(run)
    out, err, code = run
    costs, others = out.lines.partition { |line| line.match?(/\A  [A-Z][\w:]* +[\d,]+ calls? .*\d s$/) }
    files = Dir.glob("**/*", File::FNM_DOTMATCH, base: @folder).select { |file| File.file?(File.join(@folder, file)) }
    { code:, others:, costs: costs.map { |line| line.gsub(/\d+\.\d s/, "").squeeze(" ") }.sort,
      err: err.lines.grep_v(/\A(?:Searching|Proving|Looking for checks) /), files: files.sort.to_h { |file| [file, File.binread(File.join(@folder, file))] } }
  end

  def write(file, text) = File.write(File.join(@folder, file), text)
  def read(file) = File.read(File.join(@folder, file))
  def read_support(file) = File.read("#{ROOT}/pinky-cli/test/support/#{file}")

  def change(file, from, to)
    text = read(file)
    assert_includes text, from
    write(file, text.sub(from) { to })
  end

  def assert_code(expected, words, *arguments, **)
    out, err, code = check(*arguments, **)

    assert_equal expected, code, out + err
    assert_match(words, out + err)
    assert_match(/^ *Next: /, out + err) unless expected.zero?
    out + err
  end

  def test_an_app_whose_rules_hold_passes
    said = assert_code(0, /^Passes: 1 rule, 1 proved$/)

    assert_match(%r{^The check passed\. .* Created contracts/passes\.json\. Commit contracts/ with your code\.$}, said)
    refute_match(/Problem|Next: |never|Searched, and/, said)
    assert_equal %w[Rakefile Steepfile app app.rb contracts sig test], Dir.children(@folder).sort
  end

  # A check that passes and writes its files, one that finds a problem, and one without an answer, each from the same files.
  def test_a_fork_of_a_loaded_pnk_gives_what_a_fresh_one_does
    assert_empty FRESH.keys - self.class.runnable_methods.map(&:to_sym)
    linked(holds: "card.n >= 1")
    { 0 => -> {}, 1 => -> { change(USE, GUARD, "#{GUARD} + 1") }, 2 => -> { write("pinky.yml", "search:\n  stepz: 2\n") } }.each do |code, edit|
      edit.call
      Dir.mktmpdir do |kept|
        FileUtils.cp_r("#{@folder}/.", kept)
        alone = result(fresh)
        FileUtils.rm_rf(Dir.children(@folder).map { |child| File.join(@folder, child) })
        FileUtils.cp_r("#{kept}/.", @folder)

        assert_equal code, alone[:code]
        assert_equal alone, result(forked)
      end
    end
  end

  # A file that the loader had read already would hide that the app, or the check, reads it.
  def test_a_fork_has_loaded_what_a_fresh_pnk_has_when_the_app_loads
    write("app.rb", "File.write(\"loaded\", $LOADED_FEATURES.join(\"\\n\"))\n#{read("app.rb")}")
    # Read after each run, since the next one writes the same file.
    alone, copy = %i[fresh forked].map do |way|
      _, err, code = send(way)
      assert_equal 0, code, err
      read("loaded").lines(chomp: true)
    end

    assert_equal alone, copy
  end

  # The app refuses to load where it has been loaded before.
  def test_nothing_that_an_app_does_reaches_the_next_run
    write("app.rb", <<~RUBY)
      raise "an earlier run is still here" if defined?(LEFT) || $left || ENV.key?("LEFT") || "".respond_to?(:left)
      LEFT = $left = ENV["LEFT"] = "here"
      class String; def left = LEFT; end
      File.write("runs", "one\n", mode: "a")
      #{read("app.rb")}
    RUBY

    2.times { assert_equal 0, forked.last }
    assert_equal "one\none\n", read("runs")
  end

  PASSES = "sig/pinky/passes.rbs"

  # RFC 0010: a missing file hid nothing, and one that is out of date may have.
  def test_a_check_that_passes_writes_the_signatures_and_a_stale_file_fails_one_run
    assert_match(%r{^The check passed\. Created sig/pinky/passes\.rbs, for type checkers and editors\. Commit sig/pinky/ with your code\. Created contracts/}, assert_code(0, /1 proved/))
    assert_equal read_support("passes.rbs"), read(PASSES)
    long_ago = Time.at(0)
    File.utime(long_ago, long_ago, File.join(@folder, PASSES))
    refute_match(/sig|[Cc]ommit/, assert_code(0, /The check passed/))
    assert_equal long_ago, File.mtime(File.join(@folder, PASSES))

    change(AGGREGATE, "field :rides_left, Integer", "field :rides_left, Integer\n    field :bikes, Integer")
    change(AGGREGATE, "new(", "new(bikes: 0, ")
    said = assert_code(1, /^Problem 1\. The signatures didn't match the app's code, .*:\n  - sig\/pinky\/passes\.rbs: written again from the code\n  Next: review it, for example with git diff sig\/pinky, then run pnk check again\.$/)
    assert_match(/^The check failed: 1 problem, listed above\. Every rule passes\.\nNext: review the change in Problem 1, then run pnk check again\.\n\z/, said)
    assert_includes read(PASSES), "attr_reader bikes: Integer"
    assert_equal ["passes.rbs"], Dir.children(File.join(@folder, "sig/pinky"))
    assert_code(0, %r{The check passed\. Updated contracts/passes\.json\.})
  end

  # Neither a check that finds something nor one without an answer writes.
  def test_a_check_that_does_not_pass_leaves_the_signatures_alone
    FileUtils.mkdir_p(File.join(@folder, "sig/pinky"))
    write(PASSES, "# Written by Pinky, long ago\n")
    whole = read(USE)
    change(USE, GUARD, "#{GUARD} + 1")
    not_compared = "The signatures weren't compared with the code, since only a check that passes does that."
    assert_code(1, /^The check failed: 1 problem, listed above\.\n#{not_compared}\nNext: correct Problem 1/)
    assert_equal "# Written by Pinky, long ago\n", read(PASSES)
    write(USE, whole)
    loads_during_the_proof
    assert_match(/No level in this report can be trusted/, assert_code(2, /^The check has no answer\.\n#{not_compared}$/))
    assert_equal "# Written by Pinky, long ago\n", read(PASSES)
  end

  # As RFC 0022 says for contracts: one module's check writes its file, and removes none.
  def test_a_check_of_one_module_leaves_the_files_of_the_others
    linked(holds: "card.n >= 1")
    FileUtils.mkdir_p(File.join(@folder, "sig/pinky"))
    %w[cards gone].each { |name| write("sig/pinky/#{name}.rbs", "# Written by Pinky, long ago\n") }
    write("sig/pinky/mine.rbs", "# mine\n")
    assert_code(0, %r{Created sig/pinky/passes\.rbs}, "Passes")
    %w[cards gone].each { |name| assert_equal "# Written by Pinky, long ago\n", read("sig/pinky/#{name}.rbs") }

    assert_code(1, /^  - sig\/pinky\/cards\.rbs: written again from the code\n  - sig\/pinky\/gone\.rbs: removed, since its module is gone$/)
    assert_equal %w[cards.rbs mine.rbs passes.rbs], Dir.children(File.join(@folder, "sig/pinky")).sort
    assert_equal "# mine\n", read("sig/pinky/mine.rbs")

    # As when a module is renamed. git diff doesn't show the new file.
    File.rename(File.join(@folder, "sig/pinky/cards.rbs"), File.join(@folder, "sig/pinky/gone.rbs"))
    said = assert_code(1, /^  - sig\/pinky\/cards\.rbs: new\n  - sig\/pinky\/gone\.rbs: removed, since its module is gone$/)
    assert_includes said, "Next: review it, for example with git diff sig/pinky, then run pnk check again. git diff doesn't show a new file, so read sig/pinky/cards.rbs too, and commit it with your code.\n"
  end

  def test_a_file_that_a_person_wrote_is_never_written_over
    FileUtils.mkdir_p(File.join(@folder, "sig/pinky"))
    write(PASSES, "# mine\n")
    out, err, code = check
    # Before the search, which can be long.
    assert_equal [2, ""], [code, out]
    assert_match(%r{\Asig/pinky/passes\.rbs isn't a file that Pinky wrote.*\nNext: move it to sig/}, err)
    assert_equal "# mine\n", read(PASSES)

    # A link is a person's too, wherever it leads.
    write("elsewhere.rbs", "# Written by Pinky\n")
    File.delete(File.join(@folder, PASSES))
    File.symlink("../../elsewhere.rbs", File.join(@folder, PASSES))
    assert_code(2, /isn't a file that Pinky wrote/)
    assert_equal "# Written by Pinky\n", read("elsewhere.rbs")
  end

  # The next run finds nothing wrong with a file that this one changed, so this one has to name it.
  def test_a_write_that_fails_changes_nothing_or_names_what_it_changed
    linked(holds: "card.n >= 1")
    FileUtils.mkdir_p(File.join(@folder, "sig/pinky"))
    old = "# Written by Pinky, long ago\n"
    files = %w[cards gone passes].map { |name| "sig/pinky/#{name}.rbs" }
    { "binwrite" => [files, nil],
      "rename" => [files.drop(1), "sig/pinky/cards.rbs"],
      "delete" => [["sig/pinky/gone.rbs"], "sig/pinky/cards.rbs, sig/pinky/passes.rbs"] }.each do |step, (kept, changed)|
      files.each { |file| write(file, old) }
      fails = step == "delete" ? "gone" : "passes"
      write("fail.rb", "File.singleton_class.prepend(Module.new { def #{step}(file, *) = file.include?(\"sig/pinky/#{fails}\") ? raise(Errno::ENOSPC) : super })\n")
      said = assert_code(2, /can't be written: No space left on device/, env: { "RUBYOPT" => "-r#{@folder}/fail.rb" })

      changed ? assert_includes(said, "Before that, this run changed #{changed}.\n") : refute_match(/Before that/, said)
      assert_equal kept, files.select { |file| read(file) == old }, step
      assert_equal files.map { |file| File.basename(file) }, Dir.children(File.join(@folder, "sig/pinky")).sort
    end
  end

  # storefront, #290.
  def test_a_signature_file_with_a_merge_conflict_on_its_first_line_is_to_be_removed
    assert_code(0, /The check passed/)
    ours = read(PASSES)
    write(PASSES, "<<<<<<< HEAD\n#{ours}=======\n#{ours}>>>>>>> theirs\n")
    assert_code(2, %r{\Asig/pinky/passes\.rbs has the marks of a merge conflict\.\nNext: remove it: a check that passes writes it again\.$})
    FileUtils.rm(File.join(@folder, PASSES))
    assert_code(0, /The check passed/)
    assert_equal ours, read(PASSES)
  end

  # What is behind a link may be another app's.
  def test_nothing_is_written_or_removed_through_a_folder_that_is_a_link
    Dir.mktmpdir do |other|
      FileUtils.mkdir_p("#{other}/pinky")
      %W[#{other}/other.rbs #{other}/pinky/other.rbs].each { |file| File.write(file, "# Written by Pinky\n") }
      { "sig/pinky" => other, "sig" => other }.each do |link, target|
        FileUtils.rm_rf(File.join(@folder, "sig"))
        FileUtils.mkdir_p(File.dirname(File.join(@folder, link)))
        File.symlink(target, File.join(@folder, link))
        [[], ["Passes"]].each do |asked|
          out, err, code = check(*asked)
          assert_equal [2, ""], [code, out]
          assert_match(/\A#{link} is a link, .*\nNext: put a folder there/, err)
        end
      end
      assert_equal %w[other.rbs pinky pinky/other.rbs], Dir.glob("**/*", base: other).sort
    end
  end

  def test_signatures_that_cannot_be_written_are_no_answer
    write("sig", "a file\n")

    refute_match(/compared/, assert_code(2, %r{Every rule passes, but the signatures in sig/pinky/ can't be written: .*\.\nNext: correct that}))
    assert_equal "a file\n", read("sig")
  end

  # Three rules lose proved for one place (#236), and the reason is said once. The place is in a guard of an aggregate
  # that no rule is on.
  def test_a_walk_that_stops_is_said_once_for_all_the_rules_that_lose_proved
    change(AGGREGATE, "evolve do", "invariant(\"rides are whole\") { |pass| pass.rides_left >= -1 }\n" \
                                   "    invariant(\"rides are not negative twice\") { |pass| pass.rides_left >= -2 }\n\n    evolve do")
    change(MODULE, "exposes :issue,", "exposes :note, :issue,")
    change(EVENTS, "module Passes\n", "module Passes\n  class Noted < Pinky::Event; end\n\n")
    write("app/passes/aggregates/book.rb", "module Passes\n  class Book < Pinky::Aggregate\n    evolve { creates(Noted) { new } }\n  end\nend\n")
    write("app/passes/operations/note.rb", <<~RUBY)
      module Passes
        class Note < Pinky::Operation
          creates Book
          emits Noted
          input { field :n, Integer }
          requires("it is queued", refusal: :no) do |input|
            Queue.new << 1 if input.n == 77
            true
          end

          def decide(_input) = [Noted.new]
        end
      end
    RUBY
    out, err, = check

    assert_equal 1, (out + err).scan("Pinky stopped following the code at app/passes/operations/note.rb").size, out + err
    assert_match(/^Passes: 3 rules, 3 searched$/, out)
  end

  def test_a_broken_rule_prints_the_calls_that_break_it
    change(USE, GUARD, "#{GUARD} + 1")
    said = assert_code(1, /^Problem 1\. A rule breaks: a pass never has fewer than zero rides left/)

    assert_includes said, <<~TEXT.gsub(/^/, "  ")
      1. Passes.issue(rides: 1) # creates pass_1
      2. Passes.use_rides(pass_id: pass_1, rides: 2)
    TEXT
    assert_match(/^The check failed: 1 problem, listed above\.\n.*\nNext: correct Problem 1, then run pnk check again\..*\n\z/, said)
  end

  # From building #27: a refusal that no rule names is part of no rule's level.
  def test_a_finding_fails_a_check_whose_rules_all_pass
    change(USE, "def decide", "requires(\"not three\", refusal: :three) { |_pass, input| input.rides != 2 }\n\n    def decide")
    said = assert_code(1, /A guard refuses for no rule: Passes::UseRides/)

    assert_match(/1 rule, 1 proved/, said)
    refute_match(/passed/, said)
  end

  # printfarm, on #126: a read is in no rule's level.
  def test_a_read_that_raises_fails_the_check
    change(SHOW, "answers :rides_left", "answers left: Integer")
    change(AGGREGATE, "evolve do", "def left = raise(\"oops\")\n\n    evolve do")

    assert_match(/raised .*oops/, assert_code(1, /The code fails: Passes::ShowPass/))
  end

  # The same, for a flow whose own rule is accepted at :runtime.
  def test_a_flow_rule_accepted_at_runtime_that_raises_fails_the_check
    FileUtils.mkdir_p(File.join(@folder, "app/passes/flows"))
    write("app/passes/flows/ride.rb", <<~RUBY)
      module Passes
        class Ride < Pinky::Flow
          part UseRides
          ensures("rides go down", accept: :runtime, because: "a test") { |_before, _after, _input| raise "oops" }
        end
      end
    RUBY
    change(MODULE, "exposes :issue", "exposes :ride, :issue")

    assert_match(/oops/, assert_code(1, /The code fails: Passes::Ride/))
  end

  # A flow joins Passes to Cards, whose rule breaks only with 7, which the proof finds and no search tries (storefront, on
  # #232). `rule` is what follows its sentence.
  def linked(rule = "", holds: "card.n != 8")
    FileUtils.mkdir_p(%w[aggregates operations].map { |kind| File.join(@folder, "app/cards", kind) } + [File.join(@folder, "app/passes/flows")])
    write("app/cards.rb", "module Cards\n  extend Pinky::BoundedContext\n  exposes :bump\n  exposes :make, to: :flows\nend\n")
    write("app/cards/events.rb", "module Cards\n  class Made < Pinky::Event; field :n, Integer; end\n  class Bumped < Pinky::Event; field :by, Integer; end\nend\n")
    write("app/cards/aggregates/card.rb", <<~RUBY)
      module Cards
        class Card < Pinky::Aggregate
          field :n, Integer
          invariant("n is allowed"#{rule}) { |card| #{holds} }
          evolve do
            creates(Made) { |event| new(n: event.n) }
            on(Bumped) { |card, event| card.with(n: card.n + event.by) }
          end
        end
      end
    RUBY
    { "bump" => ["changes Card\n    emits Bumped\n    input { field :by, Integer, min: 5, max: 9 }", "_card, input", "Bumped.new(by: input.by)"],
      "make" => ["creates Card\n    emits Made\n    input { field :n, Integer, min: 1, max: 1 }", "input", "Made.new(n: input.n)"] }.each do |name, (lines, given, event)|
      write("app/cards/operations/#{name}.rb", "module Cards\n  class #{name.capitalize} < Pinky::Operation\n    #{lines}\n    def decide(#{given}) = [#{event}]\n  end\nend\n")
    end
    write("app/passes/flows/both.rb", "module Passes\n  class Both < Pinky::Flow\n    part Issue\n    part Cards::Make\n  end\nend\n")
    change(MODULE, "exposes :issue", "exposes :both, :issue") unless read(MODULE).include?(":both")
  end

  def test_a_run_that_breaks_a_linked_module_s_rule_fails_the_check_of_one_module
    linked
    [[], ["Cards"], ["Passes"]].each do |asked|
      said = assert_code(1, /^Problem 1\. A rule breaks: n is allowed \(Cards::Card\)\n  1\. Passes\.both.*\n  2\. Cards\.bump\(card_id: card_1, by: 7\)$/, *asked)
      assert_match(/^The check failed: 1 problem,/, said)
    end

    linked(holds: "card.n >= 1")
    assert_match(/how strongly those hold isn't judged here/, assert_code(0, /The check passed/, "Passes"))
    linked(", accept: :searched", holds: "card.n >= 1")
    assert_code(1, /accept: :searched needs a reason/, "Passes")
  end

  # Only the check of Cards judges its rule, and the case that no run confirms is said all the same (storefront, on #232).
  def test_an_unconfirmed_case_of_a_linked_module_is_said
    linked(", accept: :searched, because: \"a test\"", holds: "card.n != 1000")
    said = assert_code(0, /^UNCONFIRMED: n is allowed \(Cards::Card\) may break\. Cards is only linked, so this isn't judged here: pnk check Cards does\.$/, "Passes")

    assert_match(/^The check passed, with .*1 unconfirmed case, listed above\./, said)
    [[], ["Cards"]].each do |asked|
      said = assert_code(0, /^UNCONFIRMED: n is allowed \(Cards::Card\) may break\. It passes because the app accepts :searched\.$/, *asked)
      assert_equal 1, said.scan("UNCONFIRMED").size
    end

    # With bounds of its own, Cards has a search beside that of Passes, and only its own judges the rule (chirp, on #242).
    write("pinky.yml", "search:\n  modules:\n    Cards:\n      steps: 3\n")
    said = assert_code(0, /^UNCONFIRMED: n is allowed \(Cards::Card\) may break\. It passes because the app accepts :searched\.$/)
    assert_equal [2, 1], [said.scan(/^  Searched up to \d steps/).size, said.scan("UNCONFIRMED").size]
  end

  # A linked rule that is a problem already isn't also a case that nobody judges (printfarm, on #242).
  def test_a_linked_rule_that_is_a_problem_is_not_said_to_be_unconfirmed_too
    linked(", accept: :searched", holds: "card.n != 1000")
    said = assert_code(1, /^Problem 1\. A rule doesn't reach its level: n is allowed \(Cards::Card\)\n  accept: :searched needs a reason/, "Passes")

    refute_match(/UNCONFIRMED|unconfirmed case/, said)
    assert_match(/^The check failed: 1 problem,/, said)
  end

  # Only a flow calls UseRides, and its guard is wrong for 2, which field limits leave out (printfarm, on #242; RFC 0017).
  def test_an_unconfirmed_case_of_an_operation_that_only_a_flow_calls_names_values
    FileUtils.mkdir_p(File.join(@folder, "app/passes/flows"))
    write("app/passes/flows/ride.rb", "module Passes\n  class Ride < Pinky::Flow\n    part UseRides\n  end\nend\n")
    change(MODULE, "exposes :issue, :use_rides", "exposes :issue, :ride")
    ["app/passes/operations/issue.rb", USE].each { |file| change(file, "min: 1", "min: 1, max: 9") }
    change(USE, GUARD, "#{GUARD} || (input.rides == 2 && pass.rides_left == 1)")
    change(AGGREGATE, "refusal: :not_enough_rides", "refusal: :not_enough_rides, accept: :searched, because: \"a test\"")
    write("pinky.yml", "search:\n  values: field_limits\n")
    said = assert_code(0, /^UNCONFIRMED: a pass never has fewer than zero rides left/)
    assert_match(/correct the operation or its guards\. The search may give a flow no input that leads there: values: field_limits_and_samples for this module in pinky\.yml tries more\.$/, said)

    # What it says to do shows the run.
    write("pinky.yml", "search:\n  values: field_limits_and_samples\n")
    assert_code(1, /2\. Passes\.ride\(pass_id: pass_1, rides: 2\)$/)
    # With samples already, there is nothing to name.
    change(USE, "input.rides == 2 && pass.rides_left == 1", "input.rides == 5 && pass.rides_left == 4")
    write("pinky.yml", "search:\n  steps: 2\n")
    refute_match(/values:/, assert_code(0, /^UNCONFIRMED/))
  end

  # With field limits set already, going back to samples isn't what leads out (storefront, on #232).
  def test_with_field_limits_the_next_step_names_the_steps_first
    write("pinky.yml", "search:\n  steps: 1\n  values: field_limits\n")
    said = assert_code(0, /^Never seen/)

    assert_match(/^Next: .*raise steps: above 1 in pinky\.yml\. If that doesn't help, .*values: field_limits_and_samples for this module tries a few of those too, and the search may then go less far\.$/, said)
    write("pinky.yml", "search:\n  steps: 2\n  values: field_limits\n")
    refute_match(/no run had/, assert_code(0, /The check passed/))
  end

  # The search of Cards stops at once, and that of Passes reaches what the proof found: it isn't unconfirmed any more.
  def test_a_case_that_another_search_reaches_fails_the_check
    linked(", accept: :runtime, because: \"a test\"")
    write("pinky.yml", "search:\n  modules:\n    Cards:\n      states: 1\n")
    said = assert_code(1, /^Problem 1\. A rule breaks: n is allowed/)

    refute_match(/UNCONFIRMED|may be impossible/, said)
    assert_match(/^The check failed: 1 problem,/, said)
  end

  # With bounds of its own, Cards has a search beside that of Passes, and each finds the run.
  def test_a_run_that_two_searches_find_is_one_problem
    linked(holds: "card.n != 6")
    write("pinky.yml", "search:\n  modules:\n    Cards:\n      steps: 3\n")
    said = assert_code(1, /^The check failed: 1 problem,/)

    assert_equal 2, said.scan(/^  Searched up to \d steps/).size
  end

  # Each check reads the folder that pnk started in, whatever app.rb does (storefront, on #232).
  def test_an_app_that_changes_folder_is_checked_all_the_same
    files = Dir.glob("app/passes/**/*.rb", base: @folder).sort_by { |file| [file.include?("events") ? 0 : 1, file] }
    write("app.rb", "require \"pinky\"\n#{["app/passes.rb", *files].map { |file| "require_relative #{file.inspect}\n" }.join}Dir.chdir(\"/\")\n")
    assert_code(0, /1 rule, 1 proved/)
    # A place in the code is still short.
    change(AGGREGATE, "pass.rides_left >= 0", "pass.rides_left.to_s[0] != \"-\"")
    assert_code(1, /, at app\/passes\/aggregates\/pass\.rb:\d+\.$/)
    change(AGGREGATE, "pass.rides_left.to_s[0] != \"-\"", "pass.rides_left >= 0")

    write("app/extra.rb", "module Extra\nend\n")
    assert_code(1, /app\/extra\.rb wasn't required/)
    write("pinky.yml", "search:\n  stepz: 2\n")
    assert_code(2, /knows no key stepz/)
  end

  # Two flows that need 2 steps, with 1: the cause is the search, and not each flow.
  def test_flows_that_no_run_accepts_for_the_same_bounds_are_one_problem
    FileUtils.mkdir_p(File.join(@folder, "app/passes/flows"))
    %w[Ride Walk].each do |name|
      write("app/passes/flows/#{name.downcase}.rb", "module Passes\n  class #{name} < Pinky::Flow\n    part UseRides\n    ensures(\"#{name} uses rides\") { |before, after, _| after.pass.rides_left < before.pass.rides_left }\n  end\nend\n")
    end
    change(MODULE, "exposes :issue", "exposes :ride, :walk, :issue")
    change(USE, "min: 1", "min: 1, max: 9")
    write("pinky.yml", "search:\n  steps: 1\n")
    said = assert_code(1, /^Problem 1\. 2 rules don't reach their level:\n  - Ride uses rides \(Passes::Ride\)\n  - Walk uses rides/)

    assert_match(/^The check failed: 1 problem,/, said)
    assert_match(/Next: .*raise steps: above 1 in pinky\.yml\. If the search then stops early, values: field_limits .* gives up the values between an input's two limits\.$/, said)
    # tickoff, on #232: what was never seen comes first on the screen, and isn't what to correct first.
    assert_match(/^Next: correct Problem 1, then run pnk check again\. What was never seen may come from the same mistake, so look at it after\.\n\z/, said)

    File.delete(File.join(@folder, "pinky.yml"))
    # The bounds are beside "searched" there too (#112).
    said = assert_code(0, /^Searched up to 5 steps, with 2 of each kind and a few sample values per field, and not proved:\n  - Ride uses rides \(Passes::Ride\)\n  - Walk uses rides/)
    assert_match(/Pinky can't prove the postcondition of a flow yet\./, said)
  end

  def test_an_id_that_names_nothing_can_be_typed
    FileUtils.rm_rf(@folder)
    FileUtils.cp_r("#{ROOT}/pinky-cli/test/support/ferry", @folder)

    assert_match(/pass_id: missing_pass, passengers: 1\) # missing_pass names no pass, as an id made in Pinky\.from_empty/, check.first)
  end

  def test_a_file_that_was_not_loaded_fails_the_check
    files = Dir.glob("app/passes/**/*.rb", base: @folder).sort_by { |file| [file.include?("events") ? 0 : 1, file] }
    write("app.rb", "require \"pinky\"\n#{["app/passes.rb", *files].map { |file| "require_relative #{file.inspect}\n" }.join}")
    assert_code(0, /1 rule, 1 proved/)

    write("app/extra.rb", "module Extra\nend\n")
    assert_code(1, /Problem 1\. app\/extra\.rb wasn't required.*\n  Next: require the file from app\.rb, or remove it\./)
    write("app.rb", "#{read("app.rb")}require_relative \"app/extra\"\n")
    assert_code(0, /The check passed/)
  end

  # #363: psych, which reads pinky.yml, loads date, and so the app had Date in pnk only. Without pnk, it raises NameError.
  def test_a_library_that_only_pnk_requires_fails_the_check
    change(USE, "def decide(_pass, input) = ", "def decide(_pass, input) = Date.new(2026, 1, 1) && ")
    missing = %r{Problem 1\. app/passes/operations/use_rides\.rb:14 uses Date, and the app never requires date\n.*NameError\.\n  Next: add require "date" to app\.rb\.}
    assert_code(1, missing)
    write("pinky.yml", "search:\n  steps: 5\n")
    assert_code(1, missing)

    # The app may require it where it uses it, too.
    change(USE, "Date.new", "require(\"date\").then { Date }.new")
    assert_code(0, /The check passed/)
    change(USE, "require(\"date\").then { Date }.new", "Date.new")
    write("app.rb", read("app.rb").sub("require \"pinky\"\n", "require \"pinky\"\nrequire \"date\"\n"))
    assert_code(0, /The check passed/)
  end

  # #410: `Kernel.require` is a method of its own, which went around the one that notes `require`. Each way passes where the
  # app requires date, and fails where it requires another library in the same way.
  def test_every_way_of_require_counts
    # pnk's own `require` is private, as Ruby's is, and `Kernel.require` public.
    refute_respond_to Object.new, :require
    assert_respond_to Kernel, :require
    FileUtils.mkdir_p(File.join(@folder, "lib"))
    app = read("app.rb")
    change(USE, "def decide(_pass, input) = ", "def decide(_pass, input) = Date.new(2026, 1, 1) && ")
    missing = /use_rides\.rb:14 uses Date, and the app never requires date/
    { "Kernel.require" => ['Kernel.require "%s"'], "Kernel.send" => ['Kernel.send(:require, "%s")'],
      "require_relative" => ['require_relative "lib/needs"', 'Kernel.require "%s"'],
      "load" => ['load File.join(__dir__, "lib/needs.rb")', 'require "%s"'] }.each do |way, (line, needs)|
      %w[date set].each do |library|
        write("lib/needs.rb", "#{format(needs, library)}\n") if needs
        write("app.rb", app.sub("require \"pinky\"\n", "require \"pinky\"\n#{format(line, library)}\n"))
        library == "date" ? assert_code(0, /The check passed/) : assert_code(1, missing)
      rescue Minitest::Assertion => e
        raise e, "#{way} of #{library}: #{e.message}"
      end
    end

    # Where the code runs, too, and through a wrapper in a gem's file, as Zeitwerk wraps both: with an alias, and a method of
    # the same name, which has a name of its own to load. Once, pnk's `require` went around it, or it around pnk's.
    write("app.rb", app)
    change(USE, "Date.new", "Kernel.require(\"date\").then { Date }.new")
    assert_code(0, /The check passed/)
    wrapper = Dir.mktmpdir("gem")
    write("app.rb", app.sub("require \"pinky\"\n", "require \"pinky\"\nrequire #{"#{wrapper}/wrapper".inspect}\nrequire \"wrapped\"\n"))
    File.write("#{wrapper}/wrapper.rb", <<~RUBY)
      module Kernel
        module_function

        alias_method :wrapped_require, :require
        class << self
          alias_method :wrapped_require, :require
        end

        def require(path) = path == "wrapped" || wrapped_require(path)
      end
    RUBY
    assert_code(0, /The check passed/)
    change(USE, "Kernel.require(\"date\")", "Kernel.require(\"set\")")
    assert_code(1, missing)
  ensure
    FileUtils.remove_entry(wrapper) if wrapper
  end

  # A constant of the app's own, with the name of one that pnk loads, is no problem; `::Date` is.
  def test_only_a_constant_of_the_library_fails_the_check
    FileUtils.mkdir_p(File.join(@folder, "lib"))
    write("lib/date.rb", "module Passes\n  module Date\n    def self.new(*) = 0\n  end\nend\n")
    write("app.rb", read("app.rb").sub("require \"pinky\"\n", "require \"pinky\"\nrequire_relative \"lib/date\"\n"))
    change(USE, "def decide(_pass, input) = ", "def decide(_pass, input) = Date.new(2026, 1, 1) && ")
    assert_code(0, /The check passed/)

    change(USE, "Date.new", "::Date.new")
    assert_code(1, /use_rides\.rb:14 uses Date, and the app never requires date/)
  end

  def test_nothing_the_app_does_decides_the_exit_code
    # Those that Ruby can't catch are refused, and named: they once gave exit code 0 and no report (#319).
    { "exit 0" => nil, "exit 1" => nil, "abort" => nil, "exit!(0)" => "exit!", "exec('true')" => "exec",
      "Process.daemon" => "Process.daemon", "fork { }" => "fork" }.each do |ending, called|
      app, use = read("app.rb"), read(USE)
      # The thread ends the program while the search runs this guard.
      write("app.rb", "#{app}\n$go = Queue.new\nThread.new { $go.pop; #{ending} }\n")
      change(USE, GUARD, "$go << 1; sleep 0.001\n      #{GUARD}")
      out, err, code = check

      assert_equal [2, ""], [code, out], ending
      assert_match(/\AThe program was ended while pnk was running#{": the app called #{Regexp.escape(called)}" if called}\.\nNext: /, err, ending)
      write("app.rb", app)
      write(USE, use)
    end

    write("app.rb", "#{read("app.rb")}\nat_exit { exit 1 }\n")
    assert_code(0, /The check passed/)
    change(USE, GUARD, "#{GUARD} + 1")
    change("app.rb", "exit 1", "exit 0")
    assert_code(1, /The check failed/)
  end

  # After the proofs, while pnk writes its files, the app's threads may still run. Here one ends the program while pnk makes its
  # verdict: no check ends with exit code 0 and no report then either (#319).
  def test_a_thread_that_ends_the_program_after_the_proofs_leaves_no_answer
    app = read("app.rb")
    after = "Pinky::Internal::CLI::Check::Verdict.prepend(Module.new { def initialize(...) = (super; $go << 1; sleep 1) })"
    { "Process.daemon" => "Process.daemon", "exit!(0)" => "exit!" }.each do |ending, called|
      write("app.rb", "#{app}\n$go = Queue.new\nThread.new { $go.pop; #{ending} }\n#{after}\n")
      out, err, code = check

      assert_equal [2, ""], [code, out], ending
      assert_match(/\AThe program was ended while pnk was running: the app called #{Regexp.escape(called)}\.\nNext: /, err)
    end
    # Once the verdict is made, before the report or the document is written: they once gave exit code 0 and no output (#415).
    { [] => "Report.prepend(Module.new { def to_s", ["--json"] => "Facts.prepend(Module.new { def to_h" }.each do |json, hook|
      write("app.rb", "#{app}\n$go = Queue.new\nThread.new { $go.pop; exit!(0) }\nPinky::Internal::CLI::Check::#{hook} = ($go << 1; sleep 1; super) })\n")
      out, err, code = check(*json)

      assert_equal 2, code, json
      json.empty? ? assert_empty(out) : assert_equal(2, JSON.parse(out)["exit_code"])
      assert_match(/^The program was ended while pnk was running: the app called exit!\.\nNext: /, err)
    end
    # The same thread, which waits for nothing that comes.
    write("app.rb", "#{app}\n$go = Queue.new\nThread.new { $go.pop; exit!(0) }\n")
    assert_code(0, /The check passed/)
  end

  # Once the report is out, the app's at_exit and trap(:EXIT) still run. One that ends the program with exit! once gave exit
  # code 0 to a check that failed, and the report could be lost in a buffer (#415).
  def test_nothing_after_the_report_changes_the_exit_code
    app = read("app.rb")
    change(USE, GUARD, "#{GUARD} + 1")
    # On Ruby 4, a SystemExit raised in trap(:EXIT) ends the program after pnk's own at_exit, and gives no answer.
    trapped = RUBY_VERSION >= "4" ? 2 : 1
    { "at_exit { exit!(0) }" => 1, "trap(:EXIT) { exit!(0) }" => trapped, "at_exit { Process.daemon }" => 1,
      "at_exit { $stdout.reopen(File::NULL) }" => 1 }.each do |ending, expected|
      write("app.rb", "#{app}\n#{ending}\n")
      assert_code(expected, /^The check failed/)
      out, _, code = check("--json")

      assert_equal [expected, 1], [code, JSON.parse(out)["exit_code"]], ending
    end
    # The same app, whose check passes.
    change(USE, "#{GUARD} + 1", GUARD)
    assert_code(0, /^The check passed/)
  end

  # pnk check refuses them while the app loads too: they once gave exit code 0 and no report (#415).
  def test_an_app_that_ends_the_program_while_it_loads_has_no_answer
    app = read("app.rb")
    { "exit!(0)" => "exit!", "exec('true')" => "exec", "Process.daemon" => "Process.daemon", "fork { }" => "fork" }.each do |ending, called|
      write("app.rb", "#{app}\n#{ending}\n")
      said = assert_code(2, /^The app doesn't load: it calls #{Regexp.escape(called)} \(SystemExit, at app\.rb:\d+\)\nNext: take #{Regexp.escape(called)} out of app\.rb/)
      refute_match(/The check/, said)
    end
    write("app.rb", "#{app}\nexit 0\n")
    assert_code(2, /^The app doesn't load: it ends the program with exit code 0 .*\nNext: take exit and abort out of app\.rb/)
  end

  # The report goes to a copy of standard output made before the app loads. A guard that changed $stdout or its file
  # descriptor once hid it, and the check still gave its exit code (#415).
  def test_what_the_app_does_to_its_outputs_hides_no_report
    use, app = read(USE), read("app.rb")
    ["$stdout.reopen(File::NULL)", "STDOUT.reopen(File::NULL)", "($stdout = File.open(File::NULL, 'w'))",
     "IO.for_fd(1, autoclose: false).reopen(File::NULL)", "$stderr.reopen(File::NULL)"].each do |change|
      [[GUARD, 0, "passed"], ["#{GUARD} + 1", 1, "failed"]].each do |guard, code, verdict|
        write(USE, use.sub(GUARD) { "#{change}\n      #{guard}" })
        assert_code(code, /^The check #{verdict}/)
        write(USE, use)
        write("app.rb", "#{app}\n#{change}\n")
        change(USE, GUARD, guard)
        assert_code(code, /^The check #{verdict}/)
        write(USE, use)
        write("app.rb", app)
      end
    end
    # What the app printed comes before the report, as it did when both went through $stdout. Here it prints after the last
    # proof, since Ruby writes out what $stdout holds whenever pnk starts Z3.
    write("app.rb", "#{app}\nPinky::Internal::CLI::Check::Verdict.prepend(Module.new { def initialize(...) = (super; print(\"late\\n\")) })\n")
    assert_match(/^late\n(?:.*\n)*Passes: 1 rule, 1 proved$/, check.first)
    write("app.rb", app)
    # What says that a check has no answer is on standard error, also once the app sent $stderr elsewhere.
    write(USE, use)
    loads_during_the_proof("$stderr.reopen(File::NULL)")
    _, err, code = check
    assert_equal 2, code
    assert_match(%r{^Next: require lib/lazy\.rb where the app loads its code}, err)
  end

  # A guard that ends the program, or splits it in two, is the app's bug, and the search shows the run. Process.daemon once
  # ended the check with exit code 0 and no report, and went on in the background (#319).
  def test_code_that_ends_the_program_is_a_finding
    { "exit 0" => "exit", "exit!(0)" => "exit!", "abort" => "exit", "exec('true')" => "exec", "Process.daemon" => "Process.daemon",
      "Process.daemon(true, true)" => "Process.daemon", "fork { }" => "fork", "fork || exit!(0)" => "fork",
      "IO.popen('-') { }" => "fork" }.each do |ending, said|
      whole = read(USE)
      change(USE, GUARD, "(#{ending}) if input.rides == 2\n      #{GUARD}")
      out = assert_code(1, /The code fails: Passes::UseRides/)
      assert_match(/^  Passes::UseRides raised SystemExit: #{Regexp.escape(said)}\.$/, out, ending)
      write(USE, whole)
    end
    # Nothing of it stays behind for the guard as it was.
    assert_code(0, /The check passed/)
  end

  def test_a_search_that_stops_says_so_and_passes
    write("pinky.yml", "search:\n  states: 3\n")
    said = assert_code(0, /^stopped early: at 3 states, before the search was finished$/)
    # What the levels rest on says it stopped, beside "searched" (#112). No rule reads searched here, so none says it again.
    assert_match(/^  Searched, stopped early: at 3 states, every run of up to 1 step of 5, with 2 of each kind and a few sample values per field\.$/, said)
    refute_match(/not proved/, said)

    assert_match(/^  Next: to look further, raise states: in pinky\.yml\.$/, said)
    # The same on every Ruby, since the calls are made in the order of exposes (#238).
    assert_match(/^  no run had Passes::ShowPass accepted.*\n  no run had Passes::UseRides accepted/, said)
    assert_match(/^The check passed, with 2 things that no run reached, listed above\. /, said)
  end

  def test_there_is_no_answer_without_something_to_check
    assert_code(2, /has no module Pases\. Did you mean Passes\?/, "Pases")
    assert_code(2, /takes the name of one module/, "Passes", "Passes")
    assert_code(2, /takes the name of one module/, "--strictly")
    assert_code(2, /takes the name of one module, or nothing, and --strict/, "--strict", "--strict")
    assert_code(2, /Z3 can't be started/, env: { "PATH" => "/nowhere" })
    write("pinky.yml", "search:\n  stats: 3\n")
    assert_code(2, /knows no key stats/)
    File.delete(File.join(@folder, "pinky.yml"))
    FileUtils.rm_rf(File.join(@folder, "app/passes"))
    write(MODULE, "module Passes\n  extend Pinky::BoundedContext\nend\n")
    assert_code(2, /exposes no operation and no flow, so there is nothing to check/)
    File.delete(File.join(@folder, MODULE))
    assert_code(2, /has no module, so there is nothing to check/)
  end

  # What a clock changed can't be made to happen on purpose here, so the results of a real check are changed.
  def verdict(unsteady: nil, unloaded: [], &rule)
    planned = Internal::CLI::Settings.new("search:\n  steps: 2\n  per_kind: 1\n", [Counted]).searches.first
    progress = Check::Progress.new(planned)
    proof = Internal::Proof.run(Counted, bounds: planned.bounds, watch: progress)
    levels = proof.levels
    rules = rule ? levels.rules.map(&rule) : levels.rules
    proof = proof.with(levels: levels.with(rules:, unsteady:))
    Check::Verdict.new([Check::Checked.new(modules: [Counted], together: [Counted], proof:, progress:)], unloaded)
  end

  UNSTEADY = Internal::Levels::Unsteady.new(reason: "Z3 took more than 120 seconds", next_step: "run the check again")

  def test_a_level_that_a_clock_may_have_changed_is_no_answer
    assert_equal 0, verdict.code
    assert_equal 2, verdict(unsteady: UNSTEADY).code
    assert_match(/no answer/, Check::Report.new(verdict(unsteady: UNSTEADY)).to_s)

    late = verdict { |rule| rule.with(out_of_time: true) }
    assert_equal 2, late.code
    assert_match(/ran out.*\n.*\nNext: run pnk check again/, late.no_answer)
    # Also one that fails for it alone.
    low = proc { |rule| rule.with(level: :runtime, problems: ["It is too low."]) }
    assert_equal 1, verdict(&low).code
    assert_equal 2, verdict(unsteady: UNSTEADY, &low).code
    assert_equal 2, verdict { |rule| low.call(rule).with(out_of_time: true) }.code
  end

  def test_a_problem_stays_one_beside_an_unsteady_level_and_both_are_said
    found = verdict(unsteady: UNSTEADY, unloaded: ["app/extra.rb"])
    said = Check::Report.new(found).to_s

    assert_equal 1, found.code
    assert_match(/No level in this report can be trusted: Z3 took more than 120 seconds\./, said)
    assert_match(/The check failed: 1 problem/, said)
  end

  # With accept: :searched, the unconfirmed case is the only sign of a bug that no run reaches (chirp, on #215).
  def test_an_unconfirmed_case_is_said_when_the_check_passes
    change(AGGREGATE, "refusal: :not_enough_rides", "refusal: :not_enough_rides, accept: :searched, because: \"a test\"")
    change(USE, GUARD, "#{GUARD} || (pass.rides_left >= 50 && input.rides == pass.rides_left + 1)")
    said = assert_code(0, /^UNCONFIRMED: a pass never has fewer than zero rides left/)

    assert_match(/^The check passed, with 1 unconfirmed case, listed above\./, said)
  end

  def test_a_place_in_the_code_is_a_short_path
    change(AGGREGATE, "pass.rides_left >= 0", "pass.rides_left.to_s[0] != \"-\"")
    said = assert_code(1, /The prover can't follow this code: .*, at app\/passes\/aggregates\/pass\.rb:\d+\.$/)

    refute_includes said, File.realpath(@folder)
  end

  # The ferry company's Schedule refuses with a code that no rule names, and nothing is wrong in Passes.
  def test_the_module_that_holds_the_others_back_is_named
    FileUtils.rm_rf(@folder)
    FileUtils.cp_r("#{ROOT}/pinky-cli/test/support/ferry", @folder)

    assert_code(1, /^The check failed: 2 problems, listed above\. All in Crossings: nothing has to be corrected in Passes\.$/)
  end

  # The guard of UseRides loads a file for an input of 77, which only the proof gives (#229).
  def loads_during_the_proof(file = "")
    FileUtils.mkdir_p(File.join(@folder, "lib"))
    write("lib/lazy.rb", "#{file}\nmodule Lazy\n  def self.kept(rides) = rides\nend\n")
    write("app.rb", "autoload :Lazy, File.join(__dir__, \"lib/lazy.rb\")\n#{read("app.rb")}")
    change(USE, GUARD, "(input.rides == 77 ? Lazy.kept(input.rides) : input.rides.abs) <= pass.rides_left")
  end

  def test_a_file_read_during_the_check_is_no_answer_and_is_named
    loads_during_the_proof
    out, err, code = check

    assert_equal 2, code, out + err
    assert_match(%r{No level in this report can be trusted: it read lib/lazy\.rb while it ran}, err)
    assert_match(%r{^Next: require lib/lazy\.rb where the app loads its code, with require_relative if it's the app's own file, so that production has it too}, err)
    refute_match(/The check passed/, out)
  end

  def test_a_problem_beside_a_file_read_during_the_check_is_a_problem
    loads_during_the_proof
    change(USE, "<= pass.rides_left", "<= pass.rides_left + 1")
    said = assert_code(1, /^Problem 1\. A rule breaks: a pass never has fewer than zero rides left/)

    assert_match(%r{it read lib/lazy\.rb while it ran}, said)
  end

  # printfarm's (#243): what the module exposes is looked up before any proof starts, and that reads the file, which sets a
  # table that another operation reads. Only an app that requires its files by hand can leave one to autoload.
  def left_to_autoload(rides: 0, first: -1, sets: "RIDES[:first] = 5")
    FileUtils.rm_rf(File.join(@folder, "app"))
    FileUtils.mkdir_p(File.join(@folder, "lib"))
    write("app.rb", <<~RUBY)
      require "pinky"
      RIDES = { first: #{first} }
      module Cards
        extend Pinky::BoundedContext
        exposes :open, :make
        autoload :Open, File.join(__dir__, "lib/open.rb")
        class Made < Pinky::Event; field :rides, Integer; end
        class Card < Pinky::Aggregate
          field :rides, Integer
          invariant("rides are left") { |card| card.rides >= 0 }
          evolve { creates(Made) { |event| new(rides: event.rides) } }
        end
        class Make < Pinky::Operation
          creates Card
          emits Made
          def decide(_input) = [Made.new(rides: RIDES[:first])]
        end
      end
    RUBY
    write("lib/open.rb", <<~RUBY)
      #{sets}
      module Cards
        class Open < Pinky::Operation
          creates Card
          emits Made
          def decide(_input) = [Made.new(rides: #{rides})]
        end
      end
    RUBY
  end

  def test_a_file_read_to_find_what_a_module_exposes_is_no_answer
    left_to_autoload
    said = assert_code(2, %r{No level in this report can be trusted: it read lib/open\.rb while it ran})

    refute_match(/The check passed|[1-9] proved/, said)
    # Nothing is written from a check without an answer (#49, #29).
    %w[sig contracts].each { |folder| refute_path_exists File.join(@folder, folder) }
  end

  # No flow links the two modules, so each has its own search. The file of Cards still changes what Early reads.
  def test_a_file_read_for_one_module_leaves_no_answer_for_another_that_no_flow_links_to_it
    left_to_autoload
    write("app.rb", <<~RUBY)
      #{read("app.rb")}
      module Early
        extend Pinky::BoundedContext
        exposes :start
        class Started < Pinky::Event; field :rides, Integer; end
        class Trip < Pinky::Aggregate
          field :rides, Integer
          invariant("a trip has rides") { |trip| trip.rides >= 0 }
          evolve { creates(Started) { |event| new(rides: event.rides) } }
        end
        class Start < Pinky::Operation
          creates Trip
          emits Started
          def decide(_input) = [Started.new(rides: RIDES[:first])]
        end
      end
    RUBY

    [[], ["Early"], ["Cards"]].each do |named|
      said = assert_code(2, %r{No level in this report can be trusted: it read lib/open\.rb while it ran}, *named)

      assert_match(/^Early: 1 rule, 1 checked at runtime only$/, said) unless named == ["Cards"]
      refute_match(/The check passed|[1-9] proved/, said)
    end
  end

  # The search never starts, so nothing is said of the file that was read.
  def test_a_file_that_pinky_did_not_write_is_refused_before_the_search
    left_to_autoload
    { "contracts/cards.json" => "a contract", "sig/pinky/cards.rbs" => "a file" }.each do |file, kind|
      FileUtils.mkdir_p(File.dirname(File.join(@folder, file)))
      write(file, "# mine\n")
      said = assert_code(2, /\A#{Regexp.escape(file)} isn't #{kind} that Pinky wrote/)

      refute_match(/Searched|it read/, said)
      assert_equal "# mine\n", read(file)
      File.delete(File.join(@folder, file))
    end
  end

  # chirp's (#294): the check asks for the module's name before it looks up anything that the module exposes, to know the
  # files that it will write too.
  def test_a_file_that_a_modules_own_name_reads_is_no_answer
    left_to_autoload
    change("app.rb", "  autoload :Open, File.join(__dir__, \"lib/open.rb\")\n", "")
    change("app.rb", "exposes :open, :make", "exposes :make\n  def self.name = (require File.expand_path(\"lib/open.rb\", __dir__); super)")
    write("lib/open.rb", "RIDES[:first] = 5\n")

    assert_code(2, %r{it read lib/open\.rb while it ran})
  end

  def test_a_broken_rule_is_still_said_beside_such_a_file
    left_to_autoload(rides: -1)
    said = assert_code(1, /^Problem 1\. A rule breaks: rides are left \(Cards::Open\)/)

    assert_match(%r{it read lib/open\.rb while it ran}, said)
  end

  # Pinky can't tell a file that changes nothing from one that does. What it says to do gives the answer. Ruby reads files
  # of its own for the encodings of pinky.yml, and they are none of the app's.
  def test_a_harmless_file_is_no_answer_too_until_the_app_requires_it
    left_to_autoload(first: 0, sets: "")
    write("pinky.yml", "search:\n  steps: 2 # d\u00e9j\u00e0 vu\n")
    said = assert_code(2, /^Next: require \S+ where the app loads its code, with require_relative if it's the app's own file/)

    write("app.rb", "#{read("app.rb")}require_relative #{said[/^Next: require (\S+)/, 1].inspect}\n")
    [{}, { "LC_ALL" => "C" }].each do |env|
      assert_match(/^Cards: 1 rule, 1 proved$/, assert_code(0, /^The check passed\./, env:))
      %w[sig/pinky/cards.rbs contracts/cards.json].each { |file| assert_path_exists File.join(@folder, file) }
    end
  end

  # What is wrong with the linked module's rule is said, and not the missing answer in its place (#234).
  def test_a_linked_accept_without_its_reason_is_said_beside_a_file_read_during_the_check
    linked(", accept: :searched", holds: "card.n >= 1")
    loads_during_the_proof
    said = assert_code(1, /^Problem 1\. A rule doesn't reach its level: n is allowed \(Cards::Card\)\n  accept: :searched needs a reason, and because: is missing\.\n  Next: write why/, "Passes")

    assert_match(%r{^No level in this report can be trusted: it read lib/lazy\.rb}, said)
  end

  # Two modules that no flow links are two searches in one process: the first reads the file, and the second finds it read.
  # The rule of the one that read it accepts checking at runtime, which no answer is below too.
  def test_a_file_read_in_one_of_two_checks_never_passes_the_command
    FileUtils.mkdir_p(%w[aggregates operations].map { |kind| File.join(@folder, "app/cards", kind) })
    write("app/cards.rb", "module Cards\n  extend Pinky::BoundedContext\n  exposes :make\nend\n")
    write("app/cards/events.rb", "module Cards\n  class Made < Pinky::Event; end\nend\n")
    write("app/cards/aggregates/card.rb", <<~RUBY)
      module Cards
        class Card < Pinky::Aggregate
          field :n, Integer
          invariant("n is zero") { |card| card.n == 0 }
          evolve { creates(Made) { new(n: 0) } }
        end
      end
    RUBY
    write("app/cards/operations/make.rb", "module Cards\n  class Make < Pinky::Operation\n    creates Card\n    emits Made\n    def decide(_input) = [Made.new]\n  end\nend\n")
    loads_during_the_proof

    ["", ", accept: :runtime, because: \"sampled\""].each do |accept|
      change(AGGREGATE, "refusal: :not_enough_rides", "refusal: :not_enough_rides#{accept}")
      out, err, code = check

      assert_equal 2, code, accept + out + err
      assert_match(%r{No level in this report can be trusted: it read lib/lazy\.rb}, err)
      refute_match(/The check passed/, out)
    end
  end

  # printfarm's RegisterPrinter has 14 fields (#232). With the default, 10,000 of its inputs are tried (RFC 0023), so only
  # an app that raises inputs: is warned.
  def test_very_many_calls_are_said_before_they_are_made
    watch = Internal::Unwatched.dup
    watch.define_singleton_method(:trying) { |*told| throw :told, told }
    { 10_000 => 10_000, 300_000_000 => 4**14 }.each do |inputs, calls|
      told = catch(:told) { Internal::Search.run(Wide, bounds: Internal::Search::BOUNDS.with(inputs:), watch:) }
      assert_equal [Wide::Register, calls, 4**14], told
    end
    told = [Wide::Register, 4**14, 4**14]

    planned = Internal::CLI::Settings.new("search:\n  inputs: 300_000_000\n", [Wide]).searches.first
    _, err = capture_io { 2.times { Check::Progress.new(planned, [Counted]).tap { |progress| 2.times { progress.trying(*told) } } } }
    assert_equal 2, err.scan("Next: ").size
    assert_match(/\AThe search makes 268,435,456 calls of CheckTest::Wide::Register from one state, with inputs: 300,000,000\. .* very long\.\n/, err)
    assert_match(/\nNext: press Ctrl-C to stop it, and lower inputs: in pinky\.yml, or check another module by its name, such as pnk check CheckTest::Counted\.\n/, err)

    _, alone = capture_io { Check::Progress.new(planned).trying(*told) }
    assert_match(/\nNext: press Ctrl-C to stop it, and lower inputs: in pinky\.yml\.\n\z/, alone)
    assert_silent { Check::Progress.new(planned).trying(Wide::Register, 100_000, 100_000) }
  end

  def test_the_slowest_operation_comes_first
    planned = Internal::CLI::Settings.new("", [Counted]).searches.first
    progress = Check::Progress.new(planned)
    proof = Internal::Proof.run(Counted, bounds: planned.bounds)
    progress.called(Counted::Make, 10, 1.0)
    progress.called(Counted::Look, 20, 2.0)
    # What the proof cost counts too.
    progress.judged(Counted::Make, 3, 4.0)
    said = Check::Report.new(Check::Verdict.new([Check::Checked.new(modules: [Counted], together: [Counted], proof:, progress:)], [])).to_s

    assert_match(/slowest first.*\n  CheckTest::Counted::Make  10 calls  1\.0 s  3 paths  4\.0 s\n  CheckTest::Counted::Look  20 calls  2\.0 s$/, said)
  end

  def test_what_was_never_seen_is_grouped_by_cause
    write("pinky.yml", "search:\n  steps: 1\n")
    said = assert_code(0, /^Never seen within the search's bounds, \d+ times:$/)

    assert_equal 1, said.scan("Never seen").size
    assert_match(/raise steps: above 1 in pinky\.yml\.$/, said)
    # A reader mustn't take "passed" for "everything was tried" (tickoff, on #232).
    assert_match(/^The check passed, with 2 things that no run reached, listed above\. /, said)
  end

  # printfarm, on #289: with no call over the limit, 33 aggregates make the calls so many, and lowering inputs: is no help.
  def test_the_warning_names_the_bound_that_makes_the_calls_so_many
    { [103_125, 3_125] => ["per_kind", "33"], [330_000, 15_625] => ["inputs", "10,000"] }.each do |(calls, inputs), (bound, now)|
      planned = Internal::CLI::Settings.new("search:\n  per_kind: 33\n", [Wide]).searches.first
      _, err = capture_io { Check::Progress.new(planned).trying(Wide::Register, calls, inputs) }

      assert_match(/ from one state, with #{bound}: #{now}\. This can take very long\.\nNext: press Ctrl-C to stop it, and lower #{bound}: in pinky\.yml\.\n\z/, err)
    end
  end

  # RFC 0023's example, and what it says of the two checks.
  CABINS = {
    "app/cabins.rb" => "module Cabins\n  extend Pinky::BoundedContext\n  exposes :reserve\n  exposes :book, to: :flows\nend\n",
    "app/cabins/events.rb" => "module Cabins\n  class CabinBooked < Pinky::Event\n    field :people, Integer\n  end\nend\n",
    "app/cabins/aggregates/booking.rb" => <<~RUBY,
      module Cabins
        class Booking < Pinky::Aggregate
          field :people, Integer
          invariant("a cabin holds four people", refusal: :cabin_full) { |booking| booking.people <= 4 }
          evolve { creates(CabinBooked) { |event| new(people: event.people) } }
        end
      end
    RUBY
    "app/cabins/operations/book.rb" => <<~RUBY,
      module Cabins
        class Book < Pinky::Operation
          creates Booking
          emits CabinBooked
          input { %i[adults seniors students children infants crew].each { |kind| field kind, Integer, min: 0, max: 9 } }
          requires("someone travels", refusal: :nobody, next: "Add a traveller.") { |input| people(input).positive? }
          requires("the cabin is large enough", refusal: :cabin_full, next: "Book a second cabin.") { |input| people(input) <= 4 }
          def self.people(input) = input.adults + input.seniors + input.students + input.children + input.infants + input.crew
          def decide(input) = [CabinBooked.new(people: Book.people(input))]
        end
      end
    RUBY
    "app/cabins/flows/reserve.rb" => <<~RUBY
      module Cabins
        class Reserve < Pinky::Flow
          part Book
          ensures("a reserved cabin has someone in it", refusal: :nobody) { |_before, after, _input| after.booking.people.positive? }
        end
      end
    RUBY
  }.freeze

  def cabins = files(CABINS)

  # The same with 160 inputs instead of 15,625, for what doesn't depend on how many there are. The limit is given in pinky.yml.
  # The adults keep more numbers than the search tries, so that the two can't be taken for each other.
  def small_cabins
    cabins
    change("app/cabins/operations/book.rb", "max: 9", "max: kind == :adults ? 9 : 1")
  end

  def limit_cabins(**bounds)
    write("pinky.yml", "search:\n  modules:\n    Cabins:\n#{bounds.map { |name, value| "      #{name}: #{value}\n" }.join}")
  end

  def files(texts)
    texts.each do |file, text|
      FileUtils.mkdir_p(File.dirname(File.join(@folder, file)))
      write(file, text)
    end
  end

  # With the limit that Pinky has by itself.
  def test_a_call_with_too_many_inputs_is_searched_in_part
    cabins
    said = assert_code(0, /^Cabins: 2 rules, 1 proved, 1 searched$/, "Cabins")

    assert_match(/^  Searched in part, up to 5 steps, .*, and 10,000 of the 15,625 inputs of Cabins::Reserve\.$/, said)
    assert_match(/^searched in part: some inputs were left out\n  Cabins::Reserve: 10,000 of 15,625 inputs were tried\.$/, said)
    assert_match(/^Never seen .*: the guard "someone travels" of Cabins::Book never refused a call\.\n/, said)
    assert_match(/^Next: raise inputs: above 10,000 in pinky\.yml, since Cabins::Reserve was tried in part\.$/, said)
    assert_match(/^The check passed, with 1 thing that no run reached and 1 call searched in part, listed above\. /, said)
    refute_match(/stopped early|remove|no higher bound|raise states/, said)

    # What Next: says to do.
    write("pinky.yml", "search:\n  modules:\n    Cabins:\n      inputs: 15_625\n")
    whole = assert_code(0, /^The check passed\. /, "Cabins")
    refute_match(/in part|Never seen|left out/, whole)
  end

  # RFC 0023: the file says what was left out, whether the search stopped early too or not.
  def test_a_search_in_part_writes_its_contract_and_says_so_there
    small_cabins
    limit_cabins(inputs: 10)
    recorded = -> { Internal::Contract.read(read("contracts/cabins.json"), "Cabins") }
    in_part = -> { recorded.().calls.select(&:in_part).map(&:name) }
    said = assert_code(0, %r{Created contracts/cabins\.json and contracts/passes\.json\. Commit})
    refute_match(/No contract/, said)
    assert_equal [%w[reserve], false, 5, 10], [in_part.(), *recorded.().search.then { |search| [search.exhausted, search.steps_covered, search.inputs] }]
    assert_equal [5, 2], recorded.().calls.find { |call| call.name == "reserve" }.inputs.map(&:given).uniq
    # Passes has a search of its own, which left nothing out.
    assert Internal::Contract.read(read("contracts/passes.json"), "Passes").search.exhausted
    refute_match(/contracts/, assert_code(0, /^The check passed/))

    limit_cabins(inputs: 10, states: 2)
    assert_match(/^stopped early: at 2 states/, assert_code(0, %r{Updated contracts/cabins\.json\. Review}))
    assert_equal [%w[reserve], false, true], [in_part.(), *recorded.().search.then { |search| [search.exhausted, search.steps_covered < 5] }]

    limit_cabins(inputs: 160)
    assert_code(0, %r{Updated contracts/cabins\.json\. Review})
    assert_equal [[], true, 160], [in_part.(), *recorded.().search.then { |search| [search.exhausted, search.inputs] }]
  end

  # storefront's (#320). Street's flow has a part of Depot, and only Depot has a lower inputs:, so only Depot's search leaves
  # some out. Its rule then rests on less, and once no line of the comparison was a weakening.
  LINKED = {
    "app/depot.rb" => "module Depot\n  extend Pinky::BoundedContext\n  exposes :park, to: :flows\nend\n",
    "app/depot/events.rb" => "module Depot\n  class Parked < Pinky::Event\n    field :row, Integer\n  end\nend\n",
    "app/depot/aggregates/slot.rb" => <<~RUBY,
      module Depot
        class Slot < Pinky::Aggregate
          field :row, Integer
          invariant("a row has a number") { |slot| slot.row >= 0 }
          evolve { creates(Parked) { |event| new(row: event.row) } }
        end
      end
    RUBY
    "app/depot/operations/park.rb" => <<~RUBY,
      module Depot
        class Park < Pinky::Operation
          creates Slot
          emits Parked
          input { %i[row height].each { |name| field name, Integer, min: 0, max: 1 } }
          def decide(input) = [Parked.new(row: input.row)]
        end
      end
    RUBY
    "app/street.rb" => "module Street\n  extend Pinky::BoundedContext\n  exposes :arrive\nend\n",
    "app/street/flows/arrive.rb" => "module Street\n  class Arrive < Pinky::Flow\n    part Depot::Park\n  end\nend\n"
  }.freeze

  def test_a_module_whose_own_search_left_inputs_out_of_a_linked_call_says_so_and_a_loss_there_is_a_weakening
    files(LINKED)
    write("pinky.yml", "search:\n  steps: 2\n  per_kind: 1\n  modules:\n    Depot:\n      inputs: 10\n")
    recorded = -> { %w[Depot Street].to_h { |name| [name, Internal::Contract.read(read("contracts/#{name.downcase}.json"), name)] } }
    assert_code(0, %r{Created .*contracts/depot\.json})
    before = recorded.()
    change("app/depot/operations/park.rb", "max: 1", "max: 9")
    assert_code(0, %r{Updated contracts/depot\.json and contracts/street\.json})
    after = recorded.()

    assert_equal [true, true], [after["Street"].search.exhausted, after["Street"].calls.first.in_part.nil?]
    assert_equal [%w[Street arrive]], after["Depot"].search.linked_in_part.map { |call| [call.module, call.name] }
    weaker = Internal::Contract::Comparison.of_app(before, after).select { |change| change.kind == :weakening }
    assert_equal ["Depot: search: Street.arrive"], weaker.map(&:where)
    assert_match(/row was given 2 values, and is now given 5; height was given 2 values, and is now given 5\. No file says whether /, weaker.first.message)
    assert_match(/\Aask for less in this call, or raise inputs: /, weaker.first.next_step)
  end

  PORT = {
    "app/port.rb" => "module Port\n  extend Pinky::BoundedContext\n  exposes :build, :hire\nend\n",
    "app/port/events.rb" => "module Port\n  class Built < Pinky::Event\n    field :seats, Integer\n  end\n\n  class Hired < Pinky::Event; end\nend\n",
    "app/port/aggregates/boat.rb" => <<~RUBY,
      module Port
        class Boat < Pinky::Aggregate
          field :seats, Integer
          invariant("a boat has a seat", refusal: :no_seat) { |boat| boat.seats >= 1 }
          evolve { creates(Built) { |event| new(seats: event.seats) } }
        end
      end
    RUBY
    "app/port/aggregates/crew.rb" => "module Port\n  class Crew < Pinky::Aggregate\n    evolve { creates(Hired) { |_| new } }\n  end\nend\n",
    "app/port/operations/build.rb" => <<~RUBY,
      module Port
        class Build < Pinky::Operation
          creates Boat
          emits Built
          input { field :seats, Integer, min: 1, max: 5 }
          def decide(input) = [Built.new(seats: input.seats)]
        end
      end
    RUBY
    "app/port/operations/hire.rb" => <<~RUBY
      module Port
        class Hire < Pinky::Operation
          creates Crew
          emits Hired
          input do
            field :for_what, Pinky::Id
            field :hours, Integer, min: 1, max: 9
          end
          def decide(_input) = [Hired.new]
        end
      end
    RUBY
  }.freeze

  # The file is one that `pnk check` wrote before format 2, when a boat could have 9 seats. RFC 0022: it stays readable.
  def test_a_contract_of_format_1_is_brought_up_to_date_once_and_keeps_what_it_remembers
    files(PORT)
    FileUtils.mkdir_p(File.join(@folder, "contracts"))
    write("contracts/port.json", read_support("port.format1.json"))
    assert_code(0, %r{Updated contracts/port\.json\. Review what changed there}, "Port")
    now = Internal::Contract.read(read("contracts/port.json"), "Port")
    assert_equal [Internal::Contract::FORMAT, [1, 2, 4, 5], [8, 9]], [now.format, *now.calls.first.inputs.first.then { |seats| [seats.tried, seats.not_allowed] }]
    refute_match(/contracts/, assert_code(0, /^The check passed/, "Port").lines.last.sub(/The files of .*/, ""))
  end

  # chirp's (#289): the search calls the flow with one key at most, and only the proof calls it with two, where it has 225
  # inputs. The one that breaks the rule is left out, and once the check passed with no word of it.
  DESK = {
    "app/desk.rb" => "module Desk\n  extend Pinky::BoundedContext\n  exposes :cut_key, :open_box\n  exposes :read_key, :turn_dials, :open, to: :flows\nend\n",
    "app/desk/events.rb" => <<~RUBY,
      module Desk
        class Cut < Pinky::Event
          field :teeth, Integer
        end
        class Opened < Pinky::Event
          field :low, Integer
          field :high, Integer
        end
      end
    RUBY
    "app/desk/aggregates/key.rb" => <<~RUBY,
      module Desk
        class Key < Pinky::Aggregate
          field :teeth, Integer
          evolve { creates(Cut) { |event| new(teeth: event.teeth) } }
        end
      end
    RUBY
    "app/desk/aggregates/box.rb" => <<~RUBY,
      module Desk
        class Box < Pinky::Aggregate
          field :low, Integer
          field :high, Integer
          invariant("keys 1 and 2 open no box", accept: :searched, because: "a trial") { |box| !(box.low == 1 && box.high == 2) }
          evolve { creates(Opened) { |event| new(low: event.low, high: event.high) } }
        end
      end
    RUBY
    "app/desk/operations/cut_key.rb" => <<~RUBY,
      module Desk
        class CutKey < Pinky::Operation
          creates Key
          emits Cut
          input { field :teeth, Integer, min: 1, max: 2 }
          def decide(input) = [Cut.new(teeth: input.teeth)]
        end
      end
    RUBY
    "app/desk/operations/read_key.rb" => "module Desk\n  class ReadKey < Pinky::Operation\n    reads Key\n    answers :teeth\n  end\nend\n",
    "app/desk/operations/turn_dials.rb" => <<~RUBY,
      module Desk
        class TurnDials < Pinky::Operation
          reads Key
          answers :teeth
          input { %i[a b].each { |name| field name, Integer, min: 0, max: 9 } }
          requires("the dials are right", refusal: :wrong_dials, next: "Turn them.") { |_key, input| [input.a, input.b] == [0, 2] }
        end
      end
    RUBY
    "app/desk/operations/open.rb" => <<~RUBY,
      module Desk
        class Open < Pinky::Operation
          creates Box
          emits Opened
          input { %i[low high].each { |name| field name, Integer } }
          def decide(input) = [Opened.new(low: input.low, high: input.high)]
        end
      end
    RUBY
    "app/desk/flows/open_box.rb" => <<~RUBY
      module Desk
        class OpenBox < Pinky::Flow
          part TurnDials, teeth: :low
          part ReadKey, key_id: :second_key_id, teeth: :high
          part Open
          ensures("only the right dials open a box", refusal: :wrong_dials) { |_before, _after, input| [input.a, input.b] == [0, 2] }
        end
      end
    RUBY
  }.freeze

  def test_a_call_that_only_the_proof_makes_in_part_is_said_everywhere
    files(DESK)
    write("pinky.yml", "search:\n  steps: 2\n  inputs: 100\n")
    said = assert_code(0, /^The check passed, with 1 unconfirmed case and 1 call searched in part, listed above\. /, "Desk")

    assert_match(/^  Searched in part, up to 2 steps, .*, and 100 of the 225 inputs of Desk::OpenBox\.$/, said)
    assert_match(/^searched in part: some inputs were left out\n  Desk::OpenBox: at most 100 of 225 inputs were tried from one state, where the proof called it/, said)
    assert_match(/^UNCONFIRMED: keys 1 and 2 open no box .*\n(  .*\n)*  Next: correct its decide .*: raise inputs: above 100 in pinky\.yml, since Desk::OpenBox was tried in part\.$/, said)

    written = Internal::Contract.read(read("contracts/desk.json"), "Desk")
    assert_equal [%w[open_box], false], [written.calls.select(&:in_part).map(&:name), written.search.exhausted]

    # What Next: says to do.
    write("pinky.yml", "search:\n  steps: 2\n  inputs: 225\n")
    refute_match(/in part|UNCONFIRMED/, assert_code(1, /^The check failed: 1 problem, listed above\./, "Desk"))
  end

  def test_a_check_that_fails_counts_the_calls_searched_in_part_too
    cabins
    write("pinky.yml", "search:\n  steps: 1\n  inputs: 1\n")
    said = assert_code(1, /^The check failed: \d+ problems?, listed above\..* 1 call was searched in part, listed above too\.$/, "Cabins")

    # The signatures come right after, since #275.
    assert_match(/listed above too\.\nThe signatures weren't compared with the code, .*\.\nNext: correct Problem 1/, said)
    # Several things that no run reached, for one cause, and the flow whose rule nothing checked.
    assert_equal 1, said.scan("Never seen").size
    assert_equal 2, said.scan(/^ *Next: raise inputs: above 1 in pinky\.yml, since Cabins::Reserve was tried in part\.$/).size
    refute_match(/remove|no higher bound/, said)
  end

  # One guard that no tried text gets past hides the creation, and all that needs a pass (tickoff's attachments).
  def test_what_one_guard_hides_is_said_once
    change("app/passes/operations/issue.rb", "min: 1 }", "min: 1; field :kind, String }\n    requires(\"a known kind\", refusal: :unknown) { |input| input.kind == \"adult\" }")
    said = assert_code(1, /^Never seen within the search's bounds, \d+ times:$/)

    assert_equal 1, said.scan(/^Next: no text the search tries gets past the guard "a known kind"/).size
    assert_equal 1, said.scan("Never seen").size
  end

  def test_a_long_check_shows_how_far_it_is
    planned = Internal::CLI::Settings.new("", [Counted]).searches.first
    progress = Check::Progress.new(planned)
    assert_silent { progress.reached(10, 1) }
    progress.instance_variable_set(:@next, 0)

    _, err = capture_io { 2.times { progress.reached(12_345, 3) } }
    assert_equal "Searching CheckTest::Counted: 12,345 states so far, 3 of 5 steps covered.\n", err
  end

  module Wide
    extend Pinky::BoundedContext
    exposes :register

    class Registered < Pinky::Event; end

    class Printer < Pinky::Aggregate
      evolve { creates(Registered) { |_| new } }
    end

    class Register < Pinky::Operation
      creates Printer
      emits Registered
      input { 14.times { |at| field :"size_#{at}", Integer } }
      def decide(_input) = [Registered.new]
    end
  end

  module Counted
    extend Pinky::BoundedContext
    exposes :make, :look

    class Made < Pinky::Event
      field :size, Integer
    end

    class Thing < Pinky::Aggregate
      field :size, Integer
      invariant("a thing has a size", refusal: :small) { |thing| thing.size >= 1 }
      evolve { creates(Made) { |event| new(size: event.size) } }
    end

    class Make < Pinky::Operation
      creates Thing
      emits Made
      input { field :size, Integer }
      requires("it has a size", refusal: :small) { |input| input.size >= 1 }
      def decide(input) = [Made.new(size: input.size)]
    end

    class Look < Pinky::Operation
      reads Thing
      answers :size
    end
  end

  # The search never calls a listing, so what refuses it is the signatures, which look at every declaration (#280).
  def test_a_listing_whose_declaration_cannot_work_does_not_pass
    FileUtils.mkdir_p(File.join(@folder, "app/passes/listings"))
    listing = "module Passes\n  class PassesLeft < Pinky::Listing\n    reads Pass\n    where { |_pass| raise \"called\" }\n    answers :rides_left\n  end\nend\n"
    change(MODULE, "exposes :issue", "exposes :passes_left, :issue")
    write("app/passes/listings/passes_left.rb", listing)
    assert_code(0, /^The check passed/)

    write("app/passes/listings/passes_left.rb", listing.sub(":rides_left", ":rides_lef"))
    assert_code(2, /Passes::PassesLeft answers rides_lef, which is not a field of Passes::Pass\.\nNext: did you mean rides_left\?/)
  end
end
