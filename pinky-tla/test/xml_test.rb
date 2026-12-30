# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# Reading SANY's XML in a process of its own. Nothing but one whole element is ever read as an answer.
class XMLTest < Minitest::Test
  include Programs

  def read(xml) = TLA::XML.read(xml, timeout: 60)

  # An element as its name, its text and its children.
  def plain(element) = [element.name, element.text, element.children.map { |child| plain(child) }]

  def test_elements_texts_and_comments_are_read_in_their_order
    xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<modules>a<one>é &#128674; &lt;&amp;&gt;</one>b<two/><pre-comments><![CDATA[(* 1 < 2 && [x] *)]]></pre-comments></modules>\n"
    found = read(xml)

    assert_equal ["modules", "ab", [["one", "é 🚢 <&>", []], ["two", "", []], ["pre-comments", "(* 1 < 2 && [x] *)", []]]], plain(found)
    assert_equal [Encoding::UTF_8], [found, *found.children].flat_map { |one| [one.name.encoding, one.text.encoding] }.uniq
  end

  # REXML has limits meant for a stranger's XML, and a spec may have a long text.
  def test_a_long_text_is_read_whole
    assert_equal "<&" * 20_000, read("<modules>#{"&lt;&amp;" * 20_000}</modules>").text
    assert_equal 20_000, read("<modules>#{"<a>&lt;</a>" * 20_000}</modules>").children.size
  end

  # REXML refuses most of these by itself. An empty file and a second element that is empty pass its stream parser, on some versions or on all.
  BROKEN = {
    "an empty file" => "", "only blanks" => " \n", "only the first line" => "<?xml version=\"1.0\"?>\n",
    "a second element" => "<modules></modules><modules/>", "a second element after an empty one" => "<modules/><modules/>", "a second element with an end" => "<modules></modules><modules></modules>",
    "cut after an entry" => "<modules><a>x</a>", "cut inside a tag" => "<modules><a", "cut inside a text" => "<modules><a>x", "cut inside a comment" => "<modules><a><![CDATA[x",
    "another end" => "<modules><a>x</b></modules>", "an end too many" => "<modules></modules></modules>", "a text after the end" => "<modules></modules>x"
  }.freeze

  def test_anything_but_one_whole_element_is_no_answer
    BROKEN.each do |what, xml|
      message = assert_no_answer(/\ASANY's XML couldn't be read \(exit code 1\): ./) { flunk "#{what} is read as #{plain(read(xml))}" }
      refute_match(/NoMethodError|undefined method/, message, what)
    end
    assert_no_answer(/: it has 2 elements at its top, and not one$/) { read(BROKEN["a second element"]) }
  end
end
