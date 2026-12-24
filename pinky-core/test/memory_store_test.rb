# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require "support/store_promises"

class MemoryStoreTest < Minitest::Test
  include StorePromises

  def new_store = Pinky::Internal::MemoryStore.new

  # It has no conflicts, so it never decides again (RFC 0006, "The in-memory store comes first"). A store that has some
  # must show here that it stops after a limited number of times, with an error.
  def test_a_block_runs_once_even_when_threads_race
    id = create(0)
    runs = Queue.new
    race { transaction { |t| runs << 1; t.load(id); others_run; t.append(id, counted(1)) } }

    assert_equal THREADS * TURNS, runs.size
  end
end
