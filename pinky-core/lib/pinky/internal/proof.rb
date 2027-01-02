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
      # What was found out about every rule, the search that gave the runs, and each rule's level (#26). `reached` has the
      # states of that search, before the proof's own plays, for a comparison by real calls (#183).
      Result = Data.define(:claims, :search, :levels, :reached)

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
      # for a creation and for a step inside a flow, and `run` the whole run, or nil. `kind` is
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

      # `bounds` are those of the proof's own search, which gives the runs that show a counterexample. The levels are judged
      # on `levels`: a search of the same modules that was already run, or the bounds of one to run, such as the app's own,
      # which may go further. By default it is the proof's own search. `watch` is told how far the check is (Unwatched).
      #
      # The app's code can read a file while it runs, by `require`, `autoload` or `load`, and that file can change anything:
      # what Integer and String do, the app's own methods, a table. Part of the check was then made without it, and it isn't
      # made again, since the second time would start from what the first one left behind (#229). The result stands for no
      # answer (`unanswered`), as it does when what the check stands on changed with no file read (#198). Ruby's own files
      # count too.
      #
      # What isn't seen:
      # - a second check in the same process, which finds the file read;
      # - a table filled from a data file, such as JSON or YAML, which is read without being compiled;
      # - a text that is read and given to `eval`, and an instruction sequence that the app compiles itself;
      # - a file that a thread began to `load` before the check, and a file read by a thread that isn't done when it ends;
      # - a file that the code would require after the point where the prover stops following it, in a rule's walk: it is
      #   never read, so no rule of that check reads proved. They read searched at most (#236);
      # - such a file in code that no rule walks, which is walked only to hear it (FileWalks): the guards of a read or a
      #   listing, a flow's `ensures`, an operation on an aggregate with no rules. A stop there, such as at a call that
      #   starts a thread, takes nothing away (#272). Only a walk that is left at its limit of paths does: no rule reads
      #   proved then, as after a stop in a rule's walk;
      # - such a file that only a module's own method loads, or an input class's own `self.judge`, or an `ensures` after it
      #   rescues the Violation for a name that stood for two aggregates (#272);
      # - a file read after a search given in `levels` was made;
      # - a method or a table changed with no file read, unless it is what Integer or String stand on;
      # - code aimed at Pinky: a method that lies to the prover, such as a Symbol#=== that changes its answer, a refinement
      #   of Module#===, and turning Pinky's hook off (#92).
      def self.run(*modules, bounds: Search::BOUNDS, levels: bounds, solver: {}, watch: Unwatched)
        Ending.refused do
          result, file, changed = noting_changes do
            Prover::Solver.open(**solver) { |z3| attempt(modules, bounds, levels, z3, watch) }
          end
          file || changed ? unanswered(result, file) : result
        end
      end

      # What the block gives, then the first file that was read while it ran the app's code, or else the first walk that its
      # clock stopped (Prover::TimeLimit::Late), or nil, and whether what a check stands on changed. Whoever follows the app's
      # code has no answer in any of these cases, and `disturbed` says why. A stopped walk leaves whatever its code changed,
      # such as a global, and a later walk or search would start from that (#175).
      def self.noting_changes
        stopped = Prover::TimeLimit.stopped.size
        read = none_read
        outer_read = @read
        outer_changed = @changed_apart
        @read = read
        @changed_apart = false
        begin
          # One of Pinky's own hooks, so that the walks don't take it for the app's. It hears `load` too.
          hook = Prover::Watch::Hook.new(:script_compiled) do |event|
            read << event.instruction_sequence.then { |code| code.absolute_path || code.path } unless event.eval_script
          end
          loaded = $LOADED_FEATURES.dup
          # The hook is on before any of the app's code can run: a look at what the check stands on can run it, and so can
          # an autoload that Pinky follows.
          result, changed = hook.enable(target_thread: nil) do
            before = stood_on
            made = yield
            [made, stood_on != before]
          end
          # A compiled extension is read without being compiled here.
          read.merge($LOADED_FEATURES - loaded)
          cause = read.first&.then { |file| Layout.utf8(file) } || Prover::TimeLimit.stopped[stopped]
          # escape: Steep takes the array for a list, not a triple, in a block with an ensure.
          noted = [result, cause, changed || @changed_apart] #: [untyped, String | Prover::TimeLimit::Late | nil, bool]
          noted
        ensure
          @read = outer_read
          @changed_apart = outer_changed
        end
      end

      # What the block gives, run in a child process for a limited time (Prover::TimeLimit), or nil. A file that it read, a change
      # to Integer or String, and one that keeps any code from being followed (Exploration.refusal) stay in the child with all the
      # rest. Its answer was made with them, so they are noted here too. The child looks for the last one only once, after the
      # block: it goes through the objects that Ruby holds, which takes long in a large app.
      def self.in_time(deadline)
        read = @read
        # escape: what comes back from the child is the triple that the block gives, or nil.
        answer = _ = Prover::TimeLimit.new(deadline).run do
          files = read.to_a
          loaded = $LOADED_FEATURES.dup
          types = types_stood_on
          value = yield
          [value, read.to_a - files + ($LOADED_FEATURES - loaded), types_stood_on != types, Prover::Exploration.refusal]
        end
        return unless answer

        value, files, changed, refused = answer
        read&.merge(files)
        @changed_apart ||= changed || (!refused.nil? && refused != Prover::Exploration.refusal)
        value
      end

      # Why there is no answer after `file` was read, or a walk was stopped, or with nil after Integer or String changed.
      def self.disturbed(file)
        return stopped_walk(file) if file.is_a?(Prover::TimeLimit::Late)

        reason = if file
                   "it read #{file} while it ran, so part of it was made without that file"
                 else
                   "Integer or String changed while it ran, so part of it was made before that change"
                 end
        next_step = if file
                      "require #{file} where the app loads its code, with require_relative if it's the app's own file, so that " \
                        "production has it too, and take out any line that loads it again while the code runs"
                    else
                      "make that change where the app loads its code, so that production has it too"
                    end
        Levels::Unsteady.new(reason:, next_step:)
      end

      def self.stopped_walk(late)
        failure = late.failure
        condition = stopped_in(late.frames)
        what = condition ? "the code of #{condition.sentence.inspect}" : "the app's code"
        Levels::Unsteady.new(
          reason: "#{what} at #{failure.location} ran for more than #{Prover::Watch::WALK_SECONDS} seconds in a walk, maybe " \
                  "only for a value that no real state has, so Pinky stopped it, and what it changed may reach the rest of the check. " \
                  "#{Prover::TimeLimit::BUSY.chomp(".")}",
          next_step: "make that code end for every value, also one that no real state has"
        )
      end

      # The rule or guard whose block the code was in, the innermost first, or nil. Only asked once a walk was stopped.
      def self.stopped_in(frames)
        conditions = ObjectSpace.each_object(Condition).select { |one| one.condition.is_a?(Proc) && one.respond_to?(:sentence) }
        frames.each do |path, line|
          found = conditions.find do |one|
            file, first = one.condition.source_location
            code = RubyVM::InstructionSequence.of(one.condition) if file == path
            code && line.between?(first, code.to_a[4][:code_location][2])
          end
          return found if found
        end
        nil
      end

      # The files that the check read. A method, so that the variable it starts has its type.
      def self.none_read = Set[]

      # The result of a check that read `file` while it ran, or else saw Integer or String change. What it found stays. No
      # claim is proved and no rule passes, since any of it may have been checked without what changed.
      def self.unanswered(result, file)
        why = disturbed(file)
        place = file.is_a?(Prover::TimeLimit::Late) ? file.failure.location : file
        gap = Prover::NoTranslation.new(reason: why.reason, next_step: why.next_step, location: place || "an unknown place", unsteady: true)
        step = Step.new(operation: nil, findings: [], gaps: [gap], paths: 0, questions: 0)
        claims = result.claims.map { |claim| Claim.new(on: claim.on, rule: claim.rule, steps: [*claim.steps, step]) }
        # No state is handed over either: part of the search may have been made without what changed.
        Result.new(claims:, search: result.search, levels: result.levels.unanswered(why), reached: Reached.new)
      end

      # One search and one proof of the modules.
      def self.attempt(modules, bounds, levels, z3, watch)
        reached = Reached.new
        search = Search.run(*modules, bounds:, watch:) { |system, steps| reached.add(system, steps) }
        reached.by(search)
        judged = case levels
                 when Search::Result then levels
                 when bounds then search
                 else Search.run(*modules, bounds: levels, watch:)
                 end
        new(modules, search, reached, z3, judged, watch:).run
      end

      # What of Ruby's own a check stands on: why no code can be followed, and what answers for Integer and String. A
      # module that was mixed in, and a method that was added or that one of them now has for itself, change no method
      # that is looked at, and what was walked before didn't stop at them.
      def self.stood_on = [Prover::Exploration.refusal, *types_stood_on]

      def self.types_stood_on
        [Integer, String].map do |type|
          owners = (type.instance_methods + type.private_instance_methods).to_h { |name| [name, type.instance_method(name).owner] }
          [type.ancestors, owners]
        end
      end
      private_class_method :attempt, :stopped_walk, :stopped_in, :none_read, :stood_on, :types_stood_on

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

      def initialize(modules, search, reached, solver, judged, watch: Unwatched)
        @watch = watch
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
        @listings = under(inside, Listing).select(&:aggregate)
        # escape: a module says what a name stands for in a private method, as its calls do.
        @exposed = modules.flat_map { |mod| mod.exposes.map { |name| mod.__send__(:_operation, name) } }
        @exposed_flows = under(@exposed, Flow)
      end

      def run
        @assumed = {}
        # The flows that the proof calls by itself: one search for all of them, which says what it left out (RFC 0023). With
        # the higher limit of the two searches, so that whatever it leaves out is over the limit of both. It is given the
        # operations too, which it never calls: a plain id gets one value for each kind of aggregate that they have.
        @plays = Search.new(under(@exposed, Operation), @exposed_flows, @search.bounds.with(inputs: [@search, @judged].map { |one| one.bounds.inputs }.max.to_i))
        @watch.proving(@aggregates.sum { |aggregate| writing(aggregate).sum { |o| about(aggregate).size + o.postconditions.size } })
        claims = @aggregates.flat_map do |aggregate|
          writing = writing(aggregate)
          about_state = about(aggregate).map { |rule| on_state(aggregate, rule, writing) }
          about_state + writing.flat_map { |o| o.postconditions.map { |rule| Claim.new(on: o, rule:, steps: [step(o, rule)]) } }
        end
        claims += @flows.flat_map { |flow| flow.postconditions.map { |rule| of_flow(flow, rule) } }
        @watch.leveling
        same = @judged.equal?(@search)
        @search = @search.played(@plays.left_out)
        @judged = same ? @search : @judged.played(@plays.left_out)
        levels, elsewhere = levels(claims)
        # No claim is proved where no rule reads proved (#236).
        claims = claims.map { |claim| elsewhere && claim.proved? ? claim.with(steps: [*claim.steps, unproved(elsewhere)]) : claim }
        Result.new(claims:, search: @search, levels:, reached: @reached)
      end

      private

      # A read changes nothing, so it can't break a rule.
      def writing(aggregate) = @operations.select { |operation| operation.aggregate == aggregate && operation.verb != :reads }

      # The rules about an aggregate's state.
      def about(aggregate) = [*aggregate.invariants, aggregate.machine].compact

      # Each rule's level, from the claims, the search's coverage, and what the prover shows checks nothing (#26), and why
      # no rule is proved when a walk stopped, or nil (Leveling#elsewhere).
      def levels(claims)
        flows = @flows.select { |flow| @exposed.include?(flow) }
        operations = @operations.select { |operation| @exposed.include?(operation) }
        vacuity = Vacuity.new(@solver)
        vacuous = @aggregates.flat_map do |aggregate|
          @solver.about(aggregate) { vacuity.contradictory(aggregate) + vacuity.true_invariants(aggregate) }
        end
        vacuous += @operations.flat_map do |operation|
          @solver.about(operation) { vacuity.never_passes(operation) + vacuity.true_postconditions(operation) }
        end
        leveling = Leveling.new(claims:, search: @judged, seeds: @search, aggregates: @aggregates, operations:, flows:, writing: @operations,
                                vacuity:, vacuous:, solver: @solver)
        made = leveling.levels
        # Last, so that nothing which these walks leave behind in the app's objects reaches a level.
        past = walk_for_files
        # A walk that was left at its limit takes proved away, as a stop in a rule's walk does.
        made = leveling.levels(past_limit(past)).with(unsteady: made.unsteady) if past
        [made, leveling.elsewhere]
      end

      def past_limit(subject)
        PinkyGap.new("Not proved: #{subject} has more than the #{Prover::Exploration::MAX_PATHS} paths that one walk " \
                     "follows. A file that the code would load on the paths left was never read, and could change what " \
                     "this rule rests on. This is a gap in Pinky, so the rule still passes: asking fewer questions of " \
                     "values there brings proved back.")
      end

      # A file that the app's code reads in a walk that no rule makes leaves no answer too (FileWalks). What has more
      # paths than one walk follows, or nil.
      def walk_for_files
        # No walk can be made: each rule's own walks have said why.
        return if Prover::Exploration.refusal

        walks = FileWalks.new(@solver)
        @solver.unnoted do
          @operations.select { |operation| unwalked?(operation) }.each { |operation| walks.operation(operation) }
          @listings.each { |listing| walks.listing(listing) }
          @flows.each { |flow| walks.flow(flow) }
        end
        walks.past
      end

      # Whether no rule's walk runs the operation: a read, one on an aggregate with no rules that has no postcondition, or
      # one whose states aren't known.
      def unwalked?(operation)
        return true if operation.verb == :reads || (about(operation.aggregate).empty? && operation.postconditions.empty?)

        operation.verb != :creates && !Proof.own_making(operation.aggregate).nil?
      end

      # An operation that no code has named yet, and that Ruby would load later, can break a rule too.
      def load_whole
        # escape: what is loaded already, so that the proof reads every module once. An empty list doesn't say what it will
        # hold.
        loaded = [] #: Array[Module]
        # Loading one module can define another.
        while (mod = ObjectSpace.each_object(Module).find { |one| one.is_a?(Pinky::BoundedContext) && !loaded.include?(one) })
          loaded << mod
          # escape: the proof finds the modules among all of Ruby's, by what they extend, which Steep doesn't follow.
          constants_of(_ = mod)
        end
      end

      # What is defined in a module. A constant may have been removed since, as a code reloader does.
      def constants_of(mod)
        # escape: the proof needs the private constants too, since an operation that no one can call may be a flow's part.
        # Only a private method of the module knows them.
        names = mod.__send__(:_inside) #: Array[Symbol]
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

      def unproved(gap) = Step.new(operation: nil, findings: [], gaps: [gap], paths: 0, questions: 0)

      def step(operation, rule)
        from = Unwatched.now
        judge(operation, rule).tap { |step| @watch.judged(operation, step.paths, Unwatched.now - from) }
      end

      def judge(operation, rule)
        gap = Proof.own_making(operation.aggregate) if operation.verb != :creates
        if gap
          # No walk of it was started, so what it would load was never followed either (#236).
          @solver.stopped(Prover::Path.new(unknowns: [], conditions: [], outcome: gap))
          return Step.new(operation:, findings: [violation(operation, rule)].compact.map { |found| searched(found) }, gaps: [gap], paths: 0, questions: 0)
        end

        cases = statuses(operation).map do |status|
          Induction.new(operation, rule, status, assumed: assumed(operation, status), reached: @reached,
                                                 exposed: @exposed.include?(operation), flows: @exposed_flows,
                                                 solver: @solver, search: @search, plays: @plays).judge
        end
        findings = cases.flat_map(&:findings).uniq(&:kind)
        found = violation(operation, rule)
        if found && findings.none? { |finding| finding.kind == :counterexample }
          findings.unshift(cases.all?(&:proved?) ? missed(operation, found) : searched(found))
        end
        Step.new(operation:, findings:, gaps: cases.flat_map(&:gaps).uniq, paths: cases.sum(&:paths), questions: cases.sum(&:questions))
      end

      # The machine enumerates what a status can be. Without a machine, or before a creation, there is one case: nil.
      def statuses(operation)
        operation.verb == :creates ? [nil] : operation.aggregate.machine&.statuses || [nil]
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
          input = finding.input and Plain.problem(operation, rule, finding.state, input)
        end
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
        Finding.new(kind: found.kind == :fault ? :fault : :counterexample, state:, input: last.values.except(id_name), run: found.run,
                    message: found.message)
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
require_relative "proof/file_walks"
require_relative "proof/tried_texts"
require_relative "proof/leveling"
