# frozen_string_literal: true

require_relative "../pinky-core/lib/pinky/version"

Gem::Specification.new do |spec|
  spec.name = "pinky-tla"
  spec.version = Pinky::VERSION
  spec.authors = ["Sophie Déziel"]
  spec.summary = "Checks an app against its TLA+ spec, for development only. An app without a spec doesn't need it."
  spec.homepage = "https://github.com/sophiedeziel/pinky"
  # tla2tools/ keeps its own licences, which its README lists.
  spec.licenses = ["MIT", "EPL-2.0", "Apache-2.0", "BSD-3-Clause"]
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir["{lib,libexec,sig,tla2tools}/**/*", "LICENSE", base: __dir__].select { |file| File.file?(File.join(__dir__, file)) }

  # Every library has the same version (RFC 0005).
  spec.add_dependency "pinky-core", Pinky::VERSION
  # prism reads the source of a guard, to see which fields it may read. Ruby comes with both, and Bundler gives only what is
  # declared. Pinky doesn't load rexml any more (#547): only a test does, to show what it would break.
  spec.add_dependency "prism", ">= 0.19"
  spec.add_dependency "rexml", ">= 3.3.9"
end
