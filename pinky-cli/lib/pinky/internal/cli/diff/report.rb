# frozen_string_literal: true

require "shellwords"

module Pinky
  module Internal
    module CLI
      module Diff
        # What `pnk diff` prints, or its data for --json: what breaks a caller or claims less comes first, whichever module it is in, and the verdict
        # last, where a terminal leaves the reader.
        class Report
          # How many rules a change names before it counts the rest.
          NAMED = 3
          # What stands beside the verdict, also when nothing changed: else "no difference" would say that the code breaks nothing.
          WRITTEN = "This compares contract files, which only a pnk check that passes writes. If the code has changed since, run pnk check first, then this again."
          private_constant :NAMED, :WRITTEN

          def initialize(compared)
            @compared = compared
            @ratchet = compared.ratchet
          end

          def to_s = [heading, *moved_on, *sections, Contract::Comparison::GAP, *ratchet, verdict].join("\n\n")

          # For --json. The changes are in the order of the report, and each has all its rules and its own next step.
          def to_h
            {
              exit_code: @compared.code, error: nil, next: Document.told(verdict)[:next],
              base: @compared.base, commit: @compared.commit, moved_on: moved_on&.then { |said| { shared: @compared.shared || nil, **Document.told(said) } },
              changes: sorted.flatten.map { |change| change(change) }, not_shown: Contract::Comparison::GAP, compares: WRITTEN,
              ratchet: @ratchet&.then { |judged| { findings: judged.findings.map { |one| { kind: one.kind, where: one.where, message: one.message, next: one.next_step } } } }
            }
          end

          private

          def change(change)
            {
              kind: change.kind, module: change.module, where: change.where, message: change.message,
              related: change.related.map { |one| { module: one.module, on: "#{one.module}::#{one.rule.on}", kind: one.rule.kind, sentence: one.rule.sentence } },
              next: change.next_step, **judged(change)
            }
          end

          # With --ratchet, whether a weakening goes backwards, or the entry that lets it.
          def judged(change)
            judged = @ratchet
            return {} unless judged && change.kind == :weakening

            entry = judged.allowed(change)
            { backwards: entry.nil?, allowed_by: entry&.then { |one| { line: one.line, entry: one.to_s, because: one.because } }, ratchet_next: (judged.entry_for(change) unless entry) }
          end

          def heading = "Compared contracts/ with #{base}."

          def base = Diff.named(@compared.base, @compared.commit)

          # Said before the changes, since it decides how to read them.
          def moved_on
            shared = @compared.shared
            return if shared.nil?

            named = Shellwords.escape(@compared.base)
            unless shared
              return "#{@compared.base} and the current commit have no commit in common in this clone, so what only #{@compared.base} has reads as gone here.\n" \
                     "Next: if the clone doesn't have the whole history, fetch it, for example with git fetch --unshallow."
            end
            "#{@compared.base} has commits that the current one doesn't have. What they added reads as gone here, and what they removed as new.\n" \
              "Next: to see only what changed on this side, run bundle exec pnk diff $(git merge-base #{named} HEAD)"
          end

          # The other changes are read module by module.
          def sorted = [@compared.of(:breaking), @compared.of(:weakening), @compared.of(:not_judged), *@compared.of(:shown, :compatible).group_by(&:module).values]
          def sections = sorted.reject(&:empty?).map { |changes| lines(changes).join("\n") }

          # What several changes in a row have in common is said once, after the last of them.
          def lines(changes)
            changes.chunk_while { |one, other| one.related == other.related && one.next_step == other.next_step && !(@ratchet && one.kind == :weakening) }.flat_map do |same|
              change = same.fetch(0)
              said = same.map { |one| "#{one.kind.name.tr("_", " ")}  #{one.where}: #{one.message.gsub("\n", "\n  ")}" }
              said << rules(change.related, same.size) if change.related.any?
              said << "  Next: #{change.next_step}" if change.next_step
              said + ratcheted(change)
            end
          end

          # What the ratchet says of a weakening.
          def ratcheted(change)
            judged = @ratchet
            return [] unless judged && change.kind == :weakening

            entry = judged.allowed(change)
            return ["  Allowed by pinky.yml, at line #{entry.line}: #{entry}, because: #{entry.because}"] if entry

            ["  This goes backwards, and no entry under ratchet: in pinky.yml lets it.", "  Next: #{judged.entry_for(change)}"]
          end

          # What else the ratchet found, under its own heading.
          def ratchet
            judged = @ratchet
            return if judged.nil? || judged.findings.empty?

            said = judged.findings.map { |one| "#{one.kind}  #{one.where}: #{one.message}\n  Next: #{one.next_step}" }
            ["The ratchet", *said].join("\n")
          end

          def rules(related, changes)
            named = related.take(NAMED).map { |one| "#{one.rule.sentence.inspect} of #{one.module}::#{one.rule.on}" }
            more = related.size - named.size
            named << "#{more} more" if more.positive?
            "  #{changes == 1 ? "This" : "These #{changes} changes"} may leave #{Levels.counted(related.size, "rule")} weaker: #{list(named)}."
          end

          def verdict
            judged = @ratchet
            return ratchet_verdict(judged) if judged

            breaking = @compared.of(:breaking).size
            weakening = @compared.of(:weakening).size
            return "No contract differs from #{base}. #{WRITTEN}" if @compared.changes.empty?
            return "Nothing is breaking or weaker, in #{Levels.counted(@compared.changes.size, "change")}, listed above. #{WRITTEN}" if @compared.code == DONE

            found = [(Levels.counted(breaking, "breaking change") if breaking.positive?), (Levels.counted(weakening, "weakening") if weakening.positive?)].compact
            sure = [("that every caller can take what is breaking" if breaking.positive?), ("that each weakening is meant" if weakening.positive?)].compact
            "Found #{list(found)}, listed first. #{WRITTEN}\n" \
              "Next: make sure #{list(sure)}. Say why in the pull request, or change the code back."
          end

          # RFC 0016: what goes backwards decides, and what breaks a caller is only listed.
          def ratchet_verdict(judged)
            backwards = judged.backwards.size
            refused = judged.refused.size
            if judged.code == FOUND
              found = [(Levels.counted(backwards, "weakening") + " that no entry in pinky.yml lets go" if backwards.positive?),
                       ("#{Levels.counted(refused, "finding")} of the ratchet" if refused.positive?)].compact
              return "The ratchet fails: #{list(found)}, listed above. #{WRITTEN}\nNext: do what the Next: line of each one says, from the first."
            end

            said = @compared.changes.empty? ? "No contract differs from #{base}." : "Nothing goes backwards, in #{Levels.counted(@compared.changes.size, "change")}, listed above."
            breaking = @compared.of(:breaking).size
            return "#{said} #{WRITTEN}" if breaking.zero?

            "#{said} #{WRITTEN}\n#{Levels.counted(breaking, "breaking change")} #{breaking == 1 ? "is" : "are"} listed first: --ratchet doesn't judge what breaks a caller.\n" \
              "Next: make sure that every caller can take #{breaking == 1 ? "it" : "them"}. Say why in the pull request, or change the code back."
          end

          def list(names)
            *first, last = names
            first.empty? ? last.to_s : "#{first.join(", ")} and #{last}"
          end
        end
      end
    end
  end
end
