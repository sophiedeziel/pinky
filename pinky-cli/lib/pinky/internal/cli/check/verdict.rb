# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Check
        # What a check comes to: what has to be corrected, and the exit code (RFC 0008, "Exit codes").
        #
        # What another run would find too is a problem, and gives exit code 1: a finding of the search, a counterexample, a
        # file that wasn't loaded, or a rule below its level. A level that a clock or another thread may have changed is no
        # answer, whether it passes or not, and gives exit code 2 when there is no problem beside it.
        class Verdict
          # Something to correct. `where` are the names of the modules it is in, `about` its first line, `run` the calls that
          # lead to it, or nil, and `message` what goes wrong, which ends with a next step.
          Problem = Data.define(:where, :about, :run, :message)

          KINDS = {
            violation: "A rule breaks", error: "The code fails", unjustified_refusal: "A guard refuses for no rule",
            counterexample: "A rule breaks", fault: "Pinky disagrees with itself"
          }.freeze
          private_constant :KINDS

          attr_reader :checks, :problems

          def initialize(checks, unloaded)
            @checks = checks
            @problems = unloaded.map { |path| forgotten(path) } + checks.flat_map { |check| found(check) + below(check) }.uniq
          end

          def code
            return FOUND if @problems.any?

            no_answer ? NO_ANSWER : DONE
          end

          # Why the levels, or some of them, may be others on another run, with what to do. Nil when they are the same on
          # every run.
          def no_answer
            unsteady = @checks.filter_map { |check| check.levels.unsteady }.first
            if unsteady
              return "No level in this report can be trusted: #{unsteady.reason}.\nNext: #{unsteady.next_step}."
            end

            late = @checks.flat_map(&:rules).select(&:out_of_time)
            return if late.empty?

            "The time to try #{late.size == 1 ? "a rule" : "#{late.size} rules"} ran out, so on a less loaded machine the level may be higher:\n" \
              "#{late.map { |rule| "  #{rule.sentence} (#{rule.on})" }.join("\n")}\n" \
              "Next: run pnk check again when the machine is less busy. If the time runs out again, make the rule quicker, " \
              "or write it with what the prover follows, such as a comparison like n.revision > 0."
          end

          private

          def forgotten(path)
            Problem.new(where: [], about: "#{path} wasn't loaded, so nothing in it was checked", run: nil,
                        message: "Next: require the file from app.rb, or remove it.")
          end

          # What the search found, also when every rule passes: a guard that refuses for no rule is part of no rule's level.
          # Those of a module that is only linked count too, since they are runs of this search.
          def found(check)
            check.search.findings.map do |finding|
              last = finding.run.steps.last&.operation
              rule = finding.rule
              about = rule ? "#{KINDS.fetch(finding.kind)}: #{named(rule)} (#{finding.by})" : "#{KINDS.fetch(finding.kind)}: #{last}"
              Problem.new(where: [home(finding.by || last)], about:, run: finding.run, message: ending(finding.message))
            end
          end

          def named(rule) = rule.is_a?(Machine) ? "the machine #{rule.name}" : rule.sentence

          # The rules that don't pass. One that a run breaks is shown by the run. The others are together when they say the
          # same, as when one flow that was never accepted leaves ten rules unsearched.
          def below(check)
            shown = check.search.findings.map(&:message)
            failing = check.rules.reject(&:pass?)
            runs = failing.flat_map do |rule|
              broken(check, rule).reject { |finding| shown.include?(finding.message) }.map do |finding|
                Problem.new(where: [home(rule.on)], about: "#{KINDS.fetch(finding.kind)}: #{rule.sentence} (#{rule.on})", run: finding.run,
                            message: ending(finding.message))
              end
            end
            left = failing.reject { |rule| broken(check, rule).any? || (unsure?(check, rule) && !unexplained?(rule)) }
            runs + left.group_by { |rule| told(check, rule) }.map do |message, rules|
              names = rules.map { |rule| "#{rule.sentence} (#{rule.on})" }
              about = names.size == 1 ? "A rule doesn't reach its level: #{names.first}" : "#{names.size} rules don't reach their level:\n#{names.join("\n")}"
              Problem.new(where: rules.map { |rule| home(rule.on) }.uniq, about:, run: nil, message:)
            end
          end

          # The runs that break the rule, or that show a fault in Pinky.
          def broken(check, rule)
            check.claims.select { |claim| claim.on == rule.on && claim.rule.equal?(rule.rule) }
                 .flat_map(&:steps).flat_map(&:findings).select { |finding| %i[counterexample fault].include?(finding.kind) }
          end

          # Whether another run may give the rule its level.
          def unsure?(check, rule) = rule.out_of_time || !check.levels.unsteady.nil?

          # An accept: without its reason fails on every run.
          def unexplained?(rule) = !rule.accept.nil? && rule.because.to_s.strip.empty?

          def told(check, rule)
            text = rule.problems.join("\n")
            return text if ending?(text)

            # The rule's own reason has no next step when the search never made a call: what hides the call has it.
            hidden = check.levels.vacuous.find { |found| found.what == :never_accepted && missed(check, rule).intersect?(calls(found.on)) }
            next_step = hidden&.message.to_s.split("\nNext: ", 2)[1]
            next_step ? "#{text}\nNext: for #{hidden&.on}, #{next_step}" : ending(text)
          end

          # The operations whose step against the rule the search never saw.
          def missed(check, rule)
            check.claims.select { |claim| claim.rule.equal?(rule.rule) }.flat_map(&:steps).filter_map(&:operation) - check.search.coverage.accepted
          end

          # What the search calls when it calls this one: a flow has parts.
          def calls(called)
            # escape: Steep doesn't narrow the union by the comparison.
            called < Flow ? [called, *(_ = called).parts.map(&:operation)] : [called]
          end

          def ending?(text) = text.lines.last.to_s.start_with?("Next: ")

          def ending(text)
            ending?(text) ? text : "#{text}\nNext: change the code so that the rule reaches its level, or accept a lower one beside the rule."
          end

          def home(declared) = declared&.name.to_s.rpartition("::").first
        end
      end
    end
  end
end
