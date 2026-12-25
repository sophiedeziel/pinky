# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      # The app that a command works on: the one whose `app.rb` is in the current folder. That file loads the whole app.
      module App
        FILE = "app.rb"

        # Loads the app, or raises Failure. An app that ends the program while it loads must not decide the exit code: with
        # `exit 0`, a check of nothing would look like a pass. An Interrupt goes through, since it comes from the person.
        # `exit!` can't be caught.
        def self.load
          folder = Dir.pwd
          file = "#{folder}/#{FILE}"
          unless File.file?(file)
            raise Failure.new("There is no #{FILE} in this folder.", "go to the app's folder, or create an app with pnk new NAME.")
          end

          begin
            require file
          rescue SystemExit => e
            raise Failure.new(problem("it ends the program with exit code #{e.status}", e, folder),
                              "take exit and abort out of #{FILE} and the files it loads, then run this again.")
          rescue NoMemoryError, SystemStackError => e
            raise Failure.new(problem(e.message, e, folder), "correct what #{FILE} runs while it loads, then run this again.")
          rescue StandardError, ScriptError, Violation => e
            # Pinky's own messages end with a next step already.
            message, next_step = e.message.split("\nNext: ", 2)
            raise Failure.new(problem(message.to_s, e, folder), next_step || "correct it, then run this again.")
          end
        end

        # The app's settings, from the `pinky.yml` beside `app.rb`, once the app is loaded. It looks nowhere else, and no
        # option or environment variable changes a bound, so every machine reads the same ones (RFC 0012).
        def self.settings = Settings.read(Dir.pwd, Layout.modules)

        # What went wrong, with paths from the app's folder. Ruby's own suggestion is only in detailed_message, beside an
        # excerpt of the code, which may be Pinky's and is left out.
        def self.problem(message, error, folder)
          first, *rest = message.lines(chomp: true)
          suggestion = error.detailed_message(highlight: false)[/^Did you mean\?.*/m]
          line = place(error, folder)
          # A message such as one for a misspelled keyword names the line already.
          at = ", at #{line}" if line && !message.match?(/#{Regexp.escape(line)}(?!\d)/)
          ["The app doesn't load: #{first} (#{error.class}#{at})", *rest, *suggestion]
            .join("\n").gsub("#{folder}/", "")
        end
        private_class_method :problem

        # The app's own line that the error comes from, and not one of Pinky's or of another gem, which Bundler may have
        # installed inside the app's folder. A SyntaxError in the app starts with its own place.
        def self.place(error, folder)
          return if error.is_a?(SyntaxError) && error.message.start_with?("#{folder}/")

          gems = Gem.path.select { |path| File.directory?(path) }.map { |path| "#{File.realpath(path)}/" }
          line = error.backtrace&.find { |frame| frame.start_with?("#{folder}/") && !frame.start_with?(*gems) }
          line[/\A.+?:\d+/] if line
        end
        private_class_method :place
      end
    end
  end
end
