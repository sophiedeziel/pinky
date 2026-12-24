# frozen_string_literal: true

require_relative "lib/pinky/version"

Gem::Specification.new do |spec|
  spec.name = "pinky-core"
  spec.version = Pinky::VERSION
  spec.authors = ["Sophie Déziel"]
  spec.summary = "The core of Pinky, a framework where every operation is a contract."
  spec.homepage = "https://github.com/sophiedeziel/pinky"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir["lib/**/*.rb", "sig/**/*.{rbs,yaml}", "LICENSE", base: __dir__]

  # The core has no runtime dependency (RFC 0005).
end
