# frozen_string_literal: true

require "pinky/internal/proof"
require_relative "said"

module Pinky
  module Internal
    module TLA
      module Conformance
        # What the paths of a walk show of one rule or postcondition: what breaks it, and whether anything shows that it checks something.
        class Tally
          # Every A of an A => B in an expression of this module, and in what it calls.
          def self.premises(text, expression, unit)
            nodes = [*nodes(expression), *text.reach(text.called(expression, unit)).flat_map { |one| text.nodes(one) }]
            nodes.select { |node| node.form == :operator && node.value == "=>" }.map { |node| node.parts.fetch(0) }
          end

          def self.nodes(expression) = [expression, *[*expression.parts, *expression.definitions.map(&:body)].flat_map { |one| nodes(one) }]
          private_class_method :nodes

          attr_reader :reasons

          def initialize(solver, premises)
            @solver = solver
            @premises = premises
            @reasons = []
            @seen = false
            @doubt = false
            @asked = []
            @met = []
            @trouble = false
          end

          # A copy starts with what was found so far, and without the trouble.
          def initialize_copy(from)
            super
            @reasons = @reasons.dup
            @trouble = false
          end

          # Takes what a copy has found since.
          def take(copy)
            @reasons = copy.reasons
            @seen, @doubt, @asked, @met = copy.found_so_far
          end

          # Whether some values got to it.
          def seen? = @seen

          # Whether a path ended in anything but an answer that Z3 confirms. Its cause can be what else was asked on that path.
          def trouble? = @trouble

          # One path on which it `holds` or doesn't, with the premises that were asked and true there. The block says what breaks it, for the values
          # that take this path.
          def add(path, unknowns, holds, asked, met)
            return if holds && @seen && (asked - @asked).empty? && (met - @met).empty?

            model = found(path) or return
            # No real text is like that, so it shows nothing.
            return @doubt = @trouble = true if holds && unknowns.any? { |one| one.unmade?(model, path.conditions) }

            @seen = true
            @asked |= asked
            @met |= met
            @reasons.concat(yield(model)) unless holds
          end

          # One path that ended without an answer.
          def stop(path, outcome)
            return unless found(path)

            @trouble = true
            @reasons << Said.outcome(outcome)
          end

          # Why it checks nothing, or nil when something shows that it does. Each of `walks` has the paths over free values, the limits of these and
          # the unknowns. The value of a path is nil, or starts with whether it holds.
          def checks_nothing(walks)
            told = true
            walks.each do |paths, limits, unknowns|
              paths.each do |path|
                outcome = path.outcome
                next if outcome.is_a?(Prover::Returned) && Tally.held(outcome).then { |said| said.nil? || said.fetch(0) }

                conditions = limits + path.conditions
                answer = @solver.ask(conditions, path.unknowns)
                next if answer.is_a?(Prover::Unsatisfiable)
                return unmet if outcome.is_a?(Prover::Returned) && answer.is_a?(Prover::Satisfiable) && unknowns.none? { |one| one.unmade?(answer.model, conditions) }

                told = false
              end
            end
            told ? :never_false : :untold
          end

          # What the block of a walk gives.
          def self.held(outcome) = outcome.value

          protected

          def found_so_far = [@seen, @doubt, @asked, @met]

          private

          # A premise that was never true, or that nothing got to.
          def unmet
            (@doubt ? :untold : :premise_never_true) if (@asked - @met).any? || @premises.any? { |premise| @asked.none? { |place| place.last == premise.object_id } }
          end

          # Values that take this path, or nil when there are none.
          def found(path)
            answer = @solver.ask(path.conditions, path.unknowns)
            return if answer.is_a?(Prover::Unsatisfiable)
            return answer.model if answer.is_a?(Prover::Satisfiable)

            @trouble = true
            @reasons << answer.message
            nil
          end
        end
      end
    end
  end
end
