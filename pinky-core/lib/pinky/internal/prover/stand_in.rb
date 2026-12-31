# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # What stands for a value: a SymbolicInteger, SymbolicText or SymbolicId. An app can give every object a method of any
      # name, and it must never be found in place of what stops the walk. So a stand-in calls these on the module, and has
      # two methods beside those of its own class, and SymbolicText a third one.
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

        # The name of the type's public method that `send` calls, which Ruby gives as a Symbol or a String, or a stop. A name
        # that stands for a text isn't known, and stops at `to_sym`.
        def self.sent(walk, stand_in, name)
          type = stand_in.class
          name = name.to_sym if String === name
          return name if Symbol === name && type.public_method_defined?(name)

          walk.stop("#{type}#send calls #{Symbol === name ? name.inspect : "a method by a name that isn't a Symbol"}, which isn't a public " \
                    "method of #{type}, so it can't be followed for an unknown value", next_step: "call a public method of #{type} by its name")
        end

        # Ruby's own `send` and `__send__` reach every method of what stands for a value: its private and protected ones,
        # which a value doesn't have, and Kernel's private ones with the stand-in as self, such as `eval`. So they call only
        # the type's public methods, and any other name stops the walk (#174). `public_send` needs none of this: for such a
        # name, Ruby calls `method_missing`, which stops.
        def send(name, ...) = super(StandIn.sent(@walk, self, name), ...)
        # escape: every object has a __send__, but Ruby's own signatures give it to BasicObject alone.
        def __send__(name, ...) = super(StandIn.sent(@walk, self, name), ...) # steep:ignore UnexpectedSuper

        protected

        # RubysOwn refuses an app that has a method of either name.
        def pinky_walk = @walk
        # What the prover knows of an integer (Term). A text and an id have none.
        def pinky_term = @term
      end
    end
  end
end
