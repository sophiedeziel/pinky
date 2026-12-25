# frozen_string_literal: true

module Crossings
  # Only a flow runs it, so that nobody boards without a pass.
  class Board < Pinky::Operation
    changes Sailing
    emits PassengersBoarded, SailingDeparted
    input do
      field :passengers, Integer, min: 1
      field :pass_id, Pinky::Id
    end

    requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.passengers <= sailing.places_left }
    ensures("everyone boarding is aboard") { |before, after, input| after.aboard == before.aboard + input.passengers }

    # A full sailing departs.
    def decide(sailing, input)
      boarded = PassengersBoarded.new(passengers: input.passengers, last_pass_id: input.pass_id)
      input.passengers == sailing.places_left ? [boarded, SailingDeparted.new] : [boarded]
    end
  end
end
