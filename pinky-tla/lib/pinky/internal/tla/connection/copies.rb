# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Connection
        # A definition of a module that has a spec, written out in another one, such as Passes_UseRides_allowed in Desk. A spec has that
        # when the other one had no spec yet when it was exported, or when the two use each other: TLA+ lets no two files do that. Each copy
        # has to say what the original says in its own file, and with the same limits in the .cfg (RFC 0016, "Flows"). An action, such as a
        # call of the two lists or half of a flow, isn't a copy: Calls and Halves judge it. Neither is a definition of a spec that uses the
        # other one: it takes what that one says from there, and what a person writes beside it is the spec's own.
        class Copies
          LISTS = %w[Operations Environment].freeze
          LIMIT = /\ALimit_/
          # The values that a spec tries are its own, as those of its .cfg are.
          TRIED = "_tried"
          # What each problem with a copy says.
          DIFFERENT = "is a copy of"
          private_constant :LISTS, :LIMIT, :TRIED

          # `apart` has the specs that are read by themselves, since this one doesn't use them, by name. `configs` gives what the .cfg of a spec
          # says, as Export::Settings, or nil when there is none.
          def initialize(spec, links, homes, apart, configs)
            @spec = spec
            @links = links
            @homes = homes
            @units = apart.values.map(&:modules).reduce(spec.modules) { |all, more| more.merge(all) }
            @expansion = Expansion.new(Spec.new(name: spec.name, modules: @units, left_out: []))
            @configs = configs
          end

          # The specs that are needed to compare the copies in these units, and aren't among them, by name.
          def self.homes(units, homes)
            units.values.flat_map { |unit| unit.definitions.filter_map { |one| homes.find { |home| home != unit.name && one.name.start_with?("#{home}_") } } }.uniq - units.keys
          end

          # What is wrong, each with the module and the line.
          def problems
            # escape: Steep has to be told what an empty list is for.
            found = [] #: Array[problem]
            places.each do |place|
              calls = LISTS.flat_map { |list| actions(place.unit, list) }
              place.unit.definitions.each do |one|
                home = @homes.find { |name| name != place.unit.name && one.name.start_with?("#{name}_") }
                next if home.nil? || !@units.key?(home) || place.unit.instances.any? { |instance| instance.of == home }
                next if calls.include?(one.name) || action?(one.body) || one.name.end_with?(TRIED)

                found.concat(compare(place, one, @units.fetch(home), one.name.delete_prefix("#{home}_")))
              end
            end
            found
          end

          private

          # The spec that is checked, and those that it uses, each once.
          def places
            found = [@expansion.root]
            seen = [@spec.name]
            found.each do |place|
              place.unit.instances.each do |instance|
                next if seen.include?(instance.of) || @links.requirements?(instance.of)

                seen << instance.of
                found << @expansion.inside(instance, place)
              end
            end
            found
          end

          def compare(place, copy, theirs, name)
            original = theirs.definitions.find { |one| one.name == name }
            unit = place.unit.name
            unless original && original.parameters.size == copy.parameters.size
              return [] unless original || copy.name.end_with?("_allowed", "_after") # What says what a part does has to be there. The rest may be its own.

              why = original ? "#{name} takes #{original.parameters.size} values there" : "it has no #{name}"
              return [[unit, copy.line, "#{copy.name} is a copy of #{theirs.name}!#{name}, and #{why}: write it as #{theirs.name}.tla has it"]]
            end

            there = @expansion.inside(as_used(place.unit, theirs), place)
            taken = ->(definition) { definition.parameters.each_with_index.to_h { |parameter, at| [parameter, @expansion.number(:taken, at)] } }
            ours = @expansion.of(copy.body, place.with(names: taken.call(copy)))
            its = @expansion.of(original.body, there.with(names: taken.call(original)))
            same = ours == its
            return [[unit, copy.line, "#{copy.name} is a copy of #{theirs.name}!#{name}, and says something else than #{theirs.name}.tla: make the two the same"]] unless same

            limits(place.unit, copy, theirs, original)
          end

          # The other spec as if this module used it: each name of it has the one that this module has for it, or none. Its OtherKinds are the
          # ids that it has no name for, as Links wants them.
          def as_used(unit, theirs)
            with = theirs.variables.keys.to_h { |name| [name, word(:variable, @links.called(unit, @links.owner(theirs, name)), unit)] }
            with.merge!(theirs.constants.keys.to_h { |name| [name, word(:constant, constant(unit, theirs, name), unit)] })
            named = theirs.constants.keys.grep(Links::IDS).map { |name| constant(unit, theirs, name) }
            # Ids that this module has no name for are among its OtherKinds, as an INSTANCE would give them.
            theirs.constants.keys.grep(Links::IDS).reject { |name| unit.constants.key?(constant(unit, theirs, name)) }.each { |name| with[name] = union([]) }
            rest = unit.constants.keys.grep(Links::IDS) - named + [Links::OTHERS].select { |name| unit.constants.key?(name) }
            with[Links::OTHERS] = union(rest) if theirs.constants.key?(Links::OTHERS)
            Spec::Instance.new(name: theirs.name, of: theirs.name, with:, line: 0)
          end

          def union(sets)
            parts = sets.map { |name| Spec::Expression.new(form: :constant, value: name, parts: [], definitions: [], line: 0) }
            return Spec::Expression.new(form: :set, value: nil, parts: [], definitions: [], line: 0) if parts.empty?

            parts.size == 1 ? parts.fetch(0) : Spec::Expression.new(form: :operator, value: "\\cup", parts:, definitions: [], line: 0)
          end

          # A constant goes by the name of its module, as the ids do (Links).
          def constant(unit, theirs, name)
            home = @homes.find { |one| one != theirs.name && name.start_with?("#{one}_") }
            short = home ? name.delete_prefix("#{home}_") : name
            (home || theirs.name) == unit.name ? short : "#{home || theirs.name}_#{short}"
          end

          # A name that this module doesn't declare stands for nothing that it has.
          def word(form, name, unit)
            known = form == :variable ? unit.variables.key?(name) : unit.constants.key?(name)
            Spec::Expression.new(form: known ? form : :absent, value: known ? name : "#{unit.name}!#{name}", parts: [], definitions: [], line: 0)
          end

          # A copy runs with the numbers that the .cfg puts in the place of its limits, and so does the original.
          def limits(unit, copy, theirs, original)
            names = (reached(unit, copy) + reached(theirs, original)).grep(LIMIT).uniq
            names.filter_map do |name|
              ours, file = given(unit.name, name)
              its, other = given(theirs.name, name)
              next if ours == its

              [unit.name, copy.line, "#{copy.name} is a copy of #{theirs.name}!#{original.name}, and #{file} puts #{ours || "nothing"} in the place of #{name} for it, where #{other} puts " \
                                     "#{its || "nothing"} for #{theirs.name}: give both the same"]
            end
          end

          # What the .cfg that counts puts in the place of a limit of a module, and that file. A spec that is used takes it from the .cfg of the
          # one that is checked, and one that is read apart from its own.
          def given(home, name)
            config = @spec.modules.key?(home) ? @configs.call(@spec.name) : @configs.call(home)
            return [nil, "no .cfg of #{@spec.modules.key?(home) ? @spec.name : home}"] unless config

            found = home == @spec.name || !@spec.modules.key?(home) ? config.given[name] : config.given["#{name} of #{home}"]
            [found&.then { |one| "#{"<- " if one.arrow}#{one.value}" }, config.file]
          end

          # The definitions of its module that a definition uses, directly or not, by name.
          def reached(unit, definition)
            names = calls(definition.body)
            names.each { |name| unit.definitions.find { |one| one.name == name }&.then { |one| names.concat(calls(one.body) - names) } }
          end

          def calls(expression)
            inner = (expression.parts + expression.definitions.map(&:body)).flat_map { |part| calls(part) }
            (expression.form == :call ? [expression.value.to_s, *inner] : inner).uniq
          end

          # Whether it says what happens to a variable, as an action does. What it calls is another definition.
          def action?(expression)
            %i[primed unchanged].include?(expression.form) || (expression.parts + expression.definitions.map(&:body)).any? { |part| action?(part) }
          end

          # The names of the actions that a list calls, also through a definition that only groups some of them.
          def actions(unit, list)
            definition = unit.definitions.find { |one| one.name == list } or return []
            branches(definition.body, unit)
          end

          def branches(body, unit)
            body = body.parts.fetch(1) while body.form == :exists
            return body.parts.flat_map { |part| branches(part, unit) } if body.form == :operator && %w[\\/ /\\].include?(body.value)
            return [] unless body.form == :call

            group = unit.definitions.find { |one| one.name == body.value && one.parameters.empty? && one.body.form == :operator && one.body.value == "\\/" }
            group ? branches(group.body, unit) : [body.value.to_s]
          end
        end
      end
    end
  end
end
