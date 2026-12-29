# frozen_string_literal: true

module Cards
  class Card < Pinky::Aggregate
    field :number, Integer, min: 0

    invariant("the digits of a card's number add up to a multiple of 10", refusal: :wrong_number,
              accept: :searched, because: "the proof can't follow digits") { |card| card.number.digits.sum % 10 == 0 }

    evolve do
      creates(CardRegistered) { |event| new(number: event.number) }
    end
  end
end
