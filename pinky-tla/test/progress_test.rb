# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/progress"
require_relative "support/recorded_java"

# How Progress puts the rows of Declared, Calls, Parts and Promises together into the progress report (RFC 0016, #183): the status, the
# level, the order, and what --strict needs. The rows are made here, beside the recorded spec of the ensures tests. pnk check's own tests run the
# comparisons themselves (pinky-cli/test/check_conformance_test.rb).
class ProgressTest < Minitest::Test
  TLA = Pinky::Internal::TLA
  Conformance = TLA::Conformance
  Row = Conformance::Calls::Row
  Rule = Conformance::Rules::Row
  Declared = Conformance::Declared
  PASS = TLA::Saved::State.new(state: :current, exit_code: 0, problem: nil, next_step: nil)
  STALE = TLA::Saved::State.new(state: :stale, exit_code: 0, problem: "spec/Crossings.result.json is about Crossings.tla, which changed since.", next_step: "run pnk spec Crossings again.")
  PROVED = Pinky::Internal::Rule.new(sentence: "proved", condition: proc { true }, refusal: nil, next: nil, accept: nil, because: nil)
  AT_RUNTIME = Pinky::Internal::Rule.new(sentence: "at runtime", condition: proc { true }, refusal: nil, next: nil, accept: nil, because: nil)
  SEARCH = "searched up to 3 steps, with 1 of each kind"
  SPECS = File.join(__dir__, "support/specs/ensures")
  LIBRARY = File.join(__dir__, "support/specs/pinky")

  def self.spec = @spec ||= RecordedJava.spec("#{SPECS}/Crossings.tla", "#{SPECS}/Crossings.xml.gz", ["#{SPECS}/Crossings.tla", "#{LIBRARY}/Pinky.tla"], library: LIBRARY)

  def call(name, status, reasons: [], searched: nil) = Row.new(name:, status:, reasons:, notes: [], line: 1, paths: 0, searched:)

  def rule(name, status, reasons: [], unit: "Crossings", checks_nothing: nil, rests_on: [PROVED])
    Rule.new(name:, unit:, status:, reasons:, notes: [], checks_nothing:, rests_on:, line: 2, paths: 0)
  end

  def progress(calls: [], parts: [], promises: [], declared: [], left: [], saved: PASS)
    found = Declared.new(rows: declared, compared: [], uncompared: left)
    level_of = ->(one) { one.equal?(AT_RUNTIME) ? :runtime : :proved }
    Conformance::Progress.new("spec/Crossings.tla", ProgressTest.spec, found, calls, parts, promises, level_of:, searched: SEARCH, saved:)
  end

  def listed(found) = found.items.map { |item| [item.group, item.name, item.status] }

  # Open first, then not checked, then not built, then done. An action before a flow, a flow before an invariant. A gap that only Pinky can
  # close comes after what the app can do.
  def test_the_order_is_the_order_of_the_work
    found = progress(calls: [call("Done", :done), call("Gap", :open, reasons: ["Pinky can't compare it yet"]), call("Nobody", :not_checked, reasons: ["no search"])],
                     parts: [call("Flow", :open, reasons: ["its part Board is open"])],
                     promises: [rule("Rule", :open, reasons: ["a state breaks it"]), rule("Later", :not_built, reasons: ["no field"])])
    assert_equal [[:flow, "Flow", :open], [:invariant, "Rule", :open], [:action, "Gap", :open], [:action, "Nobody", :not_checked], [:invariant, "Later", :not_built],
                  [:action, "Done", :done]], listed(found)
    assert_equal [1, 6], [found.done, found.total]
    assert_match(/\Amake the code do what flow Flow of spec\/Crossings\.tla:1 says/, found.next_step)
    assert_match(/\Anothing in the app: Pinky can't compare Gap yet/, found.next(found.items.fetch(2)))
  end

  # A row that is done holds no better than the module's rules that it rests on, and it is never proved when nothing shows that it checks
  # something (#172). Its twin rests on a proved rule, and reads proved.
  def test_a_done_row_has_the_lowest_level_of_what_it_rests_on
    found = progress(promises: [rule("Proved", :done), rule("Runtime", :done, rests_on: [PROVED, AT_RUNTIME]), rule("Vacuous", :done, checks_nothing: :never_false),
                                rule("Searched", :searched), rule("Requirement", :done, unit: "CrossingsRequirements")],
                     calls: [call("Real", :searched, searched: nil)])
    levels = found.items.to_h { |item| [item.name, [item.group, item.level, item.tried]] }
    assert_equal({ "Proved" => [:invariant, :proved, nil], "Runtime" => [:invariant, :runtime, nil], "Vacuous" => [:invariant, :vacuous, nil],
                   "Searched" => [:invariant, :searched, SEARCH], "Requirement" => [:requirement, :proved, nil], "Real" => [:action, :searched, SEARCH] }, levels)
    assert found.complete?
  end

  # What only TLC checks is done while pnk spec passes, and open with the saved result's reason when it doesn't.
  def test_a_design_only_row_rests_on_pnk_spec
    row = rule("Later", :design_only, reasons: ["NotCompared: a reason (Crossings.tla:3)"])
    done = progress(promises: [row]).items.fetch(0)
    assert_equal [:done, :design_only], [done.status, done.level]
    found = progress(promises: [row], saved: STALE)
    item = found.items.fetch(0)
    assert_equal [:open, nil, [STALE.problem]], [item.status, item.level, item.reasons]
    assert_equal "run pnk spec Crossings again.", found.next(item)
    refute found.complete?
  end

  # RFC 0030: a rule about a run holds in the design under the fairness of Spec, which Pinky doesn't compare with the code. Its row says
  # so once pnk spec passed. A rule that the saved result has no fairness for, as Later above, keeps its reasons.
  def test_a_design_only_rule_about_a_run_names_its_fairness
    run = Conformance::Rules::ABOUT_A_RUN
    saved = PASS.with(fairness: { "Settles" => ["WF_vars(Settle /\\ Next)"], "Ticks" => [], "Marked" => ["WF_vars(Next)"] })
    found = progress(promises: [rule("Settles", :design_only, reasons: [run]), rule("Ticks", :design_only, reasons: [run]),
                                rule("Marked", :design_only, reasons: ["NotCompared: a reason (Crossings.tla:3)", run]), rule("Unsaved", :design_only, reasons: [run])], saved:)
    notes = found.items.to_h { |item| [item.name, item.notes] }
    assert_equal({ "Settles" => ["holds in the design, under WF_vars(Settle /\\ Next), not checked against the app"],
                   "Ticks" => ["holds in the design, with no fairness, not checked against the app"],
                   "Marked" => ["holds in the design, under WF_vars(Next), not checked against the app", "NotCompared: a reason (Crossings.tla:3)"],
                   "Unsaved" => [run] }, notes)
  end

  # A row of Declared joins the row of the same action, and the worse status wins. What is outside the spec isn't counted, and --strict
  # needs it gone.
  def test_declared_rows_join_and_what_is_outside_fails_strict
    found = progress(calls: [call("Board", :done)], declared: [Declared::Row.new(group: :action, name: "Board", status: :open, reason: "the inputs differ", line: 1),
                                                                Declared::Row.new(group: :outside, name: "Cancel", status: :outside, reason: "an operation that writes a record", line: nil)])
    assert_equal [[:action, "Board", :open]], listed(found)
    assert_equal ["the inputs differ"], found.items.fetch(0).reasons
    assert_equal [["Cancel", :open]], found.outside.map { |item| [item.name, item.status] }
    assert_equal "take Cancel out of the module, or have it added to spec/Crossings.tla.", found.next(found.outside.fetch(0))
    refute progress(calls: [call("Board", :done)], declared: [Declared::Row.new(group: :outside, name: "Cancel", status: :outside, reason: "x", line: 1)]).complete?
  end

  # --strict needs every row done and a saved result that passes: a missing one never does. Its twin passes.
  def test_strict_needs_every_row_done_and_a_pnk_spec_that_passed
    missing = TLA::Saved::State.new(state: :missing, exit_code: nil, problem: "no saved result", next_step: "run pnk spec Crossings.")
    assert progress(calls: [call("Board", :done)]).complete?
    refute progress(calls: [call("Board", :done)], saved: missing).complete?
    assert_equal "run pnk spec Crossings.", progress(calls: [call("Board", :done)], saved: missing).next_step
    refute progress(calls: [call("Board", :done), call("Depart", :not_built, reasons: ["no operation Depart"])]).complete?
    refute progress(calls: [call("Board", :not_checked, reasons: ["no search"])]).complete?
  end

  # What no row compares is named once. A definition that another row already names isn't.
  def test_what_no_row_compares
    left = [Declared::Left.new(name: "Environment", reason: "it isn't compared with the code yet", line: 9), Declared::Left.new(name: "Board", reason: "x", line: 1)]
    assert_equal ["Environment"], progress(calls: [call("Board", :done)], left:).not_compared.map(&:name)
  end
end
