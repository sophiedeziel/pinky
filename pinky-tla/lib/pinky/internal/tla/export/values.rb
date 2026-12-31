# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # Chooses the values that TLC tries for each constant: few, on both sides of each limit and of each number or text that
        # the code compares with (RFC 0016, "Exporting a slice").
        class Values
          # A value, and how soon it is left out when there are too many calls: the greatest `rank` first. `past` names the limit
          # that it is past. `asked` names what the code compares with that this value puts to the test, by its real number.
          Value = Data.define(:value, :rank, :past, :asked) do
            # @implements Value

            def initialize(value:, rank:, past: nil, asked: [])
              super
            end

            # What the .cfg says when it isn't tried, if anything.
            def missed = past ? [*asked, "any #{past}"] : asked
          end

          # A number close to one that the code compares with, as TLC has it. `real` is the code's own number, where the answer
          # changes between the two or has to be this one.
          Near = Data.define(:tried, :real)
          private_constant :Near

          # The rank of a value that a guard refuses: after one that every guard accepts, and before a second one.
          REFUSED = 1

          # An id, by its name in the .cfg.
          Named = Data.define(:name) do
            # @implements Named

            def to_s = name
          end

          # A guard or a rule that asks about one field only: how it is named, and its tree about that field.
          Judge = Data.define(:name, :tree)

          # What the code asks of a value by itself, values that get past what it asks of several at once, and the Judges of it.
          Hints = Data.define(:at, :examples, :judges) do
            # @implements Hints

            def +(other) = Hints.new(at: at | other.at, examples: examples | other.examples, judges: judges | other.judges)
          end
          # The id of a kind that the spec doesn't have.
          OTHER = "id_of_another_kind"
          NONE = Hints.new(at: [], examples: [], judges: [])

          # What the code asks of one field of `owner` alone, among the questions of these trees.
          def self.about(trees, owner, field)
            name = :"#{owner} #{field.name}"
            asked = trees.flat_map { |tree| Tree.conditions(tree) }.uniq.filter_map { |one| one if one.is_a?(Prover::Term::Application) }
            asked.filter_map { |asked| alone(asked, name) if only?(asked, name) }.uniq
          end

          # Those of `trees`, by their names, that ask about one field of `owner` and about nothing else.
          def self.judges(trees, owner, field)
            return [] if field.type == Id

            name = :"#{owner} #{field.name}"
            trees.filter_map do |called, tree|
              asked = Tree.conditions(tree)
              next if asked.empty? || !asked.all? { |one| one.is_a?(Prover::Term::Application) && only?(one, name) }

              Judge.new(name: called, tree: about_alone(tree, name))
            end
          end

          def self.about_alone(tree, name)
            return tree unless tree.is_a?(Choice)

            asked = tree.condition
            raise ArgumentError, "a question about more than one value" unless asked.is_a?(Prover::Term::Application)

            Choice.new(condition: alone(asked, name), yes: about_alone(tree.yes, name), no: about_alone(tree.no, name))
          end

          # Each value once: the one that most states have first, and the largest of those that as many have.
          def self.often(values)
            values.tally.sort_by { |value, count| [-count, value.is_a?(Integer) ? -value : 0] }.map(&:first)
          end

          # Whether this is about the field called `name`, and nothing else.
          def self.only?(term, name)
            case term
            when Prover::Term::Unknown then term.name == name || term.name == :"#{name}, its characters"
            when Prover::Term::Application then term.arguments.all? { |argument| only?(argument, name) }
            else true
            end
          end

          # The term with the name that every field has here.
          def self.alone(term, name)
            rewritten(term) { |leaf| leaf.is_a?(Prover::Term::Unknown) ? Prover::Term::Unknown.new(leaf.name == name ? :value : :characters) : leaf }
          end

          # Whether this asks for one value, and not for those on a side of it.
          def self.same?(asked) = asked.function == :"=" || !Formula.known(asked).nil?

          # The question with what the block makes of each number and each unknown in it.
          def self.rewritten(term, &)
            arguments = term.arguments.map { |argument| argument.is_a?(Prover::Term::Application) ? rewritten(argument, &) : yield(argument) }
            Prover::Term::Application.new(term.function, arguments)
          end
          private_class_method :only?, :alone, :about_alone

          # `ids` has the ids of each kind of the spec that are tried, one or two, after the kind.
          def initialize(numbers, ids)
            @numbers = numbers
            @ids = ids
          end

          # The values for a constant, the most needed first.
          def of(constant)
            found = if constant.field.type == Id then ids(constant)
                    else constant.field.type == String ? texts(constant) : integers(constant)
                    end
            found = found.reject(&:past) if constant.within
            found = found.group_by(&:value).map do |value, same|
              Value.new(value:, rank: same.map(&:rank).min.to_i, past: same.filter_map(&:past).first, asked: same.flat_map(&:asked).uniq)
            end
            found = constant.within ? allowed(found, constant) : with_refused(ranked(found), constant)
            ranked(found)
          end

          # What isn't tried when the one value that is left is one that the code compares with: any other.
          def no_other(constant, values)
            only = values.first
            return [] unless values.size == 1 && only && constant.hints.at.any? { |asked| Values.same?(asked) && come_to?(asked, only.value) }

            ["any but #{only.asked.first}"]
          end

          # The guards about this constant that refuse none of these values.
          def never_refuse(constant, values)
            inside = values.reject(&:past)
            constant.hints.judges.reject { |judge| inside.any? { |one| refuses?(judge, one.value) } }.map(&:name)
          end

          private

          def ranked(values) = values.sort_by.with_index { |value, at| [value.rank, at] }

          # No record that breaks a rule can be made, so one that isn't tried isn't missed.
          def allowed(values, constant)
            values.map { |one| constant.hints.judges.any? { |judge| refuses?(judge, one.value) } ? one.with(asked: []) : one }
          end

          # The values, with one that each guard refuses among the last to be left out: one that no other guard refuses, if there
          # is any, since a call gets the first refusal only.
          def with_refused(values, constant)
            judges = constant.hints.judges
            kept = judges.filter_map do |judge|
              refused = values.select { |one| one.past.nil? && refuses?(judge, one.value) }
              refused.find { |one| judges.one? { |other| refuses?(other, one.value) } } || refused.first
            end
            values.map { |one| kept.include?(one) ? one.with(rank: [one.rank, REFUSED].min.to_i) : one }
          end

          # Whether the guard or the rule says no to this value, with the numbers that TLC has. Where it wasn't followed, it doesn't.
          def refuses?(judge, value)
            tree = judge.tree
            while tree.is_a?(Choice)
              asked = tree.condition
              raise ArgumentError, "a tree that is already joined" unless asked.is_a?(Prover::Term::Application)

              tree = come_to?(asked, value) ? tree.yes : tree.no
            end
            tree == false
          end

          def come_to?(asked, value)
            return Code.come_to(smaller(asked, false), { value: }) if value.is_a?(Integer)
            raise ArgumentError, "no guard is judged on an id" unless value.is_a?(String)

            # A known text is written as it is, and so its length isn't one of the numbers.
            asked = smaller(asked, true) unless Formula.unknowns(asked).include?(:characters)
            Code.come_to(asked, { value: value.length, characters: Prover::SymbolicText.number(value) })
          end

          def smaller(term, lengths)
            Values.rewritten(term) { |leaf| leaf.is_a?(Prover::Term::Constant) ? Prover::Term::Constant.new(@numbers.tried(leaf.value, lengths:)) : leaf }
          end

          # Ids for a field that takes any kind: one or two of each kind that the flows find there, then one that a caller can always give.
          def ids(constant)
            likely, others = @ids.partition { |kind, _| constant.hints.examples.include?(kind) }
            likely.map { |_, names| Value.new(value: Named.new(name: names.fetch(0)), rank: 0) } +
              likely.filter_map { |_, (_, two)| Value.new(value: Named.new(name: two), rank: 2) if two } +
              [Value.new(value: Named.new(name: OTHER), rank: likely.empty? ? 0 : 3)] +
              others.map { |_, names| Value.new(value: Named.new(name: names.fetch(0)), rank: 4) }
          end

          def integers(constant)
            field = constant.field
            min = field.min&.then { |limit| @numbers.tried(limit) }
            max = field.max&.then { |limit| @numbers.tried(limit) }
            inside = ->(number) { (min.nil? || number >= min) && (max.nil? || number <= max) }
            usual = [1, 2, 0, min, min && min + 1].compact.uniq.select(&inside).first(2)
            found = [
              *constant.hints.examples.select { |number| number.abs <= Numbers::MOST && inside.call(number) }.map { |number| Value.new(value: number, rank: 0) },
              *usual.each_with_index.map { |number, at| Value.new(value: number, rank: at * 2) },
              *near(constant, false).select { |one| inside.call(one.tried) }.map { |one| Value.new(value: one.tried, rank: 3, asked: [one.real].compact.map(&:to_s)) },
              *[[min, field.min], [max, field.max]].filter_map { |number, real| Value.new(value: number, rank: 4, asked: [real.to_s]) if number },
              *(min ? Array.new : [0, -1].select(&inside)).map { |number| Value.new(value: number, rank: 5) }
            ]
            found << Value.new(value: min - 1, rank: 5, past: "below #{field.min}") if min
            found << Value.new(value: max + 1, rank: 5, past: "above #{field.max}") if max
            found
          end

          # The numbers around each one that the value is compared with, by itself, those between which the answer changes first.
          def near(constant, lengths)
            found = constant.hints.at.flat_map do |asked|
              known = asked.arguments.find { |side| side.is_a?(Prover::Term::Constant) }
              next [] unless known.is_a?(Prover::Term::Constant) && asked.arguments.any?(Prover::Term::Unknown)

              number = known.value
              sides = if asked.function == :"=" then [number]
                      else known.equal?(asked.arguments.first) ? [number, number + 1] : [number, number - 1]
                      end
              small = @numbers.tried(number, lengths:)
              [number, number + 1, number - 1].map { |one| Near.new(tried: small + one - number, real: sides.include?(one) ? one : nil) }
            end
            found.uniq.partition(&:real).flatten
          end

          def texts(constant)
            asked = constant.hints.at
            blank = asked.any? { |one| Formula.blank?(one) }
            empty = asked.any? { |one| Formula.asked(one) }
            lengths = near(constant, true).select { |one| one.tried.between?(0, Numbers::LONGEST) }
            known = constant.hints.at.filter_map { |asked| Formula.known(asked) }.select { |text| Formula.quoted(text) }
            examples = constant.hints.examples.select { |text| text.length <= Numbers::SHORT && Formula.quoted(text) }
            [
              *[*examples, "a"].map { |text| Value.new(value: text, rank: 0) },
              *known.map { |text| Value.new(value: text, rank: 2, asked: [Formula.quoted(text).to_s]) },
              Value.new(value: "", rank: 3, asked: empty ? ['""'] : []), *(blank ? [Value.new(value: " ", rank: 3, asked: ['" "'])] : []),
              *lengths.map { |one| Value.new(value: "a" * one.tried, rank: one.tried.zero? ? 3 : 4, asked: [one.real].compact.map { |length| long(length) }) },
              Value.new(value: "b", rank: 6)
            ]
          end

          def long(length) = length.zero? ? '""' : "a text of #{Search::Result.counted(length, "character")}"
        end
      end
    end
  end
end
