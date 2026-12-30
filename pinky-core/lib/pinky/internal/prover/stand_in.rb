# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # What stands for a value: a SymbolicInteger, SymbolicText or SymbolicId. An app can give every object a method of any
      # name, and it must never be found in place of what stops the walk. So a stand-in calls these on the module, and has
      # one method beside those of its own class, and SymbolicText a second one.
      module StandIn
        # `instead` says what to write in place of the methods that could be translated, and aren't yet.
        def self.stop(walk, type, name, instead, otherwise)
          return walk.stop("#{type}##{name} isn't translated yet", kind: :not_yet, next_step: "write #{instead[name]}") if instead.key?(name)

          walk.stop("#{type}##{name} can't be translated for an unknown value", next_step: otherwise)
        end

        # In words, the value is lost, and the walk notes it.
        def self.write(walk, type, name, otherwise)
          walk.kept if walk.finished?
          walk.write("#{type}##{name} can't be translated for an unknown value", next_step: otherwise)
          "an unknown value"
        end

        protected

        # RubysOwn refuses an app that has a method of this name.
        def pinky_walk = @walk
      end
    end
  end
end
