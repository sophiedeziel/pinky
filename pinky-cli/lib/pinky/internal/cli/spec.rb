# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      # `pnk spec [MODULE]`: checks a module's spec against its requirements, before or after its code exists (RFC 0016, "Checking a
      # spec"). It saves the result beside the spec, where pnk check reads it, since pnk check never runs TLC on a design.
      module Spec
        FOLDER = "spec"
        USAGE = "write pnk spec, or pnk spec MODULE such as pnk spec Crossings, with --fetch-java to fetch a Java first."
        private_constant :FOLDER, :USAGE

        # The exit code: the highest of all the specs that were checked.
        def self.run(arguments)
          name, fetch = read(arguments)
          Export.require_tla
          App.load
          specs = specs(name)
          java = Export.written_by_pinky { fetch ? TLA::Runtime.fetch : TLA::Java.find }
          design = TLA::Design.new(java, Export.modules)
          specs.map { |spec| check(design, spec) }.max || DONE
        end

        def self.read(arguments)
          fetch = arguments.include?("--fetch-java")
          rest = arguments - ["--fetch-java"]
          raise Failure.new("pnk spec takes the name of one module at most, and --fetch-java.", USAGE) if rest.size > 1 || rest.any? { |one| one.start_with?("-") }

          [rest.first, fetch]
        end

        # The specs to check, as paths from the app's folder. A nested module, Harbour::Crossings, is spec/Harbour_Crossings.tla.
        def self.specs(name)
          folder = File.join(App.folder, FOLDER)
          if name
            spec = File.join(FOLDER, "#{name.gsub("::", "_")}.tla")
            return [spec] if File.file?(File.join(App.folder, spec))

            raise Failure.new("There is no #{spec}, so the module #{name} has no spec.", "write it, or start from the code with pnk export tla AGGREGATE.")
          end

          found = Dir.glob("*.tla", base: folder).reject { |file| file.end_with?("Requirements.tla") }.sort
          raise Failure.new("There is no spec in #{FOLDER}/.", "write one, or start from the code with pnk export tla AGGREGATE.") if found.empty?

          found.map { |file| File.join(FOLDER, file) }
        end

        # Checks one spec from the app's folder, says what it found, and saves it. No answer is exit code 2, and saves nothing.
        def self.check(design, spec)
          result = Dir.chdir(App.folder) { Export.written_by_pinky { design.check(spec) } }
          saved = Dir.chdir(App.folder) { TLA::Saved.write(spec, result.saved) }
          puts(*result.lines, "Saved in #{saved}.", "Next: #{result.next_step}")
          result.exit_code
        rescue Failure => e
          warn e.message
          NO_ANSWER
        end
        private_class_method :read, :specs, :check
      end
    end
  end
end
