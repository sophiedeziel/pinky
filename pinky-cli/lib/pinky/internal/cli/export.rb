# frozen_string_literal: true

require "fileutils"
require "pathname"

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
          refuse_inside_app(folder, name, home)
          refuse(files, name)
          bounds = App.settings.bounds(modules.find { |mod| mod.name == name.rpartition("::").first } || raise(ArgumentError, "no module of #{name}"))
          export = written_by_pinky { TLA::Export.of(aggregate, modules, folder: App.folder, bounds:) }
          write(folder, { files.fetch(0) => export.tla, files.fetch(1) => export.cfg }, name)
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
                            'add gem "pinky-tla", group: :development, require: false to the Gemfile, in the git block that has pinky-cli, then run bundle install.')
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

        # Pinky loads every file under app/ and refuses one that it can't place, so the app wouldn't load any more.
        def self.refuse_inside_app(folder, name, home)
          inside = "#{App.folder}/app"
          # The folder may not be there yet, so its nearest one that is there says where it is. Compared as files, whatever their case.
          return unless File.exist?(inside) && nearest(full(folder)).ascend.any? { |one| File.identical?(one, inside) }

          raise Failure.new("#{folder} is inside app/, where Pinky loads every file, so the app wouldn't load with a spec there.",
                            "write it elsewhere: pnk export tla #{name} --to #{free(home)}.")
        end

        def self.nearest(path)
          path = File.dirname(path) until File.exist?(path)
          Pathname.new(File.realpath(path))
        end

        def self.refuse(files, name)
          there = files.select { |file| there?(file) }
          return if there.empty?

          # A run that was killed between the two files leaves this, and so can a person.
          alone = ", without #{files.last}. A run that was stopped can leave that" if there == files.take(1)
          raise exists(there.fetch(0), name, alone)
        end

        def self.exists(file, name, alone = nil)
          Failure.new("#{file} exists already#{alone}, and an export never writes over a spec.",
                      "change that file by hand. To copy from a new export, write one elsewhere: pnk export tla #{name} --to #{free(File.basename(file, ".*"))}.")
        end

        # A folder that has no spec of this module, whatever the one that was asked for is called.
        def self.free(home)
          number = 1
          folder = "tmp/spec"
          folder = "tmp/spec#{number += 1}" while %w[tla cfg].any? { |type| there?("#{folder}/#{home}.#{type}") }
          folder
        end

        def self.there?(file) = full(file).then { |path| File.exist?(path) || File.symlink?(path) }

        # From the folder that pnk started in: the app may have changed the current one since.
        def self.full(path) = File.expand_path(path, App.folder)

        # What stops an export is no answer: exit code 2. Pinky's own messages end with a next step.
        def self.written_by_pinky
          yield
        rescue TLA::NoAnswer, Prover::SolverMissing, Prover::SolverFault, Violation, ArgumentError => e
          problem, next_step = e.message.split("\nNext: ", 2)
          raise unless next_step

          raise Failure.new(problem.to_s, next_step)
        end

        def self.write(folder, files, name)
          # escape: Steep needs the type of an empty Hash.
          made = {} #: Hash[String, File::Stat]
          # escape: the same, for an empty Array.
          written = [] #: Array[String]
          FileUtils.mkdir_p(full(folder))
          files.each do |file, text|
            create(file, text, made) or raise exists(file, name)
            written << file
          end
        rescue Failure, SystemCallError => e
          left = made.to_h.reject { |file, stat| take_away(full(file), stat, files.fetch(file), written.to_a.include?(file)) }.keys
          said = " #{left.join(" and ")} was made by this run and is still there: it has changed since, or couldn't be removed." if left.any?
          raise Failure.new("The spec can't be written: #{e.message}.#{said}", "correct that, and try again.") unless e.is_a?(Failure)
          raise e unless said

          problem, next_step = e.message.split("\nNext: ", 2)
          raise Failure.new("#{problem}#{said}", next_step.to_s)
        end

        # Only a new file is written, also when someone made one since: then this is false.
        def self.create(file, text, made)
          File.open(full(file), File::WRONLY | File::CREAT | File::EXCL) do |io|
            made[file] = io.stat
            io.write(text)
          end
          true
        rescue Errno::EEXIST
          false
        end

        # Removes a file that this run made, as long as it is that file and holds what this run wrote: all of `text` when it
        # was written `whole`, or else its start. Whether it did.
        def self.take_away(path, stat, text, whole)
          now = File.lstat(path)
          there = File.binread(path)
          return false unless [now.dev, now.ino] == [stat.dev, stat.ino] && (whole ? text.b == there : text.b.start_with?(there))

          File.delete(path)
          true
        rescue Errno::ENOENT
          true
        rescue SystemCallError
          false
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
        private_class_method :read, :require_tla, :modules, :find, :refuse_inside_app, :nearest, :refuse, :exists, :free, :there?, :full, :written_by_pinky, :write, :create, :take_away, :report
      end
    end
  end
end
