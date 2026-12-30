# frozen_string_literal: true

require "pinky/internal/prover"
require_relative "../evaluator"
require_relative "store"

module Pinky
  module Internal
    module TLA
      class Evaluator
        # An Evaluator whose numbers and texts can be the prover's unknowns: it asks the walk what it asks of a real value, so the
        # paths say what the spec comes to for every value. Only the proof loads this.
        #
        #   followed = Evaluator::Followed.new(spec)
        #   followed.paths(:amount) { |amount| followed.evaluate(action, before:, after:, given: { "amount" => amount }) }
        #
        # How a path ends says what is known of it, and only a Returned has a value:
        #
        # - a Raised with an Unevaluated, or a Values::Unclear for a set that is gone over later: the spec has no value there;
        # - a NoTranslation: the prover can't follow it, or it took too long or too many paths. The location is the line of the
        #   spec, when that is what stopped it.
        class Followed < Evaluator
          HERE = "#{File.expand_path("../..", __dir__)}/".freeze
          NEXT = "ask only about the record that the call names"
          private_constant :HERE, :NEXT

          # Prover::Exploration.paths, with the lines of the spec.
          def paths(*unknowns, max_paths: Prover::Exploration::MAX_PATHS, &code)
            # escape: an empty list doesn't say what it will hold.
            places = [] #: Array[String?]
            found = Prover::Exploration.paths(*unknowns, max_paths:) do |*integers|
              @place = nil
              code.call(*integers)
            ensure
              places << @place
            end
            found.each_with_index.map { |path, at| path.with(outcome: placed(path.outcome, places[at] || code.source_location&.join(":"))) }
          end

          private

          # The innermost expression that stopped comes first.
          def value(expression, scope)
            super
          rescue Unfollowed, Prover::Walk::Stopped
            @place ||= "#{scope.unit}.tla:#{expression.line}"
            raise
          end

          # What stopped in the app's own code keeps its place there.
          def placed(outcome, place)
            case outcome
            when Prover::NoTranslation then place && outcome.location.start_with?(HERE) ? outcome.with(location: place) : outcome
            when Prover::Raised
              error = outcome.error
              error.is_a?(Unfollowed) ? Prover::NoTranslation.new(reason: "it asks for #{error.message}", next_step: NEXT, location: place || "an unknown place") : outcome
            else outcome
            end
          end
        end
      end
    end
  end
end
