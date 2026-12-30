# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # What every definition of one spec shares: its names, its numbers, its constants, what it says so far, and what has
        # to be said at its top.
        class Scope
          # A constant of the spec: The values to try for a field. `hints` say what the code does with it.
          # `within` is whether it only gives values that the field can have, since it isn't what a caller gives.
          Constant = Data.define(:name, :field, :hints, :within)

          # Something that the prover couldn't follow, or that TLA+ can't say. `what` says what of the app it is, and `names`
          # which values of it.
          Gap = Data.define(:what, :names, :where, :reason) do
            # @implements Gap

            def to_s = "#{[what, *(names.join(", ") if names.any?)].join(" ")}, at #{where}: #{reason}"
          end

          # How the spec names an aggregate: its variable, its set of records, its ids, and one of them.
          Kind = Data.define(:aggregate, :variable, :records, :ids, :elsewhere, :given, :id)

          # The field of an aggregate that an answer is read from.
          Origin = Data.define(:aggregate, :field)

          attr_reader :names, :numbers, :constants, :gaps, :slice, :code, :kinds, :remarks, :definitions, :used

          # `used` are the specs that this one uses, as Used.
          def initialize(slice, code, used = [])
            @slice = slice
            @used = used.to_h { |one| [one.name, one] }
            @code = code
            @home = slice.aggregate.name.to_s.rpartition("::").first
            @names = Names.new
            @numbers = Numbers.new(@names)
            @constants = []
            @definitions = []
            @gaps = []
            @remarks = []
            @plain = false
            @kinds = (slice.aggregates + outside).to_h { |aggregate| [aggregate, kind(aggregate)] }
            @kinds = @kinds.transform_values { |kind| kind.with(id: names.inside.take(kind.id)) }
            @kinds = @kinds.to_h { |aggregate, kind| [aggregate, used_for(aggregate)&.kind(kind, Names.short(aggregate)) || kind] }
            @used.each { |name, one| names.take(name) && one.limits.each { |number, _| numbers.write(number, lengths: number.abs <= Numbers::MOST) } }
          end

          # The aggregates of other modules that the spec has the records of.
          def outside = slice.outside.select(&:held).map(&:aggregate)

          # Those of them that no spec which this one uses has.
          def neighbours = outside.reject { |aggregate| used_for(aggregate) }

          # The spec that has this aggregate, operation or flow, when this one uses it.
          def used_for(named) = @used[named.name.to_s.rpartition("::").first.gsub("::", "_")]

          # A class's name in the spec. What belongs to another module carries that module's name.
          def called(named)
            home = named.name.to_s.rpartition("::").first
            "#{"#{home.gsub("::", "_")}_" unless home == @home}#{Names.short(named)}"
          end

          # A name for the spec's definition of a class. The names link a spec to the code, so one that can't be kept is told.
          def name_for(named)
            wanted = called(named)
            names.take(wanted).tap { |name| remark("#{named} is called #{name} here, since #{wanted} means something else in TLA+ or in this file.") if name != wanted }
          end

          # Where the answer that a later part of a flow takes comes from, through the parts that only hand it on: the
          # caller's Given, the Answered of the part that creates it, or the Origin that it is read from. Or nil.
          def origin(parts, source)
            return source if source.is_a?(Slice::Given)

            operation = parts.fetch(source.at).operation
            return operation.verb == :creates ? source : origin(parts, parts.fetch(source.at).takes.fetch(source.name)) if source.name == operation.id_name

            tree = code.effect(operation).answers[source.name]
            return unless tree.is_a?(Prover::Term::Unknown)

            owner, name = tree.name.name.split(" ", 2)
            return Origin.new(aggregate: operation.aggregate, field: name.to_s.to_sym) if owner == "before"

            origin(parts, parts.fetch(source.at).takes.fetch(name.to_s.to_sym))
          end

          # Adds a definition, after its comments.
          def define(name, parameters, body, comment: [])
            given = parameters.join(", ")
            given = parameters.each_slice(6).map { |some| some.join(", ") }.join(",\n    ") if given.size > 100
            head = "#{name}#{"(#{given})" if parameters.any?} =="
            line = "#{head} #{body}"
            text = line.include?("\n") || line.size > 118 ? "#{head}\n  #{body.gsub("\n", "\n  ")}" : line
            @definitions << [*comment, text].join("\n")
            name
          end

          # The ids that a caller can give for this field.
          def given(field)
            kind = field.kind
            known = kinds[kind] if kind
            return known.given if known

            # The spec may not have that kind: then this is an input of a flow, only half of which is here.
            plain!
            kind ? "OtherKinds" : "AnyId_given"
          end

          # Whether something in the spec takes an id of any kind.
          def plain? = @plain
          def plain!
            @plain = true
          end

          def constant(name, field, hints, within: false)
            @constants << Constant.new(name: names.take(name), field:, hints:, within:)
            @constants.fetch(-1).name
          end

          # The tree, as far as TLA+ can say it. What it doesn't say is noted.
          def sayable(tree, subjects, what, place, name = nil)
            formula = Formula.new(numbers)
            subjects.each { |subject| formula.give(subject, &:name) }
            said = formula.sayable(tree, place)
            Tree.leaves(said).grep(Unfollowed).each { |leaf| gap(what, leaf, name) }
            said
          end

          def gap(what, leaf, name)
            same, others = @gaps.partition { |gap| [gap.what, gap.where, gap.reason] == [what, leaf.where, leaf.reason] }
            @gaps = [*others, Gap.new(what:, names: same.flat_map(&:names) | [name].compact, where: leaf.where, reason: leaf.reason)]
          end

          def remark(text) = @remarks |= [text]

          def any_id
            plain!
            "AnyId"
          end

          # The values of a constant that are within the field's limits.
          def tried(constant, field)
            range = range(field)
            return constant if %w[STRING Int AnyId].include?(range)

            "#{constant} \\cap #{range.include?(" ") ? "(#{range})" : range}"
          end

          # The values within the field's limits, as a set.
          def range(field)
            return "STRING" if field.type == String
            return any_id if field.type == Id

            min = field.min
            max = field.max
            return "#{bound(min)}..#{bound(max)}" if min && max
            return from(min) if min

            max ? up_to(max) : "Int"
          end

          # `invalid_input` for each of these fields that has limits. `texts` has what each one is called.
          def limits(fields, texts)
            fields.filter_map do |field|
              text = texts.fetch(field.name)
              limit = if field.min && field.max then "\\in #{range(field)}"
                      elsif (min = field.min) then ">= #{numbers.write(min)}"
                      elsif (max = field.max) then "<= #{numbers.write(max)}"
                      end
              Operations::Condition.new(label: "invalid_input", text: "#{text} #{limit}") if limit
            end
          end

          # The rules, each under its sentence, as a list of which all have to hold.
          def rules(followed, subjects, formula, what)
            Formula.list("/\\", followed.map do |rule, found|
              tree = sayable(found.tree, subjects, "#{what}: #{rule.sentence.inspect}", code.place(rule))
              [formula.truth(tree), rule.sentence]
            end)
          end

          private

          def kind(aggregate)
            called = called(aggregate)
            word = Internal::Names.id_of(aggregate).name.delete_suffix("_id")
            prefix = called.delete_suffix(Names.short(aggregate)).delete_suffix("_")
            ids = "#{called}Ids"
            Kind.new(aggregate:, variable: names.take([*(Internal::Names.snake(prefix) unless prefix.empty?), word].join("_")), records: name_for(aggregate),
                     ids: names.take(ids), elsewhere: names.take("#{ids}_elsewhere"), given: names.take("#{ids}_given"), id: "#{word}_id")
          end

          def bound(number) = numbers.write(number).then { |text| text.start_with?("-") ? "(#{text})" : text }

          def from(min)
            return "Nat" if min.zero?

            min.negative? ? "Nat \\cup #{interval(min, -1)}" : "Nat \\ #{interval(0, min - 1)}"
          end

          def up_to(max)
            return "Int \\ (Nat \\ #{interval(0, max)})" unless max.negative?

            max == -1 ? "Int \\ Nat" : "Int \\ (Nat \\cup #{interval(max + 1, -1)})"
          end

          def interval(low, high) = low == high ? "{#{numbers.write(low)}}" : "#{bound(low)}..#{bound(high)}"
        end
      end
    end
  end
end
