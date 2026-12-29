# frozen_string_literal: true

module Pinky
  module Internal
    # `pnk`, the command line (RFC 0008). What an app may rely on is the commands and their exit codes.
    module CLI
      # The exit codes of RFC 0008 that a command can give so far. 1, "the answer is no", comes with `pnk check`.
      DONE = 0
      NO_ANSWER = 2

      # A command that couldn't do what it was asked, and what to do next.
      class Failure < StandardError
        def initialize(problem, next_step)
          super("#{problem}\nNext: #{next_step}")
        end
      end

      # Runs the command that `arguments` name, and returns its exit code.
      def self.run(arguments)
        name, *rest = arguments
        case name
        when "new" then New.run(rest)
        when "console" then Console.run(rest)
        when "export" then Export.run(rest)
        when "--help" then puts USAGE
        else raise Failure.new("#{name ? "pnk has no command #{name}" : "pnk needs a command"}. It has:\n#{USAGE}", "write one of these.")
        end
        DONE
      rescue Failure => e
        warn e.message
        NO_ANSWER
      end

      USAGE = <<~TEXT.chomp
        pnk new NAME              Create an app with one small module.
        pnk console               Open a Ruby prompt with the app loaded, on an empty store.
        pnk export tla AGGREGATE  Write the first spec of an aggregate, in TLA+, from the code.
      TEXT
      private_constant :USAGE
    end
  end
end

require_relative "cli/app"
require_relative "cli/settings"
require_relative "cli/new"
require_relative "cli/console"
require_relative "cli/export"
