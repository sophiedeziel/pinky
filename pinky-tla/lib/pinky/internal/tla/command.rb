# frozen_string_literal: true

require "tmpdir"

module Pinky
  module Internal
    module TLA
      # Runs a program, without a shell, for a limited time.
      module Command
        # What it wrote, as UTF-8, and how it ended.
        Done = Data.define(:out, :err, :status) do
          # @implements Done

          # How it ended, in words.
          def ending = status.signaled? ? "killed by signal #{status.termsig}" : "exit code #{status.exitstatus}"
        end

        # It was still running when its time was up, and was stopped. `out` is what it wrote until then, and `processor` how many
        # seconds of processor time it got: on a busy machine, much less than its time.
        class TookTooLong < StandardError
          attr_reader :out, :processor

          def initialize(out = "", processor = 0.0)
            super("It was still running when its time was up.")
            @out = out
            @processor = processor
          end
        end

        # Java adds the options in these to the ones it is given, so they could change what TLC does. In another language
        # than UTF-8, Java on Linux can't open a path with an accent.
        ENVIRONMENT = { "JAVA_TOOL_OPTIONS" => nil, "_JAVA_OPTIONS" => nil, "JDK_JAVA_OPTIONS" => nil, "CLASSPATH" => nil,
                        "LC_ALL" => "C.UTF-8" }.freeze
        private_constant :ENVIRONMENT

        # Raises a SystemCallError when the program can't be started. Whatever happens, nothing is left running. With at
        # least one argument, Ruby starts the program itself, and no shell reads the words. `environment` adds to what is set or unset.
        def self.run(program, argument, *arguments, timeout:, folder: Dir.pwd, environment: {})
          Dir.mktmpdir("pinky-tla") do |written|
            out = File.join(written, "out")
            err = File.join(written, "err")
            pid = Kernel.spawn(ENVIRONMENT.merge(environment), program, argument, *arguments, in: File::NULL, out:, err:, chdir: folder, pgroup: true)
            ended = Process.detach(pid)
            before = children
            finished = begin
              ended.join(timeout)
            ensure
              stop(ended)
            end
            raise TookTooLong.new(File.read(out, encoding: "UTF-8"), children - before) unless finished

            Done.new(out: File.read(out, encoding: "UTF-8"), err: File.read(err, encoding: "UTF-8"), status: ended.value)
          end
        end

        # The processor time of the programs that have ended, in seconds. One that another thread waits for meanwhile counts too.
        def self.children = Process.times.then { |times| times.cutime + times.cstime }
        private_class_method :children

        # With all that it started: it is the first of its own process group.
        def self.stop(running)
          Process.kill(:KILL, -running.pid) if running.alive?
        rescue Errno::ESRCH, Errno::EPERM
          # It ended by itself in between. macOS says EPERM for that.
        ensure
          running.join
        end
        private_class_method :stop
      end
    end
  end
end
