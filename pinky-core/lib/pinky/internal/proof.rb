# frozen_string_literal: true

require "pinky"
require_relative "prover"
require_relative "levels"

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
      # How often the whole proof is made before giving up on code that changes what it stands on (`run`). A file is loaded
      # once, so the second time is made with it, and only code that changes Ruby at every walk gets further.
      ATTEMPTS = 3
      private_constant :ATTEMPTS

      # What was found out about every rule, the search that gave the runs, and each rule's level (#26).
      Result = Data.define(:claims, :search, :levels)

      # A rule, what declares it (an aggregate, or an operation for a postcondition), and each step that could break it.
      # It is as strong as its weakest step, and no step at all proves nothing. A Limit has a claim only when an operation
      # can pass it.
      Claim = Data.define(:on, :rule, :steps) do
        # @implements Claim

        def proved? = steps.any? && steps.all?(&:proved?)
      end

      # One operation against one rule. `findings` are the ways it goes wrong, and `gaps` the reasons why the prover can't
      # say: each a NoTranslation, an Unsettled or a PinkyGap, or a NoCreation. `paths`, `questions` and `seconds` say what
      # it cost.
      Step = Data.define(:operation, :findings, :gaps, :paths, :questions, :seconds) do
        # @implements Step

        # A step on which nothing was followed proves nothing.
        def proved? = paths.positive? && findings.empty? && gaps.empty?
      end

      # A step that goes wrong when it is played again as plain Ruby, or that should have. `state` is the state before, nil
      # for a creation and for a step inside a flow, and `run` the whole run, or nil. `kind` is
      # - :counterexample, when the search reached the state, so that there is a run;
      # - :unconfirmed, when it didn't: an invariant is missing, or the run is beyond the bounds;
      # - :past_limit, when the state after the step can't be built because `field` passes its limit, with a run when the
      #   search reached the state;
      # - :fault, when plain Ruby disagrees with the prover. That is a bug in Pinky.
      Finding = Data.define(:kind, :state, :input, :run, :message, :field) do
        # @implements Finding

        def initialize(kind:, state:, input:, run:, message:, field: nil) = super
      end

      # What an operation must not do, whatever the rules say: take a field of its aggregate past `min:` or `max:`. A state
      # past a limit can't be built, so no rule is judged on it.
      Limit = Data.define do
        # @implements Limit

        def sentence = "every field stays within its limits"
      end

      # No operation creates the aggregate, so the induction has nowhere to start.
      NoCreation = Data.define(:aggregate) do
        # @implements NoCreation

        def message = "No operation creates #{aggregate}, so nothing shows that its rules hold at the start.\n" \
                      "Next: add an operation that creates it."
      end

      # A rule that Pinky can't prove yet, whatever the app does (RFC 0007, "When the prover can't follow").
      PinkyGap = Data.define(:message)
      FLOWS = PinkyGap.new("Pinky can't prove the postcondition of a flow yet. This is a gap in Pinky, so the app has nothing to change.")

      # `bounds` are those of the proof's own search, which gives the runs that show a counterexample. The levels are judged
      # on `levels`: a search of the same modules that was already run, or the bounds of one to run, such as the app's own,
      # which may go further. By default it is the proof's own search.
      #
      # The app's code can load a file while it runs, by `require` or `autoload`, and that file can change what Integer and
      # String do. It then comes too late for the search and for the walks made before it, which each looked first or
      # not at all. So what they stand on is looked at again after all of them, and if it changed, the search and the proof
      # are made again, with the file loaded (#198). A search given in `levels` isn't. A thread of the app's that loads
      # such a file is seen the same way, if it is done by then.
      def self.run(*modules, bounds: Search::BOUNDS, levels: bounds, solver: {})
        Ending.refused do
          # One solver for every attempt, so that what made a discarded one unsteady is still said (Solver#unsteady).
          Prover::Solver.open(**solver) do |z3|
            ATTEMPTS.times do
              before = stood_on
              result = attempt(modules, bounds, levels, z3)
              return result if stood_on == before
            end
          end
          raise Violation, "the app's code changes Integer or String every time it is checked, so nothing can be proved.\n" \
                           "Next: take out what reopens them, refines them or mixes into them while the code runs."
        end
      end

      # One search and one proof of the modules.
      def self.attempt(modules, bounds, levels, z3)
        reached = Reached.new
        search = Search.run(*modules, bounds:) { |system, steps| reached.add(system, steps) }
        judged = case levels
                 when Search::Result then levels
                 when bounds then search
                 else Search.run(*modules, bounds: levels)
                 end
        new(modules, search, reached, z3, judged).run
      end

      # What of Ruby's own a check stands on: why no code can be followed, and what answers for Integer and String. A
      # module that was mixed in, and a method that was added or that one of them now has for itself, change no method
      # that is looked at, and what was walked before didn't stop at them.
      def self.stood_on
        types = [Integer, String].map do |type|
          owners = (type.instance_methods + type.private_instance_methods).to_h { |name| [name, type.instance_method(name).owner] }
          [type.ancestors, owners]
        end
        [Prover::Exploration.refusal, *types]
      end
      private_class_method :attempt, :stood_on

      # The prover sets the fields of the state before by itself. An aggregate with its own way of making one may put more in
      # it, or never have some values, and the prover wouldn't know.
      def self.own_making(aggregate)
        ways = { initialize: Value, freeze: Kernel, initialize_copy: Kernel, initialize_dup: Kernel, initialize_clone: Kernel }
        own = ways.find { |name, home| aggregate.instance_method(name).owner != home }&.first
        own ||= %i[new allocate].find { |name| aggregate.method(name).owner != Class }
        return unless own

        Prover::NoTranslation.new(reason: "#{aggregate} has its own #{own}, so the prover doesn't know which states it can have",
                                  next_step: "take it out, and compute the fields in evolve", location: aggregate.name || "an aggregate")
      end

      def initialize(modules, search, reached, solver, judged)
        @search = search
        @judged = judged
        @reached = reached
        @solver = solver
        load_whole
        inside = modules.flat_map { |mod| constants_of(mod) }
        # Every operation there is on these aggregates, shown by a module or not: one part of a flow can break a rule too.
        # escape: the proof asks Ruby for them all, since a module may not show one. Ruby's signature says only that they are
        # classes.
        all = (_ = Operation.subclasses.reverse) #: Array[singleton(Operation)]
        all = all.select(&:verb)
        @aggregates = (under(inside, Aggregate) + all.select { |operation| inside.include?(operation) }.map(&:aggregate)).uniq
        @operations = all.select { |operation| @aggregates.include?(operation.aggregate) }
        @operations.each { |operation| Declaration.check(operation) }
        @flows = under(inside, Flow).each(&:plan)
        # escape: a module says what a name stands for in a private method, as its calls do.
        @exposed = modules.flat_map { |mod| mod.exposes.map { |name| mod.__send__(:operation, name) } }
        @exposed_flows = under(@exposed, Flow)
      end

      def run
        @assumed = {}
        @past = {}
        claims = @aggregates.flat_map do |aggregate|
          # A read changes nothing, so it can't break a rule.
          writing = @operations.select { |o| o.aggregate == aggregate && o.verb != :reads }
          about_state = [*aggregate.invariants, aggregate.machine].compact.map { |rule| on_state(aggregate, rule, writing) }
          about_state + writing.flat_map { |o| o.postconditions.map { |rule| Claim.new(on: o, rule:, steps: [step(o, rule)]) } }
        end
        claims += @flows.flat_map { |flow| flow.postconditions.map { |rule| of_flow(flow, rule) } }
        judged = claims + limits
        Result.new(claims: judged, search: @search, levels: levels(claims, judged.drop(claims.size)))
      end

      private

      # Each rule's level, from the claims, the search's coverage, and what the prover shows checks nothing (#26). What an
      # operation takes past a limit is no rule's, and fails the check by itself.
      def levels(claims, limits)
        flows = @flows.select { |flow| @exposed.include?(flow) }
        operations = @operations.select { |operation| @exposed.include?(operation) }
        vacuity = Vacuity.new(@solver)
        vacuous = @aggregates.flat_map { |aggregate| vacuity.contradictory(aggregate) + vacuity.true_invariants(aggregate) } +
                  @operations.flat_map { |operation| vacuity.never_passes(operation) + vacuity.true_postconditions(operation) }
        Leveling.new(claims:, search: @judged, seeds: @search, aggregates: @aggregates, operations:, flows:, writing: @operations, vacuity:, vacuous:,
                     solver: @solver).levels(limits)
      end

      # An operation that no code has named yet, and that Ruby would load later, can break a rule too.
      def load_whole
        # escape: what is loaded already, so that the proof reads every module once. An empty list doesn't say what it will
        # hold.
        loaded = [] #: Array[::Module]
        # Loading one module can define another.
        while (mod = ObjectSpace.each_object(::Module).find { |one| one.is_a?(Pinky::Module) && !loaded.include?(one) })
          loaded << mod
          # escape: the proof finds the modules among all of Ruby's, by what they extend, which Steep doesn't follow.
          constants_of(_ = mod)
        end
      end

      # What is defined in a module. A constant may have been removed since, as a code reloader does.
      def constants_of(mod)
        # escape: the proof needs the private constants too, since an operation that no one can call may be a flow's part.
        # Only a private method of the module knows them.
        names = mod.__send__(:inside) #: Array[Symbol]
        names.select { |name| mod.const_defined?(name, false) || mod.autoload?(name, false) }.map do |name|
          mod.const_get(name, false)
        rescue ScriptError, StandardError => e
          Internal.misdeclared "#{mod}::#{name} can't be loaded (#{e.message}), so nobody knows whether it breaks a rule",
                               "correct the file, or remove its autoload."
        end
      end

      def under(constants, type) = constants.select { |constant| constant.is_a?(Class) && constant < type }

      def on_state(aggregate, rule, operations)
        steps = operations.map { |operation| step(operation, rule) }
        if operations.none? { |operation| operation.verb == :creates }
          steps.unshift(unproved(NoCreation.new(aggregate)))
        end
        Claim.new(on: aggregate, rule:, steps:)
      end

      # Its parts are operations, so an invariant that is proved holds in a flow too. Its own rules aren't proved.
      def of_flow(flow, rule) = Claim.new(on: flow, rule:, steps: [unproved(FLOWS).with(findings: broken_flow(flow, rule))])

      # The runs in which the search saw the flow break its own rule.
      def broken_flow(flow, rule)
        @search.findings.select { |found| found.by == flow && found.rule.equal?(rule) }.map { |found| searched(found) }
      end

      def unproved(gap) = Step.new(operation: nil, findings: [], gaps: [gap], paths: 0, questions: 0, seconds: 0.0)

      # One claim for each operation that takes a field past its limit, with one finding: the one with the shortest run.
      # It names the other fields that the operation can take past theirs, so that none waits for the next proof.
      def limits
        @past.filter_map do |operation, findings|
          shortest = findings.min_by { |one| one.run&.size || Float::INFINITY } or next
          others = findings.filter_map(&:field).uniq - [shortest.field]
          finding = others.empty? ? shortest : shortest.with(message: Words.also_past(shortest.message, others))
          step = Step.new(operation:, findings: [finding], gaps: [], paths: 0, questions: 0, seconds: 0.0)
          Claim.new(on: operation, rule: Limit.new, steps: [step])
        end
      end

      # One operation against one rule. The ways it passes a limit are kept apart, since they are about no rule.
      def step(operation, rule)
        started = now
        @past[operation] ||= past_in_search(operation)
        gap = Proof.own_making(operation.aggregate) if operation.verb != :creates
        if gap
          findings = [violation(operation, rule)].compact.map { |found| searched(found) }
          return Step.new(operation:, findings:, gaps: [gap], paths: 0, questions: 0, seconds: now - started)
        end

        cases = statuses(operation).map do |status|
          Induction.new(operation, rule, status, assumed: assumed(operation, status), reached: @reached,
                                                          exposed: @exposed.include?(operation), flows: @exposed_flows,
                                                          solver: @solver, search: @search).judge
        end
        past, findings = cases.flat_map(&:findings).partition { |finding| finding.kind == :past_limit }
        @past.fetch(operation).concat(past)
        findings.uniq!(&:kind)
        found = violation(operation, rule)
        if found && findings.none? { |finding| finding.kind == :counterexample }
          kept = cases.all? { |one| one.paths.positive? && one.gaps.empty? && (one.findings - past).empty? }
          findings.unshift(kept ? missed(operation, found) : searched(found))
        end
        Step.new(operation:, findings:, gaps: cases.flat_map(&:gaps).uniq, paths: cases.sum(&:paths),
                 questions: cases.sum(&:questions), seconds: now - started)
      end

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      # The machine enumerates what a status can be. Without a machine, or before a creation, there is one case: nil.
      # In a status where the machine refuses the call, `decide` never runs and nothing changes, so no rule can break:
      # it isn't tried. With a status reader of its own, the app says which status a state has, so then every one is.
      def statuses(operation)
        aggregate = operation.aggregate
        machine = aggregate.machine
        return [nil] if operation.verb == :creates || !machine
        return machine.statuses unless machine.own_reader?(aggregate)

        machine.statuses.reject { |status| Transition.new(operation).refuses?(status) }
      end

      def assumed(operation, status)
        return Assumed::NOTHING if operation.verb == :creates

        @assumed[[operation.aggregate, status]] ||= Assumed.of(operation.aggregate, status, @solver)
      end

      # The search's own run that shows this step going wrong: it breaks the rule, the code fails, or playing it again gave
      # something else. Or nil. Code that fails may be another rule's, which says nothing about this one.
      def violation(operation, rule)
        @search.findings.find do |found|
          next found.by == operation && found.rule.equal?(rule) if found.rule
          next if found.run.steps.last&.operation != operation || found.kind == :unjustified_refusal
          next true if found.kind == :fault

          finding = searched(found)
          next false if finding.kind == :past_limit # no rule is judged on a state that can't be built

          input = finding.input and Plain.problem(operation, rule, finding.state, input)
        end
      end

      # The runs in which the search saw the operation pass a limit.
      def past_in_search(operation)
        found = @search.findings.select { |one| one.kind == :error && one.run.steps.last&.operation == operation }
        found.map { |one| searched(one) }.select { |finding| finding.kind == :past_limit }
      end

      # The search and the proof run the same code, so they can't disagree unless the prover missed something.
      def missed(operation, found)
        return searched(found) if found.kind == :fault

        Finding.new(kind: :fault, state: nil, input: nil, run: found.run,
                    message: "Pinky's prover says that #{operation} keeps this rule, and the search found a run where it goes wrong.\n" \
                             "Next: report this run to Pinky: it is a bug in Pinky, not in the app.")
      end

      # What the search found, for a rule that the prover can't follow.
      def searched(found)
        before = found.run.steps[0...-1].to_a
        last = found.run.steps.fetch(-1)
        called = last.operation
        id_name = called.id_name if called < Operation
        state = @reached.after(before, last.values[id_name]) if id_name
        input = last.values.except(id_name)
        finding = Finding.new(kind: found.kind == :fault ? :fault : :counterexample, state:, input:, run: found.run,
                              message: found.message)
        return finding unless found.kind == :error && called < Operation

        field, problem = Plain.past_limit(called, state, input)
        return finding unless field && problem

        finding.with(kind: :past_limit, field:, message: Words.past_limit(called, problem, field, state, input))
      end
    end
  end
end

require_relative "proof/ending"
require_relative "proof/unknowns"
require_relative "proof/plain"
require_relative "proof/words"
require_relative "proof/assumed"
require_relative "proof/reached"
require_relative "proof/induction"
require_relative "proof/samples"
require_relative "proof/vacuity"
require_relative "proof/tried_texts"
require_relative "proof/leveling"
