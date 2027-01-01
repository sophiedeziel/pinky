# frozen_string_literal: true

module Shows
  class Announce < Pinky::Operation
    creates Show
    emits ShowAnnounced
    input { field :capacity, Integer, min: 1, max: 500 }

    def decide(input) = [ShowAnnounced.new(capacity: input.capacity)]
  end
end
