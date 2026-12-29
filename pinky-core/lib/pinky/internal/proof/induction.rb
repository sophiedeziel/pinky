# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # One step of the induction: one operation, from any state in one status, against one rule.
      #
      # Each rule has a walk of its own. So one that the prover can't follow takes no other down with it, and a step that
      # breaks two rules is found for both.
      class Induction
        # How many states are compared in one question.
        BATCH = 500

        def initialize(operation, rule, status, assumed:, reached:, exposed:, flows:, solver:, search:)
          @operation = operation
          @rule = rule
          @status = status
          @assumed = assumed
          @reached = reached
          @exposed = exposed
          @flows = flows
          @solver = solver
          @search = search
          @bounds = search.bounds
          @state = Unknowns.new("state", creates? ? [] : operation.aggregate.fields)
          @input = Unknowns.new("input", operation.input.fields)
          @questions = 0
        end

        def judge
          paths = @solver.paths(*@state.names, *@input.names) do |*integers|
            Ending.watched { Current.judging { step(integers) } }
          end
          found = paths.filter_map { |path| conclude(path) }
          findings = found.filter_map { |one| one if one.is_a?(Finding) }
          gaps = found.filter_map { |one| one unless one.is_a?(Finding) }
          Step.new(operation: @operation, findings: findings.sort_by { |f| f.run ? f.run.size : Float::INFINITY }.uniq { |f| [f.kind, f.field] },
                   gaps: gaps.uniq, paths: paths.size, questions: @questions, seconds: 0.0)
        end

        private

        def creates? = @operation.verb == :creates

        # Whether the step keeps the rule. A state or an input that can't exist breaks nothing.
        def step(integers)
          unless creates?
            fields = @state.symbolic(integers.first(@state.names.size)) or return true
            before = Proof.state(@operation.aggregate, fields, @status)
            return true unless @assumed.allow?(before)
          end

          values = @input.symbolic(integers.drop(@state.names.size)) or return true
          outcome = Transition.new(@operation).judge(before, @operation.input.new(**values), only: @rule)
          # A step that the machine stops goes no further, so it breaks the machine and no other rule.
          !(outcome.is_a?(Transition::Broken) && outcome.rule.equal?(@rule))
        end

        # What one path shows: a finding, the reason why the prover can't say, or nil when nothing goes wrong on it.
        def conclude(path)
          outcome = path.outcome
          return if outcome.is_a?(Prover::Returned) && true.equal?(outcome.value)

          answer = ask(path)
          return if answer.is_a?(Prover::Unsatisfiable)
          return outcome if outcome.is_a?(Prover::NoTranslation)
          return answer if answer.is_a?(Prover::Unsettled)

          counterexample(path) || unconfirmed(path)
        end

        # The field that the state after passes its limit for on this path, or nil. Only when the walk followed the code
        # exactly: once an unknown value was put into words, the code went on with something else, so the path may not pass
        # the limit for real values, or not for all of them. What it shows then stays with the rule.
        def past_limit(path)
          outcome = path.outcome
          return unless outcome.is_a?(Prover::Raised)

          note = PastLimit.in(outcome.error) or return
          followed = note.followed
          followed = !outcome.written if followed.nil?
          note.field if followed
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
        def through_a_flow(path)
          return if calling_flows.empty?

          answer = ask(path, *short)
          return unless answer.is_a?(Prover::Satisfiable)

          found = @input.plain(answer.model, [], path.conditions)
          flow_runs(found).take(@bounds.states).each do |part, run|
            finding = play_flow(part, run, found) and return finding
          end
          nil
        end

        # Each run that ends with a flow given what Z3 found, with the part it is for. An id that Z3 found names nothing,
        # so the ids are those of the run.
        def flow_runs(found)
          search = Search.new([], @flows, @bounds)
          @reached.systems.lazy.flat_map do |steps, system|
            calling_flows.flat_map do |flow|
              calls = search.flow_calls(flow, system)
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
        # the message is what the replay raised.
        def play_flow(part, run, found)
          values = run.steps.fetch(-1).values
          raised = unraised
          return unless goes_wrong?(run) { |error| raised = error } && raised

          # What an earlier part answers isn't the flow's to give, so what Z3 found stands for it here.
          input = found.to_h { |name, value| [name, values.fetch(part.ours(name), value)] }
          message = if raised.is_a?(Transition::BrokenRule)
                      raised.message if raised.by == @operation && raised.rule.equal?(@rule)
                    else
                      expected = Plain.raised(@operation, @rule, input)
                      Plain.error(@operation, raised) if expected && Plain.same?(expected, raised)
                    end
          # It stays the rule's, whatever was raised: the values that ran aren't all those of this path, since an earlier part
          # answers some, so the run says nothing sure of a limit that would take it from the rule.
          Finding.new(kind: :counterexample, state: nil, input: values, run:, message:) if message
        end

        # What a step raised, before its run is played: nothing yet. A method, so that the variable it starts has its type.
        def unraised = nil

        # The exposed flows that have the operation as a part.
        def calling_flows = @flows.select { |flow| flow.parts.any? { |part| part.operation == @operation } }

        # When the search accepted no run of any flow that has the creation, the bounds may be too short for one. It names
        # the flow that needs the fewest steps.
        def too_short
          return if @exposed || calling_flows.empty? || calling_flows.any? { |flow| @search.accepted.include?(flow) }

          flow = calling_flows.min_by { |one| steps_needed(one) } or return
          needed = steps_needed(flow)
          bound = @search.exhausted ? :steps : :states
          least = " It needs at least #{needed} steps." if needed > @bounds.steps
          "#{flow} has it as a part, but the search accepted no run of it within #{@bounds.public_send(bound)} #{bound}.#{least}\n" \
            "Next: #{@bounds.next_step("to find a run, raise #{bound}: in pinky.yml.")} If a part refuses all that the search gives, this won't help."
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

        # The field that this step takes past its limit, when the path says so and plain Ruby agrees with these values. A
        # finding is moved away from the rule only then.
        def passed(path, before, input)
          field = past_limit(path) or return
          field if Plain.past_limit(@operation, before, input)&.first == field
        end

        # A counterexample of this operation alone, told as one past a limit when the path, and the run played as plain
        # Ruby, both end at that field's limit.
        def told(path, finding, input, raised)
          field = passed(path, finding.state, input)
          return finding unless field && raised && PastLimit.in(raised)&.field == field

          message = Words.past_limit(@operation, finding.message, field, finding.state, input)
          finding.with(kind: :past_limit, field:, message:)
        end

        def play(path, model, place)
          input = @input.plain(model, place.ids, path.conditions)
          problem = Plain.problem(@operation, @rule, place.state, input)
          return disagreement(path, model, place.state, input) unless problem

          values = place.id ? { @operation.id_name => place.id, **input } : input
          run = Run.new(steps: [*place.steps, Run::Step.new(kind: :call, operation: @operation, values:)])
          raised = unraised
          return fault(place.state, input, run) unless goes_wrong?(run) { |error| raised = error }

          told(path, Finding.new(kind: :counterexample, state: place.state, input:, run:, message: problem), input, raised)
        end

        # Whether the whole run goes as it should until its last step, and then goes wrong, through the calls an app makes.
        # The block, if any, is given what was raised.
        def goes_wrong?(run, &raised)
          outcomes = run.replay(&raised)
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
          excluded = @assumed.excluded(before) if before
          return excluded if excluded
          return unmade(path, answer.model) || fault(before, input, nil) if before && !@assumed.really_allow?(before)

          problem = Plain.problem(@operation, @rule, before, input) or return disagreement(path, answer.model, before, input)
          field = passed(path, before, input)
          message = unconfirmed_message(problem, field, before, input)
          Finding.new(kind: field ? :past_limit : :unconfirmed, state: before, input:, run: nil, message:, field:)
        end

        def unconfirmed_message(problem, field, before, input)
          advice = Words.past_limit_next(field, problem) if field
          problem = field ? Words.past_limit_problem(@operation, problem, field) : problem.split("\nNext: ").first
          return unconfirmed_creation(problem, advice, input) unless before

          words = Words.new(before, input)
          <<~TEXT.chomp
            #{problem}
            This happens from #{words.state} with #{words.input}. #{why_unconfirmed}
            #{next_steps(advice).join("\n")}
          TEXT
        end

        # More steps show the run only when the search tries every input on the way.
        # The two ways out of a state that no run reached. A limit's guard comes first: the number only has to get there.
        def next_steps(advice)
          missing = "add the invariant that is missing: one that this state breaks"
          further = further_to_see if @exposed
          return ["Next: if no run can lead there, #{missing}.", "Next: if a run can, correct the operation or its guards#{further}."] unless advice

          ["Next: #{advice}#{further}.", "Next: if no run can lead there, add an invariant that this state breaks instead."]
        end

        def further_to_see
          ", or search further than #{@bounds.steps} steps to see that run. The search may try no input that leads there, " \
            "and then no number of steps shows it#{": values: field_limits_and_samples for this module in pinky.yml tries more" if @bounds.field_limits?}"
        end

        # Nothing exists before a creation, so no invariant can be missing. A module that exposes it has a counterexample.
        def unconfirmed_creation(problem, advice, input)
          [
            problem,
            "This happens when it creates with #{Words.new(nil, input).input}. #{why_unconfirmed}",
            too_short,
            "Next: #{advice || "correct its decide or evolve, or refuse this input with a guard"}. " \
            "It is judged by itself, whatever a flow gives it."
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
