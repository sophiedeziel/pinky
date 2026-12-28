# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Real values for declared fields, within their limits, to try a rule with in plain Ruby where the prover can't follow
      # it. They show only that a rule can be false. That none of them makes it false shows nothing.
      module Samples
        INTEGERS = [0, 1, -1, 2, 3, 7, 10, -10, 100, -100, 1000, -1000, 1_000_000_000, -1_000_000_000].freeze
        TEXTS = ["", "a", "b", " ", "A", "1", "-1", "a b", " a ", "a@b.co", "a,b.c/d", "é", "\n", "a" * 300, "a" * 10_001].freeze
        # How many of each come first: small ones, so that a rule that loops over a number is shown false before it is
        # given a huge one.
        SMALL = 8
        # How many combinations are tried of each size of choices. All of them when there are no more.
        TRIES = 2_000

        # Each combination tried, as one hash of values by name for each list of fields. The same every time.
        def self.each(*lists)
          fields = lists.flatten(1)
          choices = fields.map { |field| of(field) }
          random = Random.new(0)
          [choices.map { |all| all.first(SMALL) }, choices].each do |some|
            combinations(some, random) do |values|
              rest = values.dup
              yield(*lists.map { |list| list.to_h { |field| [field.name, rest.shift] } })
            end
          end
        end

        def self.combinations(choices, random)
          size = choices.map(&:size).reduce(1, :*)
          if size <= TRIES
            size.times { |number| yield choices.map { |all| all.fetch(number % all.size).tap { number /= all.size } } }
          else
            TRIES.times { yield choices.map { |all| all.sample(random:) } }
          end
        end

        def self.of(field)
          return TEXTS if field.type == String
          return (1..3).map { |number| Run.made(field.kind || Aggregate, number) } if field.type == Id

          min = field.min
          max = field.max
          limits = [min, min && min + 1, max && max - 1, max].compact
          [*limits, *INTEGERS].uniq.select { |number| (!min || number >= min) && (!max || number <= max) }
        end
        private_class_method :combinations, :of
      end
    end
  end
end
