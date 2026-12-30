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
          end

          def to_s = [heading, *moved_on, *sections, Contract::Comparison::GAP, verdict].join("\n\n")

          # For --json. The changes are in the order of the report, and each has all its rules and its own next step.
          def to_h
            {
              exit_code: @compared.code, error: nil, next: Document.told(verdict)[:next],
              base: @compared.base, commit: @compared.commit, moved_on: moved_on&.then { |said| { shared: @compared.shared || nil, **Document.told(said) } },
              changes: sorted.flatten.map { |change| change(change) }, not_shown: Contract::Comparison::GAP, compares: WRITTEN
            }
          end

          private

          def change(change)
            {
              kind: change.kind, module: change.module, where: change.where, message: change.message,
              related: change.related.map { |one| { module: one.module, on: "#{one.module}::#{one.rule.on}", kind: one.rule.kind, sentence: one.rule.sentence } },
              next: change.next_step
            }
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
            changes.chunk_while { |one, other| one.related == other.related && one.next_step == other.next_step }.flat_map do |same|
              change = same.fetch(0)
              said = same.map { |one| "#{one.kind.name.tr("_", " ")}  #{one.where}: #{one.message.gsub("\n", "\n  ")}" }
              said << rules(change.related, same.size) if change.related.any?
              said << "  Next: #{change.next_step}" if change.next_step
              said
            end
          end

          def rules(related, changes)
            named = related.take(NAMED).map { |one| "#{one.rule.sentence.inspect} of #{one.module}::#{one.rule.on}" }
            more = related.size - named.size
            named << "#{more} more" if more.positive?
            "  #{changes == 1 ? "This" : "These #{changes} changes"} may leave #{Levels.counted(related.size, "rule")} weaker: #{list(named)}."
          end

          def verdict
            breaking = @compared.of(:breaking).size
            weakening = @compared.of(:weakening).size
            return "No contract differs from #{base}. #{WRITTEN}" if @compared.changes.empty?
            return "Nothing is breaking or weaker, in #{Levels.counted(@compared.changes.size, "change")}, listed above. #{WRITTEN}" if @compared.code == DONE

            found = [(Levels.counted(breaking, "breaking change") if breaking.positive?), (Levels.counted(weakening, "weakening") if weakening.positive?)].compact
            sure = [("that every caller can take what is breaking" if breaking.positive?), ("that each weakening is meant" if weakening.positive?)].compact
            "Found #{list(found)}, listed first. #{WRITTEN}\n" \
              "Next: make sure #{list(sure)}. Say why in the pull request, or change the code back."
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
