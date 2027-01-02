# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/promises"
require_relative "support/exported"

# Postconditions in support/specs/ensures against the app below. The spec is its own export, and then each case under the name that it takes
# the place of. It is recorded, so no test starts Java. After a change to it: RECORD=1.
class EnsuresTest < Minitest::Test
  include Exported

  SPECS = File.join(__dir__, "support/specs/ensures")
  RECORDED = "#{SPECS}/Crossings.xml.gz"
  APP = <<~RUBY
    module Passes
      extend Pinky::BoundedContext
      exposes :use_rides, to: :flows
      class Issued < Pinky::Event; field :rides, Integer; end
      class Used < Pinky::Event; field :rides, Integer; end
      class Pass < Pinky::Aggregate
        field :rides, Integer, min: 0
        invariant("a pass is for ten rides", refusal: :too_many) { |pass| pass.rides <= 10 }
        evolve do
          creates(Issued) { |event| new(rides: event.rides) }
          on(Used) { |pass, event| pass.with(rides: pass.rides - event.rides) }
        end
      end
      class UseRides < Pinky::Operation
        changes Pass
        emits Used
        input { field :rides, Integer, min: 1, max: 20 }
        requires("it has the rides", refusal: :too_few) { |pass, input| pass.rides >= input.rides }
        def decide(_pass, input) = [Used.new(rides: input.rides)]
      end
    end
    module Crossings
      extend Pinky::BoundedContext
      exposes :schedule, :board_with_pass, :depart
      class Scheduled < Pinky::Event; field :capacity, Integer; field :name, String; end
      class Boarded < Pinky::Event; field :passengers, Integer; end
      class Departed < Pinky::Event; end
      class Sailing < Pinky::Aggregate
        field :capacity, Integer, min: 1, max: 500
        field :aboard, Integer, min: 0
        field :crew, Integer, min: 0, max: 9
        field :name, String
        machine :status, refusal: :not_boarding do
          on Scheduled, to: :boarding
          on Boarded, from: :boarding
          on Departed, from: :boarding, to: :departed
        end
        invariant("nobody stands", refusal: :full) { |sailing| sailing.aboard <= sailing.capacity }
        invariant("the crew has a boat of ten", refusal: :small) { |sailing| sailing.capacity >= 10 }
        evolve do
          creates(Scheduled) { |event| new(capacity: event.capacity, aboard: 0, crew: 2, name: event.name) }
          on(Boarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
          on(Departed) { |sailing, _| sailing }
        end
      end
      class Schedule < Pinky::Operation
        creates Sailing
        emits Scheduled
        input { field :capacity, Integer, min: 10, max: 500; field :name, String }
        def decide(input) = [Scheduled.new(capacity: input.capacity, name: input.name)]
      end
      class Board < Pinky::Operation
        changes Sailing
        emits Boarded
        input { field :passengers, Integer, min: 1, max: 20 }
        requires("there is room", refusal: :full) { |sailing, input| sailing.capacity - sailing.aboard >= input.passengers }
        def decide(_sailing, input) = [Boarded.new(passengers: input.passengers)]
      end
      class Depart < Pinky::Operation
        changes Sailing
        emits Departed
        def decide(_sailing, _input) = [Departed.new]
      end
      class BoardWithPass < Pinky::Flow
        part Passes::UseRides, rides: :passengers
        part Board
      end
    end
  RUBY

  def self.recorded
    @recorded ||= RecordedJava.spec("#{SPECS}/Crossings.tla", RECORDED, ["#{SPECS}/Crossings.tla", "#{LIBRARY}/Pinky.tla"], library: LIBRARY)
  end

  # The export with these cases. `__new` ones are what a case calls.
  def spec(*cases)
    all = EnsuresTest.recorded.root.definitions
    planted = all.select { |one| cases.include?(one.name) || one.name.end_with?("__new") }
    assert_equal cases.sort, planted.map(&:name).reject { |name| name.end_with?("__new") }.sort
    definitions = [*all.take_while { |one| one.name != "Cases" }, *planted.map { |one| one.name.end_with?("__new") ? one : one.with(name: one.name[/\A.+(?=__)/]) }]
    EnsuresTest.recorded.with(modules: { "Crossings" => EnsuresTest.recorded.root.with(definitions:) })
  end

  # With `tries`, real calls from the states of a search of the app, with these bounds.
  # `tries: false` gives Tries with no search, as a check without one has (RFC 0029).
  def compare(*cases, changes: {}, tries: nil)
    modules = app(APP, changes)
    given = tries ? { tries: TLA::Conformance::Tries.new(*searched(modules, **tries)) } : {}
    given = { tries: TLA::Conformance::Tries.new(Pinky::Internal::Proof::Reached.new, nil) } if tries == false
    rows = Pinky::Internal::Prover::Solver.open { |solver| TLA::Conformance::Promises.of(spec(*cases), modules, folder: SPECS, solver:, **given) }
    rows.select { |row| row.name.end_with?("_ensures") || row.name == "Step" }.to_h { |row| [row.name, row] }
  end

  def board(name, **) = compare("Board_ensures__#{name}", **).fetch("Board_ensures")

  SAILING = ["nobody stands", "the crew has a boat of ten"].freeze

  def test_a_postcondition_that_every_accepted_call_keeps_is_done
    rows = compare("Board_ensures__right", "Schedule_ensures__right", "Depart_ensures__right", "Passes_UseRides_ensures__right")
    assert_equal %w[Board_ensures Depart_ensures Passes_UseRides_ensures Schedule_ensures], rows.keys.sort
    rows.each_value { |row| assert_equal [:done, [], [], nil], [row.status, row.reasons, row.notes, row.checks_nothing], row.name }
    assert_equal SAILING, rows.fetch("Board_ensures").rests_on.map(&:sentence)
    # A creation starts from nothing.
    assert_empty rows.fetch("Schedule_ensures").rests_on
    %w[called state_given let premise].each { |name| assert_equal [:done, [], nil], board(name).then { |row| [row.status, row.reasons, row.checks_nothing] }, name }
  end

  # RFC 0016: the action can have the same mistake, so only the postcondition shows it.
  def test_a_mistake_at_ten_that_no_tried_value_shows
    row = board("right", changes: { "[Boarded.new(passengers: input.passengers)]" => "[Boarded.new(passengers: input.passengers == 10 ? 0 : input.passengers)]" })
    assert_equal :open, row.status
    assert_match(/\Aan accepted call of Crossings::\w+ breaks it, .*input passengers 10.*in the status boarding\. No run is known to reach it\z/, row.reasons.first)
    assert_equal :untold, row.checks_nothing
  end

  def test_a_postcondition_that_an_accepted_call_breaks_is_open_with_that_call
    assert_match(/input passengers 1\b/, board("off_by_one").reasons.first)
    assert_equal :open, board("swapped").status
    rows = compare("Schedule_ensures__wrong", "Depart_ensures__wrong")
    assert_equal %i[open open], rows.values.map(&:status)
    # From nothing, so the values are a run.
    assert_match(/\Aan accepted call of Crossings::\w+ breaks it, .*input capacity 10[^.]*\z/, rows.fetch("Schedule_ensures").reasons.first)
  end

  # Boarding is right from the first status, and only from the second one does a call break it.
  def test_every_status_that_a_call_can_start_from_is_tried
    row = board("no_premise_state", changes: { "on Boarded, from: :boarding" => "on Boarded, from: :boarding\n      on Boarded, from: :departed" })
    assert_equal :open, row.status
    assert_match(/\Aan accepted call of Crossings::\w+ breaks it, .*in the status departed/, row.reasons.first)
  end

  # Such a row never reads "proved" (#172), and #183 reads the field.
  def test_a_postcondition_that_checks_nothing_says_so
    { "never_false" => :never_false, "no_premise" => :premise_never_true, "no_premise_state" => :premise_never_true, "unasked" => :premise_never_true, "untold" => :untold }.each do |name, nothing|
      row = board(name)
      assert_equal [:done, nothing, 1], [row.status, row.checks_nothing, row.notes.size], name
    end
  end

  OPEN = {
    "whole" => /it uses (after|before) as a whole/, "variable" => /something else than before\[sailing_id\] or after\[sailing_id\]/, "variable_let" => /sailing as a whole isn't/,
    "primed" => /something else than before/, "value" => /it is a value, and neither true nor false/, "id" => /it uses the id by itself/, "at_input" => /something else than before/, "input_at" => /something else than before/, "all" => /\\A inside a rule isn't/, "constant" => /the constant BoardWithPass_passengers/,
    "called_wrong" => /something else than before/, "divides" => /no value there: \\div by a number that isn't above 0/, "unwritten" => %r{still has to write NotFollowed: app/crossings\.rb:1},
    "other_way" => /it takes after, before first/, "other_names" => /it takes was, now first/, "other_input" => /the spec takes sailing_id, people, and the code takes sailing_id, passengers/,
    "fewer" => /the spec takes sailing_id, and the code takes/
  }.freeze

  def test_what_is_not_compared_is_open_with_its_reason
    OPEN.each do |name, reason|
      row = board(name)
      assert_equal [:open, :untold], [row.status, row.checks_nothing], name
      assert_match(reason, row.reasons.join("; "), name)
    end
    assert_equal [:not_built, "the code has no field lifeboats in before[sailing_id] or after[sailing_id]"], board("field").then { |row| [row.status, row.reasons.first[/.*(?= \()/]] }
    assert_equal :design_only, board("later").status
  end

  def test_before_a_creation_there_is_no_record
    row = compare("Schedule_ensures__before").fetch("Schedule_ensures")
    assert_equal :open, row.status
    assert_match(/a store that has nothing for/, row.reasons.first)
  end

  def test_a_flow_and_what_the_app_does_not_have
    rows = compare("BoardWithPass_ensures__flow", "Fly_ensures__unknown")
    assert_equal [:open, ["Pinky compares the postcondition of a flow by real calls only, and none were given"]], rows.fetch("BoardWithPass_ensures").then { |row| [row.status, row.reasons] }
    assert_equal [:not_built, ["no operation and no flow Fly in the app"]], rows.fetch("Fly_ensures").then { |row| [row.status, row.reasons] }
  end

  def test_an_operation_that_no_call_gets_through_shows_nothing
    row = board("right", changes: { "sailing.capacity - sailing.aboard >= input.passengers }" => "sailing.capacity < 10 }" })
    assert_equal [:open, ["no call got through, so nothing was compared"]], [row.status, row.reasons]
  end

  # What the code gets wrong by itself isn't hidden.
  def test_an_operation_that_fails_is_open
    row = board("right", changes: { "[Boarded.new(passengers: input.passengers)]" => "input.passengers == 7 ? [] + nil : [Boarded.new(passengers: input.passengers)]" })
    assert_equal :open, row.status
    assert_match(/Pinky can't follow it: Ruby raises a TypeError.*crossings\.rb:/, row.reasons.join)
  end

  UNREADABLE = {
    "number" => /the spec has no value there: .*where TLA\+ needs TRUE or FALSE/, "text" => /the spec has no value there: .*where TLA\+ needs TRUE or FALSE/,
    "inside" => /the spec has no value there: .*where TLA\+ needs TRUE or FALSE/, "mixed" => /the spec has no value there/, "divides" => /the spec has no value there: \\div/,
    "no_arm" => /a CASE of which no arm holds/, "sets" => /Pinky can't follow it/
  }.freeze

  # A row without what the walk cost, which is shared. Each comparison loads the app again, so its rules are told by their sentences.
  def whole(row) = row.with(paths: 0, rests_on: row.rests_on.map(&:sentence))
  def alone(name) = whole(compare(name).fetch(name[/\A.+(?=__)/]))

  # Nothing goes wrong here, so what the shared walk finds is what counts. One check can split a path of the other, which then has more
  # examples of the same break.
  def test_a_postcondition_and_a_rule_about_a_step_say_together_what_they_say_alone
    %w[right off_by_one].product(%w[right broken]).each do |post, step|
      names = ["Board_ensures__#{post}", "Step__#{step}"]
      rows = compare(*names)
      together = [whole(rows.fetch("Board_ensures")), whole(rows.fetch("Step"))]
      kinds = ->(row) { row.with(reasons: row.reasons.map { |one| one.sub(/for example with .*?(?=, in the status)/, "") }.uniq) }
      assert_equal names.map { |name| kinds.call(alone(name)) }, together.map(&kinds), names.join(" and ")
    end
  end

  # chirp's, on #391: all that is asked of an operation shares a walk, and what can't be read says nothing of the rest.
  def test_a_rule_about_a_step_that_can_not_be_read_leaves_only_its_own_row_open
    right = alone("Board_ensures__right")
    wrong = alone("Board_ensures__off_by_one")
    assert_equal %i[done open], [right.status, wrong.status]
    UNREADABLE.each do |name, reason|
      rows = compare("Board_ensures__right", "Step__#{name}")
      assert_equal right, whole(rows.fetch("Board_ensures")), name
      assert_equal [:open, :untold], rows.fetch("Step").then { |row| [row.status, row.checks_nothing] }, name
      assert_match(reason, rows.fetch("Step").reasons.join("; "), name)
      assert_equal wrong, whole(compare("Board_ensures__off_by_one", "Step__#{name}").fetch("Board_ensures")), name
    end
  end

  def test_a_postcondition_that_can_not_be_read_leaves_only_its_own_row_open
    right = alone("Step__right")
    broken = alone("Step__broken")
    assert_equal [:done, nil, :open], [right.status, right.checks_nothing, broken.status]
    %w[number inside mixed divides sets].each do |name|
      rows = compare("Step__right", "Board_ensures__bad_#{name}")
      assert_equal right, whole(rows.fetch("Step")), name
      assert_equal [:open, :untold], rows.fetch("Board_ensures").then { |row| [row.status, row.checks_nothing] }, name
      assert_match(UNREADABLE.fetch(name), rows.fetch("Board_ensures").reasons.join("; "), name)
      assert_equal broken, whole(compare("Step__broken", "Board_ensures__bad_#{name}").fetch("Step")), name
    end
  end

  # The operation is followed once, and what it leaves is made again for each check. What can't be made again leaves the row open.
  def test_what_an_operation_stores_in_a_way_that_can_not_be_made_again_is_open
    stores = ->(value) { { "aboard: sailing.aboard + event.passengers" => "aboard: #{value}" } }
    row = board("premise", changes: stores.call("(sailing.aboard + 600) / event.passengers"))
    assert_equal [:open, :untold], [row.status, row.checks_nothing]
    assert_match(/Pinky can't follow it: it stores a number computed with div, in a way that Pinky can't work out again, at Crossings::Board/, row.reasons.join)
    # Its twin divides by a number that the code knows.
    assert_equal [:done, []], board("never_false", changes: stores.call("(sailing.aboard + event.passengers) / 3")).then { |one| [one.status, one.reasons] }
  end

  # One walk serves everything that is asked of an operation, and each check says what it finds by itself.
  def test_one_walk_answers_each_check
    aboard = ->(state, step) { state.at(step.id).at("aboard") }
    grows = ->(step) { aboard.call(step.after, step) > aboard.call(step.before, step) }
    few = ->(step) { step.values.fetch(:passengers) < 20 }
    no_value = ->(step) { step.values.fetch(:passengers) != 3 || raise(TLA::Evaluator::Unevaluated.new("nothing", unit: "Crossings", line: 7)) }
    all, paths = follow(grows, few, no_value)
    assert_equal [], all[0].reasons
    assert_match(/an accepted call of Crossings::Board breaks it, .*input passengers 20/, all[1].reasons.first)
    assert_equal ["the spec has no value there: nothing, at Crossings.tla:7"], all[2].reasons
    assert_equal follow(grows).last, follow(grows, grows).last
    assert_operator paths, :>, 0

    # What Pinky can't follow in one of them says nothing of the others.
    all, = follow(grows, ->(step) { step.values.fetch(:passengers).to_s.length > 5 })
    assert_equal [], all[0].reasons
    assert_match(/Pinky can't follow it/, all[1].reasons.first)
  end

  # Whatever a check raises, and whatever Z3 leaves open because of it, the others say what they do alone.
  def test_what_goes_wrong_in_one_check_says_nothing_of_the_others
    aboard = ->(state, step) { state.at(step.id).at("aboard") }
    grows = ->(step) { aboard.call(step.after, step) > aboard.call(step.before, step) }
    few = ->(step) { step.values.fetch(:passengers) < 20 }
    alone = [grows, few].map { |one| follow(one).first.fetch(0).reasons }
    asks = ->(step) { step.values.fetch(:passengers) }
    { "an error of its own" => ->(step) { asks.call(step) == 7 ? raise(IOError, "closed") : true }, "no error that Ruby rescues by itself" => ->(step) { asks.call(step) == 7 ? raise(NotImplementedError, "later") : true },
      "a number" => asks, "nothing" => ->(_) {}, "what Z3 leaves open" => ->(step) { asks.call(step) * 3 != 1_234_577 } }.each do |name, bad|
      all, = follow(grows, bad, few, unsettled: "1234577")
      assert_equal alone, [all[0].reasons, all[2].reasons], name
      assert all[0].seen?, name
      refute_empty all[1].reasons, name
    end
  end

  BOARDED = "[Boarded.new(passengers: input.passengers)]"
  # Two paths that leave the same state: the first is the one where this holds.
  def self.split(condition) = { BOARDED => "#{condition} ? #{BOARDED} : #{BOARDED}" }
  SPLIT = split("input.passengers > 10").freeze

  def passengers(step) = step.values.fetch(:passengers)

  # What the operation leaves is asked about once, and still on every path that leaves it.
  def test_each_path_that_leaves_the_same_state_counts
    all, = follow(->(step) { passengers(step) > 5 }, changes: SPLIT)
    assert_match(/breaks it, .*input passengers [1-5],/, all[0].reasons.fetch(0))
    # A premise that only the second path meets.
    assert_equal [:done, nil], board("premise", changes: EnsuresTest.split("input.passengers < 3")).then { |row| [row.status, row.checks_nothing] }
  end

  def test_one_example_for_each_status_and_all_that_goes_wrong
    both = SPLIT.merge("on Boarded, from: :boarding" => "on Boarded, from: :boarding\n      on Boarded, from: :departed")
    assert_equal 1, follow(->(step) { passengers(step) > 20 }, changes: SPLIT).first.fetch(0).reasons.size

    # The first path breaks it, and on the second one it has no value.
    all, = follow(->(step) { passengers(step) == 3 ? raise(TLA::Evaluator::Unevaluated.new("nothing", unit: "Crossings", line: 7)) : passengers(step) != 12 }, changes: SPLIT)
    assert_match(/breaks it, .*input passengers 12/, all[0].reasons.join)
    assert_includes all[0].reasons, "the spec has no value there: nothing, at Crossings.tla:7"

    # A break in one status says nothing of another one.
    all, = follow(->(step) { passengers(step) != (step.before.at(step.id).at("status") == "boarding" ? 12 : 3) }, changes: both)
    assert_match(/input passengers 12, in the status boarding/, all[0].reasons.join)
    assert_match(/input passengers 3, in the status departed/, all[0].reasons.join)
  end

  # Z3 is first asked about all the ways to break it at once. No answer to that doesn't rule them out.
  def test_what_z3_leaves_open_about_all_the_ways_at_once_is_asked_of_each
    all, = follow(->(step) { passengers(step) != 4 && passengers(step) * 3 != 1_234_577 }, unsettled: "1234577")
    assert_match(/The solver can't settle the question/, all[0].reasons.join)
    assert_match(/breaks it, .*input passengers 4/, all[0].reasons.join)
  end

  def test_every_check_hears_what_stops_the_operation
    all, = follow(->(_) { true }, ->(_) { true }, changes: { "aboard: sailing.aboard + event.passengers" => "aboard: (sailing.aboard + 600) / event.passengers" })
    all.each { |tally| assert_match(/it stores a number computed with div/, tally.reasons.join) }
  end

  # What a search of the app reached, and how it went.
  def searched(modules, **bounds)
    reached = Pinky::Internal::Proof::Reached.new
    [reached, Pinky::Internal::Search.run(*modules, bounds: Pinky::Internal::Search::BOUNDS.with(steps: 3, per_kind: 1, **bounds)) { |system, steps| reached.add(system, steps) }]
  end

  # The number of passengers again, in a way that the prover can't follow.
  AGAIN = "input.passengers.digits.each_with_index.sum { |digit, place| digit * (10**place) }"
  def again(said = AGAIN) = { BOARDED => "[Boarded.new(passengers: #{said})]" }
  REAL = /\A[\d,]+ of [\d,]+ calls tried, and [\d,]+ of them got through and were compared, from the states of a search: searched up to 3 steps, with 1 of each kind/

  def test_what_the_prover_can_not_follow_is_compared_by_real_calls
    names = %w[Board_ensures__right Step__right]
    alone = compare(*names, changes: again)
    alone.each_value { |row| assert_equal :open, row.status, row.name }
    assert_match(/\APinky can't follow it: /, alone.fetch("Board_ensures").reasons.first)
    found = compare(*names, changes: again, tries: {})
    assert_equal %w[Board_ensures Step], found.keys.sort
    found.each_value do |row|
      assert_equal [:searched, [], nil], [row.status, row.reasons, row.run], row.name
      assert_match(REAL, row.searched.words, row.name)
      assert_equal alone.fetch(row.name).rests_on.map(&:sentence), row.rests_on.map(&:sentence), row.name
    end
    assert_operator found.fetch("Board_ensures").searched.tried, :>, 0
    # A call that a guard refuses is tried, and isn't counted as compared (#421).
    found.each_value do |row|
      assert_operator row.searched.compared, :<, row.searched.tried, row.name
      assert_operator row.searched.compared, :>, 0, row.name
      assert_includes row.searched.words, ", and #{row.searched.compared} of them got through", row.name
    end
    assert_equal :searched, compare("Step__at_most", changes: again, tries: {}).fetch("Step").status
  end

  # The rows of a rule about the steps of two kinds add up what each compared.
  def test_what_two_kinds_compared_is_added_up
    search = searched(app(APP, {}), steps: 1).last
    one = TLA::Conformance::Steps::Searched.new(searched: TLA::Conformance::Tries::Bound.new(tried: 5, calls: 9, compared: 2, search:), reasons: [], run: nil)
    other = one.with(searched: one.searched.with(tried: 4, calls: 4, compared: 3), reasons: ["it breaks"])
    both = one + other
    assert_equal [9, 13, 5, ["it breaks"]], [both.searched.tried, both.searched.calls, both.searched.compared, both.reasons]
    none = one.with(searched: nil)
    assert_nil (none + one).searched
    assert_nil (one + none).searched
  end

  # Without a search, no real call is made: a row that needs them isn't checked, and says why. Its twin, that the prover can follow, is done
  # all the same.
  def test_without_a_search_what_the_prover_can_not_follow_is_not_checked
    [again, again("#{AGAIN} + 1")].each do |changes|
      found = compare("Board_ensures__right", "Step__right", changes:, tries: false)
      found.each_value do |row|
        assert_equal [:not_checked, nil, nil], [row.status, row.searched, row.run], row.name
        assert_match(/\APinky can't follow it: /, row.reasons.first, row.name)
        assert_equal TLA::Conformance::Tries::NOT_SEARCHED, row.reasons.last, row.name
      end
    end
    compare("Board_ensures__right", "Step__right", tries: false).each_value { |row| assert_equal :done, row.status, row.name }
  end

  # #152, with code that the prover can't follow.
  def test_a_postcondition_broken_by_one_is_caught_by_real_calls
    row = compare("Board_ensures__right", changes: again("#{AGAIN} + 1"), tries: {}).fetch("Board_ensures")
    assert_equal :open, row.status
    assert_match(/\Aan accepted call of Crossings::Board breaks it, for example with state capacity \d+, state aboard \d+, .*input passengers \d+, in the status boarding\z/, row.reasons.first)
    assert_equal %w[Crossings::Schedule Crossings::Board], row.run.steps.map { |step| step.operation.to_s }.values_at(0, -1)
    assert_match(REAL, row.searched.words)
  end

  # Only 20, the most that the input allows, takes one more passenger: more than twenty board in one step.
  def test_a_rule_about_a_step_broken_only_past_a_limit_is_caught_by_real_calls
    row = compare("Step__at_most", changes: again("#{AGAIN} == 20 ? 21 : #{AGAIN}"), tries: {}).fetch("Step")
    assert_equal :open, row.status
    assert_match(/\Aan accepted call of Crossings::Board breaks it, for example with .*input passengers 20, in the status boarding\z/, row.reasons.first)
    assert_equal "Crossings::Board", row.run.steps.last.operation.to_s
    assert_equal 20, row.run.steps.last.values.fetch(:passengers)
  end

  # A rule that the prover can't follow, of code that it can.
  def test_a_rule_that_the_prover_can_not_follow_is_searched
    row = compare("Step__sets", tries: {}).fetch("Step")
    assert_equal [:searched, []], [row.status, row.reasons]
    assert_match(/\APinky can't follow it/, compare("Step__sets").fetch("Step").reasons.first)
  end

  # What the proof settles, done or open, stays as it is, and makes no call.
  def test_a_row_that_the_proof_settles_makes_no_call
    [%w[Board_ensures__right Step__right], %w[Board_ensures__off_by_one Step__broken], %w[Board_ensures__variable Step__divides]].each do |names|
      alone = compare(*names)
      found = compare(*names, tries: {})
      assert_equal alone.transform_values { |row| whole(row) }, found.transform_values { |row| whole(row) }, names.join(" and ")
      found.each_value { |row| assert_nil row.searched, row.name }
    end
  end

  # Pinky follows the code up to 10 passengers, where it boards one too many, and not past 10.
  def test_what_the_proof_finds_stays_beside_what_it_can_not_follow
    row = compare("Board_ensures__right", changes: again("input.passengers > 10 ? #{AGAIN} : input.passengers + 1"), tries: {}).fetch("Board_ensures")
    assert_equal [:open, nil], [row.status, row.searched]
    assert_match(/No run is known to reach it/, row.reasons.join)
    # The rule has no value for a crew of 5 or more, which the module's rules allow, though no real call reaches one.
    row = compare("Step__no_arm", changes: again, tries: {}).fetch("Step")
    assert_equal [:open, nil], [row.status, row.searched]
    assert_match(/a CASE of which no arm holds/, row.reasons.join)
  end

  # Boarding is right, and departing doesn't board. Only a sailing that a step leaves as it is breaks it.
  def test_a_rule_about_a_step_is_asked_of_the_records_that_a_step_leaves
    row = compare("Step__grows", tries: {}).fetch("Step")
    assert_equal :open, row.status
    assert_equal ["a step that leaves this Sailing as it is breaks it, for example with state capacity 10, state aboard 0, state crew 2, state name \"\", in the status boarding"], row.reasons.first(1)
    assert_nil row.run
    assert_match(/\APinky can't follow it/, compare("Step__grows").fetch("Step").reasons.first)
  end

  # Two right steps of one flow can break a rule about a step together. With real calls, each call of the whole flow is one step (#182).
  # Without them, it stays open.
  def test_a_flow_that_changes_a_record_in_two_parts_is_one_step
    twice = { "  class BoardWithPass < Pinky::Flow" => "  class BoardTwice < Pinky::Flow\n    part Board\n    part Board, passengers: :others\n  end\n  class BoardWithPass < Pinky::Flow" }
    row = compare("Step__sets", changes: twice, tries: {}).fetch("Step")
    assert_equal [:searched, []], [row.status, row.reasons]
    # This search found all its states.
    assert_equal "every run within these limits: 1 of each kind and a few sample values per field. The search found all its 17 states, and from each one every call of this module was tried", row.notes.first
    row = compare("Step__sets", changes: twice).fetch("Step")
    assert_equal [:open, nil], [row.status, row.searched]
    assert_match(/BoardTwice changes a Sailing in two parts, and two right steps can break it together\. Pinky compares that by real calls only, and none were given/, row.reasons.join)
  end

  def test_no_call_that_gets_through_is_open
    found = compare("Board_ensures__right", "Step__right", changes: again, tries: { steps: 0 })
    found.each_value do |row|
      assert_equal [:open, ["none of the calls tried got through, so nothing was compared"]], [row.status, row.reasons], row.name
      assert_equal 0, row.searched.tried, row.name
    end
  end

  # A \div by 0 for a real call: two passengers board none. The search tries 1, 2, 19 and 20.
  def test_a_divisor_of_zero_for_a_real_call_is_open_with_the_values
    found = compare("Board_ensures__divides_by_boarded", changes: again("#{AGAIN} == 2 ? 0 : #{AGAIN}"), tries: {}).fetch("Board_ensures")
    assert_equal :open, found.status
    assert_match(/\Athe spec has no value there: .*\\div.*, for example with .*input passengers 2, in the status boarding\z/, found.reasons.first)
    assert_equal :searched, compare("Board_ensures__divides_by_boarded", changes: again, tries: {}).fetch("Board_ensures").status
  end

  def test_what_the_code_raises_in_a_real_call_is_open
    row = compare("Board_ensures__right", changes: again("#{AGAIN} == 19 ? raise('no') : #{AGAIN}"), tries: {}).fetch("Board_ensures")
    assert_equal [:open, ["the code raises RuntimeError: no"]], [row.status, row.reasons]
    assert_equal 19, row.run.steps.last.values.fetch(:passengers)
  end

  # A count that the code keeps between calls makes it wrong from the third one. Each call is compared by itself, and the row says no more.
  def test_code_that_keeps_a_value_between_calls_is_open
    kept = { "class Board < Pinky::Operation\n" => "class Board < Pinky::Operation\n    CALLS = [0]\n" }
    row = compare("Board_ensures__right", changes: kept.merge(again("(CALLS[0] += 1) > 2 ? #{AGAIN} + 1 : #{AGAIN}")), tries: {}).fetch("Board_ensures")
    assert_equal :open, row.status
    assert_match(/\Aan accepted call of Crossings::Board breaks it/, row.reasons.first)
  end

  # With `unsettled`, Z3 has no answer to a question that has this in it.
  def follow(*checks, unsettled: nil, changes: {})
    operation = app(APP, changes).last.const_get(:Board)
    Pinky::Internal::Prover::Solver.open do |solver|
      if unsettled
        ask = solver.method(:ask)
        solver.define_singleton_method(:ask) { |conditions, *rest| conditions.any? { |one| one.to_smt.include?(unsettled) } ? Pinky::Internal::Prover::Unsettled.new(reason: "too hard") : ask.call(conditions, *rest) }
      end
      steps = TLA::Conformance::Steps.new(EnsuresTest.recorded, solver)
      tallies = checks.map do |holds|
        tally = TLA::Conformance::Tally.new(solver, [])
        steps.ask(operation, TLA::Conformance::Steps::Check.new(tally:, holds: ->(_, step) { holds.call(step) }))
        tally
      end
      steps.follow
      [tallies, steps.paths(operation)]
    end
  end
end
