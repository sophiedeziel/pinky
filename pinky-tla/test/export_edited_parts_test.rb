# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/edited"

# The parts of flows in the other spec once a person changed them: what they take, and what they leave open.
class ExportEditedPartsTest < Minitest::Test
  include Edited

  # Nobody can follow how many rides are left, nor what is left to pay.
  OPEN = {
    "field :rides, Integer\n    invariant" => "field :rides, Integer\n    field :left, Integer\n    invariant(\"nothing is owed back\", refusal: :owed, next: \"Pay it.\") { |pass| pass.left >= 0 }\n    invariant",
    "new(rides: 1)" => "new(rides: 1, left: 0)",
    "pass.with(rides: pass.rides - 1)" => "pass.with(rides: [pass.rides - 1].max_by(&:hash), left: [pass.left].max_by(&:hash))"
  }.freeze

  def test_the_half_of_a_flow_in_the_other_spec_is_named
    real_java
    named = ->(export) { export.notes.drop_while { |note| note != HALVES } }
    lines = ->(file, *names) { names.map { |name| "  spec/#{file}.tla:#{File.readlines(path("spec/#{file}.tla")).index { |line| line.start_with?("#{name}(") } + 1}: #{name}" } }
    export = desk

    assert_equal [HALVES, *lines.call("Passes", "Desk_Ride", "Desk_Sell")], named.call(export)
    assert_includes export.tla, lines.call("Passes", "Desk_Ride").first.strip
    wrong = desk(tla: { "  IN /\\ UseRide_allowed(pass, pass_id)\n" => "  IN /\\ FALSE\n" })

    assert_equal [HALVES, *lines.call("Passes", "Desk_Ride", "Desk_Sell")], named.call(wrong)
    assert_equal [HALVES, *lines.call("Passes", "Desk_Sell")], named.call(desk(tla: { "  \\/ \\E pass_id \\in PassIds_given : Desk_Ride(pass_id)\n" => "" }))
    # Desk only reads passes here, so Passes says nothing of its flows.
    assert_empty desk(changes: { "part Passes::SellPass" => "part Passes::CheckPass", "part Passes::UseRide" => "part Passes::CheckPass" }).notes
  end

  def test_a_part_takes_the_inputs_of_the_code_in_their_order
    real_java
    changes = {
      "    emits RideUsed\n" => "    emits RideUsed\n    input { field :used, Integer, min: 1, max: 2; field :fee, Integer, min: 0, max: 2 }\n",
      "def decide(_pass, _input) = [RideUsed.new]" => "def decide(_pass, input) = [RideUsed.new(used: input.used)]",
      "class RideUsed < Pinky::Event; end" => "class RideUsed < Pinky::Event; field :used, Integer; end",
      "on(RideUsed) { |pass, _event| pass.with(rides: pass.rides - 1) }" => "on(RideUsed) { |pass, event| pass.with(rides: pass.rides - event.used) }",
      "pass.rides > 0 }" => "pass.rides >= _input.used }"
    }
    assert_equal ["spec/Passes.tla"], desk(changes:).uses
    ["fee, used", "cost, used", "used, cost", "price, cost"].each do |wrong|
      message = assert_no_answer(%r{\Aspec/Passes\.tla:\d+: UseRide_after takes before, pass_id, #{wrong}, and the code gives before, pass_id, used, fee\.}) do
        desk(changes:, tla: { /^UseRide_after\(before, pass_id, used, fee\) ==.*?\n\n/m => "UseRide_after(before, pass_id, #{wrong}) == [before EXCEPT ![pass_id].rides = @ - #{wrong[/\w+/]}]\n\n" })
      end
      assert_match(/^Next: give it those, in that order\.$/, message)
    end
  end

  # What it asks for with after in front of the id is no other order.
  def test_two_inputs_with_an_open_value_and_a_postcondition
    real_java
    changes = {
      "    emits RideUsed\n" => "    emits RideUsed\n    input { field :used, Integer, min: 0, max: 5; field :fee, Integer, min: 0, max: 1 }\n" \
                                  "    ensures(\"few rides are used\") { |before, after, input| after.rides >= before.rides - input.used - 100 }\n",
      "class RideUsed < Pinky::Event; end" => "class RideUsed < Pinky::Event; field :used, Integer; field :fee, Integer; end",
      "def decide(_pass, _input) = [RideUsed.new]" => "def decide(_pass, input) = [RideUsed.new(used: input.used, fee: input.fee)]",
      "on(RideUsed) { |pass, _event| pass.with(rides: pass.rides - 1) }" => "on(RideUsed) { |pass, event| pass.with(rides: [pass.rides - event.used].max_by(&:hash)) }"
    }

    assert_match(/Passes!UseRide_keeps\(passes_pass, passes_pass_1, pass_id, used, fee\)/, desk(changes:).tla)
    assert_no_answer(%r{spec/Passes\.tla:\d+: UseRide_keeps takes before, after, pass_id, fee, used}) do
      desk(changes:, tla: { "UseRide_keeps(before, after, pass_id, used, fee)" => "UseRide_keeps(before, after, pass_id, fee, used)" })
    end
  end

  def test_what_a_part_leaves_open_is_limited_only_by_its_own_rules
    real_java
    open = "[before EXCEPT ![pass_id].rides = any_rides, ![pass_id].left = any_left]"

    assert_match(/Passes!UseRide_keeps/, desk(changes: OPEN).tla)
    by_hand = "[before EXCEPT ![pass_id].rides = before[pass_id].rides - 2, ![pass_id].left = any_left]"
    ride = { "UseRide_after(before, pass_id, any_rides, any_left)" => "UseRide_after(before, pass_id, any_left)", open => by_hand, /any_rides \\in UseRide_any_rides,\s+/ => "", "pass_id, any_rides, any_left)" => "pass_id, any_left)" }
    assert_no_answer(%r{spec/Passes\.tla:\d+: UseRide_keeps limits rides, which its part doesn't leave open.*delete it}) { desk(changes: OPEN, tla: ride) }
    # All of the part is written by hand.
    whole = { "UseRide_after(before, pass_id, any_rides, any_left)" => "UseRide_after(before, pass_id)", open => by_hand.sub("any_left", "before[pass_id].left"), /\\E any_rides \\in UseRide_any_rides,\s+any_left \\in UseRide_any_left :\s+/ => "", "pass_id, any_rides, any_left)" => "pass_id)" }
    assert_no_answer(%r{spec/Passes\.tla:\d+: UseRide_keeps is there, and UseRide_after leaves nothing open any more\..*delete it}) { desk(changes: OPEN, tla: whole) }
    # With what it says of rides taken out, it limits only what is open.
    assert_match(/Passes!UseRide_keeps/, desk(changes: OPEN, tla: { **ride, %r{\n  \\\* a pass never has fewer than zero rides\n  /\\ after\[pass_id\]\.rides >= 0} => "" }).tla)
    { "after[pass_id].rides >= 0" => "after[pass_id].rides >= 1", "after[pass_id].left >= 0" => "before[pass_id].left > 1" }.each do |right, wrong|
      assert_no_answer(%r{spec/Passes\.tla:\d+: UseRide_keeps asks for something that isn't a rule of its module}) { desk(changes: OPEN, tla: { right => wrong }) }
    end
    # A definition that no .cfg lists is checked by nobody, so it is no rule to lean on. Once it is listed, it is one.
    none = { "\nWithin_steps ==" => "\nNone == \\A pass_id \\in DOMAIN pass : pass[pass_id].left = 0\n\nWithin_steps ==", "after[pass_id].left >= 0" => "after[pass_id].left = 0" }
    assert_no_answer(%r{spec/Passes\.tla:\d+: UseRide_keeps asks for something that isn't a rule of its module in the \.cfg}) { desk(changes: OPEN, tla: none) }
    assert_match(/^  Passes_None$/, desk(changes: OPEN, tla: none, cfg: { /\z/ => "INVARIANT None\n" }).cfg)
    ["{1}", "{}", "Pass_rides \\cap 0..1"].each do |narrow|
      assert_no_answer(%r{spec/Passes\.tla:\d+: .*UseRide_any_rides isn't NotFollowed with every value}) { desk(changes: OPEN, tla: { /(UseRide_any_rides == NotFollowed\("[^"]+", ).*\)$/ => "UseRide_any_rides == NotFollowed(\"x\", #{narrow})" }) }
    end
    # Every value, but nothing says any more that it is open.
    assert_no_answer(%r{spec/Passes\.tla:\d+: .*UseRide_any_rides isn't NotFollowed with every value}) { desk(changes: OPEN, tla: { /^UseRide_any_rides == .*$/ => "UseRide_any_rides == Pass_rides" }) }
  end
end
