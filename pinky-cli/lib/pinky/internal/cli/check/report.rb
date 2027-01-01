# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Check
        # What a check prints. What has to be corrected comes last, with the verdict, where a terminal leaves the reader.
        class Report
          # Someone who runs a type checker next may read an old file (storefront, on #275).
          NOT_COMPARED = "The signatures weren't compared with the code, since only a check that passes does that."
          private_constant :NOT_COMPARED

          def initialize(verdict)
            @verdict = verdict
          end

          def to_s = [*@verdict.checks.flat_map { |check| about(check) }, *@verdict.conformance.map(&:to_s), *problems, verdict].join("\n\n")

          private

          def about(check)
            [summary(check), check.search.in_part, check.search.stopped_early, cost(check), *notes(check), *nothing(check), *never_seen(check), *not_proved(check), *unconfirmed(check)].compact
          end

          def summary(check)
            linked = check.together - check.modules
            levels = check.rules.group_by(&:level).map { |level, rules| "#{rules.size} #{level == :runtime ? "checked at runtime only" : level}" }
            lines = ["#{list(check.modules.map(&:name))}: #{Levels.counted(check.rules.size, "rule")}#{", #{levels.join(", ")}" if levels.any?}"]
            lines << "  #{sentence(check.levels.search.words)}."
            lines << "  Searched together with #{list(linked.map(&:name))}, which flows link to #{check.modules.size == 1 ? "it" : "them"}. " \
                     "A run that breaks one of their rules counts, and how strongly those hold isn't judged here." if linked.any?
            lines.join("\n")
          end

          # The slowest first (RFC 0012, "The defaults").
          def cost(check)
            costs = check.progress.costs.sort_by { |_, cost| -cost.seconds }
            rows = costs.map do |called, cost|
              proved = cost.paths.positive?
              [called.name.to_s, Levels.counted(cost.calls, "call"), seconds(cost.searching),
               proved ? Levels.counted(cost.paths, "path") : "", proved ? seconds(cost.proving) : ""]
            end
            return if rows.empty?

            widths = (0..4).map { |at| rows.map { |row| row.fetch(at).size }.max.to_i }
            lines = rows.map { |row| "  #{row.each_with_index.map { |cell, at| at.zero? ? cell.ljust(widths.fetch(at)) : cell.rjust(widths.fetch(at)) }.join("  ")}".rstrip }
            ["What each cost, the slowest first: calls of the search, then paths of the proof. #{Levels.grouped(check.search.states)} states in all.", *lines].join("\n")
          end

          def seconds(number) = format("%.1f s", number)

          def notes(check)
            check.rules.select(&:pass?).flat_map { |rule| rule.notes.map { |note| "#{rule.sentence} (#{rule.on})\n#{indented(note)}" } }
          end

          # What was shown to check nothing. A rule that fails for it has it among the problems.
          def nothing(check)
            said = @verdict.problems.map(&:message).join("\n")
            check.vacuous.select { |found| found.evidence == :shown_impossible && !said.include?(found.message) }.map(&:message)
          end

          # What no run reached, once for each cause (RFC 0007, "Checks that check nothing"). It fails nothing by itself. A
          # text that no guard lets through hides all that comes after it, and each says the same next step.
          def never_seen(check)
            seen = check.vacuous.select { |found| found.evidence == :never_seen }
            by_bounds, others = seen.partition { |found| found.cause.any? && found.cause != [:texts] }
            by_bounds.group_by(&:cause).map do |cause, found|
              found.size == 1 ? unseen(found, next_step(found.fetch(0))) : unseen(found, check.further(cause))
            end + others.group_by { |found| next_step(found) }.map { |said, found| unseen(found, said) }
          end

          def next_step(found) = found.message.split("\nNext: ", 2).fetch(1)

          # The bounds are said once, above.
          def unseen(found, next_step)
            return "Never seen within the search's bounds: #{found.fetch(0).problem}.\nNext: #{next_step}" if found.size == 1

            ["Never seen within the search's bounds, #{found.size} times:", *found.map { |one| "  #{one.problem}" }, "Next: #{next_step}"].join("\n")
          end

          # The rules that pass below proved, by the reason why they are no higher (RFC 0007, "Guarantee levels"). One with an
          # unconfirmed case is said with it, and one that a run breaks is among the problems.
          def not_proved(check)
            cases = @verdict.unconfirmed.map(&:rule)
            rules = check.rules.select { |rule| rule.pass? && rule.level != :proved && !cases.include?(rule) && !@verdict.broken?(rule.rule) }
            rules.group_by { |rule| [rule.level, rule.reason, rule.accept && rule.because] }.map do |_, same|
              first = same.fetch(0)
              because = first.because if first.accept
              ["#{first.level == :searched ? "#{sentence(first.words)}, and not proved" : "Checked at runtime only"}:", *same.map { |rule| "  - #{rule.sentence} (#{rule.on})" },
               *("  The app accepts it, because: #{because}" if because), indented(first.reason.to_s.gsub("\nNext: ", "\nTo raise it: "))].join("\n")
            end
          end

          # A case that the proof found and no run confirms, for a rule that doesn't fail here: nothing else would show it.
          def unconfirmed(check)
            @verdict.unconfirmed.select { |one| one.check.equal?(check) }.map do |one|
              home = one.rule.on.name.to_s.rpartition("::").first
              why = one.judged ? "It passes because the app accepts #{one.rule.accept.inspect}." : "#{home} is only linked, so this isn't judged here: pnk check #{home} does."
              "UNCONFIRMED: #{one.rule.sentence} (#{one.rule.on}) may break. #{why}\n#{indented(one.finding.message)}"
            end
          end

          def problems
            @verdict.problems.each_with_index.map do |problem, at|
              run = problem.run
              first, *more = problem.about.lines(chomp: true)
              ["Problem #{at + 1}. #{first}", *more.map { |line| "  - #{line}" }, *(Calls.of(run).map { |line| "  #{line}" } if run), indented(problem.message)].join("\n")
            end
          end

          def verdict
            found = @verdict.problems
            unsure = @verdict.no_answer
            if @verdict.signatures&.stale?
              return "The check failed: 1 problem, listed above. Every rule passes#{to_look_at}.\nNext: review the change in Problem 1, then run pnk check again."
            end
            if found.any?
              after = " What was never seen may come from the same mistake, so look at it after." if @verdict.never_seen.any?
              return [*("#{unsure}\n" if unsure), "The check failed: #{Levels.counted(found.size, "problem")}, listed above.#{elsewhere(found)}#{some_in_part}", NOT_COMPARED,
                      "Next: correct Problem 1, then run pnk check again.#{after}"].join("\n")
            end
            passed = "The check passed#{to_look_at}.#{created}#{recorded}#{one_module}"
            # The module's own rules have their answer: only the comparison with a spec has none.
            return "#{passed}\n#{unsure}" if unsure && !@verdict.own_no_answer
            # When every rule passes and a file can't be written, they were compared.
            return ["The check has no answer.#{created}", *(NOT_COMPARED unless @verdict.unwritten)].join("\n") if unsure
            return "#{passed}\n#{strict}" if @verdict.strict_failed?

            passed
          end

          # Why --strict fails, when the module's own rules pass (RFC 0016).
          def strict
            left = @verdict.conformance.reject(&:complete?)
            "The check fails with --strict: #{left.map(&:short).join("; ")}. It is listed above.\nNext: #{left.first&.progress&.next_step}"
          end

          # A missing file fails nothing, since it hid nothing (RFC 0010).
          def created
            files = @verdict.signatures&.created.to_a
            " Created #{list(files)}, for type checkers and editors. Commit #{Signatures::FOLDER}/ with your code." if files.any?
          end

          # What a reviewer has to look at. Nothing is said when no contract changed.
          def recorded
            files = @verdict.contracts
            return unless files&.changed?

            did = [*("created #{list(files.created)}" if files.created.any?), *("updated #{list(files.updated)}" if files.updated.any?),
                   *("removed #{list(files.removed)}, since #{files.removed.size == 1 ? "its module is" : "their modules are"} gone" if files.removed.any?)]
            " #{sentence(did.join("; "))}. #{files.stale? ? "Review what changed there, and commit" : "Commit"} #{Contract::Files::FOLDER}/ with your code."
          end

          # With MODULE, the files of the others may be out of date (storefront, #290).
          def one_module
            others = App.modules - @verdict.checks.flat_map(&:modules)
            " The contract and the signatures of #{list(others.map(&:name))} weren't compared with the code: pnk check without a name does that." if others.any?
          end

          # A reader mustn't take "passed" for "everything was tried".
          def to_look_at
            never = @verdict.never_seen.size
            cases = @verdict.unconfirmed.size
            said = [*("#{Levels.counted(never, "thing")} that no run reached" if never.positive?), *(Levels.counted(cases, "unconfirmed case") if cases.positive?),
                    *("#{Levels.counted(in_part, "call")} searched in part" if in_part.positive?)]
            ", with #{list(said)}, listed above" if said.any?
          end

          # The same of a check that fails: with its problems corrected, inputs would still be left out (RFC 0023).
          def some_in_part = (" #{Levels.counted(in_part, "call")} #{in_part == 1 ? "was" : "were"} searched in part, listed above too." if in_part.positive?)

          def in_part = @verdict.in_part.size

          # Which modules hold the others back.
          def elsewhere(found)
            at = found.flat_map(&:where).uniq
            others = @verdict.checks.flat_map(&:modules).map { |mod| mod.name.to_s } - at
            return "" if others.empty? || found.any? { |problem| problem.where.empty? }

            " #{at.size == 1 ? "All in" : "They are in"} #{list(at)}: nothing has to be corrected in #{list(others)}."
          end

          def indented(text) = text.lines(chomp: true).map { |line| "  #{line}" }.join("\n")
          def sentence(text) = "#{text[0].to_s.upcase}#{text[1..]}"

          def list(names)
            *first, last = names.map(&:to_s)
            first.empty? ? last.to_s : "#{first.join(", ")} and #{last}"
          end
        end
      end
    end
  end
end
