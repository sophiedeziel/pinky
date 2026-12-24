# frozen_string_literal: true

# A ferry company sells passes with prepaid rides.
module Passes
  extend Pinky::Module
  exposes :issue, :use_rides, :show_pass

  class PassIssued < Pinky::Event
    field :rides, Integer
  end

  class RidesUsed < Pinky::Event
    field :rides, Integer
  end

  class Pass < Pinky::Aggregate
    field :rides_left, Integer

    # The rule: what must stay true, whatever the code below does.
    invariant("a pass never has fewer than zero rides left", refusal: :not_enough_rides) { |pass| pass.rides_left >= 0 }

    evolve do
      creates(PassIssued) { |event| new(rides_left: event.rides) }
      on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
    end
  end

  class Issue < Pinky::Operation
    creates Pass
    emits PassIssued
    input { field :rides, Integer, min: 1 }

    def decide(input) = [PassIssued.new(rides: input.rides)]
  end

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

  class ShowPass < Pinky::Operation
    reads Pass
    answers :rides_left
  end
end
