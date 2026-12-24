# frozen_string_literal: true

module Pinky
  # A call that passed its guards and would break a rule, or whose own code built something impossible (RFC 0004). It is
  # a bug in the app and never an answer, so it is raised. Nothing is stored.
  class Violation < StandardError
  end
end
