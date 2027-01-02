# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require_relative "support/misdeclared"

# What a module says that a caller passes (RFC 0020), and whether its calls agree.
class ModuleInputsTest < Minitest::Test
  include Misdeclared

  module Passes
    extend Pinky::BoundedContext
    exposes :issue, :show_pass, :note, :passes_with
    exposes :use_rides, :see_pass, to: :flows

    class PassIssued < Pinky::Event
      field :rides, Integer
      field :holder, String
    end

    class RidesUsed < Pinky::Event
      field :rides, Integer
    end

    class Pass < Pinky::Aggregate
      field :rides_left, Integer
      field :holder, String

      evolve do
        creates(PassIssued) { |event| new(rides_left: event.rides, holder: event.holder) }
        on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
      end
    end

    class Issue < Pinky::Operation
      creates Pass
      emits PassIssued

      input do
        field :rides, Integer, min: 1, max: 100
        field :holder, String
      end

      def decide(input) = [PassIssued.new(rides: input.rides, holder: input.holder)]
    end

    class UseRides < Pinky::Operation
      changes Pass
      emits RidesUsed
      input { field :rides, Integer, min: 1 }

      def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
    end

    class ShowPass < Pinky::Operation
      reads Pass
      answers :rides_left
    end

    class SeePass < Pinky::Operation
      reads Pass
      answers :holder
    end

    # Its `about` takes an id of any aggregate.
    class Note < Pinky::Operation
      changes Pass
      emits RidesUsed
      input { field :about, Pinky::Id }

      def decide(_pass, _input) = [RidesUsed.new(rides: 0)]
    end

    class PassesWith < Pinky::Listing
      reads Pass
      answers :rides_left
      input { field :rides, Integer, max: 100 }
      where { |pass, input| pass.rides_left >= input.rides }
    end

    class VoidPass < Pinky::Operation
      reads Pass
      answers :rides_left
    end
  end

  module Crossings
    extend Pinky::BoundedContext
    exposes :schedule, :sailings, :board_with_pass, :look_twice

    class Scheduled < Pinky::Event
    end

    class Boarded < Pinky::Event
      field :pass, Pinky::Id
      field :passengers, Integer
    end

    class Sailing < Pinky::Aggregate
      field :boarded, Integer

      evolve do
        creates(Scheduled) { |_event| new(boarded: 0) }
        on(Boarded) { |sailing, event| sailing.with(boarded: sailing.boarded + event.passengers) }
      end
    end

    class Schedule < Pinky::Operation
      creates Sailing
      emits Scheduled

      def decide(_input) = [Scheduled.new]
    end

    # Its `pass` is a plain id, so only another part can say that it is a pass's.
    class Board < Pinky::Operation
      changes Sailing
      emits Boarded

      input do
        field :pass, Pinky::Id
        field :passengers, Integer, min: 1
      end

      def decide(_sailing, input) = [Boarded.new(pass: input.pass, passengers: input.passengers)]
    end

    class Sailings < Pinky::Listing
      reads Sailing
      answers :boarded
    end

    # The plain id is asked for first, and the part that needs a pass comes later.
    class BoardWithPass < Pinky::Flow
      part Board, pass: :pass_id
      part Passes::UseRides, rides: :passengers
    end

    # What an earlier part answers isn't asked for.
    class LookTwice < Pinky::Flow
      part Schedule
      part Passes::SeePass, pass_id: :first_id
      part Passes::SeePass, pass_id: :second_id, holder: :second_holder
      part Board, pass: :first_id
    end
  end

  # Its first part takes a plain id and answers it, and the next part takes it from that answer.
  module Visits
    extend Pinky::BoundedContext
    exposes :visit_with_pass, :visit_and_board

    class Visited < Pinky::Event
      field :pass_id, Pinky::Id
    end

    class Visit < Pinky::Aggregate
      field :pass_id, Pinky::Id
      evolve { creates(Visited) { |event| new(pass_id: event.pass_id) } }
    end

    class Note < Pinky::Operation
      creates Visit
      emits Visited
      answers :pass_id
      input { field :pass_id, Pinky::Id }

      def decide(input) = [Visited.new(pass_id: input.pass_id)]
    end

    class Counted < Pinky::Event
      field :passengers, Integer
    end

    class Count < Pinky::Aggregate
      field :passengers, Integer
      evolve { creates(Counted) { |event| new(passengers: event.passengers) } }
    end

    class CountThem < Pinky::Operation
      creates Count
      emits Counted
      answers :passengers
      input { field :passengers, Integer }

      def decide(input) = [Counted.new(passengers: input.passengers)]
    end

    class SeatThem < Pinky::Operation
      creates Count
      emits Counted
      input { field :passengers, Integer, min: 1, max: 4 }

      def decide(input) = [Counted.new(passengers: input.passengers)]
    end

    # As with the pass's id: the limits are those of the second part, which takes the number from the first one's answer.
    class VisitAndBoard < Pinky::Flow
      part CountThem, count_id: :counted_id
      part SeatThem
    end

    class VisitWithPass < Pinky::Flow
      part Note, visit_id: :noted_id
      part Passes::SeePass
    end
  end

  PASS = { type: Pinky::Id, of: "ModuleInputsTest::Passes::Pass" }.freeze
  SAILING = { type: Pinky::Id, of: "ModuleInputsTest::Crossings::Sailing" }.freeze
  CALLS = [Passes, Crossings].flat_map { |mod| mod.exposes.map { |name| [mod, name] } }.freeze

  def test_an_operation_asks_for_its_own_id_first_unless_it_creates
    assert_equal({ rides: { type: Integer, min: 1, max: 100 }, holder: { type: String } }, Passes.inputs(:issue))
    assert_equal({ pass_id: PASS }, Passes.inputs(:show_pass))
    assert_equal [[:pass_id, PASS], [:about, { type: Pinky::Id }]], Passes.inputs(:note).to_a
    assert_equal({}, Crossings.inputs(:schedule))
  end

  def test_a_listing_asks_for_its_input
    assert_equal({ rides: { type: Integer, max: 100 } }, Passes.inputs(:passes_with))
    assert_equal({}, Crossings.inputs(:sailings))
  end

  def test_a_flow_asks_under_its_own_names
    assert_equal [[:sailing_id, SAILING], [:pass_id, PASS], [:passengers, { type: Integer, min: 1 }]], Crossings.inputs(:board_with_pass).to_a
    assert_equal [[:first_id, PASS], [:second_id, PASS], [:passengers, { type: Integer, min: 1 }]], Crossings.inputs(:look_twice).to_a
  end

  def test_what_it_answers_can_not_be_changed
    inputs = Passes.inputs(:issue)

    assert_predicate inputs, :frozen?
    assert(inputs.values.all?(&:frozen?))
    assert_predicate Crossings.inputs(:schedule), :frozen?
  end

  def test_a_call_takes_exactly_these_names
    in_each_call do |mod, name, given|
      assert_predicate mod.public_send(name, **given), :ok?, name

      given.each_key do |left_out|
        refusal = mod.public_send(name, **given.except(left_out)).refusal
        assert_equal [:invalid_input, "#{left_out} is missing"], [refusal.code, refusal.message], name
      end
      assert_match(/\Aextra is not known here/, mod.public_send(name, **given, extra: 1).refusal.message, name)
    end
  end

  # A call names the first input that doesn't fit, so giving nothing that fits from each place on shows the order.
  def test_a_call_judges_them_in_this_order
    in_each_call do |mod, name, given|
      given.keys.each_with_index do |first, at|
        wrong = given.to_h { |key, value| [key, given.keys.index(key) < at ? value : :wrong] }
        assert_match(/\A#{first} must be /, mod.public_send(name, **wrong).refusal.message, name)
      end
    end
  end

  def test_a_call_refuses_what_they_rule_out
    in_each_call do |mod, name, given|
      mod.inputs(name).each do |key, input|
        wrong = { min: input[:min]&.pred, max: input[:max]&.succ, of: (another_id(input) if input[:of]) }.compact
        wrong.each { |ruled_by, value| assert_equal :invalid_input, mod.public_send(name, **given, key => value).refusal&.code, "#{name} #{key} #{ruled_by}" }
        next unless input[:type] == Pinky::Id && !input[:of]

        assert_predicate mod.public_send(name, **given, key => Crossings.schedule.value.fetch(:sailing_id)), :ok?, "#{name} #{key}"
      end
    end
  end

  # Pinky can't know that the answer is the id that the caller gave, so `of` is left out, and the call still refuses.
  def test_an_id_that_a_part_answers_again_has_no_kind_and_may_still_be_refused
    assert_equal({ pass_id: { type: Pinky::Id } }, Visits.inputs(:visit_with_pass))

    Pinky.from_empty do
      assert_predicate Visits.visit_with_pass(pass_id: a_pass), :ok?
      refusal = Visits.visit_with_pass(pass_id: a_sailing).refusal
      assert_equal :invalid_input, refusal.code
      assert_match(/pass_id must be an id of ModuleInputsTest::Passes::Pass/, refusal.message)
    end
  end

  def test_a_number_that_a_part_answers_again_has_no_limits_and_may_still_be_refused
    assert_equal({ passengers: { type: Integer } }, Visits.inputs(:visit_and_board))

    Pinky.from_empty do
      [1, 4].each { |passengers| assert_predicate Visits.visit_and_board(passengers:), :ok? }
      { 0 => /passengers must be at least 1, got 0/, 5 => /passengers must be at most 4, got 5/ }.each do |passengers, message|
        refusal = Visits.visit_and_board(passengers:).refusal
        assert_equal :invalid_input, refusal.code
        assert_match(message, refusal.message)
      end
    end
  end

  def test_a_misspelled_name_raises_with_the_one_probably_meant
    error = assert_raises(ArgumentError) { Passes.inputs(:show_pas) }

    assert_equal "ModuleInputsTest::Passes exposes no call show_pas. Did you mean show_pass?\n" \
                 "Next: write one of the calls it exposes: issue, show_pass, note, passes_with.", error.message
    assert_match(/exposes no call "issue"\.\nNext: write one of/, assert_misdeclared { Passes.inputs("issue") }.message)
  end

  def test_a_call_exposed_to_flows_has_its_own_message
    assert_equal "ModuleInputsTest::Passes exposes use_rides to flows only, so nobody can call it alone.\n" \
                 "Next: ask for the inputs of a flow that uses it.", assert_misdeclared { Passes.inputs(:use_rides) }.message
  end

  # Neither a private call nor one exposed to flows is suggested, and a private one is said not to exist.
  def test_nothing_private_is_given_away
    said = ->(name) { assert_misdeclared { Passes.inputs(name) }.message.sub(name.name, "NAME") }

    assert_equal said[:zzzzzzzzz], said[:void_pass]
    refute_match(/void_pass|Did you mean/, said[:void_pas])
    refute_match(/use_rides|Did you mean/, said[:use_ride])
  end

  def test_a_module_that_exposes_nothing_says_so
    mod = Module.new { extend Pinky::BoundedContext }

    assert_match(/exposes no call to everyone\.\nNext: name the calls/, assert_misdeclared { mod.inputs(:board) }.message)
  end

  def test_a_call_that_is_not_declared_whole_raises_as_it_does_when_called
    mod = Module.new { extend Pinky::BoundedContext }
    mod.module_eval do
      exposes :board, :depart, :sailings
      const_set(:Board, Class.new(Pinky::Operation))
      const_set(:Depart, Class.new(Pinky::Flow))
      const_set(:Sailings, Class.new(Pinky::Listing))
    end

    mod.exposes.each do |name|
      assert_equal assert_misdeclared { mod.public_send(name) }.message, assert_misdeclared { mod.inputs(name) }.message
    end
  end

  def test_no_call_may_be_named_inputs
    [{}, { to: :flows }].each do |to|
      error = assert_misdeclared { Module.new { extend Pinky::BoundedContext }.module_eval { exposes :inputs, **to } }
      assert_match(/ inputs, which is already a method of every module\.\nNext: give the operation another name\./, error.message)
    end
  end

  private

  # Each exposed call, with a value that fits for each input that its module names.
  def in_each_call
    CALLS.each do |mod, name|
      Pinky.from_empty do
        yield mod, name, mod.inputs(name).to_h { |key, input| [key, fitting(input)] }
      end
    end
  end

  def fitting(input)
    return input[:min] || input[:max] || 0 if input[:type] == Integer
    return "Ana" if input[:type] == String

    input[:of] == SAILING[:of] ? a_sailing : a_pass
  end

  def another_id(input) = input[:of] == PASS[:of] ? a_sailing : a_pass
  def a_pass = Passes.issue(rides: 100, holder: "Ana").value.fetch(:pass_id)
  def a_sailing = Crossings.schedule.value.fetch(:sailing_id)
end
