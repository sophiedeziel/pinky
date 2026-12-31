# frozen_string_literal: true

require "fileutils"
require "minitest"
require "tmpdir"

# A `bundle` that pnk new finds first on PATH, since the tests have no network. `bundle install` says how it was started, and
# ends with the exit code in FAKE_BUNDLE_EXIT. Every other command goes to the real bundle, as `bundle exec` does.
module FakeBundle
  REAL = ENV["PATH"].to_s.split(File::PATH_SEPARATOR).map { |folder| File.join(folder, "bundle") }.find { |path| File.executable?(path) }
  FOLDER = Dir.mktmpdir("fake-bundle")
  File.write("#{FOLDER}/bundle", <<~SH)
    #!/bin/sh
    if [ "$1" = install ]; then
      echo "fake bundle $* in $(pwd -P), with BUNDLE_GEMFILE=$BUNDLE_GEMFILE RUBYOPT=$RUBYOPT"
      [ -n "$FAKE_BUNDLE_SAYS" ] && echo "$FAKE_BUNDLE_SAYS" >&2
      exit "${FAKE_BUNDLE_EXIT:-0}"
    fi
    exec #{REAL || "false"} "$@"
  SH
  File.chmod(0o755, "#{FOLDER}/bundle")
  Minitest.after_run { FileUtils.remove_entry(FOLDER) }

  # What to add to the environment of a pnk that a test starts.
  ENVIRONMENT = { "PATH" => [FOLDER, ENV.fetch("PATH", nil)].compact.join(File::PATH_SEPARATOR) }.freeze
end
