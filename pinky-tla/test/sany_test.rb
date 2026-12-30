# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

class SANYTest < Minitest::Test
  include Programs

  def spec(body) = write("Ferry.tla", "---- MODULE Ferry ----\n#{body}\n====\n")
  def xml(java, body) = TLA::SANY.new(java).xml(spec(body))

  def test_output_that_is_not_whole_is_no_answer
    assert_equal "<modules></modules>\n", xml(pretend("echo '<modules></modules>'"), "")
    assert_no_answer(/isn't whole/) { xml(pretend("echo '<modules><context>'"), "") }
    assert_no_answer(/isn't whole/) { xml(pretend("exit 0"), "") }
  end

  def test_a_crash_is_no_answer
    assert_no_answer(/exit code 1\):\n  Exception in thread/) { xml(pretend("echo 'Exception in thread main' >&2; exit 1"), "") }
    assert_no_answer(/killed by signal 9/) { xml(pretend("echo '<modules></modules>'; kill -9 $$"), "") }
  end

  def test_with_java_a_spec_is_read_with_what_it_uses
    java = real_java(as_it_is: true)
    write("Harbour.tla", "---- MODULE Harbour ----\nPlaces == 5\n====\n")
    found = xml(java, %(EXTENDS Harbour\nName == "é 🚢"))

    assert_includes found, "<uniquename>Places</uniquename>"
    assert_includes found, "<StringValue>é &#128674;</StringValue>"
  end

  def test_with_java_a_mistake_is_shown_with_its_line
    java = real_java(as_it_is: true)

    assert_no_answer(/line 3, column 1/) { xml(java, "A ==\nB == 1") }
    assert_no_answer(/Unknown operator: `Places'/) { xml(java, "A == Places") }
  end

  # XML can't hold it. SANY says so, and not where it is.
  def test_with_java_a_form_feed_is_refused_with_its_line_and_a_tab_is_read
    java = real_java(as_it_is: true)

    assert_no_answer(/such as a form feed, at Ferry\.tla:3\.$/) { xml(java, "\nPage == \"a\\fb\"\nOther == \"a\\\\fb\"") }
    assert_includes xml(java, 'Tab == "a\tb"' + "\nOther == \"a\\\\fb\""), "<uniquename>Tab</uniquename>"
  end
end
