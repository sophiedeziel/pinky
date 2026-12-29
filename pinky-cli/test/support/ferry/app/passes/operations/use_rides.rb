# frozen_string_literal: true

module Passes
  class UseRides < Pinky::Operation
    changes Pass
    emits RidesUsed
    input { field :rides, Integer, min: 1 }

    # The guard: how this operation keeps the rule.
    requires("the pass has enough rides", refusal: :not_enough_rides, next: "Buy more rides.") do |pass, input|
      input.rides <= pass.rides_left
    end

    def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
  end
end
