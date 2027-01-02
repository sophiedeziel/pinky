# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky-cli"
require "pinky/internal/proof"
require_relative "../../pinky-core/test/support/plain_ruby"

# `pnk explain` (#29; RFC 0008, "The command line").
class ExplainTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  RUBY = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib"].freeze

  def setup = @folder = Dir.mktmpdir("pnk-explain")
  def teardown = FileUtils.remove_entry(@folder)

  def app(from) = FileUtils.cp_r("#{ROOT}/pinky-cli/#{from}/.", @folder)
  def read(file) = File.read(File.join(@folder, file))
  def write(file, text) = File.write(File.join(@folder, file), text)

  def change(file, from, to)
    assert_includes read(file), from
    write(file, read(file).sub(from) { to })
  end

  def explain(*arguments, flags: [])
    out, err, status = Open3.capture3({ **PlainRuby::ENVIRONMENT, "HOME" => @folder }, *RUBY, *flags, "#{ROOT}/pinky-cli/exe/pnk", "explain", *arguments, chdir: @folder)
    [out, err, status.exitstatus]
  end

  def test_it_says_what_a_call_takes_answers_and_refuses
    app("template")
    out, err, code = explain

    assert_equal [0, ""], [code, err]
    assert_includes out, <<~TEXT.gsub(/^(?=.)/, "  ")
      Passes.use_rides(pass_id:, rides:): changes a pass
        pass_id: the id of a pass
        rides: a whole number, at least 1
        It answers pass_id.
        It refuses, in this order:
          :invalid_input
          :not_found when there is no such pass
          :not_enough_rides unless the pass has enough rides
            Next: Buy more rides.
    TEXT
    assert_match(/^  Proved: no call can break these, .*\. This trusts that .* reads nothing from outside, such as the clock\.\n    a pass never has fewer than zero rides left \(Pass\)$/, out)
    refute_match(/pnk check/, out)
  end

  def test_it_says_where_the_values_of_a_flow_come_from
    app("test/support/ferry")
    out, _, code = explain("Crossings")

    assert_equal 0, code
    refute_match(/^Passes$/, out)
    # A part takes from the caller, or from an earlier part under the part's own name.
    assert_match(/3\. Crossings::Board changes a sailing\. It takes sailing_id from part 1, as sailing_id, passengers from the caller's passengers/, out)
    # Board answers the id it was given: the first part made that sailing, and the pass is the caller's.
    assert_match(/^      first_sailing_id, from part 1, Crossings::Schedule\n      places, from part 1, Crossings::Schedule\n      pass_id, from the caller's pass_id$/, out)
    assert_match(/^      part 3: :not_boarding unless the status of the sailing is boarding$/, out)
    # The first part made the sailing, so the third can't miss it.
    refute_match(/part 3: :not_found/, out)
    assert_match(/^The status of a sailing:\n  when it is created, sailing scheduled leads to boarding\n  from boarding, passengers boarded leaves it there\n/, out)
    assert_match(/lists every sailing that meets its condition, in no promised order/, out)
    assert_match(/^  Searched up to 5 steps, .* No run broke these\..*\n    every passenger who boards uses one ride \(BoardWithPass\)$/, out)
  end

  # #112: a search that stopped says so beside "searched", and a proved rule says no bounds.
  def test_a_search_that_stopped_says_so_beside_searched
    app("test/support/ferry")
    write("pinky.yml", "search:\n  states: 50\n")
    out, _, code = explain("Crossings")

    assert_equal 0, code
    assert_match(/^  Searched, stopped early: at 50 states, every run of up to \d steps? of 5, with 2 of each kind and a few sample values per field\. No run broke these\./, out)
    assert_match(/^  Proved: no call can break these, whatever the state and the input\. [^\n]*\n    nobody boards beyond the capacity \(Sailing\)$/, out)
    refute_match(/^  Searched up to/, out)
  end

  # Two reads answer `rides_left`, of two passes, and a call gives the second one.
  def test_of_two_parts_that_answer_one_name_the_later_one_gives_it
    app("template")
    FileUtils.mkdir_p(File.join(@folder, "app/passes/flows"))
    write("app/passes/flows/compare.rb", <<~RUBY)
      module Passes
        class Compare < Pinky::Flow
          part UseRides
          part ShowPass
          part ShowPass, pass_id: :other_id
        end
      end
    RUBY
    change("app/passes.rb", "exposes :issue", "exposes :compare, :issue")
    given, = Open3.capture2(PlainRuby::ENVIRONMENT, *RUBY, "-e", <<~'RUBY', chdir: @folder)
      require "./app.rb"
      one, other = [5, 9].map { |rides| Passes.issue(rides:).value[:pass_id] }
      answer = Passes.compare(pass_id: one, rides: 1, other_id: other).value
      print answer[:pass_id] == one, answer[:rides_left]
    RUBY

    assert_equal "true9", given
    assert_match(/^      pass_id, from the caller's pass_id\n      rides_left, from part 3, Passes::ShowPass$/, explain.first)
  end

  # Nobody can call what is exposed to flows alone, so it isn't among what anyone can call.
  def test_what_only_flows_can_use_is_apart
    app("test/support/ferry")
    out, = explain("Passes")
    anyone, flows = out.split("What only a flow can use:")

    assert_match(/What anyone can call:\n\n  Passes\.issue/, anyone)
    refute_match(/^  Passes\.use_rides/, anyone)
    assert_equal ["Passes.use_rides"], flows.scan(/^  (Passes\.\w+)/).flatten
  end

  # It doesn't work out which refusals can happen, and says so: the codes are those of the contract (storefront, on #240).
  def test_the_refusals_of_a_flow_are_those_of_its_contract_and_say_what_they_are
    app("test/support/ferry")
    flow = explain("Crossings").first[/  Crossings\.board_with_pass.*?\n\n/m]
    said = flow.scan(/(?:^ +|part \d: )(:\w+)/).flatten.map { |code| code.delete_prefix(":") }
    recorded = JSON.parse(File.read("#{ROOT}/pinky-cli/test/support/crossings.contract.json"))["calls"].find { |call| call["name"] == "board_with_pass" }

    assert_equal recorded["refusals"], said
    assert_match(/^    It refuses:\n      :invalid_input\n    Each part's refusals, in this order\. An earlier part may already rule some of them out:\n      part 1: /, flow)
  end

  def test_each_part_of_a_flow_says_what_it_does
    app("test/support/ferry")

    assert_match(/^      1\. Crossings::Schedule creates a sailing\. It takes .*\n      2\. Passes::UseRides changes a pass\. It takes /, explain("Crossings").first)
  end

  # Said once for a module, and each of its reasons is one that a call is refused for.
  def test_what_invalid_input_means_is_said_once_and_is_true
    app("test/support/ferry")
    out, = explain("Crossings")
    given, = Open3.capture2(PlainRuby::ENVIRONMENT, *RUBY, "-e", <<~'RUBY', chdir: @folder)
      require "./app.rb"
      good = { name: "Dawn", capacity: 2 }
      [{ name: "Dawn" }, { **good, more: 1 }, { **good, capacity: "2" }, { **good, capacity: 0 }, { **good, name: "\xFF" }, good].each do |input|
        puts Crossings.schedule(**input).refusal&.code.inspect
      end
    RUBY

    assert_equal [":invalid_input"] * 5 + ["nil"], given.split("\n")
    assert_equal 1, out.scan("missing, unknown, of another type, past its limits, or a text that isn't valid UTF-8").size
    refute_match(/:invalid_input when/, out)
  end

  # The check has just run, so a reader needn't run it to learn how much is wrong (storefront, on #240).
  def test_the_last_lines_count_what_a_check_finds
    app("test/support/ferry")

    [[], ["Crossings"]].each do |asked|
      command = ["pnk check", *asked].join(" ")
      checked, = Open3.capture2(PlainRuby::ENVIRONMENT, *RUBY, "#{ROOT}/pinky-cli/exe/pnk", "check", *asked, chdir: @folder)
      count = checked[/^The check failed: (\d+ problems?)/, 1]

      assert_equal "2 problems", count
      assert_match(/^#{command} finds #{count} now, so .*\nNext: run #{command}, which says what to correct\.\n\z/, explain(*asked).first)
    end
  end

  # The rules of a large module are hundreds of lines down (tickoff, on #240).
  def test_the_first_lines_say_what_follows
    app("test/support/ferry")
    out, = explain

    assert_match(/^Crossings\nIt has 7 calls that anyone can make and 6 rules \(4 proved, 2 searched\)\.\n:invalid_input is for /, out)
    assert_match(/^Passes\nIt has 2 calls that anyone can make, 1 operation that only a flow can use and 1 rule \(1 proved\)\.\n:invalid_input is for /, out)
  end

  # The machine and a guard refuse with one code and one next step, so a caller can't tell them apart (tickoff, on #240).
  def test_two_refusals_in_a_row_that_read_the_same_are_one_line
    app("test/support/ferry")
    board = "app/crossings/operations/board.rb"
    guard = "requires(\"everyone boarding has a place\""
    change(board, guard, "requires(\"the gate is open\", refusal: :not_boarding) { |sailing, _input| sailing.aboard >= 0 }\n    #{guard}")
    one = "part 2: :not_boarding unless the status of the sailing is boarding, and the gate is open\n      part 2: :full"
    assert_includes explain("Crossings").first, one

    # With another one between them, or another next step, each keeps its place.
    change(board, "requires(\"the gate is open\", refusal: :not_boarding)", "requires(\"the gate is open\", refusal: :not_boarding, next: \"Wait.\")")
    assert_match(/part 2: :not_boarding unless the status of the sailing is boarding\n      part 2: :not_boarding unless the gate is open\n        Next: Wait\.\n      part 2: :full/, explain("Crossings").first)
    text = read(board)
    gate = text[/    requires\("the gate is open".*\n/]
    write(board, text.sub(gate, "").sub(/(    requires\("everyone boarding has a place".*\n)/) { "#{$1}#{gate.sub(", next: \"Wait.\"", "")}" })
    assert_match(/part 2: :not_boarding unless the status of the sailing is boarding\n      part 2: :full unless [^\n]*\n      part 2: :not_boarding unless the gate is open$/, explain("Crossings").first)
  end

  # What it refuses with, and what to do next, are what a call is given.
  def test_what_it_says_of_a_refusal_is_what_a_call_gives
    app("template")
    # The guard has no next step of its own, and takes the rule's.
    change("app/passes/operations/use_rides.rb", ', next: "Buy more rides."', "")
    change("app/passes/aggregates/pass.rb", "refusal: :not_enough_rides", 'refusal: :not_enough_rides, next: "Top the pass up."')
    given, = Open3.capture2(PlainRuby::ENVIRONMENT, *RUBY, "-e", 'require "./app.rb"; r = Passes.use_rides(pass_id: Passes.issue(rides: 1).value[:pass_id], rides: 9).refusal; print r.code, "|", r.next', chdir: @folder)

    assert_equal "not_enough_rides|Top the pass up.", given
    assert_includes explain.first, ":not_enough_rides unless the pass has enough rides\n        Next: Top the pass up."
  end

  # It explains a wrong app too, and a reader mustn't take that for a check that passed.
  def test_an_app_that_a_check_fails_on_is_explained_and_said
    app("template")
    change("app/passes/operations/use_rides.rb", "input.rides <= pass.rides_left", "input.rides <= pass.rides_left + 1")
    out, err, code = explain

    assert_equal [0, ""], [code, err]
    assert_match(/^  Checked at runtime only: .*\n    a pass never has fewer than zero rides left/, out)
    assert_match(/^pnk check finds 1 problem now, so .*\nNext: run pnk check, which says what to correct\.\n\z/, out)
  end

  # A walk that stops fails nothing (#236), so it is explained as a check that passes, with the rule under Searched.
  def test_a_rule_that_lost_proved_to_a_walk_that_stopped_is_explained_as_searched
    app("template")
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
    write("app/passes/aggregates/book.rb", "module Passes\n  class Book < Pinky::Aggregate\n    evolve { creates(Noted) { new } }\n  end\nend\n")
    change("app/passes/events.rb", "module Passes\n", "module Passes\n  class Noted < Pinky::Event; end\n\n")
    change("app/passes.rb", "exposes :issue,", "exposes :note, :issue,")
    out, err, code = explain

    assert_equal [0, ""], [code, err]
    assert_match(/^  Searched.*\n    a pass never has fewer than zero rides left/, out)
    refute_match(/pnk check finds/, out)
  end

  def test_a_module_that_exposes_nothing_is_explained
    app("template")
    write("app/other.rb", "module Other\n  extend Pinky::BoundedContext\nend\n")
    out, _, code = explain("Other")

    assert_equal 0, code
    assert_equal "Other exposes nothing, so nobody can call it.\n\nIt has no rule.\n", out
  end

  def test_there_is_no_answer
    app("template")
    [[["Pases"], /has no module Pases\. Did you mean Passes\?\nNext: write one of Passes, or pnk explain for all of them\./], [%w[Passes Passes], /takes the name of one module/]].each do |asked, words|
      out, err, code = explain(*asked)

      assert_equal [2, ""], [code, out]
      assert_match(words, err)
      assert_match(/\nNext: .+\.\n\z/, err)
    end
  end

  # Every rule then reads as checked at runtime only, which would be a false claim about it (#229, #234).
  def test_a_file_read_while_it_checks_leaves_no_level_to_say
    app("template")
    FileUtils.mkdir_p(File.join(@folder, "lib"))
    write("lib/lazy.rb", "module Lazy\nend\n")
    change("app/passes/operations/use_rides.rb", "      input.rides <=", "      require File.expand_path(\"lib/lazy.rb\") if input.rides == 2\n      input.rides <=")
    out, err, code = explain

    assert_equal 2, code
    assert_match(/^What must stay true\. How strongly isn't known, since the check behind this has no answer:\n  a pass never has fewer than zero rides left \(Pass\)$/, out)
    refute_match(/Checked at runtime only|Proved|Searched up to/i, out)
    assert_match(/and 1 rule \(how strongly they hold isn't known\)\.$/, out)
    assert_match(/:not_enough_rides unless the pass has enough rides/, out)
    assert_match(%r{it read lib/lazy\.rb while it ran.*\nNext: require lib/lazy\.rb where the app loads its code}, err)

    # What it says to do gives the levels.
    change("app.rb", 'require "pinky"', "require \"pinky\"\nrequire_relative \"lib/lazy\"")
    out, err, code = explain
    assert_equal [0, ""], [code, err]
    assert_match(/^  Proved: /, out)
  end

  # What the module exposes is looked up before any proof starts (#243).
  def test_a_file_read_to_find_what_a_module_exposes_leaves_no_level_to_say
    app("template")
    FileUtils.mkdir_p(File.join(@folder, "lib"))
    FileUtils.mv(File.join(@folder, "app/passes/operations/use_rides.rb"), File.join(@folder, "lib/use_rides.rb"))
    change("app/passes.rb", "  extend Pinky::BoundedContext\n", "  extend Pinky::BoundedContext\n  autoload :UseRides, File.expand_path(\"../lib/use_rides.rb\", __dir__)\n")
    files = %w[passes passes/events passes/aggregates/pass] + Dir.glob("passes/operations/*.rb", base: File.join(@folder, "app"))
    write("app.rb", ["require \"pinky\"", *files.map { |file| "require_relative \"app/#{file}\"" }].join("\n"))
    out, err, code = explain

    assert_equal 2, code, out + err
    refute_match(/Proved/, out)
    assert_match(%r{it read lib/use_rides\.rb while it ran}, err)
  end

  # What a clock changed can't be made to happen on purpose here, so the solver says that it did.
  def test_levels_that_may_be_others_on_another_run_are_no_answer
    app("template")
    write("unsteady.rb", <<~RUBY)
      require "pinky/internal/proof"
      failed = Pinky::Internal::Prover::Unsettled.new("Z3 took more than 120 seconds", "run the check again")
      Pinky::Internal::Prover::Solver.define_method(:unsteady) { failed }
    RUBY
    change("app.rb", 'require "pinky"', "require \"pinky\"\nrequire_relative \"unsteady\"")
    out, err, code = explain

    assert_equal 2, code
    assert_match(/^Passes\.use_rides|Passes\.use_rides/, out)
    assert_match(/No level in this report can be trusted: Z3 took more than 120 seconds\.\nNext: run the check again\./, err)
  end

  # A mark takes its place, and what the output does have stays (#321).
  def test_a_character_that_the_output_lacks_does_not_stop_it
    app("template")
    change("app/passes/aggregates/pass.rb", "a pass never has", "a pass \u65e5 \u00e9 never has")
    out, err, code = explain(flags: ["-E", "ISO-8859-1:UTF-8"])

    assert_equal [0, ""], [code, err]
    assert_includes out.dup.force_encoding("ISO-8859-1").encode("UTF-8"), "a pass ? \u00e9 never has"
    assert_includes explain.first, "a pass \u65e5 \u00e9 never has"
  end
end
