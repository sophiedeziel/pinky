# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # A spec that this one uses, as its file says it is: a person may have changed it since it was exported. What this spec takes from it
        # goes by its name there, such as Passes!UseRides_after, and nothing of it is written again (RFC 0016, "Flows").
        class Used
          # A constant of that spec whose values this one has to give: its name here, the set of its type, the values to try, and those of
          # that spec's own .cfg that are left out.
          Borrowed = Data.define(:name, :type, :values, :missed)
          # The numbers to try for what the other module does by itself. Large ones multiply past what TLC can hold.
          SMALL = 2
          # Where a spec says what other modules do.
          ENVIRONMENT = %w[Environment Next].freeze
          # What an ASSUME may say of a value: its type, and nothing narrower.
          TYPES = %w[Int STRING AnyId].freeze
          private_constant :SMALL, :ENVIRONMENT, :TYPES

          attr_reader :name, :file

          # `file` is the app's name for the spec, `unit` what it says, and `values` the lines of its .cfg. `homes` are the names of all
          # modules, as a spec writes them, and `home` that of the spec that is written.
          def initialize(file, unit, values, home:, homes:)
            @file = file
            @unit = unit
            @name = unit.name
            @values = values
            @home = home
            @homes = homes.sort_by { |one| [-one.size, one] }
            @definitions = unit.definitions.to_h { |one| [one.name, one] }
          end

          # How this spec calls one of its aggregates.
          def kind(kind, short)
            variable = @unit.variables.keys.find { |one| here(one) == kind.variable }
            lacks("the records of #{kind.aggregate}") unless variable
            kind.with(records: word(short), given: word("#{short}Ids_given"))
          end

          # The definitions of an operation that is a part of a flow here.
          def parts(operation, called, answers)
            given = 2 + operation.input.fields.size
            allowed = part("#{called}_allowed", given)
            found = answers.to_h { |answer| ["#{called}_#{answer}", answer] }.to_h do |name, answer|
              definition = @definitions[name] || lacks(name)
              [answer, Operations::Answer.new(definition: word(name), open: opens(definition, called, given).first)]
            end
            return Operations::Parts.new(operation:, allowed:, after: nil, opens: [], keeps: nil, answers: found) if operation.verb == :reads

            after = @definitions["#{called}_after"] || lacks("#{called}_after")
            keeps = word("#{called}_keeps") if @definitions.key?("#{called}_keeps")
            Operations::Parts.new(operation:, allowed:, after: word(after.name), opens: opens(after, called, given), keeps:, answers: found)
          end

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
              next if reached([body.value.to_s]).fetch(:primed, []).none? { |name| variables.include?(here(name)) }

              [body.value.to_s, body.parts.map { |part| [part.value.to_s, written(takes.fetch(part.value.to_s))] }]
            end
          end

          # The values that this spec has to give, without those that only say what other modules do to it: here they do it themselves.
          def borrowed = @borrowed ||= needed.map do |name|
            values, missed = tried(name)
            Borrowed.new(name: here(name), type: type(name), values:, missed:)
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
          def rules(variables)
            @values.drop_while { |line| line != "INVARIANTS" }.drop(1).take_while { |line| line.start_with?("  ") }.map(&:strip).select do |rule|
              rule != "Fields" && @definitions.key?(rule) && reached([rule]).fetch(:variable, []).all? { |name| variables.include?(here(name)) }
            end
          end

          # The numbers that its .cfg puts a small one in the place of.
          def limits = @values.filter_map { |line| line[/\A  Limit_(minus_)?(\d+) /] && [Regexp.last_match(2).to_i * (Regexp.last_match(1) ? -1 : 1), line[/Limit_\w+/].to_s] }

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

          def unknown(expression, what)
            raise NoAnswer.new("#{@file}:#{expression.line}: Pinky can't use #{what} in another spec yet.", "write it the way that pnk export tla does.")
          end

          def part(name, given)
            definition = @definitions[name] || lacks(name)
            unknown(definition.body, "#{name} with #{definition.parameters.size} values, where the code gives #{given}") if definition.parameters.size != given
            word(name)
          end

          # What a definition takes last, for what the prover couldn't follow: each from the set of its name.
          def opens(definition, called, given)
            definition.parameters.drop(given).map { |parameter| Operations::Open.new(parameter:, set: word("#{called}_#{parameter}")) }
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

          # The constants that something else than the environment asks for.
          def needed
            @needed ||= begin
              theirs = branches(@definitions["Environment"]&.body || lacks("Environment")).map do |body|
                body = body.parts.fetch(1) while body.form == :exists
                body.value.to_s
              end
              asked = reached(@definitions.keys.reject { |name| ENVIRONMENT.include?(name) || theirs.include?(name) || theirs.any? { |one| name == "#{one}_ensures" } })
              @unit.constants.keys.select { |name| asked.fetch(:constant, []).include?(name) && !ids?(name) && name != Connection::Links::OTHERS }
            end
          end

          # The variables and the constants that these definitions ask for, through those that they use.
          def reached(names)
            seen = names.dup
            found = seen.each_with_object(Hash.new { |all, form| all[form] = [] }) do |name, all|
              definition = @definitions[name] or next
              each_part(definition.body) do |part|
                all[part.form] |= [part.value.to_s] if %i[variable constant primed].include?(part.form)
                seen << part.value.to_s if part.form == :call && !seen.include?(part.value.to_s)
              end
            end
            found.to_h
          end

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

          # Its own values to try, the small ones first, and those that are left out.
          def tried(name)
            line = @values.find { |one| one.match?(/\A  #{name} (=|<-) /) } || lacks("values for #{name} in its .cfg")
            return [ids_in(line), []] if type(name) == "AnyId"

            set = line[/ <- (\w+)\z/, 1]
            all = set ? (@definitions[set] || lacks(set)).body.parts.map { |part| literal(part) } : listed(line)
            numbers = all.filter_map { |one| one if one.is_a?(Integer) }
            words = all.filter_map { |one| one if one.is_a?(String) }
            # The smallest three too: with a limit such as at least 10, a call that is only given 9 would never run.
            small = numbers.select { |one| one.abs <= SMALL } | numbers.min_by(3, &:abs)
            values = words + small.sort_by { |one| [one <= 0 ? 1 : 0, one.abs] }
            [values.each_with_index.map { |one, at| Values::Value.new(value: one, rank: at, asked: [one.inspect]) }, (numbers - small).sort]
          rescue ArgumentError
            raise NoAnswer.new("Pinky can't read the values for #{name} in the .cfg of #{@file}.", "write them as a set of numbers or texts.")
          end

          # Ids go by the name of their variable, such as pass_id_1 there and passes_pass_id_1 here.
          def ids_in(line)
            line[/\{(.*)\}/, 1].to_s.scan(/\w+/).each_with_index.map do |found, at|
              id = found.to_s
              Values::Value.new(value: Values::Named.new(name: id == Values::OTHER ? id : here(id)), rank: at)
            end
          end

          # `{0, 1, "a"}` in a .cfg.
          def listed(line)
            line[/\{(.*)\}/, 1].to_s.scan(/"[^"]*"|-?\w+/).map do |found|
              text = found.to_s
              text.start_with?('"') ? text.delete('"') : Integer(text)
            end
          end

          def literal(part)
            value = part.value
            return value if value.is_a?(Integer) || (part.form == :text && value.is_a?(String))

            number = part.parts.first&.value if part.form == :operator && value == "-" && part.parts.size == 1
            number.is_a?(Integer) ? -number : unknown(part, "a value that isn't a number or a text")
          end
        end
      end
    end
  end
end
