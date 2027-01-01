# frozen_string_literal: true

module Pinky
  module Internal
    # What one module promises, and how strongly each of its rules is known to hold (RFC 0008, "The contract file"). Pinky
    # writes it from the code when a check passes, and reads it back to compare it, or to remember the values that a
    # search tried before a limit changed (RFC 0016, "The ratchet").
    #
    # It holds plain values only: names, sentences, numbers. So the same code and the same `pinky.yml` give the same text
    # on any machine: no path, no time, and nothing in an order that depends on how files were loaded.
    Contract = Data.define(:format, :module, :calls, :rules, :search, :constants, :aggregates, :events, :spec) do
      # @implements Contract

      def initialize(format:, module:, calls:, rules:, search:, constants:, aggregates:, events:, spec: nil) = super

      # The file's text.
      def to_s = Contract::Text.of(self)
    end

    class Contract
      # The format of the file, raised when anything in its text changes, the layout too: a file is read only when it is to
      # the byte what this version writes. It is provisional (RFC 0008), and `pnk diff` reads every one used
      # since the previous minor release (RFC 0009), and those that a command on `main` wrote (RFC 0022).
      #
      # Format 1 has no `inputs`, `in_part`, `given`, `kinds` or `linked_in_part` (RFC 0023). No contract in it is of a search that left inputs
      # out, so it says that every call was tried whole. Formats 1 and 2 have no `spec` (RFC 0016): they say nothing of one.
      FORMAT = 3
      READ = [1, 2, FORMAT].freeze

      # Something the module exposes, `to` "everyone" or "flows". `kind` is "operation", "flow" or "listing". `refusals`
      # are the codes in the order a call is judged, Pinky's own included. `parts` is nil but for a flow, and so is
      # `answered`: where each of its answers comes from, in the order of `answers` (RFC 0019). `in_part` is true when it was
      # tried with only some of its inputs, by the search or by the proof's own plays, and else nil (RFC 0023).
      Call = Data.define(:name, :kind, :to, :in_part, :inputs, :answers, :guards, :refusals, :parts, :answered) do
        # @implements Call

        def initialize(name:, kind:, to:, inputs:, answers:, guards:, refusals:, parts:, answered:, in_part: nil) = super
      end

      # An input, a value that is answered, or a field that is kept. `of` is the aggregate that an id names, when only one
      # will do. `tried` are the values the search gave an input, and `not_allowed` those that it gave it once and that
      # its limits no longer allow. Both are nil where the search gives no value of its own: for an id, for a listing, and
      # for an operation that only flows use, which is given what its flow is. `kinds` are the aggregates that a plain id was
      # given ids of, in the search's order, where the search made the call. `given` is how many values a field had, in a call
      # that was tried in part: some of them may be in no input that was chosen (RFC 0023).
      Field = Data.define(:name, :type, :of, :kinds, :min, :max, :tried, :not_allowed, :given) do
        # @implements Field

        def initialize(name:, type:, of:, min:, max:, tried:, not_allowed:, kinds: nil, given: nil) = super

        def plain_id? = type == "Pinky::Id" && of.nil?

        # Whether the limits allow a value that was tried. Only whole numbers have limits.
        def allows?(value)
          return true unless value.is_a?(Integer)

          (min.nil? || value >= min.to_i) && (max.nil? || value <= max.to_i)
        end
      end

      # A guard, known by its sentence and by the operation that has it. `statuses` are those that the machine's own guard
      # lets through, and nil for a guard that the app wrote.
      Guard = Data.define(:operation, :sentence, :refusal, :statuses)

      # One operation of a flow, where each of its inputs comes from, and the codes it can refuse with there, in order. The
      # flow's own are :invalid_input for its input, then those of each part.
      Part = Data.define(:operation, :takes, :refusals)

      # What a part takes, or what a flow answers. `from` is "caller", with the flow's own `input`, or else the operation of an earlier part, with its place in the
      # flow, from 1, and the `answer` that is used. The same call means something else when this changes (#149).
      #
      # `type`, `of`, `min` and `max` are what the part asks of an earlier part's answer. Each is there only when the answer
      # could fail it, by the limits that it was kept in: one that always fits says nothing, and starts to when it may not.
      Taken = Data.define(:name, :from, :input, :part, :answer, :type, :of, :min, :max) do
        # @implements Taken

        def initialize(name:, from:, input: nil, part: nil, answer: nil, type: nil, of: nil, min: nil, max: nil) = super

        # Whether the part can refuse the value.
        def refusable? = [type, of, min, max].any?

        # Where the value comes from, whatever the part asks of it.
        def source = [from, input, part, answer]
      end

      # `on` is what declares the rule, and `kind` "invariant", "machine" or "postcondition". `level` may be one that this
      # version doesn't know. `accept` and `because` are the app's own line.
      Rule = Data.define(:on, :kind, :sentence, :level, :refusal, :accept, :because)

      # The bounds the module was searched with, which values, and how far the search got (RFC 0012, RFC 0017, RFC 0023). It is
      # exhausted when it neither stopped early nor left inputs out. `linked_in_part` are the calls that it left some out of
      # and that another module has, which flows link to this one, or nil for none: that module may have a search of its own,
      # with other bounds, so its file doesn't say it.
      Search = Data.define(:steps, :per_kind, :states, :inputs, :values, :exhausted, :steps_covered, :linked_in_part) do
        # @implements Search

        def initialize(steps:, per_kind:, states:, values:, exhausted:, steps_covered:, inputs: nil, linked_in_part: nil) = super

        # One search is made for all the linked modules that have the same bounds (RFC 0012).
        def bounds = [steps, per_kind, states, inputs, values]
      end

      # A call of another module that was tried in part, with what this module's search gave it.
      Linked = Data.define(:module, :name, :inputs)

      # What a module's spec asked, and how far the code does it, as pnk check compared them (RFC 0016, "With `pnk check`, the
      # contract file and `pnk diff`"). `path` is the spec's, from the app's folder. `files` are the spec's own files that were
      # compared, each with a fingerprint of its text. `rows` are those of the progress report, `outside` what the module has and the
      # spec doesn't, and `not_compared` what the spec marks so, by name. Not how many calls a row tried: that changes with almost any
      # edit.
      Spec = Data.define(:path, :files, :rows, :outside, :not_compared)

      # A file of a spec, and the SHA-256 of its text.
      Fingerprint = Data.define(:name, :sha256)

      # A row of the progress report: its group and name as the report prints them, its status, and the level of one that is
      # done, or nil.
      Row = Data.define(:group, :name, :status, :level) do
        # @implements Row

        def initialize(group:, name:, status:, level: nil) = super

        def to_s = "#{group} #{name}"
      end

      # A constant's value is written as text, since it is only shown, and only when the code writes it out (RFC 0022).
      Constant = Data.define(:name, :value)
      # What is recorded for a constant whose value the code doesn't write out. A text has its quotes, so none reads the same.
      NOT_WRITTEN_OUT = "not written out in the code"

      Aggregate = Data.define(:name, :fields, :machine)
      Machine = Data.define(:name, :refusal, :moves)
      Move = Data.define(:event, :from, :to, :refusal)
      Event = Data.define(:name, :fields)

      # One search that a check ran, and the proof whose levels rest on it. `modules` are those that take their levels from
      # it (RFC 0012, "One search per module").
      Check = Data.define(:modules, :search, :proof)

      # A check that didn't pass writes nothing, nor does one that may give other levels on another run.
      class NotPassed < StandardError
      end

      # A file that can't be read. It is never the same as a file with nothing in it, or with no difference.
      class Unreadable < StandardError
        def initialize(problem, next_step) = super("#{problem}\nNext: #{next_step}")
      end

      # The contract of each module that was checked, by the module's name, or NotPassed when one of the checks may write none.
      # `before` has the text of the files there are, by the same names: only the values that they remember are taken.
      # `folder` is the app's: a constant that isn't assigned under its app/ is recorded without its value. `lose` has, by the
      # module's name, the values that `pinky.yml` lets each call's input forget, by the call and the input (RFC 0016). `specs` has the
      # Spec of each module that was compared with one, by its name.
      def self.write(checks, before: {}, folder: Dir.pwd, lose: {}, specs: {})
        checks.each { |check| Passed.check(check) }
        checks.flat_map do |check|
          check.modules.map do |mod|
            name = mod.name.to_s
            text = before[name]
            [name, Declared.new(mod, check, text && read(text, name), folder:, lose: lose[name]).contract.with(spec: specs[name])]
          end
        end.to_h
      end

      # The contract that a file holds. `name` is the module it should be of.
      def self.read(text, name) = Reader.new(text, name).contract
    end
  end
end

require_relative "contract/text"
require_relative "contract/reader"
require_relative "contract/passed"
require_relative "contract/written_out"
require_relative "contract/declared"
require_relative "module_files"
require_relative "contract/files"
require_relative "contract/comparison"
