# frozen_string_literal: true

require "pinky-cli"
require "pinky/internal/proof"

# The check of a module and its contract, for ContractTest and ContractUnsteadyTest.
module Contracts
  Internal = Pinky::Internal
  Contract = Internal::Contract
  BOUNDS = Internal::Search::BOUNDS.with(steps: 2, per_kind: 1)

  def check(mod, bounds: BOUNDS, solver: {})
    search = Internal::Search.run(mod, bounds:)
    Contract::Check.new(modules: [mod], search:, proof: Internal::Proof.run(mod, bounds:, levels: search, solver:))
  end

  def contract(mod, before: {}, **) = Contract.write([check(mod, **)], before:).fetch(mod.name)

  # How long Pinky tries a rule, for as long as the block runs.
  def with_guard_seconds(seconds)
    vacuity = Internal::Proof::Vacuity
    usual = vacuity.send(:remove_const, :GUARD_SECONDS)
    vacuity.const_set(:GUARD_SECONDS, seconds)
    yield
  ensure
    vacuity.send(:remove_const, :GUARD_SECONDS)
    vacuity.const_set(:GUARD_SECONDS, usual)
  end
end
