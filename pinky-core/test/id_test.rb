# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "pinky"

class IdTest < Minitest::Test
  def test_an_app_does_not_build_an_id
    assert_raises(NoMethodError) { Pinky::Id.new("p1") }
  end

  def test_ids_compare_by_value
    assert_equal Pinky::Internal.id(:pass, "p1"), Pinky::Internal.id(:pass, "p1")
    assert_equal Pinky::Internal.id(:pass, "p1").hash, Pinky::Internal.id(:pass, "p1").hash
    refute_equal Pinky::Internal.id(:pass, "p1"), Pinky::Internal.id(:pass, "p2")
    refute_equal Pinky::Internal.id(:pass, "p1"), "p1"
  end

  def test_ids_of_two_kinds_are_never_equal
    pass, sailing = Pinky::Internal.id(:pass, "1"), Pinky::Internal.id(:sailing, "1")

    refute_equal pass, sailing
    assert_equal 2, { pass => 1, sailing => 2 }.size
    # Or a search that keeps its calls by their ids gets several times slower.
    refute_equal pass.hash, sailing.hash
  end

  # Ruby's hashes differ from one process to the next, so an id must not bring its own along.
  def test_an_id_from_another_process_is_found_in_a_hash
    lib = File.expand_path("../lib", __dir__)
    dumped, status = Open3.capture2(RbConfig.ruby, "-I#{lib}", "-e", 'require "pinky"; $stdout.binmode.write(Marshal.dump(Pinky::Internal.id(:pass, "p1")))', binmode: true)

    assert_predicate status, :success?
    assert_equal 1, { Pinky::Internal.id(:pass, "p1") => 1 }[Marshal.load(dumped)]
  end

  def test_an_id_is_immutable
    assert_predicate Pinky::Internal.id(:pass, "p1"), :frozen?
  end
end
