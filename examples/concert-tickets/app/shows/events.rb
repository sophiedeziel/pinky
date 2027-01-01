# frozen_string_literal: true

module Shows
  class ShowAnnounced < Pinky::Event
    field :capacity, Integer
  end

  class TicketsSold < Pinky::Event
    field :seats, Integer
  end

  class SalesClosed < Pinky::Event
  end
end
