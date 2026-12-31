# frozen_string_literal: true

require "bundler"

# Loaded before each test file (Tests#run_file). A Ruby that a test starts gets no Bundler, which bundle exec hands on to
# every program: it would load it again, and that is most of a short start. A test that wants Bundler asks for it, as
# PlainRuby.through_bundler does. The test file itself has Bundler already.
ENV.replace(Bundler.unbundled_env)
