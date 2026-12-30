# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/calls"
require_relative "support/exported"

# What the app below declares, compared with support/specs/declared/Crossings.tla, which says the same. Each case plants one
# difference, in the spec or in the app. Most have a twin that says the same thing in another way.
class DeclaredTest < Minitest::Test
  include Exported

  SPEC = File.join(__dir__, "support/specs/declared/Crossings.tla")
  SAME = "its parts are the same, in the same order. Pinky can't compare a whole flow yet (#182), nor what each part is given"
  FLOWS = %w[BoardNext BoardTwice MoveOver].freeze
  APP = <<~RUBY
    module Ferries
      extend Pinky::Module
      exposes :build
      class Built < Pinky::Event; end
      class Ferry < Pinky::Aggregate
        machine(:status, refusal: :gone) { on Built, to: :new }
        evolve { creates(Built) { |_| new } }
      end
      class Build < Pinky::Operation
        creates Ferry
        emits Built
        def decide(_input) = [Built.new]
      end
    end
    module Crossings
      extend Pinky::Module
      exposes :schedule, :board, :depart, :board_twice, :move_over, :board_next
      exposes :unload, to: :flows
      class Scheduled < Pinky::Event
        field :capacity, Integer
        field :name, String
        field :ferry_id, Pinky::Id
      end
      class Boarded < Pinky::Event; field :passengers, Integer; end
      class Unloaded < Pinky::Event; field :passengers, Integer; end
      class Departed < Pinky::Event; end
      class Sailing < Pinky::Aggregate
        field :capacity, Integer, min: 1, max: 500
        field :aboard, Integer, min: 0
        field :name, String
        field :ferry_id, Pinky::Id
        machine :status, refusal: :not_boarding do
          on Scheduled, to: :boarding
          on Boarded, from: :boarding
          on Unloaded, from: :boarding
          on Departed, from: :boarding, to: :departed
        end
        evolve do
          creates(Scheduled) { |event| new(capacity: event.capacity, aboard: 0, name: event.name, ferry_id: event.ferry_id) }
          on(Boarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
          on(Unloaded) { |sailing, event| sailing.with(aboard: sailing.aboard - event.passengers) }
          on Departed
        end
      end
      class Schedule < Pinky::Operation
        creates Sailing
        emits Scheduled
        input do
          field :capacity, Integer, min: 1, max: 500
          field :name, String
          field :ferry_id, Pinky::Id
        end
        def decide(input) = [Scheduled.new(capacity: input.capacity, name: input.name, ferry_id: input.ferry_id)]
      end
      class Board < Pinky::Operation
        changes Sailing
        emits Boarded
        input { field :passengers, Integer, min: 1, max: 20 }
        requires("there is room", refusal: :full) { |sailing, input| sailing.capacity - sailing.aboard >= input.passengers }
        def decide(_sailing, input) = [Boarded.new(passengers: input.passengers)]
      end
      class Unload < Pinky::Operation
        changes Sailing
        emits Unloaded
        input { field :passengers, Integer, min: 1 }
        answers :passengers
        requires("they are aboard", refusal: :not_aboard) { |sailing, input| sailing.aboard >= input.passengers }
        def decide(_sailing, input) = [Unloaded.new(passengers: input.passengers)]
      end
      class Depart < Pinky::Operation
        changes Sailing
        emits Departed
        def decide(_sailing, _input) = [Departed.new]
      end
      class Lookup < Pinky::Operation
        reads Sailing
        answers :ferry_id
      end
      class BoardNext < Pinky::Flow
        part Lookup, sailing_id: :from_id
        part Board, sailing_id: :ferry_id
      end
      class BoardTwice < Pinky::Flow
        part Board, passengers: :first
        part Board, passengers: :second
      end
      class MoveOver < Pinky::Flow
        part Unload, sailing_id: :from_id, passengers: :moved
        part Board, passengers: :moved
      end
    end
  RUBY

  NOBODY = ["exposes :schedule, :board, ", "exposes :schedule, "].freeze
  BRANCH = /^  .. .E sailing_id .in SailingIds_given, passengers .in Board_passengers : Board\(sailing_id, passengers\)\n/
  TAKES = "\\E sailing_id \\in SailingIds_given : Depart(sailing_id)"
  LIMIT = "  IN /\\ invalid_input:: passengers \\in 1..20\n"
  CAPACITY = "  /\\ invalid_input:: capacity \\in 1..500\n"

  # What is changed in the spec, and the one row that says so: its group, its name, its status, and words of its reason.
  SPECS = {
    "a limit that is one too high" => [[[CAPACITY, CAPACITY.sub("500", "501")]], [:action, "Schedule", :open, /the code refuses 501 for capacity, and the spec allows it/]],
    "a limit that is one too low" => [[[LIMIT, LIMIT.sub("20", "19")]], [:action, "Board", :open, /the code allows 20 for passengers, and the spec doesn't/]],
    "a limit that only the code has" => [[[CAPACITY, CAPACITY.sub("\\in 1..500", ">= 1")]], [:action, "Schedule", :open, /the code refuses 501 for capacity, and the spec allows it/]],
    "a limit with a hole" => [[[LIMIT, LIMIT.sub("1..20", "(1..20) \\ {7}")]], [:action, "Board", :open, /the code allows 7 for passengers/]],
    "a limit far away" => [[[CAPACITY, CAPACITY.sub("1..500", "(1..500) \\cup {-4000}")]], [:action, "Schedule", :open, /the code refuses -4000 for capacity/]],
    "a limit in arithmetic" => [[[LIMIT, LIMIT.sub("passengers \\in 1..20", "passengers % 2 = 0 \\/ passengers \\in 1..20")]], [:action, "Board", :open, /the limits of passengers aren't compared: Pinky can't compare this for every number/]],
    "a limit that has no value" => [[[LIMIT, LIMIT.sub("passengers \\in 1..20", "passengers \\in 1..20 \\/ passengers < 1 \\div 0")]], [:action, "Board", :open, /the limits of passengers aren't compared/]],
    "a limit in a set that is no set" => [[[LIMIT, LIMIT.sub("1..20", "5")]], [:action, "Board", :open, /the limits of passengers aren't compared/]],
    "a limit of a flow" => [[["invalid_input__2:: second \\in 1..20", "invalid_input__2:: second \\in 1..21"]], [:action, "BoardTwice", :open, /the code refuses 21 for second/]],
    "a flow's limit that is missing" => [[["  IN /\\ invalid_input:: moved >= 1\n     /\\ Unload_allowed", "  IN /\\ Unload_allowed"]], [:action, "MoveOver", :open, /the code refuses 0 for moved, and the spec allows it/]],
    "a limit of what an earlier part answered" => [[["Board_allowed(before, sailing_id, passengers) ==\n  /\\ invalid_input:: sailing_id \\in SailingIds \\cup SailingIds_elsewhere\n  /\\ invalid_input__2:: passengers \\in 1..20",
                                                     "Board_allowed(before, sailing_id, passengers) ==\n  /\\ invalid_input:: sailing_id \\in SailingIds \\cup SailingIds_elsewhere\n  /\\ invalid_input__2:: passengers \\in 1..22"]],
                                                   [:action, "Board_allowed", :open, /the code refuses 21 for passengers/]],
    "no limit of what an earlier part answered" => [[["  /\\ invalid_input__2:: passengers \\in 1..20\n", ""]], [:action, "Board_allowed", :open, /the code refuses 0 for passengers, and the spec allows it/]],
    "a kind that nobody checks" => [[["  /\\ invalid_input:: sailing_id \\in SailingIds \\cup SailingIds_elsewhere\n", ""]], [:action, "Board_allowed", :open, /it takes an id that an earlier part answers, which can be of another kind/]],
    "a limit for a text" => [[["  /\\ invalid_input:: capacity \\in 1..500\n", "  /\\ invalid_input:: capacity \\in 1..500\n  /\\ invalid_input__2:: Len(name) <= 80\n"]], [:action, "Schedule", :open, /refuses some values of name as invalid_input/]],
    "an invalid_input about a record" => [[["Depart(sailing_id) ==\n", "Depart(sailing_id) ==\n  /\\ invalid_input:: sailing[sailing_id].aboard > 0\n"]], [:action, "Depart", :open, /its invalid_input isn't the limit/]],
    "a limit that doesn't always hold" => [[["Depart(sailing_id) ==\n", "Depart(sailing_id) ==\n  /\\ (TRUE \\/ (invalid_input:: sailing_id \\in DOMAIN sailing))\n"]], [:action, "Depart", :open, /its invalid_input isn't the limit/]],
    "two on one line, of which one is about a record" => [[[LIMIT, "  IN /\\ (invalid_input:: passengers \\in 1..20) /\\ (invalid_input__2:: sailing_id \\in DOMAIN sailing)\n"]], [:action, "Board", :open, /its invalid_input isn't the limit/]],
    "a missing branch" => [[[BRANCH, ""]], [:outside, "Board", :outside, /anyone can call it, it changes Crossings::Sailing, and Operations has no branch/]],
    "a code that nothing refuses with" => [[["  /\\ not_boarding:: sailing[sailing_id].status \\in {\"boarding\"}\n  /\\ sailing' = [sailing EXCEPT ![sailing_id].status", "  /\\ too_late:: sailing[sailing_id].aboard < 0\n  /\\ not_boarding:: sailing[sailing_id].status \\in {\"boarding\"}\n  /\\ sailing' = [sailing EXCEPT ![sailing_id].status"]],
                                           [:action, "Depart", :not_built, /the spec refuses with :too_late, and the code never does/]],
    "a code that is missing" => [[["  /\\ not_boarding:: sailing[sailing_id].status \\in {\"boarding\"}\n", ""]], [:outside, "Depart :not_boarding", :outside, /the code can refuse with it/]],
    "a field that nobody built" => [[["Sailing == [capacity: 1..500, ", "Sailing == [length: Nat, capacity: 1..500, "]], [:record, "Sailing", :not_built, /the spec has a field length/]],
    "a field that is missing" => [[["aboard: Nat, name: STRING", "name: STRING"]], [:outside, "Sailing.aboard", :outside, /the code has this field/]],
    "a field's limit" => [[["Sailing == [capacity: 1..500", "Sailing == [capacity: 1..501"]], [:record, "Sailing", :open, /the code refuses 501 for capacity/]],
    "a field of another type" => [[["name: STRING", "name: Int"]], [:record, "Sailing", :open, /name is a text in the code: write STRING/]],
    "a number that is a text" => [[["aboard: Nat", "aboard: STRING"]], [:record, "Sailing", :open, /the limits of aboard aren't compared: Pinky can't compare this for every number/]],
    "an id of one kind" => [[["ferry_id: AnyId, status", "ferry_id: SailingIds, status"]], [:record, "Sailing", :open, /ferry_id is an id of any kind in the code/]],
    "a status that nobody built" => [[["\"departed\"}]", "\"departed\", \"sunk\"}]"]], [:record, "Sailing", :not_built, /the spec has a status sunk/]],
    "a status that is missing" => [[["{\"boarding\", \"departed\"}]", "{\"boarding\"}]"]], [:outside, "Sailing.status departed", :outside, /the code has this status/]],
    "statuses that aren't written out" => [[["status: {\"boarding\", \"departed\"}", "status: STRING"]], [:record, "Sailing", :open, /the statuses aren't compared: every member of STRING/]],
    "a start with a record" => [[["  /\\ sailing = <<>>", "  /\\ sailing = [one \\in {1} |-> [aboard |-> 0]]"]], [:start, "Init", :open, /the code starts with no records at all/]],
    "a start that nobody can compare" => [[["  /\\ sailing = <<>>", "  /\\ sailing = <<>>\n  /\\ NotFollowed(\"a.rb:1\", TRUE)"]], [:start, "Init", :open, /it isn't compared: NotFollowed/]],
    "parts in another order" => [[["     /\\ Unload_allowed(sailing, from_id, moved)\n     /\\ Board_allowed(sailing_1, sailing_id, moved__2)", "     /\\ Board_allowed(sailing_1, sailing_id, moved__2)\n     /\\ Unload_allowed(sailing, from_id, moved)"]],
                                 [:action, "MoveOver", :open, /the code runs Unload, Board, and the spec asks Board, Unload/]],
    "a part that is missing" => [[["     /\\ Board_allowed(sailing_1, sailing_id, second)\n", ""]], [:action, "BoardTwice", :open, /the code runs Board, Board, and the spec asks Board/]],
    "a part that changes nothing" => [[["Board_after(sailing_1, sailing_id, second)", "sailing_1"]], [:action, "BoardTwice", :open, /the code changes records with Board, Board, and the spec with Board/]],
    "a part that isn't stored" => [[["sailing' = sailing_2\n\nMoveOver", "sailing' = sailing_1\n\nMoveOver"]], [:action, "BoardTwice", :open, /the code changes records with Board, Board, and the spec with Board\z/]],
    "a part that starts from the records before the other one" => [[["Board_after(sailing_1, sailing_id, second)", "Board_after(sailing, sailing_id, second)"]], [:action, "BoardTwice", :open, /and the spec with Board\z/]],
    "a part that is only read for a number" => [[["Board_after(sailing_1, sailing_id, second)", "Board_after(sailing, sailing_id, sailing_1[sailing_id].aboard)"]], [:action, "BoardTwice", :open, /and the spec with Board\z/]],
    "something asked beside the parts" => [[["     /\\ Board_allowed(sailing_1, sailing_id, second)\n", "     /\\ Board_allowed(sailing_1, sailing_id, second)\n     /\\ full:: first < second\n"]],
                                           [:action, "BoardTwice", :open, /it asks something beside its parts/]]
  }.freeze

  # The same as the right spec, said in another way.
  TWINS = {
    "a limit that its part has too" => [[LIMIT, LIMIT.sub("20", "21")]],
    "a limit in two conditions" => [[LIMIT, "  IN /\\ invalid_input:: passengers >= 1\n     /\\ invalid_input__2:: passengers <= 20\n"]],
    "a limit as a set without the rest" => [[LIMIT, LIMIT.sub("1..20", "(Nat \\ {0}) \\cap (-5..20)")]],
    "a limit with a name" => [[LIMIT, LIMIT.sub("1..20", "Groups")], ["\nBoard_allowed(", "\nMost == 20\nGroups == 1..Most\nBoard_allowed("]],
    "a limit that refuses what isn't there" => [[LIMIT, LIMIT.sub("passengers \\in 1..20", "~(passengers < 1 \\/ passengers > 20)")]],
    "a field's limits from a number" => [["aboard: Nat", "aboard: (Int \\ (-3..-1)) \\cap Nat"]],
    "every id written out" => [["ferry_id: AnyId, status", "ferry_id: OtherKinds \\cup SailingIds_elsewhere \\cup SailingIds, status"]],
    "a part that is stored without a name" => [["sailing' = sailing_2\n\nMoveOver", "sailing' = Board_after(sailing_1, sailing_id, second)\n\nMoveOver"]],
    "a part that is stored whichever way it goes" => [["sailing' = sailing_2\n\nMoveOver", "sailing' = (IF first = second THEN sailing_2 ELSE sailing_2)\n\nMoveOver"]],
    "a part that is stored through another name" => [["sailing' = sailing_2\n\nMoveOver", "sailing' = (LET stored == sailing_2 IN stored)\n\nMoveOver"]],
    "a start that a function says" => [["  /\\ sailing = <<>>", "  /\\ DOMAIN sailing = {}"]],
    "statuses in another order" => [["{\"boarding\", \"departed\"}]", "{\"departed\", \"boarding\"}]"]]
  }.freeze

  # What is changed in the app, and every row that says so.
  APPS = {
    "a call that nobody can make" => [[NOBODY], [[:action, "Board", :open, /the spec has a branch for it, and nobody can call it alone/]]],
    "a call that isn't there" => [[[":depart, ", ""], [/^  class Depart < Pinky::Operation.*?^  end\n/m, ""]], [[:action, "Depart", :not_built, /no operation or flow Depart in Crossings/]]],
    "a part that anyone can call" => [[["  exposes :unload, to: :flows\n", ""], [":schedule, :board, ", ":schedule, :board, :unload, "]], [[:outside, "Unload", :outside, /anyone can call it/]]],
    "another name for an input" => [[["field :passengers, Integer, min: 1, max: 20", "field :people, Integer, min: 1, max: 20"], ["input.passengers }\n    def decide(_sailing, input) = [Boarded.new(passengers: input.passengers)]", "input.people }\n    def decide(_sailing, input) = [Boarded.new(passengers: input.people)]"],
                                    ["part Board, passengers: :first", "part Board, people: :first"], ["part Board, passengers: :second", "part Board, people: :second"], ["part Board, passengers: :moved", "part Board, people: :moved"], ["part Board, sailing_id: :ferry_id", "part Board, sailing_id: :ferry_id, people: :passengers"]],
                                   [[:action, "Board", :not_built, /the spec takes passengers, and the code doesn't/], [:outside, "Board.people", :outside, /the code takes it, and the spec doesn't/]]]
  }.freeze

  def test_what_agrees_has_no_row_and_is_named
    found = declared

    assert_equal FLOWS.map { |name| [:action, name, :open, SAME] }.sort, rows(found).sort
    assert_equal %w[Board BoardNext BoardTwice Depart MoveOver Schedule], named(found, :exposed)
    assert_equal %w[Board BoardNext BoardTwice Depart MoveOver Schedule], named(found, :inputs)
    assert_equal %w[Board BoardNext BoardTwice Depart MoveOver Schedule], named(found, :codes)
    assert_equal %w[Board.passengers BoardNext.passengers BoardTwice.first BoardTwice.second Board_allowed.passengers Board_allowed.sailing_id MoveOver.moved Sailing.aboard Sailing.capacity Sailing.ferry_id Sailing.name Schedule.capacity Schedule.name],
                 named(found, :limits)
    assert_equal [FLOWS, ["Sailing"], ["Sailing.status"], ["Init"]], %i[parts fields statuses start].map { |what| named(found, what) }
    assert_equal 14, named(found, :types).size
    assert found.compared.all? { |one| one.line.positive? }
    # What the later parts compare is named too, and nothing that this one compares.
    assert_equal %w[Environment Fields], found.uncompared.map(&:name).sort - FLOWS - %w[Board Depart Schedule]
  end

  def test_each_difference_in_the_spec_has_its_row
    specs = variants(SPECS.transform_values(&:first))

    wrong = SPECS.filter_map do |name, (_, (group, called, status, words))|
      rows = compare(specs.fetch(name)).rows.reject { |row| row.reason.start_with?(SAME) }
      right = rows.map { |row| [row.group, row.name, row.status] }.uniq == [[group, called, status]] && rows.first.reason.match?(words)
      "#{name}: #{rows.map(&:to_h)}" unless right && (rows.first.line || (called == "Board" && status == :outside))
    end

    assert_empty wrong, wrong.join("\n")
  end

  def test_the_same_said_in_another_way_has_no_row
    variants(TWINS).each { |name, spec| assert_equal FLOWS.map { |flow| [:action, flow, :open, SAME] }.sort, rows(compare(spec)).sort, name }
  end

  def test_each_difference_in_the_app_has_its_row
    spec = right
    APPS.each do |name, (changes, expected)|
      found = rows(compare(spec, app(APP, changes))).reject { |row| row.last == SAME }
      assert_equal expected.map { |row| row.first(3) }.sort, found.map { |row| row.first(3) }.sort, name
      expected.each { |row| assert found.any? { |one| one.first(3) == row.first(3) && one.last.match?(row.last) }, [name, found].inspect }
    end
  end

  # An ASSUME hides every other value from the comparison.
  def test_an_input_of_another_type_is_no_answer
    int = "ASSUME Board_passengers \\subseteq Int"
    text = "ASSUME Schedule_name \\subseteq STRING"
    flow = "ASSUME BoardTwice_first \\subseteq Int"
    specs = variants("a number" => [[int, int.sub("Int", "STRING")]], "a text" => [[text, text.sub("STRING", "Int")]], "a flow" => [[flow, flow.sub("Int", "STRING")]],
                     "the right ones, joined" => [["#{int}\n", ""], [flow, "ASSUME BoardTwice_first \\subseteq Int /\\ Board_passengers \\subseteq Int"]])

    assert_no_answer(/\ACrossings\.tla:\d+: Board takes passengers, which is Int in the code, and its ASSUME says STRING\.$/) { compare(specs.fetch("a number")) }
    assert_no_answer(/\ACrossings\.tla:\d+: Schedule takes name, which is STRING in the code, and its ASSUME says Int\.$/) { compare(specs.fetch("a text")) }
    assert_no_answer(/\ACrossings\.tla:\d+: BoardTwice takes first, which is Int in the code, and its ASSUME says STRING\.$/) { compare(specs.fetch("a flow")) }
    assert_equal FLOWS, compare(specs.fetch("the right ones, joined")).rows.map(&:name).sort
    changed = [["field :name, String\n      field :ferry_id, Pinky::Id\n    end\n    def", "field :name, Pinky::Id\n      field :ferry_id, Pinky::Id\n    end\n    def"]]
    assert_no_answer(/Schedule takes name, which is an id in the code, and its ASSUME says STRING/) { compare(right, app(APP, changed)) }
    number = [["field :ferry_id, Pinky::Id\n    end\n    def", "field :ferry_id, Integer\n    end\n    def"]]
    assert_no_answer(/Schedule takes ferry_id, which is Int in the code, and the spec takes it from ids/) { compare(right, app(APP, number)) }
  end

  # However it is written, an ASSUME gives its type with its line, and one that gives another type is found.
  def test_the_type_is_read_through_every_form_of_an_assume
    int = "ASSUME Board_passengers \\subseteq Int\n"
    joined = "ASSUME (TRUE /\\ (Board_passengers \\subseteq TYPE /\\ 1 = 1))\n"
    named = "Sets == TRUE /\\ Board_passengers \\subseteq TYPE\nASSUME Sets\n"
    [joined, named].each do |form|
      asked = asked_of(form.sub("TYPE", "Int"), int)
      line = File.readlines(path("Crossings.tla")).index { |text| text.start_with?(form.lines.last.chomp.sub("TYPE", "Int")) } + 1

      assert_equal({ "passengers" => [["Int", line]] }, asked.find { |one| one.name == "Board" }.types, form)
      assert_no_answer(/\ACrossings\.tla:#{line}: Board takes passengers, which is Int in the code, and its ASSUME says STRING/) { compare(changed(int, form.sub("TYPE", "STRING"))) }
    end
  end

  # What is asked says nothing of a spec that connects in another way, and changes no other answer.
  def test_what_a_call_takes_is_asked_of_a_right_spec_only
    spec = right
    modules = app(APP)
    told = ->(connection) { [connection.check(@folder), connection.remarks, connection.unchecked] }
    before = told.call(TLA::Connection.new(spec, modules))
    one = TLA::Connection.new(spec, modules)
    first = one.asked(@folder)

    assert_equal before, told.call(one)
    assert_equal [first, before, first], [one.asked(@folder), told.call(one), one.asked(@folder)]
    assert_equal %w[Board BoardNext BoardTwice Depart MoveOver Schedule], first.map(&:name).sort

    wrong = TLA::Connection.new(changed("ASSUME Board_passengers \\subseteq Int\n", ""), modules)
    2.times { assert_no_answer(/Board takes passengers from a constant without an ASSUME/) { wrong.asked(@folder) } }
    assert_no_answer(/Board takes passengers from a constant without an ASSUME/) { wrong.check(@folder) }
  end

  # TLA::Contents says nothing of these. The way that the specs connect is checked first.
  def test_a_next_that_leaves_steps_out_is_no_answer
    specs = variants("filtered" => [["Next == Operations \\/ Environment", "Next == (Operations \\/ Environment) /\\ sailing' # sailing"]],
                     "narrowed" => [[TAKES, "\\E sailing_id \\in DOMAIN sailing : Depart(sailing_id)"]])

    assert_empty TLA::Contents.of(specs.fetch("filtered")).items.find { |item| item.name == "Next" }.reason.to_s
    assert_no_answer(/Next has to be Operations \\\/ Environment, and nothing else/) { compare(specs.fetch("filtered")) }
    assert_no_answer(/Depart takes sailing_id from another set than the ids that a caller can give/) { compare(specs.fetch("narrowed")) }
  end

  # The same app and spec, by what each call does. A flow isn't compared yet.
  def test_each_operation_that_can_be_called_alone_is_compared
    specs = variants("another number" => [["LET sailing_1 == Board_after(sailing, sailing_id, passengers)\n  IN /\\ invalid_input:: passengers \\in 1..20\n     /\\ Board_allowed(sailing, sailing_id, passengers)\n     /\\ sailing' = sailing_1",
                                           "LET sailing_1 == Board_after(sailing, sailing_id, passengers + 1)\n  IN /\\ invalid_input:: passengers \\in 1..20\n     /\\ Board_allowed(sailing, sailing_id, passengers)\n     /\\ sailing' = sailing_1"]],
                     "one id" => [[TAKES, "Depart(1)"]])
    calls = lambda do |spec, modules = app(APP)|
      Pinky::Internal::Prover::Solver.open { |solver| TLA::Conformance::Calls.of(spec, modules, folder: @folder, solver:) }.to_h { |row| [row.name, [row.status, row.reasons]] }
    end

    assert_equal({ "Board" => [:done, []], "Depart" => [:done, []], "Schedule" => [:done, []] }, calls.call(right))
    found = calls.call(specs.fetch("another number"))
    assert_equal %w[Board], found.select { |_, (status, _)| status == :open }.keys
    assert_match(/\Athe state after isn't the spec's/, found.fetch("Board").last.fetch(0))
    # An operation that isn't built is no row here, and the others keep theirs.
    unbuilt = app(APP, [[":depart, ", ""], [/^  class Depart < Pinky::Operation.*?^  end\n/m, ""]])
    assert_equal %w[Board Schedule], calls.call(right, unbuilt).keys.sort
    # RFC 0016: Mark(1) alone, where the code takes any id, is no answer.
    assert_no_answer(/Crossings\.tla:\d+: Pinky can't tell which call this branch of Operations is/) { calls.call(specs.fetch("one id")) }
  end

  # A name means what it does where it is written. Each of these agreed with the code, or named something that isn't so.
  def test_a_limit_is_read_with_the_names_of_its_own_place
    extended = lambda do |most|
      write("Shared.tla", "---- MODULE Shared ----\nEXTENDS Integers\nFew(n) == LET Most == #{most} IN invalid_input:: n \\in 1..Most\n====\n")
      changed("EXTENDS Integers, Sequences, TLC, Pinky\n", "EXTENDS Integers, Sequences, TLC, Pinky, Shared\n") { |text| text.sub("invalid_input:: capacity \\in 1..500", "Few(capacity)").sub("\nInit ==", "\nMost == 500\nInit ==") }
    end
    [5, 500].each do |most|
      found = compare(extended.call(most))
      refute_includes named(found, :limits), "Schedule.capacity", most
      assert found.rows.any? { |row| row.name == "Schedule" && row.reason.start_with?("the limits of capacity aren't compared") }, most
    end
  end

  def test_what_only_the_requirements_say_is_not_read_as_the_specs_own
    required = lambda do |text, from, to|
      write("CrossingsRequirements.tla", "---- MODULE CrossingsRequirements ----\nEXTENDS Integers\nVARIABLE sailing\n#{text}\n====\n")
      changed("\nInit ==", "\nINSTANCE CrossingsRequirements\nInit ==") { |spec| spec.gsub(from) { to } }
    end
    limit = required.call("Few_allowed(before, id, n) == invalid_input:: n \\in 1..500", "invalid_input:: capacity \\in 1..500", "Few_allowed(sailing, sailing_id, capacity)")
    assert_no_answer(/Pinky can't compare Schedule with the code: it uses Few_allowed of CrossingsRequirements/) { compare(limit) }

    # The spec has no set of its records then, whatever the requirements have.
    records = "Sailing == [capacity: 1..500, aboard: Nat, name: STRING, ferry_id: Nat, status: {\"boarding\", \"departed\"}]"
    found = compare(required.call(records, /^Sailing == .*\n|^Fields == .*\n/, ""))
    assert found.rows.any? { |row| row.name == "Sailing" && row.reason.start_with?("the spec has no set of its records") }
  end

  def test_a_field_that_is_not_compared_is_named_with_its_reason
    found = compare(variants("marked" => [["aboard: Nat", "aboard: NotCompared(\"counted elsewhere\", Nat)"]]).fetch("marked"))

    assert_equal ["NotCompared: counted elsewhere"], found.uncompared.select { |one| one.name == "Sailing.aboard" }.map(&:reason)
    refute_includes named(found, :limits), "Sailing.aboard"
    assert_equal FLOWS, found.rows.map(&:name).sort
  end

  private

  def right = @right ||= read(SPEC)
  def changed(from, to)
    text = File.read(SPEC).sub(from) { to }.tap { |changed| refute_equal File.read(SPEC), changed }
    read(write("Crossings.tla", block_given? ? yield(text) : text))
  end
  def asked_of(form, from) = TLA::Connection.new(changed(from, form), app(APP)).asked(@folder)
  def declared = compare(right)
  def compare(spec, modules = app(APP)) = TLA::Conformance::Declared.of(spec, modules, folder: @folder)
  def rows(found) = found.rows.map { |row| [row.group, row.name, row.status, row.reason] }
  def named(found, what) = found.compared.select { |one| one.what == what }.map(&:name).sort
  def read(file) = TLA::Reader.new(real_java, sany: TLA::SANY.new(real_java, tools: tools(real_java))).read(file)

  DEFINED = /^(\w+)(?:\([^)]*\))? ==.*?(?=\n\n|\n^\w+(?:\([^)]*\))? ==|\n====)/m

  # The spec with each of these changes, from one start of SANY: after each definition of the right spec come those that a change makes of
  # it or puts there, under a name with its number. They take the place of the right one in what was read.
  def variants(planted)
    source = File.read(SPEC)
    texts = planted.transform_values { |changes| changes.reduce(source) { |text, (from, to)| text.sub(from) { to }.tap { |changed| refute_equal text, changed, "#{from.inspect} isn't there" } } }
    right = defined(source)
    more = Hash.new { |all, name| all[name] = [] }
    texts.values.each_with_index do |text, at|
      after = nil
      made = defined(text)
      new = made.keys.select { |name| made[name] != right[name] }
      made.each do |name, written|
        # What only this change has is read by what comes after it, under the name that it has there.
        more[after || name] << new.reduce(written) { |all, one| all.gsub(/\b#{one}\b(?=\(| ==|[^\w(]|$)/) { right.key?(one) && one != name ? one : "#{one}__v#{at}" } } if new.include?(name)
        after = name if right.key?(name)
      end
    end
    text = right.reduce(source) { |all, (name, written)| more[name].empty? ? all : all.sub(written) { [written, *more[name]].join("\n") } }
    assumed = texts.values.flat_map { |one| one.scan(/^ASSUME .*$/) - source.scan(/^ASSUME .*$/) }
    file = write("Crossings.tla", text.sub(/^====$/) { [*assumed, "===="].join("\n") })
    lines = File.readlines(file, chomp: true)
    spec = read(file)
    texts.keys.each_with_index.to_h { |name, at| [name, variant(spec, texts.fetch(name), at, lines)] }
  end

  def defined(text) = text.to_enum(:scan, DEFINED).to_h { [Regexp.last_match(1), Regexp.last_match(0)] }

  def variant(spec, text, number, lines)
    found = spec.root.definitions.to_h { |one| [one.name, one] }
    definitions = defined(text).keys.map { |name| (found["#{name}__v#{number}"] || found.fetch(name)).then { |one| one.with(name:, body: plain(one.body, number)) } }
    assumptions = spec.root.assumptions.select { |one| text.include?("#{lines.fetch(one.line - 1)}\n") }
    spec.with(modules: spec.modules.merge("Crossings" => spec.root.with(definitions:, assumptions:)))
  end

  # With the names as the change wrote them.
  def plain(expression, number)
    value = expression.value.is_a?(String) ? expression.value.delete_suffix("__v#{number}") : expression.value
    expression.with(value:, parts: expression.parts.map { |part| plain(part, number) }, definitions: expression.definitions.map { |one| one.with(body: plain(one.body, number)) })
  end
end
