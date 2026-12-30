# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/other_spec"

# What the .cfg of another spec has, and the numbers that it gives.
class ExportOtherSpecCfgTest < Minitest::Test
  include OtherSpec

  ROWS = {
    "a word that TLC doesn't have" => Row.new(cfg: { "INIT Init\n" => "INVENTED Pass_1\nINIT Init\n" }, says: [%r{\Aspec/Passes\.cfg:\d+: Pinky can't read "INVENTED"}]),
    "a rule that isn't defined" => Row.new(more: "INVARIANT Ghost\n", says: [%r{\Aspec/Passes\.cfg:\d+: it names Ghost}]),
    "a PROPERTY" => Row.new(tla: { RULED => "\nP == [][TRUE]_pass\n#{RULED}" }, more: "PROPERTY P\n", says: "spec/Passes.cfg has PROPERTY P, which isn't checked here."),
    "a VIEW" => Row.new(tla: { RULED => "\nV == pass\n#{RULED}" }, more: "VIEW V\n", says: "spec/Passes.cfg has VIEW V, which isn't checked here."),
    "CHECK_DEADLOCK TRUE" => Row.new(cfg: { "CHECK_DEADLOCK FALSE" => "CHECK_DEADLOCK TRUE" }, says: "spec/Passes.cfg has CHECK_DEADLOCK TRUE, which isn't checked here."),
    "another definition in the place of one" => Row.new(more: "CONSTANT Pass_1 <- Fields\n", says: [%r{spec/Passes\.cfg:\d+: .*a value for Pass_1}]),
    "a value for one module" => Row.new(more: "CONSTANT TopUp_rides =[Passes] 3\n", says: [%r{spec/Passes\.cfg:\d+: .*a value for TopUp_rides}]),
    "values that aren't tried" => Row.new(says: :used)
  }.freeze

  def test_every_kind_of_thing_is_used_or_named_or_refused = assert_rows(ROWS)

  # TLC takes a number that is only for this module too.
  def test_a_small_number_for_one_module
    real_java
    changes = { "    field :rides, Integer\n" => "    field :rides, Integer, min: 0, max: 9_007_199_254_740_991\n", "pass.rides > 0 }" => "pass.rides >= 15_000 }" }
    limit = /^  Limit_9007199254740991 = \d+$/
    with = ->(small) { desk(Row.new(changes:, cfg: { limit => "  Limit_9007199254740991 =[Passes] #{small}" }, says: :used)) }

    assert_match(/^  Limit_9007199254740991 =\[Passes\] 77777$/, with.call(77_777).cfg)
    assert_no_answer(%r{\Aspec/Passes\.cfg:\d+: 100 stands for Limit_9007199254740991, and it isn't on the same side}) { with.call(100) }
  end

  # Desk.cfg gives Passes a number too. A person made that one larger, so the spec that uses both has it.
  def test_a_small_number_that_a_spec_hands_on
    real_java
    changes = { "    field :rides, Integer\n" => "    field :rides, Integer, min: 0, max: 9_007_199_254_740_991\n" }
    mall = exports("Passes::Pass", "Desk::Till", "Mall::Visit", changes:, edits: { "Desk.cfg" => { /^  Limit_9007199254740991 =\[Passes\] \d+$/ => "  Limit_9007199254740991 =[Passes] 88888" } })

    assert_match(/^  Limit_9007199254740991 =\[Passes\] 88888$/, mall.cfg)
  end
end
