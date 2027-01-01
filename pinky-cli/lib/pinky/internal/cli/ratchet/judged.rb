# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Ratchet
        # What `pnk diff BASE --ratchet` finds, in the modules without a spec (RFC 0016, "The ratchet", "Loosening it" and
        # "Defining and implementing are separate"). Backwards is what the comparison calls a weakening, so that `pnk diff`
        # and the ratchet have one list. It reads plain values only: the two sides' contracts, `pinky.yml` now and at the base
        # commit, and which files changed.
        class Judged
          # `kind` is :refused, which fails the ratchet, :done, for an entry whose work is done, or :defining, which only says
          # who approves the change.
          Finding = Data.define(:kind, :where, :message, :next_step)

          # What a defining change may change (RFC 0016), and what Pinky writes itself, which either side may.
          DEFINING = [Settings::FILE, Settings::MISNAMED, "Gemfile", "Gemfile.lock", "Rakefile"].freeze
          DEFINING_FOLDERS = %w[spec/ bin/ .github/].freeze
          EITHER_FOLDERS = %w[contracts/ sig/pinky/].freeze
          # How many files a mixed change names on each side.
          NAMED = 3
          private_constant :DEFINING, :DEFINING_FOLDERS, :EITHER_FOLDERS, :NAMED

          attr_reader :findings

          # `was` and `now` are the contracts by module name, `changes` what the comparison found, `written` `pinky.yml` as it
          # is, and `based` as it is at the base commit, which is `base`. `changed` are the files of the change, `uncommitted`
          # the contract files that the current commit doesn't have as they are, and `paths` each module's contract file.
          def initialize(was:, now:, changes:, written:, based:, base:, changed:, uncommitted:, paths:)
            @was = was
            @now = now
            @changes = changes
            @written = written
            @based = based
            @base = base
            @paths = paths
            check_new_entries
            @allowed = changes.filter_map { |change| [change, allowing(change)] if change.kind == :weakening }.to_h
            @findings = [*sides(changed), *uncommitted.map { |path| committed(path) }, *twice, *worked_out, *done]
          end

          # The entry that lets this change go backwards, or nil.
          def allowed(change) = @allowed[change]

          # The weakenings that no entry allows.
          def backwards = @allowed.select { |_, entry| entry.nil? }.keys

          def refused = @findings.select { |finding| finding.kind == :refused }

          def code = backwards.any? || refused.any? ? FOUND : DONE

          # What to write in `pinky.yml` to let this change go, or why nothing can.
          def entry_for(change)
            subject = change.subject
            written = case subject&.what
                      when :rule_gone then "retire: [{ rule: #{subject&.name.inspect}, of: #{subject&.on}, because: \"…\" }]"
                      when :rule_lower then "lower: [{ rule: #{subject&.name.inspect}, of: #{subject&.on}, to: #{subject&.level}, because: \"…\" }]"
                      when :bound then "search: { #{subject&.name == "steps_covered" ? "steps" : subject&.name}: #{subject&.bound}, because: \"…\" }"
                      when :values then "search: { values: #{subject&.name}, because: \"…\" }"
                      when :in_part then "search: { inputs: #{subject&.bound || Search::BOUNDS.inputs}, because: \"…\" }"
                      when :lost then "tried_values: [{ input: #{subject&.on}.#{subject&.name}, lose: [#{subject&.values.to_a.join(", ")}], because: \"…\" }]"
                      end
            return "no entry in pinky.yml can let this go: it needs a version of Pinky that knows the level." unless written
            return kept(change) if subject&.what == :lost

            "if this is meant, a change of its own adds this under ratchet: #{change.module}: in pinky.yml, and a person approves it: #{written}. " \
              "Else change the code back."
          end

          private

          # RFC 0016 offers keep: first, since it loses nothing. But the search can't try a value that the limits don't allow,
          # and a value that keep: gives back is left out only by a call tried in part (RFC 0023), or by a file that pnk check
          # didn't write.
          def kept(change)
            subject = change.subject
            values = subject&.values.to_a
            on = "#{subject&.on}.#{subject&.name}"
            them = values.one? ? "it" : "them"
            call = @now[change.module]&.calls&.find { |one| one.name == subject&.on }
            field = call&.inputs&.find { |one| one.name == subject&.name }
            outside = values.reject { |value| field.nil? || field.allows?(value) }
            if outside.any?
              return "its limits don't allow #{outside.join(", ")}, so the search can't try #{outside.one? ? "it" : "them"}, and keep: doesn't help. To remember #{them}, " \
                     "take #{@paths.fetch(change.module)} from #{@base}, run pnk check, and commit what it writes. If this is meant, a change of its own adds this under " \
                     "ratchet: #{change.module}: in pinky.yml, and a person approves it: tried_values: [{ input: #{on}, lose: [#{values.join(", ")}], because: \"…\" }]."
            end

            given = @written.of(change.module).keep.select { |entry| "#{entry.call}.#{entry.input}" == on }.flat_map(&:values)
            if (values - given).empty? && call&.in_part
              most = @now[change.module]&.search&.inputs || Search::BOUNDS.inputs
              return "raise inputs: above #{Search::Result.grouped(most)} for #{change.module} in pinky.yml, in a change of its own. keep: gives #{values.join(", ")} back to #{on}, " \
                     "but the search tries a call in part, and no input that it chose has #{them}."
            end
            if (values - given).empty?
              return "run pnk check, and commit what it writes: keep: gives #{values.join(", ")} back to #{on}, and the search tries every input of the call. " \
                     "If #{values.one? ? "it still isn't" : "they still aren't"} tried, the search never made the call: raise steps: or per_kind: for #{change.module} in pinky.yml."
            end

            entry = "input: #{on}, keep: [#{values.join(", ")}], because: \"…\""
            "to go on trying #{them}, a change of its own adds this under ratchet: #{change.module}: in pinky.yml, and a person approves it: " \
              "tried_values: [{ #{entry} }]. If this is meant, the same with lose: [#{values.join(", ")}] in place of keep: lets #{them} go. Else change the code back."
          end

          # A new entry has to fit what the base commit has (RFC 0016): else it lets nothing go, or something else.
          def check_new_entries
            @written.modules.each do |name, allowed|
              before = @based.of(name).entries.map { |entry| entry.with(line: 0) }
              allowed.entries.reject { |entry| before.include?(entry.with(line: 0)) }.each { |entry| fits(name, entry) }
            end
          end

          def fits(name, entry)
            contract = @was[name] or wrong(entry, "ratchet: #{name}: has a new entry, and #{@base} has no contract of #{name}", "remove it: only what the base commit has can go backwards.")
            case entry
            when Rule then fits_rule(contract, entry)
            when Lose, Keep then fits_input(contract, entry)
            end
          end

          def fits_rule(contract, entry)
            found = rules(contract, entry)
            if found.empty?
              wrong(entry, "#{@base} has no rule #{entry.sentence.inspect} of #{entry.of} in #{contract.module}",
                    "write the sentence and what declares it as pnk diff prints them, such as of: #{contract.rules.first&.on || "Pass"}.")
            end
            return if found.one?

            wrong(entry, "#{found.size} rules of #{entry.of} in #{@base} have the sentence #{entry.sentence.inspect}: the #{found.map(&:kind).join(" and the ")}",
                  "give one of them another sentence, in a change of its own, so that an entry names one rule.")
          end

          def fits_input(contract, entry)
            # A call of another module that this module's search tried in part has its module before it.
            return if entry.call.include?(".")

            call = contract.calls.find { |one| one.name == entry.call }
            input = call&.inputs&.find { |one| one.name == entry.input }
            return if input&.tried

            wrong(entry, "#{@base} has no input #{entry.input} of #{entry.call} in #{contract.module} with values that the search tried",
                  "write the call and its input as pnk diff prints them, such as input: #{contract.calls.first&.name || "use_rides"}.#{contract.calls.first&.inputs&.first&.name || "rides"}.")
          end

          def wrong(entry, problem, next_step) = raise Failure.new("#{Settings::FILE}, line #{entry.line}: #{problem}.", next_step)

          def rules(contract, entry) = contract.rules.select { |rule| rule.on == entry.of && rule.sentence == entry.sentence }

          def allowing(change)
            subject = change.subject or return
            allowed = @written.of(change.module)
            search = allowed.search
            case subject.what
            when :rule_gone then allowed.retire.find { |entry| [entry.of, entry.sentence] == [subject.on, subject.name] }
            when :rule_lower
              allowed.lower.find { |entry| [entry.of, entry.sentence] == [subject.on, subject.name] && Levels.at_least?(subject.level.to_s.to_sym, entry.to.to_s.to_sym) }
            when :bound
              number = search&.bounds&.[](subject.name == "steps_covered" ? :steps : subject.name.to_s.to_sym)
              search if number && subject.bound.to_i >= number
            when :values then search if search&.values.to_s == subject.name
            when :in_part
              number = search&.bounds&.[](:inputs)
              search if number && (subject.bound || number) >= number
            when :lost then allowed.lose.find { |entry| [entry.call, entry.input] == [subject.on, subject.name] && (subject.values.to_a - entry.values).empty? }
            end
          end

          # Which side each file is on. A change may be on one side only.
          def sides(changed)
            protected = @based.protected.map { |path| path.chomp("/") }
            defining = changed.select { |path| side(path, protected) == :defining }
            implementing = changed.select { |path| side(path, protected) == :implementing }
            if defining.any? && implementing.any?
              return [Finding.new(kind: :refused, where: "the change", message: "it changes both what is checked (#{named(defining)}) and the code (#{named(implementing)})",
                                  next_step: "split it. First a change to #{defining.first} alone, which a person approves. Then the code, in a change of its own.")]
            end
            return [] if defining.empty?

            approvers = @based.approvers
            [Finding.new(kind: :defining, where: "the change", message: "it is a defining change: #{named(defining)}",
                         next_step: approvers.any? ? "have it approved by #{list(approvers)}, as defining: in pinky.yml says." : "have a person approve it before it lands.")]
          end

          # A file outside the app's folder is on the side that its path from the top of the repository gives, as if the app were
          # there: .github/ there runs the checks, and a Ruby file there can be code that the app loads (#486).
          def side(path, protected)
            return :defining if protected.any? { |one| path == one || path.start_with?("#{one}/") }

            top = path.sub(%r{\A(\.\./)+}, "")
            return :defining if DEFINING.include?(top) || top.start_with?(*DEFINING_FOLDERS)
            return :either if top.start_with?(*EITHER_FOLDERS) || top.end_with?(".md")

            :implementing
          end

          def named(paths)
            more = paths.size - NAMED
            list(more.positive? ? [*paths.first(NAMED), "#{more} more"] : paths)
          end

          def list(names)
            *first, last = names
            first.empty? ? last.to_s : "#{first.join(", ")} and #{last}"
          end

          # RFC 0016: the contract file that lands has to be the one that was checked.
          def committed(path)
            Finding.new(kind: :refused, where: path, message: "it isn't in the current commit as it is in the folder, so what lands may not be what was checked",
                        next_step: "commit contracts/ as pnk check wrote it, for example with git add contracts and git commit. Then run this again.")
          end

          # A permission works once: while its entry is there, what it let go can't come back (RFC 0016, "Loosening it").
          def twice
            @written.modules.flat_map do |name, allowed|
              before = @was[name]
              after = @now[name]
              next [] unless before && after

              entries = allowed.retire.select { |entry| rules(before, entry).empty? && rules(after, entry).any? }
              entries += allowed.lower.select { |entry| raised_again?(entry, before, after) }
              entries += [allowed.search].compact.select { |entry| searched_again?(entry, before.search, after.search) }
              entries += allowed.lose.select { |entry| tried_again?(entry, before, after) }
              entries.map do |entry|
                Finding.new(kind: :refused, where: name, message: "#{entry} is in pinky.yml, at line #{entry.line}, and this change takes back what it let go",
                            next_step: "delete the entry first, in a change of its own. Then make this change again: it then needs no entry. " \
                                       "Otherwise one approval could let the same thing go twice.")
              end
            end
          end

          def raised_again?(entry, before, after)
            was = rules(before, entry).first&.level.to_s.to_sym
            now = rules(after, entry).first&.level.to_s.to_sym
            Levels.at_least?(entry.to.to_s.to_sym, was) && was != now && Levels.at_least?(now, was)
          end

          def searched_again?(entry, before, after)
            raised = entry.bounds.any? do |name, number|
              was, now = [before, after].map { |search| bound(search, name) }
              was && now && was <= number && now > was
            end
            raised || (!entry.values.nil? && before.values == entry.values.to_s && after.values != before.values)
          end

          def bound(search, name)
            case name
            when :steps then search.steps
            when :per_kind then search.per_kind
            when :states then search.states
            when :inputs then search.inputs
            end
          end

          def tried_again?(entry, before, after)
            was = input(before, entry)
            now = input(after, entry)
            return false unless was && now

            (remembered(was) & entry.values).empty? && (now.tried.to_a & entry.values).any?
          end

          def input(contract, entry) = contract.calls.find { |call| call.name == entry.call }&.inputs&.find { |input| input.name == entry.input }

          def remembered(input) = input.tried.to_a + input.not_allowed.to_a

          # RFC 0016: what a contract file remembers comes from the base commit, with what this check tried, less what a `lose:`
          # drops. Not from a limit that someone tried on the way.
          def worked_out
            (@was.keys & @now.keys).flat_map do |name|
              lost = @written.lost(name)
              calls = @was.fetch(name).calls.to_h { |call| [call.name, call] }
              @now.fetch(name).calls.flat_map do |call|
                before = calls[call.name]
                next [] unless before

                call.inputs.filter_map do |now|
                  was = before.inputs.find { |one| one.name == now.name }
                  next unless was&.tried && now.tried && was.type == now.type

                  expected = (remembered(was) - now.tried.to_a - lost.fetch([call.name, now.name], [])).grep(Integer).reject { |value| now.allows?(value) }.uniq.sort
                  found = now.not_allowed.to_a
                  next if expected == found

                  Finding.new(kind: :refused, where: "#{name}: #{call.name}",
                              message: "its contract file remembers #{values(found)} for the input #{now.name}, and #{@base} with this check gives #{values(expected)}",
                              next_step: "take #{@paths.fetch(name)} from #{@base}, run pnk check, and commit what it writes. A limit that was only tried on the way is then forgotten.")
                end
              end
            end
          end

          def values(found) = found.empty? ? "no value" : found.join(", ")

          # An entry whose permission was used has to go (RFC 0016, "Loosening it").
          def done
            @written.modules.flat_map do |name, allowed|
              after = @now[name]
              allowed.entries.select { |entry| after.nil? || done?(entry, after) }.map do |entry|
                Finding.new(kind: :done, where: name, message: "#{entry}, at line #{entry.line} of pinky.yml, has done its work",
                            next_step: "delete it, in a change of its own, so that nobody can use it again.")
              end
            end
          end

          def done?(entry, after)
            case entry
            # It makes the search larger, and stays (RFC 0016).
            when Keep then false
            when Rule
              rule = rules(after, entry).first
              rule.nil? || (!entry.to.nil? && Levels.at_least?(entry.to.to_s.to_sym, rule.level.to_sym))
            when Bounds
              entry.bounds.all? { |name, number| bound(after.search, name).to_i <= number } && (entry.values.nil? || after.search.values == entry.values.to_s)
            else
              found = input(after, entry)
              found.nil? || (remembered(found) & entry.values).empty?
            end
          end
        end
      end
    end
  end
end
