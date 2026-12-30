# frozen_string_literal: true

require "json"

module Pinky
  module Internal
    module CLI
      # What a command prints with --json: one JSON document, and nothing else on standard output (RFC 0008, "The command
      # line"). A program reads it, so what a command found is in it as data, and each next step as a value of its own.
      module Document
        # Raised when anything in a document changes. It is provisional (RFC 0008).
        FORMAT = 1
        OPTION = "--json"

        # The arguments without --json, or nil when it isn't among them. Twice is a mistake, which the command then says.
        def self.asked(arguments)
          at = arguments.index(OPTION)
          arguments.take(at) + arguments.drop(at + 1) if at
        end

        # Prints what the block found, and returns the exit code that it holds. A command that couldn't do what it was asked
        # has a document too, with the reason under `error`. Its words are on standard error, as without --json.
        def self.print(command)
          apart do |out|
            document = answer(command) { yield }
            out.puts JSON.generate(document)
            document.fetch(:exit_code)
          end
        end

        # A text of Pinky's as a message and its next steps, which a person reads on lines that start with "Next: ". Two ways
        # out are two lines.
        def self.told(text)
          # escape: an empty list doesn't say what it will hold.
          steps = [] #: Array[String]
          # escape: the same.
          said = [] #: Array[String]
          within = false
          text.to_s.lines(chomp: true).each do |line|
            step = line[/\A\s*Next: (.*)/, 1]
            if step then steps << step
            # What a next step goes on with is written further to the right.
            elsif within && line.start_with?("  ") then steps << "#{steps.pop} #{line.strip}"
            else said << line
            end
            within = !step.nil? || (within && line.start_with?("  "))
          end
          { message: (said.join("\n") if said.any?), next: (steps.uniq.join("\n") if steps.any?) }
        end

        # Runs the block with standard output for the document alone. What the app prints goes to standard error, also from a
        # process that it starts: so it is the file descriptor that changes, and not only $stdout. It isn't put back: pnk ends
        # after this, and until then a thread or an at_exit of the app may still print.
        def self.apart
          STDOUT.flush
          out = STDOUT.dup
          begin
            STDOUT.reopen(STDERR)
            yield out
          ensure
            out.close
          end
        end
        private_class_method :apart

        def self.answer(command)
          plain({ format: FORMAT, command:, **yield })
        rescue Failure => e
          warn e.message
          failed(command, e.message)
        rescue SystemExit
          said = "The program was ended while pnk was running.\nNext: take exit and abort out of the app and its threads."
          warn said
          failed(command, said)
        rescue Violation, StandardError, ScriptError, NoMemoryError, SystemStackError => e
          warn e.full_message(highlight: false)
          failed(command, "pnk #{command} failed: #{e.message.lines.first.to_s.chomp} (#{e.class})\nNext: report this to Pinky.")
        end
        private_class_method :answer

        def self.failed(command, text)
          said = told(text)
          plain({ format: FORMAT, command:, exit_code: NO_ANSWER, error: said[:message], next: said[:next] })
        end
        private_class_method :failed

        # Names as texts, and every text as UTF-8, with the app's own files by their paths from its folder.
        def self.plain(value)
          case value
          when Hash then value.to_h { |name, held| [name.to_sym, plain(held)] }
          when Array then value.map { |held| plain(held) }
          when Symbol, ::Module then plain(value.to_s)
          when String then Check.short(Value.utf8?(value) ? Value.plain(value).encode(Encoding::UTF_8) : value.dup.force_encoding(Encoding::UTF_8).scrub)
          when Integer, Float, true, false, nil then value
          else raise ArgumentError, "a document holds plain values only, got #{value.class}"
          end
        end
        private_class_method :plain
      end
    end
  end
end
