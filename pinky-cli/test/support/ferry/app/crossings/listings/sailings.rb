# frozen_string_literal: true

module Crossings
  class Sailings < Pinky::Listing
    reads Sailing
    where { |sailing| sailing.status == :boarding }
    answers :name, :status
  end
end
