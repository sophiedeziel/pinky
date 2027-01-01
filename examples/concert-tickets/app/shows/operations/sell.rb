# frozen_string_literal: true

module Shows
  class Sell < Pinky::Operation
    changes Show
    emits TicketsSold
    input { field :seats, Integer, min: 1, max: 4 }

    requires("the show has a seat for everyone", refusal: :sold_out, next: "Buy fewer seats, or choose another show.") do |show, input|
      input.seats <= show.seats_left
    end
    ensures("the show sold exactly the seats asked for") { |before, after, input| after.sold == before.sold + input.seats }

    def decide(_show, input) = [TicketsSold.new(seats: input.seats)]
  end
end
