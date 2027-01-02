# frozen_string_literal: true

require_relative "calls"
require_relative "parts"
require_relative "promises"
require_relative "environment"
require_relative "tries"

module Pinky
  module Internal
    module TLA
      module Conformance
        # How far a module is built against its spec: one Item for each thing that the spec asks for, what the module has and the spec
        # doesn't, and what Pinky doesn't compare yet (RFC 0016, "The progress report"). It puts together the rows of Declared, Calls, Parts
        # and Promises, and says nothing that they don't.
        #
        #   Progress.of("spec/Crossings.tla", modules, reader:, solver:, tries:, level_of:, searched:, saved:)
        class Progress
          # `group` is :action, :flow, :part, :requirement, :invariant, :postcondition, :record, :start, :environment (what Environment says
          # of the other modules) or :outside. `status` is :open,
          # :not_checked, :not_built or :done. A done one has a `level`: :proved, :searched, :runtime (it rests on a rule that is only checked
          # at runtime), :vacuous (nothing shows that it checks anything, #172) or :design_only (only TLC checks it, and pnk spec passed).
          # `tried` says how far real calls or the search went, for a searched one. `meaning` is the comment that the spec has for it, or nil.
          # `pinkys` is true where only a later Pinky can close the gap.
          Item = Data.define(:group, :name, :meaning, :status, :level, :tried, :run, :reasons, :notes, :file, :line, :pinkys) do
            # @implements Item

            def done? = status == :done
          end

          # What the spec defines and no Item compares.
          Left = Data.define(:name, :reason, :line)

          # Open first, then what isn't checked, then what isn't built, then what is done (RFC 0016).
          STATUSES = %i[open not_checked not_built done].freeze
          # An open action comes before an open invariant: correcting a call usually corrects the state.
          GROUPS = %i[action flow part start record environment postcondition invariant requirement outside].freeze
          LEVELS = %i[proved searched vacuous design_only runtime].freeze
          # How Calls and Rules say that a NotFollowed is still there.
          NOT_FOLLOWED = "a person still has to write"
          private_constant :GROUPS, :NOT_FOLLOWED

          attr_reader :spec, :items, :outside, :not_compared, :saved

          # `spec` is its path from the app's folder. `level_of` gives the level of one of the module's own rules, as the check judged it,
          # and `searched` the check's search in words. `saved` is what TLA::Saved says of the spec. Raises NoAnswer as the comparisons do.
          def self.of(spec, modules, reader:, solver:, tries:, level_of:, searched:, saved:)
            read = reader.read(spec)
            folder = File.dirname(spec)
            declared = Declared.of(read, modules, folder:, reader:)
            calls = Calls.of(read, modules, folder:, solver:, tries:, reader:)
            parts = Parts.of(read, modules, folder:, solver:, tries:, reader:)
            promises = Promises.of(read, modules, folder:, solver:, tries:, reader:)
            environment = Environment.of(read, modules, folder:, tries: (tries if tries.searched?), reader:)
            new(spec, read, declared, calls, parts, promises, environment, level_of:, searched:, saved:)
          end

          def initialize(spec, read, declared, calls, parts, promises, environment = [], level_of:, searched:, saved:)
            @spec = spec
            @root = read.root
            @definitions = read.modules.values.flat_map(&:definitions).map(&:name)
            contents = Contents.of(read).items
            # A comment of several lines is one sentence, or more, on one line.
            @meanings = contents.to_h { |one| [[one.unit, one.name], one.meaning.to_s.split.join(" ").then { |said| said unless said.empty? }] }
            @level_of = level_of
            @searched = searched
            @saved = saved
            found = [*calls.map { |row| call(:action, row) }, *parts.map { |row| call(part?(row.name) ? :part : :flow, row) }, *promises.map { |row| promise(row) },
                     *environment.map { |row| call(:environment, row) }]
            declared.rows.each { |row| found = add(found, row) }
            @outside = found.select { |item| item.group == :outside }.freeze
            @items = (found - @outside).sort_by.with_index { |item, at| [STATUSES.index(item.status) || 0, item.pinkys ? 1 : 0, GROUPS.index(item.group) || 0, at] }.freeze
            named = found.map(&:name)
            # A NotFollowed is said on the rows that use it.
            said = found.flat_map(&:reasons).join("\n")
            marks = contents.to_h { |one| [one.name, one.marks.map { |mark| "(#{mark.unit}.tla:#{mark.line})" }] }
            left = declared.uncompared.reject { |one| named.include?(one.name) || marks.fetch(one.name, []).then { |own| own.any? && own.all? { |at| said.include?(at) } } }
            @not_compared = left.map { |one| Left.new(name: one.name, reason: one.reason, line: one.line) }.freeze
          end

          def done = @items.count(&:done?)
          def total = @items.size

          # Whether --strict passes: every row is done, nothing is outside, and pnk spec passed on the spec as it is now.
          def complete? = done == total && @outside.empty? && @saved.pass?

          # What to do first.
          def next_step
            first = @items.find { |item| !item.done? } || @outside.first
            return self.next(first) if first
            return @saved.next_step.to_s unless @saved.pass?

            "nothing for #{@spec}: every row is done."
          end

          # What to do about one item.
          def next(item)
            return "nothing in the app: Pinky can't compare #{item.name} yet. This is a gap in Pinky, and pnk check --strict fails until a later Pinky closes it." if item.pinkys
            return "write in #{file(item)} what the export couldn't follow, then run pnk check again." if item.reasons.any? { |one| one.include?(NOT_FOLLOWED) }

            case item.status
            when :not_checked then "run pnk check with its search, so that real calls compare #{item.name}."
            when :not_built then "build #{item.group} #{item.name} of #{file(item)} (#{item.reasons.first}), then run pnk check again."
            else
              return "take #{item.name} out of the module, or have it added to #{@spec}." if item.group == :outside
              return @saved.next_step.to_s if item.reasons == [@saved.problem]

              "make the code do what #{item.group} #{item.name} of #{file(item)} says, then run pnk check again.\n" \
                "If the spec is what's wrong, stop and say so: it changes on its own, with a person's approval."
            end
          end

          private

          def file(item) = "#{item.file}:#{item.line}"

          def part?(name) = @definitions.include?("#{name}_allowed") || @definitions.include?("#{name}_after")

          def item(group, name, status, reasons, line:, unit: @root.name, level: nil, tried: nil, run: nil, notes: [])
            file = File.join(File.dirname(@spec), "#{unit}.tla")
            Item.new(group:, name:, meaning: @meanings[[unit, name]], status:, level:, tried:, run:, reasons:, notes:, file:, line:,
                     pinkys: status != :done && reasons.any? { |one| one.include?("Pinky can't") })
          end

          # An operation, a part or a flow: proved, or searched by real calls, or by the app's own search when it is a flow.
          def call(group, row)
            case row.status
            when :done then item(group, row.name, :done, [], line: row.line, level: :proved, notes: row.notes)
            when :searched then item(group, row.name, :done, [], line: row.line, level: :searched, tried: row.searched&.words || @searched, notes: row.notes, run: row.run)
            when :design_only then design_only(group, row, row.reasons)
            else item(group, row.name, row.status, row.reasons, line: row.line, tried: row.searched&.words, run: row.run)
            end
          end

          def promise(row)
            group = if row.name.end_with?("_ensures") then :postcondition
                    elsif row.unit == "#{@root.name}Requirements" then :requirement
                    else :invariant
                    end
            case row.status
            when :done, :searched
              base = row.status == :done ? :proved : :searched
              level = row.checks_nothing ? :vacuous : lowest([base, *row.rests_on.map { |rule| @level_of.call(rule) }])
              tried = row.searched&.words || (@searched if level == :searched)
              item(group, row.name, :done, [], line: row.line, unit: row.unit, level:, tried:, notes: row.notes)
            when :design_only then design_only(group, row, row.reasons, unit: row.unit)
            else item(group, row.name, row.status, row.reasons, line: row.line, unit: row.unit, tried: row.searched&.words, run: row.run)
            end
          end

          # What only TLC checks is done while pnk spec passes. A rule about a run holds under the fairness of Spec, which Pinky doesn't
          # compare with the code (RFC 0030).
          def design_only(group, row, reasons, unit: @root.name)
            if @saved.pass?
              under = @saved.fairness[row.name]
              held = "holds in the design, #{under.empty? ? "with no fairness" : "under #{under.join(" and ")}"}, not checked against the app" if under
              return item(group, row.name, :done, [], line: row.line, unit:, level: :design_only, notes: held ? [held, *reasons - [Rules::ABOUT_A_RUN]] : reasons)
            end

            item(group, row.name, :open, [@saved.problem.to_s], line: row.line, unit:, notes: reasons)
          end

          # The lowest of the levels, where :runtime is the lowest.
          def lowest(levels) = levels.max_by { |level| LEVELS.index(level) || LEVELS.size } || :runtime

          # A row of Declared joins the one of the same name, or is one of its own: what is declared and what a call does are one thing to do.
          def add(found, row)
            group = row.status == :outside ? :outside : row.group
            same = found.index { |one| one.name == row.name && (one.group == group || (group == :action && %i[action flow].include?(one.group))) }
            status = row.status == :outside ? :open : row.status
            return [*found, item(group, row.name, status, [row.reason], line: row.line || 1)] unless same

            was = found.fetch(same)
            worse = [was.status, status].min_by { |one| STATUSES.index(one) || STATUSES.size } || status
            found.dup.tap { |all| all[same] = was.with(status: worse, level: (was.level if worse == :done), reasons: [*was.reasons, row.reason].uniq) }
          end
        end
      end
    end
  end
end
