# frozen_string_literal: true

module Crossings
  class Schedule < Pinky::Operation
    creates Sailing
    emits SailingScheduled
    answers :capacity
    input do
      field :name, String
      field :capacity, Integer, min: 1, max: 500
    end

    ensures("a new sailing is empty") { |after, _input| after.aboard == 0 }

    def decide(input) = [SailingScheduled.new(name: input.name, capacity: input.capacity)]
  end
end
