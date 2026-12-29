# frozen_string_literal: true

require "minitest/autorun"

class GemspecTest < Minitest::Test
  GEMSPEC = Gem::Specification.load(File.expand_path("../pinky-core.gemspec", __dir__))

  def test_the_core_has_no_runtime_dependency
    assert_empty GEMSPEC.runtime_dependencies
  end

  def test_the_gem_ships_its_signatures
    assert_includes GEMSPEC.files, "sig/pinky/operation.rbs"
    assert_includes GEMSPEC.files, "sig/manifest.yaml"
  end

  # A gem can only package files of its own folder, so it holds a copy.
  def test_the_gem_ships_the_licence_of_the_repository
    assert_equal "MIT", GEMSPEC.license
    assert_includes GEMSPEC.files, "LICENSE"
    assert_equal File.read(File.expand_path("../../LICENSE", __dir__)), File.read(File.expand_path("../LICENSE", __dir__))
  end
end
