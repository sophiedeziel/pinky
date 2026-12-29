# frozen_string_literal: true

require "timeout"

# What every store promises (RFC 0006, "What a store does"). A store's test class includes this and defines `new_store`,
# which gives an empty one. A store may run a transaction's block again after a conflict, so no block here changes
# anything outside its transaction.
module StorePromises
  class Counted < Pinky::Event
    field :by, Integer
  end

  class Counter < Pinky::Aggregate
    field :total, Integer
  end

  class Gauge < Pinky::Aggregate
    field :total, Integer
  end

  THREADS = 8
  TURNS = 10

  def setup = @store = new_store

  def counted(*numbers) = numbers.map { |by| Counted.new(by:) }
  def transaction(&) = @store.transaction(&)
  def create(*numbers, kind: Counter) = transaction { |t| t.create(kind, counted(*numbers)) }
  def numbers(id) = transaction { |t| t.load(id) }&.map(&:by)
  def total(transaction, id) = transaction.load(id).sum(&:by)

  # An id of this store with no aggregate, since the transaction that made it is taken back.
  def nowhere = transaction { |t| break t.create(Counter, counted(1)) }

  # Runs the block in threads that start together, several times each, and returns every result. A deadlock fails.
  def race(turns: TURNS)
    gate = Queue.new
    threads = Array.new(THREADS) { |n| Thread.new { gate.pop; Array.new(turns) { |turn| yield n, turn } } }
    gate.close
    Timeout.timeout(30) { threads.flat_map(&:value) }
  ensure
    threads.each(&:kill)
  end

  # Gives the other threads a chance to break in between a read and an append.
  def others_run = sleep(0.0001)

  # What it does

  def test_a_new_aggregate_has_the_events_it_was_created_with
    id = create(1, 2)

    assert_instance_of Pinky::Id, id
    assert_equal Counter, id.kind
    assert_equal [1, 2], numbers(id)
  end

  def test_order_is_kept
    id = create(1)
    transaction { |t| t.append(id, counted(3, 2)) }
    transaction { |t| t.append(id, counted(5)); t.append(id, counted(4)) }

    assert_equal [1, 3, 2, 5, 4], numbers(id)
  end

  def test_an_aggregate_that_does_not_exist_has_no_event_stream
    create(1)

    missing = nowhere
    assert_nil numbers(missing)
    assert_raises(KeyError) { transaction { |t| t.append(missing, counted(1)) } }
    assert_nil numbers(missing)
  end

  def test_a_list_has_every_aggregate_of_one_kind
    one, two = create(1), create(2)
    gauge = create(3, kind: Gauge)

    assert_equal({ one => counted(1), two => counted(2) }, transaction { |t| t.list(Counter) })
    assert_equal({ gauge => counted(3) }, transaction { |t| t.list(Gauge) })
    assert_empty new_store.transaction { |t| t.list(Counter) }
  end

  def test_an_event_stream_only_changes_by_appending
    given = counted(1)
    id = transaction { |t| t.create(Counter, given) }
    given.clear

    assert_raises(FrozenError) { transaction { |t| t.load(id).clear } }
    assert_raises(FrozenError) { transaction { |t| t.list(Counter).clear } }
    assert_equal [1], numbers(id)
  end

  def test_a_transaction_gives_what_its_block_gives
    assert_equal :done, transaction { |_| :done }
  end

  # 1. A transaction is whole

  def test_an_error_keeps_nothing
    id = create(1)
    [RuntimeError, Pinky::Violation].each do |error|
      assert_raises(error) { transaction { |t| change_everything(t, id); raise error } }
      assert_unchanged id
    end
  end

  def test_a_block_left_early_keeps_nothing
    id = create(1)
    assert_equal(:left, transaction { |t| change_everything(t, id); break :left })
    assert_unchanged id

    catch(:left) { transaction { |t| change_everything(t, id); throw :left } }
    assert_unchanged id
  end

  def test_a_killed_thread_keeps_nothing_and_blocks_no_one
    id = create(1)
    inside = Queue.new
    thread = Thread.new { transaction { |t| change_everything(t, id); inside << true; sleep } }
    inside.pop
    thread.kill.join

    Timeout.timeout(10) { assert_unchanged id }
  end

  def change_everything(transaction, id)
    transaction.append(id, counted(2))
    transaction.create(Counter, counted(3))
    transaction.create(Gauge, counted(4))
  end

  def assert_unchanged(id)
    assert_equal({ id => counted(1) }, transaction { |t| t.list(Counter) })
    assert_empty transaction { |t| t.list(Gauge) }
  end

  # One that is kept past its block would read what may have changed, and lose what it appends.
  def test_a_transaction_ends_with_its_block
    id = create(1)
    ended = transaction { |t| t }
    left = transaction { |t| break t }
    failed = nil
    assert_raises(RuntimeError) { transaction { |t| failed = t; raise "stop" } }

    [ended, left, failed].each do |t|
      [-> { t.load(id) }, -> { t.list(Counter) }, -> { t.made?(id) }, -> { t.append(id, counted(2)) },
       -> { t.create(Counter, counted(3)) }].each do |use|
        error = assert_raises(Pinky::Violation, &use)
        assert_match(/after its block ended\.\nNext: ./, error.message)
      end
    end
    assert_unchanged id
  end

  # 2. A transaction runs as if alone

  def test_a_transaction_sees_its_own_appends
    old = create(1)
    transaction do |t|
      t.append(old, counted(2))
      new = t.create(Counter, counted(3))
      t.append(new, counted(4))

      assert_equal [counted(1, 2), counted(3, 4)], [t.load(old), t.load(new)]
      assert_equal({ old => counted(1, 2), new => counted(3, 4) }, t.list(Counter))
    end
  end

  # Every thread changes the same aggregate. None is lost, and none is refused because of the others.
  def test_racing_for_one_aggregate_loses_nothing
    id = create(0)
    seen = race do
      transaction do |t|
        total = total(t, id)
        others_run
        t.append(id, counted(1))
        total
      end
    end

    assert_equal (0...THREADS * TURNS).to_a, seen.sort
    assert_equal THREADS * TURNS, numbers(id).sum
  end

  # Two transactions that each read both counters and change one of them must not both see room for the last one.
  def test_racing_over_two_aggregates_keeps_a_limit_on_both
    ids = [create(0), create(0)]
    race do |n, _|
      transaction do |t|
        room = ids.sum { |id| total(t, id) } < 20
        others_run
        t.append(ids[n % 2], counted(1)) if room
      end
    end

    assert_equal 20, ids.sum { |id| numbers(id).sum }
  end

  def test_racing_to_create_keeps_a_limit_on_the_list
    race do
      transaction do |t|
        room = t.list(Counter).size < 5
        others_run
        t.create(Counter, counted(1)) if room
      end
    end

    assert_equal 5, transaction { |t| t.list(Counter) }.size
  end

  # A move takes from one counter and gives to the other, so anyone who sees half of it sees another sum. The readers
  # leave early, as a refused call does: what it was refused for must be true of one moment too.
  def test_no_one_sees_half_a_transaction
    from, to = create(100), create(0)
    sums = race do |n, _|
      transaction do |t|
        if n.even?
          t.append(from, counted(-1))
          others_run
          t.append(to, counted(1))
        end
        listed = t.list(Counter)
        others_run
        sums = [listed.values.flatten.sum(&:by), total(t, from) + total(t, to)]
        n.even? ? sums : (break sums)
      end
    end

    assert_equal [[100, 100]], sums.uniq
  end

  # 3. Ids

  def test_an_id_is_never_given_twice
    ids = race { create(1) }

    assert_equal ids.size, ids.uniq.size
    assert_equal ids.size, transaction { |t| t.list(Counter) }.size
  end

  def test_an_id_finds_nothing_in_another_store
    here = create(1)
    other = new_store
    there = other.transaction { |t| t.create(Counter, counted(2)) }

    refute_equal here, there
    { @store => [here, there], other => [there, here] }.each do |store, (own, foreign)|
      store.transaction do |t|
        assert_equal [true, false], [t.made?(own), t.made?(foreign)]
        assert_nil t.load(foreign)
        assert_raises(KeyError) { t.append(foreign, counted(3)) }
      end
    end
    assert_equal [1], numbers(here)
  end
end
