# frozen_string_literal: true

module Pinky
  # Several operations run in order as one transaction: all of them happen, or none does (RFC 0004). Each is a `part`.
  # A part's input comes from the flow's input or from what an earlier part answered, by name: `part Op, theirs: :ours`
  # renames one. The flow asks for whatever its parts need that no earlier part answered (RFC 0008, "The DSL").
  class Flow
    extend Internal::Keywords

    class << self
      # Adds an operation to the end of the list. `renames` maps the part's names, of what it takes and what it answers,
      # to the flow's.
      def part(operation, **renames)
        unless operation.is_a?(Class) && operation < Operation
          Internal.misdeclared "#{self} has a part #{operation.inspect}, which is not an operation",
                               "name the operation's class, such as part Passes::UseRides."
        end
        renames.each_value do |ours|
          unless ours.is_a?(Symbol)
            Internal.misdeclared "#{self} renames to #{ours.inspect}, which is not a name",
                                 "write the flow's name as a Symbol, such as rides: :passengers."
          end
          Internal::Names.check_input(ours)
          next unless Internal::Input.method_defined?(ours)

          Internal.misdeclared "#{self} renames to #{ours}, which is already a method of every input",
                               "give the value another name."
        end
        if renames.values.uniq!
          Internal.misdeclared "#{self} gives two of #{operation}'s names the same name",
                               "rename each one to a name of its own."
        end

        forget
        @parts = [*parts, Internal::Part.new(operation:, renames: renames.freeze)].freeze
        # The file and line that declare it, which a circle between modules names (RFC 0036).
        @part_lines = [*_part_lines, caller_locations(1, 1)&.first&.then { |at| "#{at.absolute_path || at.path}:#{at.lineno}" }].freeze
      end

      # Declares a postcondition of the whole flow, checked after the last part and before anything is kept. Its block is
      # given the aggregates before the first part and after the last, each under its id's name without `_id`, and the
      # flow's input. It never sees a state between two parts: two names of one id show the same two states.
      #
      # Pinky can't prove a flow's postconditions yet, so their level is "searched" and the reason is Pinky's gap, not
      # the app's choice (RFC 0007; RFC 0008, "A gap in Pinky is not the app's choice"). So `accept:` is never required
      # here, nor given a default: one written here is the app's own, which the check (#26) tells apart from the gap.
      def ensures(sentence, refusal: nil, next: nil, accept: nil, because: nil, &condition)
        rule = Internal::Rule.new(sentence:, condition:, refusal:, next:, accept:, because:)
        if postconditions.any? { |other| other.sentence == sentence }
          Internal.misdeclared "#{self} says #{sentence.inspect} twice",
                               "remove one, or say how they differ: a sentence names its condition."
        end

        forget
        @postconditions = [*postconditions, rule].freeze
      end

      # The parts and the postconditions as declared, in order.
      def parts = (@parts || []).freeze
      def postconditions = (@postconditions || []).freeze

      # What the flow is, once its parts are known and fit together: its input, and how its rules see each aggregate.
      # The first use checks it, since its lines and its parts' modules may come in any order.
      def plan = @plan ||= Internal::FlowDeclaration.check(self)

      private

      def _pinky_keywords = %i[part ensures]

      def forget = @plan = nil

      def _part_lines = @part_lines || []

      # A subclass would have the parts without the rules, so there is none.
      def inherited(kind)
        super
        return if equal?(Flow)

        Internal.misdeclared "a flow can't inherit from another: #{name || "this one"} is already one",
                             "write class Name < Pinky::Flow, and declare its own parts."
      end
    end
  end
end
