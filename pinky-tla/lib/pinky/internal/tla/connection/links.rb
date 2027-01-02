# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Connection
        # The lines that connect the specs, `INSTANCE … WITH`: what each has to give, worked out from the names (RFC 0016,
        # "Flows"). A spec has one variable for each aggregate, `account` in its own module's spec and `accounts_account` in any
        # other. It gives that one to every spec that it uses, or <<>> when it hasn't got it. The same goes for its sets of ids,
        # and every set that the other spec has no name for goes into OtherKinds.
        class Links
          # An aggregate, by the module that it belongs to and its variable there.
          Owned = Data.define(:home, :name)
          EMPTY = { variable: "<<>>", constant: "{}" }.freeze
          IDS = /Ids(_elsewhere)?\z/
          OTHERS = "OtherKinds"
          private_constant :EMPTY

          # `homes` has the name of every module of the app, as a spec writes it, also of those without a spec, and `kinds` the
          # aggregates of its code, as Owned.
          def initialize(spec, homes, kinds)
            @spec = spec
            @kinds = kinds
            @homes = (homes | spec.modules.keys).sort_by { |home| [-home.size, home] }
          end

          # What is wrong, each with the module and the line.
          def problems
            @spec.modules.values.flat_map { |unit| unit.instances.flat_map { |instance| of(unit, instance) } + strangers(unit) + extended(unit) }.uniq
          end

          # The requirements of a module are in a file of their own, and about the same variables. It is no module of the app.
          def requirements?(name) = name.end_with?("Requirements") && @spec.modules.key?(name.delete_suffix("Requirements"))

          # What a spec has of a module whose spec is in `folder`, and that it doesn't use, directly or through another spec (RFC 0036, rule 7): a
          # variable for its records, or one of its parts written out, which is what an export copies for a module without a spec. Each as the
          # module that has it, the line, the other module, and what it is. A part written out counts beside an INSTANCE of that spec too. Any
          # other definition named after that module is the spec's own.
          def copied(folder)
            @spec.modules.values.reject { |unit| requirements?(unit.name) }.flat_map do |unit|
              used = used(unit)
              there = ->(home) { home != unit.name && !used.include?(home) && File.file?(File.join(folder, "#{home}.tla")) }
              records = (unit.variables.keys - outside(unit)).filter_map do |variable|
                owned = owner(unit, variable)
                next unless there.call(owned.home)

                # escape: Steep takes a list of four for an Array of any of them.
                found = [unit.name, unit.variables.fetch(variable), owned.home, "#{variable}, the records of #{owned.home}::#{Links.camel(owned.name)}"] #: [String, Integer, String, String]
                found
              end
              # A part written out is a copy also beside the spec that it uses: that spec says what the part does (#552).
              parts = unit.definitions.filter_map do |one|
                home = @homes.find { |name| name != unit.name && one.name.start_with?("#{name}_") }
                next unless home && one.name.end_with?("_allowed", "_after") && File.file?(File.join(folder, "#{home}.tla"))

                beside = ", beside what #{home}.tla says of it" if used.include?(home)
                # escape: as above.
                found = [unit.name, one.line, home, "#{one.name}, a part of #{home} written out#{beside}"] #: [String, Integer, String, String]
                found
              end
              records + parts
            end
          end

          # The variables that stand for something outside the app, which a definition called Outside lists.
          def outside(unit)
            listed = unit.definitions.find { |one| one.name == "Outside" } or return []
            [listed.body, *listed.body.parts].select { |one| one.form == :variable }.map { |one| one.value.to_s }
          end

          # Whose aggregate a variable of this module is, by its name. A module's own aggregate can be called as another module's, such
          # as AccountsLink beside Accounts::Link, so what is known of either counts first.
          def owner(unit, variable)
            own = Owned.new(home: unit.name, name: variable)
            return own if @kinds.include?(own)

            named = @homes.select { |one| one != unit.name && variable.start_with?("#{Links.snake(one)}_") }
                          .map { |home| Owned.new(home:, name: variable.delete_prefix("#{Links.snake(home)}_")) }
            named.find { |one| known?(one) } || named.first || own
          end

          # The module whose aggregate has these ids, when this spec has no variable for it. A person may leave the module's name out.
          def home_of_ids(unit, variable)
            owned = owner(unit, variable)
            return owned.home if owned.home != unit.name

            homes = @kinds.select { |one| one.name == variable }.map(&:home).uniq
            homes.first if homes.size == 1
          end

          # What this module calls that aggregate.
          def called(unit, owned) = owned.home == unit.name ? owned.name : "#{Links.snake(owned.home)}_#{owned.name}"

          def self.snake(name) = name.split("_").map { |part| Internal::Names.snake(part) }.join("_")

          # An aggregate's name from its variable: pass for Pass.
          def self.camel(name) = name.split("_").map(&:capitalize).join

          private

          # The specs that a module uses, directly or through another one.
          def used(unit)
            found = [unit.name]
            found.each { |name| found.concat((@spec.modules[name]&.instances || []).map(&:of) - found) }
            found.drop(1)
          end

          # Whether its module has this aggregate, by its spec or else by its code.
          def known?(owned)
            theirs = @spec.modules[owned.home]
            theirs ? theirs.variables.key?(owned.name) : @kinds.include?(owned)
          end

          def of(unit, instance)
            other = @spec.modules.fetch(instance.of)
            found = if instance.of == "#{unit.name}Requirements" then same(instance)
                    elsif instance.name == instance.of then variables(unit, instance, other) + ids(unit, instance, other) + inputs(unit, instance, other)
                    else ["#{instance.of} is used under #{instance.name ? "the name #{instance.name}" : "no name"}: write #{instance.of} == INSTANCE #{instance.of}"]
                    end
            found.map { |problem| [unit.name, instance.line, problem] }
          end

          # A module's requirements are about its own variables.
          def same(instance) = instance.with.keys.filter_map { |name| wrong(instance, name, name) }

          # What EXTENDS brings in is as if it were written here, and nothing here would name it.
          def extended(unit)
            unit.extends.filter_map { |name| @spec.modules[name] }.reject { |other| other.variables.empty? && other.constants.empty? }.map do |other|
              [unit.name, 1, "it EXTENDS #{other.name}, which declares #{[*other.variables.keys, *other.constants.keys].join(", ")}: declare them here, or use it with INSTANCE"]
            end
          end

          # A variable for an aggregate of another module that has no such aggregate, by its spec or else by its code. Such as a second
          # one for the same aggregate, of which a rule may look at the wrong one.
          def strangers(unit)
            return [] if requirements?(unit.name)

            inside = outside(unit).select { |variable| owner(unit, variable).then { |owned| owned.home == unit.name ? @kinds.include?(owned) : known?(owned) } }
            return inside.map { |variable| [unit.name, unit.variables.fetch(variable, 1), "#{variable} is in Outside, and it is an aggregate of the app: take it out of there"] } if inside.any?

            (unit.variables.keys - outside(unit)).filter_map do |variable|
              owned = owner(unit, variable)
              next if owned.home == unit.name || known?(owned)

              [unit.name, unit.variables.fetch(variable), "#{variable} is no aggregate of #{owned.home}: each aggregate has one variable, with its name"]
            end
          end

          def variables(unit, instance, other)
            other.variables.keys.filter_map do |name|
              wrong(instance, name, called(unit, owner(other, name)).then { |wanted| unit.variables.key?(wanted) ? wanted : EMPTY.fetch(:variable) })
            end
          end

          # The values to try for an input of another spec come from the .cfg too, through a constant of this one. A set that is written
          # here would narrow it on both sides, where comparing the two shows nothing. With {}, the call that takes it never runs.
          def inputs(unit, instance, other)
            other.constants.keys.reject { |name| name.match?(IDS) || name == OTHERS }.filter_map do |name|
              value = instance.with.fetch(name)
              next if (value.form == :set && value.parts.empty?) || (value.form == :constant && !value.value.to_s.match?(IDS) && value.value != OTHERS)

              wanted = unit.constants.key?("#{other.name}_#{name}") ? "" : ", and declare that constant"
              "#{instance.of} is given something else than a constant for #{name}: write #{name} <- #{other.name}_#{name}#{wanted}"
            end
          end

          # A set of ids goes by its name, as a variable does.
          def ids(unit, instance, other)
            sets = unit.constants.keys.grep(IDS)
            named = other.constants.keys.grep(IDS).to_h do |name|
              home = @homes.find { |one| one != other.name && name.start_with?("#{one}_") }
              short = home ? name.delete_prefix("#{home}_") : name
              wanted = (home || other.name) == unit.name ? short : "#{home || other.name}_#{short}"
              [name, sets.include?(wanted) ? wanted : EMPTY.fetch(:constant)]
            end
            found = named.filter_map { |name, wanted| wrong(instance, name, wanted) }
            return found unless other.constants.key?(OTHERS)

            rest = (sets - named.values) + (unit.constants.key?(OTHERS) ? [OTHERS] : [])
            found + [others(instance, rest)].compact
          end

          def others(instance, rest)
            given = union(instance.with.fetch(OTHERS))
            return "#{instance.of} is given something else than sets of ids for #{OTHERS}: write #{OTHERS} <- #{listed(rest)}" unless given
            return if given.sort == rest.sort

            "#{instance.of} is given #{listed(given)} for #{OTHERS}, and the ids that it has no name for are #{listed(rest)}: write #{OTHERS} <- #{listed(rest)}"
          end

          def union(value)
            case value.form
            when :constant then [value.value]
            when :set then [] if value.parts.empty?
            when :operator
              parts = value.parts.map { |part| union(part) }
              parts.flatten if value.value == "\\cup" && parts.all?
            end
          end

          def listed(sets) = sets.empty? ? "{}" : sets.join(" \\cup ")

          def wrong(instance, name, wanted)
            value = instance.with.fetch(name)
            given = case value.form
                    when :variable, :constant then value.value
                    when :tuple then "<<>>" if value.parts.empty?
                    when :set then "{}" if value.parts.empty?
                    end
            "#{instance.of} is given #{given || "something else"} for #{name}, and it should be #{wanted}" if given != wanted
          end
        end
      end
    end
  end
end
