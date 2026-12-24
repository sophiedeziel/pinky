# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      # The app that a command works on: the one whose `app.rb` is in the current folder. That file loads the whole app.
      module App
        FILE = "app.rb"

        def self.load
          file = File.expand_path(FILE)
          unless File.file?(file)
            raise Failure.new("There is no #{FILE} in this folder.", "go to the app's folder, or create an app with pnk new NAME.")
          end

          begin
            require file
          rescue StandardError, ScriptError, Violation => e
            # Pinky's own messages end with a next step already.
            problem, next_step = e.message.split("\nNext: ", 2)
            raise Failure.new("The app doesn't load: #{problem} (#{e.class}#{place(e)})", next_step || "correct it, then run this again.")
          end
        end

        # Where the error comes from. A SyntaxError says so in its message.
        def self.place(error)
          line = error.backtrace&.find { |frame| frame.start_with?(Dir.pwd) }
          ", at #{line[/\A.+?:\d+/]}" if line
        end
        private_class_method :place
      end
    end
  end
end
