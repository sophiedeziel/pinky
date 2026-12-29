# frozen_string_literal: true

require "pinky/internal/proof"

# What a test asks of a proof: a module's claims, and what each one found, in words too.
module Claims
  def claims(mod, **) = Pinky::Internal::Proof.run(mod, **).claims
  def claim(mod, sentence = "the balance is never negative", **) = claims(mod, **).find { |c| c.rule.respond_to?(:sentence) && c.rule.sentence == sentence }
  def findings(claim) = claim.steps.flat_map(&:findings)
  def gaps(claim) = claim.steps.flat_map(&:gaps)

  def words(state, input) = Pinky::Internal::Proof::Words.new(state, input)
  def nobody(number) = Pinky::Internal.id(Pinky::Aggregate, "no. #{number}")

  # Whether every operation's step is proved. The claim itself isn't, where another walk of the check stopped (#236).
  def every_step_proved?(claim)
    steps = claim.steps.select(&:operation)
    steps.any? && steps.all?(&:proved?)
  end

  def refute_proved(claim, gap = nil)
    refute claim.proved?
    assert_includes gaps(claim).map(&:reason).join("\n"), gap if gap
  end
end
