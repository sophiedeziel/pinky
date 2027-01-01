# frozen_string_literal: true

module Lists
  class Start < Pinky::Operation
    creates List
    emits ListStarted
    input { field :limit, Integer, min: 1 }

    def decide(input) = [ListStarted.new(limit: input.limit)]
  end
end
