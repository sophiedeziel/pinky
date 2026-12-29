# frozen_string_literal: true

module Cards
  class CardRegistered < Pinky::Event
    field :number, Integer
  end
end
