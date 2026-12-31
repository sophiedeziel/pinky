# frozen_string_literal: true

require_relative "../spaces"

module Pinky
  module Internal
    class Proof
      # The declared fields of a state or an input, each one standing for any value it may have. Each is one unknown
      # integer: the value of an Integer, the length of a String, or which aggregate a Pinky::Id is of. A String has a
      # second one, the number of its characters (Prover::SymbolicText).
      class Unknowns
        # The longest text that is made to play a finding again.
        LONGEST = 100_000
        # What a text is made of when the solver leaves it open: spaces that `strip` takes, the NUL, which only it takes,
        # spaces that only the pattern of spaces counts, and letters, which neither does.
        # The space and the no-break space come first, as the ones that a person is likely to meet.
        SPACE, WIDE_SPACE = [" ", "\u00A0", *Spaces::ALL].uniq.partition { |space| space.strip.empty? }.map(&:freeze)
        NUL = "\0"
        LETTERS = [*"a".."z", *"A".."Z", *"\u4E00".."\u9FFF"].freeze
        CHARACTERS = ", its characters"
        # The longest blank text whose every kind is tried whole: 7 characters make 343 texts of 3.
        SMALL_KIND = 3
        private_constant :SPACE, :NUL, :WIDE_SPACE, :LETTERS, :CHARACTERS, :SMALL_KIND

        def initialize(owner, fields)
          @fields = fields
          @named = fields.to_h { |field| [:"#{owner} #{field.name}", field] }
          @characters = fields.select { |field| field.type == String }.to_h { |field| [field, :"#{owner} #{field.name}#{CHARACTERS}"] }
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
            [field.name, if field.type == String then text(field, model, conditions) || (" " * integer)
                         elsif field.type == Id then id(integer, ids)
                         else integer
                         end]
          end
        end

        # Whether a text of the model is one that no real text can be made for: the code asks about each one that would do. What
        # Z3 found then need not exist, as when the code lists every blank text of one character (#130).
        def unmade?(model, conditions)
          @named.any? { |name, field| field.type == String && model.fetch(name) <= LONGEST && !text(field, model, conditions) }
        end

        # A condition that leaves out the texts of the model's kind for one blank text when shown that no real text of that
        # kind gives the code's answers, or nil. The kind is the length, and what the size of the number leaves when divided
        # by 3 (SymbolicText.number). Z3 doesn't know which numbers real texts have, so it may answer with one that none has:
        # a blank text of one character that is neither a space nor the NUL (#173).
        # Only a text that the code compared with no other one is looked at, and only a kind that is empty, or small enough
        # to try whole: so a text that would answer is never left out. The model's other integers stay as they are: a condition
        # about the characters of a text comes from SymbolicText, which names only its length and its number in it (#418).
        def unreal(model, conditions)
          @characters.each_value do |characters|
            length = model.fetch(length_of(characters))
            number = model.fetch(characters)
            asked = conditions.select { |condition| about?(condition, characters) }
            next if asked.any? { |condition| texts_in(condition).uniq != [characters] }

            texts = of_kind(length, number) or next
            fits = texts.any? { |text| asked.all? { |condition| value(condition, model.merge(characters => Prover::SymbolicText.number(text))) } }
            return not_of_kind(length_of(characters), characters, length, number) unless fits
          end
          nil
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

        # For the name of each text of these values, a condition that leaves it out: by its length and its characters, or
        # by its length alone when it is empty, since the number of an empty text says nothing.
        def other_texts(values)
          @characters.filter_map do |field, characters|
            text = values.fetch(field.name)
            next unless text.is_a?(String)

            same = Prover::Term.apply(:"=", Prover::Term::Unknown.new(length_of(characters)), Prover::Term::Constant.new(text.length))
            unless text.empty?
              number = Prover::Term.apply(:"=", Prover::Term::Unknown.new(characters), Prover::Term::Constant.new(Prover::SymbolicText.number(text)))
              same = Prover::Term.apply(:and, same, number)
            end
            [field.name, Prover::Term.apply(:not, same)]
          end.to_h
        end

        # Says that every text is short enough to be made.
        def short(longest = LONGEST)
          @named.select { |_, field| field.type == String }.keys.map do |name|
            Prover::Term.apply(:<=, Prover::Term::Unknown.new(name), Prover::Term::Constant.new(longest))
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

        # The text for this field, or nil when none can be made. The texts that the code compared with each other are made
        # together, whichever of them is asked for, since what is made for one may be what the solver gave another. They can be
        # of the state and of the input.
        def text(field, model, conditions)
          characters = @characters.fetch(field)
          length = model.fetch(length_of(characters))
          return "" if length.zero?

          # Those with the number of a real text come first: they are made as they are, and the others then differ from them.
          together = compared(characters, length, model, conditions).group_by { |name| model.fetch(name) }
          real, others = together.partition { |number, _| exact(number, length) }
          [*real, *others].each do |number, names|
            text = exact(number, length) || other_text(number, length, names, model, conditions) or return
            return text if names.include?(characters)

            model = model.merge(names.to_h { |name| [name, Prover::SymbolicText.number(text)] })
          end
          nil
        end

        # The names of the texts of this length that the code compared with this one, itself among them, directly or through
        # others, in the order of the model. Texts of two lengths are never equal, whatever they are made of.
        def compared(characters, length, model, conditions)
          found = [characters]
          found.each do |name|
            beside = conditions.select { |condition| about?(condition, name) }.flat_map { |condition| texts_in(condition) }.uniq - found
            found.concat(beside.select { |one| model.fetch(length_of(one)) == length })
          end
          model.keys & found
        end

        def length_of(characters) = characters.name.delete_suffix(CHARACTERS).to_sym

        # The names of the characters of each text in a condition.
        def texts_in(term)
          case term
          when Prover::Term::Unknown then term.name.end_with?(CHARACTERS) ? [term.name] : []
          when Prover::Term::Application then term.arguments.flat_map { |argument| texts_in(argument) }
          else []
          end
        end

        # The text that has both this number and this length, or nil.
        def exact(number, length)
          text = Prover::SymbolicText.numbered(number)
          text if text && text.length == length
        end

        # When no text has both, any other one of this length will do that answers the same to all that the code asked about
        # the characters. Or nil. `names` are the texts that it stands for.
        def other_text(number, length, names, model, conditions)
          asked = conditions.select { |condition| names.any? { |name| about?(condition, name) } }
          fits = lambda do |text|
            values = model.merge(names.to_h { |name| [name, Prover::SymbolicText.number(text)] })
            asked.all? { |condition| value(condition, values) }
          end
          # Texts of one kind differ only in which known ones they are, and each question rules out one at most. So one more of
          # each kind than the questions is enough.
          kinds(length, number).lazy.flat_map { |texts| texts.first(asked.size + 1) }.find(&fits)
        end

        # The texts of this length that can be made, one kind after another: made of one character, blank ones first when the
        # number says blank, of spaces that `strip` leaves after a NUL, which it takes, or of one blank character and then
        # another, without a NUL or with one. Those after a NUL come first when the number leaves 1, which asks for them.
        # The texts of one kind answer alike to all but which known ones they are. Those come first, as the ones a person
        # is likely to meet. Of one character, they are every text of each kind but the letters. Of more, every text of each
        # kind but the letters comes after them (#196): a code that lists every text of the first ones still gets another.
        def kinds(length, number)
          blank = [SPACE, [NUL]]
          other = [LETTERS, WIDE_SPACE]
          made = (number.negative? ? blank + other : other + blank).map { |characters| characters.lazy.map { |character| character * length } }
          return made if length < 2

          between = WIDE_SPACE.lazy.map { |character| NUL + character * (length - 1) }
          mixed = [SPACE.permutation(2).to_a, SPACE.product([NUL]) + [NUL].product(SPACE)].map do |pairs|
            pairs.lazy.map { |pair| pair.fetch(0) + pair.fetch(1) * (length - 1) }
          end
          (number.abs % 3 == 1 ? [between, *made, *mixed] : [*made, between, *mixed]) + whole(length, number)
        end

        # Every text of this length of each kind that the number tells apart, but those with a letter, of which LETTERS make
        # enough: blank ones without a NUL and with one, spaces with a wide one, and those spaces after a NUL or before
        # one, which `strip` takes. Blank ones first when the number says blank. Lazy, so that a long text costs only the
        # texts that are tried.
        def whole(length, number)
          blank = [blank(length, 2), blank(length, 1)]
          wide = wide(length)
          shorter = wide(length - 1)
          beside = [shorter.map { |spaces| NUL + spaces }, shorter.map { |spaces| spaces + NUL }]
          number.negative? ? [*blank, wide, *beside] : [wide, *beside, *blank]
        end

        # The blank texts of this length that the size of their number leaves `left` for: 2 without a NUL, 1 with one.
        def blank(length, left)
          return SPACE.repeated_permutation(length).lazy.map(&:join) if left == 2

          [*SPACE, NUL].repeated_permutation(length).lazy.select { |characters| characters.include?(NUL) }.map(&:join)
        end

        # The texts of this length made only of spaces, with at least one that `strip` leaves.
        def wide(length)
          [*WIDE_SPACE, *SPACE].repeated_permutation(length).lazy.select { |characters| characters.intersect?(WIDE_SPACE) }.map(&:join)
        end

        def about?(term, name)
          case term
          when Prover::Term::Unknown then term.name == name
          when Prover::Term::Application then term.arguments.any? { |argument| about?(argument, name) }
          else false
          end
        end

        # What a condition about the characters of a text comes to, with these values. SymbolicText asks nothing else of them.
        def value(term, values)
          case term
          when Prover::Term::Unknown then values.fetch(term.name)
          when Prover::Term::Constant then term.value
          else
            one, *rest = term.arguments.map { |argument| value(argument, values) }
            case term.function
            when :not then !one
            when :and then [one, *rest].all?
            when :or then [one, *rest].any?
            when :abs then one.abs
            when :mod then one % rest.fetch(0)
            when :"=" then one == rest.fetch(0)
            when :< then one < rest.fetch(0)
            else one <= rest.fetch(0)
            end
          end
        end

        # Every real text of this length that has a number of this kind, or nil when they are too many to try. Only blank
        # kinds are tried: `strip` leaves nothing of a text made only of what it takes, and the pattern of spaces then matches
        # it unless it has a NUL. So no blank text has a number that leaves 0.
        def of_kind(length, number)
          return unless number.negative? && length <= SMALL_KIND

          left = number.abs % 3
          left.zero? ? [] : blank(length, left).to_a
        end

        def not_of_kind(length_name, characters, length, number)
          character = Prover::Term::Unknown.new(characters)
          same = Prover::Term.apply(:and, Prover::Term.apply(:"=", Prover::Term::Unknown.new(length_name), Prover::Term::Constant.new(length)),
                                    Prover::SymbolicText.stripped_away(character), Prover::SymbolicText.leaves(character, number.abs % 3))
          Prover::Term.apply(:not, same)
        end

        def allowed?(field, integer)
          return integer >= 0 if field.type == String

          [field.min].compact.all? { |min| integer >= min } && [field.max].compact.all? { |max| integer <= max }
        end

        def id(integer, ids) = integer.between?(1, ids.size) ? ids.fetch(integer - 1) : Internal.id(Aggregate, "no. #{integer}")
      end

      # The same unknowns, with the fields' limits given to the solver rather than asked by the code. Asked by the code,
      # each limit is a path of its own, and a large aggregate has a hundred of them in each of its explorations.
      class Limited < Unknowns
        # Without the declared ones, only what every value has is left: a text's length is never negative.
        def limits(declared: true)
          @named.flat_map do |name, field|
            unknown = Prover::Term::Unknown.new(name)
            min = if field.type == String then 0
                  elsif declared then field.min
                  end
            max = field.max if declared
            low = Prover::Term.apply(:<=, Prover::Term::Constant.new(min), unknown) if min
            high = Prover::Term.apply(:<=, unknown, Prover::Term::Constant.new(max)) if max
            [low, high].compact
          end
        end

        private

        def allowed?(_field, _integer) = true
      end
    end
  end
end
