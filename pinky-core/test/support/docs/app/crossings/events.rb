# frozen_string_literal: true

module Crossings
  class SailingScheduled < Pinky::Event
    field :name, String
    field :capacity, Integer
  end

  class PassengersBoarded < Pinky::Event
    field :passengers, Integer
    field :last_pass_id, Pinky::Id
  end

  class SailingDeparted < Pinky::Event
  end
end
