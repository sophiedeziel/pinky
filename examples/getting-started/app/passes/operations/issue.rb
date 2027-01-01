# frozen_string_literal: true

module Passes
  class Issue < Pinky::Operation
    creates Pass
    emits PassIssued
    input { field :rides, Integer, min: 1 }

    def decide(input) = [PassIssued.new(rides: input.rides)]
  end
end
