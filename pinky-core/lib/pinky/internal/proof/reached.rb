# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Every state that the search reached, with the run that leads to it, the shortest runs first.
      class Reached
        # An aggregate's state, its id, every id known then, and the steps that lead there.
        Place = Data.define(:id, :state, :ids, :steps)

        # Every system state by the steps that lead to it, the empty one first.
        attr_reader :systems

        def initialize
          @places = {}
          @systems = { [] => {} }
        end

        def add(system, steps)
          @systems[steps] = system
          system.each do |id, state|
            # Also those that no run makes, which a field can hold.
            ids = system.keys | state.instance_variables.map { |name| state.instance_variable_get(name) }.grep(Id)
            place = Place.new(id:, state:, ids:, steps:)
            (@places[[id.kind, status(state)]] ||= []) << place
          end
        end

        def of(aggregate, status) = @places.fetch([aggregate, status], [])

        # The state of the aggregate `id` after these steps, or nil.
        def after(steps, id) = @systems.dig(steps, id)

        private

        def status(state) = state.class.machine&.status_of(state)
      end
    end
  end
end
