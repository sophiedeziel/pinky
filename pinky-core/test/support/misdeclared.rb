# frozen_string_literal: true

# A declaration that can't be right raises, and its message ends with what to do next.
module Misdeclared
  def assert_misdeclared(&)
    error = assert_raises(ArgumentError, &)
    assert_match(/\.\nNext: .+\.\z/, error.message)
    error
  end
end
