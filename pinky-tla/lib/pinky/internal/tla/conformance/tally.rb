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
            @untold = []
            @seen = false
            @doubt = false
            @asked = []
            @met = []
            @breaks = 0
          end

          # Whether some values got to it.
          def seen? = @seen

          # How many paths broke it.
          attr_reader :breaks

          # Whether nothing broke it, and each reason says only that nobody can tell: the prover can't follow it, or Z3 has no answer. Real calls
          # can then compare it.
          def untold? = @breaks.zero? && @untold.any? && (@reasons - @untold).empty?

          # The premises that a real call asked and made true.
          def heard(asked, met)
            @asked |= asked
            @met |= met
          end

          # Whether a path on which it holds would say anything new.
          def news?(asked, met) = !@seen || (asked - @asked).any? || (met - @met).any?

          # One path on which it `holds` or doesn't, with the premises that were asked and true there. The block says what breaks it, for the values
          # that take this path.
          def add(path, unknowns, holds, asked, met)
            return if holds && !news?(asked, met)

            model = found(path) or return
            # No real text is like that, so it shows nothing.
            return @doubt = true if holds && unknowns.any? { |one| one.unmade?(model, path.conditions) }

            @seen = true
            @asked |= asked
            @met |= met
            return if holds

            @breaks += 1
            @reasons.concat(yield(model))
          end

          # One path that ended without an answer.
          def stop(path, outcome)
            said = Said.outcome(outcome)
            return if @reasons.include?(said) || !found(path)

            @reasons << said
            @untold << said if outcome.is_a?(Prover::NoTranslation)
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

            @reasons << answer.message
            @untold << answer.message
            nil
          end
        end
      end
    end
  end
end
