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
          LIMIT = /\ALimit_/
          # The values that a spec tries are its own, as those of its .cfg are.
          TRIED = "_tried"
          # What says whether one record of another module keeps all its rules, such as Passes_Pass_rules(record).
          RULES = "_rules"
          # What each problem with a copy says.
          DIFFERENT = "is a copy of"
          private_constant :LIMIT, :TRIED, :RULES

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
              place.unit.definitions.each do |one|
                home = @homes.find { |name| name != place.unit.name && one.name.start_with?("#{name}_") }
                next if home.nil? || !@units.key?(home) || place.unit.instances.any? { |instance| instance.of == home }
                next if action?(one.body) || one.name.end_with?(TRIED)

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
            return rules(place, copy, theirs, name.delete_suffix(RULES)) if !original && name.end_with?(RULES) && copy.parameters.size == 1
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

            limits(place, copy, there, original)
          end

          # The other spec has no such definition: each of its rules of the records, such as Pass_1, says it of every record instead, as
          # \A pass_id \in DOMAIN pass : …. The copy has to say what all of those say, in their order, of the record that it is given, with
          # the same limits. A rule about some of the records only says less than the copy. A spec without these records has nothing to
          # compare it with, so the copy is refused: else it would say unchecked which records Neighbours_change may make (#480).
          def rules(place, copy, theirs, kind)
            variable = Links.snake(kind)
            about = "#{copy.name} is a copy of the rules that #{theirs.name}.tla has for #{kind}"
            unless theirs.variables.key?(variable)
              return [[place.unit.name, copy.line, "#{about}, and #{theirs.name}.tla has no records of #{kind}, so the copy can't be checked: export #{theirs.name}.tla again with those records, or take the copy out"]]
            end

            there = @expansion.inside(as_used(place.unit, theirs), place)
            originals = theirs.definitions.select { |one| one.name.match?(/\A#{kind}_\d+\z/) }.sort_by { |one| one.name.delete_prefix("#{kind}_").to_i }
            said = originals.map { |one| @expansion.of(one.body, there) }
            every = @expansion.of(expression(:operator, "DOMAIN", [expression(:variable, variable)]), there)
            some = said.index { |one| @expansion.node(one).form == :all && @expansion.node(one).parts.fetch(0) != every }&.then { |at| originals.fetch(at) }
            if some
              id = some.body.then { |body| body.value if body.form == :all } || "#{variable}_id"
              return [[place.unit.name, copy.line, "#{about}, and #{some.name} is about only some of the records of #{kind}: write it as \\A #{id} \\in DOMAIN #{variable} : …"]]
            end

            record = @expansion.number(:apply, nil, [@expansion.node(every).parts.fetch(0), @expansion.number(:bound, there.depth, [every])])
            its = @expansion.all_of(said.map { |one| @expansion.node(one).form == :all ? @expansion.node(one).parts.fetch(1) : one })
            ours = @expansion.of(copy.body, place.with(names: { copy.parameters.fetch(0) => record }, depth: place.depth + 1))
            if originals.empty? || ours != its
              names = originals.empty? ? "none" : originals.map(&:name).join(", ")
              return [[place.unit.name, copy.line, "#{about} (#{names}), and says something else: make the two the same"]]
            end

            originals.flat_map { |one| limits(place, copy, there, one) }.uniq
          end

          def expression(form, value, parts = []) = Spec::Expression.new(form:, value:, parts:, definitions: [], line: 0)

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

          # A copy runs with the numbers that the .cfg puts in the place of its limits, and so does the original. A limit may be written in
          # another module that either one uses: then it is the number of that module's limit.
          def limits(place, copy, there, original)
            ours = reached(place, copy)
            its = reached(there, original)
            theirs = there.unit.name
            view = @spec.modules.key?(theirs) ? @spec.name : theirs
            (ours.keys | its.keys).filter_map do |name|
              numbers = ours.fetch(name, [place.unit.name]).map { |home| given(@spec.name, home, name) }
              their_numbers = its.fetch(name, [theirs]).map { |home| given(view, home, name) }
              number, file = numbers.find { |(one, _)| their_numbers.any? { |(other, _)| other != one } } || numbers.fetch(0)
              found = their_numbers.find { |(one, _)| one != number }
              next unless found

              their_number, other = found

              [place.unit.name, copy.line, "#{copy.name} is a copy of #{theirs}!#{original.name}, and #{file} puts #{number || "nothing"} in the place of #{name} for it, where " \
                                           "#{other} puts #{their_number || "nothing"} for #{theirs}: give both the same"]
            end
          end

          # What the .cfg of the spec `view` puts in the place of a limit written in the module `home`, and that file.
          def given(view, home, name)
            config = @configs.call(view)
            return [nil, "no .cfg of #{view}"] unless config

            found = home == view ? config.given[name] : config.given["#{name} of #{home}"]
            [found&.then { |one| "#{"<- " if one.arrow}#{one.value}" }, config.file]
          end

          # The limits that a definition uses, directly or through others, in any module, each with the modules where it is written.
          def reached(place, definition)
            found = Hash.new { |all, name| all[name] = [] }
            # escape: Steep has to be told what the empty list and the pairs are.
            seen = [] #: Array[[String, String]]
            # escape: as above.
            todo = [[definition, place]] #: Array[[Spec::Definition, Expansion::Place]]
            todo.each do |(one, at)|
              calls(one.body).each do |name|
                next unless (inner = @expansion.definition(name, at))

                other, home = inner
                # escape: Steep takes a pair for an Array of either.
                key = [home.unit.name, other.name] #: [String, String]
                next if seen.include?(key)

                seen << key
                other.name.match?(LIMIT) ? found[other.name] << home.unit.name : todo << [other, home]
              end
            end
            found
          end

          def calls(expression)
            inner = (expression.parts + expression.definitions.map(&:body)).flat_map { |part| calls(part) }
            (expression.form == :call ? [expression.value.to_s, *inner] : inner).uniq
          end

          # Whether it says what happens to a variable, as an action does. What it calls is another definition.
          def action?(expression)
            %i[primed unchanged].include?(expression.form) || (expression.parts + expression.definitions.map(&:body)).any? { |part| action?(part) }
          end

        end
      end
    end
  end
end
