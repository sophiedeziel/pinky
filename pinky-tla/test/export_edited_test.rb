# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# A person changed the other spec by hand, or its .cfg. The export takes all of it, or refuses it with its file: what it skipped would be
# missed by nobody. Each edit comes with its right twin.
class ExportEditedTest < Minitest::Test
  include Connected

  RULES = "INVARIANTS\n  Fields\n  Pass_1\n"
  TRIED = /^  TopUp_rides = .*$/
  # Nobody can follow how many rides are left, nor what is left to pay.
  OPEN = {
    "field :rides, Integer\n    invariant" => "field :rides, Integer\n    field :left, Integer\n    invariant(\"nothing is owed back\", refusal: :owed, next: \"Pay it.\") { |pass| pass.left >= 0 }\n    invariant",
    "new(rides: 1)" => "new(rides: 1, left: 0)",
    "pass.with(rides: pass.rides - 1)" => "pass.with(rides: [pass.rides - 1].max_by(&:hash), left: [pass.left].max_by(&:hash))"
  }.freeze

  def desk(tla: {}, cfg: {}, changes: {}) = exports("Passes::Pass", "Desk::Till", changes:, edits: { "Passes.tla" => tla, "Passes.cfg" => cfg })

  def test_every_form_of_a_rule_in_the_cfg_is_read
    real_java
    ["INVARIANTS Fields Pass_1\n", "INVARIANT Fields\nINVARIANT\tPass_1\n", "INVARIANTS\n  \\* mine\n  Fields\n\tPass_1\n",
     "INVARIANTS\n  Fields\n  \\* see (* here\n  Pass_1\n  \\* and *)\n", "INVARIANTS (* not (* yet *) Pass_2 *) Fields Pass_1\n", "INVARIANT Fields INVARIANT Pass_1\n",
     "INVARIANTS\n  Fields\n\n  Pass_1 \\* never below zero\n", "INVARIANTS Fields \\* mine\r  Pass_1\n"].each do |form|
      assert_match(/^INVARIANTS\n(?:  \w+\n)*  Passes_Pass_1\n/, desk(cfg: { RULES => form }).cfg, form)
    end
    ["INVARIANTS\n  Fields\n  \\* Pass_1\n", "INVARIANTS\n  Fields\n  (* off: Pass_1 *)\n"].each { |off| refute_match(/Passes_Pass_1/, desk(cfg: { RULES => off }).cfg, off) }
    message = assert_no_answer(%r{\Aspec/Passes\.cfg:\d+: it names Pass_9, which spec/Passes\.tla doesn't define\.\nNext: take it out there, or define it in spec/Passes\.tla\.}) { desk(cfg: { RULES => "INVARIANTS\n  Fields\n  Pass_9\n" }) }

    assert_equal "  Pass_9", File.readlines(path("spec/Passes.cfg"), chomp: true).fetch(message[/cfg:(\d+)/, 1].to_i - 1)
    assert_no_answer(%r{\Aspec/Passes\.cfg:\d+: it names Few, which spec/Passes\.tla doesn't define\.\nNext: name another one there}) { desk(cfg: { /^  TopUp_rides <?[-=] .*/ => "  TopUp_rides <- Few" }) }
    assert_no_answer(%r{spec/Passes\.cfg:\d+: Pinky can't read "," there}) { desk(cfg: { RULES => "INVARIANTS Fields, Pass_1\n" }) }
  end

  def test_what_only_the_other_cfg_has_checked_is_named
    real_java
    up = { "\n====" => "\nUp == [][\\A id \\in DOMAIN pass : pass'[id].rides >= pass[id].rides - 1]_pass\n\n====" }
    export = desk(tla: up, cfg: { RULES => "#{RULES}PROPERTY Up\n" })

    assert_equal ["spec/Passes.cfg has PROPERTY Up, which isn't checked here."], export.notes
    assert_includes export.tla, "\\* spec/Passes.cfg has PROPERTY Up, which isn't checked here."
    assert_empty desk.notes
    # Desk has no holders, so it can't check their rule.
    rich = exports("Passes::Holder", "Desk::Till", changes: RICH)

    assert_equal ["spec/Passes.cfg has INVARIANT Holder_1, which isn't checked here."], rich.notes
    refute_match(/Holder_1$/, rich.cfg)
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

  def test_a_range_is_read_and_what_is_not_tried_of_it_is_named
    real_java
    ranged = lambda do |values|
      desk(cfg: { TRIED => "  TopUp_rides <- TopUp_rides_tried" }, tla: { "\nInit ==" => "\nTopUp_rides_tried == #{values}\n\nInit ==" }).cfg
    end
    cfg = ranged.call("0..5")

    assert_match(/^  Passes_TopUp_rides = \{0, 1, 2\}$/, cfg)
    assert_match(/^\\\*   Passes_TopUp_rides: 3 to 5\n\\\* A call of theirs that needs one of these never runs here, so TLC says nothing about it, also when it finds no error\.$/, cfg)
    assert_match(/^\\\*   Passes_TopUp_rides: 3, 50000$/, ranged.call("0..3 \\cup {50000}"))
    refute_match(/Passes_TopUp_rides:|never runs/, ranged.call("0..2"))
    assert_no_answer(%r{spec/Passes\.tla:\d+: Pinky can't use this in another spec yet: values that aren't written out}) { ranged.call("(0..5) \\ {3}") }
  end

  def test_a_set_on_two_lines_is_read_whole
    real_java

    assert_match(/^  Passes_TopUp_rides = \{0, 1, 2\}$/, desk(cfg: { TRIED => "  TopUp_rides = {0, 1,\n    2}" }).cfg)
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
    ["{1}", "{}", "Pass_rides \\cap 0..1"].each do |narrow|
      assert_no_answer(%r{spec/Passes\.tla:\d+: .*UseRide_any_rides isn't NotFollowed with every value}) { desk(changes: OPEN, tla: { /(UseRide_any_rides == NotFollowed\("[^"]+", ).*\)$/ => "UseRide_any_rides == NotFollowed(\"x\", #{narrow})" }) }
    end
    # Every value, but nothing says any more that it is open.
    assert_no_answer(%r{spec/Passes\.tla:\d+: .*UseRide_any_rides isn't NotFollowed with every value}) { desk(changes: OPEN, tla: { /^UseRide_any_rides == .*$/ => "UseRide_any_rides == Pass_rides" }) }
  end
end
