# frozen_string_literal: true

require_relative "code"
require_relative "call"

module Pinky
  module Internal
    module TLA
      module Conformance
        # Each operation that a branch of Operations calls, compared with its action for every value. A flow isn't here (#182), nor a branch
        # without an operation, for which Declared has a row.
        #
        #   Prover::Solver.open { |solver| TLA::Conformance::Calls.of(spec, modules, folder: "spec", solver:) } # a Row for each
        module Calls
          # `status` is :done, for every value, or :open, with the reasons. `notes` is what a person should know of one that is done. It is :searched
          # when the prover can't follow it and real calls show no difference: `searched` then says how many (Tries::Bound), and `run` shows a difference.
          # It is :not_checked when it would need real calls, and no search reached a state.
          Row = Data.define(:name, :status, :reasons, :notes, :line, :paths, :searched, :run) do
            # @implements Row

            def initialize(name:, status:, reasons:, notes:, line:, paths:, searched: nil, run: nil) = super

            def self.of(name, line, found)
              new(name:, line:, status: found.status, reasons: found.reasons, notes: found.notes, paths: found.paths, searched: found.searched, run: found.run)
            end
          end

          # Raises NoAnswer for a spec that connects in another way than Pinky works out, and for an action that doesn't say what a call does.
          # Without `tries`, what the prover can't follow is open. Without `reader`, the Reader that read the spec, half of another module's flow is refused.
          def self.of(spec, modules, folder:, solver:, tries: nil, reader: nil)
            asked = Connection.new(spec, modules, reader:).asked(folder) # First: nothing here says anything of a branch that is narrower than a call.
            code = Code.new(spec, modules)
            kinds = code.kinds.compact
            asked.filter_map do |branch|
              operation = code.own[branch.name] || code.own[branch.name.sub(/__\d+\z/, "")]
              next unless operation && operation < Pinky::Operation && operation.verb != :reads && kinds.value?(operation.aggregate)

              definition = spec.root.definitions.find { |one| one.name == branch.name } || raise(ArgumentError, "no definition of #{branch.name}")
              found = Call.new(spec, kinds, operation, definition, solver, tries:).result
              Row.of(branch.name, definition.line, found)
            end
          end
        end
      end
    end
  end
end
