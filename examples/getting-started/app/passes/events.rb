# frozen_string_literal: true

module Passes
  class PassIssued < Pinky::Event
    field :rides, Integer
  end

  class RidesUsed < Pinky::Event
    field :rides, Integer
  end
end
