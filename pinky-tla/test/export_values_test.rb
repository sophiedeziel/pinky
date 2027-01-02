# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/exported"

# The numbers that are allowed and those that TLC tries, ids, what other modules do, and names (RFC 0016, #178).
class ExportValuesTest < Minitest::Test
  include Exported

  FERRY = <<~'RUBY'
    module Passes
      extend Pinky::BoundedContext
      class Issued < Pinky::Event
        field :rides, Integer
      end
      class Used < Pinky::Event
        field :rides, Integer
      end
      class Pass < Pinky::Aggregate
        field :rides, Integer
        invariant("never fewer than zero rides", refusal: :too_few) { |pass| pass.rides >= 0 }
        evolve do
          creates(Issued) { |event| new(rides: event.rides) }
          on(Used) { |pass, event| pass.with(rides: pass.rides - event.rides) }
        end
      end
      class Issue < Pinky::Operation
        creates Pass
        emits Issued
        input { field :rides, Integer, min: 1 }
        def decide(input) = [Issued.new(rides: input.rides)]
      end
      class UseRides < Pinky::Operation
        changes Pass
        emits Used
        input { field :rides, Integer, min: 1, max: 500 }
        requires("it has enough", refusal: :too_few) { |pass, input| input.rides <= pass.rides }
        def decide(_, input) = [Used.new(rides: input.rides)]
      end
      exposes :issue
      exposes :use_rides, to: :flows
    end
    module Crossings
      extend Pinky::BoundedContext
      class Scheduled < Pinky::Event
        field :capacity, Integer
      end
      class Boarded < Pinky::Event
        field :passengers, Integer
      end
      class Departed < Pinky::Event
      end
      class Sailing < Pinky::Aggregate
        field :capacity, Integer, min: 1, max: 500
        field :aboard, Integer, min: 0
        machine :status, refusal: :not_boarding do
          on Scheduled, to: :boarding
          on Boarded, from: :boarding
          on Departed, from: :boarding, to: :departed
        end
        invariant("no more aboard than it carries", refusal: :full) { |sailing| sailing.aboard <= sailing.capacity }
        evolve do
          creates(Scheduled) { |event| new(capacity: event.capacity, aboard: 0) }
          on(Boarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
          on Departed
        end
      end
      class Schedule < Pinky::Operation
        creates Sailing
        emits Scheduled
        input { field :capacity, Integer, min: 1, max: 500 }
        def decide(input) = [Scheduled.new(capacity: input.capacity)]
      end
      class Board < Pinky::Operation
        changes Sailing
        emits Boarded
        input { field :passengers, Integer, min: 1, max: 500 }
        requires("everyone has a place", refusal: :full) { |sailing, input| sailing.capacity - sailing.aboard >= input.passengers }
        def decide(_, input) = [Boarded.new(passengers: input.passengers)]
      end
      class Depart < Pinky::Operation
        changes Sailing
        emits Departed
        def decide(_, _) = [Departed.new]
      end
      class BoardTwice < Pinky::Flow
        part Board, passengers: :first
        part Board, passengers: :second
      end
      class BoardWithPass < Pinky::Flow
        part Passes::UseRides, rides: :passengers
        part Board
        ensures("everyone is aboard") { |before, after, input| after.sailing.aboard == before.sailing.aboard + input.passengers }
      end
      exposes :schedule, :depart, :board_twice, :board_with_pass
    end
  RUBY

  def ferry(...) = export("Crossings::Sailing", FERRY, ...)

  def test_the_numbers_allowed_are_in_the_action_and_those_tried_go_past_both_limits
    found = ferry

    assert_match(%r{/\\ invalid_input:: first \\in 1\.\.500\n.*/\\ invalid_input__2:: second \\in 1\.\.500$}, definition(found, "BoardTwice"))
    assert_empty [0, 1, 500, 501] - tried(found, "BoardTwice_first")
    assert_includes found.tla, "\nASSUME BoardTwice_first \\subseteq Int\n"
    assert_match(/\\E .*first \\in BoardTwice_first/m, definition(found, "Operations"))
  end

  # A limit moved by one moves the condition and the values.
  def test_a_limit_moved_by_one
    moved = ferry({ "field :capacity, Integer, min: 1, max: 500 }" => "field :capacity, Integer, min: 0, max: 499 }" })

    assert_match(/capacity \\in 0\.\.499$/, definition(moved, "Schedule"))
    assert_empty [-1, 0, 499, 500] - tried(moved, "Schedule_capacity")
    assert_checked moved
  end

  # On a ferry of five places, two groups of three: each part starts from what the one before it left.
  def test_two_parts_of_a_flow_follow_each_other
    java = real_java
    found = ferry
    small = { "Schedule_capacity" => "{5}", "BoardTwice_first" => "{2, 3}", "BoardTwice_second" => "{3}", "BoardWithPass_passengers" => "{1}" }
    full = 'Never_full == \A id \in DOMAIN sailing : sailing[id].aboard # 5'

    assert_match(/Board_allowed\(sailing_1, sailing_id, second\)/, definition(found, "BoardTwice"))
    assert_nil broken(java, found, values: small)
    assert_equal :invariant, broken(java, found, values: small, more: full, rules: %w[Never_full])
    assert_nil broken(java, found, values: small.merge("BoardTwice_first" => "{3}"), more: full.sub("# 5", "< 4"), rules: %w[Never_full], steps: 3)
  end

  def test_the_operations_of_another_module_change_any_of_its_records_at_once
    java = real_java
    found = ferry

    assert_match(/Passes_Pass: "never fewer than zero rides", proved$/, found.tla)
    assert_match(/passes_pass_ids \\in SUBSET Passes_PassIds/, definition(found, "Neighbours_change"))
    alone = "Alone == [][\\A one, other \\in DOMAIN passes_pass' : (one # other /\\ passes_pass' # passes_pass) => " \
            "(one \\in DOMAIN passes_pass /\\ passes_pass[one] = passes_pass'[one]) \\/ (other \\in DOMAIN passes_pass /\\ passes_pass[other] = passes_pass'[other])]_passes_pass"
    spec = write("spec/Crossings.tla", found.tla.sub(/^====\n\z/, "#{alone}\n====\n").sub(/(?<="level"\) <= )\d/, "2"))
    config = write("spec/Crossings.cfg", "#{found.cfg}PROPERTY Alone\n")
    assert_equal :property, TLA::TLC.new(java, tools: tools(java)).check(spec, config:, timeout: 120).broken
  end

  # Not only new ones. A flow of this module changes a pass too, and a sailing with it (#316).
  def test_the_operations_of_another_module_change_a_record_that_exists
    java = real_java
    found = ferry
    small = { "Schedule_capacity" => "{1}", "BoardTwice_first" => "{1}", "BoardTwice_second" => "{1}", "BoardWithPass_passengers" => "{1}" }
    kept = "Kept == [][sailing' # sailing \\/ \\A id \\in DOMAIN passes_pass : passes_pass'[id] = passes_pass[id]]_<<sailing, passes_pass>>"
    check = lambda do |tla|
      spec = write("spec/Crossings.tla", tla.sub(/^====\n\z/) { "#{kept}\n====\n" }.sub(/(?<="level"\) <= )\d/, "2"))
      cfg = small.reduce(found.cfg) { |all, (name, value)| all.sub(/^  #{name} (?:=|<-) .*$/, "  #{name} = #{value}") }
      TLA::TLC.new(java, tools: tools(java)).check(spec, config: write("spec/Crossings.cfg", "#{cfg}PROPERTY Kept\n"), timeout: 120).broken
    end
    assert_equal :property, check.call(found.tla)

    # `@@` keeps its left side, so with the sides swapped no pass that exists would change.
    swapped = found.tla.sub("passes_pass' = new_passes_pass @@ passes_pass", "passes_pass' = passes_pass @@ new_passes_pass")
    refute_equal found.tla, swapped
    assert_nil check.call(swapped)
  end

  def test_a_rule_of_another_module_that_is_not_proved_says_so
    loose = ferry({ "input.rides <= pass.rides" => "input.rides <= pass.rides + 1" })

    assert_match(/Passes_Pass: "never fewer than zero rides", not proved$/, loose.tla)
    assert_checked loose
  end

  # The spec of the passes has the flow with only its part, and says that it isn't whole.
  def test_half_of_a_flow
    half = export("Passes::Pass", FERRY)

    assert_match(/Only the parts that touch these records are here, of Crossings::BoardWithPass/, half.tla)
    assert_match(/Crossings::BoardWithPass has postconditions about records that this spec doesn't have/, half.tla)
    assert_match(/sailing_after\[sailing_id\]\.aboard = sailing_before\[sailing_id\]\.aboard \+ passengers/, definition(ferry, "BoardWithPass_ensures"))
    assert_match(/Crossings_BoardWithPass\(pass_id, passengers\)/, definition(half, "Environment"))
    refute_match(/BoardWithPass/, definition(half, "Operations"))
    refute_match(/sailing/, half.tla.gsub(/^\\\*.*/, ""))
    assert_nil broken(real_java, half)
  end

  # A part that is left out answers what a later one stores: any value, so a mistake that shows for one of them isn't hidden.
  def test_what_a_part_that_is_left_out_answers_is_left_open
    source = FERRY.sub("  class BoardWithPass", <<~'RUBY'.gsub(/^/, "  ").concat("  class BoardWithPass"))
      class HowMany < Pinky::Operation
        reads Sailing
        answers :aboard
      end
      class UseForAll < Pinky::Flow
        part HowMany
        part Board, passengers: :more
        part Passes::UseRides, rides: :aboard
      end
    RUBY
    half = export("Passes::Pass", source.sub("exposes :schedule,", "exposes :schedule, :use_for_all,"))

    assert_match(/\\E aboard \\in Crossings_UseForAll_aboard :/, definition(half, "Crossings_UseForAll"))
    assert_match(/invalid_input:: rides \\in 1\.\.500$/, definition(half, "UseRides_allowed"))
    assert_empty [0, 1, 2] - tried(half, "Crossings_UseForAll_aboard")
    assert_nil broken(real_java, half)
  end

  def test_ids_are_apart_and_an_operation_that_creates_takes_a_new_one
    found = ferry

    assert_includes found.tla, "ASSUME SailingIds \\cap (SailingIds_elsewhere \\cup Passes_PassIds \\cup Passes_PassIds_elsewhere) = {}"
    assert_match(/\\E sailing_id \\in SailingIds \\ DOMAIN sailing, capacity \\in Schedule_capacity : Schedule\(/, definition(found, "Operations"))
    assert_match(/\\E sailing_id \\in SailingIds_given : Depart\(sailing_id\)/, definition(found, "Operations"))
    # With an id in two of them, TLC checks nothing.
    java = real_java
    assert_no_answer(/is false/) { broken(java, found, values: { "SailingIds_elsewhere" => "{sailing_id_1}" }) }
  end

  # TLC stops at a number above 32 bits.
  def test_a_large_limit_is_a_definition_and_the_cfg_has_a_small_one
    most = (2**53) - 1
    large = ferry({ "field :aboard, Integer, min: 0" => "field :aboard, Integer, min: #{-most}, max: #{most}" })

    assert_includes large.tla, "\nLimit_#{most} == 8388607 * 1073741824 + 1073741823\n"
    assert_equal most, (8_388_607 * 1_073_741_824) + 1_073_741_823
    assert_match(/aboard: \(?Limit_minus_#{most}\)?\.\.Limit_#{most}/, definition(large, "Sailing"))
    assert_match(/^  Limit_#{most} = \d+$/, large.cfg)
    assert_nil broken(real_java, large, steps: 3)
  end

  # Nine inputs with values past each limit would be far too many calls. What is left out is said.
  def test_with_too_many_calls_some_values_are_left_out_and_named
    inputs = (1..8).map { |at| "field :n#{at}, Integer, min: 1, max: 9" }.join("; ")
    many = ferry({ "input { field :capacity, Integer, min: 1, max: 500 }" => "input { field :capacity, Integer, min: 1, max: 500; #{inputs} }" })
    calls = (1..8).map { |at| tried(many, "Schedule_n#{at}").size }.reduce(tried(many, "Schedule_capacity").size * 3, :*)

    assert_operator calls, :<=, TLA::Export::Config::MOST
    assert_match(/^\s+Schedule_n1: .*(?:above 9|below 1)/, many.untried.join("\n"))
    many.untried.each { |line| assert_includes many.cfg, "\\* #{line}\n" }
    # The limit itself is still in the action.
    assert_match(/n1 \\in 1\.\.9$/, definition(many, "Schedule"))
    assert_empty ferry.untried
    assert_checked many
  end

  # The ids of the other modules' records are made fewer first, so that there is room for what a guard refuses.
  def test_a_field_left_with_the_one_value_that_a_rule_asks_for_says_so
    fields = (1..6).map { |at| "field :r#{at}, Integer" }.join("; ")
    source = FERRY.sub("class Pass < Pinky::Aggregate\n    field :rides, Integer", "class Pass < Pinky::Aggregate\n    field :rides, Integer; #{fields}\n    invariant(\"r1\") { |pass| pass.r1 == 0 || pass.r1 > 5 || pass.rides >= 0 }")
                  .sub("new(rides: event.rides)", "new(rides: event.rides, #{(1..6).map { |at| "r#{at}: 0" }.join(", ")})")
    found = export("Crossings::Sailing", source)

    assert_equal [0], tried(found, "Passes_Pass_r1")
    # That says it all, so 5 and 6 aren't named beside it.
    assert_match(/^  Passes_Pass_r1: any but 0$/, found.untried.join("\n"))
    assert_checked found
  end

  # A guard of the flow's part asks it of the pass, and no rule does.
  def test_what_a_guard_asks_of_another_modules_record_is_tried_or_named
    guard = 'requires("it has enough", refusal: :too_few)'
    found = ferry({ guard => "requires(\"not that many\", refusal: :too_few) { |pass, _| pass.rides != 77 }\n    #{guard}" })
    named = found.untried.grep(/^  Passes_Pass_rides: /).join

    assert_equal !tried(found, "Passes_Pass_rides").include?(77), named.match?(/\b77\b/)
    assert_checked found
  end

  # Another module's records have fewer values, so that few of them change at once. What its rules ask about is named too.
  def test_what_is_not_tried_of_another_modules_records_is_named
    fields = (1..6).map { |at| "field :r#{at}, Integer" }.join("; ")
    source = FERRY.sub("class Pass < Pinky::Aggregate\n    field :rides, Integer", "class Pass < Pinky::Aggregate\n    field :rides, Integer; #{fields}\n    invariant(\"few\") { |pass| pass.rides <= 700 }")
                  .sub("new(rides: event.rides)", "new(rides: event.rides, #{(1..6).map { |at| "r#{at}: 1" }.join(", ")})")
    found = export("Crossings::Sailing", source)

    assert_match(/^  Passes_Pass_rides: .*\b700\b/, found.untried.join("\n"))
    # 700 is out and 1 is in, so a value on that side of the limit is tried.
    refute_match(/any but/, found.untried.join("\n"))
    # The rule allows no such record, so it isn't one that could have been tried.
    refute_match(/\b701\b/, found.untried.join("\n"))
    assert_checked found
  end

  def test_what_is_exposed_is_in_operations_and_nothing_else
    found = ferry

    assert_equal %w[BoardTwice BoardWithPass Depart Schedule], definition(found, "Operations").scan(/\b([A-Z]\w+)\(/).flatten.uniq.sort
    hidden = ferry({ "exposes :schedule, :depart," => "exposes :schedule," })
    refute_match(/^Depart/, hidden.tla)
    assert_match(/Nothing can call Crossings::Depart: not exposed/, hidden.tla)
    newly = ferry({ "exposes :schedule," => "exposes :board, :schedule," })
    assert_match(/Board\(sailing_id, passengers\)/, definition(newly, "Operations"))
    assert_checked found, hidden, newly
  end

  # Ruby rounds down, and gives what is left the sign of the divisor. TLA+ divides by a positive number only.
  def test_a_division_means_what_ruby_means
    java = real_java
    divide = "[Scheduled.new(capacity: (input.capacity - 250) / (input.capacity - 260) % -7 + 20)]"
    # In a flow, so that what it does has a definition that can be asked.
    changes = { "[Scheduled.new(capacity: input.capacity)]" => divide, "exposes :schedule, :depart," => "class Start < Pinky::Flow\n    part Schedule\n  end\n  exposes :start," }
    unguarded = ferry(changes)
    assert_match(/what Crossings::Schedule does to .*it fails there, with ZeroDivisionError/, unguarded.gaps.first.to_s)
    found = ferry({ **changes, "    def decide(input) = [Scheduled" => "    requires(\"it isn't 260\", refusal: :no) { |input| input.capacity != 260 }\n    def decide(input) = [Scheduled" }
                    .sort_by { |right, _| right.start_with?("    def") ? 0 : 1 }.to_h)
    assert_empty found.gaps
    values = [1, 249, 250, 251, 259, 261, 270, 500]
    right = values.map { |capacity| "Schedule_after(<<>>, 1, #{capacity})[1].capacity = #{((capacity - 250) / (capacity - 260) % -7) + 20}" }

    assert_match(/\\div/, definition(found, "Schedule_after"))
    assert_nil broken(java, found, values: { "Start_capacity" => "{1}" }, more: "Same == #{right.join(" /\\ ")}", rules: %w[Same], steps: 1)
    assert_equal :invariant, broken(java, found, values: { "Start_capacity" => "{1}" }, more: "Same == sailing = sailing /\\ #{right.first} + 1", rules: %w[Same], steps: 1)
    assert_checked unguarded
  end

  # `Fields` is the spec's own, and `sailing` its variable, which no parameter may be called.
  # A letter is never for the one who wrote it.
  LETTERS = <<~'RUBY'
    module Letters
      extend Pinky::BoundedContext
      class Sent < Pinky::Event
        field :from, String
        field :to, String
      end
      class Forwarded < Pinky::Event
        field :to, String
      end
      class Letter < Pinky::Aggregate
        field :from, String
        field :to, String
        invariant("nobody writes to themselves", refusal: :same) { |letter| letter.from != letter.to }
        evolve do
          creates(Sent) { |event| new(from: event.from, to: event.to) }
          on(Forwarded) { |letter, event| letter.with(to: event.to) }
        end
      end
      class SendLetter < Pinky::Operation
        creates Letter
        emits Sent
        input do
          field :from, String
          field :to, String
        end
        requires("it is for someone else", refusal: :same) { |input| input.from != input.to }
        def decide(input) = [Sent.new(from: input.from, to: input.to)]
      end
      class Forward < Pinky::Operation
        changes Letter
        emits Forwarded
        input { field :to, String }
        requires("it is for someone else", refusal: :same) { |letter, input| input.to != letter.from }
        ensures("it is for the one who was named") { |_, after, input| after.to == input.to }
        def decide(_letter, input) = [Forwarded.new(to: input.to)]
      end
      exposes :send_letter, :forward
    end
  RUBY

  def test_two_texts_that_are_compared_are_compared_in_the_spec
    java = real_java
    right = export("Letters::Letter", LETTERS)
    wrong = export("Letters::Letter", LETTERS, { "input.to != letter.from" => "input.to != letter.to" })

    assert_empty right.gaps + wrong.gaps
    assert_match(/same:: to # letter\[letter_id\]\.from$/, definition(right, "Forward"))
    assert_match(/after\[letter_id\]\.to = to$/, definition(right, "Forward_ensures"))
    assert_nil broken(java, right, steps: 3)
    assert_equal :invariant, broken(java, wrong, steps: 3)
  end

  def test_a_name_that_is_taken_gets_another_one_and_says_so
    found = ferry({ "class Depart <" => "class Fields <", "exposes :schedule, :depart" => "exposes :schedule, :fields", "field :capacity, Integer, min: 1, max: 500 }" => "field :sailing, Integer, min: 1, max: 500 }",
                    "[Scheduled.new(capacity: input.capacity)]" => "[Scheduled.new(capacity: input.sailing)]" })

    assert_match(/Crossings::Fields is called Fields__2 here/, found.tla)
    assert_match(/^Schedule\(sailing_id, sailing__2\) ==/, found.tla)
    assert_nil broken(real_java, found, steps: 3)
  end

  def test_what_can_not_be_exported_says_why
    assert_no_answer(/TLA\+ can't write the name "é"/) { ferry({ "field :aboard, Integer, min: 0" => "field :aboard, Integer, min: 0\n    field :é, Integer", "aboard: 0)" => "aboard: 0, é: 0)" }) }
    assert_no_answer(/The spec of Naturals would be Naturals\.tla/) { export("Naturals::Pass", FERRY.gsub("Passes", "Naturals")) }
  end

  # Both searches check the state that the last step within the bound leads to, and none after it.
  def test_a_mistake_at_the_last_step_is_found_by_both_searches
    java = real_java
    counter = <<~'RUBY'
      module Counters
        extend Pinky::BoundedContext
        class Started < Pinky::Event
        end
        class Raised < Pinky::Event
        end
        class Counter < Pinky::Aggregate
          field :count, Integer
          invariant("it stays below four") { |counter| counter.count < 4 }
          evolve do
            creates(Started) { |_| new(count: 0) }
            on(Raised) { |counter, _| counter.with(count: counter.count + 1) }
          end
        end
        class Start < Pinky::Operation
          creates Counter
          emits Started
          def decide(_) = [Started.new]
        end
        class RaiseIt < Pinky::Operation
          changes Counter
          emits Raised
          def decide(_, _) = [Raised.new]
        end
        exposes :start, :raise_it
      end
    RUBY

    { 4 => false, 5 => true }.each do |steps, found|
      bounds = Pinky::Internal::Search::BOUNDS.with(steps:, per_kind: 1)
      exported = export("Counters::Counter", counter, bounds:)

      assert_equal found, Pinky::Internal::Search.run(Counters, bounds:).findings.any?, steps
      assert_equal found, broken(java, exported) == :invariant, steps
    end
  end

  # A flow of Lists takes its list from what an entry answers, so a field of an entry has list ids (#282).
  ENTRIES = <<~'RUBY'
    module Entries
      extend Pinky::BoundedContext
      class Made < Pinky::Event
        field :list_id, Pinky::Id
      end
      class Entry < Pinky::Aggregate
        field :list_id, Pinky::Id
        evolve { creates(Made) { |event| new(list_id: event.list_id) } }
      end
      class MakeEntry < Pinky::Operation
        creates Entry
        emits Made
        input { field :list_id, Pinky::Id }
        def decide(input) = [Made.new(list_id: input.list_id)]
      end
      class FindEntry < Pinky::Operation
        reads Entry
        answers :list_id
      end
      exposes :make_entry
      exposes :find_entry, to: :flows
    end
    module Lists
      extend Pinky::BoundedContext
      class Started < Pinky::Event
      end
      class Checked < Pinky::Event
      end
      class List < Pinky::Aggregate
        field :checks, Integer
        evolve do
          creates(Started) { |_| new(checks: 0) }
          on(Checked) { |list, _| list.with(checks: list.checks + 1) }
        end
      end
      class Start < Pinky::Operation
        creates List
        emits Started
        def decide(_) = [Started.new]
      end
      class CheckList < Pinky::Operation
        changes List
        emits Checked
        def decide(_, _) = [Checked.new]
      end
      class UseListOfEntry < Pinky::Flow
        part Entries::FindEntry
        part CheckList
      end
      exposes :start, :use_list_of_entry
    end
  RUBY

  def test_every_id_that_is_tried_is_declared
    java = real_java
    { 1 => %w[list_id_1], 2 => %w[list_id_1 list_id_2] }.each do |per_kind, lists|
      exported = export("Lists::List", ENTRIES, bounds: Pinky::Internal::Search::BOUNDS.with(per_kind:))

      assert_equal lists, tried(exported, "ListIds"), per_kind
      assert_equal [*lists, "entries_entry_id_1", "id_of_another_kind"], tried(exported, "Entries_Entry_list_id"), per_kind
      assert_nil broken(java, exported), per_kind
    end
  end

  # A list keeps the id of an entry, and an entry has ten statuses. With two ids of each kind, other modules could change too many
  # entries at once, so the spec has one entry id: Relink, which the prover can't follow, tries only ids that the .cfg declares (#404).
  LINKS = <<~'RUBY'
    module Entries
      extend Pinky::BoundedContext
      class Made < Pinky::Event
      end
      STEPS = (1..10).map { |at| const_set(:"Step#{at}", Class.new(Pinky::Event)) }
      class Entry < Pinky::Aggregate
        field :steps, Integer
        machine(:status, refusal: :done) { on Made, to: :s0; STEPS.each.with_index(1) { |step, at| on step, from: :"s#{at - 1}", to: :"s#{at}" } }
        evolve do
          creates(Made) { |_| new(steps: 0) }
          STEPS.each { |step| on(step) { |entry, _| entry.with(steps: entry.steps + 1) } }
        end
      end
      class MakeEntry < Pinky::Operation
        creates Entry
        emits Made
        def decide(_) = [Made.new]
      end
      class TakeStep < Pinky::Operation
        changes Entry
        emits Step1
        def decide(_, _) = [Step1.new]
      end
      exposes :make_entry
      exposes :take_step, to: :flows
    end
    module Lists
      extend Pinky::BoundedContext
      class Started < Pinky::Event
        field :entry_id, Pinky::Id
      end
      class Relinked < Pinky::Event
        field :entry_id, Pinky::Id
      end
      class List < Pinky::Aggregate
        field :entry_id, Pinky::Id
        evolve do
          creates(Started) { |event| new(entry_id: event.entry_id) }
          on(Relinked) { |list, event| list.with(entry_id: event.entry_id) }
        end
      end
      class Start < Pinky::Operation
        creates List
        emits Started
        input { field :entry_id, Pinky::Id }
        def decide(input) = [Started.new(entry_id: input.entry_id)]
      end
      class Relink < Pinky::Operation
        changes List
        emits Relinked
        def decide(list, _) = [Relinked.new(entry_id: list.entry_id.to_s.size > 3 ? list.entry_id : nil)]
      end
      class FindList < Pinky::Operation
        reads List
        answers :entry_id
      end
      class StepOfList < Pinky::Flow
        part FindList
        part Entries::TakeStep
      end
      exposes :start, :relink, :step_of_list
      exposes :find_list, to: :flows
    end
  RUBY

  def test_a_kind_with_fewer_ids_has_only_those_tried
    java = real_java
    exported = export("Lists::List", LINKS, bounds: Pinky::Internal::Search::BOUNDS.with(per_kind: 2))

    assert_includes exported.untried, "  Entries_EntryIds: 1"
    assert_equal %w[entries_entry_id_1], tried(exported, "Entries_EntryIds")
    assert_equal %w[list_id_1 entries_entry_id_1 id_of_another_kind], tried(exported, "List_entry_id")
    assert_nil broken(java, exported)
  end

  # With a few statuses, there are two entry ids, and both are tried.
  def test_a_kind_with_all_its_ids_has_them_all_tried
    java = real_java
    exported = export("Lists::List", LINKS, { "(1..10)" => "(1..2)" }, bounds: Pinky::Internal::Search::BOUNDS.with(per_kind: 2))

    refute_match(/Fewer ids/, exported.cfg)
    assert_equal %w[entries_entry_id_1 entries_entry_id_2], tried(exported, "Entries_EntryIds")
    assert_equal %w[list_id_1 entries_entry_id_1 entries_entry_id_2 id_of_another_kind], tried(exported, "List_entry_id")
    assert_nil broken(java, exported)
  end

  def test_the_same_app_gives_the_same_text
    first = ferry

    assert_equal first.to_h, ferry.to_h
  end
end
