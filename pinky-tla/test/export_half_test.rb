# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# A flow that also changes records which a spec doesn't have is there with the parts that it has the records of, written by that spec
# itself. What the other parts answer or refuse is left open (RFC 0016, "Flows").
class ExportHalfTest < Minitest::Test
  include Connected

  # Leave marks a till with a code, 2 is one that a till may not have, and ending the visit refuses it. Desk has no visits.
  MARKED = {
    "class TillClosed < Pinky::Event; end" => "class TillClosed < Pinky::Event; end\n  class TillMarked < Pinky::Event; field :code, Integer; end",
    "exposes :close_till, :check_till" => "exposes :close_till, :check_till, :mark_till",
    "  class Till < Pinky::Aggregate\n    evolve do\n      creates(TillOpened) { |_event| new }" =>
      "  class Till < Pinky::Aggregate\n    field :code, Integer, min: 0, max: 2\n    invariant(\"a till is never spoilt\", refusal: :spoilt, next: \"Stop.\") { |till| till.code <= 1 }\n" \
      "    evolve do\n      creates(TillOpened) { |_event| new(code: 0) }\n      on(TillMarked) { |till, event| till.with(code: event.code) }",
    "      on TillClosed, from: :open, to: :closed\n" => "      on TillClosed, from: :open, to: :closed\n      on TillMarked, from: :open, to: :open\n",
    "  class OpenTill < Pinky::Operation" =>
      "  class MarkTill < Pinky::Operation\n    changes Till\n    emits TillMarked\n    input { field :code, Integer, min: 0, max: 2 }\n    def decide(_till, input) = [TillMarked.new(code: input.code)]\n  end\n  class OpenTill < Pinky::Operation",
    "    emits Left\n" => "    emits Left\n    input { field :code, Integer, min: 0, max: 2 }\n    requires(\"the code is known\", refusal: :unknown, next: \"Ask.\") { |input| input.code <= 1 }\n",
    "    part Passes::CheckPass\n    part Desk::CheckTill\n" => "    part Desk::MarkTill\n"
  }.freeze
  # Leave uses a ride and nothing of Desk, so Desk reaches it only through Passes.
  THROUGH_PASSES = { "    part Passes::CheckPass\n    part Desk::CheckTill\n" => "    part Passes::UseRide\n" }.freeze

  def desk(changes, edits = {}) = exports("Passes::Pass", "Desk::Till", changes:, edits:)
  def mall(changes) = exports("Passes::Pass", "Desk::Till", "Mall::Visit", changes:)

  def test_a_rule_that_looks_broken_in_half_of_a_flow
    real_java
    half = desk(MARKED)

    assert_equal ["spec/Passes.tla"], half.uses
    assert_includes half.remarks, "Only the parts that touch these records are here, of Mall::Leave. A rule can look broken when the whole flow would refuse."
    assert_match(/^Environment ==\n(?:.*\n)*?.*: Mall_Leave\(code, till_id\)$/, half.tla)
    assert_equal :invariant, check(half, steps: 3)
    # Mall has all of it, so nothing is broken there, and it takes no half of its own flow from Desk.
    whole = mall(MARKED)

    assert_equal %w[spec/Desk.tla], whole.uses
    refute_match(/Mall_Leave\(/, whole.tla)
    assert_nil check(whole, steps: 3)
    # The rule is broken in the whole flow too once nothing refuses the code.
    assert_equal :invariant, check(mall({ **MARKED, "input.code <= 1 }" => "input.code <= 2 }" }), steps: 3)
  end

  def test_a_flow_that_a_spec_reaches_only_through_another_one
    real_java
    export = desk(THROUGH_PASSES)

    assert_equal ["spec/Passes.tla"], export.uses
    assert_match(/^Mall_Leave\(pass_id\) ==\n(?:.*\n)*?.*Passes!UseRide_allowed\(passes_pass, pass_id\)/, export.tla)
    assert_nil check(export, steps: 3)
    # Without its guard, a second ride is one too many.
    assert_equal :invariant, check(desk({ **THROUGH_PASSES, "pass.rides > 0 }" => "true || pass.rides > 0 }" }), steps: 4)
  end

  # The code comes from what ending the visit answers. Nobody knows it in Desk, so each value that MarkTill may be given is tried.
  def test_an_answer_that_is_left_open_takes_every_value
    real_java
    answered = {
      **MARKED, "class Left < Pinky::Event; end" => "class Left < Pinky::Event; field :code, Integer; end", "def decide(_input) = [Left.new]" => "answers :code\n    def decide(input) = [Left.new(code: input.known)]",
      "    emits Left\n" => "    emits Left\n    input { field :known, Integer, min: 0, max: 1 }\n"
    }
    export = desk(answered)

    assert_match(/\\E code \\in Mall_Leave_code :/, export.tla)
    assert_match(/^  (?:Mall_Leave_code <- Mall_Leave_code_tried|Mall_Leave_code = \{0, 1, 2\})$/, export.cfg)
    assert_equal :invariant, check(export, steps: 3)
    assert_no_answer(/Mall!Leave takes what a part that isn't here answers from fewer values than there can be/) { compare(export, { "\\E code \\in Mall_Leave_code :" => "\\E code \\in {0} :" }) }
    assert_nil check(desk({ **answered, "till.code <= 1 }" => "till.code <= 2 }" }), steps: 3)
  end

  # A person changed the half in Desk.tla.
  def test_a_half_is_compared_with_the_parts_of_the_code
    real_java
    export = desk(MARKED)
    checked = ->(changes) { compare(export, changes) }

    assert_nil checked.call({ "Within_steps ==" => "Within_steps  ==" })
    {
      { /\n  \\\/ [^\n]*Mall_Leave\(code, till_id\)/ => "" } => /no branch for Mall!Leave, which changes till in the code: write its parts/,
      { "MarkTill_after(till, till_id, code)" => "CloseTill_after(till, till_id)", "/\\ MarkTill_allowed(till, till_id, code)" => "/\\ CloseTill_allowed(till, till_id)" } => /Mall!Leave has MarkTill_allowed not at all, and the flow in the code has that part once/,
      { "     /\\ MarkTill_allowed(till, till_id, code)\n" => "     /\\ MarkTill_allowed(till, till_id, code)\n     /\\ MarkTill_allowed(till_1, till_id, code)\n" } => /Mall!Leave has MarkTill_allowed 2 times, and the flow in the code has that part once/
    }.each { |changes, words| assert_no_answer(words) { checked.call(changes) } }
  end

  private

  # Compares Desk.tla with the code, after these changes by hand.
  def compare(export, changes)
    text = changes.reduce(export.tla) { |all, (right, wrong)| all.sub(right) { wrong }.tap { |changed| refute_equal all, changed, right.to_s } }
    read = TLA::Reader.new(real_java, sany: TLA::SANY.new(real_java, tools: tools(real_java))).read(write("spec/Desk.tla", text))
    TLA::Connection.new(read, @apps.map { |name| Object.const_get(name) }).check("spec")
  end
end
