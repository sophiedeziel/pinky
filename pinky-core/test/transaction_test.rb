# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

# One transaction for several operations, as a flow needs it (#21), and none inside another.
class TransactionTest < Minitest::Test
  class TicketsPrinted < Pinky::Event
    field :count, Integer
  end

  class TicketsTaken < Pinky::Event
    field :count, Integer
  end

  class Roll < Pinky::Aggregate
    field :left, Integer
    evolve do
      creates(TicketsPrinted) { |event| new(left: event.count) }
      on(TicketsTaken) { |roll, event| roll.with(left: roll.left - event.count) }
    end
  end

  class Print < Pinky::Operation
    creates Roll
    emits TicketsPrinted
    input { field :count, Integer }
    def decide(input) = [TicketsPrinted.new(count: input.count)]
  end

  class Take < Pinky::Operation
    changes Roll
    emits TicketsTaken
    input { field :count, Integer }
    requires("the roll has enough tickets", refusal: :sold_out) { |roll, input| input.count <= roll.left }
    def decide(_roll, input) = [TicketsTaken.new(count: input.count)]
  end

  def setup = @store = Pinky::Internal::MemoryStore.new

  def call(operation, **values) = Pinky::Internal.call(operation, values, store: @store)
  def print(count) = call(Print, count:).value.fetch(:roll_id)
  def history(id) = @store.transaction { |t| t.load(id) }

  # Takes tickets several times in one transaction, the way a flow runs its parts: each on the state the last one left.
  def take_all(id, *counts)
    Pinky::Internal::Current.transaction(@store) do |transaction|
      refused = nil
      counts.each do |count|
        roll = Roll.evolve.fold(transaction.load(id))
        outcome = Pinky::Internal::Transition.new(Take).run(roll, Take.input.new(count:))
        break refused = outcome if outcome.is_a?(Pinky::Internal::Refusal)

        transaction.append(id, outcome.events)
      end
      yield if block_given?
      Pinky::Internal::Answer.new(value: ({} unless refused), refusal: refused)
    end
  end

  def test_each_part_sees_the_events_of_the_parts_before_it
    id = print(10)

    assert_predicate take_all(id, 6, 4), :ok?
    assert_equal [10, 6, 4], history(id).map(&:count)
  end

  def test_a_refused_part_takes_the_earlier_ones_back
    id = print(10)

    assert_equal :sold_out, take_all(id, 6, 5).refusal.code
    assert_equal [10], history(id).map(&:count)
  end

  def test_a_violation_at_the_end_takes_every_part_back
    id = print(10)

    assert_raises(Pinky::Violation) { take_all(id, 6, 4) { raise Pinky::Violation, "ensures" } }
    assert_equal [10], history(id).map(&:count)
  end

  # The app's code is pure (RFC 0004), so a call in it is a bug. It must not wait for itself for ever.
  def test_a_call_inside_a_call_is_a_violation
    store = @store
    id = print(10)
    { "directly" => ->(&call) { call.call }, "in a thread" => ->(&call) { Thread.new(&call).tap { |t| t.report_on_exception = false }.value },
      "on another store" => ->(&call) { Pinky.from_empty(&call) } }.each do |how, run|
      nested = Class.new(Pinky::Operation) do
        changes Roll
        emits TicketsTaken
        define_method(:decide) do |_roll, _input|
          run.call { Pinky::Internal.call(Take, { roll_id: id, count: 1 }, store:) }
          []
        end
      end

      error = assert_raises(Pinky::Violation, how) { call(nested, roll_id: id) }
      assert_match(/a call was made inside another call\.\nNext: ./, error.message)
      assert_equal [10], history(id).map(&:count)
      assert_predicate call(Take, roll_id: id, count: 0), :ok?, "the next call goes ahead"
      id = print(10)
    end
  end
end
