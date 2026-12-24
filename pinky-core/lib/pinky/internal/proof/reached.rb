# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Every state that the search reached, with the run that leads to it, the shortest runs first.
      class Reached
        # An aggregate's state, its id, every id in the system then, and the steps that lead there.
        Place = Data.define(:id, :state, :ids, :steps)

        def initialize
          @places = {}
        end

        def add(system, steps)
          system.each do |id, state|
            place = Place.new(id:, state:, ids: system.keys, steps:)
            (@places[[id.kind, status(state)]] ||= []) << place
          end
        end

        def of(aggregate, status) = @places.fetch([aggregate, status], [])

        private

        def status(state) = state.class.machine&.status_of(state)
      end
    end
  end
end
