# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Real values for declared fields, within their limits, to try a rule with in plain Ruby where the prover can't follow
      # it. They show only that a rule can be false. That none of them makes it false shows nothing.
      module Samples
        INTEGERS = [0, 1, -1, 2, 3, 7, 10, -10, 100, -100, 1000, -1000, 100_000, -100_000].freeze
        # A larger one is tried only when a field's limits leave nothing smaller: one call such as 10**n then takes minutes
        # and gigabytes, and nothing can stop it in the middle.
        HUGEST = 100_000
        TEXTS = ["", "a", "b", " ", "A", "1", "-1", "a b", " a ", "a@b.co", "a,b.c/d", "é", "\n", "<", "a\nb", "a" * 300, "a" * 10_001,
                 "a" * 100_001].freeze
        # How many of each come first: small ones, so that a rule that loops over a number is shown false before it is
        # given a huge one.
        SMALL = 8
        # How many combinations are tried of each size of choices. All of them when there are no more.
        TRIES = 200

        # Each combination tried, as one hash of values by name for each list of fields. The same every time. With `small:`,
        # only those of the first few values of each field, which cost little.
        def self.each(*lists, small: false)
          choices = lists.flatten(1).map { |field| of(field) }
          choices = choices.map { |all| all.first(SMALL) } if small
          combinations(choices, Random.new(0)) do |values|
            rest = values.dup
            yield(*lists.map { |list| list.to_h { |field| [field.name, rest.shift] } })
          end
        end

        def self.combinations(choices, random, &)
          return every(choices, &) if choices.map(&:size).reduce(1, :*) <= TRIES

          # All of the first few values of each field, before any is drawn, so that what is small doesn't depend on a draw.
          few = (2..SMALL).take_while { |count| count**choices.size <= TRIES / 2 }.last
          every(choices.map { |all| all.first(few) }, &) if few
          TRIES.times { yield choices.map { |all| all.sample(random:) } }
        end

        def self.every(choices)
          choices.map(&:size).reduce(1, :*).times do |number|
            yield choices.map { |all| all.fetch(number % all.size).tap { number /= all.size } }
          end
        end

        def self.of(field)
          return TEXTS if field.type == String
          return (1..3).map { |number| Run.made(field.kind || Aggregate, number) } if field.type == Id

          min = field.min
          max = field.max
          limits = [min, min && min + 1, max && max - 1, max].compact
          inside = [*limits, *INTEGERS].uniq.select { |number| (!min || number >= min) && (!max || number <= max) }
          # The smallest first, so that the few tried before the rest are cheap ones.
          inside = inside.sort_by { |number| [number.abs, -number] }
          small = inside.select { |number| number.abs <= HUGEST }
          # A field whose limits are both beyond it is tried with what is near them.
          small.empty? ? inside : small
        end
        private_class_method :combinations, :every, :of
      end
    end
  end
end
