# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# What a flow of this module leaves open is tried with every value that the spec would have without a connection, and with those of the other
# spec's .cfg (printfarm, on #331). And a flow that has only parts of another module.
class ExportOpenValuesTest < Minitest::Test
  include Connected

  # Nobody can follow how many rides are left after one. Cash breaks the rule about what is owed.
  LEFT = {
    "    field :rides, Integer\n    invariant" => "    field :rides, Integer\n    field :left, Integer, min: 0, max: 9\n    field :owed, Integer, min: 0, max: 9\n    invariant(\"nothing is owed\", refusal: :owed, next: \"Pay it.\") { |pass| pass.owed == 0 }\n    invariant",
    "new(rides: 1)" => "new(rides: 1, left: 0, owed: 0)",
    "pass.with(rides: pass.rides - 1)" => "pass.with(left: [pass.left].max_by(&:hash))",
    "class RideUsed < Pinky::Event; end" => "class RideUsed < Pinky::Event; end\n  class Cashed < Pinky::Event; end",
    "      on(ToppedUp)" => "      on(Cashed) { |pass, _event| pass.with(owed: 1) }\n      on(ToppedUp)",
    "exposes :sell_pass, :use_ride" => "exposes :sell_pass, :cash, :use_ride",
    "    part Passes::UseRide\n" => "    part Passes::UseRide\n    part Passes::Cash\n"
  }.freeze

  def cash(asked) = { "  class CheckPass < Pinky::Operation" => "  class Cash < Pinky::Operation\n    changes Pass\n    emits Cashed\n    requires(\"enough is left\", refusal: :low, next: \"Wait.\") { |pass, _input| pass.left #{asked} }\n    def decide(_pass, _input) = [Cashed.new]\n  end\n  class CheckPass < Pinky::Operation" }

  def desk(changes, edits = {}) = exports("Passes::Pass", "Desk::Till", changes:, edits:)

  def test_a_later_part_gets_every_value_that_it_may_need
    real_java
    [">= 8", ">= 1", "== 8"].each do |asked|
      export = desk({ **LEFT, **cash(asked) })

      assert_equal ["spec/Passes.tla"], export.uses, asked
      assert_equal :invariant, check(export, steps: 3), asked
    end
    right = desk({ **LEFT, **cash(">= 8"), "pass.with(owed: 1)" => "pass.with(owed: 0)" })

    assert_nil check(right, steps: 3)
    assert_match(/^  Passes_Pass_left = \{0, 1, 2, 7, 8, 9\}$/, right.cfg)
  end

  # The other .cfg has no 8, since only Desk's flow asks for it, and a 5 that a person added, which isn't among the smallest three. What the .cfg
  # says is left out stays true.
  def test_a_value_that_only_this_spec_needs
    real_java
    export = desk({ **LEFT, **cash("== 8") }, "Passes.cfg" => { /^  Pass_left = .*$/ => "  Pass_left = {0, 1, 2, 5}" })

    assert_match(/^  Passes_Pass_left = \{0, 1, 2, 5, 7, 8, 9\}$/, export.cfg)
    refute_match(/Passes_Pass_left: /, export.cfg)
    assert_equal :invariant, check(export, steps: 3)
  end

  def test_a_flow_with_parts_of_another_module_only
    real_java
    renew = { "exposes :sell, :ride" => "exposes :sell, :ride, :renew", "  class Sell < Pinky::Flow" => "  class Renew < Pinky::Flow\n    part Passes::UseRide\n  end\n  class Sell < Pinky::Flow" }
    # No spec has Desk::Renew whole, so Pinky can't connect Desk to Passes.tla, and writes no file (RFC 0036, rule 6).
    error = assert_raises(TLA::NoAnswer) { desk(renew) }

    assert_equal "Desk can't be connected to spec/Passes.tla: Desk::Renew changes records that this spec has, and touches nothing of its own module, so no spec " \
                 "has it whole. Pinky can't work that out yet (#186), so it wrote no file.\n" \
                 "Next: give that flow a part of its own module, or move it into a module that it has a part of. Then run this again.", error.message
    refute_path_exists path("spec/Desk.tla")
    assert_equal ["spec/Passes.tla"], desk({ **renew, "    part Passes::UseRide\n  end\n  class Sell" => "    part CloseTill\n    part Passes::UseRide\n  end\n  class Sell" }).uses
  end
end
