# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "pinky-cli"
require "pinky/internal/proof"
require_relative "../../pinky-tla/test/support/boarding"

# pnk check hands over the states that its search reached, and that search (#183), so that what the prover can't follow is compared with a
# spec by real calls. Each check runs in a process of its own: pnk check refuses `exit!` and `exec` for the rest of its process.
class CheckReachedTest < Minitest::Test
  include Boarding

  Check = Pinky::Internal::CLI::Check
  Tries = Pinky::Internal::TLA::Conformance::Tries
  BOATS = File.expand_path("../../pinky-tla/test/support/boats", __dir__)
  RIGHT = ->(_, number) { AGAIN.call(number) }
  WRONG = ->(_, number) { AGAIN.call(number) + 1 }

  def setup = @folder = Dir.mktmpdir("pnk-check-reached")
  def teardown = FileUtils.remove_entry(@folder)

  # The app is Boats, with these bounds. Each operation is compared with Board of Values.tla, from what the check handed over. Returns the
  # exit code, each row's status, reasons, bound in words and run, whether pnk check's guard is still on after the comparison, and whether the
  # check has no answer.
  def checked(search, *operations, app: "")
    File.write("#{@folder}/app.rb", "require #{BOATS.inspect}\n#{app}")
    File.write("#{@folder}/pinky.yml", "search:\n#{search.map { |key, value| "  #{key}: #{value}\n" }.join}")
    read, write = IO.pipe(binmode: true)
    child = fork do
      read.close
      Dir.chdir(@folder)
      verdict = Check.send(:judge, [])
      tries = Tries.of(verdict.checks.fetch(0).reached)
      rows = operations.map do |operation|
        found = compare(boarding(&operation), "Board", tries:)
        [found.status, found.reasons, found.searched&.words, found.run&.steps&.map { |step| step.operation.to_s }]
      end
      Marshal.dump([verdict.code, rows, Pinky::Internal::Proof::Ending.refused?, !verdict.checks.fetch(0).levels.unsteady.nil?], write)
      write.close
      exit!(0)
    end
    write.close
    said = Marshal.load(read.read)
    Process.wait(child)
    said
  end

  # The right one reads searched, and says how many calls got through and were compared. Its twin, wrong by one, is open with the run.
  def test_what_the_prover_can_not_follow_reads_searched_from_what_pnk_check_reached
    code, (right, wrong), refused = checked({ steps: 3, per_kind: 1 }, RIGHT, WRONG)
    assert_equal 1, code # Boats has guards that refuse for no rule.
    assert_equal [:searched, [], nil], right.values_at(0, 1, 3)
    assert_match(/\A([\d,]+) of \1 calls tried, and [1-9][\d,]* of them got through and were compared, from the states of a search: searched up to 3 steps, with 1 of each kind /,
                 right[2])
    assert_equal :open, wrong[0]
    assert_match(/the state after isn't the spec's/, wrong[1].join)
    assert_equal ["Boats::Sail", "Boats::Board"], wrong[3].values_at(0, -1)
    assert refused, "pnk check's guard against exit! and exec is off after the comparison"
  end

  # A search that stopped at its bound on states hands over what it reached, and the row says that it stopped.
  def test_a_search_that_stopped_early_is_handed_over_and_the_row_says_so
    _, (right, wrong), = checked({ steps: 3, per_kind: 1, states: 6 }, RIGHT, WRONG)
    assert_equal :searched, right[0]
    assert_match(/of them got through and were compared, from the states of a search: searched, stopped early: at 6 states, every run of up to \d step/, right[2])
    assert_equal :open, wrong[0]
    assert_match(/stopped early: at 6 states/, wrong[2])
    assert_equal "Boats::Board", wrong[3].last
  end

  # A check without an answer hands over no state, since part of its search may have been made without the file read: no real call is made.
  # Its twin reads no file, and reads searched.
  def test_a_check_with_no_answer_hands_over_no_state
    write = "class Boats::Leave\n  def decide(_boat, _input) = (require #{"#{@folder}/late".inspect}; [Boats::Left.new])\nend\n"
    File.write("#{@folder}/late.rb", "")
    _, (row,), refused, unanswered = checked({ steps: 3, per_kind: 1 }, RIGHT, app: write)
    assert unanswered
    assert_equal [:not_checked, nil, nil], row.values_at(0, 2, 3)
    assert_equal Tries::NOT_SEARCHED, row[1].last
    assert refused
    _, (row,), _, unanswered = checked({ steps: 3, per_kind: 1 }, RIGHT, app: write.sub(/require .*?;/, ""))
    assert_equal [false, :searched], [unanswered, row[0]]
  end
end
