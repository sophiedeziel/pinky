# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # The methods of a type, each one stopping the walk. What stands for a value of that type includes them, and
      # overrides those that have an exact translation. So a method nobody thought of, or one that a later Ruby adds, is
      # never a guess.
      module Untranslated
        # Ruby's own version of these is right for an unknown value too. `between?` and `clamp` only compare.
        SAFE = %i[
          ! != !~ nil? itself then yield_self tap freeze frozen? between? clamp
          send __send__ public_send
        ].freeze
        # What Marshal asks for before it copies a value. The copy would no longer belong to the walk.
        COPIES = %i[marshal_dump _dump].freeze

        def self.methods_of(type)
          ::Module.new do
            (type.public_instance_methods - SAFE).each { |name| Untranslated.stopping(self, name) }

            # A method that the type doesn't have.
            define_method(:method_missing) do |name, *, **|
              # escape: every method that isn't translated must stop the walk, so they are defined from a list, and Steep
              # can't tell that self is what stands for the value.
              # @type self: _Stopping
              no_translation(name)
            end

            define_method(:respond_to_missing?) { |name, _include_all| type.method_defined?(name) }
          end
        end

        def self.stopping(mod, name)
          mod.define_method(name) do |*, **|
            # escape: as above.
            # @type self: _Stopping
            no_translation(name)
          end
        end

        # Stops at the methods that were added since the prover was loaded, such as those of pp and json. Their code may
        # ask C for something that only a real value has.
        def self.catch_up(symbolic, type)
          stops = symbolic.ancestors.fetch(1)
          known = symbolic.public_instance_methods(false) + stops.public_instance_methods(false) + SAFE
          (type.public_instance_methods - known).each { |name| stopping(stops, name) }
          # `send` reaches the private ones too. Those that the type has for itself aren't the ones that a stand-in finds.
          own = type.private_instance_methods - symbolic.private_instance_methods(false) - stops.instance_methods(false)
          own.each { |name| stopping(stops, name) unless symbolic <= type.instance_method(name).owner || name.start_with?("initialize") }
        end
      end
    end
  end
end
