# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # Chooses the values that TLC tries for each constant: few, on both sides of each limit and of each number or text that
        # the code compares with (RFC 0016, "Exporting a slice").
        class Values
          # A value, and how soon it is left out when there are too many calls: the greatest `rank` first. `past` names the limit
          # that it is past.
          Value = Data.define(:value, :rank, :past)

          # An id, by its name in the .cfg.
          Named = Data.define(:name) do
            # @implements Named

            def to_s = name
          end

          # What the code asks of a value by itself, and values that get past what it asks of several at once.
          Hints = Data.define(:at, :examples) do
            # @implements Hints

            def +(other) = Hints.new(at: at | other.at, examples: examples | other.examples)
          end
          # The id of a kind that the spec doesn't have.
          OTHER = "id_of_another_kind"
          NONE = Hints.new(at: [], examples: [])

          # What the code asks of one field of `owner` alone, among the questions of these trees.
          def self.about(trees, owner, field)
            name = :"#{owner} #{field.name}"
            asked = trees.flat_map { |tree| Tree.conditions(tree) }.uniq.filter_map { |one| one if one.is_a?(Prover::Term::Application) }
            asked.filter_map do |asked|
              Prover::Term::Application.new(asked.function, asked.arguments.map { |argument| alone(argument, name) }) if only?(asked, name)
            end.uniq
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
            case term
            when Prover::Term::Unknown then Prover::Term::Unknown.new(term.name == name ? :value : :characters)
            when Prover::Term::Application then Prover::Term::Application.new(term.function, term.arguments.map { |argument| alone(argument, name) })
            else term
            end
          end
          private_class_method :only?, :alone

          # `ids` has two ids of each kind of the spec, after the kind.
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
            found.sort_by.with_index { |value, at| [value.rank, at] }.uniq(&:value)
          end

          private

          # Ids for a field that takes any kind: two of each kind that the flows find there, then one that a caller can always give.
          def ids(constant)
            likely, others = @ids.partition { |kind, *| constant.hints.examples.include?(kind) }
            likely.map { |_, one, _| Value.new(value: Named.new(name: one), rank: 0, past: nil) } +
              likely.map { |_, _, two| Value.new(value: Named.new(name: two), rank: 1, past: nil) } +
              [Value.new(value: Named.new(name: OTHER), rank: likely.empty? ? 0 : 2, past: nil)] +
              others.map { |_, one, _| Value.new(value: Named.new(name: one), rank: 3, past: nil) }
          end

          def integers(constant)
            field = constant.field
            min = field.min&.then { |limit| @numbers.tried(limit) }
            max = field.max&.then { |limit| @numbers.tried(limit) }
            inside = ->(number) { (min.nil? || number >= min) && (max.nil? || number <= max) }
            usual = [1, 2, 0, min, min && min + 1].compact.uniq.select(&inside).first(2)
            near = compared(constant).flat_map { |number| [number, number - 1, number + 1] }.uniq.select(&inside)
            found = [
              *constant.hints.examples.select { |number| number.abs <= Numbers::MOST && inside.call(number) }.map { |number| Value.new(value: number, rank: 0, past: nil) },
              *usual.each_with_index.map { |number, at| Value.new(value: number, rank: at, past: nil) },
              *near.map { |number| Value.new(value: number, rank: 2, past: nil) },
              *[min, max].compact.map { |number| Value.new(value: number, rank: 3, past: nil) },
              *(min ? Array.new : [0, -1].select(&inside)).map { |number| Value.new(value: number, rank: 4, past: nil) }
            ]
            found << Value.new(value: min - 1, rank: 4, past: "below #{field.min}") if min
            found << Value.new(value: max + 1, rank: 4, past: "above #{field.max}") if max
            found
          end

          # The numbers that the value is compared with, by itself.
          def compared(constant)
            constant.hints.at.filter_map do |asked|
              sides = asked.arguments
              other = sides.find { |side| side.is_a?(Prover::Term::Constant) }
              @numbers.tried(other.value) if other.is_a?(Prover::Term::Constant) && sides.any?(Prover::Term::Unknown)
            end.uniq
          end

          def texts(constant)
            blank = constant.hints.at.any? { |asked| Formula.blank?(asked) }
            lengths = compared(constant).select { |length| length.between?(0, Numbers::LONGEST) }
            known = constant.hints.at.filter_map { |asked| Formula.known(asked) }.select { |text| Formula.quoted(text) }
            examples = constant.hints.examples.select { |text| text.length <= Numbers::SHORT && Formula.quoted(text) }
            [
              *[*examples, "a"].map { |text| Value.new(value: text, rank: 0, past: nil) },
              *known.map { |text| Value.new(value: text, rank: 1, past: nil) },
              Value.new(value: "b", rank: 5, past: nil), *(blank ? ["", " "] : [""]).map { |text| Value.new(value: text, rank: 2, past: nil) },
              *lengths.flat_map { |length| [length, length + 1, length - 1].select(&:positive?) }.map { |length| Value.new(value: "a" * length, rank: 3, past: nil) }
            ]
          end
        end
      end
    end
  end
end
