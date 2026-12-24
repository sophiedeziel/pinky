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
        operation.verb == :creates ? fields : [Field.own_id(operation.aggregate), *fields]
      end

      # The flow's name for the id of the aggregate it acts on.
      def id_name = ours(operation.id_name)

      # The name a flow's rules know that aggregate by: its id's, without `_id` (RFC 0008, "The DSL").
      def aggregate_name = id_name.name.delete_suffix("_id").to_sym
    end
  end
end
