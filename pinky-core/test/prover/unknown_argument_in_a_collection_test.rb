# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/unknown_arguments"

class UnknownArgumentInACollectionTest < Minitest::Test
  include UnknownArguments

  def test_what_a_collection_does_with_an_unknown_value_is_never_a_wrong_answer
    assert_never_a_wrong_answer([[3, 7], { 7 => 1 }, Set[1, 7]], least: 1000)
  end
end
