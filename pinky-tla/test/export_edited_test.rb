# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# A person changed the other spec by hand, or its .cfg. The export takes all of it, or refuses it with its file: what it skipped would be
# missed by nobody. Each edit comes with its right twin.
class ExportEditedTest < Minitest::Test
  include Connected

  RULES = "INVARIANTS\n  Fields\n  Pass_1\n"
  TRIED = /^  TopUp_rides = .*$/
  HALVES = "What other modules do is here from the code, or from their own specs. What these lines say of it isn't used or checked here:"
  # Nobody can follow how many rides are left, nor what is left to pay.
  OPEN = {
    "field :rides, Integer\n    invariant" => "field :rides, Integer\n    field :left, Integer\n    invariant(\"nothing is owed back\", refusal: :owed, next: \"Pay it.\") { |pass| pass.left >= 0 }\n    invariant",
    "new(rides: 1)" => "new(rides: 1, left: 0)",
    "pass.with(rides: pass.rides - 1)" => "pass.with(rides: [pass.rides - 1].max_by(&:hash), left: [pass.left].max_by(&:hash))"
  }.freeze

  def desk(tla: {}, cfg: {}, changes: {}) = exports("Passes::Pass", "Desk::Till", changes:, edits: { "Passes.tla" => tla, "Passes.cfg" => cfg })

  # What an export says of the other spec, without the lines about its half of a flow, which every app here has.
  def notes(export) = export.notes.take_while { |note| note != HALVES }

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

  # A new pass has one ride, so each rule here is broken at once.
  def test_what_a_person_adds_to_fields_is_a_rule_too
    real_java
    fields = "Fields == \\A pass_id \\in DOMAIN pass : pass[pass_id] \\in Pass"
    none = "\\A pass_id \\in DOMAIN pass : pass[pass_id].rides = 0"
    carried = "Passes_Fields == Passes!Fields"

    refute_includes desk.tla, carried
    { "one more condition" => "Fields ==\n  /\\ \\A pass_id \\in DOMAIN pass : pass[pass_id] \\in Pass\n  /\\ #{none}",
      "a condition on the same line" => "#{fields} /\\ pass[pass_id].rides = 0",
      "another set" => "Few == [rides: {0}]\n\nFields == \\A pass_id \\in DOMAIN pass : pass[pass_id] \\in Few" }.each do |name, edited|
      export = desk(tla: { fields => edited })

      assert_includes export.tla, carried, name
      assert_match(/^  Passes_Fields$/, export.cfg, name)
      assert_equal :invariant, check(export, steps: 3), name
    end
    twin = desk(tla: { fields => "#{fields}\n\nNone == #{none}" }, cfg: { RULES => "#{RULES}  None\n" })

    assert_equal :invariant, check(twin, steps: 3)
    # Mall uses Desk, whose Fields names the set of Passes. One that a person wrote in Desk is Desk's own.
    mall = ->(edits) { exports("Passes::Pass", "Desk::Till", "Mall::Visit", edits:).tla }

    refute_match(/^\w+_Fields/, mall.call({}))
    assert_match(/^Desk_Fields == Desk!Fields$/, mall.call({ "Desk.tla" => { "passes_pass[pass_id] \\in Passes!Pass" => "passes_pass[pass_id] \\in Passes_Pass", "\nFields ==" => "\nPasses_Pass == [rides: {0}]\n\nFields ==" } }))
    assert_no_answer(%r{\Aspec/Passes\.cfg:\d+: it names Fields, which spec/Passes\.tla doesn't define}) { desk(tla: { fields => "" }) }
    # Desk has no holders, so it can't check a Fields that says more of them. As it was written, it says nothing that is missed.
    rich = ->(edits) { exports("Passes::Holder", "Desk::Till", changes: RICH, edits:).then { |export| notes(export) } }

    refute_includes rich.call({}).join, "Fields"
    assert_includes rich.call({ "Passes.tla" => { /^  \/\\ \\A holder_id \\in DOMAIN holder : holder\[holder_id\] \\in Holder$/ => "  /\\ \\A holder_id \\in DOMAIN holder : holder[holder_id] \\in Holder\n  /\\ DOMAIN holder = {}" } }), "spec/Passes.cfg has INVARIANT Fields, which isn't checked here."
  end

  def test_what_only_the_other_cfg_has_checked_is_named
    real_java
    up = { "\n====" => "\nUp == [][\\A id \\in DOMAIN pass : pass'[id].rides >= pass[id].rides - 1]_pass\n\n====" }
    export = desk(tla: up, cfg: { RULES => "#{RULES}PROPERTY Up\n" })

    assert_equal ["spec/Passes.cfg has PROPERTY Up, which isn't checked here."], notes(export)
    assert_includes export.tla, "\\* spec/Passes.cfg has PROPERTY Up, which isn't checked here."
    assert_empty notes(desk)
    # TLC checks no ASSUME of a spec that is used, and each spec has a constraint of its own.
    assumed = desk(tla: { "VARIABLES pass\n" => "ASSUME 1 = 2\nASSUME PassIds = {}\nVARIABLES pass\n" })
    lines = File.readlines(path("spec/Passes.tla")).each_with_index.filter_map { |line, at| at + 1 if line.match?(/ 1 = 2| PassIds = /) }

    assert_equal lines.map { |line| "spec/Passes.tla:#{line} has an ASSUME of its own, which isn't checked here." }, notes(assumed)
    assert_equal ["spec/Passes.cfg has CONSTRAINT Within_steps with more than a number of steps, which isn't checked here."],
                 notes(desk(tla: { "TLCGet(\"level\") <= 5" => "TLCGet(\"level\") <= 5 /\\ pass = <<>>" }))
    assert_empty notes(desk(tla: { "TLCGet(\"level\") <= 5" => "TLCGet(\"level\") <= 7" }))
    # Desk has no holders, so it can't check their rule.
    rich = exports("Passes::Holder", "Desk::Till", changes: RICH)

    assert_equal ["spec/Passes.cfg has INVARIANT Holder_1, which isn't checked here."], notes(rich)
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
    assert_match(/^\\\*   Passes_TopUp_rides: 3 to 5\n\\\* A call that needs one of these never runs here, so TLC says nothing about it, also when it finds no error\.$/, cfg)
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

  def test_what_can_not_be_read_or_found_is_named
    real_java
    desk
    modules = @apps.map { |name| Object.const_get(name) }
    export = -> { TLA::Export.of(Desk.const_get(:Till), modules, folder: @folder, specs: ["spec"]) }
    { "tla" => "Passes.tla", "cfg" => "Passes.cfg" }.each_value do |file|
      text = File.read(path("spec/#{file}"))
      File.delete(path("spec/#{file}"))
      File.symlink("nowhere", path("spec/#{file}"))
      assert_no_answer(/spec\/#{file}/) { export.call }
      File.delete(path("spec/#{file}"))
      File.binwrite(path("spec/#{file}"), "\xFF#{text}")
      assert_no_answer(/\Aspec\/#{file} isn't text in UTF-8/) { export.call }
      File.write(path("spec/#{file}"), text)
      File.chmod(0, path("spec/#{file}"))
      assert_no_answer(/\APinky can't read spec\/#{file}: Permission denied/) { export.call } unless Process.uid.zero?
      File.chmod(0o644, path("spec/#{file}"))
    end
    File.rename(path("spec/Passes.tla"), path("spec/passes.tla"))

    assert_equal ["spec/passes.tla isn't used: the spec of Passes has to be called Passes.tla, in that case."], notes(export.call)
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
