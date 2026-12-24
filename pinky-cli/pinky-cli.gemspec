# frozen_string_literal: true

require_relative "../pinky-core/lib/pinky/version"

Gem::Specification.new do |spec|
  spec.name = "pinky-cli"
  spec.version = Pinky::VERSION
  spec.authors = ["Sophie Déziel"]
  spec.summary = "pnk, Pinky's command line, for development only."
  spec.homepage = "https://github.com/sophiedeziel/pinky"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir["{exe,lib,sig,template}/**/*", "LICENSE", base: __dir__].select { |file| File.file?(File.join(__dir__, file)) }
  spec.bindir = "exe"
  spec.executables = ["pnk"]

  # Every library has the same version (RFC 0005).
  spec.add_dependency "pinky-core", Pinky::VERSION
  # pnk console. Ruby 4.0 no longer loads it without a declaration.
  spec.add_dependency "irb", ">= 1.13"
end
