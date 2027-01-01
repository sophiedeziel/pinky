# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      # TLC, TLA+'s model checker. It plays every run of a spec with the values of its .cfg.
      class TLC
        # What TLC found: nil in `broken` when no rule is broken in any state that the .cfg lets it see, or else what kind of
        # rule is: :invariant, :property or :deadlock.
        # `messages` is all it said, for whoever needs the run or the counts.
        Result = Data.define(:broken, :messages) do
          # @implements Result

          def pass? = broken.nil?
        end

        # TLC ran out of time. `messages` are those it wrote until then: the last progress and coverage are about a minute old at most.
        # `processor` is how many seconds of processor time it got in its `timeout`.
        class OutOfTime < NoAnswer
          attr_reader :messages, :processor, :timeout

          def initialize(problem, next_step, messages:, processor:, timeout:)
            super(problem, next_step)
            @messages = messages
            @processor = processor
            @timeout = timeout
          end

          # How far TLC got by its last progress message, or nil before the first one.
          def progress = TLC.progress(messages)
        end

        # Where TLC was: `step` is the depth, as TLCGet("level") counts it, `states` those it found, and `left` those whose moves it hasn't tried.
        Progress = Data.define(:step, :states, :left)

        PROGRAM = "tlc2.TLC"
        # One worker, so that the first run it finds is one of the shortest. Without -seed and -fp, two runs could differ.
        OPTIONS = %w[-tool -noGenerateSpecTE -workers 1 -seed 0 -fp 0].freeze
        # How often each action ran, every minute and at the end.
        COVERAGE = %w[-coverage 1].freeze
        # The numbers of its messages: tlc2.output.EC.
        BROKEN = { 2107 => :invariant, 2110 => :invariant, 2108 => :property, 2112 => :property, 2116 => :property, 2114 => :deadlock }.freeze
        NO_ERROR = 2193
        COUNTS = 2199
        FINISHED = 2186
        FALSE_ASSUME = 2104
        # What an Assert says. TLC doesn't call it an error, and the error around it has no text.
        ASSERTED = 2132
        # The warnings that take nothing from an answer. With any other one, TLC may have checked less than it was asked, so
        # there is none.
        HARMLESS = [
          2149, # An invariant without a variable, which is true. A false one is an error.
          2257, 2259 # How to rule out the run that breaks an "eventually". TLC says it only after it found one.
        ].freeze
        # SANY's own warnings aren't messages of TLC. One is that two modules define the same name, each in its own way.
        SANY_WARNED = /\A\*\*\* Warnings: \d/
        # Its exit codes: tlc2.output.EC.ExitStatus.
        PASSED = 0
        # Its counts, when no state is left to look at: how many it found.
        COUNTED = /\A\d+ states generated, (\d+) distinct states found, 0 states left on queue\.\z/
        FOUND = { 11 => :deadlock, 12 => :invariant, 13 => :property }.freeze
        # Every minute: Progress(5) at 2027-01-01 05:30:29: 5,126,711 states generated (477,335 s/min), 35,481 distinct states found (0 ds/min), 22,026 states left on queue.
        PROGRESS = 2200
        PROGRESSED = /\AProgress\((\d+)\) .*?: [\d,]+ states generated.*?, ([\d,]+) distinct states found.*?, ([\d,]+) states left on queue\./
        # The end of the last message that TLC finished writing.
        ENDED = /\A.*^@!@!@ENDMSG \d+ @!@!@$/m
        private_constant :PROGRESS, :PROGRESSED, :ENDED
        private_constant :PROGRAM, :OPTIONS, :COVERAGE, :BROKEN, :NO_ERROR, :COUNTS, :FINISHED, :FALSE_ASSUME, :ASSERTED, :HARMLESS, :SANY_WARNED, :PASSED, :COUNTED, :FOUND

        def initialize(java, tools: Tools.new(java))
          @tools = tools
        end

        # Checks `spec` with the values of `config`, for at most `timeout` seconds. Raises NoAnswer unless TLC finished, and
        # its exit code and its messages say the same. With `coverage`, TLC also says how often each action ran.
        def check(spec, config:, timeout:, coverage: false)
          # TLC would read S.txt.cfg for S.txt.
          raise NoAnswer.new("#{config} isn't named as a .cfg file.", "give it a name that ends in .cfg.") unless config.end_with?(".cfg")
          raise NoAnswer.new("There is no #{config}, with the values to try.", "write that file.") unless File.file?(config)

          done = @tools.run(PROGRAM, spec, timeout:) { |scratch| [*OPTIONS, *(coverage ? COVERAGE : []), "-metadir", scratch, "-config", File.expand_path(config)] }
          raise Messages::Unreadable unless done.out.valid_encoding?

          messages = Messages.new(done.out)
          judge(done.status, messages) or raise NoAnswer.new("TLC has no answer about #{spec} (#{done.ending}):\n#{reason(messages, done.err)}",
                                                            next_step(messages))
        rescue Messages::Unreadable
          raise NoAnswer.new("TLC stopped in the middle of its answer about #{spec} (#{done&.ending}).", "run this again. If it happens again, tell Pinky's maintainers.")
        rescue Tools::Stopped => e
          raise out_of_time(spec, e)
        end

        # How far TLC got, by its last progress message, or nil before the first one.
        def self.progress(messages)
          found = messages.with(PROGRESS).last&.text.to_s.match(PROGRESSED) or return
          Progress.new(step: found[1].to_i, states: found[2].to_s.delete(",").to_i, left: found[3].to_s.delete(",").to_i)
        end

        # How many states TLC found, or nil when it left some, or its counts can't be read.
        def self.states(messages) = messages.with(COUNTS).last&.text.to_s[COUNTED, 1]&.to_i

        private

        # What TLC said until it was stopped, in the middle of a message maybe, with where it had got to.
        def out_of_time(spec, stopped)
          messages = begin
            Messages.new(stopped.out.scrub[ENDED] || "")
          rescue Messages::Unreadable
            Messages.new("")
          end
          got = "It got #{stopped.processor.round} s of processor time in those #{stopped.timeout} s."
          progress = TLC.progress(messages)
          reached = " At its last count, it had reached step #{progress.step}, with #{Search::Result.grouped(progress.states)} states found, and #{Search::Result.grouped(progress.left)} still to try." if progress
          OutOfTime.new("TLC was stopped after #{stopped.timeout} s, before it had an answer about #{spec}. #{got}#{reached}",
                        "give it fewer values to try in the .cfg, or fewer steps.", messages:, processor: stopped.processor, timeout: stopped.timeout)
        end

        # A Result when TLC has an answer, or nil. It says what TLC found with this .cfg, and trusts the .cfg. `pnk spec`
        # has to see the rest (RFC 0016, "Checking a spec"; #180): it refuses a CONSTRAINT, which can cut out the state that
        # breaks a rule, and names each action that never ran. A spec whose Next never runs passes here.
        def judge(status, messages)
          return if messages.with(FINISHED).empty? || warned?(messages)

          broken = messages.errors.filter_map { |message| BROKEN[message.code] }.first
          return Result.new(broken:, messages:) if broken && FOUND[status.exitstatus || -1] == broken
          return unless status.exitstatus == PASSED && messages.errors.empty? && messages.with(NO_ERROR).any? && found(messages)&.positive?

          Result.new(broken: nil, messages:)
        end

        # How many states TLC found, or nil when it left some, or its counts can't be read. It says "No error" in two cases
        # where it isn't one: with states that it never looked at, when a spec stops it with TLCSet("exit", TRUE), and with
        # no state at all, when none satisfies Init.
        def found(messages) = TLC.states(messages)
        def nothing_found?(messages) = messages.with(NO_ERROR).any? && found(messages) == 0

        def warnings(messages) = messages.warnings.reject { |message| HARMLESS.include?(message.code) }
        def sany_warned?(messages) = messages.others.any?(SANY_WARNED)
        def warned?(messages) = warnings(messages).any? || sany_warned?(messages)

        def reason(messages, err)
          said = (messages.with(ASSERTED) + messages.errors + warnings(messages)).map(&:text).reject(&:empty?)
          sany = SANY.messages(messages.others.join("\n")) if sany_warned?(messages)
          return [*said.first(3).map { |text| text.gsub(/^/, "  ") }, *sany].join("\n") if (said.any? || sany) && !unread?(messages)
          return "  It found no state, so it checked nothing." if nothing_found?(messages)
          return "  It doesn't say that it saw every state." if messages.with(NO_ERROR).any?

          SANY.messages([*messages.others, err].join("\n"))
        end

        # "Parsing or semantic analysis failed", whose cause is what SANY wrote outside the messages.
        def unread?(messages) = messages.with(3002).any?

        def next_step(messages)
          return "correct the values in the .cfg, or that ASSUME." if messages.with(FALSE_ASSUME).any?
          return "correct what the warning is about, then run this again." if warned?(messages) && messages.errors.empty?
          if nothing_found?(messages) && messages.errors.empty?
            return "correct Init, or the values in the .cfg: no state satisfies Init with them, or a CONSTRAINT leaves none."
          end

          return "correct the spec or its .cfg, then run this again." if messages.errors.any? || messages.with(NO_ERROR).any?

          "run this again. If it happens again, tell Pinky's maintainers."
        end
      end
    end
  end
end
