# frozen_string_literal: true

module Passes
  extend Pinky::Module
  exposes :issue, :show_pass
  exposes :use_rides, to: :flows
end
