# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # Writes the states of the aggregates: the sets of their records, their rules, and any record of another module's.
        class Records
          def initialize(scope)
            @scope = scope
            @values = {}
            @rules = {}
          end

          # `Sailing == [capacity: 1..500, …]`, for each aggregate.
          def write_sets
            @scope.kinds.each_value do |kind|
              next if @scope.used_for(kind.aggregate)

              fields = kind.aggregate.fields.to_h { |field| [field.name, @scope.range(field)] }
              @scope.define(kind.records, [], set(kind.aggregate, fields))
            end
          end

          # `Fields`, and each invariant as a definition of its own. Their names go in the .cfg.
          def write_invariants
            fields = @scope.kinds.values.map { |kind| "\\A #{kind.id} \\in DOMAIN #{kind.variable} : #{kind.variable}[#{kind.id}] \\in #{kind.records}" }
            [@scope.define("Fields", [], fields.size == 1 ? fields.fetch(0) : Formula.lines("/\\", fields)),
             *@scope.kinds.values.reject { |kind| @scope.used_for(kind.aggregate) }.flat_map { |kind| kind.aggregate.invariants.each_with_index.map { |rule, at| invariant(kind, rule, at) } }]
          end

          # The values to try for a field of an aggregate, within its limits, as a set.
          def values(aggregate, field)
            @scope.plain! if field.type == Id
            name = "#{@scope.kinds.fetch(aggregate).records}_#{field.name}"
            constant = @values[[aggregate, field]] ||= @scope.constant(name, field, hints(aggregate, field), within: true)
            @scope.tried(constant, field)
          end

          # The constant of `values`, once it is written.
          def constant(aggregate, field) = @values.fetch([aggregate, field])

          # Whether a rule reads this field. `status` is the name of the status.
          def self.reads?(tree, field, status)
            Tree.conditions(tree).any? do |asked|
              next field == status unless asked.is_a?(Prover::Term::Application)

              Formula.unknowns(asked).any? { |name| [:"before #{field}", :"before #{field}, its characters"].include?(name) }
            end
          end

          # One rule, about a record.
          def rule(aggregate, rule, record)
            subject = Subject.state("before", aggregate)
            formula = Formula.new(@scope.numbers).give(subject) { |name| "#{record}.#{name}" }
            tree = @scope.code.invariants(aggregate).fetch(rule).tree
            formula.truth(@scope.sayable(tree, [subject], "a rule of #{aggregate}: #{rule.sentence.inspect}", @scope.code.place(rule)))
          end

          # The set of its statuses.
          def self.statuses(machine) = "{#{machine.statuses.map { |status| Formula.status(status) }.join(", ")}}"

          # A definition that says whether one record keeps every rule of its aggregate, or nil when it has none.
          def rules(aggregate)
            return if aggregate.invariants.empty?

            @rules[aggregate] ||= begin
              record = @scope.names.inside.take("record")
              body = Formula.list("/\\", aggregate.invariants.map { |rule| [rule(aggregate, rule, record), rule.sentence] })
              @scope.define(@scope.names.take("#{@scope.kinds.fetch(aggregate).records}_rules"), [record], body)
            end
          end

          # Whatever else other modules do to the records of theirs that this spec has: any of them change at once, each to
          # any record that its rules allow (RFC 0016, "Exporting a slice"). `levels` says whether each rule is proved. It gives
          # how many values each field of such a record has: a number, or a constant's name.
          def write_neighbours(levels)
            kinds = @scope.neighbours.map { |aggregate| @scope.kinds.fetch(aggregate) }
            names = @scope.names.inside
            changed = kinds.to_h { |kind| [kind, names.take("#{kind.variable}_ids")] }
            new = kinds.to_h { |kind| [kind, names.take("new_#{kind.variable}")] }
            ids = changed.map { |kind, set| "#{set} \\in SUBSET #{kind.ids}" }.join(",\n     ")
            records = kinds.map { |kind| "#{new.fetch(kind)} \\in [#{changed.fetch(kind)} -> #{write_any(kind)}]" }.join(",\n       ")
            all = kinds.filter_map do |kind|
              rules = rules(kind.aggregate)
              "\\A #{kind.id} \\in #{changed.fetch(kind)} : #{rules}(#{new.fetch(kind)}[#{kind.id}])" if rules
            end
            one = names.take("id")
            made = ["AnyId_given", *changed.values].join(" \\cup ")
            all += kinds.flat_map do |kind|
              plain = kind.aggregate.fields.select { |field| field.type == Id }
              plain.map { |field| "\\A #{one} \\in #{changed.fetch(kind)} : #{new.fetch(kind)}[#{one}].#{field.name} \\in #{made}" }
            end
            all += kinds.map { |kind| "#{kind.variable}' = #{new.fetch(kind)} @@ #{kind.variable}" }
            all << Records.unchanged(@scope.kinds.values - kinds)
            body = "\\E #{ids} :\n  \\E #{records} :\n    #{Formula.lines("/\\", all).gsub("\n", "\n    ")}"
            @scope.define("Neighbours_change", [], body, comment: neighbours(kinds, levels))
            kinds.to_h { |kind| [kind, sizes(kind.aggregate)] }
          end

          def self.unchanged(kinds) = "UNCHANGED #{kinds.size == 1 ? kinds.fetch(0).variable : "<<#{kinds.map(&:variable).join(", ")}>>"}"

          # What is asked of this field alone in the rules of its aggregate and in the guards that read it, and values from states that keep them all. Those from
          # which a flow can go ahead come first: with none, it would never run.
          def hints(aggregate, field)
            rules = @scope.code.invariants(aggregate).to_h { |rule, found| [rule.sentence, found.tree] }
            using = @scope.slice.flows.flat_map { |flow| flow.parts.map(&:operation) }.uniq.select { |one| one.aggregate == aggregate && one.verb != :creates }
            states = using.filter_map { |operation| @scope.code.passing(operation)&.first } + @scope.code.allowed(aggregate)
            examples = field.type == Id ? kinds_of(aggregate, field) : Values.often(states.map { |values| values.fetch(field.name) })
            trees = rules.values + using.flat_map { |operation| @scope.code.guards(operation).values.map(&:tree) }
            Values::Hints.new(at: Values.about(trees, "before", field), examples:, judges: Values.judges(rules, "before", field))
          end

          private

          # `Passes_Pass_any`: the records that TLC tries for another module's aggregate.
          def write_any(kind)
            fields = kind.aggregate.fields.to_h { |field| [field.name, values(kind.aggregate, field)] }
            @scope.define(@scope.names.take("#{kind.records}_any"), [], set(kind.aggregate, fields))
          end

          def sizes(aggregate)
            [*aggregate.fields.map { |field| @values[[aggregate, field]] }, *aggregate.machine&.statuses&.size]
          end

          def set(aggregate, fields)
            machine = aggregate.machine
            fields = { **fields, machine.name => Records.statuses(machine) } if machine
            # TLA+ has no record without fields.
            raise NoAnswer.new("#{aggregate} has no field and no status, and TLA+ has no such record.", "give it a field, or export another aggregate.") if fields.empty?

            line = "[#{fields.map { |name, set| "#{Names.check(name.name)}: #{set}" }.join(", ")}]"
            line.size > 100 ? line.gsub(/, (?=\w+: )/, ",\n ") : line
          end

          # The aggregates that a plain id in this field names, as the flows use it: a later part takes what one answers from the
          # field as its own id. A field that a guard compares with another one names the same.
          def kinds_of(aggregate, field)
            linked = [Scope::Origin.new(aggregate:, field: field.name)]
            linked.each { |one| linked.concat(same_ids.select { |pair| pair.include?(one) }.flatten - linked) }
            @scope.slice.flows.flat_map do |flow|
              flow.parts.filter_map do |part|
                source = part.takes[part.operation.id_name]
                part.operation.aggregate if source.is_a?(Slice::Answered) && linked.include?(@scope.origin(flow.parts, source))
              end
            end.uniq & @scope.kinds.keys
          end

          # The pairs of fields that a guard of a flow's part compares: its own, and one that an earlier part answered.
          def same_ids
            @same_ids ||= @scope.slice.flows.flat_map do |flow|
              flow.parts.flat_map do |part|
                asked = @scope.code.guards(part.operation).values.flat_map { |found| Tree.conditions(found.tree) }.uniq
                asked.filter_map do |asked|
                  next unless asked.is_a?(Prover::Term::Application) && asked.function == :"="

                  names = Formula.unknowns(asked).map(&:name)
                  own = names.filter_map { |name| name[/\Abefore (\w+)\z/, 1] }.first
                  source = part.takes[names.filter_map { |name| name[/\Ainput (\w+)\z/, 1] }.first.to_s.to_sym]
                  from = @scope.origin(flow.parts, source) if own && source.is_a?(Slice::Answered)
                  [Scope::Origin.new(aggregate: part.operation.aggregate, field: own.to_s.to_sym), from] if from.is_a?(Scope::Origin)
                end
              end
            end.uniq
          end

          def invariant(kind, rule, at)
            name = @scope.names.take("#{kind.records}_#{at + 1}")
            text = rule(kind.aggregate, rule, "#{kind.variable}[#{kind.id}]")
            every = "\\A #{kind.id} \\in DOMAIN #{kind.variable} :"
            body = if text.match?(/\ANotFollowed\([^\n]*, TRUE\)\z/) then text
                   else text.include?("\n") ? "#{every}\n  #{text.gsub("\n", "\n  ")}" : "#{every} #{text}"
                   end
            @scope.define(name, [], body, comment: Formula.comment(rule.sentence))
          end

          def neighbours(kinds, levels)
            lines = ["Everything else that other modules do to these records is replaced by this: any of them change at once,",
                     "each to any record that its rules allow, with ids that are made by then. It may be too loose. Write the",
                     "real actions where it matters."]
            rules = kinds.flat_map do |kind|
              rules = kind.aggregate.invariants
              next ["  #{kind.records} has no rule."] if rules.empty?

              rules.map { |rule| "  #{kind.records}: #{rule.sentence.inspect}, #{levels.fetch(rule) ? "proved" : "not proved"}" }
            end
            (lines + rules).flat_map { |line| Formula.comment(line) }
          end
        end
      end
    end
  end
end
