# frozen_string_literal: true

require "pinky"
require_relative "prover"

module Pinky
  module Internal
    # Proves the rules of a module by induction, one step at a time (RFC 0007, "Two checks over the code that runs"): a
    # creation gives a state that satisfies them, and an operation leads from any state that satisfies them to one that
    # does. It runs the app's own guards, `decide`, `evolve` and rules through Transition, with unknown values.
    #
    # It assumes every invariant of the state before, even one that isn't proved, because production never stores a state
    # that breaks one. It trusts what RFC 0007 lists: that the app's code is pure, Z3, and Pinky's translation of Ruby.
    #
    # `require "pinky"` doesn't load it, since it needs the prover.
    class Proof
      # What was found out about every rule, and the search that gave the runs.
      Result = Data.define(:claims, :search)

      # A rule, what declares it (an aggregate, or an operation for a postcondition), and each step that could break it.
      # It is as strong as its weakest step, and no step at all proves nothing.
      Claim = Data.define(:on, :rule, :steps) do
        # @implements Claim

        def proved? = steps.any? && steps.all?(&:proved?)
      end

      # One operation against one rule. `findings` are the ways it goes wrong, and `gaps` the reasons why the prover can't
      # say: each a NoTranslation, an Unsettled or a PinkyGap, or a NoCreation. `paths` and `questions` say what it cost.
      Step = Data.define(:operation, :findings, :gaps, :paths, :questions) do
        # @implements Step

        # A step on which nothing was followed proves nothing.
        def proved? = paths.positive? && findings.empty? && gaps.empty?
      end

      # A step that goes wrong when it is played again as plain Ruby, or that should have. `state` is the state before, nil
      # for a creation, and `run` the whole run, or nil. `kind` is
      # - :counterexample, when the search reached the state, so that there is a run;
      # - :unconfirmed, when it didn't: an invariant is missing, or the run is beyond the bounds;
      # - :fault, when plain Ruby disagrees with the prover. That is a bug in Pinky.
      Finding = Data.define(:kind, :state, :input, :run, :message)

      # No operation creates the aggregate, so the induction has nowhere to start.
      NoCreation = Data.define(:aggregate) do
        # @implements NoCreation

        def message = "No operation creates #{aggregate}, so nothing shows that its rules hold at the start.\n" \
                      "Next: add an operation that creates it."
      end

      # A rule that Pinky can't prove yet, whatever the app does (RFC 0007, "When the prover can't follow").
      PinkyGap = Data.define(:message)
      FLOWS = PinkyGap.new("Pinky can't prove the postcondition of a flow yet. This is a gap in Pinky, so the app has nothing to change.")

      def self.run(*modules, bounds: Search::BOUNDS)
        reached = Reached.new
        search = Search.run(*modules, bounds:) { |system, steps| reached.add(system, steps) }
        Prover::Solver.open { |solver| new(modules, search, reached, solver).run }
      end

      def initialize(modules, search, reached, solver)
        @search = search
        @reached = reached
        @solver = solver
        defined = modules.flat_map { |mod| mod.send(:inside).map { |constant| mod.const_get(constant, false) } }.grep(Class)
        # Every operation there is on these aggregates, shown by a module or not: one part of a flow can break a rule too.
        all = Operation.subclasses.reverse.select(&:verb)
        @aggregates = (defined.select { |c| c < Aggregate } + all.select { |o| defined.include?(o) }.map(&:aggregate)).uniq
        @operations = all.select { |operation| @aggregates.include?(operation.aggregate) }
        @operations.each { |operation| Declaration.check(operation) }
        @flows = defined.select { |c| c < Flow }
        @exposed = modules.flat_map { |mod| mod.exposes.map { |name| mod.send(:operation, name) } }
      end

      def run
        claims = @aggregates.flat_map do |aggregate|
          # A read changes nothing, so it can't break a rule.
          writing = @operations.select { |o| o.aggregate == aggregate && o.verb != :reads }
          about_state = [*aggregate.invariants, *aggregate.machine].map { |rule| on_state(aggregate, rule, writing) }
          about_state + writing.flat_map { |o| o.postconditions.map { |rule| Claim.new(on: o, rule:, steps: [step(o, rule)]) } }
        end
        Result.new(claims: claims + @flows.flat_map { |flow| flow.postconditions.map { |rule| of_flow(flow, rule) } }, search: @search)
      end

      private

      def on_state(aggregate, rule, operations)
        steps = operations.map { |operation| step(operation, rule) }
        if operations.none? { |operation| operation.verb == :creates }
          steps.unshift(unproved(NoCreation.new(aggregate)))
        end
        Claim.new(on: aggregate, rule:, steps:)
      end

      # Its parts are operations, so an invariant that is proved holds in a flow too. Its own rules aren't proved.
      def of_flow(flow, rule) = Claim.new(on: flow, rule:, steps: [unproved(FLOWS)])

      def unproved(gap) = Step.new(operation: nil, findings: [], gaps: [gap], paths: 0, questions: 0)

      def step(operation, rule)
        cases = statuses(operation).map do |status|
          Induction.new(operation, rule, status, assumed: assumed(operation, status), reached: @reached,
                                                 exposed: @exposed.include?(operation), solver: @solver,
                                                 bounds: @search.bounds).judge
        end
        findings = cases.flat_map(&:findings).uniq(&:kind)
        found = violation(operation, rule)
        if found && findings.none? { |finding| finding.kind == :counterexample }
          findings.unshift(cases.all?(&:proved?) ? missed(operation, found.run) : searched(found))
        end
        Step.new(operation:, findings:, gaps: cases.flat_map(&:gaps).uniq, paths: cases.sum(&:paths), questions: cases.sum(&:questions))
      end

      # The machine enumerates what a status can be. Without a machine, or before a creation, there is one case: nil.
      def statuses(operation)
        operation.verb == :creates ? [nil] : operation.aggregate.machine&.statuses || [nil]
      end

      def assumed(operation, status)
        return Assumed::NOTHING if operation.verb == :creates

        (@assumed ||= {})[[operation.aggregate, status]] ||= Assumed.of(operation.aggregate, status, @solver)
      end

      # The search's own run that breaks the rule with this operation, or nil.
      def violation(operation, rule)
        @search.findings.find { |found| found.kind == :violation && found.run.steps.last&.operation == operation && found.rule.equal?(rule) }
      end

      # The search and the proof run the same code, so they can't disagree unless the prover missed something.
      def missed(operation, run)
        Finding.new(kind: :fault, state: nil, input: nil, run:,
                    message: "Pinky's prover says that #{operation} can't break this rule, and the search found a run that does.\n" \
                             "Next: report this run to Pinky: it is a bug in Pinky, not in the app.")
      end

      # What the search found, for a rule that the prover can't follow.
      def searched(found)
        *before, last = found.run.steps
        id = last.values[last.operation.id_name]
        Finding.new(kind: :counterexample, state: @reached.after(before, id), input: last.values.except(last.operation.id_name),
                    run: found.run, message: found.message)
      end
    end
  end
end

require_relative "proof/unknowns"
require_relative "proof/plain"
require_relative "proof/assumed"
require_relative "proof/reached"
require_relative "proof/induction"
