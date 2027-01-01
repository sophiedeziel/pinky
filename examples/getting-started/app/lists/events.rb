# frozen_string_literal: true

module Lists
  class ListStarted < Pinky::Event
    field :limit, Integer
  end

  class TaskAdded < Pinky::Event
  end

  class LimitChanged < Pinky::Event
    field :limit, Integer
  end
end
