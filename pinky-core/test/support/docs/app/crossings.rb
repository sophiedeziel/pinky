# frozen_string_literal: true

module Crossings
  extend Pinky::BoundedContext
  exposes :schedule, :depart, :board_with_pass, :show_sailing, :sailings_with_room
end
