# frozen_string_literal: true

require "minitest/autorun"
require "set"
require "pinky"
require_relative "support/misdeclared"

# Listings of RFC 0008's ferry company: many sailings, from one moment, in no promised order.
class ListingTest < Minitest::Test
  include Misdeclared

  module Crossings
    extend Pinky::BoundedContext
    exposes :schedule, :board, :sailings_with_room, :all_sailings, :while_boarding

    class SailingScheduled < Pinky::Event
      field :capacity, Integer
    end

    class PassengersBoarded < Pinky::Event
      field :passengers, Integer
    end

    class Sailing < Pinky::Aggregate
      field :capacity, Integer
      field :aboard, Integer

      evolve do
        creates(SailingScheduled) { |event| new(capacity: event.capacity, aboard: 0) }
        on(PassengersBoarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
      end

      def places_left = capacity - aboard
    end

    class Schedule < Pinky::Operation
      creates Sailing
      emits SailingScheduled
      input { field :capacity, Integer, min: 1 }

      def decide(input) = [SailingScheduled.new(capacity: input.capacity)]
    end

    class Board < Pinky::Operation
      changes Sailing
      emits PassengersBoarded
      input { field :passengers, Integer, min: 1 }

      def decide(_sailing, input) = [PassengersBoarded.new(passengers: input.passengers)]
    end

    class SailingsWithRoom < Pinky::Listing
      reads Sailing
      input { field :passengers, Integer, min: 1 }
      where { |sailing, input| sailing.places_left >= input.passengers }
      answers :capacity, places_left: Integer
    end

    class AllSailings < Pinky::Listing
      reads Sailing
      answers :aboard
    end

    # Lists from inside a call, which a listing must never be.
    class WhileBoarding < Pinky::Operation
      changes Sailing
      emits PassengersBoarded

      def decide(_sailing, _input) = Crossings.all_sailings.then { [] }
    end
  end

  def schedule(capacity) = Crossings.schedule(capacity:).value.fetch(:sailing_id)
  def board(id, passengers) = Crossings.board(sailing_id: id, passengers:)

  # A listing promises no order, so rows are compared as a set.
  def rows(answer) = answer.value.to_set

  def listing(&) = Class.new(Pinky::Listing, &)
  def sailing = Crossings.const_get(:Sailing)
  def list(listing, **values) = Pinky::Internal.list(listing, values)

  def test_an_exposed_listing_is_called_by_its_name
    Pinky.from_empty do
      roomy = schedule(10)
      board(full = schedule(2), 2)

      answer = Crossings.sailings_with_room(passengers: 2)
      assert answer.ok?
      assert_equal Set[{ sailing_id: roomy, capacity: 10, places_left: 10 }], rows(answer)
      refute_includes answer.value.map { |row| row[:sailing_id] }, full
    end
  end

  def test_each_row_carries_its_id_and_only_the_fields_it_names
    Pinky.from_empty do
      ids = [schedule(3), schedule(4), schedule(5)]
      board(ids[1], 1)

      answer = Crossings.all_sailings
      assert_equal Set[*ids.zip([0, 1, 0]).map { |id, aboard| { sailing_id: id, aboard: } }], rows(answer)
      assert_equal ids.to_set, answer.value.to_set { |row| row.fetch(:sailing_id) }
    end
  end

  def test_an_empty_kind_lists_nothing
    Pinky.from_empty do
      assert_equal [], Crossings.all_sailings.value
      assert_equal [], Crossings.sailings_with_room(passengers: 1).value
    end
  end

  def test_the_rows_are_frozen
    Pinky.from_empty do
      schedule(3)
      answer = Crossings.all_sailings

      assert answer.value.frozen?
      assert answer.value.all?(&:frozen?)
    end
  end

  def test_the_input_is_judged_first
    Pinky.from_empty do
      schedule(3)
      [Crossings.sailings_with_room(passengers: 0), Crossings.sailings_with_room, Crossings.sailings_with_room(2)].each do |answer|
        refute answer.ok?
        assert_equal [:invalid_input, Pinky::Internal::Input::REFUSED_NEXT], [answer.refusal.code, answer.refusal.next]
      end
      assert_equal "passengers is missing", Crossings.sailings_with_room.refusal.message
      assert_equal "every input is given by name, such as passengers: …", Crossings.sailings_with_room(2).refusal.message
      assert_equal "this takes no input", Crossings.all_sailings(2).refusal.message
      assert_equal :invalid_input, Crossings.all_sailings(passengers: 2).refusal.code
    end
  end

  def test_where_gets_the_state_alone_without_input
    seen = []
    only = listing do
      reads Crossings.const_get(:Sailing)
      where { |sailing| seen << sailing.class; sailing.capacity > 3 }
      answers :capacity
    end

    Pinky.from_empty do
      big = schedule(5)
      schedule(2)
      assert_equal [{ sailing_id: big, capacity: 5 }], list(only).value
      assert_equal [sailing, sailing], seen
    end
  end

  def test_where_gives_true_or_false_and_nothing_else
    [nil, 0, 1, "yes", sailing].each do |result|
      vague = listing do
        reads Crossings.const_get(:Sailing)
        where { |_| result }
        answers :capacity
      end

      Pinky.from_empty do
        schedule(5)
        error = assert_raises(Pinky::Violation) { list(vague) }
        assert_match(/"the where of #{Regexp.escape(vague.inspect)}" gave #{Regexp.escape(result.inspect)}/, error.message)
        assert_match(/\nNext: end its block with a comparison, such as >= or ==, which gives true or false\.\z/,
                     error.message)
      end
    end
  end

  def test_a_computed_answer_has_the_type_it_says
    wrong = listing do
      reads Crossings.const_get(:Sailing)
      answers places_left: String
    end

    Pinky.from_empty do
      schedule(5)
      error = assert_raises(Pinky::Violation) { list(wrong) }
      assert_match(/answered wrongly: places_left must be a string, got 5\.\nNext: /, error.message)
    end
  end

  # A store around the one of the block, which counts its transactions and creates a sailing in each before the
  # listing reads, so that only the transaction itself sees it.
  def store_that_adds(capacity, opened)
    store = Pinky::Internal::Current.store
    scheduled = Crossings.const_get(:SailingScheduled).new(capacity:)
    Object.new.tap do |around|
      around.define_singleton_method(:transaction) do |&block|
        opened << true
        store.transaction { |transaction| transaction.create(Crossings.const_get(:Sailing), [scheduled]).then { block.(transaction) } }
      end
    end
  end
  
  def test_the_listing_sees_its_transaction_s_own_moment
    Pinky.from_empty do
      kept = schedule(3)
      opened = []
      answer = Pinky::Internal.list(Crossings.const_get(:SailingsWithRoom), { passengers: 5 }, store: store_that_adds(8, opened))
  
      assert_equal [8], answer.value.map { |row| row.fetch(:capacity) }
      refute_equal kept, answer.value.first.fetch(:sailing_id)
      assert_equal 1, opened.size, "one transaction"
    end
  end
  
  def test_a_listing_is_never_made_inside_a_call
    Pinky.from_empty do
      id = schedule(3)
      error = assert_raises(Pinky::Violation) { Crossings.while_boarding(sailing_id: id) }

      assert_match(/a call was made inside another call/, error.message)
    end
  end

  def test_each_store_lists_its_own
    Pinky.from_empty do
      outside = schedule(3)
      Pinky.from_empty do
        inside = schedule(4)
        assert_equal Set[{ sailing_id: inside, aboard: 0 }], rows(Crossings.all_sailings)
      end
      assert_equal Set[{ sailing_id: outside, aboard: 0 }], rows(Crossings.all_sailings)
    end
  end

  # The store keeps aggregates in the order they were made. A listing must not let that look promised.
  def test_no_order_is_made_or_implied
    Pinky.from_empty do
      ids = Array.new(5) { |i| schedule(i + 1) }
      listed = Crossings.all_sailings.value.map { |row| row.fetch(:sailing_id) }

      assert_equal ids.to_set, listed.to_set
    end
  end
end

# A listing that isn't declared whole raises, when it is declared or at its first call.
class ListingDeclarationTest < Minitest::Test
  include Misdeclared

  class SailingScheduled < Pinky::Event
    field :capacity, Integer
  end

  class Sailing < Pinky::Aggregate
    field :capacity, Integer
    machine(:status, refusal: :closed) { on SailingScheduled, to: :open }

    evolve { creates(SailingScheduled) { |event| new(capacity: event.capacity) } }

    def roomy? = capacity > 10
  end

  def refused(words, &)
    error = assert_misdeclared { Pinky::Internal.list(Class.new(Pinky::Listing, &), {}) }
    assert_match(words, error.message)
  end

  def test_a_listing_reads_one_kind
    refused(/doesn't say what it lists\.\nNext: add reads/) { answers :capacity }
    refused(/reads .*Sailing already\.\nNext: keep one/) { reads Sailing; reads Sailing }
    refused(/under Pinky::Aggregate, got .*SailingScheduled/) { reads SailingScheduled }
  end

  def test_a_listing_answers_as_a_read_does
    refused(/reads and answers nothing/) { reads Sailing }
    refused(/answers total, which is not a field of .*Sailing\.\nNext: .*total: Integer/) { reads Sailing; answers :total }
    refused(/answers capasity, which is not a field of .*Sailing\.\nNext: did you mean capacity\? If a method .*capasity: Integer/) do
      reads Sailing; answers :capasity
    end
    refused(/answers full, which .*Sailing has no method for/) { reads Sailing; answers full: Integer }
    refused(/two answers lines/) { reads Sailing; answers :capacity; answers :status }
    refused(/each a Symbol given once/) { reads Sailing; answers :capacity, :capacity }
    refused(/answers sailing_id, which every row has already/) { reads Sailing; answers :sailing_id }
  end

  def test_a_listing_may_answer_its_status
    shown = Class.new(Pinky::Listing) { reads Sailing; answers :status }

    assert_equal({ status: nil }, shown.answers)
    Pinky::Internal::ListingDeclaration.check(shown)
  end

  def test_where_is_one_block_given_what_there_is
    refused(/two where lines\.\nNext: join/) { reads Sailing; answers :capacity; where { true }; where { false } }
    refused(/gives 1 values to the block of where/) { reads Sailing; answers :capacity; where { |_s, _i| true } }
    refused(/gives 2 values to the block of where/) do
      reads Sailing
      input { field :most, Integer }
      answers :capacity
      where { |_s, _i, _more| true }
    end
  end

  def test_what_is_declared_is_plain_data
    listing = Class.new(Pinky::Listing) do
      reads Sailing
      input { field :most, Integer }
      where { |sailing, input| sailing.capacity <= input.most }
      answers :capacity, roomy?: Integer
    end

    assert_equal Sailing, listing.aggregate
    assert_equal :sailing_id, listing.id_name
    assert_equal [:most], listing.input.fields.map(&:name)
    assert_equal [:capacity, :roomy?], listing.answers.keys
    assert_equal Pinky::Internal::Field.declare(:roomy?, Integer), listing.answers[:roomy?]
    assert_kind_of Pinky::Internal::Where, listing.where
  end

  def test_a_listing_can_not_inherit_from_another
    parent = Class.new(Pinky::Listing)

    assert_match(/a listing can't inherit from another/, assert_misdeclared { Class.new(parent) }.message)
  end

  def test_a_listing_is_not_an_operation
    refute_operator Pinky::Listing, :<, Pinky::Operation
    refute_respond_to Pinky::Listing, :emits
    refute_respond_to Pinky::Listing, :requires
    refute_respond_to Pinky::Listing, :ensures
  end
end
