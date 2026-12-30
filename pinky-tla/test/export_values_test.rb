# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/exported"

# The numbers that are allowed and those that TLC tries, ids, what other modules do, and names (RFC 0016, #178).
class ExportValuesTest < Minitest::Test
  include Exported

  FERRY = <<~'RUBY'
    module Passes
      extend Pinky::Module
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
      extend Pinky::Module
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

  def tried(export, name)
    line = export.cfg[/^  #{name} = \{(.*)\}$/, 1] || export.tla[/^#{name}_tried == \{(.*)\}$/, 1] or flunk "no values for #{name}:\n#{export.cfg}"
    line.split(", ").map { |value| Integer(value, exception: false) || value }
  end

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

  # A guard whose number is on no field, and enough texts to choose from that some values are taken out (#246, found by tickoff).
  FILES = <<~'RUBY'
    module Files
      extend Pinky::Module
      class Attached < Pinky::Event
        field :name, String
        field :size, Integer
        field :type, String
      end
      class File < Pinky::Aggregate
        field :name, String
        field :size, Integer
        field :type, String
        evolve { creates(Attached) { |event| new(name: event.name, size: event.size, type: event.type) } }
      end
      class Attach < Pinky::Operation
        TYPES = %w[pdf png jpeg gif webp plain].freeze
        creates File
        emits Attached
        input { field :name, String; field :size, Integer, min: 1; field :type, String }
        requires("it has a name", refusal: :no_name) { |input| !input.name.empty? }
        requires("it is at most 10 MB", refusal: :too_big) { |input| input.size <= 10_485_760 }
        requires("its type is known", refusal: :unknown_type) { |input| TYPES.include?(input.type) }
        def decide(input) = [Attached.new(name: input.name, size: input.size, type: input.type)]
      end
      exposes :attach
    end
  RUBY

  # `extra` are inputs of two values and more, which nothing asks about.
  def files(extra, changes = {})
    fields = (1..extra).map { |at| "field :n#{at}, Integer, min: 1, max: 9; " }.join
    changes = { "input { field :name" => "input { #{fields}field :name" }.merge(changes) if extra.positive?
    export("Files::File", FILES, changes)
  end

  def test_each_guard_keeps_a_value_that_it_refuses_before_spare_ones_that_it_accepts
    some = files(5)

    assert_operator some.untried.size, :>, 0
    assert_includes tried(some, "Attach_name"), '""'
    assert_includes tried(some, "Attach_size"), 10_485_761
    assert_operator tried(some, "Attach_type") - TYPES, :!=, []
    refute_match(/refuses none/, some.cfg)
    # With what each guard refuses in the values, one that is dead shows: this one never refuses.
    never = 'Too_big_refuses == file = file /\\ \\A size \\in Attach_size : size <= 10485760'
    assert_equal :invariant, broken(real_java, some, more: never, rules: ["Too_big_refuses"], steps: 1)
    assert_checked some
  end
  TYPES = %w["pdf" "png" "jpeg" "gif" "webp" "plain"].freeze

  def test_every_value_that_a_guard_compares_with_and_is_not_tried_is_named
    [0, 5, 14].each do |extra|
      found = files(extra)
      named = found.untried.grep(/^  Attach_(?:name|size|type): /).join("\n")
      { "name" => ['""'], "size" => %w[10485760 10485761], "type" => TYPES }.each do |field, asked|
        asked.each do |value|
          tries = tried(found, "Attach_#{field}").map(&:to_s)
          said = named.match?(/^  Attach_#{field}: .*(?<![\w"])#{Regexp.escape(value)}(?![\w"])/)
          assert_equal !tries.include?(value), said, "#{value} of #{field}, with #{extra} more inputs"
        end
      end
      # Nothing asks about this one.
      refute_match(/10485759/, named)
      found.untried.each { |line| assert_includes found.cfg, "\\* #{line}\n" }
      assert_checked found
    end
  end

  # Thirteen guards of an input each: a second value for all of them would be too many calls.
  def test_a_guard_that_refuses_none_of_the_values_is_named
    guards = (1..13).map { |at| "requires(\"n#{at} is small\", refusal: :large) { |input| input.n#{at} <= 5 }" }.join("; ")
    many = files(13, { 'requires("it has a name"' => "#{guards}; requires(\"it has a name\"" })
    lines = many.untried.drop_while { |line| line != "These guards refuse none of the values that are tried:" }.drop(1)
    dead = (1..13).select { |at| tried(many, "Attach_n#{at}").all? { |value| value <= 5 } }

    refute_empty dead
    assert_equal dead.map { |at| "  Attach_n#{at}: Files::Attach: \"n#{at} is small\"" }, lines.grep(/n\d+ is small/)
    # One that the input's own limit makes dead, and one whose number no value was chosen for.
    other = files(1, { 'requires("it has a name"' => 'requires("dead", refusal: :no) { |input| input.n1 <= 20 }; requires("twice", refusal: :no) { |input| input.size * 2 <= 1_000_000 }; requires("it has a name"', "10_485_760" => "3" })
    assert_equal ['  Attach_n1: Files::Attach: "dead"', '  Attach_size: Files::Attach: "twice"'], other.untried.last(2)
    assert_checked many, other
  end

  # An order costs its units and 500 for shipping, and only the amount that it owes pays for it (#246, found by storefront).
  ORDERS = <<~'RUBY'
    module Orders
      extend Pinky::Module
      class Opened < Pinky::Event
        field :units, Integer
        field :total, Integer
      end
      class Paid < Pinky::Event
      end
      class Order < Pinky::Aggregate
        field :units, Integer
        field :total, Integer
        machine :status, refusal: :not_open do
          on Opened, to: :open
          on Paid, from: :open, to: :paid
        end
        evolve do
          creates(Opened) { |event| new(units: event.units, total: event.total) }
          on Paid
        end
      end
      class Open < Pinky::Operation
        creates Order
        emits Opened
        input { field :units, Integer, min: 3, max: 10 }
        def decide(input) = [Opened.new(units: input.units, total: input.units < 6 ? (input.units * 100) + 500 : input.units * 90)]
      end
      class Pay < Pinky::Operation
        changes Order
        emits Paid
        input { field :amount, Integer, min: 1 }
        requires("it is what the order costs", refusal: :wrong_amount) { |order, input| input.amount == order.total }
        def decide(_, _) = [Paid.new]
      end
      exposes :open, :pay
    end
  RUBY

  def test_an_amount_pays_for_an_order_that_the_values_can_open
    never_paid = 'Never_paid == \\A id \\in DOMAIN order : order[id].status # "paid"'
    found = export("Orders::Order", ORDERS)

    turned = export("Orders::Order", ORDERS, { "input.units < 6 ? (input.units * 100) + 500 : input.units * 90" => "input.units > 5 ? input.units * 90 : (input.units * 100) + 500" })
    [found, turned].each do |one|
      paying = tried(one, "Open_units").select { |units| units.between?(3, 5) }.map { |units| (units * 100) + 500 }
      refute_empty tried(one, "Pay_amount") & paying
      # The guard doesn't ask about the units.
      assert_empty tried(one, "Pay_amount") & (3..10).to_a
    end
    assert_equal :invariant, broken(real_java, found, more: never_paid, rules: ["Never_paid"], steps: 3)
    # Without that amount, no order is ever paid, and nothing shows it.
    assert_nil broken(real_java, found, more: never_paid, rules: ["Never_paid"], steps: 3, values: { "Pay_amount" => "{1, 2}" })
    # An amount that wasn't followed is no example.
    lost = export("Orders::Order", ORDERS, { "(input.units * 100) + 500" => "input.units.digits.sum" })
    assert_empty tried(lost, "Pay_amount").select { |amount| amount > 100 }
    assert_checked turned, lost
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

  # A call gets the first refusal only, so a value that both refuse says nothing of the second guard.
  def test_a_guard_keeps_a_value_that_no_other_guard_refuses
    two = 'requires("under ten", refusal: :ten) { |input| input.size < 10 }; requires("under five", refusal: :five) { |input| input.size < 5 }'
    found = files(5, { 'requires("it is at most 10 MB", refusal: :too_big) { |input| input.size <= 10_485_760 }' => two })
    sizes = tried(found, "Attach_size")

    assert_includes sizes, 10
    refute_empty sizes & (5..9).to_a
    assert_checked found
  end

  # The spec has a NotFollowed there, which lets every value through.
  def test_a_guard_that_was_not_followed_past_its_limit_refuses_nothing
    half = files(0, { "input.size <= 10_485_760" => "input.size <= 10_485_760 || input.size.digits.any?" })

    assert_equal ['  Attach_size: Files::Attach: "it is at most 10 MB"'], half.untried.last(1)
    assert_checked half
  end

  # Below ten, the answer changes between nine and ten, and not between ten and eleven.
  def test_the_two_values_between_which_the_answer_changes_are_named
    under = files(14, { "input.size <= 10_485_760" => "input.size < 10" })
    named = under.untried.grep(/^  Attach_size: /).join

    [9, 10].each { |size| assert_equal !tried(under, "Attach_size").include?(size), named.match?(/\b#{size}\b/), named }
    assert_match(/\b9\b/, named)
    refute_match(/\b11\b/, named)
    assert_checked under
  end

  # The effect asks, and no guard about the name alone, so none keeps one of them. The first guard only lets the name have a character.
  def test_a_blank_text_that_is_not_tried_is_named
    asked = "size: input.name.strip.match?(/\\A[[:space:]]*\\z/) ? 1 : input.size"
    blank = files(14, { "!input.name.empty?" => "input.name.length >= input.n1", "size: input.size" => asked })

    refute_includes tried(blank, "Attach_name"), '""'
    assert_includes blank.untried, '  Attach_name: "", " "'
    assert_checked blank
  end

  # A guard of the flow's part asks it of the pass, and no rule does.
  def test_what_a_guard_asks_of_another_modules_record_is_tried_or_named
    guard = 'requires("it has enough", refusal: :too_few)'
    found = ferry({ guard => "requires(\"not that many\", refusal: :too_few) { |pass, _| pass.rides != 77 }\n    #{guard}" })
    named = found.untried.grep(/^  Passes_Pass_rides: /).join

    assert_equal !tried(found, "Passes_Pass_rides").include?(77), named.match?(/\b77\b/)
    assert_checked found
  end

  # 280 is written small only where it is the length of a text.
  def test_a_number_that_is_a_length_too_is_tried_as_it_is
    both = files(0, { "!input.name.empty?" => "input.name.length <= 280", "10_485_760" => "280" })

    assert_empty [280, 281] - tried(both, "Attach_size")
    assert_includes both.cfg, "Limit_280 = 3"
    assert_checked both
  end

  # The .cfg has a small number in the place of 280, and the real one is named.
  def test_a_length_that_is_not_tried_is_named_by_its_real_number
    long = files(14, { "!input.name.empty?" => "input.name.length <= 280" })

    assert_includes tried(long, "Attach_name"), '"aaaa"'
    assert_match(/^  Attach_name: a text of 280 characters$/, long.untried.join("\n"))
    assert_checked long, files(0, { "!input.name.empty?" => "input.name.length <= 280" })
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
      extend Pinky::Module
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
        extend Pinky::Module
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

  def test_the_same_app_gives_the_same_text
    first = ferry

    assert_equal first.to_h, ferry.to_h
  end
end
