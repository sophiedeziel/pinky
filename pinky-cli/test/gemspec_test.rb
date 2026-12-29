# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

class CliGemspecTest < Minitest::Test
  FOLDER = File.expand_path("..", __dir__)
  GEMSPEC = Gem::Specification.load("#{FOLDER}/pinky-cli.gemspec")

  # RFC 0005: one version for every library, and each depends on the others at exactly that one.
  def test_it_needs_the_core_at_its_own_version
    core = GEMSPEC.runtime_dependencies.find { |dependency| dependency.name == "pinky-core" }

    assert_equal Pinky::VERSION, GEMSPEC.version.to_s
    assert_equal Gem::Requirement.new("= #{Pinky::VERSION}"), core.requirement
  end

  def test_the_gem_ships_pnk_and_every_file_of_the_template
    assert_equal ["pnk"], GEMSPEC.executables
    template = Dir.glob("#{FOLDER}/template/**/*", File::FNM_DOTMATCH).select { |file| File.file?(file) }.map { |file| file.delete_prefix("#{FOLDER}/") }

    refute_empty template
    assert_empty template - GEMSPEC.files
  end

  def test_the_gem_ships_the_licence_of_the_repository
    assert_includes GEMSPEC.files, "LICENSE"
    assert_equal File.read("#{FOLDER}/../LICENSE"), File.read("#{FOLDER}/LICENSE")
  end
end
