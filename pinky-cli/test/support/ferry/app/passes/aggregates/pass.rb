# frozen_string_literal: true

module Passes
  class Pass < Pinky::Aggregate
    field :rides_left, Integer

    # The rule: what must stay true, whatever the code below does.
    invariant("a pass never has fewer than zero rides left", refusal: :not_enough_rides) { |pass| pass.rides_left >= 0 }

    evolve do
      creates(PassIssued) { |event| new(rides_left: event.rides) }
      on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
    end
  end
end
