# frozen_string_literal: true

# Loaded with -r before pnk, so that a check stops code a second time after half a second, and not after 10 seconds: a test
# then needs no cleanup over 10 seconds.
require "pinky/internal/proof"

Pinky::Internal::Prover::TimeLimit.send(:remove_const, :AGAIN)
Pinky::Internal::Prover::TimeLimit.const_set(:AGAIN, 0.5)
