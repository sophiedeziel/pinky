# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # Whether Integer's and String's methods are still Ruby's own. The prover translates those, so an app that redefines
      # one, or refines it, would have a proof of other code than the code that runs.
      module RubysOwn
        STANDS_FOR = { SymbolicInteger => Integer, SymbolicText => String }.freeze
        OURS = [IntegerMeetsSymbolic, StringMeetsSymbolic].freeze
        # These compare a value with the object itself (IntegerMeetsSymbolic).
        SILENT = %i[eql? equal?].freeze
        # Ruby's own second names.
        ALIASES = { magnitude: :abs, yield_self: :then }.freeze

        # Added to a module that Integer or String includes.
        module MixedIn
          def ===(other) = super || ((SymbolicInteger === other || SymbolicText === other) && other.is_a?(self))
        end
        private_constant :STANDS_FOR, :SILENT, :OURS, :ALIASES

        # A NoTranslation for the first method that isn't Ruby's own, or nil.
        def self.changed
          STANDS_FOR.each do |symbolic, type|
            recognise(symbolic, type)
            Untranslated.catch_up(symbolic, type)
            name = redefined(symbolic, type) || renamed(type) || refined(symbolic, type) or next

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
          return :respond_to_missing? unless rubys?(type.instance_method(:respond_to_missing?))

          answering(symbolic).find do |name|
            next true unless type.public_method_defined?(name) # The app took it out.

            method = own(type, name)
            !rubys?(method) || ![name, ALIASES[name]].include?(method.original_name)
          end
        end

        # A second name for one of the methods that answer "no" without asking, made before the prover replaced them.
        def self.renamed(type)
          type.instance_methods.find do |name|
            method = own(type, name)
            SILENT.include?(method.original_name) && method.original_name != name
          end
        end

        # A refinement holds only in the files that use it. An unknown value sees the one of a class or a module that it
        # shares with the type, such as Object, and never the one of the type itself.
        def self.refined(symbolic, type)
          shared, own = ObjectSpace.each_object(Refinement).select { |one| type <= one.target }.partition { |one| symbolic <= one.target }
          in_shared = shared.flat_map { |one| one.instance_methods(false) }
          in_own = own.flat_map { |one| one.instance_methods(false) }
          # Any other method of the type itself stops the walk, unless the unknown value finds one of the same name.
          found = answering(symbolic) + in_shared + type.instance_methods.select { |name| symbolic <= type.instance_method(name).owner }
          (in_own & found).first || (in_shared & (answering(symbolic) + type.instance_methods)).first
        end

        def self.own(type, name)
          method = type.instance_method(name)
          method = method.super_method || method while OURS.include?(method.owner)
          method
        end

        def self.rubys?(method) = (file = method.source_location&.first).nil? || file.start_with?("<internal:")

        def self.place(type, name)
          return "an unknown place" unless type.method_defined?(name) || type.private_method_defined?(name)

          own(type, name).source_location&.join(":") || "an unknown place"
        end
        private_class_method :recognise, :answering, :redefined, :renamed, :refined, :own, :rubys?, :place
      end
    end
  end
end
