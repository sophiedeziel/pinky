# Logs every question Pinky's prover sends Z3: what it was about, the answer, the time, the SMT-LIB text, and for each
# assertion the app's file and line where the walk asked it. Loaded with RUBYOPT=-r; writes JSON lines to $Z3LOG.
require "json"
module LogZ3
  OUT = ENV.fetch("Z3LOG")
  WHERE = Hash.new { |h, k| h[k] = [] }

  module Ask
    def ask(conditions, unknowns)
      text = send(:question, conditions, unknowns)
      where = conditions.map do |c|
        base = c.is_a?(Pinky::Internal::Prover::Term::Application) && c.function == :not ? c.arguments.first : c
        WHERE.fetch(base, []).join(", ")
      end
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      answer = super
      dt = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t
      ctx = Thread.current[:logz3] || {}
      kind = caller_locations.map(&:path).find { |p| p =~ %r{proof/(induction|vacuity|leveling|ending|samples|file_walks)} }&.then { File.basename(_1, ".rb") }
      File.open(OUT, "a") do |f|
        f.puts JSON.generate(ctx.merge(kind:, pid: Process.pid, answer: answer.class.name.split("::").last,
                                       seconds: dt.round(4), smt: text, where:))
      end
      answer
    end
  end

  module Paths
    def paths(*unknowns, **kw, &code)
      list = super
      if Thread.current[:logz3]
        rows = list.map do |path|
          out = path.outcome
          { outcome: out.class.name.split("::").last, value: (out.respond_to?(:value) ? out.value.inspect[0, 60] : (out.respond_to?(:reason) ? out.reason : out.error.class.name rescue out.to_s)),
            conditions: path.conditions.map(&:to_smt) }
        end
        File.open(OUT, "a") { |f| f.puts JSON.generate(Thread.current[:logz3].merge(kind: "paths", paths: rows)) }
      end
      list
    end
  end

  module Judge
    def judge
      rule = @rule.respond_to?(:sentence) ? @rule.sentence : "the machine #{@rule.name rescue @rule.class}"
      Thread.current[:logz3] = { operation: @operation.name, rule:, status: @status.to_s }
      step = super
      File.open(OUT, "a") { |f| f.puts JSON.generate(Thread.current[:logz3].merge(kind: "step", paths: step.paths, questions: step.questions)) }
      step
    ensure
      Thread.current[:logz3] = nil
    end
  end

  module LogWalk
    def yes?(condition)
      own = Pinky::Internal::Prover::Walk.const_get(:OWN_FRAMES) + [__FILE__]
      frame = caller_locations.find { |l| own.none? { |o| l.path.to_s.start_with?(o) } }
      loc = frame ? "#{File.basename(File.dirname(frame.path))}/#{File.basename(frame.path)}:#{frame.lineno}" : "Pinky"
      WHERE[condition] << loc unless WHERE[condition].include?(loc)
      super
    end
  end

  def self.hook
    @solver ||= Pinky::Internal::Prover::Solver.prepend(Ask, Paths) if defined?(Pinky::Internal::Prover::Solver)
    @induction ||= Pinky::Internal::Proof::Induction.prepend(Judge) if defined?(Pinky::Internal::Proof::Induction)
    @walk ||= Pinky::Internal::Prover::Walk.prepend(LogWalk) if defined?(Pinky::Internal::Prover::Walk)
  end
end

module LogZ3Added
  def const_added(name)
    super
    LogZ3.hook if %i[Solver Induction Walk].include?(name)
  end
end
Module.prepend(LogZ3Added)
