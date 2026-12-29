# frozen_string_literal: true

module Passes
  class UseRides < Pinky::Operation
    changes Pass
    emits RidesUsed
    input { field :rides, Integer, min: 1 }

    requires("the pass has enough rides", refusal: :not_enough_rides,
             next: "Buy more rides, or board fewer passengers.") { |pass, input| input.rides <= pass.rides_left }

    def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
  end
end
