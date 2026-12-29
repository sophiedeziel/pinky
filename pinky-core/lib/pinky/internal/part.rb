# frozen_string_literal: true

module Pinky
  module Internal
    # One operation in a flow's list (RFC 0008), and how the flow renames the names it takes and answers.
    Part = Data.define(:operation, :renames) do
      # @implements Part

      # The flow's name for one of the part's own.
      def ours(theirs) = renames.fetch(theirs, theirs)

      # What it takes, in the order a call judges it: the id of its aggregate, unless it creates one, then its input.
      def needs
        fields = operation.input.fields
        operation.verb == :creates ? fields : [operation.id_field, *fields]
      end

      # The flow's names for what it answers: the id of its aggregate, unless it reads, then its own answers.
      def answers
        names = operation.answers.keys
        (operation.verb == :reads ? names : [operation.id_name, *names]).map { |name| ours(name) }
      end

      # Every name of its own that a flow may rename.
      def names = [operation.id_name, *operation.input.fields.map(&:name), *operation.answers.keys].uniq

      # The flow's name for the id of the aggregate it acts on.
      def id_name = ours(operation.id_name)

      # The name a flow's rules know that aggregate by: its id's, without `_id` (RFC 0008, "The DSL").
      def aggregate_name = id_name.name.delete_suffix("_id").to_sym
    end
  end
end
