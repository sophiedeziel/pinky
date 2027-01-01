# frozen_string_literal: true

module Shows
  class Seats < Pinky::Operation
    reads Show
    answers :sold, :status, seats_left: Integer
  end
end
