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
          file = entry
          folder = self.folder
          @sources = sources
          begin
            Libraries.loading_app(folder) { require file }
          rescue SystemExit => e
            # pnk check refuses the calls that Ruby can't catch while the app loads too (#415).
            called = CLI.refused(e)
            raise Failure.new(problem(called ? "it calls #{called}" : "it ends the program with exit code #{e.status}", e, folder),
                              "take #{called || "exit and abort"} out of #{FILE} and the files it loads, then run this again.")
          rescue NoMemoryError, SystemStackError => e
            raise Failure.new(problem(e.message, e, folder), "correct what #{FILE} runs while it loads, then run this again.")
          rescue StandardError, ScriptError, Violation => e
            # Pinky's own messages end with a next step already.
            message, next_step = e.message.split("\nNext: ", 2)
            raise Failure.new(problem(message.to_s, e, folder), next_step || "correct it, then run this again.")
          end
        end

        # The file that loads the app, in the folder where pnk started, or Failure when that is no app's.
        def self.entry
          @folder = here
          file = "#{@folder}/#{FILE}"
          return file if File.file?(file)

          raise Failure.new("There is no #{FILE} in this folder.", "go to the app's folder, or create an app with pnk new NAME.")
        end

        # The folder that pnk started in. The app may have changed the current one since.
        def self.folder = @folder || here

        def self.here = Layout.utf8(File.realpath(Dir.pwd))
        private_class_method :here

        # The Ruby files under app/ that aren't what they were just before the app was loaded: new, gone or with another text.
        def self.edited
          before = @sources || {}
          now = sources
          (before.keys | now.keys).reject { |path| before[path] == now[path] }.sort
        end

        # Their texts, by their paths from the app's folder.
        def self.sources
          Dir.glob("app/**/*.rb", base: folder).select { |path| File.readable?("#{folder}/#{path}") && File.file?("#{folder}/#{path}") }
             .to_h { |path| [path, File.binread("#{folder}/#{path}")] }
        end
        private_class_method :sources

        # The app's settings, from the `pinky.yml` beside `app.rb`, once the app is loaded. It looks nowhere else, and no
        # option or environment variable changes a bound, so every machine reads the same ones (RFC 0012).
        def self.settings = Settings.read(folder, modules)

        # Every Pinky module of the app, those that load_app loaded first. An app.rb may require its files itself (RFC 0011),
        # and then only Ruby knows them all. A module that a test made for itself isn't the app's (RFC 0014).
        def self.modules
          tests = "#{folder}/test/"
          others = ObjectSpace.each_object(Module).select do |mod|
            # escape: Steep doesn't narrow a Ruby module by the module it extends.
            mod.is_a?(Pinky::BoundedContext) && mod.name && !Layout.defining_file(_ = mod).to_s.start_with?(tests)
          end
          # escape: the same.
          Layout.modules | (_ = others.sort_by { |mod| mod.name.to_s })
        end

        # The Ruby files under app/ that nothing has required, by their paths from the app's folder (RFC 0011). One that was
        # read with `load` is among them: Ruby keeps no list of those.
        def self.unloaded
          loaded = $LOADED_FEATURES.to_set { |file| Layout.utf8(File.exist?(file) ? File.realpath(file) : file) }
          Dir.glob("app/**/*.rb", base: folder).sort.reject { |file| loaded.include?(File.realpath(file, folder)) }
        end

        # A message in UTF-8, as the paths are, with a mark in place of what isn't UTF-8. An error of the app may hold anything.
        def self.text(message) = message.dup.force_encoding(Encoding::UTF_8).scrub

        # What went wrong, with paths from the app's folder. Ruby's own suggestion is only in detailed_message, beside an
        # excerpt of the code, which may be Pinky's and is left out.
        def self.problem(message, error, folder)
          message = text(message)
          first, *rest = message.lines(chomp: true)
          suggestion = text(error.detailed_message(highlight: false))[/^Did you mean\?.*/m]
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
          return if error.is_a?(SyntaxError) && text(error.message).start_with?("#{folder}/")

          gems = Gem.path.select { |path| File.directory?(path) }.map { |path| "#{Layout.utf8(File.realpath(path))}/" }
          line = error.backtrace&.map { |frame| Layout.utf8(frame) }&.find { |frame| frame.start_with?("#{folder}/") && !frame.start_with?(*gems) }
          line[/\A.+?:\d+/] if line
        end
        private_class_method :place
      end
    end
  end
end
