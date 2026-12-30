# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/half"

# A flow that also changes records which a spec doesn't have is there with the parts that it has the records of, written by that spec
# itself. What the other parts answer or refuse is left open (RFC 0016, "Flows").
class ExportHalfTest < Minitest::Test
  include Half

  # Leave uses a ride and nothing of Desk, so Desk reaches it only through Passes.
  THROUGH_PASSES = { "    part Passes::CheckPass\n    part Desk::CheckTill\n" => "    part Passes::UseRide\n" }.freeze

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
    assert_no_answer(/Mall!Leave says something else here than the code/) { compare(export, { "\\E code \\in Mall_Leave_code :" => "\\E code \\in {0} :" }) }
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
      { "MarkTill_after(till, till_id, code)" => "CloseTill_after(till, till_id)", "/\\ MarkTill_allowed(till, till_id, code)" => "/\\ CloseTill_allowed(till, till_id)" } => /Mall!Leave says something else here than the code/,
      { "     /\\ MarkTill_allowed(till, till_id, code)\n" => "     /\\ MarkTill_allowed(till, till_id, code)\n     /\\ MarkTill_allowed(till_1, till_id, code)\n" } => /Mall!Leave says something else here than the code/
    }.each { |changes, words| assert_no_answer(words) { checked.call(changes) } }
  end

  # storefront's two edits: each hides that Leave breaks a rule once nothing refuses the code 2. Desk is alone in the second round, so
  # its half is a copy of a flow whose module has no spec.
  def test_a_half_that_says_more_or_less_than_the_code
    real_java
    broken = { **MARKED, "input.code <= 1 }" => "input.code <= 2 }" }
    asked = "/\\ MarkTill_allowed(till, till_id, code)"
    [desk(broken), exports("Desk::Till", changes: broken)].each do |export|
      assert_nil compare(export, {})
      assert_equal :invariant, check(export, steps: 3)
      more = { asked => "#{asked}\n     /\\ code <= 1" }
      zero = { "MarkTill_after(till, till_id, code)\n" => "MarkTill_after(till, till_id, 0)\n", asked => "/\\ MarkTill_allowed(till, till_id, 0)" }
      [more, zero].each do |changes|
        assert_nil check(export.with(tla: edited(export, changes)), steps: 3), "TLC sees nothing wrong"
        message = assert_no_answer(/Mall!Leave says something else here than the code/) { compare(export, changes) }
        assert_includes message, "The export writes Mall_Leave(code, till_id) == LET till_1 == MarkTill_after(till, till_id, code) IN"
      end
    end
  end

  # Comments, layout and the names after \E are a person's own. Everything else is compared, also what is right in another way.
  def test_what_may_differ_in_a_half
    real_java
    export = desk(MARKED)
    branch = "\\E code \\in Mall_Leave_code, till_id \\in TillIds_given : Mall_Leave(code, till_id)"

    assert_nil compare(export, { branch => "\\E number \\in Mall_Leave_code :\n       \\E one \\in TillIds_given : \\* Ours.\n         Mall_Leave(number, one)" })
    assert_nil compare(export, { "     /\\ MarkTill_allowed(till, till_id, code)\n" => "     \\* A till that is open.\n     /\\   MarkTill_allowed(till,\n          till_id, code)\n" })
    {
      "another set" => { branch => branch.sub("TillIds_given", "(TillIds_given \\ {})") }, "a condition in Environment" => { branch => branch.sub(": Mall", ": code <= 1 /\\ Mall") },
      "a guard that is always true" => { "/\\ MarkTill_allowed(till, till_id, code)" => "/\\ (MarkTill_allowed(till, till_id, code) \\/ TRUE)" },
      "a condition at the end" => { "     /\\ UNCHANGED passes_pass" => "     /\\ UNCHANGED passes_pass\n     /\\ code <= 1" },
      "a limit" => { "invalid_input:: code \\in 0..2" => "invalid_input:: code \\in 0..1" }, "another label" => { "invalid_input:: code" => "wrong:: code" },
      "a name in the LET" => { "LET till_1 ==" => "LET marked ==", "till' = till_1" => "till' = marked" }
    }.each { |what, changes| assert_raises(TLA::NoAnswer, what) { compare(export, changes) } }
  end
end
