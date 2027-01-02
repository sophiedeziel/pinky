# frozen_string_literal: true

require "strscan"

module Pinky
  module Internal
    module TLA
      # An element of SANY's XML.
      XML = Data.define(:name, :text, :children) do
        # @implements XML

        # Raises NoAnswer unless the text is one whole element of the XML that SANY writes.
        def self.read(text)
          from(XML::Scanner.new(text).root)
        rescue XML::Refused => e
          raise NoAnswer.new("SANY's XML couldn't be read: #{e.message}.", XML::AGAIN)
        end

        def self.from(plain)
          name, text, children = plain
          new(name:, text:, children: children.map { |child| from(child) })
        end

        def child?(name) = children.any? { |child| child.name == name }
        def child(name) = children.find { |child| child.name == name } || raise(XML::Unexpected, "no #{name} in #{self.name}")

        # What this element has inside, apart from where it is.
        def inside = children.reject { |child| XML::ABOUT.include?(child.name) }

        # The one element inside this one.
        def only
          first, *others = inside
          first && others.empty? ? first : raise(XML::Unexpected, "#{inside.size} elements in #{name}")
        end

        # What a …Ref points at, by its UID.
        def uid = child("UID").text

        # The name that SANY gives it.
        def called = child("uniquename").text

        # The module it is written in, and its first line.
        def file = child("location").child("filename").text
        def line = child("location").child("line").child("begin").text.to_i
      end

      class XML
        # SANY's XML isn't as expected, so nothing can be said about the spec.
        class Unexpected < StandardError; end

        ABOUT = %w[location level].freeze
        AGAIN = "run this again. If it happens again, tell Pinky's maintainers."

        # What the Scanner doesn't read, by its name.
        class Refused < StandardError; end

        # Reads SANY's XML in this process, as nested arrays: the name of an element, its text and its children. Ruby's own XML
        # library can't be loaded here, since it refines Integer, and the prover then follows nothing (RFC 0016). So this reads
        # only what SANY writes: elements without attributes, texts, CDATA, and XML's own entities. Anything else is refused
        # by its name, and never read as empty: a comment, a declaration, an attribute, another entity, another encoding.
        # Texts are as REXML gave them, which read them before (#547): a line break in a text is "\n", and in a CDATA as it is.
        class Scanner
          NAME = /[A-Za-z_][A-Za-z0-9_.-]*/
          DECLARATION = /<\?xml((?:\s+\w+\s*=\s*(?:"[^"]*"|'[^']*'))*)\s*\?>/
          # XML's own order: the version, which has to be there, then the encoding and standalone, each of them or neither.
          SAID = /\A\s+version\s*=\s*(["'])1\.\d+\1(?:\s+encoding\s*=\s*(["'])UTF-8\2)?(?:\s+standalone\s*=\s*(["'])(?:yes|no)\3)?\z/i
          BLANK = /\A[ \t\r\n]*\z/
          ENTITIES = { "lt" => "<", "gt" => ">", "amp" => "&", "quot" => '"', "apos" => "'" }.freeze
          private_constant :NAME, :DECLARATION, :SAID, :BLANK, :ENTITIES

          def initialize(text)
            text = text.dup.force_encoding(Encoding::UTF_8)
            refuse "it isn't UTF-8" unless text.valid_encoding?
            @scanner = StringScanner.new(text)
            # escape: an empty list doesn't say what it will hold.
            @roots = [] #: Array[plain]
            # escape: the same.
            @open = [] #: Array[plain]
          end

          # The one element at the top.
          def root
            declaration
            until @scanner.eos?
              if @scanner.skip(%r{</}) then close
              elsif @scanner.skip(/<!\[CDATA\[/) then cdata
              elsif @scanner.skip(/</) then open
              else text
              end
            end
            refuse "it has #{@roots.size} elements at its top, and not one" unless @roots.size == 1
            refuse "its element #{@open.last&.first} never ends" if @open.any?

            @roots.fetch(0)
          end

          private

          def declaration
            said = @scanner.scan(DECLARATION) or return
            refuse "its declaration isn't a version, then UTF-8 and standalone: #{said}" unless @scanner[1].to_s.match?(SAID)
          end

          def open
            name = @scanner.scan(NAME) or refuse("it has #{kind} at #{@scanner.pos - 1}")
            @scanner.skip(/[ \t\r\n]*/)
            empty = @scanner.skip(%r{/>})
            refuse "its element #{name} has an attribute, or is cut short" unless empty || @scanner.skip(/>/)
            # escape: Steep takes a literal for an Array, and not for [name, text, children].
            element = [name, +"", []] #: plain
            @open.empty? ? @roots << element : @open.fetch(-1).fetch(2) << element
            @open << element unless empty
          end

          # What a < starts that isn't an element.
          def kind
            if @scanner.check(/!--/) then "a comment"
            elsif @scanner.check(/!/) then "a declaration"
            elsif @scanner.check(/\?/) then "a processing instruction"
            else "a < that starts no element"
            end
          end

          def close
            name = @scanner.scan(NAME)
            @scanner.skip(/[ \t\r\n]*/)
            refuse "an end tag is cut short" unless name && @scanner.skip(/>/)
            element = @open.pop or refuse("the end of #{name} has no element to end")
            refuse "the end of #{name} is inside #{element.first}" unless element.first == name
          end

          def cdata
            inside = @scanner.scan_until(/\]\]>/) or refuse("a CDATA never ends")
            into("a CDATA", inside.delete_suffix("]]>"))
          end

          def text
            said = @scanner.scan(/[^<]+/).to_s
            return if @open.empty? && said.match?(BLANK)
            refuse "it has ]]> in a text" if said.include?("]]>")

            into("a text", decoded(said.gsub(/\r\n?/, "\n")))
          end

          def into(what, text)
            element = @open.last or refuse("it has #{what} outside its element")
            element.fetch(1) << text
          end

          def decoded(text)
            text.gsub(/&([^&;<]*)(;?)/) do
              name = ::Regexp.last_match(1).to_s
              refuse "it has an & that starts no entity" if ::Regexp.last_match(2).to_s.empty?
              case name
              when /\A#x(\h{1,6})\z/ then character(::Regexp.last_match(1).to_s.hex)
              when /\A#(\d{1,7})\z/ then character(::Regexp.last_match(1).to_s.to_i)
              else ENTITIES.fetch(name) { refuse "it has the entity &#{name};, which XML doesn't define" }
              end
            end
          end

          # XML 1.0 holds these characters, and no others.
          def character(code)
            held = [0x9, 0xA, 0xD].include?(code) || (0x20..0xD7FF).cover?(code) || (0xE000..0xFFFD).cover?(code) || (0x10000..0x10FFFF).cover?(code)
            held ? code.chr(Encoding::UTF_8) : refuse("it has the character &##{code};, which XML can't hold")
          end

          def refuse(problem) = raise(Refused, problem)
        end
      end
    end
  end
end
