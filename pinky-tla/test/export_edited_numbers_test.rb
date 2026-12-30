# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/edited"

# The small numbers that stand for large ones in the .cfg of the other spec, once a person changed or removed them.
class ExportEditedNumbersTest < Minitest::Test
  include Edited

  # Passes compares with 15,000 as it is, and Desk with nothing. Both have 2^53 - 1, for which TLC needs a small number.
  def test_a_small_number_is_large_enough_for_both_specs
    large = 9_007_199_254_740_991
    changes = {
      "    field :rides, Integer\n" => "    field :rides, Integer, min: 0, max: #{large}\n    field :gone, Integer, min: 0, max: 3\n    invariant(\"a pass is gone once at most\", refusal: :gone, next: \"Stop.\") { |pass| pass.gone <= 1 }\n",
      "new(rides: 1)" => "new(rides: 20_000, gone: 0)",
      "pass.with(rides: pass.rides - 1)" => "pass.with(gone: 1)",
      "pass.rides > 0 }" => "pass.rides >= 15_000 }"
    }
    right = desk(changes:)

    assert_operator right.cfg[/^  Limit_#{large} = (\d+)$/, 1].to_i, :>, 20_000
    assert_nil check(right, steps: 3)
    assert_equal :invariant, check(desk(changes: { **changes, "pass.with(rides: pass.rides - 1)" => "pass.with(gone: 2)" }), steps: 3)
    # A person put a number there that is on the other side of 15,000.
    assert_no_answer(%r{spec/Passes\.cfg:\d+: 3 stands for Limit_#{large}, and it isn't on the same side of the other numbers}) { desk(changes:, cfg: { /^  Limit_#{large} = \d+$/ => "  Limit_#{large} = 3" }) }
    # One that is larger still is kept, and the third spec has it too.
    mall = exports("Passes::Pass", "Desk::Till", "Mall::Visit", changes:, edits: { "Passes.cfg" => { /^  Limit_#{large} = \d+$/ => "  Limit_#{large} = 60000" } })

    assert_match(/^  Limit_#{large} =\[Passes\] 60000$/, mall.cfg)
    # Desk was made with 20001, so Mall gives it the larger one too.
    assert_match(/^  Limit_#{large} = 60000$/, mall.cfg)
    assert_nil check(mall, steps: 3)
  end

  # A person took the small numbers out of Passes.cfg, so only its .tla says which numbers they have to be above.
  def test_a_small_number_that_the_other_cfg_does_not_have
    real_java
    text = { "    field :rides, Integer\n" => "    field :rides, Integer\n    field :name, String\n    invariant(\"a name is short\", refusal: :long, next: \"Cut it.\") { |pass| pass.name.length <= 80 && pass.name.length != 3 }\n", "new(rides: 1)" => "new(rides: 1, name: \"\")" }

    assert_match(/^  Limit_80 =\[Passes\] 4$/, desk(changes: text, cfg: { /^  Limit_80 = 4\n/ => "" }).cfg)
    number = { "{ |pass| pass.rides >= 0 }" => "{ |pass| pass.rides >= -700 && pass.rides < 9_007_199_254_740_991 }" }

    assert_match(/^  Limit_9007199254740991 =\[Passes\] 50001$/, desk(changes: number, cfg: { /^  Limit_9007199254740991 = \d+\n/ => "" }).cfg)
    assert_no_answer(%r{spec/Passes\.tla:\d+: .*a Limit_80 that isn't 80}) { desk(changes: text, tla: { "Limit_80 == 80" => "Limit_80 == 90" }) }
    assert_no_answer(%r{spec/Passes\.cfg:\d+: .*a value for Init}) { desk(cfg: { "CONSTANTS\n" => "CONSTANTS\n  Init <- Next\n" }) }
  end

  # Below zero a small number has to be low enough. The third spec has a number of its own that is lower than those of the others.
  def test_a_small_number_below_zero_is_low_enough_for_three_specs
    large = 9_007_199_254_740_991
    changes = {
      "    field :rides, Integer\n" => "    field :rides, Integer, min: -#{large}, max: 3\n",
      "{ |pass| pass.rides >= 0 }" => "{ |pass| pass.rides != -20_001 }",
      "new(rides: 1)" => "new(rides: -20_000)",
      "pass.with(rides: pass.rides - 1)" => "pass.with(rides: -20_010)",
      "pass.rides > 0 }" => "pass.rides <= -15_000 }"
    }
    limit = "Limit_minus_#{large}"
    made = ->(edits) { %w[Desk::Till Mall::Visit].map { |name| exports(*["Passes::Pass", "Desk::Till", "Mall::Visit"].take_while { |one| one != name }, name, changes: edits) } }
    desk, mall = made.call(changes)
    [desk, mall].each do |export|
      assert_operator export.tla[/^#{limit}_tried == (-\d+)$/, 1].to_i, :<, -20_010
      assert_match(/^  #{limit} <-\[Passes\] #{limit}_tried$/, export.cfg)
    end
    lower = exports("Passes::Pass", "Desk::Till", changes:, edits: { "Passes.tla" => { /^#{limit}_tried == -\d+$/ => "#{limit}_tried == -60000" } })

    assert_match(/^#{limit}_tried == -60000$/, lower.tla)
    assert_nil check(mall, steps: 3)
    assert_equal :invariant, check(made.call({ **changes, "pass.with(rides: pass.rides - 1)" => "pass.with(rides: -20_001)" }).last, steps: 3)
  end
end
