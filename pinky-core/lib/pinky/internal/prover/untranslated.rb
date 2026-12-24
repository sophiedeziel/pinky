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
            (type.public_instance_methods - SAFE).each do |name|
              define_method(name) do |*, **|
                # escape: Ruby's own signature doesn't say that self stands for a value.
                # @type self: _Stopping
                no_translation(name)
              end
            end

            # A method that the type doesn't have, or that was added to it after the prover was loaded.
            define_method(:method_missing) do |name, *, **|
              # escape: as above.
              # @type self: _Stopping
              no_translation(name)
            end

            define_method(:respond_to_missing?) { |name, _include_all| type.method_defined?(name) }
          end
        end
      end
    end
  end
end
