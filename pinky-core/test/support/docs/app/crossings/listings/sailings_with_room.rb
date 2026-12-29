# frozen_string_literal: true

module Crossings
  class SailingsWithRoom < Pinky::Listing
    reads Sailing
    input { field :passengers, Integer, min: 1 }
    where { |sailing, input| sailing.status == :boarding && sailing.places_left >= input.passengers }
    answers :name, places_left: Integer
  end
end
