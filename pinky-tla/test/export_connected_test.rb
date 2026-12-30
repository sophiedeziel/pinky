# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# An export that uses the specs which are there: what it takes from them, what it refuses, and what TLC finds in it.
class ExportConnectedTest < Minitest::Test
  include Connected

  def test_a_spec_that_uses_one_which_uses_a_third
    real_java
    export = exports("Passes::Pass", "Desk::Till", "Mall::Visit")

    assert_equal %w[spec/Desk.tla spec/Passes.tla], export.uses
    # What each of them says of the others is here from the code, or from the spec that has it.
    assert_equal %w[Desk_Ride Desk_Sell Passes_TopUp], export.notes.drop(1).map { |line| line[/\A  spec\/\w+\.tla:\d+: (\w+)\z/, 1].to_s }.sort
    assert_match(/isn't used or checked here:\z/, export.notes.first)
    assert_match(/^Desk_Sell\(till_id, pass_id\) == Desk!Sell\(till_id, pass_id\) \/\\ UNCHANGED <<visit>>$/, export.tla)
    assert_match(/^Passes_TopUp\(pass_id, rides\) == Passes!TopUp\(pass_id, rides\) \/\\ UNCHANGED <<visit, desk_till>>$/, export.tla)
    # Fields is about every record of this spec already.
    refute_match(/^Neighbours_change|^Passes_UseRide_after|^\w+_Fields/, export.tla)
    # What Passes does by itself is tried with small numbers, and what is left out is named.
    assert_match(/^  Passes_TopUp_rides = \{0, 1, 2\}$/, export.cfg)
    assert_match(/^\\\*   Passes_TopUp_rides: 50000, 50001$/, export.cfg)
    assert_nil check(export)
  end

  # A mistake in the code of Passes, or made by hand in its spec, reaches the spec that uses it.
  def test_a_mistake_in_the_other_spec_is_found_here
    real_java
    code = exports("Passes::Pass", "Desk::Till", "Mall::Visit", changes: { "pass.with(rides: pass.rides - 1)" => "pass.with(rides: pass.rides - 2)" })

    assert_equal :invariant, check(code)
    by_hand = exports("Passes::Pass", "Desk::Till", "Mall::Visit", edits: { "Passes.tla" => { "before[pass_id].rides - 1" => "before[pass_id].rides - 2" } })

    assert_equal :invariant, check(by_hand)
  end

  def test_what_is_only_in_the_other_spec_and_what_it_could_not_follow
    real_java
    desk = exports("Passes::Holder", "Desk::Till", changes: RICH)

    assert_equal ["spec/Passes.tla"], desk.uses
    # This spec has no holders, and gives nothing for them. Their rule isn't one of its own, and neither is Fields, which it has itself.
    assert_match(/holder <- <<>>/, desk.tla)
    assert_match(/^Passes_Pass_2 == Passes!Pass_2$/, desk.tla)
    refute_match(/Passes_Holder_1|Passes_Fields/, desk.tla)
    # An id of any kind can be one of a till.
    assert_match(/OtherKinds <- TillIds \\cup TillIds_elsewhere \\cup OtherKinds/, desk.tla)
    # The name that a new pass gets is open there, so it is here.
    assert_match(/\\E any_name \\in Passes!SellPass_any_name :/, desk.tla)
    assert_match(/Passes!SellPass_after\(passes_pass, pass_id, name, about_id, any_name\)/, desk.tla)
    # With 9 alone, a call that takes at least 10 would never run.
    assert_match(/^  Passes_TopUp_rides = \{9, 10, 11\}$/, desk.cfg)
    # The .cfg of Passes makes a long limit short. Here it has to be said for Passes, and with the same number.
    assert_match(/^  Limit_80 =\[Passes\] #{File.read(path("spec/Passes.cfg"))[/^  Limit_80 = (\d+)$/, 1]}$/, desk.cfg)
    assert_nil check(desk, steps: 3)
  end

  # What a pass is about can't be followed, so that spec tries ids for it: its own, a holder's, and one of another kind.
  LOST = "about_id: [input.about_id].max_by(&:hash)"

  def test_the_ids_that_the_other_spec_tries
    real_java
    changes = { **RICH, "name: input.name.strip, about_id: input.about_id" => "name: input.name.strip, #{LOST}" }
    desk = exports("Passes::Holder", "Desk::Till", changes:)
    theirs = File.read(path("spec/Passes.cfg"))[/^  Pass_about_id = \{(.*)\}/, 1].split(", ")

    assert_includes theirs, "holder_id_1"
    # Their names here, without those of the holders, which this spec has none of, and the one of a till, which Desk's own flow could give it.
    tried = desk.cfg[/^  Passes_Pass_about_id = \{(.*)\}/, 1].split(", ")

    assert_equal (theirs - theirs.grep(/^holder_/)).map { |id| id.sub(/^pass_/, "passes_pass_") }.push("till_id_1").sort, tried.sort
    assert_match(/^ASSUME Passes_Pass_about_id \\subseteq AnyId$/, desk.tla)
    assert_nil check(desk, steps: 2)

    # Only a call of Passes itself leaves it open. With none left, one of another kind.
    theirs = { **RICH, "[ToppedUp.new(rides: input.rides)]" => "[ToppedUp.new(rides: input.rides, #{LOST})]" }
    only = exports("Passes::Holder", "Desk::Till", changes: theirs, edits: { "Passes.cfg" => { /^  Pass_about_id = .*/ => "  Pass_about_id = {holder_id_1}" } })

    assert_match(/^  Passes_Pass_about_id = \{id_of_another_kind\}$/, only.cfg)
  end

  # A till is what the pass is about, so nothing that Desk does itself takes an id of any kind.
  def test_ids_of_any_kind_that_only_the_other_spec_asks_for
    real_java
    by_till = { **RICH, "part OpenTill\n    part Passes::SellPass" => "part OpenTill\n    part Passes::SellPass, about_id: :till_id" }
    # TopUp takes one.
    assert_match(/^AnyId_given == /, exports("Passes::Holder", "Desk::Till", changes: by_till).tla)
    # Only the values to try for a pass have one.
    alone = by_till.merge("name: input.name.strip, about_id: input.about_id" => "name: input.name.strip, #{LOST}", "max: 50_000; field :about_id, Pinky::Id }" => "max: 50_000 }",
                          "rides: input.rides, about_id: input.about_id" => "rides: input.rides", "field :rides, Integer; field :about_id, Pinky::Id; end" => "field :rides, Integer; end",
                          "event.rides, about_id: event.about_id" => "event.rides")

    assert_match(/^AnyId == /, exports("Passes::Holder", "Desk::Till", changes: alone).tla)
  end

  # Passes answers a text that the prover can't follow, and Desk stores it: any text there, so any text here.
  def test_an_answer_that_could_not_be_followed
    real_java
    changes = {
      "class RideUsed < Pinky::Event; end" => "class RideUsed < Pinky::Event; field :note, String; end",
      "def decide(_pass, _input) = [RideUsed.new]" => "answers :note\n    def decide(pass, _input) = [RideUsed.new(note: pass.rides.to_s)]",
      "class TillClosed < Pinky::Event; end" => "class TillClosed < Pinky::Event; field :note, String; end",
      "    changes Till\n    emits TillClosed\n    def decide(_till, _input) = [TillClosed.new]" => "    changes Till\n    emits TillClosed\n    input { field :note, String }\n    def decide(_till, input) = [TillClosed.new(note: input.note)]",
      "  class Till < Pinky::Aggregate\n    evolve do\n      creates(TillOpened) { |_event| new }\n      on TillClosed\n" => "  class Till < Pinky::Aggregate\n    field :note, String\n    evolve do\n      creates(TillOpened) { |_event| new(note: \"\") }\n      on(TillClosed) { |till, event| till.with(note: event.note) }\n",
      "    part CloseTill\n    part Passes::UseRide" => "    part Passes::UseRide\n    part CloseTill"
    }
    desk = exports("Passes::Pass", "Desk::Till", changes:)

    assert_match(/any_answer_note \\in Passes!UseRide_any_answer_note :/, desk.tla)
    assert_match(/note == Passes!UseRide_note\(passes_pass, pass_id, any_answer_note\)/, desk.tla)
    assert_nil check(desk, steps: 3)
  end

  # What stands for the name that couldn't be followed has to keep the rules of the pass that was made, and of no other state.
  def test_what_could_not_be_followed_is_asked_of_the_right_state
    java = real_java
    exports("Passes::Holder", "Desk::Till", changes: RICH)
    modules = @apps.map { |name| Object.const_get(name) }
    desk = File.read(path("spec/Desk.tla"))
    asks = desk[/^ +\/\\ Passes!SellPass_keeps\(passes_pass, passes_pass_1, pass_id, name, about_id\)$/] or flunk desk
    connection = lambda do |text|
      write("spec/Desk.tla", text)
      TLA::Connection.new(TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: tools(java))).read(path("spec/Desk.tla")), modules).check("spec")
    end

    assert_nil connection.call(desk)
    ["Passes!SellPass_keeps(passes_pass, passes_pass, pass_id, name, about_id)", "(TRUE \\/ Passes!SellPass_keeps(passes_pass, passes_pass_1, pass_id, name, about_id))"].each do |wrong|
      assert_no_answer(/Sell uses Passes!SellPass_keeps on something else than a state and what SellPass_after makes of it/) do
        connection.call(desk.sub(asks) { asks.sub(/Passes!.*/) { wrong } })
      end
    end
  end

  # A person gave a part of Passes one more value than its operation has in the code.
  def test_a_part_with_other_values_than_the_code_gives
    real_java
    more = { "UseRide_allowed(before, pass_id)" => "UseRide_allowed(before, pass_id, more)", "UseRide_allowed(pass, pass_id)" => "UseRide_allowed(pass, pass_id, 1)" }

    assert_no_answer(%r{spec/Passes\.tla:\d+: UseRide_allowed takes before, pass_id, more, and the code gives before, pass_id\.}) { exports("Passes::Pass", "Desk::Till", edits: { "Passes.tla" => more }) }
  end

  # Leave changes a till now, so the spec of Desk has only half of it, and can't be connected to that of Passes. Nobody can correct
  # that there.
  def test_a_used_spec_that_can_not_be_connected_yet
    changes = { "part Desk::CheckTill" => "part Desk::CloseTill" }
    desk = exports("Passes::Pass", "Desk::Till", changes:)
    why = "Mall::Leave changes records that"

    assert_match(/\ANOT CONNECTED to spec\/Passes\.tla: #{why} this spec has, and also uses Mall::Visit, which it doesn't have\./, desk.notes.first)
    mall = exports("Passes::Pass", "Desk::Till", "Mall::Visit", changes:)

    assert_match(/\ANOT CONNECTED to spec\/Desk\.tla, spec\/Passes\.tla: #{why} the spec of Desk has, and also uses Mall::Visit/, mall.notes.first)
    assert_empty mall.uses
    refute_match(/INSTANCE/, mall.tla)
    assert_nil check(mall, steps: 3)
  end

  # Desk.tla isn't there yet, so none of these may name it as the file to correct.
  def test_an_assume_of_the_other_spec_that_says_more_than_a_type
    real_java
    right = "ASSUME TopUp_rides \\subseteq Int"
    {
      "ASSUME TopUp_rides \\subseteq 1..5" => "narrower", "ASSUME TopUp_rides \\subseteq Nat" => "narrower", "ASSUME TopUp_rides = {1}" => "narrower", "ASSUME TopUp_rides # Int" => "narrower",
      "#{right}\nASSUME TopUp_rides \\subseteq 1..5" => "narrower", "#{right} /\\ 1 \\in TopUp_rides" => "narrower", "" => "missing"
    }.each do |wrong, why|
      said = assert_no_answer(%r{\Aspec/Passes\.tla#{":\\d+" if why == "narrower"}: the ASSUME of TopUp_rides is #{why}}) { exports("Passes::Pass", "Desk::Till", edits: { "Passes.tla" => { right => wrong } }) }

      assert_match(/^Next: write \\subseteq Int for a number or \\subseteq STRING for a text, and refuse what isn't allowed with an invalid_input condition\.$/, said)
      refute_match(/Desk\.tla/, said)
    end
    # Beside another condition, a type is still one.
    joined = exports("Passes::Pass", "Desk::Till", edits: { "Passes.tla" => { right => "#{right} /\\ PassIds # {}" } })

    assert_equal ["spec/Passes.tla"], joined.uses
    assert_match(/^ASSUME Passes_TopUp_rides \\subseteq Int$/, joined.tla)
  end

  # A person called a pass by a name that is a variable of Desk.
  def test_a_text_that_can_not_be_read
    real_java
    said = assert_no_answer(%r{\ADesk can't be connected to spec/Passes\.tla\. Pinky made a text for it that it can't read back, and wrote no file:}) do
      exports("Passes::Pass", "Desk::Till", edits: { "Passes.tla" => { "\\E pass_id \\in PassIds_given, rides \\in TopUp_rides : TopUp(pass_id, rides)" => "\\E till \\in PassIds_given, rides \\in TopUp_rides : TopUp(till, rides)" } })
    end

    assert_match(%r{^Next: run this again\. If it happens again, take back what was changed by hand in spec/Passes\.tla}, said)
    refute_match(/correct the spec/, said)
  end

  def test_what_the_other_spec_lacks_is_named_there
    real_java
    {
      { "Passes.tla" => { "UseRide_after" => "TakeRide_after" } } => %r{spec/Passes\.tla has no UseRide_after},
      { "Passes.cfg" => { /^  TopUp_rides.*\n/ => "" } } => %r{spec/Passes\.cfg has no values for TopUp_rides.*Next: add them to that file}m,
      { "Passes.cfg" => { /^  TopUp_rides = .*/ => "  TopUp_rides = {one}" } } => %r{\Aspec/Passes\.cfg:\d+: .*a value for TopUp_rides that isn't a number or a text},
      { "Passes.tla" => { "Next == Operations \\/ Environment" => "Next == Operations" } } => %r{spec/Passes\.tla:\d+: Next has to be}
    }.each { |edits, words| assert_no_answer(words) { exports("Passes::Pass", "Desk::Till", edits:) } }
  end
end
