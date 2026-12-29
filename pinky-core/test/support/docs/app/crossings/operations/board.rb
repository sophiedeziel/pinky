# frozen_string_literal: true

module Crossings
  class Board < Pinky::Operation
    changes Sailing
    emits PassengersBoarded
    input do
      field :passengers, Integer, min: 1
      field :pass_id, Pinky::Id
    end

    requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.passengers <= sailing.places_left }
    ensures("boarding takes exactly the places asked for") do |before, after, input|
      after.places_left == before.places_left - input.passengers
    end

    def decide(_sailing, input) = [PassengersBoarded.new(passengers: input.passengers, last_pass_id: input.pass_id)]
  end
end
