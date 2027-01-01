# frozen_string_literal: true

module Lists
  class List < Pinky::Aggregate
    field :limit, Integer
    field :tasks, Integer

    invariant("a list never has more tasks than its limit", refusal: :list_full) { |list| list.tasks <= list.limit }

    evolve do
      creates(ListStarted) { |event| new(limit: event.limit, tasks: 0) }
      on(TaskAdded) { |list, _event| list.with(tasks: list.tasks + 1) }
      on(LimitChanged) { |list, event| list.with(limit: event.limit) }
    end
  end
end
