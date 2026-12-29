# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      # SANY, TLA+'s own parser. It reads a spec with every module that it uses, and gives the result as XML.
      class SANY
        PROGRAM = "tla2sany.xml.XMLExporter"
        # No check against the XML's own schema, no layout, and comments without their \* or (* *).
        OPTIONS = %w[-o -t -u].freeze
        # Its exit codes: tla2sany.xml.XMLExporterExitCode.
        READ = 0
        MISTAKE = 2
        CHARACTER = 7
        # What it writes around its messages.
        NOISE = /\A(Parsing file|Semantic processing|Linting of|\*\*\* Errors|Fatal errors while|ERROR: Failed to parse|Residual stack trace|Module definition starting|Semantic errors:)/
        # What XML 1.0 can't hold, as it is or as the \f of a TLA+ text.
        UNHELD = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]/
        TEXT = /"(?:[^"\\]|\\.)*"/
        FORM_FEED = /\A(?:[^\\]|\\[^f])*\\f/
        private_constant :PROGRAM, :OPTIONS, :READ, :MISTAKE, :CHARACTER, :NOISE, :UNHELD, :TEXT, :FORM_FEED

        def initialize(java, tools: Tools.new(java))
          @tools = tools
        end

        # The spec as SANY's XML. Raises NoAnswer when SANY can't read it.
        def xml(spec, timeout: 120)
          library = @tools.library # TLC takes it from a property that this program doesn't read.
          done = @tools.run(PROGRAM, spec, timeout:) { library ? [*OPTIONS, "-I", library] : OPTIONS }
          case done.status.exitstatus
          when READ then whole(done.out, spec)
          when MISTAKE then raise NoAnswer.new("SANY can't read #{spec}:\n#{SANY.messages(done.out + done.err)}", "correct the spec, then run this again.")
          when CHARACTER then raise NoAnswer.new("#{spec} has a character that SANY can't hand over, such as a form feed#{places(spec)}.",
                                                 "take it out of the spec.")
          else raise NoAnswer.new("SANY stopped without an answer about #{spec} (#{done.ending}):\n#{SANY.messages(done.out + done.err)}",
                                  "run this again. If it happens again, tell Pinky's maintainers.")
          end
        end

        # What SANY says of a mistake, with its lines, and without the rest.
        def self.messages(text)
          lines = text.scrub.lines.map(&:strip).reject { |line| line.empty? || line.match?(NOISE) }.uniq
          lines.first(12).map { |line| "  #{line}" }.join("\n")
        end

        private

        def whole(xml, spec)
          return xml if xml.valid_encoding? && xml.rstrip.end_with?("</modules>")

          raise NoAnswer.new("What SANY gave for #{spec} isn't whole.", "run this again. If it happens again, tell Pinky's maintainers.")
        end

        # SANY doesn't say where the character is, nor in which file. A comment can look like a text, so there can be more
        # places than one.
        def places(spec)
          found = Dir.glob("*.tla", base: File.dirname(spec)).sort.flat_map do |file|
            lines = File.readlines(File.join(File.dirname(spec), file), encoding: "UTF-8")
            lines.each_with_index.filter_map { |line, i| "#{file}:#{i + 1}" if unheld?(line.scrub) }
          end
          ", at #{found.join(", ")}" if found.any?
        end

        def unheld?(line) = line.match?(UNHELD) || line.scan(TEXT).any? { |text| FORM_FEED.match?(text.to_s) }
      end
    end
  end
end
