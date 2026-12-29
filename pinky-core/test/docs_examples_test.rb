# frozen_string_literal: true

require "minitest/autorun"
require "prism"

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
    # An example that the line above doesn't read, such as an indented one, would never be checked.
    opening = page.lines.each_with_index.filter_map { |line, at| [at + 1, $1] if line =~ /^[ \t>]*(?:```+|~~~+)(.*)/ }.each_slice(2).map(&:first)
    unread = opening.reject { |line, tag| %w[text yaml sh].include?(tag.strip) || blocks.any? { |at, _| at == line } }
    assert_empty unread.map { |line, tag| "#{PAGE}:#{line}: ```#{tag}" }, "Start each Ruby example with ```ruby, at the start of the line"

    calls, code = blocks.partition { |_, block| block.match?(/^# (ok|refused)/) }

    refute_empty code
    cut = code.reject { |_, block| Prism.parse_success?(block) }
    assert_empty cut.map { |line, block| "#{PAGE}:#{line}: #{block.lines.first.strip}" }, "These examples aren't whole"
    lost = code.reject { |_, block| wanted = lines(block); files.any? { |file| file.each_cons(wanted.size).include?(wanted) } }
    assert_empty lost.map { |line, block| "#{PAGE}:#{line}: #{block.lines.first.strip}" }, "These examples aren't in #{APP.delete_prefix("#{ROOT}/")}.\n" \
      "Next: make the same change in the app's file, or correct the page"

    Pinky.from_empty do
      sailing = Crossings.schedule(name: "Morning", capacity: 4).value[:sailing_id]
      Crossings.schedule(name: "Noon", capacity: 1)
      pass = Passes.issue(rides: 5).value[:pass_id]
      Crossings.board_with_pass(sailing_id: sailing, pass_id: pass, passengers: 2)
      # Pinky checks these two at their first use, and the page shows no call of them.
      assert_predicate Crossings.sailings_with_room(passengers: 1), :ok?
      assert_predicate Cards.register(number: 19), :ok?
      scope = binding
      said = {}
      # A departure changes what the other calls answer, so it is made last.
      calls.sort_by { |_, block| block.lines.first.include?("depart") ? 1 : 0 }.each do |line, block|
        Crossings.depart(sailing_id: sailing) if block.lines.first.include?("depart")
        call, answer = block.strip.split("\n# ", 2)
        # Ruby 3.3 writes {:name=>"Morning"}, and the page what later ones write.
        got = scope.eval(call).inspect.gsub(/:(\w+)=>/, '\1: ')
        said["#{PAGE}:#{line}"] = "says #{answer}, and Pinky says #{got}" unless got == answer
      end
      assert_empty said
    end
  end
end
