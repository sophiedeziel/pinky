# frozen_string_literal: true

require "minitest/autorun"
require_relative "../app"

# The four calls of step 3 of the guide: with the guard of step 4, the last one is refused.
class ListsTest < Minitest::Test
  def run = Pinky.from_empty { super }

  def test_a_limit_below_the_tasks_is_refused
    list = Lists.start(limit: 2).value[:list_id]
    2.times { assert_predicate Lists.add_task(list_id: list), :ok? }

    answer = Lists.change_limit(list_id: list, limit: 1)

    refute_predicate answer, :ok?
    assert_equal :list_full, answer.refusal.code
  end

  def test_a_full_list_takes_no_more_tasks
    list = Lists.start(limit: 1).value[:list_id]
    Lists.add_task(list_id: list)

    assert_equal :list_full, Lists.add_task(list_id: list).refusal.code
  end
end
