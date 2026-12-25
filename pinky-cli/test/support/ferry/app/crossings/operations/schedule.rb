# frozen_string_literal: true

module Crossings
  class Schedule < Pinky::Operation
    creates Sailing
    emits SailingScheduled
    answers :capacity
    input do
      field :name, String
      field :capacity, Integer, min: 1
    end

    requires("the sailing has a name", refusal: :no_name) { |input| !input.name.empty? }
    ensures("a new sailing is empty") { |after, _input| after.aboard == 0 }

    def decide(input) = [SailingScheduled.new(name: input.name, capacity: input.capacity)]
  end
end
