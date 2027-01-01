# frozen_string_literal: true

require "strscan"

module Pinky
  module Internal
    module TLA
      class Export
        # What the .cfg of another spec says, in every form that TLC takes. Anything else is refused with its line, since a rule or a value
        # that is skipped would be missed by nobody.
        class Settings
          # `name = value`, `name <- definition`, or `name =[Module] value`. `value` is a number, a text, a Named, or an Array of those.
          Given = Data.define(:name, :arrow, :of, :value, :line)

          RULES = %w[INVARIANT INVARIANTS].freeze
          CONSTANTS = %w[CONSTANT CONSTANTS].freeze
          OTHERS = %w[PROPERTY PROPERTIES INIT NEXT SPECIFICATION CONSTRAINT CONSTRAINTS ACTION_CONSTRAINT ACTION_CONSTRAINTS SYMMETRY VIEW ALIAS POSTCONDITION POSTCONDITIONS
                      CHECK_DEADLOCK].freeze
          # What every export has. It says nothing of what is checked.
          ITS_OWN = ["INIT Init", "NEXT Next", "CONSTRAINT Within_steps", "CHECK_DEADLOCK FALSE"].freeze
          # These take one name.
          SINGLE = %w[INIT NEXT SPECIFICATION CHECK_DEADLOCK].freeze
          WORD = /\w+/
          # A line comment ends at either one of these, and so does a line. TLC takes no other white space.
          SPACE = /[ \t\r\n]*/
          LINE = /\\\*[^\r\n]*/
          private_constant :RULES, :CONSTANTS, :OTHERS, :ITS_OWN, :SINGLE, :WORD, :SPACE, :LINE

          # The line of each rule about a state by its name, each Given by its name, and what else says what is checked there, such as "PROPERTY Up".
          # `said` has each line of OTHERS as it is, with the export's own: its keyword, a name, and the line.
          attr_reader :file, :rules, :others, :given, :said

          def initialize(file, text)
            @file = file
            @tokens = tokens(text)
            @rules = {}
            @others = []
            @given = {}
            @said = []
            read until @tokens.empty?
          end

          private

          def read
            keyword, line = @tokens.shift.to_a
            keyword = keyword.to_s
            if CONSTANTS.include?(keyword) then assign while name?
            elsif RULES.include?(keyword) then rule while name?
            elsif OTHERS.include?(keyword)
              found = names(SINGLE.include?(keyword) ? 1 : nil)
              @said.concat(found.empty? ? [[keyword, "", line.to_i]] : found.map { |name| [keyword, name, line.to_i] })
              @others |= found.map { |name| "#{keyword} #{name}" } - ITS_OWN
            else unread(keyword)
            end
          end

          def rule
            name, line = @tokens.shift
            @rules[name.to_s] ||= line.to_i
          end

          def names(most = nil)
            found = [] #: Array[String] # escape: Steep has to be told what an empty list is for.
            found << @tokens.shift.to_a.first.to_s while name? && found.size != most
            found
          end

          def name? = !@tokens.empty? && @tokens.first.first.to_s.match?(/\A#{WORD}\z/) && ![*RULES, *CONSTANTS, *OTHERS].include?(@tokens.first.first)

          def assign
            name, @line = @tokens.shift
            arrow, = @tokens.shift
            unread(arrow) unless %w[= <-].include?(arrow)
            of = (@tokens.shift && @tokens.shift.to_a.first.to_s) if @tokens.first&.first == "["
            unread(@tokens.first&.first) if of && @tokens.shift.to_a.first != "]"
            key = [name, *of].join(" of ")
            raise NoAnswer.new("#{@file}:#{@line}: #{key} is given twice, and TLC takes the last one.", "take one of them out.") if @given.key?(key)

            @given[key] = Given.new(name: name.to_s, arrow: arrow == "<-", of:, value:, line: @line)
          end

          def value
            token, = @tokens.shift
            case token
            when "{" then set
            when /\A\d+\z/ then token.to_i.then { |number| number > Numbers::MOST + 1 ? unread(token) : number }
            when /\A"/ then token[1..-2].to_s
            when /\A#{WORD}\z/ then Values::Named.new(name: token)
            else unread(token)
            end
          end

          def set
            found = [] #: Array[untyped] # escape: a set can hold sets.
            return found if @tokens.first&.first == "}" && @tokens.shift

            loop do
              found << value
              after, = @tokens.shift
              return found if after == "}"

              unread(after) unless after == ","
            end
          end

          # Each word, number, text or sign, with its line, without the comments.
          def tokens(text)
            scanner = StringScanner.new(text)
            found = [] #: Array[[String, Integer]] # escape: the same.
            until scanner.skip(SPACE) && scanner.eos?
              @line = text.byteslice(0, scanner.pos).to_s.count("\n") + 1
              next if scanner.skip(LINE)
              if scanner.skip(/\(\*/)
                comment(scanner)
                next
              end

              found << [scanner.scan(/"[^"\\\n]*"|<-|[={},\[\]]|#{WORD}/) || unread(scanner.getch), @line]
            end
            found
          end

          # (* One can be (* inside *) another. *)
          def comment(scanner)
            depth = 1
            depth += scanner.scan_until(/\(\*|\*\)/) ? (scanner.matched == "(*" ? 1 : -1) : unread("(*") while depth.positive?
          end

          def unread(what)
            raise NoAnswer.new("#{@file}:#{@line}: Pinky can't read #{what ? what.inspect : "the end of the file"} there.", "write it the way that pnk export tla does.")
          end
        end
      end
    end
  end
end
