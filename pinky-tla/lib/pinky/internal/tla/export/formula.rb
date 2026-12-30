# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # A condition that is TLA+ already.
        Asked = Data.define(:text)

        # Writes what the prover followed as TLA+.
        class Formula
          # How strongly a piece of TLA+ holds together. What is weaker gets parentheses.
          Written = Data.define(:text, :level)
          ATOM = 0
          ARITHMETIC = 1
          COMPARISON = 2
          JUNCTION = 3
          OPEN = 4

          # A line longer than this is broken where TLA+ lets it.
          WIDTH = 100
          SIGNS = { "+": "+", "-": "-", "*": "*", div: "\\div", mod: "%" }.freeze
          OPPOSITE = { "<" => ">=", ">" => "<=", "=" => "#" }.freeze
          STRIPPED = "it asks whether strip leaves nothing, which isn't what Blank means: a no-break space is blank too. " \
                     "Ask text.strip.match?(/\\A[[:space:]]*\\z/)"
          UNSTRIPPED = "it asks for spaces without strip, which isn't what Blank means: a NUL is taken by strip. " \
                       "Ask text.strip.match?(/\\A[[:space:]]*\\z/)"
          UNWRITTEN = "it compares a text with one that TLA+ can't write, or that TLC and Ruby count in two ways"
          CHARACTERS = ", its characters"
          private_constant :CHARACTERS, :ATOM, :ARITHMETIC, :COMPARISON, :JUNCTION, :OPEN, :WIDTH, :SIGNS, :OPPOSITE, :STRIPPED, :UNSTRIPPED, :UNWRITTEN

          # What the prover asks of a text's length and its characters, for each way to ask whether it is blank. It is taken
          # from the prover itself, so that no second description of it can be wrong.
          def self.question(&ask)
            path = Prover::Exploration.paths(:length, :characters) { |length, characters| ask.call(Prover::SymbolicText.new(length, characters)) }.first
            path&.conditions&.first or raise ArgumentError, "the prover asks nothing"
          end

          def self.questions
            @questions ||= { question { |text| text.strip.match?(Spaces::ONLY) } => :blank, question { |text| text.strip.empty? } => STRIPPED,
                             question { |text| text.match?(Spaces::ONLY) } => UNSTRIPPED }.freeze
          end

          # What Following finds asked of a text, with other names for its length and its characters.
          def self.asked(term)
            names = unknowns(term)
            characters = names.find { |name| name.end_with?("characters") } or return

            questions[plain(term, characters)]
          end

          def self.blank?(term) = asked(term) == :blank

          # The prover's names for the characters of the two texts that this compares, or nil.
          def self.compared(term)
            one, other = names = unknowns(term).select { |name| name.end_with?(CHARACTERS) }.uniq
            return unless one && other && names.size == 2

            length, characters, other_length, other_characters = [one, other].flat_map do |name|
              [name.name.delete_suffix(CHARACTERS).to_sym, name].map { |unknown| Prover::Term::Unknown.new(unknown) }
            end
            return unless length && characters && other_length && other_characters

            names if term == Prover::SymbolicText.same(length, characters, other_length, other_characters)
          end

          # The question with the names that `questions` has.
          def self.plain(term, characters)
            case term
            when Prover::Term::Unknown then Prover::Term::Unknown.new(term.name == characters ? :characters : :length)
            when Prover::Term::Application then Prover::Term::Application.new(term.function, term.arguments.map { |argument| plain(argument, characters) })
            else term
            end
          end

          def self.unknowns(term)
            case term
            when Prover::Term::Unknown then [term.name]
            when Prover::Term::Application then term.arguments.flat_map { |argument| unknowns(argument) }
            else []
            end
          end

          # The text that this compares one with, or nil: the prover asks for its length and its characters at once.
          def self.known(asked)
            return unless asked.function == :and && asked.arguments.size == 2

            length, characters = asked.arguments.map do |part|
              part.arguments.last if part.is_a?(Prover::Term::Application) && part.function == :"=" && part.arguments.first.is_a?(Prover::Term::Unknown)
            end
            return unless length.is_a?(Prover::Term::Constant) && characters.is_a?(Prover::Term::Constant)

            text = Prover::SymbolicText.numbered(characters.value)
            text if text && text.length == length.value
          end

          # A text as TLA+ writes it, or nil: XML can't hold every character that SANY reads, and TLC counts two for one above
          # U+FFFF, where Ruby counts one.
          def self.quoted(text)
            text = text.encode(Encoding::UTF_8)
            return if text.match?(/[\u0000-\u0008\u000B-\u001F\u007F-\u009F\uFFFE\uFFFF]/) || text.each_char.any? { |character| character.ord > 0xFFFF }

            "\"#{text.gsub(/["\\]/) { |character| "\\#{character}" }.gsub("\n", "\\n").gsub("\t", "\\t")}\""
          end

          def self.not_followed(where) = "NotFollowed(#{quoted(where) || "\"the app\""}"

          # `prefix` and then `text`, whose other lines start under its first one.
          def self.hang(prefix, text) = prefix + text.gsub("\n", "\n#{" " * prefix.size}")

          # A list with one line or more for each part, each with its comment.
          def self.list(sign, parts) = parts.map { |text, comment| [*Formula.comment(comment), hang("#{sign} ", text)].join("\n") }.join("\n")

          # The same for texts without a comment.
          def self.lines(sign, texts) = texts.map { |text| hang("#{sign} ", text) }.join("\n")

          # A sentence of the app as comments. SANY hands over no control character.
          def self.comment(sentence)
            return [] unless sentence

            sentence.encode(Encoding::UTF_8, invalid: :replace, undef: :replace).split(/[\n\r]+/).map { |line| "\\* #{line.gsub(/[[:cntrl:]\uFFFE\uFFFF]/, " ")}".rstrip }
          end

          # A status is written as a text.
          def self.status(name)
            quoted(name.name) or raise NoAnswer.new("TLA+ can't write the status #{name.inspect}.", "give it a name of letters, digits and _.")
          end

          def initialize(numbers)
            @numbers = numbers
            @written = {}
            @lengths = {}
            @texts = {}
            @statuses = {}
          end

          # Says that the fields of `subject` are written as the block writes their names.
          def give(subject)
            subject.fields.each do |field|
              name = :"#{subject.owner} #{field.name}"
              text = yield field.name
              next @written[name] = text unless field.type == String

              @lengths[name] = "Len(#{text})"
              @texts[:"#{name}, its characters"] = text
            end
            machine = subject.aggregate&.machine
            @written[:"#{subject.owner} #{machine.name}"] = @statuses[subject.owner] = yield(machine.name) if machine
            self
          end

          # The tree, with Unfollowed in place of each question that TLA+ can't ask in the same words.
          def sayable(tree, place)
            return tree unless tree.is_a?(Choice)

            reason = unsayable(tree.condition)
            return Unfollowed.new(where: place, reason:) if reason

            yes = sayable(tree.yes, place)
            no = sayable(tree.no, place)
            yes == no ? yes : Choice.new(condition: tree.condition, yes:, no:)
          end

          # A tree of true and false.
          def truth(tree) = truth_of(tree).text

          # A tree of values, with `instead` where the code wasn't followed.
          def value(tree, instead = nil) = value_of(tree, instead).text

          private

          def truth_of(tree)
            case tree
            when true then Written.new(text: "TRUE", level: ATOM)
            when false then Written.new(text: "FALSE", level: ATOM)
            when Asked then Written.new(text: tree.text, level: OPEN)
            when Unfollowed then Written.new(text: "#{Formula.not_followed(tree.where)}, TRUE)", level: ATOM)
            when Choice then choice(tree)
            else raise ArgumentError, "#{tree.inspect} is neither true nor false"
            end
          end

          def choice(tree)
            sides = [tree.yes, tree.no]
            return condition(tree.condition, tree.yes == true) if sides.all? { |side| settled?(side) }
            return joined("/\\", split(tree, false)) if sides.include?(false)
            return joined("\\/", split(tree, true)) if sides.include?(true)

            conditional(tree) { |side| truth_of(side) }
          end

          def settled?(side) = side == true || side == false

          # The conditions that all have to hold, when one that doesn't gives `ending` as false. With true, those of which one is enough.
          def split(tree, ending)
            return [truth_of(tree)] unless tree.is_a?(Choice)

            yes = tree.yes
            no = tree.no
            return [condition(tree.condition, !ending), *split(yes, ending)] if no == ending && !settled?(yes)
            return [condition(tree.condition, ending), *split(no, ending)] if yes == ending && !settled?(no)

            [truth_of(tree)]
          end

          def joined(sign, parts)
            texts = parts.map { |part| within(part, COMPARISON) }
            line = texts.join(" #{sign} ")
            text = line.size > WIDTH || line.include?("\n") ? Formula.lines(sign, parts.map(&:text)) : line
            Written.new(text:, level: JUNCTION)
          end

          def conditional(tree)
            asked = condition(tree.condition, true).text
            yes = yield(tree.yes).text
            no = yield(tree.no).text
            line = "IF #{asked} THEN #{yes} ELSE #{no}"
            broken = [Formula.hang("IF ", asked), Formula.hang("THEN ", yes), Formula.hang("ELSE ", no)].join("\n")
            Written.new(text: line.size > WIDTH || line.include?("\n") ? broken : line, level: OPEN)
          end

          def value_of(tree, instead)
            case tree
            when Choice then conditional(tree) { |side| value_of(side, instead) }
            when Unfollowed then Written.new(text: instead || raise(ArgumentError, "nothing is written in place of what wasn't followed"), level: ATOM)
            when Text then Written.new(text: Formula.quoted(tree.value).to_s, level: ATOM)
            when Symbol then Written.new(text: Formula.status(tree), level: ATOM)
            when nil then raise ArgumentError, "nothing is known of this value"
            else number(tree)
            end
          end

          def within(written, level) = written.level > level ? Formula.hang("(", "#{written.text})") : written.text

          # The condition, or its opposite.
          def condition(asked, holds)
            return status(asked, holds) if asked.is_a?(InStatus)
            return Written.new(text: "#{@statuses.fetch(asked.other)} #{holds ? "=" : "#"} #{@statuses.fetch(asked.owner)}", level: COMPARISON) if asked.is_a?(SameStatus)

            texts = Formula.compared(asked)
            return Written.new(text: texts.map { |name| @texts.fetch(name) }.join(holds ? " = " : " # "), level: COMPARISON) if texts

            text = about_text(asked)
            return text_condition(text, asked, holds) if text

            left = asked.arguments.fetch(0)
            right = asked.arguments.fetch(1)
            sign = asked.function == :"=" ? "=" : "<"
            left, right, sign = right, left, ">" if sign == "<" && left.is_a?(Prover::Term::Constant)
            left, right = right, left if sign == "=" && left.is_a?(Prover::Term::Constant)
            lengths = asked.arguments.any? { |side| Formula.unknowns(side).any? { |name| @lengths.key?(name) } }
            sides = [left, right].map { |side| within(number(side, lengths), ARITHMETIC) }
            Written.new(text: sides.join(" #{holds ? sign : OPPOSITE.fetch(sign)} "), level: COMPARISON)
          end

          def status(asked, holds)
            status = @statuses.fetch(asked.owner)
            names = asked.statuses.map { |name| Formula.status(name) }
            text = names.size == 1 ? "#{status} #{holds ? "=" : "#"} #{names.first}" : "#{status} #{holds ? "\\in" : "\\notin"} {#{names.join(", ")}}"
            Written.new(text:, level: COMPARISON)
          end

          def text_condition(name, asked, holds)
            text = @texts.fetch(name)
            return Written.new(text: "#{"~" unless holds}Blank(#{text})", level: ATOM) if Formula.blank?(asked)

            Written.new(text: "#{text} #{holds ? "=" : "#"} #{Formula.quoted(Formula.known(asked).to_s)}", level: COMPARISON)
          end

          # Why TLA+ can't ask this, or nil.
          def unsayable(asked)
            return unless asked.is_a?(Prover::Term::Application)

            return if Formula.compared(asked) || !about_text(asked)

            question = Formula.asked(asked)
            return question if question.is_a?(String)
            return if question

            text = Formula.known(asked)
            UNWRITTEN unless text && Formula.quoted(text)
          end

          # The prover's name for the characters of the one text that this is about, or nil.
          def about_text(asked) = Formula.unknowns(asked).find { |name| @texts.key?(name) }

          def number(term, lengths = false)
            case term
            when Prover::Term::Constant then constant(term.value, lengths)
            when Prover::Term::Unknown then Written.new(text: @written[term.name] || @lengths[term.name] || @texts.fetch(term.name), level: ATOM)
            else
              parts = term.arguments.map { |argument| within(number(argument, lengths), ATOM) }
              sign = SIGNS.fetch(term.function)
              Written.new(text: parts.size == 1 ? "-#{parts.first}" : parts.join(" #{sign} "), level: ARITHMETIC)
            end
          end

          def constant(value, lengths)
            text = @numbers.write(value, lengths:)
            Written.new(text:, level: text.start_with?("-") ? ARITHMETIC : ATOM)
          end
        end
      end
    end
  end
end
