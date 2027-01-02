# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require "support/misdeclared"

class FromEmptyTest < Minitest::Test
  include Misdeclared

  module Passes
    extend Pinky::BoundedContext
    exposes :issue, :show_pass

    class PassIssued < Pinky::Event
      field :rides, Integer
    end

    class RidesUsed < Pinky::Event
      field :rides, Integer
    end

    class Pass < Pinky::Aggregate
      field :rides_left, Integer
      evolve do
        creates(PassIssued) { |event| new(rides_left: event.rides) }
        on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
      end
    end

    class Issue < Pinky::Operation
      creates Pass
      emits PassIssued
      input { field :rides, Integer }
      def decide(input) = [PassIssued.new(rides: input.rides)]
    end

    class ShowPass < Pinky::Operation
      reads Pass
      answers :rides_left
    end
  end

  def issue = Passes.issue(rides: 10).value.fetch(:pass_id)
  def exists?(id) = Passes.show_pass(pass_id: id).ok?
  def count = Pinky::Internal::Current.store.transaction { |t| t.list(Passes.const_get(:Pass)).size }

  def test_the_block_starts_empty_and_leaves_the_store_around_it_alone
    outside = issue
    before = count

    assert_equal([0, 1], Pinky.from_empty { [count, (issue; count)] })
    assert_equal before, count
    assert exists?(outside)
  end

  def test_the_store_around_it_is_back_after_an_error
    around = Pinky::Internal::Current.store
    assert_raises(RuntimeError) { Pinky.from_empty { raise "stop" } }

    assert_same around, Pinky::Internal::Current.store
  end

  # Both stores hold one pass, and each may have given it the same number.
  def test_an_id_from_outside_is_not_found_inside
    Pinky.from_empty do
      outside = issue
      Pinky.from_empty do
        inside = issue
        assert_from_another_store outside
        assert exists?(inside)
      end
    end
  end

  def test_an_id_from_inside_is_not_found_outside
    Pinky.from_empty do
      outside = issue
      inside = Pinky.from_empty { issue }
      assert_from_another_store inside
      assert exists?(outside)
    end
  end

  def assert_from_another_store(id)
    refusal = Passes.show_pass(pass_id: id).refusal
    assert_equal [:not_found, "this pass_id comes from another store"], [refusal&.code, refusal&.message]
    assert_match(/inside the same Pinky\.from_empty block/, refusal.next)
  end

  def test_blocks_nest
    Pinky.from_empty do
      outer = issue
      Pinky.from_empty { refute exists?(outer) }
      assert exists?(outer)
    end
  end

  def test_the_threads_and_fibers_it_starts_see_its_store
    Pinky.from_empty do
      id = issue
      assert Thread.new { Thread.new { exists?(id) }.value }.value
      assert Fiber.new { exists?(id) }.resume
    end
  end

  def test_a_thread_started_before_it_keeps_its_own_store
    asked, answered = Queue.new, Queue.new
    thread = Thread.new { asked.pop; answered << Pinky::Internal::Current.store }
    around = Pinky::Internal::Current.store
    Pinky.from_empty { asked << true; assert_same around, answered.pop }
    thread.join
  end

  def test_blocks_that_race_never_meet
    counts = Array.new(8) do
      Thread.new do
        Pinky.from_empty do
          5.times { issue; sleep 0.0001 }
          count
        end
      end
    end.map(&:value)

    assert_equal [5] * 8, counts
  end

  def test_it_needs_a_block
    assert_misdeclared { Pinky.from_empty }
  end
end
