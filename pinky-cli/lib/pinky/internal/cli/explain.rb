# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      # `pnk explain [MODULE]`: says in plain language what a module does, what it refuses, and how strongly each of its rules
      # holds (RFC 0008). How strongly is only known once the app is searched and proved, so it takes as long as a check.
      module Explain
        # Returns the exit code: DONE when it could say all of it, also of a rule that breaks, since `pnk check` is what
        # judges. NO_ANSWER when another run may give other levels.
        def self.run(arguments)
          if arguments.include?("--json")
            raise Failure.new("pnk explain --json isn't built yet.", "run pnk explain without it, and read what it prints.")
          end

          name, *rest = arguments
          if rest.any? || name&.start_with?("-")
            raise Failure.new("pnk explain takes the name of one module, or nothing.", "write pnk explain, or pnk explain and a module's name.")
          end

          Check.load_app
          # Before anything runs, as in a check.
          unloaded = App.unloaded
          checks = Check.listening { Check.results(Check.planned(name, "explain")) }
          verdict = Check::Verdict.new(checks, unloaded)
          puts Check.short([*about(checks), *judged(verdict, name)].join("\n\n"))
          unsure = verdict.no_answer or return DONE

          warn Check.short(unsure)
          NO_ANSWER
        end

        def self.about(checks)
          checks.flat_map { |check| check.modules.map { |mod| About.new(mod, check).to_s } }
        rescue ArgumentError => e
          problem, next_step = e.message.split("\nNext: ", 2)
          raise Failure.new("The app can't be explained: #{problem}", next_step || "report this to Pinky.")
        end
        private_class_method :about

        # A reader mustn't take an explanation for a check that passed.
        def self.judged(verdict, name)
          return [] if verdict.problems.empty?

          ["pnk check#{" #{name}" if name} finds #{Levels.counted(verdict.problems.size, "problem")} now, so what is said above may not be what the app is meant to do.\n" \
           "Next: run pnk check#{" #{name}" if name}, which says what to correct."]
        end
        private_class_method :judged
      end
    end
  end
end

require_relative "explain/about"
