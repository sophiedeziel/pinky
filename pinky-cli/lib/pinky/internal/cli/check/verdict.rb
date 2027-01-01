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
          # lead to it, or nil, and `message` what goes wrong, which ends with a next step. `kind` is that of a finding, or
          # :below_level, :not_loaded, :not_required or :signatures, and `rules` are those that it is about.
          Problem = Data.define(:kind, :where, :about, :run, :message, :rules) do
            # @implements Problem

            def initialize(kind:, where:, about:, run:, message:, rules: []) = super
          end

          KINDS = {
            violation: "A rule breaks", error: "The code fails", unjustified_refusal: "A guard refuses for no rule",
            counterexample: "A rule breaks", fault: "Pinky disagrees with itself"
          }.freeze
          # A case that no run confirms, of a rule that passes, or of one that isn't `judged` here since its module is only linked.
          Unconfirmed = Data.define(:check, :rule, :finding, :judged)
          private_constant :KINDS

          attr_reader :checks, :problems

          # What the check wrote in sig/pinky/, or nil when it didn't pass.
          attr_reader :signatures

          # Why the files of a check that passes couldn't be written, or nil: the command didn't do what was asked.
          attr_reader :unwritten

          # What the check wrote in contracts/, or nil when it didn't pass.
          attr_reader :contracts

          # The progress report of each spec (Conformance), and whether --strict was asked.
          attr_reader :conformance, :strict

          def initialize(checks, unloaded, unrequired = [], conformance: [], strict: false)
            @checks = checks
            @conformance = conformance
            @strict = strict
            @problems = unloaded.map { |path| forgotten(path) } + unrequired.map { |constant, place, library| not_required(constant, place, library) } + runs + checks.flat_map { |check| below(check) }.uniq { |problem| [problem.about, problem.message] }
          end

          # A file that was out of date fails a check that passes otherwise (RFC 0010).
          def wrote(signatures)
            @signatures = signatures
            @problems += [outdated(signatures)] if signatures.stale?
          end

          def recorded(contracts) = @contracts = contracts
          def not_written(reason) = @unwritten = reason

          # With --strict, a spec whose rows aren't all done fails too. Progress alone never does (RFC 0016).
          def code
            own = own_code
            return own unless own == DONE
            return NO_ANSWER if unanswered.any?

            strict_failed? ? FOUND : DONE
          end

          # What the module's own rules and guards come to, however far its spec is built. The contracts and the signatures are
          # written when it is DONE.
          def own_code
            return FOUND if @problems.any?

            own_no_answer ? NO_ANSWER : DONE
          end

          # Whether --strict fails, on a spec that has an answer.
          def strict_failed? = @strict && @conformance.any? { |one| !one.error && !one.complete? }

          # The specs that have no answer.
          def unanswered = @conformance.select(&:error)

          # Why the levels, or some of them, may be others on another run, or why a spec has no answer, with what to do. Nil
          # when they are the same on every run, and every spec has an answer.
          def no_answer
            own = own_no_answer
            return own if own

            spec = unanswered.first
            "The comparison with #{spec.spec} has no answer: #{spec.error}" if spec
          end

          def own_no_answer
            return @unwritten if @unwritten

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

          # What no run reached, in the modules judged here.
          def never_seen = @checks.flat_map(&:vacuous).select { |found| found.evidence == :never_seen }

          # The calls that some search made with only some of their inputs (RFC 0023), once each.
          def in_part = @checks.flat_map { |check| check.search.left_out.keys }.uniq

          # The cases that the proof found and no run confirms, of the rules that pass and of those that aren't judged here,
          # each with its check, its rule and its finding. One search may reach what another one, with other bounds, doesn't:
          # then it is a problem, said with its run.
          def unconfirmed
            @checks.flat_map do |check|
              # A linked rule that is among the problems already isn't said twice.
              linked = not_judged(check).reject { |rule| unexplained?(rule) || broken?(rule.rule) }
              (check.rules.select(&:pass?) + linked).flat_map do |rule|
                check.proof.claims.select { |claim| claim.on == rule.on && claim.rule.equal?(rule.rule) }.flat_map(&:steps).flat_map do |step|
                  next [] if confirmed?(rule.rule, step.operation)

                  step.findings.select { |finding| finding.kind == :unconfirmed }.map { |finding| Unconfirmed.new(check:, rule:, finding:, judged: check.own?(rule.on)) }
                end
              end
            end
          end

          # Whether a run breaks the rule, or shows a fault in Pinky, in any of the searches: they may have other bounds.
          def broken?(rule)
            @checks.any? do |check|
              check.search.findings.any? { |found| found.rule.equal?(rule) } ||
                check.proof.claims.any? { |claim| claim.rule.equal?(rule) && claim.steps.any? { |step| confirmed(step).any? } }
            end
          end

          private

          def confirmed?(rule, operation)
            @checks.any? do |check|
              check.search.findings.any? { |found| found.rule.equal?(rule) && found.by == operation } ||
                check.proof.claims.any? { |claim| claim.rule.equal?(rule) && claim.steps.any? { |step| step.operation == operation && confirmed(step).any? } }
            end
          end

          # What a step goes wrong with in a run played as plain Ruby, or that shows a fault in Pinky.
          def confirmed(step) = step.findings.select { |finding| %i[counterexample fault].include?(finding.kind) }

          def outdated(signatures)
            files = [*signatures.updated.map { |path| "#{path}: written again from the code" }, *signatures.created.map { |path| "#{path}: new" },
                     *signatures.removed.map { |path| "#{path}: removed, since its module is gone" }]
            Problem.new(kind: :signatures, where: [], about: "The signatures didn't match the app's code, so this check brought them up to date:\n#{files.join("\n")}", run: nil,
                        message: "Next: review it, for example with git diff #{Signatures::FOLDER}, then run pnk check again.#{unseen(signatures.created)}")
          end

          # git diff leaves out a file that git doesn't know yet.
          def unseen(created)
            return if created.empty?

            " git diff doesn't show a new file, so read #{created.join(", ")} too, and commit #{created.size == 1 ? "it" : "them"} with your code."
          end

          def forgotten(path)
            Problem.new(kind: :not_loaded, where: [], about: "#{path} wasn't required, so what is in it may not have been checked", run: nil,
                        message: "Next: require the file from app.rb, or remove it.")
          end

          # A constant that the app has only because pnk loaded its library for itself (#363).
          def not_required(constant, place, library)
            Problem.new(kind: :not_required, where: [], about: "#{place} uses #{constant}, and the app never requires #{library}", run: nil,
                        message: "It works here only because pnk loads #{library} for itself. Without pnk, the code raises NameError.\n" \
                                 "Next: add require #{library.inspect} to app.rb.")
          end

          # What the search found, also when every rule passes: a guard that refuses for no rule is part of no rule's level.
          # Those of a module that is only linked count too, since they are runs of this search.
          def found(check)
            check.search.findings.map do |finding|
              last = finding.run.steps.last&.operation
              rule = finding.rule
              about = rule ? "#{KINDS.fetch(finding.kind)}: #{named(rule)} (#{finding.by})" : "#{KINDS.fetch(finding.kind)}: #{last}"
              Problem.new(kind: finding.kind, where: [home(finding.by || last)], about:, run: finding.run, message: ending(finding.message), rules: declared(check, rule))
            end
          end

          def declared(check, rule) = check.levels.rules.select { |one| one.rule.equal?(rule) }

          def named(rule) = rule.is_a?(Machine) ? "the machine #{rule.name}" : rule.sentence

          # Every run that goes wrong, of the searches and then of the proofs, once each. It counts whichever module its rule is
          # in, since a caller can make it: bounds change which runs are found, and never whether one is real.
          def runs
            searched = @checks.flat_map { |check| found(check) }.uniq { |problem| [problem.about, problem.message] }
            said = searched.map(&:message)
            proved = @checks.flat_map { |check| check.proof.claims.flat_map { |claim| wrong(check, claim) } }
            searched + proved.reject { |problem| said.include?(problem.message) }.uniq { |problem| [problem.about, problem.message] }
          end

          def wrong(check, claim)
            claim.steps.flat_map { |step| confirmed(step) }.map do |finding|
              Problem.new(kind: finding.kind, where: [home(claim.on)], about: "#{KINDS.fetch(finding.kind)}: #{named(claim.rule)} (#{claim.on})", run: finding.run,
                          message: ending(finding.message), rules: declared(check, claim.rule))
            end
          end

          # The rules that don't pass, but for those that a run breaks: the run says it. They are together when they say the
          # same. The flows that no run accepted for the same bounds are one problem: its cause is the search, not each flow.
          def below(check)
            left = check.rules.reject { |rule| rule.pass? || broken?(rule.rule) || (unsure?(check, rule) && !unexplained?(rule)) }
            unreached, others = left.partition { |rule| hidden_by(check, rule) }
            unreached.group_by { |rule| hidden_by(check, rule) }.map { |cause, rules| level(rules, never_accepted(check, cause || [], rules)) } +
              (others.group_by { |rule| told(check, rule) }.to_a + linked(check)).map { |message, rules| level(rules, message) }
          end

          def level(rules, message)
            names = rules.map { |rule| "#{rule.sentence} (#{rule.on})" }
            about = names.size == 1 ? "A rule doesn't reach its level: #{names.first}" : "#{names.size} rules don't reach their level:\n#{names.join("\n")}"
            Problem.new(kind: :below_level, where: rules.map { |rule| home(rule.on) }.uniq, about:, run: nil, message:, rules:)
          end

          # Of a module that is only linked, no level is judged: it may have other bounds. But an accept: without its reason is
          # wrong whatever the bounds. Where the module is judged in this check too, it is said there.
          def linked(check)
            rules = not_judged(check).select { |rule| unexplained?(rule) && !broken?(rule.rule) }
            # A check without an answer puts that first among a rule's problems, and it is said for the whole report (#229).
            rules.map { |rule| [rule.problems.find { |problem| problem.start_with?("accept: ") } || rule.problems.fetch(0), [rule]] }
          end

          # The rules of the modules that are linked to those of this check, and that no search of this run judges.
          def not_judged(check)
            judged = @checks.flat_map(&:modules)
            check.levels.rules.select { |rule| judged.none? { |mod| Contract.in?(rule.on, mod) } }
          end

          # The bounds that may have hidden every run of the flow whose rule this is, or nil. Only the search checks such a rule.
          def hidden_by(check, rule)
            return if !(rule.on < Flow) || unexplained?(rule)

            cause = check.levels.vacuous.find { |found| found.what == :never_accepted && found.on == rule.on }&.cause
            cause if cause && cause.any? && cause != [:texts]
          end

          def never_accepted(check, cause, rules)
            flows = rules.map { |rule| rule.on.to_s }.uniq
            "No run of the search accepted #{flows.join(", ")}, so nothing checked #{rules.size == 1 ? "this rule" : "these rules"}: it #{check.levels.search.words}. " \
              "Pinky can't prove the rule of a flow yet.\nNext: #{check.further(cause)}"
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
