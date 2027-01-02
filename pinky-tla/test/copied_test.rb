# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# RFC 0036, rule 7: a spec that has another module's records, or one of its parts written out, uses that module's spec when it is there.
# The specs are written here as Pinky reads them, so no Java is needed.
class CopiedTest < Minitest::Test
  include Programs

  Spec = TLA::Spec
  HOMES = %w[Desk Mall Passes].freeze
  KINDS = [TLA::Connection::Links::Owned.new(home: "Desk", name: "till"), TLA::Connection::Links::Owned.new(home: "Passes", name: "pass"),
           TLA::Connection::Links::Owned.new(home: "Mall", name: "visit")].freeze

  def unit(name, variables: {}, definitions: {}, uses: [])
    true_value = Spec::Expression.new(form: :operator, value: "TRUE", parts: [], definitions: [], line: 0)
    Spec::Unit.new(name:, extends: [], constants: {}, variables:, assumptions: [],
                   definitions: definitions.map { |one, line| Spec::Definition.new(name: one, parameters: [], body: true_value, comment: nil, line:) },
                   instances: uses.map { |other| Spec::Instance.new(name: other, of: other, with: {}, line: 3) })
  end

  # What Desk.tla has of the modules whose spec is in spec/, as Pinky reads it with `others`, the specs that it uses.
  def copied(desk, *others, there: %w[Desk Passes])
    there.each { |name| write("spec/#{name}.tla", "") }
    spec = Spec.new(name: "Desk", modules: [desk, *others].to_h { |one| [one.name, one] }, left_out: [])
    TLA::Connection::Links.new(spec, HOMES, KINDS).copied(path("spec"))
  end

  # #521: a copy of passes that tries fewer rides than Passes.tla. What it tries doesn't matter: the copy is refused.
  def test_a_copy_of_the_records_of_a_spec_that_is_there
    desk = unit("Desk", variables: { "till" => 16, "passes_pass" => 17 }, definitions: { "Passes_Pass_rides_tried" => 30 })

    assert_equal [["Desk", 17, "Passes", "passes_pass, the records of Passes::Pass"]], copied(desk)
  end

  def test_the_records_of_a_spec_that_it_uses
    desk = unit("Desk", variables: { "till" => 16, "passes_pass" => 17 }, uses: ["Passes"])

    assert_empty copied(desk, unit("Passes", variables: { "pass" => 5 }))
  end

  # Adding only the INSTANCE isn't enough: a copy of a part of Passes, kept beside it, is still refused, whether an action uses it or not.
  def test_a_copy_of_a_part_kept_beside_the_spec_that_it_uses
    stale = unit("Desk", variables: { "till" => 16, "passes_pass" => 17 }, definitions: { "Passes_UseRide_allowed" => 40, "Passes_TopUp" => 41 }, uses: ["Passes"])
    clean = unit("Desk", variables: { "till" => 16, "passes_pass" => 17 }, definitions: { "Passes_TopUp" => 41 }, uses: ["Passes"])
    passes = unit("Passes", variables: { "pass" => 5 })

    assert_equal [["Desk", 40, "Passes", "Passes_UseRide_allowed, a part of Passes written out, beside what Passes.tla says of it"]], copied(stale, passes)
    assert_empty copied(clean, passes)
  end

  def test_a_part_written_out_without_the_records
    desk = unit("Desk", variables: { "till" => 16 }, definitions: { "Passes_UseRide_allowed" => 40, "Passes_UseRide_after" => 44 })

    assert_equal [["Desk", 40, "Passes", "Passes_UseRide_allowed, a part of Passes written out"], ["Desk", 44, "Passes", "Passes_UseRide_after, a part of Passes written out"]],
                 copied(desk)
  end

  # Rule 8: without a spec of Passes, its records and parts stay in Desk.tla.
  def test_a_part_written_out_when_the_other_module_has_no_spec
    desk = unit("Desk", variables: { "till" => 16, "passes_pass" => 17 }, definitions: { "Passes_UseRide_allowed" => 40 })

    assert_empty copied(desk, there: ["Desk"])
  end

  # Any other definition named after Passes is Desk's own.
  def test_a_definition_of_its_own_named_after_another_module
    own = unit("Desk", variables: { "till" => 16 }, definitions: { "Passes_Note" => 20, "Passes_TopUp" => 21 })
    ghost = unit("Desk", variables: { "till" => 16 }, definitions: { "Passes_Ghost_allowed" => 20 })

    assert_empty copied(own)
    assert_equal [["Desk", 20, "Passes", "Passes_Ghost_allowed, a part of Passes written out"]], copied(ghost)
  end

  # Desk uses Mall, which uses Passes: Desk reaches Passes through Mall's INSTANCE.
  def test_a_spec_reached_through_a_third_one
    desk = unit("Desk", variables: { "till" => 16, "passes_pass" => 17 }, uses: ["Mall"])
    mall = unit("Mall", variables: { "visit" => 5, "passes_pass" => 6 }, uses: ["Passes"])
    without = unit("Mall", variables: { "visit" => 5, "passes_pass" => 6 })

    assert_empty copied(desk, mall, unit("Passes", variables: { "pass" => 5 }), there: %w[Desk Mall Passes])
    assert_equal [["Desk", 17, "Passes", "passes_pass, the records of Passes::Pass"], ["Mall", 6, "Passes", "passes_pass, the records of Passes::Pass"]],
                 copied(desk, without, there: %w[Desk Mall Passes])
  end

  # Two specs written before the code, each with the other's records: both are refused.
  def test_two_specs_that_have_each_other_s_records
    passes = unit("Passes", variables: { "pass" => 5, "desk_till" => 6 })
    spec = Spec.new(name: "Passes", modules: { "Passes" => passes }, left_out: [])
    write("spec/Desk.tla", "")

    assert_equal [["Desk", 17, "Passes", "passes_pass, the records of Passes::Pass"]], copied(unit("Desk", variables: { "till" => 16, "passes_pass" => 17 }))
    assert_equal [["Passes", 6, "Desk", "desk_till, the records of Desk::Till"]], TLA::Connection::Links.new(spec, HOMES, KINDS).copied(path("spec"))
  end

  def test_the_message_names_each_line_and_the_export_to_run
    copied = [["Desk", 17, "Passes", "passes_pass, the records of Passes::Pass"], ["Desk", 40, "Passes", "Passes_UseRide_allowed, a part of Passes written out"]]
    error = assert_raises(TLA::NoAnswer) { TLA::Connection.refuse_copies(copied, ->(name) { "spec/#{name}.tla" }, []) }

    assert_equal <<~TEXT.chomp, error.message
      spec/Desk.tla has records or parts of Passes, and doesn't use spec/Passes.tla, so it checks its own copy of passes instead of what Passes does.
        spec/Desk.tla:17: passes_pass, the records of Passes::Pass.
        spec/Desk.tla:40: Passes_UseRide_allowed, a part of Passes written out.
      Next: export Desk again into another folder. Then put that file in the place of spec/Desk.tla, with what you changed there by hand.
    TEXT
    assert_nil TLA::Connection.refuse_copies([], ->(name) { name }, [])
    beside = [["Desk", 40, "Passes", "Passes_UseRide_allowed, a part of Passes written out, beside what Passes.tla says of it"]]
    error = assert_raises(TLA::NoAnswer) { TLA::Connection.refuse_copies(beside, ->(name) { "spec/#{name}.tla" }, []) }
    assert_equal <<~TEXT.chomp, error.message
      spec/Desk.tla uses spec/Passes.tla, and still has its own copy of parts of Passes, which can say something else than what Passes does.
        spec/Desk.tla:40: Passes_UseRide_allowed, a part of Passes written out, beside what Passes.tla says of it.
      Next: export Desk again into another folder. Then put that file in the place of spec/Desk.tla, with what you changed there by hand.
    TEXT
  end
end
