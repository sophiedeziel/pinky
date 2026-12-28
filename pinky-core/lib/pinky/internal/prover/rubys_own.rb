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
        WORDS = %i[to_s inspect].freeze
        # What the prover asks a known text, to compare an unknown one with it.
        ASKED = { SymbolicText => %i[encoding valid_encoding? ascii_only? b unpack1 to_i force_encoding] }.freeze
        # Ruby's own second names.
        ALIASES = { magnitude: :abs, yield_self: :then }.freeze

        # Added to a module that Integer or String includes.
        module MixedIn
          def ===(other) = super || ((SymbolicInteger === other || SymbolicText === other) && other.is_a?(self))
        end
        private_constant :STANDS_FOR, :ASKED, :SILENT, :WORDS, :OURS, :ALIASES

        # A NoTranslation for the first method that isn't Ruby's own, or nil.
        def self.changed
          # Once for both types: each look goes through every object that Ruby holds (#93).
          refinements = ObjectSpace.each_object(Refinement).to_a
          STANDS_FOR.each do |symbolic, type|
            recognise(symbolic, type)
            Untranslated.catch_up(symbolic, type)
            name = redefined(symbolic, type) || renamed(type)
            return not_rubys("#{type}##{name}", place(type, name)) if name
            return not_rubys("#{type}.===", "an unknown place") if recognised_otherwise?(type)

            changed = refined(symbolic, type, refinements)
            return not_rubys(changed, "a refinement") if changed
          end
          nil
        end

        def self.not_rubys(method, location)
          NoTranslation.new(reason: "#{method} isn't Ruby's own here, and the prover translates Ruby's own",
                            next_step: "take the app's own #{method} out, or give it another name", location:)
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
        def self.answering(symbolic) = (symbolic.public_instance_methods(false) | Untranslated::SAFE) - WORDS

        def self.redefined(symbolic, type)
          return :respond_to_missing? unless rubys?(type.instance_method(:respond_to_missing?))
          return :pinky_walk if type.method_defined?(:pinky_walk) || type.private_method_defined?(:pinky_walk)

          (answering(symbolic) + ASKED[symbolic].to_a).find do |name|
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

        # Whether `case x when Integer` is the app's own, or has a second name that was made before the prover replaced it.
        def self.recognised_otherwise?(type)
          meta = type.singleton_class
          method = meta.instance_method(:===)
          method = method.super_method || method while [IntegerMeetsSymbolic::Type, StringMeetsSymbolic::Type].include?(method.owner)
          return true unless method.owner == ::Module && rubys?(method)

          meta.instance_methods.any? { |name| name != :=== && meta.instance_method(name).original_name == :=== }
        end

        # A refinement holds only in the files that use it. An unknown value sees the one of a class or a module that it
        # shares with the type, such as Object, and never the one of the type itself. Gives the method's full name, or nil.
        def self.refined(symbolic, type, refinements)
          all = refinements.select { |one| (target = one.target) && type <= target }
          shared, own = all.partition { |one| (target = one.target) && symbolic <= target }
          in_shared = shared.flat_map { |one| one.instance_methods(false) }
          # Any other method of the type itself stops the walk, unless the unknown value finds one of the same name.
          found = answering(symbolic) + in_shared + type.instance_methods.select { |name| symbolic <= type.instance_method(name).owner }
          first_of(own, found - WORDS) || first_of(shared, answering(symbolic) + type.instance_methods - WORDS) ||
            first_of(refinements.select { |one| one.target == type.singleton_class }, [:===])
        end

        def self.first_of(refinements, names)
          refinements.each do |one|
            name = (one.instance_methods(false) & names).first
            return "#{one.target}##{name}" if name
          end
          nil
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
        private_class_method :recognise, :not_rubys, :recognised_otherwise?, :first_of, :answering, :redefined, :renamed, :refined, :own, :rubys?, :place
      end
    end
  end
end
