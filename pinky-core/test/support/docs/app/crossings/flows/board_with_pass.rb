# frozen_string_literal: true

module Crossings
  class BoardWithPass < Pinky::Flow
    part Passes::UseRides, rides: :passengers
    part Board

    ensures("every passenger who boards uses one ride") do |before, after, _input|
      before.pass.rides_left - after.pass.rides_left == after.sailing.aboard - before.sailing.aboard
    end
  end
end
