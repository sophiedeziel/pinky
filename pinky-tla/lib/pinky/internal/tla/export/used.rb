# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # A spec that this one uses, as its file says it is: a person may have changed it since it was exported. What this spec takes from it
        # goes by its name there, such as Passes!UseRides_after, and nothing of it is written again (RFC 0016, "Flows").
        class Used
          # A constant of that spec whose values this one has to give: its name here, the set of its type, and the values to try. `ranges` has
          # the numbers of that spec's own .cfg, and `fields` those, each with its aggregate, that a flow of this spec leaves open with it. `own` is
          # whether one of this module's own flows does, and not only half of another one.
          Borrowed = Data.define(:name, :type, :values, :ranges, :fields, :own) do
            # @implements Borrowed

            # The numbers there that aren't among these values, such as "3 to 5".
            def left(values)
              tried = values.filter_map { |one| one.value.then { |value| value if value.is_a?(Integer) } }
              ranges.flat_map do |range|
                cuts = tried.select { |one| range.cover?(one) }.sort
                [range.begin - 1, *cuts, range.end + 1].each_cons(2).filter_map do |pair|
                  before, after = pair.fetch(0), pair.fetch(1)
                  next if after - before < 2

                  after - before == 2 ? (before + 1).to_s : "#{before + 1} to #{after - 1}"
                end
              end
            end
          end
          # A number that stands under a name of its own there, and the small one that its .cfg puts in its place, if any.
          Limit = Data.define(:value, :name, :small)
          # The numbers to try for what the other module does by itself. Large ones multiply past what TLC can hold.
          SMALL = 2
          # The longest range of which every value is tried for this module's own flows.
          LONGEST = 100
          # What only puts the calls together. Their values are looked at one call at a time.
          LISTS = %w[Operations Environment Next Spec].freeze
          # What an ASSUME may say of a value: its type, and nothing narrower.
          TYPES = %w[Int STRING AnyId].freeze
          # The forms that name something which a module declares.
          ASKED = %i[variable constant primed].freeze
          # What every spec has by these names. A .cfg lists none of them as a rule.
          WRITTEN = %w[Init Next Within_steps AnyId AnyId_given Outside].freeze
          LIMIT = /\ALimit_(minus_)?(\d+)(?:__\d+)?\z/
          private_constant :SMALL, :LONGEST, :LISTS, :TYPES, :ASKED, :WRITTEN, :LIMIT

          attr_reader :name, :file

          # `files` has the app's name for each file that was read with the spec, `units` what each says, and `settings` is its .cfg. `homes` are
          # the names of all modules, as a spec writes them, and `home` that of the spec that is written. `unused` are the specs beside
          # a file of requirements that they don't use.
          def initialize(name, files, units, settings, home:, homes:, unused: [])
            @file = files.fetch(name)
            @files = files
            @units = units
            @unit = unit = units.fetch(name)
            @unused = unused.include?(name)
            @name = unit.name
            @settings = settings
            @home = home
            @homes = homes.sort_by { |one| [-one.size, one] }
            @opened = {}
            @written = []
            @by_own = []
            @reads = {}
            @numbers = {}
            @definitions = seen(unit).flat_map(&:definitions).reverse.to_h { |one| [one.name, one] }
            # A value for anything else would change what a name means there, and not here.
            odd = settings.given.values.find { |one| one.of ? !one.name.match?(LIMIT) || !units.key?(one.of) || (one.of == @name && settings.given.key?(one.name)) : !unit.constants.key?(one.name) && !one.name.match?(LIMIT) }
            unread(odd, "a value for #{odd.name}") if odd
          end

          # How this spec calls one of its aggregates.
          def kind(kind, short)
            variable = @unit.variables.keys.find { |one| here(one) == kind.variable }
            lacks("the records of #{kind.aggregate}") unless variable
            kind.with(records: word(short), given: word("#{short}Ids_given"))
          end

          # The definitions of an operation that is a part of a flow here.
          def parts(operation, called, answers)
            given = [operation.id_name.name, *operation.input.fields.map { |field| field.name.name }]
            allowed = word(part("#{called}_allowed", given).name)
            found = answers.to_h { |answer| ["#{called}_#{answer}", answer] }.to_h do |name, answer|
              [answer, Operations::Answer.new(definition: word(name), open: opens(part(name, given), called, given, nil) { |set| set.form == :constant }.first)]
            end
            return Operations::Parts.new(operation:, allowed:, after: nil, opens: [], keeps: nil, answers: found) if operation.verb == :reads

            after = part("#{called}_after", given)
            keeps = word(part("#{called}_keeps", ["after", *given]).name) if @definitions.key?("#{called}_keeps")
            Operations::Parts.new(operation:, allowed:, after: word(after.name), opens: opens(after, called, given, operation.aggregate) { |set, name| whole?(set, name, operation.aggregate) }, keeps:, answers: found)
          end

          # Takes the calls of that module which this spec writes itself, from their parts, since it has only half of their records. They are
          # known before anything else is asked: neither they nor their values are taken from there.
          def written_here(names)
            @written = names
          end

          # Whether this is a constant whose values this spec has to give. What the halves leave open isn't known yet when this is asked.
          def takes?(constant) = needed.any? { |name| here(name) == constant }

          # Each text that it and the specs which it uses write out, but for one that is only stored in a field.
          def texts
            parts = @units.values.flat_map(&:definitions).flat_map { |one| to_enum(:each_part, one.body).to_a }
            stored = parts.select { |part| part.form == :record }.flat_map(&:parts)
            parts.select { |part| part.form == :text && stored.none? { |one| one.equal?(part) } }.map { |part| part.value.to_s }.uniq
          end

          # What was left open until now, a flow of the module that is written leaves open.
          def own_flows_are_written = @by_own = @opened.keys

          # Each call of that module's own that changes one of these variables: the name of its action there, and the set of each value that
          # it takes, as this spec writes it.
          def calls(variables)
            branches(@definitions["Operations"]&.body || lacks("Operations")).filter_map do |body|
              # escape: Steep has to be told what an empty hash is for.
              takes = {} #: Hash[String, Spec::Expression]
              while body.form == :exists
                takes[body.value.to_s] = body.parts.fetch(0)
                body = body.parts.fetch(1)
              end
              unknown(body, "a branch that is more than one action") unless body.form == :call && body.parts.map(&:value) - takes.keys == []
              next if @written.include?(body.value.to_s) || reached([body.value.to_s]).fetch(:primed, []).none? { |name| variables.include?(here(name)) }

              [body.value.to_s, body.parts.map { |part| [part.value.to_s, written(takes.fetch(part.value.to_s))] }]
            end
          end

          # The values that one of its actions takes inside its body, with \E, each with the size of its set: what couldn't be followed,
          # by the set in its NotFollowed, and anything else by what the block says of the set, as this spec writes it. A set that
          # this spec can't write counts as one value. A call of the action tries each of them.
          def inner(action)
            found = [] #: Array[Actions::Take] # escape: Steep has to be told what an empty list is for.
            each_part(@definitions.fetch(action).body) do |part|
              next unless part.form == :exists

              set = part.parts.fetch(0)
              any = @definitions[set.value.to_s]&.body if set.form == :call && set.parts.empty?
              size = if any && any.value == "NotFollowed" then size_of(any.parts.fetch(1))
                     else
                       begin
                         yield written(set)
                       rescue NoAnswer
                         1
                       end
                     end
              found << Actions::Take.new(parameter: part.value.to_s, set: set.value.to_s, size:)
            end
            found
          end

          # The values that this spec has to give, without those that only say what other modules do to it: here they do it themselves.
          # What this spec's own flows leave open is tried with every value that is tried there: a later part may need any of them. So
          # `parts` comes first, for each part of theirs.
          def borrowed = @borrowed ||= needed.map do |name|
            ours = @opened.select { |set, _| reached([set]).fetch(:constant, []).include?(name) }
            values, ranges = tried(name, every: ours.any?)
            Borrowed.new(name: here(name), type: type(name), values:, ranges:, fields: ours.values.compact.uniq, own: ours.keys.intersect?(@by_own))
          end

          # `Passes == INSTANCE Passes WITH …`, for a spec with these variables and these sets of ids.
          def instance(variables, sets)
            ids = @unit.constants.keys.select { |name| ids?(name) }.map { |name| here(name) }
            given = @unit.variables.keys.map { |name| [name, variables.include?(here(name)) ? here(name) : "<<>>"] }
            given += @unit.constants.keys.map do |name|
              if name == Connection::Links::OTHERS then [name, (sets - ids).then { |rest| rest.empty? ? "{}" : rest.join(" \\cup ") }]
              else [name, (ids?(name) ? sets.include?(here(name)) : needed.include?(name)) ? here(name) : "{}"]
              end
            end
            "#{@name} == INSTANCE #{@name} WITH #{given.map { |name, value| "#{name} <- #{value}" }.join(",\n  ")}"
          end

          # Its rules about records that this spec has too.
          def rules(variables) = asked.select { |rule| about?(rule, variables) }

          # What is in its files and isn't used or checked here, as sentences. What an export writes by itself isn't named.
          def unchecked(variables)
            rules = asked.reject { |rule| about?(rule, variables) }.map { |rule| "INVARIANT #{rule}" }
            limit = @definitions["Within_steps"]&.body
            rules << "CONSTRAINT Within_steps with more than a number of steps" if limit && !steps?(limit)
            (rules + @settings.others).map { |one| "#{@settings.file} has #{one}, which isn't checked here." } +
              own.flat_map { |unit| unit.assumptions.reject { |one| exported?(one.body) }.map { |one| "#{@files.fetch(unit.name)}:#{one.line} has an ASSUME of its own, which isn't checked here." } } +
              idle
          end

          # What it says that other modules do, such as its half of a flow, each with its line. This spec has that from somewhere else.
          def environment
            branches(@definitions["Environment"]&.body || lacks("Environment")).map do |body|
              body = body.parts.fetch(1) while body.form == :exists
              "  #{@file}:#{@definitions[body.value.to_s]&.line || body.line}: #{body.value}"
            end
          end

          def limits
            @limits ||= begin
              found = @definitions.keys.grep(LIMIT).map { |name| Limit.new(value: limit(name), name:, small: small(replaced(name))) }
              found.each { |one| one.small&.then { |small| refuse_small(one.name, small) unless in_order?(one.value, small, found) } }
            end
          end

          # The small numbers that its .cfg gives to a spec that it uses itself. Here they are never smaller.
          def handed_on = @settings.given.values.select { |one| one.of && one.of != @name }.map { |one| Limit.new(value: written_in(one.name), name: one.name, small: small(one)) }

          # The numbers that it compares and counts with as they are, and those of them that it compares the length of a text with.
          # Those of its requirements too: they are about the same values.
          def plain = numbers(own).first
          def lengths = numbers(own).last

          # The variables that it says nothing of.
          def silent(variables) = variables - @unit.variables.keys.map { |name| here(name) }

          def word(name) = @definitions.key?(name) ? "#{@name}!#{name}" : lacks(name)

          # What this spec calls a variable or a constant of that one.
          def here(name)
            small = name.match?(/\A[a-z]/)
            as = ->(home) { small ? Connection::Links.snake(home) : home }
            return name if name == Connection::Links::OTHERS

            # What a third module has goes by the same name here. None of it is this spec's own: the two would use each other.
            third = @homes.any? { |home| home != @name && name.start_with?("#{as.call(home)}_") && (small || ids?(name)) }
            third ? name : "#{as.call(@name)}_#{name}"
          end

          private

          def ids?(name) = name.match?(Connection::Links::IDS)

          def lacks(what)
            raise NoAnswer.new("#{@file} has no #{what}, and this spec needs it from there.", "add it to that file, or write this one where no spec of #{@name} is.")
          end

          # A name that its .cfg has and its .tla doesn't.
          def undefined(name, line, correct)
            raise NoAnswer.new("#{@settings.file}:#{line}: it names #{name}, which #{@file} doesn't define.", "#{correct}, or define it in #{@file}.")
          end

          def defined(given) = @definitions[given.value.to_s] || undefined(given.value, given.line, "name another one there")

          def unknown(expression, what)
            unit = own.find { |one| one.definitions.any? { |definition| to_enum(:each_part, definition.body).any? { |part| part.equal?(expression) } } } || @unit
            raise NoAnswer.new("#{@files.fetch(unit.name)}:#{expression.line}: Pinky can't use this in another spec yet: #{what}.", "write it the way that pnk export tla does.")
          end

          def unread(given, what)
            raise NoAnswer.new("#{@settings.file}:#{given.line}: Pinky can't use this for another spec yet: #{what}.", "write it the way that pnk export tla does.")
          end

          # A definition that takes the state before, and then what the code gives, by name: two that change places would be swapped here.
          def part(name, given)
            definition = @definitions[name] || lacks(name)
            takes = definition.parameters.drop(1).map { |one| one.sub(/__\d+\z/, "") }
            same = takes.first(given.size) == given && takes.drop(given.size).all? { |one| one.start_with?("any_") }
            return definition if same

            raise NoAnswer.new("#{@file}:#{definition.line}: #{name} takes #{definition.parameters.join(", ")}, and the code gives #{["before", *given].join(", ")}.",
                               "give it those, in that order.")
          end

          # The files of this spec: its own, what it EXTENDS and its requirements, and not the specs of other modules.
          def own
            @own ||= [@unit].tap do |found|
              found.each { |unit| found.concat([*unit.extends, *unit.instances.map(&:of)].uniq.filter_map { |name| @units[name] unless @homes.include?(name) } - found) }
            end
          end

          # A module, and those whose names it has as if they were its own.
          def seen(unit) = [unit, *[*unit.extends, *unit.instances.reject(&:name).map(&:of)].filter_map { |name| @units[name] }.flat_map { |other| seen(other) }]

          # What nothing uses, and no .cfg lists: a rule there is checked by nobody.
          def idle
            named = @definitions.keys.select { |name| name.match?(LIMIT) || name.end_with?("Ids_given") || @unit.variables.key?(Connection::Links.snake(name)) }
            named += @settings.given.values.filter_map { |one| one.value.to_s if one.arrow }
            used = reached([*WRITTEN, *named, *@settings.rules.keys, *@settings.others.map { |one| one.split.last.to_s }]).fetch(:definition, [])
            called = @definitions.keys.filter_map { |name| name.delete_suffix("_allowed") if name.end_with?("_allowed") }
            left = own.flat_map do |unit|
              found = unit.definitions.reject { |one| used.include?("#{unit.name}!#{one.name}") || called.any? { |part| part?(one, part) } }
              found.map { |one| placed(unit, one) }
            end
            after, rules = left.partition { |one| postconditions.include?(one) }
            constants = @unit.constants.keys.reject { |name| ids?(name) || name == Connection::Links::OTHERS } - reached(@definitions.keys).fetch(:constant, [])
            [("Nothing uses these and no .cfg lists them, so nothing checks what they say: #{rules.join(", ")}." if rules.any?),
             ("Postconditions that aren't checked here, and that pnk spec will check (#180): #{after.join(", ")}." if after.any?),
             *constants.map { |name| "#{@file}:#{@unit.constants.fetch(name)} has a constant #{name} that nothing uses." },
             ("#{@file} doesn't use #{@name}Requirements.tla, which is beside it, so nothing checks the rules there." if @unused)].compact
          end

          def placed(unit, definition) = "#{definition.name} (#{@files.fetch(unit.name)}:#{definition.line})"

          # Its postconditions, which an export writes too. Each is about a call that this spec offers: an action of its Operations, or a part.
          # Under any other name it is a rule that nobody checks, as RFC 0016 has no such postcondition.
          def postconditions
            @postconditions ||= begin
              actions = branches(@definitions["Operations"]&.body || lacks("Operations")).map do |body|
                body = body.parts.fetch(1) while body.form == :exists
                body.value.to_s if body.form == :call
              end
              parts = @definitions.keys.filter_map { |name| name.delete_suffix("_after") if name.end_with?("_after") }.select { |name| @definitions.key?("#{name}_allowed") }
              names = [*actions.compact, *parts].map { |name| "#{name}_ensures" }
              @unit.definitions.select { |one| names.include?(one.name) && one.parameters.any? }.map { |one| placed(@unit, one) }
            end
          end

          # Whether this is one of the definitions that an operation has for flows. A flow that this spec doesn't have may use it.
          def part?(definition, called)
            return true if ["#{called}_allowed", "#{called}_after", "#{called}_keeps"].include?(definition.name) || definition.name.start_with?("#{called}_any_")

            definition.name.start_with?("#{called}_") && !definition.name.end_with?("_ensures") && definition.parameters.first == "before"
          end

          # The rules that its .cfg lists. This spec has a Fields of its own, which says all that an export writes in that one, and nothing
          # that a person added there.
          def asked = @settings.rules.keys.reject { |rule| rule == "Fields" && @definitions[rule]&.then { |one| conditions(one.body).all? { |condition| typed?(condition) } } }

          # Whether this is `\A pass_id \in DOMAIN pass : pass[pass_id] \in Pass`, with the set of that record and no other.
          def typed?(condition)
            return false unless condition.form == :all

            ids = condition.parts.fetch(0)
            inside = condition.parts.fetch(1)
            return false unless ids.value == "DOMAIN" && inside.value == "\\in"

            variable = ids.parts.fetch(0)
            record = inside.parts.fetch(0)
            set = inside.parts.fetch(1)
            return false unless record.form == :apply && set.form == :call

            return false unless record.parts.map { |part| [part.form, part.value] } == [[:variable, variable.value], [:parameter, condition.value]]

            # The records of a third module have their set in its spec. One that is written here is this spec's own.
            sets = here(variable.value.to_s) == variable.value ? [set.value.to_s].grep(/!/) : @definitions.keys.grep(/\A[A-Z]/)
            sets.select { |name| Connection::Links.snake(name.tr("!", "_")) == variable.value } == [set.value]
          end

          # Whether this is `TLCGet("level") <= 5`. How many steps are tried is for each spec to say.
          def steps?(body) = body.value == "<=" && body.parts.fetch(0).value == "TLCGet" && body.parts.fetch(1).form == :number

          # Whether an export writes such an ASSUME: the type of a constant, or that no two sets of ids share one. This spec has its own.
          # TLC checks none of a spec that is used.
          def exported?(body)
            return body.parts.fetch(0).form == :constant && TYPES.include?(body.parts.fetch(1).value) if body.value == "\\subseteq"
            return false unless body.value == "="

            both, none = body.parts.fetch(0), body.parts.fetch(1)
            both.value == "\\cap" && none.form == :set && none.parts.empty? &&
              to_enum(:each_part, both).all? { |part| part.form == :constant ? ids?(part.value.to_s) || part.value == Connection::Links::OTHERS : %w[\\cap \\cup].include?(part.value) }
          end

          def about?(rule, variables)
            undefined(rule, @settings.rules.fetch(rule), "take it out there") unless @definitions.key?(rule)
            reached([rule]).fetch(:variable, []).all? { |name| variables.include?(here(name)) }
          end

          def written_in(name) = name[LIMIT, 2].to_i * (name[LIMIT, 1] ? -1 : 1)

          # What a Limit_… stands for. Its name says so too, and this spec takes it by its name.
          def limit(name)
            body = @definitions.fetch(name).body
            written_in(name).tap { |value| unknown(body, "a #{name} that isn't #{value}") unless count(body) == value }
          end

          def count(body)
            value = body.value
            return value if body.form == :number && value.is_a?(Integer)
            return written_in(body.value.to_s) if body.form == :call && body.value.to_s.match?(LIMIT)

            parts = body.parts.filter_map { |part| count(part) }
            return if body.form != :operator || !%w[+ - *].include?(body.value) || parts.size < body.parts.size

            parts.size == 1 ? -parts.fetch(0) : parts.reduce(body.value.to_s.to_sym)
          end

          # What the .cfg puts in the place of a limit, for every module or for this one.
          def replaced(name) = @settings.given[name] || @settings.given["#{name} of #{@name}"]

          # The number that the .cfg puts in the place of a limit.
          def small(given)
            return unless given

            value = given.arrow ? defined(given).then { |one| count(one.body) } : given.value
            value.is_a?(Integer) ? value : unread(given, "a value for #{given.name} that isn't a number")
          end

          # Whether a small number is on the same side of every other number there as the real one.
          def in_order?(value, small, all)
            length = value.abs <= Numbers::MOST
            plain, lengths = numbers([@unit])
            others = (length ? lengths : plain).map { |one| [one, one] } + all.filter_map { |one| one.small&.then { |its| [one.value, its] if (one.value.abs <= Numbers::MOST) == length } }
            others.all? { |other, its| (value <=> other) == (small <=> its) }
          end

          def refuse_small(name, small)
            given = replaced(name) || raise(ArgumentError, "no value for #{name}")
            raise NoAnswer.new("#{@settings.file}:#{given.line}: #{small} stands for #{name}, and it isn't on the same side of the other numbers in #{@file} as #{written_in(name)}.",
                               "give each limit there a small number that keeps their order.")
          end

          # The numbers in these files, and those of them that a length is compared with.
          def numbers(units)
            @numbers[units.map(&:name)] ||= begin
              tried = @settings.given.values.filter_map { |one| one.value.to_s if one.arrow }
              parts = units.flat_map(&:definitions).reject { |one| one.name.match?(LIMIT) || tried.include?(one.name) }.flat_map { |one| to_enum(:each_part, one.body).to_a }
              all = parts.filter_map { |part| count(part) if part.form == :number || (part.value == "-" && part.parts.size == 1 && part.parts.fetch(0).form == :number) }
              lengths = parts.select { |part| part.form == :operator && part.parts.any? { |one| one.value == "Len" } }.flat_map(&:parts).filter_map { |one| count(one) if one.form == :number }
              [all.uniq, lengths.uniq]
            end
          end

          # What a definition takes last, for what the prover couldn't follow: each from the set of its name.
          # The block says whether such a set has every value that it may: a narrower one would hide what the part can do.
          def opens(definition, called, given, aggregate)
            definition.parameters.drop(given.size + 1).map do |parameter|
              set = word("#{called}_#{parameter}")
              field = aggregate&.fields&.find { |one| one.name.name == parameter.delete_prefix("any_") }
              @opened["#{called}_#{parameter}"] = ([aggregate, field] if aggregate && field)
              body = @definitions.fetch("#{called}_#{parameter}").body
              unknown(body, "#{called}_#{parameter} isn't NotFollowed with every value that it may be") unless body.value == "NotFollowed" && yield(body.parts.fetch(1), parameter.delete_prefix("any_"))

              Operations::Open.new(parameter:, set:, size: size_of(body.parts.fetch(1)))
            end
          end

          # How many values a set of that spec has, as Actions::Take says it: a constant's, by its name here, a number, or nil for any ids.
          def size_of(set)
            set = set.parts.fetch(0) if set.form == :operator && set.value == "\\cap"
            case set.form
            when :constant then here(set.value.to_s)
            when :set then set.parts.size
            end
          end

          # Whether a set has every value of this field: the constant for it, within the field's limits, or each status.
          def whole?(set, name, aggregate)
            field = aggregate.fields.find { |one| one.name.name == name }
            return set.form == :set && set.parts.map(&:value).sort == aggregate.machine&.statuses.to_a.map(&:to_s).sort unless field
            return true if set.form == :constant
            return false unless set.value == "\\cap" && set.parts.fetch(0).form == :constant

            # Such a set changes only beside a number that is written in it.
            limits = set.parts.fetch(1)
            ends = [0, field.min, field.max, *to_enum(:each_part, limits).filter_map { |part| count(part) }].compact
            ends.flat_map { |one| [one - 1, one, one + 1] }.all? { |one| within?(limits, one) == ((field.min || one)..(field.max || one)).cover?(one) }
          end

          def within?(set, number)
            sides = set.parts
            case set.value
            when "Int" then true
            when "Nat" then number >= 0
            when ".." then number.between?(count(sides.fetch(0)) || unknown(set, "such a limit"), count(sides.fetch(1)) || unknown(set, "such a limit"))
            when "\\" then within?(sides.fetch(0), number) && !within?(sides.fetch(1), number)
            when "\\cup" then sides.any? { |side| within?(side, number) }
            else set.form == :set ? sides.any? { |side| count(side) == number } : unknown(set, "such a limit")
            end
          end

          def branches(body)
            return [body] unless body.form == :operator && %w[FALSE \\/].include?(body.value)

            body.parts.flat_map { |part| branches(part) }
          end

          def written(set)
            case set.form
            when :parameter then set.value.to_s
            when :constant, :variable then here(set.value.to_s)
            # A name of a third spec is the same here: this one uses it too, since it has those records.
            when :call then set.value == "AnyId_given" || set.value.to_s.include?("!") ? set.value.to_s : word(set.value.to_s)
            when :set then "{#{set.parts.map { |part| written(part) }.join(", ")}}"
            when :operator
              parts = set.parts.map { |part| part.form == :operator && part.value != "DOMAIN" ? "(#{written(part)})" : written(part) }
              return "DOMAIN #{parts.first}" if set.value == "DOMAIN"

              %w[\\ \\cup].include?(set.value) ? parts.join(" #{set.value} ") : unknown(set, "a set made with #{set.value}")
            else unknown(set, "such a set of values")
            end
          end

          # The name of the action in a branch.
          def action(body)
            body = body.parts.fetch(1) while body.form == :exists
            body.value.to_s
          end

          # The constants that something else than the environment asks for.
          def needed
            @needed ||= begin
              theirs = branches(@definitions["Environment"]&.body || lacks("Environment")).map { |body| action(body) } + @written
              asked = reached(@definitions.keys.reject { |name| LISTS.include?(name) || theirs.include?(name) || theirs.any? { |one| name == "#{one}_ensures" } })
              # A call that this spec writes itself has values of its own here.
              taken = branches(@definitions["Operations"]&.body || lacks("Operations")).reject { |body| @written.include?(action(body)) }
              values = asked.fetch(:constant, []) + taken.flat_map { |body| to_enum(:each_part, body).select { |part| part.form == :constant }.map { |part| part.value.to_s } }
              @unit.constants.keys.select { |name| values.include?(name) && !ids?(name) && name != Connection::Links::OTHERS }
            end
          end

          # The variables and the constants that these definitions ask for, by this spec's names, and the definitions that they use.
          def reached(names) = names.flat_map { |name| reads(@unit, name) }.uniq.group_by(&:first).transform_values { |all| all.map(&:last) }

          # The same for one name of a module, also in another file, as pairs.
          def reads(unit, name)
            @reads[[unit.name, name]] ||= begin
              first, rest = name.split("!", 2)
              instance = unit.instances.find { |one| one.name == first } if rest
              definition = unit.definitions.find { |one| one.name == name }
              if instance then given(instance, rest.to_s)
              elsif definition
                parts = to_enum(:each_part, definition.body).to_a
                called = parts.select { |part| part.form == :call }.flat_map { |part| reads(unit, part.value.to_s) }
                # escape: Steep takes a pair for an Array of either.
                itself = [:definition, "#{unit.name}!#{name}"] #: [Symbol, String]
                ([itself] + named(parts) + called).uniq
              else
                (unit.extends.filter_map { |other| @units[other]&.then { |one| reads(one, name) } } + unit.instances.reject(&:name).map { |one| given(one, name) }).find(&:any?) || []
              end
            end
          end

          # What a name of a module asks for that is used with INSTANCE, in the names of the one that uses it.
          def given(instance, name)
            reads(@units.fetch(instance.of), name).flat_map do |form, asked|
              value = instance.with[asked] if form != :definition
              next named(to_enum(:each_part, value).to_a, primed: form == :primed) if value

              # escape: the same.
              itself = [form, asked] #: [Symbol, String]
              [itself]
            end
          end

          # What these expressions name that a module declares, as pairs.
          def named(parts, primed: false) = parts.select { |part| ASKED.include?(part.form) }.map { |part| [primed ? :primed : part.form, part.value.to_s] }

          def each_part(expression, &)
            yield expression
            expression.parts.each { |part| each_part(part, &) }
            expression.definitions.each { |one| each_part(one.body, &) }
          end

          # The type that every ASSUME about a constant says. One that says more would hide what a call does with the rest.
          def type(name)
            about = @unit.assumptions.flat_map { |one| conditions(one.body) }.select { |body| to_enum(:each_part, body).any? { |part| part.form == :constant && part.value == name } }
            wrong = about.find { |body| body.value != "\\subseteq" || body.parts.fetch(0).value != name || !TYPES.include?(body.parts.fetch(1).value) }
            return about.fetch(0).parts.fetch(1).value.to_s if about.any? && !wrong

            where, why = wrong ? ["#{@file}:#{wrong.line}", "is narrower than its type"] : [@file, "is missing"]
            raise NoAnswer.new("#{where}: the ASSUME of #{name} #{why}.", "#{Connection::Calls::ASSUMES}.")
          end

          def conditions(body) = body.form == :operator && body.value == "/\\" ? body.parts.flat_map { |part| conditions(part) } : [body]

          # Its own values to try, the small ones first, and those that are left out, as words.
          def tried(name, every:)
            given = @settings.given[name]
            raise NoAnswer.new("#{@settings.file} has no values for #{name}, and this spec needs them.", "add them to that file.") unless given

            all = given.arrow ? listed(defined(given).body) : given.value
            unread(given, "no value for #{name}, or something else than a set") unless all.is_a?(Array) && all.any?
            return [ids(name, given, all), []] if type(name) == "AnyId"

            unread(given, "a value for #{name} that isn't a number or a text") unless all.all? { |one| one.is_a?(Integer) || one.is_a?(String) || one.is_a?(Range) }
            # escape: Steep has to be told what these empty lists are for.
            words = [] #: Array[String]
            # escape: the same.
            ranges = [] #: Array[Range[Integer]]
            all.each { |one| one.is_a?(String) ? words << one : ranges << (one.is_a?(Range) ? one : (one..one)) }
            near = ranges.uniq.flat_map do |range|
              next range.to_a if every && range.end - range.begin < LONGEST

              [(-SMALL..SMALL), (range.begin..range.begin + 2), (range.end - 2..range.end)].flat_map(&:to_a).select { |one| range.cover?(one) }
            end.uniq
            # The smallest three too: with a limit such as at least 10, a call that is only given 9 would never run.
            small = every ? near : near.select { |one| one.abs <= SMALL } | near.min_by(3, &:abs)
            values = words + small.sort_by { |one| [one <= 0 ? 1 : 0, one.abs] }
            [values.each_with_index.map { |one, at| Values::Value.new(value: one, rank: at, asked: [one.inspect]) }, ranges.uniq.sort_by(&:begin)]
          end

          # Ids go by the name of their variable, such as pass_id_1 there and passes_pass_id_1 here.
          def ids(name, given, all)
            all.each_with_index.map do |found, at|
              unread(given, "a value for #{name} that isn't an id") unless found.is_a?(Values::Named)

              id = found.name == Values::OTHER ? found.name : here(found.name)
              Values::Value.new(value: Values::Named.new(name: id), rank: at, asked: [id])
            end
          end

          # `{0, 1, "a"}`, `0..5`, or several of those, in a definition.
          def listed(set)
            return set.parts.map { |part| literal(part) } if set.form == :set
            return set.parts.flat_map { |part| listed(part) } if set.form == :operator && set.value == "\\cup"
            return unknown(set, "values that aren't written out") unless set.form == :operator && set.value == ".."

            low, high = set.parts.map { |part| literal(part) }
            unknown(set, "a range that has no number in it") unless low.is_a?(Integer) && high.is_a?(Integer) && low <= high
            [low..high]
          end

          def literal(part)
            value = part.form == :text ? part.value : count(part)
            value.is_a?(Integer) || value.is_a?(String) ? value : unknown(part, "a value that isn't a number or a text")
          end
        end
      end
    end
  end
end
