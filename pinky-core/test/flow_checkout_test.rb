# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require_relative "support/misdeclared"

# A shop's checkout: a counter numbers each order, and a refused order leaves no gap (RFC 0006, "Identity").
class FlowCheckoutTest < Minitest::Test
  include Misdeclared

  module Shop
    extend Pinky::BoundedContext
    exposes :start_counter, :checkout, :checkout_or_break, :show_counter, :show_order

    class CounterStarted < Pinky::Event
    end

    class NumberTaken < Pinky::Event
      field :number, Integer
    end

    class OrderPlaced < Pinky::Event
      field :number, Integer
      field :items, Integer
    end

    class Counter < Pinky::Aggregate
      field :last, Integer

      evolve do
        creates(CounterStarted) { |_event| new(last: 0) }
        on(NumberTaken) { |counter, event| counter.with(last: event.number) }
      end
    end

    class Order < Pinky::Aggregate
      field :number, Integer
      field :items, Integer

      evolve do
        creates(OrderPlaced) { |event| new(number: event.number, items: event.items) }
      end
    end

    class StartCounter < Pinky::Operation
      creates Counter
      emits CounterStarted

      def decide(_input) = [CounterStarted.new]
    end

    class TakeNumber < Pinky::Operation
      changes Counter
      emits NumberTaken
      answers :number

      def decide(counter, _input) = [NumberTaken.new(number: counter.last + 1)]
    end

    class PlaceOrder < Pinky::Operation
      creates Order
      emits OrderPlaced
      input do
        field :number, Integer, min: 1
        field :items, Integer
      end

      requires("an order has at least one item", refusal: :empty_cart) { |input| input.items >= 1 }

      def decide(input) = [OrderPlaced.new(number: input.number, items: input.items)]
    end

    class ShowCounter < Pinky::Operation
      reads Counter
      answers :last
    end

    class ShowOrder < Pinky::Operation
      reads Order
      answers :number, :items
    end

    class Checkout < Pinky::Flow
      part TakeNumber
      part PlaceOrder

      ensures("the order has the number the counter gave") do |_before, after, _input|
        after.order.number == after.counter.last
      end
    end

    # The rule is wrong on purpose: every accepted checkout breaks it.
    class CheckoutOrBreak < Pinky::Flow
      part TakeNumber
      part PlaceOrder

      ensures("the counter never moves") { |before, after, _input| before.counter.last == after.counter.last }
    end
  end

  def test_a_later_part_uses_the_number_an_earlier_one_answered
    Pinky.from_empty do
      counter = Shop.start_counter.value.fetch(:counter_id)

      answers = [Shop.checkout(counter_id: counter, items: 2), Shop.checkout(counter_id: counter, items: 1)]

      assert_equal [1, 2], answers.map { |answer| answer.value.fetch(:number) }
      assert_equal %i[counter_id number order_id], answers.first.value.keys.sort
      assert_equal({ number: 2, items: 1 }, Shop.show_order(order_id: answers.last.value.fetch(:order_id)).value)
    end
  end

  def test_a_refused_order_leaves_no_gap_in_the_numbers
    Pinky.from_empty do
      counter = Shop.start_counter.value.fetch(:counter_id)
      Shop.checkout(counter_id: counter, items: 1)

      assert_equal :empty_cart, Shop.checkout(counter_id: counter, items: 0).refusal.code
      assert_equal 1, Shop.show_counter(counter_id: counter).value.fetch(:last)
      assert_equal 2, Shop.checkout(counter_id: counter, items: 3).value.fetch(:number)
    end
  end

  def test_the_number_is_answered_so_it_is_not_asked_for
    assert_equal %i[counter_id items], Shop::Checkout.plan.input.fields.map(&:name)
  end

  def test_a_broken_rule_of_the_flow_raises_and_keeps_nothing
    Pinky.from_empty do
      counter = Shop.start_counter.value.fetch(:counter_id)

      error = assert_raises(Pinky::Violation) { Shop.checkout_or_break(counter_id: counter, items: 1) }

      assert_equal Pinky::Violation, error.class, "an app never sees a class of Pinky::Internal (#107)"
      assert_match(/broke the rule "the counter never moves"\.\nNext: ./, error.message)
      assert_equal 0, Shop.show_counter(counter_id: counter).value.fetch(:last)
      assert_equal 1, Shop.checkout(counter_id: counter, items: 1).value.fetch(:number), "the next call goes ahead"
    end
  end

  def test_the_core_runs_on_a_transaction_and_names_the_part_that_refused
    store = Pinky::Internal::MemoryStore.new
    counter = Pinky::Internal.call(Shop::StartCounter, {}, store:).value.fetch(:counter_id)
    run = Pinky::Internal::FlowRun.new(Shop::Checkout)
    input = ->(items) { Shop::Checkout.plan.input.new(counter_id: counter, items:) }

    refused = nil
    Pinky::Internal::Current.transaction(store) do |transaction|
      refused = run.run(transaction, input.(0))
      Pinky::Internal::Answer.new(refusal: refused.refusal) # a refused answer keeps nothing
    end
    assert_equal [Shop::Checkout.parts.last.operation, :empty_cart], [refused.part, refused.refusal.code]

    Pinky::Internal::Current.transaction(store) do |transaction|
      accepted = run.run(transaction, input.(1))
      assert_equal [0, 1], [accepted.before.fetch(:counter).last, accepted.after.fetch(:counter).last]
      assert_equal 1, accepted.after.fetch(:order).number
      Pinky::Internal::Answer.new(value: accepted.value)
    end
  end

  # Only Current.transaction drops what earlier parts appended before a refusal, so nothing else may run a flow.
  def test_the_core_refuses_to_run_outside_current_transaction_and_keeps_nothing
    store = Pinky::Internal::MemoryStore.new
    counter = Pinky::Internal.call(Shop::StartCounter, {}, store:).value.fetch(:counter_id)
    run = Pinky::Internal::FlowRun.new(Shop::Checkout)
    input = Shop::Checkout.plan.input.new(counter_id: counter, items: 0)

    error = assert_raises(Pinky::Violation) { store.transaction { |transaction| run.run(transaction, input) } }

    assert_match(/Checkout was run outside Current\.transaction, .*\nNext: run it inside Pinky::Internal::Current\.transaction/, error.message)
    shown = Pinky::Internal.call(Shop::ShowCounter, { counter_id: counter }, store:)
    assert_equal 0, shown.value.fetch(:last), "no number was taken"
  end
end
