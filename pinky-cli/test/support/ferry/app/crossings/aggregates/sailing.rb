# frozen_string_literal: true

module Crossings
  class Sailing < Pinky::Aggregate
    field :name, String
    field :capacity, Integer, min: 1
    field :aboard, Integer, min: 0

    invariant("nobody boards beyond the capacity", refusal: :full) { |sailing| sailing.aboard <= sailing.capacity }

    machine :status, refusal: :not_boarding do
      on SailingScheduled, to: :boarding
      on PassengersBoarded, from: :boarding
      on SailingDeparted, from: :boarding, to: :departed
    end

    evolve do
      creates(SailingScheduled) { |event| new(name: event.name, capacity: event.capacity, aboard: 0) }
      on(PassengersBoarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
      on SailingDeparted
    end

    def places_left = capacity - aboard
  end
end
