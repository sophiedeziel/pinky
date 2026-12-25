# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # Whether Integer's and String's methods are still Ruby's own. The prover translates those, so an app that redefines
      # one, or refines it, would have a proof of other code than the code that runs.
      module RubysOwn
        STANDS_FOR = { SymbolicInteger => Integer, SymbolicText => String }.freeze
        OURS = [IntegerMeetsSymbolic, StringMeetsSymbolic].freeze
        # Ruby's own second names.
        ALIASES = { magnitude: :abs, yield_self: :then }.freeze

        # Added to a module that Integer or String includes.
        module MixedIn
          def ===(other) = super || ((SymbolicInteger === other || SymbolicText === other) && other.is_a?(self))
        end
        private_constant :STANDS_FOR, :OURS, :ALIASES

        # A NoTranslation for the first method that isn't Ruby's own, or nil.
        def self.changed
          STANDS_FOR.each do |symbolic, type|
            recognise(symbolic, type)
            name = redefined(symbolic, type) || hidden(symbolic, type) || refined(symbolic, type) or next

            return NoTranslation.new(reason: "#{type}##{name} isn't Ruby's own here, and the prover translates Ruby's own",
                                     next_step: "take the app's own #{type}##{name} out, or give it another name",
                                     location: place(type, name))
          end
          nil
        end

        # `Mod === x`, for a module that was mixed into the type: what stands for a value isn't one, and says it is.
        def self.recognise(symbolic, type)
          (type.ancestors - symbolic.ancestors - [type] - OURS).each do |mixed_in|
            meta = mixed_in.singleton_class
            meta.prepend(MixedIn) unless meta.include?(MixedIn)
          end
        end

        # The methods that answer for an unknown value: the translated ones, and those that are safe as they are. Words
        # don't answer: the walk notes that the value is lost.
        def self.answering(symbolic) = (symbolic.public_instance_methods(false) | Untranslated::SAFE) - %i[to_s inspect]

        def self.redefined(symbolic, type)
          answering(symbolic).find do |name|
            next unless type.method_defined?(name)

            method = own(type, name)
            !rubys?(method) || ![name, ALIASES[name]].include?(method.original_name)
          end
        end

        # A method that the app gave to every object, or every number, and then again to this type. What stands for a value
        # would run the first one.
        def self.hidden(symbolic, type)
          (type.public_instance_methods - answering(symbolic) - %i[to_s inspect]).find do |name|
            next unless symbolic.method_defined?(name)

            owner = symbolic.instance_method(name).owner
            type <= owner && owner != own(type, name).owner
          end
        end

        # A refinement holds only in the files that use it, and an unknown value never sees it.
        def self.refined(symbolic, type)
          ObjectSpace.each_object(Refinement) do |refinement|
            next unless type <= refinement.target

            name = (refinement.instance_methods(false) & answering(symbolic)).first
            return name if name
          end
          nil
        end

        def self.own(type, name)
          method = type.instance_method(name)
          method = method.super_method || method while OURS.include?(method.owner)
          method
        end

        def self.rubys?(method) = (file = method.source_location&.first).nil? || file.start_with?("<internal:")

        def self.place(type, name) = own(type, name).source_location&.join(":") || "an unknown place"
        private_class_method :recognise, :answering, :redefined, :hidden, :refined, :own, :rubys?, :place
      end
    end
  end
end
