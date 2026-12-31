# frozen_string_literal: true

require "bundler"
require "open3"
require "rbconfig"

# For a Ruby that a test starts: without the Bundler that `bundle exec` hands on, which each one would load again. That is
# about a third of a short start. The libraries come from -I, and a gem is the newest one installed, not the one of the
# lockfile. So each program has a test that starts it through Bundler, as a person does: PnkTest, PnkExportTest and LoadAppTest.
module PlainRuby
  # What to give the new Ruby: nil takes a variable out.
  ENVIRONMENT = Bundler.unbundled_env.then do |plain|
    (ENV.keys | plain.keys).reject { |name| ENV[name] == plain[name] }.to_h { |name| [name, plain[name]] }
  end.freeze

  # Starts a program through Bundler, with this repository's Gemfile, as an app starts it with its own. Nothing comes from -I.
  def self.through_bundler(*command, env: {}, **options)
    Open3.capture3({ **ENVIRONMENT, "BUNDLE_GEMFILE" => File.expand_path("../../../Gemfile", __dir__), **env }, "bundle", "exec", *command, **options)
  end

  # Bundler can come back without a word, and then only the time shows it.
  loaded, = Open3.capture2e(ENVIRONMENT, RbConfig.ruby, "-e", 'print $LOADED_FEATURES.grep(%r{/bundler/setup\.rb\z}).size')
  raise "A Ruby that a test starts still loads Bundler, or doesn't start: #{loaded}" unless loaded == "0"
end
