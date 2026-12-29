# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/unknown_arguments"

class UnknownArgumentTest < Minitest::Test
  include UnknownArguments

  RANGES = [->(_, name, x) { (x..9).public_send(name) }, ->(_, name, x) { (1..x).public_send(name) }].freeze

  def test_what_ruby_does_with_an_unknown_value_is_never_a_wrong_answer
    assert_never_a_wrong_answer([7, 3.0, "a", 1..7, Integer], least: 1000, ranges: RANGES)
  end
end
