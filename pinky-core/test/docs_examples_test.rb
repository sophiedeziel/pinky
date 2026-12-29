# frozen_string_literal: true

require "minitest/autorun"

# The Ruby on the keyword page is code of the app in support/docs, so an example can't drift from an app that loads.
class DocsExamplesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PAGE = "docs/reference/keywords.md"
  APP = File.expand_path("support/docs", __dir__)

  def lines(text) = text.lines.map(&:strip).reject(&:empty?)

  def test_each_ruby_example_is_in_the_app
    require "#{APP}/app"
    files = Dir["#{APP}/app/**/*.rb"].map { |file| lines(File.read(file)) }
    page = File.read("#{ROOT}/#{PAGE}")
    blocks = page.to_enum(:scan, /^```ruby\n(.*?)^```/m).map { [page[0...$~.begin(0)].count("\n") + 1, $1] }
    calls, code = blocks.partition { |_, block| block.match?(/^# (ok|refused)/) }

    refute_empty code
    lost = code.reject { |_, block| wanted = lines(block); files.any? { |file| file.each_cons(wanted.size).include?(wanted) } }
    assert_empty lost.map { |line, block| "#{PAGE}:#{line}: #{block.lines.first.strip}" }, "These examples aren't in #{APP.delete_prefix("#{ROOT}/")}"

    Pinky.from_empty do
      sailing = Crossings.schedule(name: "Morning", capacity: 4).value[:sailing_id]
      Crossings.schedule(name: "Noon", capacity: 1)
      pass = Passes.issue(rides: 5).value[:pass_id]
      Crossings.board_with_pass(sailing_id: sailing, pass_id: pass, passengers: 2)
      scope = binding
      said = {}
      # A departure changes what the other calls answer, so it is made last.
      calls.sort_by { |_, block| block.include?("depart") ? 1 : 0 }.each do |line, block|
        Crossings.depart(sailing_id: sailing) if block.include?("depart")
        call, answer = block.strip.split("\n# ")
        got = scope.eval(call).inspect
        said["#{PAGE}:#{line}"] = "says #{answer}, and Pinky says #{got}" unless got == answer
      end
      assert_empty said
    end
  end
end
