# frozen_string_literal: true

require "bundler"
require_relative "tasks/tests"
require_relative "tasks/types"

# A library is a top-level folder with a gemspec of the same name (RFC 0005).
libraries = Dir["*/*.gemspec"].map { |gemspec| File.dirname(gemspec) }.sort
abort "No library found: expected a top-level folder with a gemspec." if libraries.empty?

# At the same time, since each one is a Ruby of its own.
desc "Load each library with only the gems that its gemspec declares (RFC 0005)"
multitask alone: libraries.map { |library| "alone:#{library}" }

namespace :alone do
  libraries.each do |library|
    # Without what bundle exec sets, which gives the gems of every library. Given to the new Ruby alone: with_unbundled_env
    # changes this process's own ENV, and these run at the same time.
    task(library) { system(Bundler.unbundled_env, RbConfig.ruby, "tasks/alone.rb", library, unsetenv_others: true) || exit(1) }
  end
end

namespace :test do
  libraries.each do |library|
    desc "Run the tests of #{library}"
    task(library => "alone:#{library}") { Tests.new(library).run }
  end
end

desc "Run the tests of every library"
task(test: :alone) { Tests.new(*libraries).run }

desc "Ask the real Java and the real prover again for what the tests have recorded, and compare. It needs a Java, 11 or later"
task :recorded do
  ENV["RECORDED"] = "compare"
  ENV["TEST"] ||= "pinky-tla/test/**/*_test.rb,pinky-cli/test/{contract,export,spec,spec_fairness,check_conformance}_test.rb"
  Tests.new(*libraries).run
end

desc "Check the types of every library (RFC 0010)"
task :types do
  sh "bundle", "exec", "steep", "check", "--no-daemon", "--log-level=fatal"
  libraries.each { |library| Types.new(library).check }
  # An app's type checker loads what sig/manifest.yaml lists, and nothing that the Steepfile names (#106). A manifest can't
  # name another library of ours, so an app loads those that the gemspec declares too.
  libraries.each do |library|
    needed = Gem::Specification.load("#{library}/#{library}.gemspec").runtime_dependencies.map(&:name) & libraries
    sh "bundle", "exec", "rbs", *[*needed, library].flat_map { |name| ["-r", name] }, "validate"
  end
end

task default: :test
