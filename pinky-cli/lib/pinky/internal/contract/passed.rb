# frozen_string_literal: true

module Pinky
  module Internal
    class Contract
      # Whether a check passed, so that its contract may be written (RFC 0008: "Pinky writes it, from the code, when a check
      # passes"). Every rule must reach its level, and neither search may have found anything: a guard that refuses for no
      # rule is a finding, and no rule's level shows it. No level may rest on how busy the machine was either.
      #
      # Something that was never seen fails nothing by itself, as Levels#pass? says.
      module Passed
        # Only the rules of the modules that take their levels from this check: one of another module, which flows link to
        # them, may be below its level under these bounds (RFC 0012, "One search per module").
        def self.check(check)
          judged_on(check)
          found = [check.search, check.proof.search].flat_map(&:findings).first
          # What the search and the levels say ends with a next step already.
          raise NotPassed, "The check found a problem, so no contract is written: #{found.message}" if found

          rules = check.proof.levels.rules.select { |rule| check.modules.any? { |mod| Contract.in?(rule.on, mod) } }
          failed = rules.find { |rule| !rule.pass? }
          raise NotPassed, "A rule of #{failed.on} doesn't pass, so no contract is written: #{failed.sentence}\n#{told(failed, check.proof.levels)}" if failed

          # Any level may be wrong then, also one that reads as proved, so no rule is named.
          unsteady = check.proof.levels.unsteady
          if unsteady
            raise NotPassed, "A level may be too low or too high, so no contract is written: #{unsteady.reason}.\nNext: #{unsteady.next_step}."
          end

          # It passes when the app accepts the lower level, but the same code would give another file on a less loaded machine
          # (RFC 0008, "The contract file"; #218).
          late = rules.find(&:out_of_time)
          return unless late

          raise NotPassed, "The time to try a rule of #{late.on} ran out, so no contract is written: #{late.sentence}\n" \
                           "It is #{late.words}, and on a less loaded machine its level may be higher.\n" \
                           "Next: run the check again when the machine is less busy. If the time runs out again, make the rule quicker, " \
                           "or write it with what the prover follows, such as a comparison like n.revision > 0."
        end

        # A level that this version doesn't know comes with no problem of its own, and some reasons have no next step.
        # Nor is a lower one accepted when only chance made it lower: that gives no contract either.
        def self.told(rule, levels)
          said = rule.problems.empty? ? "It is #{rule.words}." : rule.problems.join("\n")
          return said if said.lines.last.to_s.start_with?("Next: ")

          lower = ", or accept a lower one beside the rule" unless rule.out_of_time || levels.unsteady
          "#{said}\nNext: change the code so that the rule reaches its level#{lower}."
        end
        private_class_method :told

        # The levels say what search they rest on. Another one's bounds beside them would be a false claim.
        def self.judged_on(check)
          # The proof adds what its own plays left out to the search it was given (RFC 0023).
          search = check.search.played(check.proof.search.plays)
          judged = check.proof.levels.search
          return if [judged.steps, judged.per_kind, judged.states, judged.exhausted, judged.covered, judged.values,
                     judged.inputs, judged.left_out] ==
                    [search.bounds.steps, search.bounds.per_kind, search.states, search.exhausted, search.steps_covered, search.bounds.values,
                     search.bounds.inputs, search.left_out]

          raise ArgumentError, "the levels rest on another search than the one given.\n" \
                               "Next: give Proof.run this search, with levels:."
        end
        private_class_method :judged_on
      end

      # Whether a class is in the module, at any depth.
      def self.in?(declared, mod) = declared.name.to_s.start_with?("#{mod.name}::")
    end
  end
end
