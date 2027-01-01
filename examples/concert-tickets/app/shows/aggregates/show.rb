# frozen_string_literal: true

module Shows
  class Show < Pinky::Aggregate
    field :capacity, Integer
    field :sold, Integer

    invariant("a show never sells more seats than it has", refusal: :sold_out) { |show| show.sold <= show.capacity }

    machine :status, refusal: :not_on_sale, next: "Choose a show that is on sale." do
      on ShowAnnounced, to: :on_sale
      on TicketsSold, from: :on_sale
      on SalesClosed, from: :on_sale, to: :closed, refusal: :already_closed
    end

    evolve do
      creates(ShowAnnounced) { |event| new(capacity: event.capacity, sold: 0) }
      on(TicketsSold) { |show, event| show.with(sold: show.sold + event.seats) }
      on SalesClosed
    end

    def seats_left = capacity - sold
  end
end
