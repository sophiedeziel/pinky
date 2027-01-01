# frozen_string_literal: true

module Passes
  class ShowPass < Pinky::Operation
    reads Pass
    answers :rides_left
  end
end
