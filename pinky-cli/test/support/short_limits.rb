# frozen_string_literal: true

# Loaded into `pnk check` by the tests of code that Pinky stops (CheckStoppedCodeTest), before the check starts. Each time
# limit is a tenth of its real one, so a test waits for no real 10 seconds (#526). The prover gives up on a loop after 20
# questions, not 200, so a loop that ends costs it a few paths, not hundreds.
require "pinky"
require "pinky/internal/proof"

module ShortLimits
  LIMITS = {
    Pinky::Internal::CallClock => { SECONDS: 1 },
    Pinky::Internal::Prover::Watch => { WALK_SECONDS: 1, LONGEST_WAIT: 0.5 },
    Pinky::Internal::Prover::TimeLimit => { GRACE: 0.5 },
    Pinky::Internal::Proof.const_get(:Vacuity) => { GUARD_SECONDS: 0.5 },
    Pinky::Internal::Prover::Exploration => { MAX_QUESTIONS: 20 }
  }.freeze

  LIMITS.each do |owner, limits|
    limits.each do |name, value|
      owner.send(:remove_const, name)
      owner.const_set(name, value)
    end
  end
end
