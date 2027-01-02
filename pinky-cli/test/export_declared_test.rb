# frozen_string_literal: true

require "minitest/autorun"
require "pinky-cli"

# Which variables a spec declares, read from its text alone (RFC 0035, rule 4). A real declaration never reads as missing, and a
# name that only looks like one never counts.
class ExportDeclaredTest < Minitest::Test
  DECLARED = Pinky::Internal::CLI::Export::Every::Declared

  def spec(body) = "Text before the module.\n---- MODULE Passes ----\nEXTENDS Integers\n#{body}\nInit == TRUE\n====\nText after it.\n"
  def declared(body) = DECLARED.in("spec/Passes.tla", spec(body))

  def test_every_form_that_tla_allows
    { "VARIABLES pass, punchcard" => %w[pass punchcard], "VARIABLE pass,\n  punchcard" => %w[pass punchcard],
      "VARIABLE pass\nVARIABLE punchcard" => %w[pass punchcard], "VARIABLES pass \\* and\n  , (* one (* more *) *) punchcard" => %w[pass punchcard],
      "VARIABLES\n  pass ,\n  punchcard\n" => %w[pass punchcard] }.each do |body, names|
      assert_equal names, declared(body), body
    end
  end

  # Each is the twin of one above: punchcard is there, but not declared.
  def test_a_name_that_is_not_declared
    ["VARIABLES pass \\* , punchcard", "VARIABLES pass (* , punchcard *)", "VARIABLES pass\nPunch == \"VARIABLE punchcard\"", "VARIABLES pass\npunchcard == 1",
     "VARIABLES pass\n\\* VARIABLE punchcard", "VARIABLES pass\nPunch == \"a \\\" VARIABLE punchcard\""].each do |body|
      assert_equal %w[pass], declared(body), body
    end
    assert_equal %w[pass], DECLARED.in("spec/Passes.tla", "VARIABLE punchcard\n#{spec("VARIABLES pass")}VARIABLE card\n")
  end

  def test_what_can_not_be_told_apart_is_refused_with_the_file
    { spec("VARIABLES pass\n---- MODULE Inner ----\nVARIABLE punchcard\n====") => "a module inside it",
      "VARIABLES pass, punchcard\n====\n" => "no line that starts its module",
      spec("VARIABLES pass").sub("====", "") => "no line of ==== that ends its module",
      spec("VARIABLES pass (* punchcard") => "a comment that never ends",
      spec("VARIABLES pass\nTHEOREM ASSUME NEW VARIABLE punchcard PROVE TRUE") => "a VARIABLE in a proof" }.each do |text, words|
      error = assert_raises(Pinky::Internal::CLI::Failure) { DECLARED.in("spec/Passes.tla", text) }
      assert_match(/\APinky can't read which variables spec\/Passes\.tla declares: it has #{words}.*\.\nNext: correct that in spec\/Passes\.tla, then run pnk export tla again\.\z/, error.message)
    end
    error = assert_raises(Pinky::Internal::CLI::Failure) { DECLARED.in("spec/Passes.tla", spec("VARIABLES pass").b.sub("pass", "p\xFF")) }
    assert_match(/isn't text in UTF-8/, error.message)
  end
end
