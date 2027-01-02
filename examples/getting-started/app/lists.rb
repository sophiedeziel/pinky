# frozen_string_literal: true

module Lists
  extend Pinky::BoundedContext
  exposes :start, :add_task, :change_limit
end
