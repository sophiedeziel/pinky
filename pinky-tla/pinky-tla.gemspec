# frozen_string_literal: true

require_relative "../pinky-core/lib/pinky/version"

Gem::Specification.new do |spec|
  spec.name = "pinky-tla"
  spec.version = Pinky::VERSION
  spec.authors = ["Sophie Déziel"]
  spec.summary = "Checks an app against its TLA+ spec, for development only. An app without a spec doesn't need it."
  spec.homepage = "https://github.com/sophiedeziel/pinky"
  # Only Pinky's own files: TLC, SANY and Java are installed apart (RFC 0031).
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir["{lib,libexec,sig}/**/*", "LICENSE", base: __dir__].select { |file| File.file?(File.join(__dir__, file)) }

  # Every library has the same version (RFC 0005).
  spec.add_dependency "pinky-core", Pinky::VERSION
  # The source of a guard, to see which fields it may read, and SANY's XML. Ruby comes with both, and Bundler gives only what is declared.
  spec.add_dependency "prism", ">= 0.19"
  spec.add_dependency "rexml", ">= 3.3.9"
end
