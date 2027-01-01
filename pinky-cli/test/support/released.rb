# frozen_string_literal: true

# Loaded with -r by a test that starts pnk: Pinky then has a revision, as a release that Bundler installs from Git has, so a saved
# result of pnk spec can count. A checkout with a change, as on a machine where someone works, has none (#180).
require "pinky-tla"

Pinky::Internal::TLA::Build.define_singleton_method(:revision) { |**| "0" * 40 }
