# frozen_string_literal: true

require "fileutils"

module Pinky
  module Internal
    module CLI
      # `pnk export tla AGGREGATE`: writes the first spec of an aggregate from the code, once (RFC 0016, "Exporting a slice").
      # From then on it is the person's file: a spec that followed the code could hold it to nothing.
      module Export
        FOLDER = "spec"
        USAGE = "write pnk export tla AGGREGATE, such as pnk export tla Crossings::Sailing, with --to FOLDER to write it elsewhere than in #{FOLDER}/."
        private_constant :FOLDER, :USAGE

        def self.run(arguments)
          name, folder = read(arguments)
          require_tla
          App.load
          aggregate = find(name)
          home = name.rpartition("::").first.gsub("::", "_")
          files = %w[tla cfg].map { |type| File.join(folder, "#{home}.#{type}") }
          refuse(files, name, folder)
          bounds = App.settings.bounds(modules.find { |mod| mod.name == name.rpartition("::").first } || raise(ArgumentError, "no module of #{name}"))
          export = written_by_pinky { TLA::Export.of(aggregate, modules, folder: File.realpath(Dir.pwd), bounds:) }
          write(folder, { files.fetch(0) => export.tla, files.fetch(1) => export.cfg })
          report(files, export)
        end

        # The aggregate's name and the folder, in either order.
        def self.read(arguments)
          kind, *rest = arguments
          at = rest.index("--to")
          _, folder = rest.slice!(at, 2) if at
          name = rest.first
          bad = kind != "tla" || rest.size != 1 || name.to_s.start_with?("-") || (at && (folder.to_s.empty? || folder.to_s.start_with?("-")))
          raise Failure.new("pnk export takes tla and the name of one aggregate.", USAGE) if bad || name.nil?

          [name, folder || FOLDER]
        end

        # An app without a spec needs neither pinky-tla nor TLC, so pnk doesn't depend on it.
        def self.require_tla
          require "pinky-tla"
        rescue LoadError => e
          raise unless e.path == "pinky-tla"

          raise Failure.new("pnk export needs the gem pinky-tla, which isn't in this app's bundle.",
                            'add gem "pinky-tla", group: :development, require: false to the Gemfile, beside pinky-cli, then run bundle install.')
        end

        # escape: Steep doesn't know that what extends Pinky::Module is a Ruby module.
        def self.modules = (_ = Layout.modules)

        def self.find(name)
          all = modules.flat_map do |mod|
            # escape: only a private method of the module knows its private constants.
            mod.__send__(:inside).select { |one| mod.const_defined?(one, false) }.map { |one| mod.const_get(one, false) }
          end
          aggregates = all.select { |one| one.is_a?(Class) && one < Aggregate }
          found = aggregates.find { |one| one.name == name } and return found

          names = aggregates.map { |one| one.name.to_s }.sort
          raise Failure.new("The app has no aggregate #{name}: it has no aggregate at all.", "add one first.") if names.empty?

          meant = Names.closest(name, names.map(&:to_sym)) || names.find { |one| one.split("::").last == name }
          raise Failure.new("The app has no aggregate #{name}.#{" Did you mean #{meant}?" if meant}", "write the full name of one: #{names.join(", ")}.")
        end

        def self.refuse(files, name, folder)
          there = files.find { |file| File.exist?(file) || File.symlink?(file) } or return

          raise Failure.new("#{there} exists already, and an export never writes over a spec.",
                            "change that file by hand. To copy from a new export, write one elsewhere: pnk export tla #{name} --to #{folder == "tmp/spec" ? "tmp/spec2" : "tmp/spec"}.")
        end

        # What stops an export is no answer: exit code 2. Pinky's own messages end with a next step.
        def self.written_by_pinky
          yield
        rescue TLA::NoAnswer, Prover::SolverMissing, Prover::SolverFault, Violation, ArgumentError => e
          problem, next_step = e.message.split("\nNext: ", 2)
          raise unless next_step

          raise Failure.new(problem.to_s, next_step)
        end

        def self.write(folder, files)
          FileUtils.mkdir_p(folder)
          # Only a new file is written, also when someone made one since.
          files.each { |file, text| File.write(file, text, mode: File::WRONLY | File::CREAT | File::EXCL) }
        rescue SystemCallError => e
          raise Failure.new("The spec can't be written: #{e.message}.", "correct that, remove what was written of #{files.keys.join(" and ")}, and try again.")
        end

        def self.report(files, export)
          puts "Created #{files.join(" and ")}. An export never writes over them, so from here they are yours."
          puts "In #{files.last}:", *export.untried.map { |line| "  #{line}" } if export.untried.any?
          if export.gaps.any?
            puts "Not followed, so the spec allows more there than the code does. Each is a NotFollowed in #{files.first}:", *export.gaps.map { |gap| "  #{gap}" }
            puts "Next: write each of these by hand, then read the rest, and correct what isn't what you meant."
          else
            puts "Next: read #{files.first}, and correct what isn't what you meant."
          end
        end
        private_class_method :read, :require_tla, :modules, :find, :refuse, :written_by_pinky, :write, :report
      end
    end
  end
end
