# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

class VersionTest < Minitest::Test
  def test_the_core_has_a_valid_gem_version
    assert Gem::Version.correct?(Pinky::VERSION)
  end
end
