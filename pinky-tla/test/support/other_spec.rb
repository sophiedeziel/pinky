# frozen_string_literal: true

require_relative "connected"

# Every kind of thing that the other spec's files can hold. The export of Desk uses it, names it as not checked, or refuses it with its place.
# A kind that isn't in one of the tables and that Pinky doesn't know is refused.
#
# Each test file has the table of its own kinds, ROWS, and runs all of it. So a row is in the file that runs it, and none is left between two.
module OtherSpec
  include Connected

  DECLARED = "VARIABLES pass\n"
  RULED = "\nWithin_steps =="
  EXTENDED = "EXTENDS Integers, TLC\n"
  ANY = "\\A pass_id \\in DOMAIN pass : pass[pass_id].rides"
  USED = "Req == INSTANCE PassesRequirements\n"
  Row = Data.define(:tla, :cfg, :more, :files, :changes, :says, :rule) do
    def initialize(says:, tla: {}, cfg: {}, more: "", files: {}, changes: {}, rule: nil) = super
  end
  UNLISTED = /Nothing uses these and no \.cfg lists them, so nothing checks what they say: %s\./

  # What the tables are written with.
  module Files
    def requirements(body, variables = "pass") = { "PassesRequirements" => "---- MODULE PassesRequirements ----\nEXTENDS Integers\nVARIABLES #{variables}\n#{body}\n====\n" }
    def helper(body) = { "Helper" => "---- MODULE Helper ----\nEXTENDS Integers\n#{body}\n====\n" }
  end

  def self.included(tests)
    super
    tests.extend(Files)
  end

  # What it says is :used (with the rule that Desk's .cfg then lists, if any), a String or a Regexp that a note has, or [Regexp] for a refusal.
  def assert_rows(rows)
    real_java
    rows.each do |name, row|
      if row.says.is_a?(Array)
        assert_no_answer(row.says.first) { desk(row) }
        next
      end
      export = desk(row)
      notes = export.notes.take_while { |note| !note.start_with?("What other modules do is here") }

      assert_equal ["spec/Passes.tla"], export.uses, name
      row.says == :used ? assert_empty(notes, name) : assert(notes.any? { |note| row.says === note }, "#{name}: #{notes}")
      refute_match(/Nothing uses these/, notes.join, name) unless row.says.is_a?(Regexp) && row.says.source.include?("Nothing uses these")
      refute_match(/Postconditions/, notes.join, name) unless row.says.is_a?(Regexp) && row.says.source.include?("Postconditions")
      notes.each { |note| assert_includes export.tla.gsub(/\n\\\*\s*/, " "), note.split.first(6).join(" "), name }
      assert_match(/^  #{row.rule}$/, export.cfg, name) if row.rule
    end
  end

  def desk(row)
    FileUtils.rm_rf(path("spec"))
    changes = row.changes == :rich ? RICH : row.changes
    row.files.each { |name, text| write("spec/#{name}.tla", text) }
    cfg = row.more.empty? ? row.cfg : { **row.cfg, /\z/ => row.more }
    exports(row.changes == :rich ? "Passes::Holder" : "Passes::Pass", "Desk::Till", changes:, edits: { "Passes.tla" => row.tla, "Passes.cfg" => cfg })
  end
end
