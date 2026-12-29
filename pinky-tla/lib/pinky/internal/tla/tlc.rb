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

        PROGRAM = "tlc2.TLC"
        # One worker, so that the first run it finds is one of the shortest. Without -seed and -fp, two runs could differ.
        OPTIONS = %w[-tool -noGenerateSpecTE -workers 1 -seed 0 -fp 0].freeze
        # The numbers of its messages: tlc2.output.EC.
        BROKEN = { 2107 => :invariant, 2110 => :invariant, 2108 => :property, 2112 => :property, 2116 => :property, 2114 => :deadlock }.freeze
        NO_ERROR = 2193
        COUNTS = 2199
        FINISHED = 2186
        FALSE_ASSUME = 2104
        # Its exit codes: tlc2.output.EC.ExitStatus.
        PASSED = 0
        FOUND = { 11 => :deadlock, 12 => :invariant, 13 => :property }.freeze
        private_constant :PROGRAM, :OPTIONS, :BROKEN, :NO_ERROR, :COUNTS, :FINISHED, :FALSE_ASSUME, :PASSED, :FOUND

        def initialize(java, tools: Tools.new(java))
          @tools = tools
        end

        # Checks `spec` with the values of `config`, for at most `timeout` seconds. Raises NoAnswer unless TLC finished, and
        # its exit code and its messages say the same.
        def check(spec, config:, timeout:)
          raise NoAnswer.new("There is no #{config}, with the values to try.", "write that file.") unless File.file?(config)

          done = @tools.run(PROGRAM, spec, timeout:) { |scratch| [*OPTIONS, "-metadir", scratch, "-config", File.expand_path(config)] }
          raise Messages::Unreadable unless done.out.valid_encoding?

          messages = Messages.new(done.out)
          judge(done.status, messages) or raise NoAnswer.new("TLC has no answer about #{spec} (#{done.ending}):\n#{reason(messages, done.err)}",
                                                            next_step(messages))
        rescue Messages::Unreadable
          raise NoAnswer.new("TLC stopped in the middle of its answer about #{spec} (#{done&.ending}).", "run this again. If it happens again, tell Pinky's maintainers.")
        end

        private

        # A Result when TLC has an answer, or nil.
        def judge(status, messages)
          return if messages.with(FINISHED).empty?

          broken = messages.errors.filter_map { |message| BROKEN[message.code] }.first
          return Result.new(broken:, messages:) if broken && FOUND[status.exitstatus || -1] == broken
          return unless status.exitstatus == PASSED && messages.errors.empty? && messages.with(NO_ERROR).any? && saw_everything?(messages)

          Result.new(broken: nil, messages:)
        end

        # A spec can stop TLC, with TLCSet("exit", TRUE). It then says "No error" with states that it never looked at.
        def saw_everything?(messages) = messages.with(COUNTS).last&.text.to_s.match?(/ found, 0 states left on queue\.\z/)

        def reason(messages, err)
          said = messages.errors.map(&:text)
          return said.first(3).join("\n").gsub(/^/, "  ") if said.any? && !unread?(messages)
          return "  It stopped before it had seen every state." if messages.with(NO_ERROR).any?

          SANY.messages([*messages.others, err].join("\n"))
        end

        # "Parsing or semantic analysis failed", whose cause is what SANY wrote outside the messages.
        def unread?(messages) = messages.with(3002).any?

        def next_step(messages)
          return "correct the values in the .cfg, or that ASSUME." if messages.with(FALSE_ASSUME).any?

          return "correct the spec or its .cfg, then run this again." if messages.errors.any? || messages.with(NO_ERROR).any?

          "run this again. If it happens again, tell Pinky's maintainers."
        end
      end
    end
  end
end
