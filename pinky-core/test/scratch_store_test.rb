# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

# The store the search plays a state's flow steps on (#77): seeded once, it keeps nothing of any transaction.
class ScratchStoreTest < Minitest::Test
  class Counted < Pinky::Event
    field :by, Integer
  end

  class Counter < Pinky::Aggregate
    field :total, Integer
  end

  def counted(*numbers) = numbers.map { |by| Counted.new(by:) }

  def setup
    @store = Pinky::Internal::ScratchStore.new { |seeding| seeding.create(Counter, counted(1)) }
    @id = @store.seeded
  end

  def numbers = @store.transaction { |t| t.load(@id).map(&:by) }

  def test_a_transaction_sees_the_seed_and_its_own_appends
    seen = @store.transaction do |t|
      t.append(@id, counted(2))
      t.load(@id).map(&:by)
    end

    assert_equal [1, 2], seen
  end

  def test_an_ended_transaction_keeps_nothing
    @store.transaction { |t| t.append(@id, counted(2)) }

    assert_equal [1], numbers
  end

  def test_a_transaction_left_early_or_raising_keeps_nothing
    @store.transaction { |t| t.append(@id, counted(2)) && break }
    assert_raises(RuntimeError) { @store.transaction { |t| t.append(@id, counted(3)) && raise("no") } }

    assert_equal [1], numbers
  end

  def test_each_transaction_makes_the_same_ids
    made = Array.new(2) { @store.transaction { |t| [t.create(Counter, counted(4)), t.list(Counter).keys] } }

    assert_equal made.first, made.last
    refute_equal @id, made.first.first
    assert_equal [@id], @store.transaction { |t| t.list(Counter).keys }
  end

  def test_an_accepted_call_keeps_nothing
    Pinky::Internal::Current.transaction(@store) do |t|
      t.append(@id, counted(5))
      Pinky::Internal::Answer.new(value: {})
    end

    assert_equal [1], numbers
  end

  def test_the_seed_cannot_be_changed
    assert_predicate @store, :frozen?
    assert_raises(FrozenError) { @store.instance_variable_get(:@kept).fetch(Counter)[@id] = [] }
  end
end
