# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # The declared fields of a state or an input, each one standing for any value it may have. Each is one unknown
      # integer: the value of an Integer, the length of a String, or which aggregate a Pinky::Id is of. A String has a
      # second one, the number of its characters (Prover::SymbolicText).
      class Unknowns
        # The longest text that is made to play a finding again.
        LONGEST = 100_000
        # What a text is made of when the solver leaves it open: the first that the code doesn't ask about. Beside the blank
        # characters of UTF-8, those of encodings that hardly any app names.
        BLANK = [" ", "\t", "\n", "\v", "\f", "\r", "\0", *%w[UTF-16LE UTF-16BE UTF-32LE UTF-32BE].map { |name| " ".encode(name) }].freeze
        LETTERS = [*"a".."z", *"A".."Z", *"\u4E00".."\u9FFF"].freeze
        private_constant :BLANK, :LETTERS

        def initialize(owner, fields)
          @fields = fields
          @named = fields.to_h { |field| [:"#{owner} #{field.name}", field] }
          @characters = fields.select { |field| field.type == String }.to_h { |field| [field, :"#{owner} #{field.name}, its characters"] }
        end

        def names = @named.keys + @characters.values

        # What stands for each field, by name, or nil when these integers aren't values that the fields may have.
        def symbolic(integers)
          return unless @fields.each_with_index.all? { |field, at| allowed?(field, integers.fetch(at)) }

          characters = @characters.keys.zip(integers.drop(@fields.size)).to_h
          @fields.each_with_index.to_h do |field, at|
            integer = integers.fetch(at)
            [field.name, if field.type == String then Prover::SymbolicText.new(integer, characters.fetch(field))
                         elsif field.type == Id then Prover::SymbolicId.new(integer)
                         else integer
                         end]
          end
        end

        # Real values for what the solver found. A number from 1 is the place of an id in `ids`. Any other
        # number is an id that no run makes. `conditions` are those that the model satisfies: a text that they leave open must
        # not be one that they ask about.
        def plain(model, ids, conditions)
          @named.to_h do |name, field|
            integer = model.fetch(name)
            [field.name, if field.type == String then text(integer, model.fetch(@characters.fetch(field)), conditions)
                         elsif field.type == Id then id(integer, ids)
                         else integer
                         end]
          end
        end

        # Says that the unknowns are those of `state`, whose ids are all in `ids`.
        def same_as(state, ids)
          terms = integers(state, ids).map do |name, integer|
            Prover::Term.apply(:"=", Prover::Term::Unknown.new(name), Prover::Term::Constant.new(integer))
          end
          Prover::Term.apply(:and, ALWAYS, *terms)
        end

        # Whether the unknowns of the model are those of `state`.
        def in?(model, state, ids) = integers(state, ids).all? { |name, integer| model[name] == integer }

        # Says that every text is short enough to be made.
        def short
          @named.select { |_, field| field.type == String }.keys.map do |name|
            Prover::Term.apply(:<=, Prover::Term::Unknown.new(name), Prover::Term::Constant.new(LONGEST))
          end
        end

        ALWAYS = Prover::Term.apply(:"=", Prover::Term::Constant.new(0), Prover::Term::Constant.new(0))
        private_constant :ALWAYS

        private

        # What `state` has for each unknown.
        def integers(state, ids)
          characters = @characters.to_h { |field, name| [name, Prover::SymbolicText.number(state.instance_variable_get(:"@#{field.name}"))] }
          known = @named.transform_values do |field|
            value = state.instance_variable_get(:"@#{field.name}") # what the field holds, whatever the app's own reader says
            if value.is_a?(String) then value.length
            elsif value.is_a?(Id) then ids.index(value).to_i + 1
            else value
            end
          end
          known.merge(characters)
        end

        # The text of this length whose characters have this number. When no text has both, any other one of this length will
        # do, blank or not as the number says.
        def text(length, number, conditions)
          return "" if length.zero?

          exact = Prover::SymbolicText.numbered(number)
          return exact if exact && exact.length == length

          asked = conditions.flat_map { |condition| constants(condition) }
          kind = number.negative? ? BLANK : LETTERS
          kind.lazy.map { |character| character * length }.find { |text| !asked.include?(Prover::SymbolicText.number(text)) } || kind.fetch(0) * length
        end

        # Every number in a term.
        def constants(term)
          case term
          when Prover::Term::Constant then [term.value]
          when Prover::Term::Application then term.arguments.flat_map { |argument| constants(argument) }
          else []
          end
        end

        def allowed?(field, integer)
          return integer >= 0 if field.type == String

          [field.min].compact.all? { |min| integer >= min } && [field.max].compact.all? { |max| integer <= max }
        end

        def id(integer, ids) = integer.between?(1, ids.size) ? ids.fetch(integer - 1) : Internal.id(Aggregate, "no. #{integer}")
      end
    end
  end
end
