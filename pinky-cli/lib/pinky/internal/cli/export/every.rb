# frozen_string_literal: true

require "strscan"

module Pinky
  module Internal
    module CLI
      module Export
        # `pnk export tla` without a name: the first spec of each module that has none yet, one after the other (RFC 0035). The specs
        # that others use come first, so that a later one uses them. A spec that is there is left alone. What is done is judged by
        # aggregate: each run names every aggregate that no spec has.
        module Every
          # A module that has aggregates: their names, the slice that its spec starts from, and the modules to write that need each
          # aggregate of it, by the aggregate. `chosen` says whether a module that needs one decided the slice.
          Home = Data.define(:name, :aggregates, :slice, :needed, :chosen) do
            # @implements Home

            # The module's name as a file writes it.
            def written = name.gsub("::", "_")
          end

          # What became of one module: :created, :there or :failed, the aggregates that no spec has, and what was written.
          Done = Data.define(:home, :state, :missing, :export, :files)

          # The exit code.
          def self.run(folder)
            all = Export.written_by_pinky { ordered(homes(folder)) }
            raise Failure.new("The app has no aggregate, so there is nothing to export.", "add one first.") if all.empty?

            first = all.fetch(0)
            Export.refuse_inside_app(folder, first.slice.aggregate.name.to_s, first.written)
            done = all.map { |home| one(home, folder, all).tap { $stdout.flush } }
            summary(done, folder)
          end

          # Each module that has an aggregate, with the slice that its spec starts from. That is the slice of the aggregate that brings in the
          # most of the module, the first by name of those that bring in as many (RFC 0035, rule 2), unless a module to write needs an
          # aggregate that it doesn't have. Then it is the first such slice that has all those that are needed: a spec that lacked one would
          # stop that module's export on every run. When no slice has them all, nothing is written.
          def self.homes(folder)
            options = Export.aggregates.group_by { |kind| kind.name.to_s.rpartition("::").first }.to_h do |name, kinds|
              slices = kinds.sort_by(&:name).map { |kind| Slice.of(kind, Export.modules) }
              [name, slices.each_with_index.sort_by { |slice, at| [-slice.aggregates.size, at] }.map(&:first)]
            end
            written = options.keys.reject { |name| %w[tla cfg].any? { |type| Export.there?(File.join(folder, "#{name.gsub("::", "_")}.#{type}")) } }
            chosen = options.transform_values { |slices| slices.fetch(0) }
            # Each choice can change what the others need, so it is made again until none changes. Each slice is chosen once at most.
            options.values.sum(&:size).times do
              needed = needed(chosen, written)
              picks = written.to_h { |name| [name, options.fetch(name).find { |slice| (needs(needed, name) - slice.aggregates).empty? } || chosen.fetch(name)] }
              break if picks <= chosen

              chosen.merge!(picks)
            end
            needed = needed(chosen, written)
            refuse_apart(needed, chosen, written)
            chosen.map do |name, slice|
              Home.new(name:, aggregates: options.fetch(name).map(&:aggregate).sort_by(&:name), slice:, needed: needed[name] || Hash.new,
                       chosen: slice != options.fetch(name).fetch(0))
            end
          end

          # For each module, its aggregates that the spec of a module to write has the records of, with the modules that need each one.
          def self.needed(chosen, written)
            # escape: an empty hash doesn't say what it will hold.
            needed = {} #: Hash[String, Hash[kind, Array[String]]]
            written.each do |name|
              chosen.fetch(name).outside.select(&:held).each do |one|
                home = one.aggregate.name.to_s.rpartition("::").first
                ((needed[home] ||= {})[one.aggregate] ||= []) << name unless home == name
              end
            end
            needed
          end

          def self.needs(needed, name) = needed[name]&.keys || []

          # No spec of a module can have two aggregates that no flow connects, so the modules that need them can't all be written now.
          def self.refuse_apart(needed, chosen, written)
            name = written.find { |one| (needs(needed, one) - chosen.fetch(one).aggregates).any? } or return

            wanted = needed.fetch(name).sort_by { |kind, _| kind.name.to_s }.map { |kind, users| "#{kind}, which #{names(users.sort, "and")} #{users.one? ? "needs" : "need"}" }
            first = needed.fetch(name).keys.min_by(&:name)
            raise Failure.new("No spec was written: no spec of #{name} can have #{wanted.size == 2 ? "both #{wanted.join(", and ")}" : "all of #{names(wanted, "and")}"}, since no flow connects them.",
                              "choose which of them spec/#{name.gsub("::", "_")}.tla has, and export it by name first, such as pnk export tla #{first}. " \
                              "Then run pnk export tla again.")
          end

          # A module after those whose records its spec has, and modules that use each other by name: each time, the first by name of those
          # whose specs it needs are written, or use it in turn. So the order in which the app's files load doesn't show.
          def self.ordered(homes)
            named = homes.to_h { |home| [home.name, home] }
            uses = named.transform_values { |home| uses(home) & named.keys }
            # escape: an empty list doesn't say what it will hold.
            done = [] #: Array[String]
            left = named.keys.sort
            until left.empty?
              # There is always one: the modules that use each other and no module that is left.
              ready = left.find { |name| uses.fetch(name).all? { |one| done.include?(one) || reached(uses, one).include?(name) } } || left.fetch(0)
              done << left.delete(ready).to_s
            end
            done.map { |name| named.fetch(name) }
          end

          # The modules whose records a module's spec has.
          def self.uses(home) = home.slice.outside.select(&:held).map { |one| one.aggregate.name.to_s.rpartition("::").first }.uniq

          # The modules that a module uses, itself included, and those that they use, and so on.
          def self.reached(uses, name) = [name].tap { |seen| seen.each { |one| seen.concat(uses.fetch(one, []) - seen) } }

          # Writes the spec of one module, unless one is there, and says what became of it. A failure is said on its own, and
          # stops none of the others. Only a missing Z3 stops them all.
          def self.one(home, folder, all)
            files = %w[tla cfg].map { |type| File.join(folder, "#{home.written}.#{type}") }
            there = files.select { |file| Export.there?(file) }
            return left_alone(home, folder, files, there) if there.any?

            lacking(home, folder, all)
            export, left = Export.export(home.slice.aggregate, files, folder)
            users = home.needed.fetch(home.slice.aggregate, []).sort
            from = ", from #{home.slice.aggregate}#{", which #{users.join(" and ")} #{users.one? ? "needs" : "need"}" if home.chosen}" if home.aggregates.size > 1
            puts "#{home.name}: created #{files.join(" and ")}#{from}.", *Export.said(files, export, folder, left).map { |line| "  #{line}" }
            missing = missing(home, folder)
            puts(*missing_here(home, missing)) if missing.any?
            Done.new(home:, state: :created, missing:, export:, files:)
          rescue NoSolver
            raise
          rescue Failure => e
            failed(home, folder, e)
          end

          # A spec that is there, and that this one would use, lacks an aggregate that this one needs: the export would stop there on every run.
          # Modules that use each other are left out, since neither uses the other's spec.
          def self.lacking(home, folder, all)
            graph = all.to_h { |one| [one.name, uses(one)] }
            all.each do |other|
              next if other == home || !graph.fetch(home.name).include?(other.name) || reached(graph, other.name).include?(home.name)

              file = spec(other, folder) or next
              held = home.slice.outside.select(&:held).map(&:aggregate)
              kind = (missing(other, folder) & held).min_by(&:name) or next
              raise Failure.new("#{file} has no variable for #{kind}, and the spec of #{home.name} needs it from there, so it wasn't written.",
                                "add #{kind} to #{file}: export it elsewhere, pnk export tla #{kind} --to #{Export.free(home(kind))}, then copy in what is missing. " \
                                "Then run pnk export tla again.")
            end
          end

          def self.left_alone(home, folder, files, there)
            without = ", without #{files.last}" if there == files.take(1)
            puts "#{home.name}: left alone, since #{there.fetch(0)} is there already#{without}."
            missing = missing(home, folder)
            puts(*missing_there(home, folder, missing)) if missing.any?
            Done.new(home:, state: :there, missing:, export: nil, files:)
          rescue Failure => e
            failed(home, folder, e)
          end

          def self.failed(home, folder, error)
            problem, next_step = error.message.split("\nNext: ", 2)
            warn "#{home.name}: #{problem.to_s.gsub("\n", "\n  ")}", "  Next: #{next_step}"
            Done.new(home:, state: :failed, missing: judged(home, folder), export: nil, files: [])
          end

          # What a spec that was there has, or all of the module's aggregates when there is none that can be read.
          def self.judged(home, folder)
            missing(home, folder)
          rescue Failure
            home.aggregates
          end

          # The aggregates of the module that its spec has no variable for (RFC 0035, rule 4): all of them when there is no spec.
          def self.missing(home, folder)
            file = spec(home, folder) or return home.aggregates

            declared = Declared.in(file, File.read(File.expand_path(file, App.folder), encoding: "UTF-8"))
            home.aggregates.reject { |kind| declared.any?(/\A#{Internal::Names.id_of(kind).name.delete_suffix("_id")}(?:__\d+)?\z/) }
          rescue SystemCallError => e
            raise Failure.new("Pinky can't read #{file}: #{e.message[/\A[^@]+/].to_s.strip}.", "make it a file that can be read, or take it away.")
          end

          # The module's spec in the folder that is written to, or else in the app's own, as an export looks for it.
          def self.spec(home, folder) = [folder, FOLDER].uniq.map { |one| File.join(one, "#{home.written}.tla") }.find { |file| File.file?(File.expand_path(file, App.folder)) }

          def self.missing_here(home, missing)
            ["  No flow connects #{names(missing, "or")} with #{home.slice.aggregate}, so this spec doesn't have #{missing.one? ? "it" : "them"}.", add(missing)]
          end

          def self.missing_there(home, folder, missing)
            file = spec(home, folder)
            said = file ? "#{file} has no variable for #{names(missing, "or")}" : "There is no #{File.join(folder, "#{home.written}.tla")}"
            ["  #{said}, so no spec has #{missing.one? ? "that aggregate" : "these aggregates"}.", add(missing)]
          end

          def self.add(missing)
            first = missing.fetch(0)
            command = "pnk export tla #{first} --to #{Export.free(home(first))}"
            "  Next: to add #{missing.one? ? "it, export it elsewhere, #{command}" : "them, export each elsewhere, such as #{command}"}, then copy in what is missing."
          end

          def self.summary(done, folder)
            created = done.select { |one| one.state == :created }
            failed = done.count { |one| one.state == :failed }
            missing = done.flat_map(&:missing)
            counts(created.size, failed)&.then { |line| puts line }
            if missing.any? then puts "#{missing.size} #{missing.one? ? "aggregate is" : "aggregates are"} in no spec: #{names(missing, "and")}."
            elsif created.empty? then puts "Every aggregate is in a spec. An export never writes over one."
            end
            puts "Next: #{next_step(done, created, failed, missing, folder)}"
            return NO_ANSWER if failed.positive?

            missing.any? ? FOUND : DONE
          end

          # What was written and what failed, or nil when neither.
          def self.counts(created, failed)
            failures = "#{failed} #{failed == 1 ? "export" : "exports"} failed"
            return "#{failures}, and no spec was written." if created.zero? && failed.positive?
            return if created.zero?

            yours = created == 1 ? "it, so from here it is yours" : "them, so from here they are yours"
            "Created #{created} #{created == 1 ? "spec" : "specs"}#{", and #{failures}" if failed.positive?}. An export never writes over #{yours}."
          end

          def self.next_step(done, created, failed, missing, folder)
            if failed.positive?
              modules = done.select { |one| one.state == :failed }.map { |one| one.home.name }
              return "do what the Next: line of #{names(modules, "and")} says, on standard error, then run pnk export tla again."
            end

            if created.any?
              gaps = "write each NotFollowed by hand, then " if created.any? { |one| one.export&.gaps&.any? }
              rest = " Then add the #{missing.one? ? "aggregate" : "aggregates"} that no spec has, as the lines above say." if missing.any?
              return "#{gaps}read #{created.fetch(0).files.fetch(0)}, and correct what isn't what you meant.#{" Then read the others in the order above." if created.size > 1}#{rest}"
            end
            if missing.any?
              command = "pnk export tla #{missing.fetch(0)} --to #{Export.free(home(missing.fetch(0)))}"
              return "export #{missing.one? ? "#{missing.fetch(0)} elsewhere, #{command}" : "each of these elsewhere, such as #{command}"}, then copy in what is missing."
            end
            first = done.fetch(0).home.slice.aggregate
            "change a spec by hand. To export one again, write it elsewhere, such as pnk export tla #{first} --to #{Export.free(home(first))}."
          end

          def self.home(kind) = kind.name.to_s.rpartition("::").first.gsub("::", "_")

          def self.names(items, word) = items.size < 3 ? items.join(" #{word} ") : "#{items.take(items.size - 1).join(", ")} #{word} #{items.last}"
          private_class_method :homes, :needed, :needs, :refuse_apart, :ordered, :uses, :reached, :one, :lacking, :left_alone, :failed, :judged, :missing, :spec, :missing_here, :missing_there, :add, :summary, :counts, :next_step, :home, :names

          # The variables that a spec declares, read from its text alone, since Pinky may not read the rest of it: every VARIABLE and
          # VARIABLES of its module, each over as many lines as it takes. What it can't tell apart is refused, and never taken as missing.
          module Declared
            # What a spec can have before its module and after it, comments, strings and names.
            START = /-{4,}\s*MODULE\s+\w+\s*-{4,}/
            THE_END = /={4,}/
            NAME = /\w+/
            private_constant :START, :THE_END, :NAME

            # The names, or a Failure that names the file.
            def self.in(file, text)
              raise Failure.new("#{file} isn't text in UTF-8.", "save it as UTF-8.") unless text.valid_encoding?

              words = words(file, text)
              words.each_with_index.flat_map do |word, at|
                next [] unless %w[VARIABLE VARIABLES].include?(word)
                raise unread(file, "a VARIABLE in a proof") if at.positive? && words[at - 1] == "NEW"


                # escape: an empty list doesn't say what it will hold.
                names = [] #: Array[String]
                at += 1
                while (name = words[at]) && name.match?(/\A#{NAME}\z/o)
                  names << name
                  break unless words[at + 1] == ","

                  at += 2
                end
                names
              end
            end

            # The words and signs of the module, without its comments and strings.
            def self.words(file, text)
              scanner = StringScanner.new(text)
              scanner.skip_until(START) or raise unread(file, "no line that starts its module, such as ---- MODULE Name ----")
              # escape: an empty list doesn't say what it will hold.
              words = [] #: Array[String]
              until scanner.eos?
                if scanner.skip(/\s+|\\\*[^\n]*|"(?:\\.|[^"\\])*"/) then next
                elsif scanner.skip(/\(\*/) then comment(scanner, file)
                elsif scanner.check(START) then raise unread(file, "a module inside it")
                elsif scanner.skip(THE_END) then return words
                else words << scanner.scan(/#{NAME}|./om).to_s
                end
              end
              raise unread(file, "no line of ==== that ends its module")
            end

            # Skips a comment, which can hold others.
            def self.comment(scanner, file)
              depth = 1
              while depth.positive?
                scanner.skip_until(/\(\*|\*\)/) or raise unread(file, "a comment that never ends")
                depth += scanner.matched == "(*" ? 1 : -1
              end
            end

            def self.unread(file, what)
              Failure.new("Pinky can't read which variables #{file} declares: it has #{what}.", "correct that in #{file}, then run pnk export tla again.")
            end
            private_class_method :words, :comment, :unread
          end
        end
      end
    end
  end
end
