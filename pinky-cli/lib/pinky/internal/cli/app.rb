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
          file = File.expand_path(FILE)
          unless File.file?(file)
            raise Failure.new("There is no #{FILE} in this folder.", "go to the app's folder, or create an app with pnk new NAME.")
          end

          begin
            require file
          rescue SystemExit => e
            raise Failure.new("The app doesn't load: it ends the program with exit code #{e.status} (#{e.class}#{place(e)})",
                              "take exit and abort out of #{FILE} and the files it loads, then run this again.")
          rescue NoMemoryError, SystemStackError => e
            raise Failure.new("The app doesn't load: #{e.message} (#{e.class}#{place(e)})",
                              "correct what #{FILE} runs while it loads, then run this again.")
          rescue StandardError, ScriptError, Violation => e
            # Pinky's own messages end with a next step already.
            problem, next_step = e.message.split("\nNext: ", 2)
            raise Failure.new("The app doesn't load: #{problem} (#{e.class}#{place(e)})", next_step || "correct it, then run this again.")
          end
        end

        # The app's own line that the error comes from, and not one of Pinky's or of another gem, which Bundler may have
        # installed inside the app's folder. A SyntaxError says so in its message.
        def self.place(error)
          gems = Gem.path.select { |path| File.directory?(path) }.map { |path| "#{File.realpath(path)}/" }
          line = error.backtrace&.find { |frame| frame.start_with?("#{Dir.pwd}/") && !frame.start_with?(*gems) }
          ", at #{line[/\A.+?:\d+/]}" if line
        end
        private_class_method :place
      end
    end
  end
end
