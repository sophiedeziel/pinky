# frozen_string_literal: true

require_relative "../evaluator/followed"

module Pinky
  module Internal
    module TLA
      module Conformance
        # An evaluator that also says which premises, the A of an A => B, were asked and which were true, each at the place that it is called from.
        class Watching < Evaluator::Followed
          attr_reader :asked, :met

          def watch
            @asked = []
            @met = []
            @from = []
            yield
          end

          private

          def call(expression, scope)
            @from.push(expression)
            super
          ensure
            @from.pop
          end

          def operator(name, parts, scope)
            return super unless name == "=>"

            place = [*@from, parts.fetch(0)].map(&:object_id)
            @asked << place
            return true unless true?(parts.fetch(0), scope)

            @met << place
            true?(parts.fetch(1), scope)
          end
        end
      end
    end
  end
end
