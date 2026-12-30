# frozen_string_literal: true

require "rbconfig"
require "tmpdir"
require_relative "../../../pinky-core/test/support/plain_ruby"

# Runs pnk in a copy of a process that has loaded Pinky already, since loading it is about half of a small check. Each run is a
# fork of that process, which ends with the run, so nothing that an app does reaches another run. One such process is started
# for a test file, by its first run, and ends with it.
#
# It isn't quite a program of its own: a backtrace names loader.rb too, and all the runs of one file have the same seed for the
# hashes of Ruby. What is about loading, or about how the program ends, starts pnk for real.
module LoadedPnk
  ROOT = File.expand_path("../../..", __dir__)
  PROGRAM = "#{ROOT}/pinky-cli/exe/pnk"

  # What it printed, what it printed as errors, and its exit code, or nil when a signal ended it.
  def self.run(*arguments, folder:, env: {})
    start unless @pid
    Dir.mktmpdir("loaded-pnk") do |said|
      out, err = "#{said}/out", "#{said}/err"
      Marshal.dump({ program: PROGRAM, arguments:, folder:, env: ENV.to_h.merge(PlainRuby::ENVIRONMENT, env).compact, out:, err: }, @ask)
      code = Marshal.load(@told)
      [File.read(out), File.read(err), code]
    rescue EOFError, Errno::EPIPE
      # The next run starts another one.
      raise "The process that loads Pinky for the tests ended (#{stop}), so pnk #{arguments.join(" ")} has no answer. What it said is above."
    end
  end

  def self.start
    asked, @ask = IO.pipe(binmode: true)
    @told, tell = IO.pipe(binmode: true)
    @ask.sync = true
    @pid = Process.spawn(PlainRuby::ENVIRONMENT, RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib", File.expand_path("loader.rb", __dir__),
                         3 => asked, 4 => tell)
    [asked, tell].each(&:close)
  end

  # Lets it end, and returns how it did.
  def self.stop
    return unless @pid

    [@ask, @told].each(&:close)
    Process.wait2(@pid).last
  ensure
    @pid = nil
  end

  Minitest.after_run { stop }
end
