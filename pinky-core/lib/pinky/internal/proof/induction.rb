# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # One step of the induction: one operation, from any state in one status, against one rule.
      #
      # Each rule has a walk of its own. So one that the prover can't follow stops no other walk, and a step that breaks two
      # rules is found for both. The other rules then read searched at most (Leveling#elsewhere).
      class Induction
        # The file of Pinky's where `machine` makes a status reader. `machine` isn't asked where it was written: an app
        # that wraps it before the prover loads would name its own file, and its reader would count as Pinky's.
        MADE_IN = File.expand_path("../../aggregate.rb", __dir__.to_s)
        private_constant :MADE_IN

        # How many states are compared in one question.
        BATCH = 500

        # How many runs one step tries after a run in which something else in the flow raised the error, all its paths together
        # (#169). A number of runs and not of seconds, so that every machine shows the same one. In storefront's largest search
        # 1,000 take about 0.3 s, and one error is looked for again for each of 20 rules. All 200,000 took 76 s for one rule.
        FURTHER = 1_000

        # How many inputs a flow's runs are played with, when an earlier part refuses the first ones (#196).
        AGAIN = 3

        # What the check does when the app's code runs too long in a call on the clock (CallClock).
        PLAYING = "when the proof played again values that Z3 found"

        def initialize(operation, rule, status, assumed:, reached:, exposed:, flows:, solver:, search:, plays:)
          @operation = operation
          @rule = rule
          @status = status
          @assumed = assumed
          @reached = reached
          @exposed = exposed
          @flows = flows
          @solver = solver
          @search = search
          @plays = plays
          @bounds = search.bounds
          @state = Unknowns.new("state", creates? ? [] : operation.aggregate.fields)
          @input = Unknowns.new("input", operation.input.fields)
          @questions = 0
          @elsewhere = nothing_elsewhere
          @further = FURTHER
        end

        def judge
          paths = @solver.paths(*@state.names, *@input.names) do |*integers|
            Ending.watched { Current.judging { step(integers) } }
          end
          # The walks are over, so the clock's thread runs during none of them. Each call with what Z3 found is on it (#492).
          found = CallClock.open(PLAYING) do |clock|
            @clock = clock
            paths.filter_map { |path| conclude(path) }
          end
          findings = found.filter_map { |one| one if one.is_a?(Finding) }
          gaps = found.filter_map { |one| one unless one.is_a?(Finding) }
          # One of each kind: one with a run, that this operation raised itself, comes first, and then the shortest run.
          findings = findings.sort_by { |f| [f.run ? 0 : 1, @elsewhere.include?(f) ? 1 : 0, f.run&.size.to_i] }.uniq(&:kind)
          Step.new(operation: @operation, findings:,
                   gaps: gaps.uniq, paths: paths.size, questions: @questions)
        end

        private

        def creates? = @operation.verb == :creates

        # Whether the step keeps the rule. A state or an input that can't exist breaks nothing.
        def step(integers)
          unless creates?
            fields = @state.symbolic(integers.first(@state.names.size)) or return true
            before = Proof.state(@operation.aggregate, fields, @status)
            # A call that the status guard refuses reaches no other guard and no `decide`, so no rule can break, whatever
            # the invariants say of the state: they aren't asked, which is most of what a walk costs (#125). The guard
            # itself is asked, as production asks it. It is asked first only for the reader that Pinky wrote: one of the
            # app's own may raise on a state that the invariants exclude, or answer by what an invariant did before it, so
            # there the invariants come first, as when production stores a state and then judges a call.
            return true if own_reader? && Transition.new(@operation).refuses?(before)
            return true unless @assumed.allow?(before)
          end

          values = @input.symbolic(integers.drop(@state.names.size)) or return true
          outcome = Transition.new(@operation).judge(before, @operation.input.new(**values), only: @rule)
          # A step that the machine stops goes no further, so it breaks the machine and no other rule.
          !(outcome.is_a?(Transition::Broken) && outcome.rule.equal?(@rule))
        end

        # Whether a state's status is read by the reader that `machine` made, which only gives what the machine wrote: one
        # made in Pinky's file, so not one that the app defines, prepends or makes with an
        # `attr_reader` of its own, and reached by Ruby's own `public_send`, as Machine#status_of reaches it. A mistake here
        # only picks which question comes first.
        def own_reader?
          aggregate = @operation.aggregate
          machine = aggregate.machine or return false

          aggregate.public_method_defined?(machine.name) && aggregate.instance_method(:public_send).owner == Kernel &&
            aggregate.instance_method(machine.name).source_location&.first == MADE_IN
        end

        # What one path shows: a finding, the reason why the prover can't say, or nil when nothing goes wrong on it.
        def conclude(path)
          outcome = path.outcome
          return if outcome.is_a?(Prover::Returned) && true.equal?(outcome.value)

          answer = ask(path)
          return if answer.is_a?(Prover::Unsatisfiable)

          # An error after an unknown value was put into words: what would come after was never followed, whatever
          # finding this path gives (#236).
          @solver.stopped(path.with(outcome: outcome.written)) if outcome.is_a?(Prover::Raised) && outcome.written
          return outcome if outcome.is_a?(Prover::NoTranslation)
          return answer if answer.is_a?(Prover::Unsettled)

          counterexample(path) || unconfirmed(path)
        end

        def ask(path, *more)
          @questions += 1
          @solver.ask(path.conditions + more, path.unknowns)
        end

        # The step from a state that the search reached, if one goes wrong on this path. Its input may be one that the
        # search doesn't try.
        def counterexample(path)
          return through_a_flow(path) if creates? && !@exposed
          return unless @exposed
          return from_nothing(path) if creates?

          @reached.of(@operation.aggregate, @status).chunk_while { |a, b| a.steps.size == b.steps.size }.each do |places|
            places.each_slice(BATCH) do |batch|
              same = batch.filter_map { |place| place.state&.then { |state| @state.same_as(state, place.ids) } }
              answer = ask(path, *short, Prover::Term.apply(:or, *same))
              next unless answer.is_a?(Prover::Satisfiable)

              # The model has the integers of one of these states.
              place = batch.find { |one| one.state && @state.in?(answer.model, one.state, one.ids) }
              return play(path, answer.model, place) if place
            end
          end
          nil
        end

        def from_nothing(path)
          answer = ask(path, *short)
          play(path, answer.model, Reached::Place.new(id: nil, state: nil, ids: [], steps: [])) if answer.is_a?(Prover::Satisfiable)
        end

        # A creation that isn't exposed can only be run through an exposed flow that has it as a part. The part is given
        # what Z3 found, and the flow's other inputs are those that the search gives, in each state that it reached, the
        # shortest runs first: an earlier part may need something to exist. No more runs are tried than the search may
        # explore states.
        #
        # Another part, or a rule of the flow, may raise the same error in the operation's place (#169). Then a run in which the
        # operation raises it is looked for further, in at most FURTHER runs. Without one, the first run stays the finding,
        # since it does go wrong, and says where, and whether a run was left untried.
        #
        # A part before the operation may refuse what was made for it, where another text would get through (#196). So
        # when no run goes wrong, Z3 is asked again without every text of that input at once, AGAIN times at most. A run
        # may need one text kept and another one changed (#437). So then, for each text in turn, Z3 is asked again
        # without that text alone, starting from the first input, AGAIN times at most too.
        def through_a_flow(path)
          return if calling_flows.empty?

          # escape: Steep takes a variable that starts with nil, and is set in a block, for nil.
          first = nil #: values?
          finding = again(path, []) do |found|
            first ||= found
            @input.other_texts(found).values
          end
          return finding if finding || first.nil?

          texts = @input.other_texts(first)
          return if texts.size < 2

          texts.each do |name, without|
            one = again(path, [without]) { |found| [@input.other_texts(found).fetch(name)] }
            return one if one
          end
          nil
        end

        # A finding of the flows with an input that Z3 finds without `others`, or nil. When no run goes wrong, the block
        # says what the next input leaves out too.
        def again(path, others)
          AGAIN.times do
            answer = ask(path, *short, *others)
            return unless answer.is_a?(Prover::Satisfiable)

            found = @input.plain(answer.model, [], path.conditions + others)
            finding = flow_finding(found)
            return finding if finding

            more = yield(found)
            return if more.empty?

            others += more
          end
          nil
        end

        # What the runs of the flows show with this input for the operation, or nil when none of them goes wrong.
        def flow_finding(found)
          # escape: Steep takes a variable that starts with nil, and is set in a block, for nil.
          first = nil #: Finding?
          flow_runs(found).take(@bounds.states).each do |part, run|
            if first
              break first = first.with(message: Run.with_line(first.message, untried)) if @further.zero?

              @further -= 1
            end
            finding, elsewhere = play_flow(part, run, found)
            return finding if finding && !elsewhere

            first ||= finding
          end
          @elsewhere << first if first
          first
        end

        # Each run that ends with a flow given what Z3 found, with the part it is for. An id that Z3 found names nothing,
        # so the ids are those of the run.
        #
        # It is lazy, and `plays` notes what is left out of each call when the runs of its state are asked for. When no run
        # goes wrong, that is what every state left out. When one does, the states after it are never asked for: the run is
        # the finding, and what is noted by then was left out too. The same when the most runs are reached, which nothing says.
        def flow_runs(found)
          @reached.systems.lazy.flat_map do |steps, system|
            calling_flows.flat_map do |flow|
              calls = @plays.flow_calls(flow, system)
              flow.parts.select { |part| part.operation == @operation }.flat_map do |part|
                given = found.reject { |_, value| value.is_a?(Id) }.transform_keys { |name| part.ours(name) }
                runs = calls.map { |call| call.merge(given.slice(*call.keys)) }.uniq.map do |values|
                  Run.new(steps: [*steps, Run::Step.new(kind: :call, operation: flow, values:)])
                end
                runs.map { |run| [part, run] }
              end
            end
          end
        end

        # A counterexample when the run, played as plain Ruby, goes wrong at its last step in the way judged here: that step
        # breaks this rule first, or fails with the error that this rule's step raises. What Z3 found only chose the run, so
        # the message is what the replay raised. With it, whether something else in the flow raised that error.
        def play_flow(part, run, found)
          last = run.steps.fetch(-1)
          values = last.values
          raised = unraised
          playing = nothing_playing
          return unless goes_wrong?(run) { |error, at| raised, playing = error, at } && raised

          if raised.is_a?(Transition::BrokenRule)
            message = raised.message if raised.by == @operation && raised.rule.equal?(@rule)
          else
            # What an earlier part answers isn't the flow's to give, so what Z3 found stands for it here.
            input = found.to_h { |name, value| [name, values.fetch(part.ours(name), value)] }
            expected = @clock.timed("when #{@operation} creates with #{Words.new(nil, input).input}") { Plain.raised(@operation, @rule, input) }
            if expected && Plain.same?(expected, raised)
              # escape: only a flow is played here, and a step may be an operation's too.
              where = raised_elsewhere(_ = last.operation, playing, input)
              message = where ? Run.with_line(Plain.error(last.operation, raised), where) : Plain.error(@operation, raised)
            end
          end
          [Finding.new(kind: :counterexample, state: nil, input: values, run:, message:), !where.nil?] if message
        end

        # Where in the flow the error was raised, when that isn't in this operation, or nil when it is.
        def raised_elsewhere(flow, playing, input)
          where = FlowRun.place(flow, playing)
          if playing.is_a?(Integer)
            return if flow.parts.fetch(playing).operation == @operation

            ran = flow.parts.take(playing).any? { |one| one.operation == @operation }
            where = "#{where}, #{ran ? "after" : "before"} #{@operation} ran"
          end
          "It was raised #{where}. #{@operation} raises the same error when it creates with #{Words.new(nil, input).input}."
        end

        def untried
          "Not every run was tried: Pinky looks through #{Levels.grouped(FURTHER)} more at most, for one in which #{@operation} raises it itself."
        end

        # What a step raised, before its run is played: nothing yet. A method, so that the variable it starts has its type.
        def unraised = nil
        # The same for what of a flow was running then, and for the findings that something else in a flow raised.
        def nothing_playing = nil
        def nothing_elsewhere = []

        # The exposed flows that have the operation as a part.
        def calling_flows = @flows.select { |flow| flow.parts.any? { |part| part.operation == @operation } }

        # When the search accepted no run of any flow that has the creation, the bounds may be too short for one. It names
        # the flow that needs the fewest steps.
        def too_short
          return if @exposed || calling_flows.empty? || calling_flows.any? { |flow| @search.accepted.include?(flow) }

          flow = calling_flows.min_by { |one| steps_needed(one) } or return
          needed = steps_needed(flow)
          bound = @search.stopped? ? :states : :steps
          least = " It needs at least #{needed} steps." if needed > @bounds.steps
          # Whether a guard waits for a longer run or for a value that no run gives can't be told from here. So a bound comes
          # before `values:` only where it is known to be short.
          short = @search.stopped? || !least.nil?
          raised = "to find a run, raise #{bound}: in pinky.yml."
          inputs = raise_inputs([flow])
          raised = "#{inputs} If that doesn't help, #{raised}" if inputs
          "#{flow} has it as a part, but the search accepted no run of it within #{@bounds.public_send(bound)} #{bound}.#{least}\n" \
            "Next: #{@bounds.next_step(raised, bound: short || !inputs.nil?)} If a part refuses all that the search gives, this won't help."
        end

        # The fewest steps of a run in which `flow` gets to the creation: one for the flow, after those that create the
        # kinds of aggregate that the parts before the creation need. One call creates at most as many as the flow that
        # creates the most.
        def steps_needed(flow)
          before = flow.parts.take_while { |part| part.operation != @operation }
          made, using = before.partition { |part| part.operation.verb == :creates }
          needed = using.reject { |part| made.any? { |one| one.id_name == part.id_name } }.map { |part| part.operation.aggregate }.uniq
          per_call = @flows.map { |one| one.parts.count { |part| part.operation.verb == :creates } }.push(1).max.to_i
          needed.size.fdiv(per_call).ceil + 1
        end

        def short = @state.short + @input.short

        def play(path, model, place)
          input = @input.plain(model, place.ids, path.conditions)
          values = place.id ? { @operation.id_name => place.id, **input } : input
          run = Run.new(steps: [*place.steps, Run::Step.new(kind: :call, operation: @operation, values:)])
          problem = @clock.timed(run.steps) { Plain.problem(@operation, @rule, place.state, input) }
          return disagreement(path, model, place.state, input) unless problem

          return fault(place.state, input, run) unless goes_wrong?(run)

          Finding.new(kind: :counterexample, state: place.state, input:, run:, message: problem)
        end

        # Whether the whole run goes as it should until its last step, and then goes wrong, through the calls an app makes.
        # The block, if any, is given what was raised.
        def goes_wrong?(run, &raised)
          outcomes = @clock.timed(run.steps) { run.replay(&raised) }
          last = outcomes.fetch(-1)
          outcomes[...-1].to_a.all? { |outcome| outcome.verdict == :accepted } && %i[violation error].include?(last.verdict)
        end

        def unconfirmed(path)
          answer = ask(path, *short)
          unless answer.is_a?(Prover::Satisfiable)
            return Prover::Unsettled.new("it goes wrong only with a text of more than #{Unknowns::LONGEST} characters, too long to play again")
          end

          before = Proof.state(@operation.aggregate, @state.plain(answer.model, [], path.conditions), @status) unless creates?
          input = @input.plain(answer.model, [], path.conditions)
          words = Words.new(before, input)
          given = before ? "from #{words.state} with #{words.input}" : "with #{words.input}"
          excluded = @clock.timed(given) { @assumed.excluded(before) } if before
          return excluded if excluded
          return unmade(path, answer.model) || fault(before, input, nil) if before && !@clock.timed(given) { @assumed.really_allow?(before) }

          problem = @clock.timed(given) { Plain.problem(@operation, @rule, before, input) } or return disagreement(path, answer.model, before, input)
          Finding.new(kind: :unconfirmed, state: before, input:, run: nil, message: unconfirmed_message(problem, before, input))
        end

        def unconfirmed_message(problem, before, input)
          return unconfirmed_creation(problem, input) unless before

          words = Words.new(before, input)
          <<~TEXT.chomp
            #{problem.split("\nNext: ").first}
            This happens from #{words.state} with #{words.input}. #{why_unconfirmed}
            Next: if no run can lead there, add the invariant that is missing: one that this state breaks.
            Next: if a run can, correct the operation or its guards#{@exposed ? further_to_see : values_to_see}.
          TEXT
        end

        # More steps show the run only when the search tries every input on the way.
        def further_to_see
          ", or search further than #{@bounds.steps} steps to see that run. The search may try no input that leads there, " \
            "and then no number of steps shows it#{more_to_try&.then { |more| ": #{more}" }}"
        end

        # What to do when a left-out input may be what hides the run, or nil: one that the search left out, or, of a creation,
        # one that this left out when it called the flows itself.
        def raise_inputs(calls)
          search = creates? ? @search.played(@plays.left_out.slice(*calling_flows)) : @search
          search.raise_inputs(calls, among: search.left_out)
        end

        # What gives the search other inputs, or nil when no setting does: those that were left out (RFC 0023), and the values
        # that field limits leave out (RFC 0017, "A finding names `values:`").
        def more_to_try
          inputs = raise_inputs(creates? ? calling_flows : [])&.delete_suffix(".")
          values = "values: field_limits_and_samples for this module in pinky.yml tries more" if @bounds.field_limits?
          [inputs, values].compact.join(", and ") if inputs || values
        end

        # Of an operation that only a flow calls. How many steps show the run isn't known, but an input that the search doesn't
        # try may be what is missing.
        def values_to_see = more_to_try&.then { |more| ". The search may give a flow no input that leads there: #{more}" }

        # Nothing exists before a creation, so no invariant can be missing. A module that exposes it has a counterexample.
        def unconfirmed_creation(problem, input)
          short = too_short
          # A flow ran, but the input that shows this may be among those left out (RFC 0023).
          left_out = values_to_see if short.nil? && calling_flows.any? && raise_inputs(calling_flows)
          [
            problem.split("\nNext: ").first,
            "This happens when it creates with #{Words.new(nil, input).input}. #{why_unconfirmed}",
            short,
            "Next: correct its decide or evolve, or refuse this input with a guard. It is judged by itself, whatever a flow gives it#{left_out}."
          ].compact.join("\n")
        end

        def why_unconfirmed
          return "The search didn't reach that state, so it may be impossible." if @exposed

          "#{@operation} isn't exposed, so the search only calls it inside a flow."
        end

        # Plain Ruby doesn't go wrong where the prover did. When a value was lost in words on the way, that may be why.
        def disagreement(path, model, before, input)
          outcome = path.outcome
          (outcome.written if outcome.is_a?(Prover::Raised)) || unmade(path, model) || fault(before, input, nil)
        end

        # Why plain Ruby can't be asked about what the solver found, when a text of it couldn't be made, or nil.
        def unmade(path, model)
          return unless [@state, @input].any? { |unknowns| unknowns.unmade?(model, path.conditions) }

          Prover::NoTranslation.new(
            reason: "it compares a text with so many known ones that the prover can't make another one to play this path with, " \
                    "and there may be none",
            next_step: "compare the text with fewer known ones, or ask only whether it is blank",
            location: @operation.to_s
          )
        end

        def fault(state, input, run)
          words = Words.new(state, input)
          Finding.new(kind: :fault, state:, input:, run:,
                      message: "Pinky's prover says that #{@operation} goes wrong from #{words.state} with #{words.input}, but playing " \
                               "it again as plain Ruby shows nothing wrong.\n" \
                               "Next: check that the code gives the same answer each time. If it does, report this to Pinky: it is a bug in Pinky.")
        end
      end
    end
  end
end
