# frozen_string_literal: true

require "timeout"

module Pinky
  module Internal
    # A sequence of steps from the empty system (RFC 0007, "A run is a sequence of steps"). Each step has a kind and the
    # values needed to play it again. A refused call is a step too, and leaves the state unchanged (RFC 0004).
    class Run < Data.define(:steps)
      # The kinds of step this version knows. v0.1.0 has one: an operation or a flow called with its input. A flow is
      # stored whole, so a call to it is one step, however many parts it lists (RFC 0007).
      KINDS = %i[call].freeze

      # What the app's code can end with, beside a Pinky::Violation, for `rescue`. Nothing raises it itself.
      # An `exit` in it must not end a check, which would look like a pass.
      class Failure < Exception
        # What comes from the person or the machine, and not from the code.
        OTHERS = [SignalException, NoMemoryError, Timeout::ExitException].freeze

        def self.===(error) = Exception === error && OTHERS.none? { |kind| kind === error }
      end

      # `operation` is what is called, an operation or a flow. `values` are the call's input by name, its own id
      # included. An id is the one the run made (Run.made), or one that no run makes (Run.missing).
      Step = Data.define(:kind, :operation, :values)

      # What a step came to, for comparing the search with a replay: :accepted, :refused with a code and a message,
      # :violation with the message of a broken rule, or :error with the message of another bug in the app's code: any
      # other Pinky::Violation, or a Failure that it raised.
      Outcome = Data.define(:verdict, :code, :message) do
        # @implements Outcome

        # The search and its replay both make one, so both have the same text.
        def initialize(verdict:, code:, message:)
          message = Run.text(message) if message
          super
        end
      end

      # The id of the aggregate that the run creates `number`th, counting every kind, from 1.
      def self.made(kind, number) = Internal.id(kind, number)

      # An id of `kind` that no run makes.
      def self.missing(kind) = Internal.id(kind, 0)

      # What a step came to when the app's code raised `error`, a Failure.
      def self.error(error) = Outcome.new(verdict: :error, code: nil, message: described(error))

      # An error that the app's code raised, with its class and its message, as text. Its `message` is the app's code
      # too, and may raise: then the text says so, and what it raised, so that the call is still a finding (#387).
      def self.described(error)
        "#{error.class}: #{text(error.message)}"
      rescue Failure => e
        unreadable(error, e)
      end

      # The message of a Pinky::Violation, which is the finding's own, or what `described` says when it raises.
      def self.said(violation)
        text(violation.message)
      rescue Failure => e
        unreadable(violation, e)
      end

      # An error whose message raised `raised`. What that says is read once, without what it raises in turn.
      def self.unreadable(error, raised)
        what = begin
          ": #{text(raised.message)}"
        rescue Failure
          ""
        end
        "#{error.class}, whose message raised #{raised.class}#{what}"
      end
      private_class_method :unreadable

      # A message in UTF-8, with a mark in place of what isn't text. The app's code can raise any bytes, in any encoding, and
      # Ruby raises when such a message is split, or put together with another (#341).
      def self.text(message)
        text = message.to_s
        return text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace) unless [Encoding::UTF_8, Encoding::BINARY, Encoding::US_ASCII].include?(text.encoding)

        text.dup.force_encoding(Encoding::UTF_8).scrub
      rescue EncodingError # Ruby can't convert from every encoding it knows, such as UTF-7.
        message.to_s.dup.force_encoding(Encoding::UTF_8).scrub
      end

      # What a finding says to do about an error that the app's code raised.
      CORRECT = "Next: correct the code, or refuse this call with a guard."

      # The message of a finding with one more line, before its next step.
      def self.with_line(message, line)
        problem, next_step = text(message).split("\nNext: ", 2)
        ["#{problem}\n#{line}", next_step].compact.join("\nNext: ")
      end

      # The number of steps. A run with a step of a kind this version doesn't know isn't counted (RFC 0007).
      def size = known.steps.size

      # Plays the run again as plain Ruby, through the calls an app makes, on an empty store (Pinky.from_empty), and gives
      # the outcome of each step. A run with a step of a kind this version doesn't know isn't played, since skipping it
      # would play another run. The block, if any, is given what a step raised, and what of a flow was running then
      # (FlowRun#playing), or nil for an operation.
      def replay(&raised)
        steps = known.steps
        made = Hash.new
        Pinky.from_empty { steps.map { |step| play(step, made, &raised) } }
      end

      private

      # The run's ids are of no store, so each one the run made stands for the id that the store gave in its place. A
      # flow's parts that create are counted in their order, as the search counts them, and each id is the one its part
      # made, whatever the flow answers under that name (#164).
      def play(step, made, &raised)
        values = step.values.transform_values { |value| made.fetch(value, value) }
        called = step.operation
        flow = FlowCall.new(called, Current.store) if called < Flow
        answer, created = flow ? call_flow(flow, values) : call(called, values)
        created.each { |id| made[Run.made(id.kind, made.size + 1)] = id }
        answer.ok? ? accepted : refused(answer.refusal)
      rescue Violation => e
        raised&.call(e, flow&.playing)
        Outcome.new(verdict: e.is_a?(Transition::BrokenRule) ? :violation : :error, code: nil, message: Run.said(e))
      rescue Failure => e
        raised&.call(e, flow&.playing)
        Run.error(e)
      end

      # Calls a flow, as an app does through its module, and gives its answer with the ids of the aggregates it created, in
      # order.
      def call_flow(flow, values)
        created = none_created
        answer = flow.run(values) { |ids| created = ids }
        # A store that ran the call again may have refused it in the end, after a run that created something.
        [answer, answer.ok? ? created : none_created]
      end

      # The same for an operation.
      def call(called, values)
        raise ArgumentError, "#{called} is neither an operation nor a flow" unless called < Operation

        answer = Internal.call(called, values)
        # An operation answers with a hash; only a listing answers with rows. No operation answers another value under
        # the name of its own id.
        value = answer.value
        [answer, called.verb == :creates && value.is_a?(Hash) ? [value.fetch(called.id_name)] : []]
      end

      # What a refused flow creates. A method, so that the variable it starts has its type.
      def none_created = []

      def accepted = Outcome.new(verdict: :accepted, code: nil, message: nil)

      def refused(refusal) = Outcome.new(verdict: :refused, code: refusal&.code, message: refusal&.message)

      def known
        unknown = steps.find { |step| !KINDS.include?(step.kind) } or return self

        raise ArgumentError, "this run has a step of the kind #{unknown.kind.inspect}, which this version of Pinky doesn't " \
                             "know, so it can be shown but neither played nor counted.\n" \
                             "Next: use the version of Pinky that made the run, or one that knows #{unknown.kind.inspect}."
      end
    end
  end
end
