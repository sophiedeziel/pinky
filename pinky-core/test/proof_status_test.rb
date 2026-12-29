# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/proof"

# The proof doesn't walk a status in which the machine refuses the operation (#125; RFC 0004, RFC 0007). The call never
# reaches a guard or `decide` there, so no rule can break.
class ProofStatusTest < Minitest::Test
  # A door that only opens when shut. `reader` says how the app defines the status reader again, and `more` adds to the
  # aggregate.
  def self.gate(more: proc {}, reader: nil, through_a_flow: false)
    mod = Module.new do
      built = const_set(:Built, Class.new(Pinky::Event))
      opened = const_set(:Opened, Class.new(Pinky::Event))
      again = Module.new { define_method(:status) { instance_variable_get(:@status) } }
      door = const_set(:Door, Class.new(Pinky::Aggregate) {
        field :openings, Integer, min: 0
        invariant("a door that is shut was never opened") { |d| d.status == :open || d.openings == 0 }
        machine :status, refusal: :not_shut do
          on built, to: :shut
          on opened, from: :shut, to: :open
        end
        evolve do
          creates(built) { |_| new(openings: 0) }
          on(opened) { |d, _| d.with(openings: d.openings + 1) }
        end
        if reader == :define
          remove_method(:status)
          define_method(:status) { instance_variable_get(:@status) }
        end
        prepend again if reader == :prepend
        include again if reader == :include
        class_exec(&more)
      })
      build = const_set(:Build, Class.new(Pinky::Operation) { creates door; emits built; define_method(:decide) { |_| [built.new] } })
      open = const_set(:Open, Class.new(Pinky::Operation) {
        changes door
        emits opened
        define_method(:decide) { |_, _| [opened.new] }
      })
      extend Pinky::Module
      if through_a_flow
        const_set(:BuildOpen, Class.new(Pinky::Flow) { part build; part open })
        exposes :build_open
        exposes :open, to: :flows
      else
        exposes :build, :open
      end
    end
    # A flow finds the module of each part by its name. Each app has its own, since Ruby may still hold an earlier one.
    Object.const_set(:"StatusGate#{mod.object_id}", mod)
  end

  SENTENCE = "a door that is shut was never opened"

  def claim(mod) = Pinky::Internal::Proof.run(mod).claims.find { |one| one.rule.respond_to?(:sentence) && one.rule.sentence == SENTENCE }
  def paths(claim) = claim.steps.find { |step| step.operation.name.end_with?("::Open") }.paths

  # Ruby looks in the class before what it includes, so an included module can't change the reader: the status is skipped
  # as without it. One included before the machine is refused as the app loads.
  def test_a_status_the_machine_refuses_is_not_walked
    plain, included = [nil, :include].map { |reader| claim(self.class.gate(reader:)) }
    own = claim(self.class.gate(reader: :define))

    assert_predicate plain, :proved?
    assert_equal paths(plain), paths(included)
    assert_operator paths(plain), :<, paths(own)
  end

  # With a reader of its own, the app says which status a state has, so the proof asks in every one.
  def test_a_reader_of_the_apps_own_keeps_every_status
    defined, prepended = %i[define prepend].map { |reader| claim(self.class.gate(reader:)) }

    assert_predicate defined, :proved?
    assert_equal paths(defined), paths(prepended)
    assert_operator paths(claim(self.class.gate)), :<, paths(prepended)
  end

  # The prover's limit of questions on a path is passed only when the two invariants are both assumed of a shut door's
  # opposite, open, in which the door is never opened. No rule can break there, so that gap is gone.
  def test_a_gap_only_in_a_refused_status_goes_away
    more = proc do
      invariant("open, not one of the first numbers") { |d| d.status == :shut || (1..120).all? { |n| d.openings != n * 2 } }
      invariant("open, not one of the next numbers") { |d| d.status == :shut || (121..240).all? { |n| d.openings != n * 2 } }
    end
    skipped, walked = [nil, :define].map { |reader| claim(self.class.gate(more:, reader:)) }

    assert_empty skipped.steps.flat_map(&:gaps)
    refute_empty walked.steps.flat_map(&:gaps)
  end

  # A flow's part is judged as its operation. The machine's line without from: creates, so it gives no status to start from.
  def test_a_part_of_a_flow_is_judged_from_the_statuses_that_allow_it
    never = proc { invariant("never opened") { |d| d.openings == 0 } }
    broken = self.class.gate(more: never, through_a_flow: true)
    claim = Pinky::Internal::Proof.run(broken).claims.find { |one| one.rule.sentence == "never opened" }

    assert_includes claim.steps.flat_map(&:findings).map(&:kind), :counterexample
    kept, walked = [nil, :define].map { |reader| self.claim(self.class.gate(reader:, through_a_flow: true)) }
    assert_predicate kept, :proved?
    assert_operator paths(kept), :<, paths(walked)
  end
end
