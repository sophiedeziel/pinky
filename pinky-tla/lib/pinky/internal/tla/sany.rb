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
        NOISE = /\A(\*\*\* Warnings|Parsing file|Semantic processing|Linting of|\*\*\* Errors|Fatal errors while|ERROR: Failed to parse|Residual stack trace|Module definition starting|Semantic errors:)/
        # What XML 1.0 can't hold, as it is or as the \f of a TLA+ text.
        UNHELD = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]/
        TEXT = /"(?:[^"\\]|\\.)*"/
        MISSING = /Substitution missing for symbol (\w+) declared at .*? of module (\w+)(\s+and instantiated in module \w+)?/
        FORM_FEED = /\A(?:[^\\]|\\[^f])*\\f/
        # The parser by itself. It warns when one name has two definitions, of which SANY takes one by their order. The
        # program that gives the XML has the same warnings, and drops them.
        PARSER = "tla2sany.SANY"
        WARNINGS = /^\*\*\* Warnings: \d.*?(?=^Linting of|\z)/m
        private_constant :PARSER, :WARNINGS, :PROGRAM, :OPTIONS, :READ, :MISTAKE, :CHARACTER, :NOISE, :UNHELD, :TEXT, :MISSING, :FORM_FEED

        def initialize(java, tools: Tools.new(java))
          @tools = tools
        end

        def library = @tools.library

        # The spec as SANY's XML. Raises NoAnswer when SANY can't read it, or warns about it.
        def xml(spec, timeout: 120)
          library = self.library # TLC takes it from a property that this program doesn't read.
          done = @tools.run(PROGRAM, spec, timeout:) { library ? [*OPTIONS, "-I", library] : OPTIONS }
          check_names(spec, timeout) if done.status.exitstatus == READ
          case done.status.exitstatus
          when READ then whole(done.out, spec)
          when MISTAKE then raise unconnected(spec, done.out + done.err) || NoAnswer.new("SANY can't read #{spec}:\n#{SANY.messages(done.out + done.err)}", "correct the spec, then run this again.")
          when CHARACTER then raise NoAnswer.new("#{spec} has a character that SANY can't hand over, such as a form feed#{places(spec)}.",
                                                 "take it out of the spec.")
          else raise NoAnswer.new("SANY stopped without an answer about #{spec} (#{done.ending}):\n#{SANY.messages(done.out + done.err)}",
                                  "run this again. If it happens again, tell Pinky's maintainers.")
          end
        end

        # What a spec calls the name of another one: `pass` of Passes is `passes_pass` in Crossings.
        def self.given(name, of, root)
          home = name.match?(/\A[a-z]/) ? Connection::Links.snake(of) : of
          own = name.match?(/\A[a-z]/) ? Connection::Links.snake(root) : root
          name.start_with?("#{own}_") ? name.delete_prefix("#{own}_") : "#{home}_#{name}"
        end

        # What SANY says of a mistake, with its lines, and without the rest.
        def self.messages(text)
          lines = text.scrub.lines.map(&:strip).reject { |line| line.empty? || line.match?(NOISE) }.uniq
          lines.first(12).map { |line| "  #{line}" }.join("\n")
        end

        private

        def check_names(spec, timeout)
          done = @tools.run(PARSER, spec, timeout:) { ["-error-codes"] }
          said = done.out + done.err
          raise NoAnswer.new("SANY stopped while it looked at the names of #{spec} (#{done.ending}):\n#{SANY.messages(said)}", XML::AGAIN) unless done.status.success?

          warned = said.scrub[WARNINGS] or return
          raise NoAnswer.new("One name has two definitions in #{spec}, or in a module that it uses. SANY says:\n#{SANY.messages(warned)}",
                             "give each its own name, or take one out.")
        end

        # SANY names what an INSTANCE doesn't say, and not what to write.
        def unconnected(spec, said)
          missing = said.scrub.scan(MISSING).uniq
          return if missing.empty?

          root = File.basename(spec, ".tla")
          lines = missing.group_by { |_, of, _| of.to_s }.map do |of, all|
            names = all.map { |name, _, _| name.to_s }
            # SANY gives a declared OtherKinds by its name, which leaves out the ids of this spec.
            names << Connection::Links::OTHERS if !names.include?(Connection::Links::OTHERS) && others(spec, of, root) != Connection::Links::OTHERS && unsaid?(spec, of)
            given = names.map { |name| "#{name} <- #{name == Connection::Links::OTHERS ? others(spec, of, root) : SANY.given(name, of, root)}" }
            "  #{of} == INSTANCE #{of} WITH #{given.join(", ")}"
          end
          NoAnswer.new("#{spec} isn't connected to every spec that it uses. An INSTANCE doesn't say what to take for #{missing.map { |name, of, _| "#{name} of #{of}" }.join(", ")}. By the names, that is:\n#{lines.join("\n")}",
                       "write that beside what is there. For an aggregate that this spec doesn't have, give <<>>, and {} for its ids.")
        end

        # Whether `of` has an OtherKinds, and the INSTANCE of it in this spec says nothing of it. Only a definition has ==.
        def unsaid?(spec, of)
          return false unless declared(File.join(File.dirname(spec), "#{of}.tla")).include?(Connection::Links::OTHERS)

          with = Reader.code(File.read(spec, encoding: "UTF-8").scrub)[/\bINSTANCE\s+#{of}\b(.*?)(?=\w+(?:\([^)]*\))?\s*==|\z)/m, 1].to_s
          !with.match?(/\b#{Connection::Links::OTHERS}\s*<-/)
        end

        # What OtherKinds of `of` takes, as Connection::Links works it out: the sets of ids of this spec that `of` has no name
        # for, and its own OtherKinds.
        def others(spec, of, root)
          mine = declared(spec)
          theirs = declared(File.join(File.dirname(spec), "#{of}.tla")).grep(Connection::Links::IDS).map { |name| SANY.given(name, of, root) }
          rest = (mine.grep(Connection::Links::IDS) - theirs) + mine.grep(Connection::Links::OTHERS)
          rest.empty? ? "{}" : rest.join(" \\cup ")
        end

        def declared(file) = File.file?(file) ? Reader.constants(File.read(file, encoding: "UTF-8").scrub) : []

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
