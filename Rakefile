# frozen_string_literal: true

require_relative "tasks/tests"
require_relative "tasks/types"

# A library is a top-level folder with a gemspec of the same name (RFC 0005).
libraries = Dir["*/*.gemspec"].map { |gemspec| File.dirname(gemspec) }.sort
abort "No library found: expected a top-level folder with a gemspec." if libraries.empty?

namespace :test do
  libraries.each do |library|
    desc "Run the tests of #{library}"
    task(library) { Tests.new(library).run }
  end
end

desc "Run the tests of every library"
task(:test) { Tests.new(*libraries).run }

desc "Check the types of every library (RFC 0010)"
task :types do
  sh "bundle", "exec", "steep", "check", "--no-daemon", "--log-level=fatal"
  libraries.each { |library| Types.new(library).check }
  # An app's type checker loads what sig/manifest.yaml lists, and nothing that the Steepfile names (#106). pinky-cli's
  # signatures don't load this way yet.
  sh "bundle", "exec", "rbs", "-r", "pinky-core", "validate"
  sh "bundle", "exec", "rbs", "-r", "pinky-tla", "validate"
end

task default: :test
