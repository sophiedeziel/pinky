# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# Reading SANY's XML. Nothing but one whole element is ever read as an answer, and nothing that SANY doesn't write.
class XMLTest < Minitest::Test
  include Programs

  def read(xml) = TLA::XML.read(xml)

  # An element as its name, its text and its children.
  def plain(element) = [element.name, element.text, element.children.map { |child| plain(child) }]

  def test_elements_texts_and_comments_are_read_in_their_order
    xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<modules>a<one>é &#128674; &lt;&amp;&gt;</one>b<two/><pre-comments><![CDATA[(* 1 < 2 && [x] *)]]></pre-comments></modules>\n"
    found = read(xml)

    assert_equal ["modules", "ab", [["one", "é 🚢 <&>", []], ["two", "", []], ["pre-comments", "(* 1 < 2 && [x] *)", []]]], plain(found)
    assert_equal [Encoding::UTF_8], [found, *found.children].flat_map { |one| [one.name.encoding, one.text.encoding] }.uniq
  end

  # A spec may have a long text.
  def test_a_long_text_is_read_whole
    assert_equal "<&" * 20_000, read("<modules>#{"&lt;&amp;" * 20_000}</modules>").text
    assert_equal 20_000, read("<modules>#{"<a>&lt;</a>" * 20_000}</modules>").children.size
  end

  # REXML, which read SANY's XML before, let an empty file and a second element that is empty pass, on some versions or on all.
  BROKEN = {
    "an empty file" => "", "only blanks" => " \n", "only the first line" => "<?xml version=\"1.0\"?>\n",
    "a second element" => "<modules></modules><modules/>", "a second element after an empty one" => "<modules/><modules/>", "a second element with an end" => "<modules></modules><modules></modules>",
    "cut after an entry" => "<modules><a>x</a>", "cut inside a tag" => "<modules><a", "cut inside a text" => "<modules><a>x", "cut inside a comment" => "<modules><a><![CDATA[x",
    "another end" => "<modules><a>x</b></modules>", "an end too many" => "<modules></modules></modules>", "a text after the end" => "<modules></modules>x"
  }.freeze

  def test_anything_but_one_whole_element_is_no_answer
    BROKEN.each do |what, xml|
      message = assert_no_answer(/\ASANY's XML couldn't be read: ./) { flunk "#{what} is read as #{plain(read(xml))}" }
      refute_match(/NoMethodError|undefined method/, message, what)
    end
    assert_no_answer(/: it has 2 elements at its top, and not one\.$/) { read(BROKEN["a second element"]) }
  end

  # What SANY never writes is refused by its name, and never read as empty. REXML, which read it before, let most of these pass (#547).
  # Each has its twin, without what is refused, which reads.
  ODD = {
    "a comment" => ["<modules><!-- x -->a</modules>", "<modules>a</modules>"],
    "a declaration" => ["<!DOCTYPE modules><modules/>", "<modules/>"],
    "a processing instruction" => ["<modules><?pi x?></modules>", "<modules></modules>"],
    "an attribute" => ["<modules><a b=\"1\">x</a></modules>", "<modules><a>x</a></modules>"],
    "the entity &nbsp;, which XML doesn't define" => ["<modules>&nbsp;</modules>", "<modules>&amp;</modules>"],
    "an & that starts no entity" => ["<modules>a & b</modules>", "<modules>a &amp; b</modules>"],
    "the character &#0;" => ["<modules>&#0;</modules>", "<modules>&#48;</modules>"],
    "isn't a version, then UTF-8 and standalone" => ["<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><modules/>", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?><modules/>"],
    "isn't a version, then" => ["<?xml encoding=\"UTF-8\"?><modules/>", "<?xml version=\"1.0\"?><modules/>"],
    "it isn't UTF-8" => ["<modules>\xE9</modules>".b, "<modules>\u00E9</modules>"],
    "]]> in a text" => ["<modules>a]]>b</modules>", "<modules>a]]&gt;b</modules>"],
    "a text outside its element" => ["\uFEFF<modules/>", " \n<modules/>\n"]
  }.freeze

  def test_what_sany_never_writes_is_refused_by_its_name
    ODD.each do |named, (odd, twin)|
      assert_no_answer(/\ASANY's XML couldn't be read: .*#{Regexp.escape(named)}/) { flunk "#{named} is read as #{plain(read(odd))}" }
      assert_equal "modules", read(twin).name, named
    end
  end

  # As REXML gave it: a line break in a text is "\n", and one in a CDATA stays as it is.
  def test_line_breaks_are_as_before
    assert_equal ["modules", "a\nb\nc\r", [["pre-comments", "x\r\ny", []]]], plain(read("<modules>a\r\nb\rc&#13;<pre-comments><![CDATA[x\r\ny]]></pre-comments></modules>"))
  end
end
