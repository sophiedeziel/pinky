# frozen_string_literal: true

require_relative "ensures"

module Pinky
  module Internal
    module TLA
      module Conformance
        # What a spec and its requirements promise of the code: the rules about a state and about a step, and the postcondition of each operation.
        #
        #   Prover::Solver.open { |solver| TLA::Conformance::Promises.of(spec, modules, folder: "spec", solver:) } # a Rules::Row for each
        module Promises
          # Each operation is followed once for everything that is asked of it. Raises NoAnswer for a spec that connects in another way than
          # Pinky works out.
          def self.of(spec, modules, folder:, solver:)
            Connection.new(spec, modules).asked(folder)
            steps = Steps.new(spec, solver)
            asked = [Rules, Ensures].flat_map { |one| one.new(spec, modules, solver, steps).asked }
            steps.follow
            asked.map { |one| one.is_a?(Rules::Row) ? one : one.call }
          end
        end
      end
    end
  end
end
