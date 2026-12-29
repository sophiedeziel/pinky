# frozen_string_literal: true

module Crossings
  class Depart < Pinky::Operation
    changes Sailing
    emits SailingDeparted

    def decide(_sailing, _input) = [SailingDeparted.new]
  end
end
