# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # What stands for a value: a SymbolicInteger, SymbolicText or SymbolicId. Its own methods are protected, so that an
      # app that calls one by accident doesn't get an answer that a real value wouldn't give.
      module StandIn
        protected

        attr_reader :walk

        # `instead` says what to write in place of the methods that could be translated, and aren't yet.
        def stop(type, name, instead, otherwise)
          return walk.stop("#{type}##{name} isn't translated yet", kind: :not_yet, next_step: "write #{instead[name]}") if instead.key?(name)

          walk.stop("#{type}##{name} can't be translated for an unknown value", next_step: otherwise)
        end

        # In words, the value is lost, and the walk notes it.
        def write(type, name, otherwise)
          walk.kept if walk.finished?
          walk.write("#{type}##{name} can't be translated for an unknown value", next_step: otherwise)
          "an unknown value"
        end
      end
    end
  end
end
