# frozen_string_literal: true

module Pinky
  module Internal
    # An app's code built a value that doesn't fit its fields, or used `evolve` in a way its table doesn't allow. Inside
    # a call it becomes a Pinky::Violation. It has a class of its own so that no other ArgumentError is taken for it.
    class Misuse < ArgumentError
    end
  end
end
