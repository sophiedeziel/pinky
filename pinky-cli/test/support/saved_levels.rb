# frozen_string_literal: true

require "digest"
require "json"
require_relative "contracts"

# A check without its proof, which is most of what a check costs: the search is real, and each rule has the level that a real
# proof gave it, from contract_levels.json. What makes the contract from it is real too. For a test that isn't about levels.
#
# Nobody edits the file. To record it again: RECORD=1 bundle exec ruby pinky-cli/test/contract_test.rb
module SavedLevels
  Internal = Pinky::Internal
  FILE = File.expand_path("contract_levels.json", __dir__)
  MODULES = File.expand_path("contract_modules.rb", __dir__)
  AGAIN = "Next: RECORD=1 bundle exec ruby pinky-cli/test/contract_test.rb"

  # What the levels were recorded of. As JSON, since Ruby 3.4 writes a Hash in another way than 3.3. No value is kept in
  # these searches, so the recording stays as it was before `keep:` (RFC 0016).
  def self.source = Digest::SHA256.hexdigest(File.read(MODULES) + JSON.generate(Contracts::BOUNDS.to_h.reject { |key, value| key == :kept && value.empty? }))

  def self.saved
    raise "no levels are recorded: #{FILE} isn't there.\n#{AGAIN}" unless File.exist?(FILE)

    @saved ||= JSON.parse(File.read(FILE)).tap do |held|
      raise "contract_modules.rb or the bounds changed since the levels were recorded.\n#{AGAIN}" unless held["source"] == source
    end.fetch("levels")
  end

  # Each rule that a proof leveled: what declares it, its sentence, its level, and the one Pinky expects.
  def self.of(proof)
    levels = proof.levels
    raise "a saved level can't say this: a rule fails, its time ran out, or the proof left inputs out.\nNext: check it for real in its test." \
      if levels.unsteady || proof.search.plays.any? || levels.rules.any? { |rule| !rule.pass? || rule.out_of_time }

    levels.rules.map { |rule| [rule.on.name, rule.sentence, rule.level.name, rule.expected.name] }
  end

  def self.record(checks) = File.write(FILE, "#{JSON.pretty_generate("source" => source, "levels" => checks.transform_values { |check| of(check.proof) })}\n")

  def check_with_saved_levels(mod)
    search = Internal::Search.run(mod, bounds: Contracts::BOUNDS)
    bounds = search.bounds
    rests_on = Internal::Levels::Search.new(steps: bounds.steps, per_kind: bounds.per_kind, states: search.states, exhausted: search.exhausted,
                                            covered: search.steps_covered, values: bounds.values, inputs: bounds.inputs, left_out: search.left_out)
    # A module without a rule has no level to save. If it gets a rule, the contract can't be made: the check has no level for it.
    rules = SavedLevels.saved.fetch(mod.name, []).map do |on, sentence, level, expected|
      guarantee(Object.const_get(on), sentence, level.to_sym, expected.to_sym, rests_on)
    end
    levels = Internal::Levels.new(rules:, vacuous: [], search: rests_on, unsteady: nil)
    Internal::Contract::Check.new(modules: [mod], search:, proof: Internal::Proof::Result.new(claims: [], search:, levels:, reached: Internal::Proof::Reached.new))
  end

  private

  def guarantee(on, sentence, level, expected, search)
    rules = on < Pinky::Aggregate ? [*on.invariants, on.machine].compact : on.postconditions
    made = rules.map do |rule|
      Internal::Levels::Guarantee.new(on:, rule:, level:, expected:, reason: nil, pinkys: false, accept: rule.accept, because: rule.because, search:, problems: [], notes: [], out_of_time: false)
    end
    made.find { |one| one.sentence == sentence } || raise("#{on} has no rule #{sentence.inspect}.\n#{AGAIN}")
  end
end
