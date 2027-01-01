# frozen_string_literal: true

module Lists
  class ChangeLimit < Pinky::Operation
    changes List
    emits LimitChanged
    input { field :limit, Integer, min: 1 }

    requires("the new limit has room for every task", refusal: :list_full, next: "Choose a higher limit.") do |list, input|
      list.tasks <= input.limit
    end

    def decide(_list, input) = [LimitChanged.new(limit: input.limit)]
  end
end
