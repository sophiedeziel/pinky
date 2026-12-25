# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # Stands for an integer nobody knows yet. Arithmetic builds a term, and a comparison asks the walk, which follows
      # both answers. Whatever has no exact translation stops the walk: nothing here guesses.
      class SymbolicInteger < Numeric
        include Untranslated.methods_of(Integer)

        ZERO = Term::Constant.new(0)
        # What to write in place of a method that could be translated, and isn't yet.
        NOT_YET = {
          succ: "x + 1", next: "x + 1", pred: "x - 1", even?: "x % 2 == 0", odd?: "x % 2 == 1", nonzero?: "x != 0",
          div: "x / y", divmod: "[x / y, x % y]", "**": "x * x", pow: "x * x", to_i: "x",
          floor: "x", ceil: "x", round: "x", truncate: "x", times: "a loop over a number that the code knows",
          upto: "a loop over numbers that the code knows", downto: "a loop over numbers that the code knows"
        }.freeze
        CANNOT = "write it with +, -, *, /, %, abs and comparisons"
        private_constant :ZERO, :CANNOT

        attr_reader :term

        def initialize(term, walk)
          super()
          @term = term
          @walk = walk
          freeze
        end

        def +(other) = calculate(:+, other) { |term| Term.apply(:+, @term, term) }
        def -(other) = calculate(:-, other) { |term| Term.apply(:-, @term, term) }
        def *(other) = calculate(:*, other) { |term| Term.apply(:*, @term, term) }
        def -@ = with(Term.apply(:-, @term))
        def +@ = self
        def abs = self < 0 ? -self : self
        alias magnitude abs

        # Ruby rounds down. SMT-LIB2 does too, but only when the divisor is positive, so the signs of both are turned.
        def /(other)
          calculate(:/, other) do |divisor|
            divide(divisor) { |dividend, positive| Term.apply(:div, dividend, positive) }
          end
        end

        # What is left has the sign of the divisor in Ruby, and is never negative in SMT-LIB2.
        def %(other)
          calculate(:%, other) do |divisor|
            left = divide(divisor) { |dividend, positive| Term.apply(:mod, dividend, positive) }
            less?(divisor, ZERO) ? Term.apply(:-, left) : left
          end
        end
        alias modulo %

        def <(other) = compare(:<, other) { |term| less?(@term, term) }
        def >(other) = compare(:>, other) { |term| less?(term, @term) }
        def <=(other) = compare(:<=, other) { |term| !less?(term, @term) }
        def >=(other) = compare(:>=, other) { |term| !less?(@term, term) }

        def <=>(other)
          compare(:<=>, other) do |term|
            next 0 if same?(@term, term)

            less?(@term, term) ? -1 : 1
          end
        end

        # As Integer#== does, a value that isn't a number is asked in turn.
        def ==(other)
          number?(other) ? same?(@term, term_of(:==, other)) : other == self
        end
        alias === ==

        def eql?(other) = integer_like?(other) && self == other

        def zero? = self == 0
        def positive? = self > 0
        def negative? = self < 0
        def integer? = true

        # Ruby calls this for `5 + x`, and then adds the two values it gets.
        def coerce(other) = [with(term_of(:coerce, other)), self]

        # To the code, it is an Integer.
        def class = Integer
        def is_a?(type) = Integer <= type ? true : false
        alias kind_of? is_a?
        def instance_of?(type) = Integer.equal?(type)

        def respond_to?(name, include_all = false)
          copying = Untranslated::COPIES.find { |copy| copy == name }
          no_translation(copying) if copying
          Integer.method_defined?(name) || (include_all && Integer.private_method_defined?(name))
        end

        # In words, the value is lost, and the walk notes it.
        def to_s(*)
          @walk.kept if @walk.finished?
          write(:to_s)
        end

        # Also for the people who work on the prover, once the walk is over.
        def inspect = @walk.finished? ? "#<unknown integer #{@term.to_smt}>" : write(:inspect)

        def no_translation(name) = stop("Integer", name, NOT_YET, CANNOT)

        # For what else stands for a value: a text, or an id. `instead` says what to write in place of some methods.
        def stop(type, name, instead, otherwise)
          return @walk.stop("#{type}##{name} isn't translated yet", kind: :not_yet, next_step: "write #{instead[name]}") if instead.key?(name)

          @walk.stop("#{type}##{name} can't be translated for an unknown value", next_step: otherwise)
        end

        def note_written(type, name, otherwise)
          @walk.write("#{type}##{name} can't be translated for an unknown value", next_step: otherwise)
        end

        def same_walk?(walk) = @walk.equal?(walk)

        private

        def write(name)
          note_written("Integer", name, CANNOT)
          "an unknown integer"
        end

        def with(term) = SymbolicInteger.new(term, @walk)

        def integer_like?(other) = Integer === other
        def number?(other) = integer_like?(other) || other.respond_to?(:coerce)

        # What Ruby does with something that isn't a number doesn't depend on the integer, so 0 answers for it.
        def compare(operator, other)
          number?(other) ? yield(term_of(operator, other)) : 0.public_send(operator, other)
        end

        def calculate(operator, other)
          compare(operator, other) { |term| with(yield(term)) }
        end

        def term_of(operator, other)
          case other
          when SymbolicInteger
            @walk.kept unless other.same_walk?(@walk)
            other.term
          when Integer then Term::Constant.new(other)
          else @walk.stop("Integer##{operator} can't be translated for an unknown value and a #{other.class}",
                          next_step: "use whole numbers only")
          end
        end

        def divide(divisor)
          raise ZeroDivisionError, "divided by 0" if same?(divisor, ZERO)
          return yield(@term, divisor) unless less?(divisor, ZERO)

          yield(Term.apply(:-, @term), Term.apply(:-, divisor))
        end

        # Two constants, or the same term twice, need no question.
        def less?(left, right)
          return false if left == right
          return left.value < right.value if left.is_a?(Term::Constant) && right.is_a?(Term::Constant)

          @walk.yes?(Term.apply(:<, left, right))
        end

        def same?(left, right)
          return true if left == right
          return false if left.is_a?(Term::Constant) && right.is_a?(Term::Constant)

          @walk.yes?(Term.apply(:"=", left, right))
        end
      end
    end
  end
end
