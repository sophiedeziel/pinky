# frozen_string_literal: true

require_relative "ensures"
require_relative "across"
require_relative "environment"

module Pinky
  module Internal
    module TLA
      module Conformance
        # What a spec and its requirements promise of the code: the rules about a state and about a step, and the postcondition of each operation.
        #
        #   Prover::Solver.open { |solver| TLA::Conformance::Promises.of(spec, modules, folder: "spec", solver:) } # a Rules::Row for each
        module Promises
          # Each operation is followed once for everything that is asked of it. Raises NoAnswer for a spec that connects in another way than
          # Pinky works out. With `tries` (Tries), what the prover can't follow is compared by real calls. Without them, it is open. Without `reader`,
          # the Reader that read the spec, half of another module's flow is refused too. The rules about several aggregates and the postconditions
          # of flows are compared one step at a time by real calls (Across), so without `tries` they are open.
          def self.of(spec, modules, folder:, solver:, tries: nil, reader: nil)
            connection = Connection.new(spec, modules, reader:)
            connection.asked(folder)
            steps = Steps.new(spec, solver, tries:)
            across = Across.new(spec, modules, tries) if tries&.searched?
            asked = [Rules, Ensures].flat_map { |one| one.new(spec, modules, solver, steps, across:).asked }
            steps.follow
            Environment.resting(spec, asked.map { |one| one.is_a?(Rules::Row) ? one : one.call }, connection.narrower)
          end
        end
      end
    end
  end
end
