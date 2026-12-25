# frozen_string_literal: true

module Crossings
  # The first passengers board as the sailing is scheduled, so no sailing exists before.
  class OpenWithPass < Pinky::Flow
    part Schedule, sailing_id: :first_sailing_id, capacity: :places
    part Passes::UseRides, rides: :passengers
    part Board, sailing_id: :first_sailing_id

    ensures("the first passengers are aboard") do |before, after, input|
      before.first_sailing.nil? && after.first_sailing.aboard == input.passengers
    end
  end
end
