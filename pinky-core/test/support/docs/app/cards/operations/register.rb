# frozen_string_literal: true

module Cards
  class Register < Pinky::Operation
    creates Card
    emits CardRegistered
    input { field :number, Integer, min: 0 }

    requires("the digits of the number add up to a multiple of 10", refusal: :wrong_number,
             next: "Type the number again.") { |input| input.number.digits.sum % 10 == 0 }

    def decide(input) = [CardRegistered.new(number: input.number)]
  end
end
