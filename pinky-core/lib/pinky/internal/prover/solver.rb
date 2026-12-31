# frozen_string_literal: true

require "timeout"

module Pinky
  module Internal
    module Prover
      # The conditions can all hold, for example with these values: a hash from each unknown's name to an Integer.
      Satisfiable = Data.define(:model)
      # No values make all the conditions hold.
      Unsatisfiable = Data.define

      # Asks Z3, an outside program that reads SMT-LIB2. One process answers many questions, each from a clean start.
      class Solver
        # Z3 counts its own work and gives up at this limit, so an answer doesn't depend on how busy the machine is.
        MAX_WORK = 5_000_000
        # In seconds, for one question. Only for a Z3 that stops responding. IO#timeout would do, but it can crash
        # Ruby 3.3 ("[BUG] rb_sys_fail_path_in").
        TIMEOUT = 120
        AGAIN = "run the check again when the machine is less busy"
        # Replaces what an equality defines before solving. In the prototype, two questions about a refund went from
        # unfinished after 20 seconds to settled at once (docs/design/proofs.md, "A deterministic limit").
        CHECK = "(check-sat-using (then simplify solve-eqs smt))"
        OUT_OF_WORK = /canceled|resource limit/
        private_constant :CHECK, :OUT_OF_WORK

        # The first failure that another run may not have, or nil: Z3's clock ran out, or a clock or another thread stopped a
        # walk. Z3's limit of work isn't one, nor that it gives up: it does so on the same questions on every machine.
        attr_reader :unsteady

        # The paths that stopped a walk, each with what the walk was about (`about`), or nil for a step of the induction
        # (#236).
        attr_reader :stops

        def self.open(command: "z3", max_work: MAX_WORK, timeout: TIMEOUT)
          solver = new(command:, max_work:, timeout:)
          begin
            yield solver
          ensure
            solver.close
          end
        end

        def initialize(command: "z3", max_work: MAX_WORK, timeout: TIMEOUT)
          @command = command
          @max_work = max_work
          @timeout = timeout
          @unsteady = nil
          @about = nil
          @unnoted = false
          @stops = []
        end

        # Notes that the walks of the block are about this operation or aggregate, and no step of the induction: they look
        # for what checks nothing.
        def about(subject)
          @about = subject
          yield
        ensure
          @about = nil
        end

        # The first failure that another run may not have, from a walk in a child process (TimeLimit).
        def noting(unsteady) = @unsteady ||= unsteady

        # A walk that stopped, or one that was never started. What comes after wasn't followed (#236).
        def stopped(path) = (@stops << [@about, path] unless @unnoted)

        # Notes no stop in the block: for a look that a clock may cut short (Vacuity#keeps_a_rule?). Which walks it makes, and
        # how far each gets, depends on how busy the machine is, so a level that rested on them would change with it (#236).
        def unnoted
          @unnoted = true
          yield
        ensure
          @unnoted = false
        end

        # The paths of Exploration, whose questions are for this solver. What stops a walk is noted here, since many who ask
        # only want a yes or a no. `limits` are conditions that every value keeps and that the code wasn't made to ask: they
        # are noted with a path that stops, and the walk doesn't take them. With `looked`, the caller has just asked
        # Exploration.refusal for these walks, and was refused nothing.
        def paths(*unknowns, limits: [], looked: false, &code)
          Exploration.paths(*unknowns, looked:, &code).each do |path|
            outcome = path.outcome
            # In a look for what checks nothing, an error after an unknown value was put into words hides the rest as a
            # stop does. The induction notes its own once Z3 has said that some values take the path (#236).
            outcome = outcome.written if outcome.is_a?(Raised) && @about
            next unless outcome.is_a?(NoTranslation)

            @unsteady ||= outcome if outcome.unsteady
            # Whether any values take it is asked later: a walk may be inside a time limit, and a question to Z3 mustn't be.
            stopped(path.with(outcome:, conditions: limits + path.conditions))
          end
        end

        # Can all the conditions hold at once? Satisfiable, Unsatisfiable or Unsettled.
        def ask(conditions, unknowns)
          answered = false
          begin
            answer = Timeout.timeout(@timeout) { answer_to(conditions, unknowns) }
            answered = true
            answer
          rescue Timeout::Error
            late = Unsettled.new(reason: "Z3 took more than #{@timeout} seconds", next_step: AGAIN)
            @unsteady ||= late
            late
          ensure
            # What Z3 still has to say must never be read as the answer to the next question.
            close unless answered
          end
        end

        def close
          z3 = @z3 or return

          pid = z3.pid
          Process.kill(:KILL, pid) if pid
          z3.close
          @z3 = nil
        end

        private

        def answer_to(conditions, unknowns)
          case answer = put(question(conditions, unknowns))
          when "sat" then Satisfiable.new(unknowns.to_h { |name| [name, value_of(name)] })
          when "unsat" then Unsatisfiable.new
          when "unknown" then Unsettled.new(why_unknown)
          else raise SolverFault, answer
          end
        end

        def question(conditions, unknowns)
          [
            "(reset)",
            "(set-option :rlimit #{@max_work})",
            *unknowns.map { |name| "(declare-const #{Term::Unknown.new(name).to_smt} Int)" },
            *conditions.map { |condition| "(assert #{condition.to_smt})" },
            CHECK
          ].join("\n")
        end

        def why_unknown
          reason = put("(get-info :reason-unknown)")
          reason.match?(OUT_OF_WORK) ? "Z3 reached its limit of #{@max_work} units of work" : "Z3 answered #{reason}"
        end

        def value_of(name)
          case answer = put("(eval #{Term::Unknown.new(name).to_smt} :completion true)")
          when /\A\d+\z/ then Integer(answer, 10)
          when /\A\(- (\d+)\)\z/ then Integer("-#{$1}", 10)
          else raise SolverFault, answer
          end
        end

        def put(text)
          z3.puts(text)
          z3.gets&.chomp or raise SolverFault, "it stopped"
        rescue Errno::EPIPE
          raise SolverFault, "it stopped"
        end

        # A child process (TimeLimit) has a Z3 of its own: one that writes to the parent's would mix up its answers.
        def z3
          @z3 = nil unless @pid == Process.pid
          @pid = Process.pid
          @z3 ||= IO.popen([@command, "-in", "-smt2"], "r+", err: %i[child out]).tap { |io| io.sync = true }
        rescue Errno::ENOENT
          raise SolverMissing, @command
        end
      end
    end
  end
end
