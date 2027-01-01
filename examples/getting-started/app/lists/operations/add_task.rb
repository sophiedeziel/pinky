# frozen_string_literal: true

module Lists
  class AddTask < Pinky::Operation
    changes List
    emits TaskAdded

    requires("the list has room", refusal: :list_full, next: "Raise the limit first.") { |list| list.tasks < list.limit }

    def decide(_list, _input) = [TaskAdded.new]
  end
end
