# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Check
        # What a check found, as data for `pnk check --json`. The report says the same to a person.
        class Facts
          # How a search was made and how far it got (RFC 0012, RFC 0017, RFC 0023).
          def self.search(check)
            made = check.search
            bounds = made.bounds
            {
              modules: check.modules.map(&:name), linked: (check.together - check.modules).map(&:name),
              bounds: { steps: bounds.steps, per_kind: bounds.per_kind, states: bounds.states, inputs: bounds.inputs, values: bounds.values || :field_limits_and_samples },
              exhausted: check.levels.search.exhausted, steps_covered: made.steps_covered, states: made.states,
              in_part: made.left_out.map { |called, inputs| { call: called, inputs: } },
              next: Document.told([made.in_part, made.stopped_early].compact.join("\n"))[:next]
            }
          end

          # The level is nil when the check has no answer: every rule then reads as checked at runtime only, and that isn't what
          # is known of it (#229).
          def self.rule(check, rule, passes)
            known = check.levels.unsteady.nil?
            said = Document.told(rule.reason) if known
            {
              on: rule.on, kind: kind(rule), sentence: rule.sentence, level: (rule.level if known), expected: rule.expected, passes: (passes if known),
              out_of_time: rule.out_of_time, accept: rule.accept, because: rule.because, reason: said&.fetch(:message), next: said&.fetch(:next), notes: rule.notes
            }
          end

          def self.kind(rule)
            return :machine if rule.rule.is_a?(Machine)

            rule.on < Aggregate ? :invariant : :postcondition
          end
          private_class_method :kind

          def initialize(verdict)
            @verdict = verdict
          end

          def to_h
            unsure = Document.told(@verdict.no_answer) if @verdict.code == NO_ANSWER
            problems = @verdict.problems.map { |problem| problem(problem) }
            {
              exit_code: @verdict.code, error: unsure&.fetch(:message), next: unsure ? unsure.fetch(:next) : problems.first&.fetch(:next),
              problems:, searches: @verdict.checks.map { |check| search(check) }, strict: @verdict.strict, conformance: @verdict.conformance.map(&:to_h),
              this_run: { seconds:, files: }
            }
          end

          private

          def problem(problem)
            title, *details = problem.about.lines(chomp: true)
            {
              kind: problem.kind, modules: problem.where, title: title.to_s.delete_suffix(":"), details:, rules: problem.rules.map { |rule| named(rule) },
              run: (Calls.data(problem.run) if problem.run), **Document.told(problem.message)
            }
          end

          def named(rule) = { on: rule.on, sentence: rule.sentence }

          def search(check)
            {
              **Facts.search(check), rules: check.rules.map { |rule| Facts.rule(check, rule, rule.pass? && !@verdict.broken?(rule.rule)) },
              vacuous: check.vacuous.map { |found| vacuous(found) },
              unconfirmed: @verdict.unconfirmed.select { |one| one.check.equal?(check) }.map { |one| { **named(one.rule), judged: one.judged, **Document.told(one.finding.message) } },
              work: check.progress.costs.sort_by { |called, _| called.name.to_s }.map { |called, cost| { call: called, calls: cost.calls, paths: cost.paths } }
            }
          end

          # What checks nothing (RFC 0007): shown impossible, or never seen.
          def vacuous(found)
            said = Document.told(found.message)
            { what: found.what, evidence: found.evidence, on: found.on, cause: found.cause, message: found.problem || said[:message], next: said[:next] }
          end

          # What differs between two runs of the same code: the time it took, the slowest first, and what was on disk.
          def seconds
            costs = @verdict.checks.flat_map { |check| check.progress.costs.to_a }.sort_by { |_, cost| -cost.seconds }
            costs.map { |called, cost| { call: called, searching: cost.searching.round(3), proving: cost.proving.round(3) } }
          end

          def files
            {
              signatures: written(@verdict.signatures), contracts: written(@verdict.contracts),
              not_compared: (App.modules - @verdict.checks.flat_map(&:modules)).map(&:name)
            }
          end

          # Nil when the check didn't pass, and so compared none.
          def written(files) = files && { created: files.created, updated: files.updated, removed: files.removed }
        end
      end
    end
  end
end
