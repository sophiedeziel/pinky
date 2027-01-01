# frozen_string_literal: true

module Pinky
  module Internal
    # `pnk`, the command line (RFC 0008). What an app may rely on is the commands and their exit codes.
    module CLI
      # The exit codes of RFC 0008: the answer is yes, it is no, or there is none.
      DONE = 0
      FOUND = 1
      NO_ANSWER = 2

      # A command that couldn't do what it was asked, and what to do next.
      class Failure < StandardError
        def initialize(problem, next_step)
          super("#{problem}\nNext: #{next_step}")
        end
      end

      # What pnk says when the app's code ended the program while a command ran, and what to do. A call that the check refuses
      # (Proof::Ending) is named, since its SystemExit says which one it was. `more` follows the next step for any other.
      def self.ended(error, more = "")
        called = refused(error)
        return "The program was ended while pnk was running.\nNext: take exit and abort out of the app and its threads.#{more}" unless called

        "The program was ended while pnk was running: the app called #{called}.\nNext: take #{called} out of the app and its threads."
      end

      # The call that a check refused, which raised this SystemExit, or nil.
      def self.refused(error) = (error.message if defined?(Proof::Ending) && Proof::Ending::CALLS.include?(error.message))

      # Runs the command that `arguments` name, and returns its exit code.
      def self.run(arguments)
        name, *rest = arguments
        case name
        when "new" then New.run(rest)
        when "check" then return Check.run(rest)
        when "explain" then return Explain.run(rest)
        when "diff" then return Diff.run(rest)
        when "console" then Console.run(rest)
        when "export" then return Export.run(rest)
        when "spec" then return Spec.run(rest)
        when "help", "-h", "--help" then puts USAGE
        else raise Failure.new("#{name ? "pnk has no command #{name}" : "pnk needs a command"}. It has:\n#{USAGE}", "write one of these.")
        end
        DONE
      rescue Failure => e
        warn e.message
        NO_ANSWER
      end

      USAGE = <<~TEXT.chomp
        pnk new NAME                Create an app with one small module.
        pnk check [MODULE]          Search and prove the app's rules, and say what was found.
        pnk explain [MODULE]        Say what a module does, what it refuses, and how strongly its rules hold.
        pnk diff BASE               Compare the contracts with another commit's, and say what is breaking or weaker.
        pnk console                 Open a Ruby prompt with the app loaded, on an empty store.
        pnk export tla [AGGREGATE]  Write the first spec of each module, or of one aggregate, in TLA+, from the code.
        pnk spec [MODULE]           Check a spec against its requirements with TLC, before or after its code.
        pnk help                    List the commands. Also -h and --help.
      TEXT
      private_constant :USAGE
    end
  end
end

require_relative "cli/document"
require_relative "cli/app"
require_relative "cli/ratchet"
require_relative "cli/settings"
require_relative "cli/ratchet/judged"
require_relative "cli/new"
require_relative "cli/console"
require_relative "cli/check"
require_relative "cli/explain"
require_relative "cli/diff"
require_relative "cli/export"
require_relative "cli/spec"
