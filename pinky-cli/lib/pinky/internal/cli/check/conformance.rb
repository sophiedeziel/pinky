# frozen_string_literal: true

require "digest"

module Pinky
  module Internal
    module CLI
      module Check
        # The progress report of a module that has a spec, spec/<Module>.tla (RFC 0016, "The progress report", #183). An app with no spec
        # loads nothing of pinky-tla, and needs no Java.
        class Conformance
          FOLDER = "spec"
          # The most rows that aren't done, said in full. The others are named.
          MOST = 10
          WORDS = { open: "Open", not_checked: "Not checked", not_built: "Not built yet" }.freeze
          LEVELS = { proved: "proved", runtime: "checked at runtime only: it rests on a rule of the module that is only checked at runtime", vacuous: "vacuous", design_only: "design only" }.freeze
          private_constant :MOST, :WORDS, :LEVELS

          attr_reader :module_name, :spec, :progress, :error

          # One for each module of the checks that has a spec, in their order.
          def self.of(checks)
            # escape: Steep reads each pair as a list.
            found = checks.flat_map { |check| check.modules.filter_map { |mod| [check, mod] if File.file?(File.join(App.folder, spec(mod))) } } #: Array[[Checked, Pinky::BoundedContext]]
            return [] if found.empty?

            reader = reader()
            return found.map { |_, mod| new(mod, spec(mod), nil, reader) } if reader.is_a?(String)

            Dir.chdir(App.folder) do
              Prover::Solver.open { |solver| found.map { |check, mod| compare(check, mod, spec(mod), reader, solver) } }
            end
          end

          # Where the spec of a module is, from the app's folder, as pnk spec names it.
          def self.spec(mod) = File.join(FOLDER, "#{mod.name.to_s.gsub("::", "_")}.tla")

          # A Reader, or why there is none.
          def self.reader
            require "pinky-tla"
            require "pinky/internal/tla/conformance/progress"
            java = TLA::Java.find
            # As pnk spec reads it: with Pinky's own module.
            TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: TLA::Tools.new(java, library: TLA::Tools::LIBRARY)))
          rescue LoadError => e
            raise unless e.path == "pinky-tla"

            "pnk check compares a module with its spec only with the gem pinky-tla, which isn't in this app's bundle.\n" \
              'Next: add gem "pinky-tla", group: :development, require: false to the Gemfile, in the git block that has pinky-cli, then run bundle install.'
          rescue TLA::NoAnswer => e
            e.message
          end

          def self.compare(check, mod, spec, reader, solver)
            levels = check.levels
            level_of = ->(rule) { levels.rules.find { |one| one.rule.equal?(rule) }&.level || :runtime }
            # escape: Steep doesn't narrow a Ruby module by the module it extends.
            progress = TLA::Conformance::Progress.of(spec, (_ = App.modules), reader:, solver:, tries: TLA::Conformance::Tries.of(check.reached), level_of:,
                                                                        searched: levels.search.words, saved: TLA::Saved.of(spec))
            # escape: pinky-cli names the types of pinky-tla by what it asks of them (_Progress), since an app may not have that library.
            new(mod, spec, (_ = progress))
          rescue TLA::NoAnswer => e
            new(mod, spec, nil, e.message)
          end
          private_class_method :reader, :compare

          def initialize(mod, spec, progress, error = nil)
            @module_name = mod.name.to_s
            @spec = spec
            @progress = progress
            @error = error
          end

          # Whether --strict passes for this spec.
          def complete? = !@error && @progress&.complete? == true

          # Why --strict fails for this spec, in a few words.
          def short
            progress = @progress or return "#{@spec} has no answer"

            said = ["#{progress.done} of #{progress.total} done"]
            said << "#{Levels.counted(progress.outside.size, "thing")} outside it" if progress.outside.any?
            said << "its pnk spec result isn't a pass (#{progress.saved.state.to_s.tr("_", " ")})" unless progress.saved.pass?
            "#{@spec} has #{said.join(", ")}"
          end

          def to_s
            progress = @progress or return "Conformance of #{@module_name} to #{@spec}: no answer, as said below."

            outside = progress.outside.size
            lines = ["Conformance of #{@module_name} to #{@spec}: #{progress.done} of #{progress.total} done#{", and #{Levels.counted(outside, "thing")} outside the spec" if outside.positive?}"]
            lines << "pnk spec: #{progress.saved.problem}" unless progress.saved.pass?
            *blocks, last = [lines.join("\n"), *left(progress), *outside(progress), *done(progress), *not_compared(progress)]
            [*blocks, "#{last}\nNext: #{progress.next_step.gsub("\n", "\n      ")}"].join("\n\n")
          end

          # What the contract file records of it, or nil when the comparison has no answer (RFC 0016).
          def recorded
            progress = @progress or return

            files = progress.files.map { |file| Contract::Fingerprint.new(name: File.basename(file), sha256: Digest::SHA256.file(File.join(App.folder, file)).hexdigest) }
            rows = progress.items.map { |item| Contract::Row.new(group: item.group.to_s, name: item.name, status: item.status.to_s, level: (item.level.to_s if item.done?)) }
            Contract::Spec.new(path: @spec, files:, rows: rows.sort_by { |row| [row.group, row.name] }, outside: progress.outside.map(&:name).sort, not_compared: progress.not_compared.map(&:name).sort)
          end

          # As data, for --json. The format is provisional (RFC 0008).
          def to_h
            progress = @progress
            said = Document.told(@error)
            return { module: @module_name, spec: @spec, error: said[:message], next: said[:next] } unless progress

            saved = progress.saved
            {
              module: @module_name, spec: @spec, done: progress.done, total: progress.total, complete: progress.complete?,
              saved: { state: saved.state, exit_code: saved.exit_code, pass: saved.pass?, problem: saved.problem, next: saved.next_step },
              items: progress.items.map { |item| item(progress, item) }, outside: progress.outside.map { |item| item(progress, item) },
              not_compared: progress.not_compared.map(&:to_h), error: nil, next: progress.next_step
            }
          end

          private

          def item(progress, item)
            {
              group: item.group, name: item.name, meaning: item.meaning, status: item.status, level: item.level, broken: nil, tried: item.tried,
              run: item.run&.then { |one| Calls.data(one) }, reason: item.reasons.join("\n").then { |text| text unless text.empty? }, notes: item.notes,
              next: (progress.next(item) unless item.done?), file: item.file, line: item.line
            }
          end

          # What isn't done, by its status: the first MOST in full.
          def left(progress)
            waiting = progress.items.reject(&:done?)
            full = waiting.first(MOST)
            sections = full.group_by(&:status).map { |status, items| [WORDS.fetch(status), *items.map { |item| row(item) }].join("\n") }
            more = waiting.drop(MOST)
            sections << "And #{more.size} more:\n#{more.map { |item| "  #{item.group} #{item.name} (#{item.status.to_s.tr("_", " ")})" }.join("\n")}" if more.any?
            sections
          end

          def outside(progress)
            return [] if progress.outside.empty?

            [["Outside the spec", *progress.outside.map { |item| row(item) }].join("\n")]
          end

          # A proved row is counted. A searched one keeps its line, since searched is never said without its bounds.
          def done(progress)
            done = progress.items.select(&:done?)
            return [] if done.empty?

            listed, proved = done.partition { |item| item.level != :proved }
            all = "(pnk check --json lists every row)"
            return ["Done: #{proved.size}, all proved #{all}"] if listed.empty?

            [["Done", *listed.map { |item| row(item) }, *("  and #{proved.size} more, all proved #{all}" if proved.any?)].join("\n")]
          end

          def not_compared(progress)
            left = progress.not_compared
            return [] if left.empty?

            ["Not compared by Pinky yet: #{left.map { |one| "#{one.name} (line #{one.line})" }.join(", ")}."]
          end

          def row(item)
            # What a row means helps to do it. A done row has its level alone: --json has the rest.
            details = item.done? ? [level(item)] : [*item.meaning, *item.reasons]
            details << "tried: #{item.tried}" if item.tried && !item.done?
            run = item.run&.then { |one| Calls.of(one).map { |line| "      #{line}" } } || []
            ["  #{item.group} #{item.name} (#{item.file}:#{item.line})", *details.map { |one| "    #{one}" }, *run].join("\n")
          end

          def level(item)
            case item.level
            when :searched then item.tried.to_s.start_with?("searched") ? item.tried.to_s : "searched: #{item.tried}"
            when :vacuous then "vacuous: #{item.notes.first}"
            when :design_only then "design only, checked by pnk spec: #{item.notes.join("; ")}"
            else LEVELS.fetch(item.level || :proved)
            end
          end

        end
      end
    end
  end
end
