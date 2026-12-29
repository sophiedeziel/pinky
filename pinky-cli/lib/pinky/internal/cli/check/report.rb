# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Check
        # What a check prints. What has to be corrected comes last, with the verdict, where a terminal leaves the reader.
        class Report
          def initialize(verdict)
            @verdict = verdict
          end

          def to_s = [*@verdict.checks.flat_map { |check| about(check) }, *problems, verdict].join("\n\n")

          private

          def about(check)
            [summary(check), check.search.stopped_early, cost(check), *notes(check), *nothing(check), *never_seen(check), *unconfirmed(check)].compact
          end

          def summary(check)
            linked = check.together - check.modules
            levels = check.rules.group_by(&:level).map { |level, rules| "#{rules.size} #{level == :runtime ? "checked at runtime only" : level}" }
            lines = ["#{list(check.modules.map(&:name))}: #{Levels.counted(check.rules.size, "rule")}#{", #{levels.join(", ")}" if levels.any?}"]
            lines << "  #{sentence(check.levels.search.words)}."
            lines << "  Searched together with #{list(linked.map(&:name))}, which flows link to #{check.modules.size == 1 ? "it" : "them"}." if linked.any?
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
              found.size == 1 ? unseen(found, next_step(found.fetch(0))) : unseen(found, "check the guards and the limits of the inputs. If they are right, #{raise_bound(check, cause)}.")
            end + others.group_by { |found| next_step(found) }.map { |said, found| unseen(found, said) }
          end

          def next_step(found) = found.message.split("\nNext: ", 2).fetch(1)

          # The bounds are said once, above.
          def unseen(found, next_step)
            return "Never seen within the search's bounds: #{found.fetch(0).problem}.\nNext: #{next_step}" if found.size == 1

            ["Never seen within the search's bounds, #{found.size} times:", *found.map { |one| "  #{one.problem}" }, "Next: #{next_step}"].join("\n")
          end

          def raise_bound(check, cause)
            bounds = check.search.bounds
            now = { steps: bounds.steps, per_kind: bounds.per_kind, states: Levels.grouped(bounds.states) }
            raised = cause.filter_map { |name| "#{name}: above #{now[name]}" if now.key?(name) }
            [*("set values: field_limits_and_samples for this module" if cause.include?(:values)), *("raise #{raised.join(" or ")}" if raised.any?)].join(", or ") + " in pinky.yml"
          end

          # A case that the proof found and no run confirms, for a rule that passes: nothing else would show it.
          def unconfirmed(check)
            passing = check.rules.select(&:pass?)
            check.claims.flat_map do |claim|
              rule = passing.find { |one| one.on == claim.on && one.rule.equal?(claim.rule) } or next []

              cases = claim.steps.flat_map(&:findings).select { |finding| finding.kind == :unconfirmed }
              cases.map { |finding| "UNCONFIRMED: #{rule.sentence} (#{rule.on}) may break. It passes because the app accepts #{rule.accept.inspect}.\n#{indented(finding.message)}" }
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
            if found.any?
              return [*("#{unsure}\n" if unsure), "The check failed: #{Levels.counted(found.size, "problem")}, listed above.#{elsewhere(found)}",
                      "Next: correct the first one, then run pnk check again."].join("\n")
            end
            return "The check has no answer." if unsure

            cases = @verdict.checks.sum { |check| unconfirmed(check).size }
            "The check passed#{", with #{Levels.counted(cases, "unconfirmed case")} to look at, above" if cases.positive?}. " \
              "No contract file is written: this version of pnk doesn't write them yet."
          end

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
