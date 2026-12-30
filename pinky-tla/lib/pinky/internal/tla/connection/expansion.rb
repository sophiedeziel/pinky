# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Connection
        # What an expression of a spec says once every definition in it is written out, in the names of the spec that is checked.
        # Each result is a number, and two expressions that say the same have the same one. So a part that two flows share is
        # looked at once, however long it is written out.
        #
        # What another spec was given as empty, since this one doesn't have it, stays visible as :missing (a variable) or :nothing (a
        # constant). TLC would take it for an empty system, in which every rule about it holds.
        class Expansion
          # Where an expression is read: the module, the INSTANCE that leads there with the place where that one is written, what
          # each name stands for, and how many names are bound around it.
          Place = Data.define(:unit, :instance, :from, :names, :depth)

          # An expression written out: its form, its value, and the numbers of its parts.
          Node = Data.define(:form, :value, :parts) do
            # @implements Node

            # The module of a definition of another spec that isn't written out, and the definition's name.
            def home = value.is_a?(Array) ? value.first.to_s : ""
            def name = value.is_a?(Array) ? value.last.to_s : ""
          end

          # `whole` is whether a definition of another spec is written out too, or kept as a :call of [module, name].
          def initialize(spec, whole: true)
            @spec = spec
            @whole = whole
            @nodes = []
            @numbers = {}
            @found = {}
          end

          def root = Place.new(unit: @spec.root, instance: nil, from: nil, names: Hash.new, depth: 0)
          def node(number) = @nodes.fetch(number)

          def number(form, value = nil, parts = [])
            @numbers[[form, value, parts]] ||= begin
              @nodes << Node.new(form:, value:, parts:)
              @nodes.size - 1
            end
          end

          # Every node of this one, itself first, each once.
          def all(number) = reached(number).map { |one| node(one) }

          def reached(number)
            seen = [number]
            known = { number => true }
            seen.each { |one| node(one).parts.each { |part| seen << part unless known[part] || !(known[part] = true) } }
            seen
          end

          # What this is about that the spec doesn't have, by name.
          def missing(number) = @found[number] ||= all(number).select { |one| %i[missing nothing].include?(one.form) }.map { |one| one.value.to_s }.uniq

          def of(expression, place)
            parts = expression.parts
            case expression.form
            when :parameter then named(expression.value.to_s, place)
            when :constant, :variable then given(expression, place)
            when :primed then number(:primed, nil, [given(expression, place)])
            when :call then call(expression.value.to_s, parts.map { |part| of(part, place) }, place)
            when :all, :exists, :function then bind(expression, place)
            when :let
              # Each name of a LET can use those before it.
              at = place
              expression.definitions.each do |one|
                # escape: Steep takes a pair for an Array of either.
                meaning = [one, at] #: [Spec::Definition, Place]
                at = at.with(names: at.names.merge(one.name => meaning))
              end
              of(parts.fetch(0), at)
            when :unchanged then unchanged(parts.flat_map { |part| variables(of(part, place)) })
            when :operator then operator(expression, parts.map { |part| of(part, place) })
            else number(expression.form, expression.value, parts.map { |part| of(part, place) })
            end
          end

          def all_of(parts)
            flat = parts.flat_map { |part| operator?(part, "/\\") ? node(part).parts : [part] }
            same, others = flat.partition { |part| node(part).form == :unchanged }
            effects, conditions = others.partition { |part| effect?(part) }
            others = conditions + effects.sort # The order of the conditions says which code refuses, and that of the effects says nothing.
            others << unchanged(same.flat_map { |part| node(part).parts }) if same.any?
            others.size == 1 ? others.fetch(0) : number(:operator, "/\\", others)
          end

          # `x' = …`
          def effect?(number) = operator?(number, "=") && node(node(number).parts.fetch(0)).form == :primed

          # The variable of an effect.
          def changed(number) = node(node(node(number).parts.fetch(0)).parts.fetch(0)).value.to_s

          def unchanged(variables) = number(:unchanged, nil, variables.uniq.sort)
          def operator?(number, value) = node(number).form == :operator && node(number).value == value

          # The union of these sets, in which their order doesn't show. `any` is whether it is the ids of any kind: then OtherKinds
          # stands for those of what this spec doesn't have. In any other union they stay visible, since a guard may ask for them.
          def union(parts, any: false)
            flat = parts.flat_map { |part| operator?(part, "\\cup") ? node(part).parts : [part] }.uniq.sort
            flat = flat.reject { |part| node(part) == Node.new(form: :set, value: nil, parts: []) || (any && (node(part).form == :nothing || domain_of_missing?(part))) }
            return number(:set) if flat.empty?

            flat.size == 1 ? flat.fetch(0) : number(:operator, "\\cup", flat)
          end

          # The definition of this name and where it is written, through the INSTANCEs in the name. Or nil.
          def definition(name, place)
            first, rest = name.split("!", 2)
            if rest
              instance = place.unit.instances.find { |one| one.name == first } or return
              return definition(rest, inside(instance, place))
            end
            found = place.unit.definitions.find { |one| one.name == name }
            return [found, place.with(names: Hash.new)] if found

            others = place.unit.extends.filter_map { |other| @spec.modules[other]&.then { |unit| place.with(unit:) } }
            others += place.unit.instances.reject(&:name).map { |instance| inside(instance, place) }
            others.lazy.filter_map { |other| definition(name, other) }.first
          end

          # The module that an INSTANCE uses, as it is read from where the INSTANCE is written.
          def inside(instance, place)
            Place.new(unit: @spec.modules.fetch(instance.of), instance:, from: place.with(names: Hash.new, depth: 0), names: Hash.new, depth: place.depth)
          end

          private

          def named(name, place)
            found = place.names.fetch(name)
            found.is_a?(Array) ? call(name, [], place) : found
          end

          # A name of the spec that is checked, or what the one that uses this module gives for it.
          def given(expression, place)
            instance = place.instance
            from = place.from
            name = expression.value.to_s
            variable = place.unit.variables.key?(name)
            return number(variable ? :variable : :constant, name) unless instance && from

            value = instance.with.fetch(name)
            return number(:missing, "#{place.unit.name}!#{name}") if variable && value.form == :tuple && value.parts.empty?
            return number(:nothing, "#{place.unit.name}!#{name}") if !variable && value.form == :set && value.parts.empty?

            of(value, from)
          end

          def call(name, arguments, place)
            inner = place.names[name]
            definition, home = inner.is_a?(Array) ? inner : self.definition(name, place)
            raise ArgumentError, "no definition of #{name} in #{place.unit.name}" unless definition && home
            return number(:call, [home.unit.name, definition.name], arguments) if !@whole && name.include?("!")

            of(definition.body, home.with(names: home.names.merge(definition.parameters.zip(arguments).to_h), depth: place.depth))
          end

          def bind(expression, place)
            set = of(expression.parts.fetch(0), place)
            bound = number(:bound, place.depth, [set])
            number(expression.form, nil, [set, of(expression.parts.fetch(1), place.with(names: place.names.merge(expression.value.to_s => bound), depth: place.depth + 1))])
          end

          def operator(expression, parts)
            case expression.value
            when "/\\" then all_of(parts)
            when "\\cup" then union(parts, any: any_kind?(expression))
            when "=" then same?(parts) ? unchanged(variables(parts.fetch(1))) : number(:operator, "=", parts)
            else number(:operator, expression.value, parts)
            end
          end

          # x' = x, which is UNCHANGED x.
          def same?(parts) = node(parts.fetch(0)).form == :primed && node(parts.fetch(0)).parts == parts.drop(1)

          def any_kind?(expression)
            return expression.parts.any? { |part| any_kind?(part) } if expression.form == :operator && expression.value == "\\cup"

            expression.form == :constant && expression.value == Links::OTHERS
          end

          def variables(number)
            return [number] if node(number).form == :variable
            return [] if node(number).form == :missing

            node(number).parts.flat_map { |part| variables(part) }
          end

          def domain_of_missing?(number) = operator?(number, "DOMAIN") && node(node(number).parts.fetch(0)).form == :missing
        end
      end
    end
  end
end
