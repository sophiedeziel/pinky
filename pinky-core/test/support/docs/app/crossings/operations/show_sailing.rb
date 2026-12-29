# frozen_string_literal: true

module Crossings
  class ShowSailing < Pinky::Operation
    reads Sailing
    answers :name, :status, places_left: Integer
  end
end
