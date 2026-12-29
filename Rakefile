# frozen_string_literal: true

require "rake/testtask"
require_relative "tasks/types"

# A library is a top-level folder with a gemspec of the same name (RFC 0005).
libraries = Dir["*/*.gemspec"].map { |gemspec| File.dirname(gemspec) }.sort
abort "No library found: expected a top-level folder with a gemspec." if libraries.empty?

namespace :test do
  libraries.each do |library|
    Rake::TestTask.new(library) do |t|
      t.description = "Run the tests of #{library}"
      t.libs = ["#{library}/lib", "#{library}/test"]
      t.pattern = "#{library}/test/**/*_test.rb"
      t.warning = true
    end
  end
end

desc "Run the tests of every library"
task test: libraries.map { |library| "test:#{library}" }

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
