# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # The numbers that a spec names, each in a definition of its own, so that the .cfg can put a small one in its place:
        # those that TLC can't hold, and the limits on the length of a text (RFC 0016, "Java, for the checks only" and
        # "Exporting a slice").
        class Numbers
          # TLC's numbers have 32 bits, so 2**31 - 1 is the last one. One more than this is still one of them, to go past a limit.
          MOST = 2_147_483_646
          # A text up to this long is short enough to try as it is.
          SHORT = 3
          # The longest text that is made for TLC to try.
          LONGEST = 40
          HALF = 1_073_741_824
          private_constant :HALF

          def initialize(names)
            @names = names
            @named = {}
            @lengths = []
            @plain = [0]
          end

          # The number as an expression. `lengths` says that it is compared with the length of a text.
          def write(value, lengths: false)
            large = value.abs > MOST
            return @named[value] ||= @names.take("Limit_#{"minus_" if value.negative?}#{value.abs}") if large || (lengths && value > SHORT)

            @plain << value
            value.to_s
          ensure
            @lengths |= [value] if lengths
          end

          # `Limit_280 == 280`, for each one.
          def definitions = @named.sort.map { |value, name| "#{name} == #{product(value)}" }

          # What the .cfg puts in the place of each named number, by its value. The order between the numbers stays.
          def small
            @small ||= @named.keys.group_by { |value| @lengths.include?(value) && value.abs <= MOST }.flat_map do |lengths, values|
              below, above = values.sort.partition(&:negative?)
              start = lengths ? [SHORT - 1, *(@lengths - @named.keys)].max : [SHORT - 1, *@plain].max
              [*above.each_with_index.map { |value, at| [value, start.to_i + 1 + at] },
               *below.reverse.each_with_index.map { |value, at| [value, [-SHORT, *@plain].min.to_i - 1 - at] }]
            end.to_h
          end

          def replaced = small.to_h { |value, one| [@named.fetch(value), one] }.sort

          # The number that TLC has for this one. A number that only the length of a text is compared with stays as it is elsewhere.
          def tried(value, lengths: false) = lengths || value.abs > MOST ? small.fetch(value, value) : value

          private

          # A number that TLC can't hold, from numbers that SANY and TLC can.
          def product(value)
            return "-(#{product(-value)})" if value < -MOST
            return value.to_s if value <= MOST

            high, low = value.divmod(HALF)
            "#{high > MOST ? "(#{product(high)})" : high} * #{HALF}#{" + #{low}" if low.positive?}"
          end
        end
      end
    end
  end
end
