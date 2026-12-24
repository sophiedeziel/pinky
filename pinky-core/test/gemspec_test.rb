# frozen_string_literal: true

require "minitest/autorun"

class GemspecTest < Minitest::Test
  def test_the_core_has_no_runtime_dependency
    gemspec = Gem::Specification.load(File.expand_path("../pinky-core.gemspec", __dir__))

    assert_empty gemspec.runtime_dependencies
  end
end
