# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      # What TLC writes with its option -tool: messages, each between two lines that name its number, and other lines, such
      # as SANY's and what the spec prints. A text that the spec prints can't pass for a message: TLC writes it on one line,
      # after a quote.
      class Messages
        # `code` and `severity` are TLC's own numbers: tlc2.output.EC and tlc2.output.MP.
        Message = Data.define(:code, :severity, :lines) do
          # @implements Message

          def text = lines.join("\n").strip
        end

        # It isn't what TLC writes, or it was cut short.
        class Unreadable < StandardError; end

        START = /\A@!@!@STARTMSG (\d+):(\d+) @!@!@\z/
        STOP = /\A@!@!@ENDMSG (\d+) @!@!@\z/
        # What TLC calls errors, and its own bugs.
        ERRORS = [1, 2].freeze
        WARNING = 3
        private_constant :START, :STOP, :ERRORS, :WARNING

        # In the order in which they began, and the lines outside them.
        attr_reader :all, :others

        def initialize(text)
          @all = []
          @others = []
          @open = []
          text.each_line(chomp: true) { |line| read(line) }
          raise Unreadable if @open.any?
        end

        def with(code) = all.select { |message| message.code == code }
        def errors = all.select { |message| ERRORS.include?(message.severity) }
        def warnings = all.select { |message| message.severity == WARNING }

        private

        def read(line)
          if (start = line.match(START))
            message = Message.new(code: start[1].to_i, severity: start[2].to_i, lines: [])
            @open << message
            @all << message
          elsif (stop = line.match(STOP))
            close(stop[1].to_i)
          else
            (@open.last&.lines || @others) << line
          end
        end

        # A message that TLC began inside this one, and never ended, ends with it.
        def close(code)
          raise Unreadable unless @open.any? { |message| message.code == code }

          nil until @open.pop&.code == code
        end
      end
    end
  end
end
