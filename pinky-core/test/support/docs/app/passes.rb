# frozen_string_literal: true

module Passes
  extend Pinky::BoundedContext
  exposes :issue, :show_pass
  exposes :use_rides, to: :flows
end
