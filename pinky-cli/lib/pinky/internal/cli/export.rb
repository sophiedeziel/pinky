# frozen_string_literal: true

require "fileutils"
require "pathname"
require "securerandom"

module Pinky
  module Internal
    module CLI
      # `pnk export tla AGGREGATE`: writes the first spec of an aggregate from the code, once (RFC 0016, "Exporting a slice").
      # From then on it is the person's file: a spec that followed the code could hold it to nothing. Without a name, it writes
      # the first spec of each module that has none yet (RFC 0035, Export::Every).
      module Export
        FOLDER = "spec"
        USAGE = "write pnk export tla to export every module, or pnk export tla AGGREGATE, such as pnk export tla Crossings::Sailing, " \
                "with --to FOLDER to write elsewhere than in #{FOLDER}/."
        private_constant :FOLDER, :USAGE

        # The exit code.
        def self.run(arguments)
          name, folder = read(arguments)
          require_tla
          App.load
          return Every.run(folder) unless name

          aggregate = find(name)
          home = name.rpartition("::").first.gsub("::", "_")
          files = %w[tla cfg].map { |type| File.join(folder, "#{home}.#{type}") }
          refuse_inside_app(folder, name, home)
          refuse(files, name)
          export, left = export(aggregate, files, folder)
          report(files, export, folder, left)
          DONE
        end

        # Writes the spec of the aggregate's slice in `files`, and gives what TLA::Export made, with the texts that stayed beside the files.
        def self.export(aggregate, files, folder)
          name = aggregate.name.to_s
          bounds = App.settings.bounds(modules.find { |mod| mod.name == name.rpartition("::").first } || raise(ArgumentError, "no module of #{name}"))
          export = written_by_pinky { no_solver_stops { TLA::Export.of(aggregate, modules, folder: App.folder, bounds:, specs: [folder, FOLDER]) } }
          [export, write(folder, { files.fetch(0) => export.tla, files.fetch(1) => export.cfg }, name)]
        end

        # A missing Z3 stops every export, so it isn't one export's failure.
        def self.no_solver_stops
          yield
        rescue Prover::SolverMissing => e
          problem, next_step = e.message.split("\nNext: ", 2)
          raise NoSolver.new(problem.to_s, next_step.to_s)
        end

        # No export can run.
        class NoSolver < Failure; end

        # The aggregate's name, or nil for every module, and the folder, in either order.
        def self.read(arguments)
          kind, *rest = arguments
          at = rest.index("--to")
          _, folder = rest.slice!(at, 2) if at
          name = rest.first
          bad = kind != "tla" || rest.size > 1 || name.to_s.start_with?("-") || (at && (folder.to_s.empty? || folder.to_s.start_with?("-")))
          raise Failure.new("pnk export takes tla, and the name of one aggregate or none.", USAGE) if bad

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

        # The same modules as pnk check: an app.rb may define them itself, without load_app (#360).
        # escape: Steep doesn't know that what extends Pinky::BoundedContext is a Ruby module.
        def self.modules = (_ = App.modules)

        # Every aggregate of the app.
        def self.aggregates
          all = modules.flat_map do |mod|
            # escape: only a private method of the module knows its private constants.
            mod.__send__(:_inside).select { |one| mod.const_defined?(one, false) }.map { |one| mod.const_get(one, false) }
          end
          all.select { |one| one.is_a?(Class) && one < Aggregate }
        end

        def self.find(name)
          all = aggregates
          found = all.find { |one| one.name == name } and return found

          names = all.map { |one| one.name.to_s }.sort
          raise Failure.new("The app has no aggregate #{name}: it has no aggregate at all.", "add one first.") if names.empty?

          meant = Names.closest(name, names.map(&:to_sym)) || names.find { |one| one.split("::").last == name }
          raise Failure.new("The app has no aggregate #{name}.#{" Did you mean #{meant}?" if meant}", "write the full name of one: #{names.join(", ")}.")
        end

        # Pinky loads every file under app/ and refuses one that it can't place, so the app wouldn't load any more.
        def self.refuse_inside_app(folder, name, home)
          return unless inside_app?(folder)

          raise Failure.new("#{folder} is inside app/, or a link in app/ leads there. Pinky loads every file in it, so the app wouldn't load with a spec there.",
                            "write it in #{elsewhere(name, home)}.")
        end

        # The folder may not be there yet, so its nearest one that is there says where it is. Compared as files, whatever their
        # case.
        def self.inside_app?(folder)
          app = "#{App.folder}/app"
          links = Dir.glob("**/*", base: app).map { |one| "#{app}/#{one}" }.select { |one| File.symlink?(one) && File.directory?(one) }
          nearest(full(folder)).ascend.any? { |one| [app, *links].any? { |loaded| File.identical?(one, loaded) } }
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
                      "change that file by hand. To copy from a new export, write one in #{elsewhere(name, File.basename(file, ".*"))}.")
        end

        # Says why the folder is suggested: following the advice as written works.
        def self.elsewhere(name, home) = "a folder that has no spec of #{home} and that pnk can write: pnk export tla #{name} --to #{free(home)}"

        # A folder that has no spec of this module, whatever the one that was asked for is called, and that pnk can write. One that
        # can't be searched may hold a spec (#366). The first one that isn't there, or can't be seen, ends the search: none after it is
        # better, and the search always ends.
        def self.free(home)
          number = 1
          folder = first = room?("tmp") && !inside_app?("tmp/spec") ? "tmp/spec" : "new_spec"
          folder = "#{first}#{number += 1}" until !there?(folder) || (room?(folder) && %w[tla cfg].none? { |type| there?("#{folder}/#{home}.#{type}") })
          folder
        end

        # Whether pnk can make files in the folder, or in the nearest one above it that is there.
        def self.room?(folder)
          path = full(folder)
          path = File.dirname(path) while gone?(path)
          File.directory?(path) && File.writable?(path) && File.executable?(path)
        end

        def self.there?(file) = full(file).then { |path| File.exist?(path) || File.symlink?(path) }

        # Only what is known to be gone: a file in a folder that can't be searched any more is still there.
        def self.gone?(file)
          File.lstat(full(file))
          false
        rescue Errno::ENOENT, Errno::ENOTDIR
          true
        rescue SystemCallError
          false
        end
        private_class_method :gone?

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

        # No file under the spec's name is ever deleted or written over: a person may have saved it a moment ago. So a .tla that
        # was made before the .cfg failed stays. Gives the texts beside them that it couldn't remove.
        def self.write(folder, files, name)
          # escape: an empty list doesn't say what it will hold.
          made = [] #: Array[String]
          # escape: the same.
          left = [] #: Array[String]
          FileUtils.mkdir_p(full(folder))
          files.each { |file, text| create(file, text, made, left) or raise exists(file, name) }
          # Someone may have removed or moved the folder since.
          gone = files.keys.select { |file| gone?(file) }
          raise Errno::ENOENT, gone.join(" and ") if gone.any?

          left
        rescue Failure, SystemCallError => e
          problem, next_step = e.message.split("\nNext: ", 2) if e.is_a?(Failure)
          problem = "#{problem || "The spec can't be written: #{e.message}."}#{unremoved(left.to_a)}"
          stayed = made.to_a.reject { |file| gone?(file) }
          raise Failure.new(problem, next_step || "correct that, and try again.") if stayed.empty?

          again = "correct that, then write both files in #{elsewhere(name, File.basename(files.keys.fetch(0), ".*"))}."
          raise Failure.new("#{problem} This run made #{stayed.join(" and ")}, and left it there.", next_step || again)
        end

        # What a person has to clear away, since no later run does.
        def self.unremoved(left) = left.any? ? " This run couldn't remove #{left.join(" and ")}: remove #{left.one? ? "it" : "them"} by hand." : ""

        # Makes a new file, or gives false when the name is taken. The name appears with the whole text in it: the text is
        # written beside it, under a name that no one else has, and a link is refused where there is a file already. `left` gets the name of
        # that text when it can't be removed, which never hides what went wrong before.
        def self.create(file, text, made, left)
          path = full(file)
          new = ".#{SecureRandom.hex(8)}.new"
          beside = "#{path}#{new}"
          File.open(beside, File::WRONLY | File::CREAT | File::EXCL, binmode: true) do |io|
            io.write(text)
            io.close
            link(beside, path, file)
            made << file
          ensure
            remove(beside) or left << "#{file}#{new}"
          end
          true
        rescue Errno::EEXIST
          false
        end

        # Whether the file is gone.
        def self.remove(beside)
          File.delete(beside)
          true
        rescue Errno::ENOENT, Errno::ENOTDIR
          true
        rescue SystemCallError
          false
        end

        def self.link(beside, path, file)
          File.link(beside, path)
        rescue Errno::ENOTSUP, Errno::EOPNOTSUPP, Errno::EPERM, Errno::ENOSYS, NotImplementedError
          raise Failure.new("The spec can't be written: #{File.dirname(file)} is on a disk that can't make hard links, and without them " \
                            "a file that someone saves meanwhile could be lost.",
                            "write it on another disk, with --to FOLDER, then move both files here.")
        end

        def self.report(files, export, folder, left)
          puts "Created #{files.join(" and ")}. An export never writes over them, so from here they are yours.", *said(files, export, folder, left)
          if export.gaps.any?
            puts "Next: write each of these by hand, then read the rest, and correct what isn't what you meant."
          else
            puts "Next: read #{files.first}, and correct what isn't what you meant."
          end
        end

        # What a person has to know of a spec that was written, but for its first and last line.
        def self.said(files, export, folder, left)
          lines = connection(files, export, folder)
          lines.unshift(unremoved(left).strip) if left.any?
          lines.push("In #{files.last}:", *export.untried.map { |line| "  #{line}" }) if export.untried.any?
          lines.push("Not followed, so the spec allows more there than the code does. Each is a NotFollowed in #{files.first}:", *export.gaps.map { |gap| "  #{gap}" }) if export.gaps.any?
          lines
        end

        # SANY and TLC look for a spec that is used beside the one that uses it.
        def self.connection(files, export, folder)
          elsewhere = export.uses.reject { |file| File.expand_path(File.dirname(file), App.folder) == full(folder) }
          # escape: an empty list doesn't say what it will hold.
          lines = [] #: Array[String]
          lines << "It uses what #{export.uses.join(" and ")} #{export.uses.one? ? "says" : "say"} now." if export.uses.any?
          lines << "#{files.first} can only be read beside #{elsewhere.join(" and ")}: put them in one folder." if elsewhere.any?
          lines.concat(export.notes)
        end
        private_class_method :read, :find, :nearest, :refuse, :exists, :elsewhere, :room?, :full, :write, :unremoved, :create, :remove, :link, :report, :connection
      end
    end
  end
end

require_relative "export/every"
