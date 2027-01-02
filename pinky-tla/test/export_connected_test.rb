# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# An export that uses the specs which are there: what it takes from them, what it refuses, and what TLC finds in it.
class ExportConnectedTest < Minitest::Test
  include Connected

  # RFC 0036, Motivation: Desk was exported before Passes was there, so it has its own copy of passes. A rule of the desk that the app breaks, a
  # pass sold with 1 ride and topped up with 2, passes in that copy. So the copy is refused once Passes.tla is there, and Mall, which uses
  # both, can't be exported beside it.
  UNDER_THREE = "Under_three == \\A pass_id \\in DOMAIN passes_pass : passes_pass[pass_id].rides < 3"

  def test_a_spec_exported_before_the_spec_that_it_needs_is_refused
    java = real_java
    early = exports("Desk::Till")
    exports("Passes::Pass")

    assert_nil broken(java, early, more: UNDER_THREE, rules: ["Under_three"], steps: 5)
    reader = TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: tools(java)))
    connection = TLA::Connection.new(reader.read(path("spec/Desk.tla")), app(APP), reader:)
    error = assert_raises(TLA::NoAnswer) { connection.check(path("spec")) }
    assert_match(%r{\A\S*spec/Desk\.tla has records or parts of Passes, and doesn't use \S*spec/Passes\.tla, so it checks its own copy of passes instead of what Passes does\.\n  \S*spec/Desk\.tla:\d+: passes_pass, the records of Passes::Pass\.\n(?:  \S*spec/Desk\.tla:\d+: Passes_\w+_(?:allowed|after), a part of Passes written out\.\n)+Next: export Desk again into another folder, pnk export tla Desk::Till --to tmp/spec\. }, error.message)
    error = assert_raises(TLA::NoAnswer) { exports("Mall::Visit") }
    assert_match(%r{\Aspec/Desk\.tla has records or parts of Passes, and doesn't use spec/Passes\.tla}, error.message)
    refute_path_exists path("spec/Mall.tla")
  end

  # Exported again beside Passes.tla, Desk uses it, and TLC finds the rule broken.
  def test_a_spec_exported_after_the_spec_that_it_needs_uses_it
    java = real_java
    desk = exports("Passes::Pass", "Desk::Till")

    assert_match(/^Passes == INSTANCE Passes WITH/, desk.tla)
    # Without Under_three, the rules of this export hold, as the other tests here check. So the one broken is Under_three.
    assert_equal :invariant, broken(java, desk, more: UNDER_THREE, rules: ["Under_three"], steps: 5)
    mall = exports("Mall::Visit")
    assert_equal %w[spec/Desk.tla spec/Passes.tla], mall.uses
  end

  # Gate uses Mall, which uses Desk, which uses Passes. Mall has no passes, so it gives Desk's as empty (#493).
  GATE = {
    "    part Passes::CheckPass\n    part Desk::CheckTill" => "    part Desk::CheckTill",
    "exposes :leave\n" => "exposes :leave\n  exposes :end_visit, to: :flows\n",
    /\z/ => <<~RUBY
      module Gate
        extend Pinky::Module
        exposes :enter
        class Opened < Pinky::Event; end
        class Turnstile < Pinky::Aggregate
          evolve { creates(Opened) { |_event| new } }
          machine(:status, refusal: :shut, next: "Pick another one.") { on Opened, to: :open }
        end
        class Open < Pinky::Operation
          creates Turnstile
          emits Opened
          def decide(_input) = [Opened.new]
        end
        class Enter < Pinky::Flow
          part Open
          part Passes::UseRide
          part Mall::EndVisit
        end
      end
    RUBY
  }.freeze

  # Desk's passes start as Gate's do only where Mall gives them. A start that differs is refused by the spec that gives it.
  def test_a_start_that_a_spec_between_them_gives_as_empty
    java = real_java
    { "Mall gives Desk no passes" => [GATE, "Passes"], "Mall gives Desk its passes" => [GATE.except("    part Passes::CheckPass\n    part Desk::CheckTill"), "Desk"] }.each do |said, (changes, refuses)|
      FileUtils.rm_rf(path("spec"))
      gate = exports("Passes::Pass", "Desk::Till", "Mall::Visit", "Gate::Turnstile", changes:)

      assert_equal %w[spec/Mall.tla spec/Passes.tla], gate.uses, said
      assert_equal refuses == "Passes", File.read(path("spec/Mall.tla")).include?("passes_pass <- <<>>"), said
      write("spec/Gate.tla", gate.tla.sub("/\\ passes_pass = <<>>", "/\\ passes_pass = (1 :> [rides |-> 1])").tap { |changed| refute_equal gate.tla, changed, said })
      message = assert_no_answer(/Init says something else of passes_pass than the Init of #{refuses}/) do
        TLA::Connection.new(TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: tools(java))).read(path("spec/Gate.tla")), @apps.map { |name| Object.const_get(name) }).check("spec")
      end
      refute_match(/than the Init of Desk/, message, said) if refuses == "Passes"
    end
  end

  # Gate reaches Desk two ways: through Mall, which gives it no passes, and through Shop, which gives it Gate's.
  DIAMOND = GATE.merge(/\z/ => <<~RUBY + GATE.fetch(/\z/).sub("    part Mall::EndVisit\n", "    part Mall::EndVisit\n    part Shop::OpenStall\n"))
    module Shop
      extend Pinky::Module
      exposes :buy
      exposes :open_stall, to: :flows
      class StallOpened < Pinky::Event; end
      class Stall < Pinky::Aggregate
        evolve { creates(StallOpened) { |_event| new } }
        machine(:status, refusal: :shut, next: "Pick another one.") { on StallOpened, to: :open }
      end
      class OpenStall < Pinky::Operation
        creates Stall
        emits StallOpened
        def decide(_input) = [StallOpened.new]
      end
      class Buy < Pinky::Flow
        part OpenStall
        part Desk::CloseTill
        part Passes::UseRide
      end
    end
  RUBY

  # Desk's start of the passes is compared on the way through Shop, though Mall comes first and gives them as empty.
  def test_a_start_that_one_of_two_ways_gives_as_empty
    java = real_java
    gate = exports("Passes::Pass", "Desk::Till", "Mall::Visit", "Shop::Stall", "Gate::Turnstile", changes: DIAMOND)

    assert_equal %w[spec/Mall.tla spec/Passes.tla spec/Shop.tla], gate.uses
    assert_match(/^Mall == INSTANCE Mall WITH desk_till <- <<>>,$/, gate.tla)
    assert_match(/^  passes_pass <- <<>>,$/, File.read(path("spec/Mall.tla")))
    assert_match(/^  passes_pass <- passes_pass,$/, File.read(path("spec/Shop.tla")))
    reader = TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: tools(java)))
    checked = -> { TLA::Connection.new(reader.read(path("spec/Gate.tla")), @apps.map { |name| Object.const_get(name) }, reader:).check(path("spec")) }

    assert_nil checked.call
    desk = File.read(path("spec/Desk.tla"))
    write("spec/Desk.tla", desk.sub("/\\ passes_pass = <<>>", "/\\ passes_pass = (1 :> [rides |-> 1])").tap { |changed| refute_equal desk, changed })
    assert_no_answer(/Gate\.tla:\d+: Init says something else of passes_pass than the Init of Desk\./) { checked.call }
  end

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

  # A pass is about an id of any kind, and Desk has none of its own: no flow of it sells a pass. Desk still has OtherKinds, so that
  # Mall can give Passes its visits through it too.
  def test_a_spec_in_between_without_plain_ids_passes_the_ids_on
    real_java
    changes = { **RICH, "exposes :top_up, :welcome\n" => "exposes :top_up, :welcome, :sell_pass\n", "exposes :sell_pass, :use_ride" => "exposes :use_ride",
                "  class Sell < Pinky::Flow\n    part OpenTill\n    part Passes::SellPass\n  end\n" => "", "exposes :sell, :ride" => "exposes :ride" }
    mall = exports("Passes::Pass", "Desk::Till", "Mall::Visit", changes:)
    desk = File.read(path("spec/Desk.tla"))

    refute_match(/^(?!Passes_)\w+\(.*about_id/, desk, "Desk has no call of its own with a plain id")
    assert_match(/^  OtherKinds <- TillIds \\cup TillIds_elsewhere \\cup OtherKinds,$/, desk)
    assert_match(/^Desk == INSTANCE Desk WITH .*?^  OtherKinds <- VisitIds \\cup VisitIds_elsewhere \\cup OtherKinds,$/m, mall.tla)
    assert_nil check(mall, steps: 3)
    # The same, with Desk given only the OtherKinds of Mall, without the visits.
    wrong = mall.tla.sub("OtherKinds <- VisitIds \\cup VisitIds_elsewhere \\cup OtherKinds", "OtherKinds <- OtherKinds")
    refute_equal mall.tla, wrong
    read = TLA::Reader.new(real_java, sany: TLA::SANY.new(real_java, tools: tools(real_java))).read(write("spec/Mall.tla", wrong))

    assert_no_answer(%r{spec/Mall\.tla:\d+: Desk is given OtherKinds for OtherKinds, and the ids that it has no name for are VisitIds \\cup VisitIds_elsewhere \\cup OtherKinds}) do
      TLA::Connection.new(read, app(APP, changes)).check(path("spec"))
    end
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

  # A flow of Passes rides on the pass that a pass is about, so with two ids of each kind, its .cfg tries both pass ids there. Desk takes both
  # of them, and with one id of each kind, only the one that it declares (#404).
  def test_the_second_id_that_the_other_spec_tries
    real_java
    about = { "exposes :top_up, :welcome\n" => "exposes :top_up, :welcome, :ride_on_about\n",
              "  class Welcome < Pinky::Flow" => "  class FindAbout < Pinky::Operation\n    reads Pass\n    answers :about_id\n  end\n" \
                                                 "  class RideOnAbout < Pinky::Flow\n    part FindAbout\n    part UseRide, pass_id: :about_id\n  end\n  class Welcome < Pinky::Flow" }
    changes = { **RICH, "name: input.name.strip, about_id: input.about_id" => "name: input.name.strip, #{LOST}", **about }
    { 1 => %w[passes_pass_id_1], 2 => %w[passes_pass_id_1 passes_pass_id_2] }.each do |per_kind, passes|
      desk = exports("Passes::Holder", "Desk::Till", changes:, per_kind:)

      assert_equal passes, tried(desk, "Passes_PassIds"), per_kind
      # With two, the ids that RideOnAbout takes inside its body, which the export counts too (#498), make too many calls for till_id_1.
      assert_equal [*("till_id_1" if per_kind == 1), *passes, "id_of_another_kind"], tried(desk, "Passes_Pass_about_id"), per_kind
      assert_equal per_kind == 2, desk.cfg.include?("\\*   Passes_Pass_about_id: till_id_1\n"), per_kind
      # Desk has as many pass ids as Passes, so only the holder is left out of what Passes tries there (#430).
      assert_match(/^\\\*   Passes_Pass_about_id: passes_holder_id_1$/, desk.cfg, per_kind)
      assert_nil check(desk, steps: 2), per_kind
    end
  end

  # Entries and Tags have records with a few statuses, and other modules change them. The prover can't follow the entry of a list, so the
  # .cfg of Lists tries values for it: two entry ids. Boards uses the spec of Lists, and moves entries and tags too. Other modules could
  # change too many of them at once there, so Boards has one entry id, and the second one that Lists tries is named as left out (#430),
  # beside the note ids: Lists moves notes too, and Boards has no records of them.
  BOARDS = <<~'RUBY'
    module Entries
      extend Pinky::Module
      class Made < Pinky::Event; end
      class Moved < Pinky::Event; end
      class Kept < Pinky::Event; end
      class Entry < Pinky::Aggregate
        machine(:status, refusal: :done) { on Made, to: :new; on Moved, from: :new, to: :moved; on Kept, from: :moved, to: :kept }
        evolve { creates(Made) { |_| new }; on Moved; on Kept }
      end
      class MakeEntry < Pinky::Operation
        creates Entry
        emits Made
        def decide(_) = [Made.new]
      end
      class Move < Pinky::Operation
        changes Entry
        emits Moved
        def decide(_, _) = [Moved.new]
      end
      exposes :make_entry
      exposes :move, to: :flows
    end
    module Tags
      extend Pinky::Module
      class Made < Pinky::Event; end
      class Moved < Pinky::Event; end
      class Tag < Pinky::Aggregate
        machine(:status, refusal: :done) { on Made, to: :new; on Moved, from: :new, to: :moved }
        evolve { creates(Made) { |_| new }; on Moved }
      end
      class MakeTag < Pinky::Operation
        creates Tag
        emits Made
        def decide(_) = [Made.new]
      end
      class Move < Pinky::Operation
        changes Tag
        emits Moved
        def decide(_, _) = [Moved.new]
      end
      exposes :make_tag
      exposes :move, to: :flows
    end
    module Notes
      extend Pinky::Module
      class Made < Pinky::Event; end
      class Moved < Pinky::Event; end
      class Note < Pinky::Aggregate
        machine(:status, refusal: :done) { on Made, to: :new; on Moved, from: :new, to: :new }
        evolve { creates(Made) { |_| new }; on Moved }
      end
      class MakeNote < Pinky::Operation
        creates Note
        emits Made
        def decide(_) = [Made.new]
      end
      class Move < Pinky::Operation
        changes Note
        emits Moved
        def decide(_, _) = [Moved.new]
      end
      exposes :make_note
      exposes :move, to: :flows
    end
    module Lists
      extend Pinky::Module
      class Started < Pinky::Event
        field :entry_id, Pinky::Id
      end
      class List < Pinky::Aggregate
        field :entry_id, Pinky::Id
        field :note_id, Pinky::Id
        evolve { creates(Started) { |event| new(entry_id: event.entry_id, note_id: event.entry_id) } }
      end
      class Start < Pinky::Operation
        creates List
        emits Started
        input { field :entry_id, Pinky::Id }
        def decide(input) = [Started.new(entry_id: [input.entry_id].max_by(&:hash))]
      end
      class FindList < Pinky::Operation
        reads List
        answers :entry_id
      end
      class MoveOfList < Pinky::Flow
        part FindList
        part Entries::Move
      end
      class StartList < Pinky::Flow
        part Start
      end
      class FindNote < Pinky::Operation
        reads List
        answers :note_id
      end
      class MoveOfNote < Pinky::Flow
        part FindNote
        part Notes::Move
      end
      exposes :start_list, :move_of_list, :move_of_note
      exposes :start, :find_list, to: :flows
    end
    module Boards
      extend Pinky::Module
      class Opened < Pinky::Event
        field :tag_id, Pinky::Id
        field :entry_id, Pinky::Id
      end
      class Board < Pinky::Aggregate
        field :tag_id, Pinky::Id
        field :entry_id, Pinky::Id
        evolve { creates(Opened) { |event| new(tag_id: event.tag_id, entry_id: event.entry_id) } }
      end
      class Open < Pinky::Operation
        creates Board
        emits Opened
        input { field :tag_id, Pinky::Id; field :entry_id, Pinky::Id }
        def decide(input) = [Opened.new(tag_id: input.tag_id, entry_id: input.entry_id)]
      end
      class FindTag < Pinky::Operation
        reads Board
        answers :tag_id
      end
      class FindEntry < Pinky::Operation
        reads Board
        answers :entry_id
      end
      class OpenWithList < Pinky::Flow
        part Open
        part Lists::Start
      end
      class MoveOfTag < Pinky::Flow
        part FindTag
        part Tags::Move
      end
      class MoveOfEntry < Pinky::Flow
        part FindEntry
        part Entries::Move
      end
      class MoveOfListEntry < Pinky::Flow
        part Lists::FindList
        part Entries::Move
      end
      exposes :open_with_list, :move_of_tag, :move_of_entry, :move_of_list_entry
    end
  RUBY

  def test_a_borrowed_id_that_fewer_ids_leave_out
    real_java
    boards = exports("Lists::List", "Boards::Board", source: BOARDS, per_kind: 2)

    assert_includes boards.untried, "  Entries_EntryIds: 1"
    # The values that the flows take inside their bodies count too (#498), so these ids are left out, and named.
    assert_equal %w[lists_list_id_1 entries_entry_id_1], tried(boards, "Lists_List_entry_id")
    assert_includes boards.cfg, "\\* These values aren't tried, since there would be too many calls:\n\\*   Lists_List_entry_id: board_id_1, tags_tag_id_1\n"
    left = ["Of the values in the .cfg of other modules, not every one is tried here. Left out are:",
            "  Lists_List_entry_id: notes_note_id_1", "  Lists_List_note_id: notes_note_id_1, notes_note_id_2"]
    assert_includes boards.cfg, left.map { |line| "\\* #{line}\n" }.join
    assert_nil check(boards, steps: 2)
  end

  # With one id of each kind, Lists tries one entry id too, and Boards tries it, so only the note ids are left out.
  def test_one_id_of_each_kind_leaves_out_only_the_note_ids
    real_java
    boards = exports("Lists::List", "Boards::Board", source: BOARDS)

    refute_match(/Fewer ids/, boards.cfg)
    assert_equal %w[lists_list_id_1 entries_entry_id_1 id_of_another_kind], tried(boards, "Lists_List_entry_id")
    assert_includes boards.cfg, "\\* These values aren't tried, since there would be too many calls:\n\\*   Lists_List_entry_id: board_id_1, tags_tag_id_1\n"
    assert_includes boards.cfg, "\\*   Lists_List_entry_id: notes_note_id_1\n\\*   Lists_List_note_id: notes_note_id_1\n"
    assert_nil check(boards, steps: 2)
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
