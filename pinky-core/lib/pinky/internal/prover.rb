# frozen_string_literal: true

module Pinky
  module Internal
    # Follows plain Ruby with unknown values and asks Z3 about what it finds (RFC 0007).
    #
    #   paths = Exploration.paths(:rides, :used) { |rides, used| rides - used >= 0 }
    #   Solver.open do |solver|
    #     paths.each { |path| solver.ask(path.conditions, path.unknowns) }
    #   end
    #
    # `require "pinky"` doesn't load it: an app in production needs neither the prover nor Z3.
    module Prover
    end
  end
end

require_relative "prover/term"
require_relative "prover/failures"
require_relative "prover/walk"
require_relative "prover/untranslated"
require_relative "prover/stand_in"
require_relative "prover/symbolic_integer"
require_relative "prover/integer_meets_symbolic"
require_relative "prover/symbolic_text"
require_relative "prover/symbolic_id"
require_relative "prover/rubys_own"
require_relative "prover/time_limit"
require_relative "prover/watch"
require_relative "prover/exploration"
require_relative "prover/solver"
