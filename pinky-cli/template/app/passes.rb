# frozen_string_literal: true

# A ferry company sells passes with prepaid rides.
module Passes
  extend Pinky::BoundedContext
  exposes :issue, :use_rides, :show_pass
end
