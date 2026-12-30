# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/exported"

# Pinky's own example app, laid out in files as an app is: each of its exports is read back by Pinky and checked by TLC.
class ExportExampleTest < Minitest::Test
  include Exported

  FERRY = File.expand_path("../../pinky-cli/test/support/ferry", __dir__)
  require "#{FERRY}/app.rb"

  def exported(mod, name) = TLA::Export.of(mod.const_get(name), Pinky::Internal::Layout.modules, folder: FERRY)

  def test_every_aggregate_is_exported_whole_and_keeps_its_rules
    java = real_java(as_it_is: true)
    { Crossings => :Sailing, Passes => :Pass }.each do |mod, name|
      export = exported(mod, name)

      assert_empty export.gaps
      assert_nil broken(java, export, steps: 4)
    end
  end

  # Without Java: what a person reads first.
  def test_a_full_sailing_departs_in_the_same_step
    sailing = exported(Crossings, :Sailing)

    assert_equal "Crossings", sailing.name
    assert_match(/\.status = IF passengers = before\[sailing_id\]\.capacity - before\[sailing_id\]\.aboard\s+THEN "departed"\s+ELSE before\[sailing_id\]\.status\]/,
                 definition(sailing, "Board_after"))
    assert_match(/^  \\\* everyone boarding has a place\n  \/\\ full:: /, sailing.tla)
    # The sailing doesn't exist before OpenWithPass, and its rule says so.
    assert_match(/sailing_after\[first_sailing_id\]\.aboard = passengers\z/, definition(sailing, "OpenWithPass_ensures"))
  end
end
