# frozen_string_literal: true

require "digest/sha2" # Digest loads it only once it is asked for, which could be while the app's code is followed.
require "shellwords"

module Pinky
  module Internal
    module TLA
      # The jar with TLC and SANY: the one file of TLA+ Tools 1.8.0 that Pinky supports. No gem holds it: each machine installs it
      # apart, as the installation guide says (RFC 0031, "How pnk finds TLC and SANY").
      class Tools
        # A program that was stopped when its time was up: no answer, with what it wrote until then (Command::TookTooLong).
        class Stopped < NoAnswer
          attr_reader :out, :processor, :timeout

          def initialize(problem, next_step, out:, processor:, timeout:)
            super(problem, next_step)
            @out = out
            @processor = processor
            @timeout = timeout
          end
        end

        RELEASE = "1.8.0"
        FROM = "https://github.com/tlaplus/tlaplus/releases/download/v#{RELEASE}/tla2tools.jar"
        # The file that GitHub gives for the release since it was published again, on 2026-12-31: 4,516,775 bytes.
        SHA256 = "31fe0a81bb10c68f42b1a3fbfb9b3134122e866bfe6191869291b4d41a55191c"
        ISSUES = "https://github.com/sophiedeziel/pinky/issues"
        private_constant :ISSUES

        # Where the jar is: the path that PINKY_TLA2TOOLS gives, and only there, when it is set. Otherwise a folder of the release's
        # own, in the data folder of the person who runs the check.
        def self.jar(env: ENV)
          given = env.fetch("PINKY_TLA2TOOLS", "")
          return File.expand_path(given) unless given.empty?

          data = env.fetch("XDG_DATA_HOME", "")
          data = File.join(Dir.home, ".local", "share") unless File.absolute_path?(data)
          File.join(data, "pinky", "tla2tools-#{RELEASE}", "tla2tools.jar")
        end

        # What the jar's own modules are called. TLC takes a file of the spec's folder first, so one with such a name would
        # give `+` or `Nat` another meaning.
        STANDARD = %w[
          Bags FiniteSets Integers Json Naturals Randomization RealTime Reals Sequences TLC TLCExt Toolbox
          _CBORTrace _DotTrace _JsonTrace _Possible _TLAPlusCounterExample _TLCActionTrace _TLCTESpec _TLCTrace _TLCTracePlain
        ].freeze

        # The module that comes with Pinky, with Blank, Sum, Count, NotCompared and NotFollowed, and its folder. SANY and TLC read a spec
        # with it (RFC 0016, "The part of TLA+ that Pinky reads").
        PINKYS = "Pinky"
        LIBRARY = File.expand_path("../../../../libexec/pinky", __dir__.to_s)

        # TLC's own Java classes, beside those of the modules above. A module with such a name would get their definitions.
        CLASSES = %w[AnySet BuiltInModuleHelper Strings TLCBuiltInOverrides TLCEval TLCGetSet TransitiveClosure].freeze

        # Java 11 to 18 take the encoding of what they write from the first two, and later ones from the third.
        UTF8 = %w[-Dfile.encoding=UTF-8 -Dsun.stdout.encoding=UTF-8 -Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8].freeze
        private_constant :UTF8

        # The folder of the module that comes with Pinky, or nil.
        attr_reader :library

        # `sha256` is the fingerprint of the one file that is accepted.
        def initialize(java, jar: Tools.jar, library: nil, sha256: SHA256)
          @java = java
          @library = library
          # Java starts in the spec's folder: a relative path would name another file there than the one that was checked (tickoff, on #546).
          @jar = File.expand_path(jar)
          @sha256 = sha256
        end

        # Runs one of the jar's programs in the folder of `spec`, a .tla file, and gives what it wrote. The block gives its
        # arguments, from an empty folder that it can write in. The jar's fingerprint is checked each time.
        def run(program, spec, timeout:)
          check_jar
          check_spec(spec)
          options = library ? [*UTF8, "-DTLA-Library=#{library}"] : UTF8
          Dir.mktmpdir("pinky-tla") do |scratch|
            Command.run(@java.program, *options, "-Djava.io.tmpdir=#{scratch}", "-XX:+UseParallelGC", "-cp", @jar, program,
                        *yield(scratch), File.basename(spec), timeout:, folder: File.dirname(spec))
          end
        rescue Command::TookTooLong => e
          # SANY reads no .cfg: on a spec of the size that an export writes, it is slow only on a busy machine.
          next_step = program.start_with?("tla2sany.") ? "run this again when the machine is less busy." : "give it fewer values to try in the .cfg, or more time."
          raise Stopped.new("#{program} was stopped after #{timeout} s, before it had an answer about #{spec}.", next_step, out: e.out, processor: e.processor, timeout:)
        rescue SystemCallError => e
          raise NoAnswer.new("#{program} couldn't be run on #{spec}: #{e.message}.", "correct that, then run this again.")
        end

        private

        def check_jar
          unless File.file?(@jar)
            raise NoAnswer.new("pnk needs TLA+ Tools #{RELEASE}, and there is no #{@jar}.",
                               "run #{download("--create-dirs")}, or set PINKY_TLA2TOOLS to where the jar is.")
          end
          found = Digest::SHA256.file(@jar).hexdigest
          unless found == @sha256
            raise NoAnswer.new("#{@jar} isn't the TLA+ Tools #{RELEASE} that Pinky supports, so it wasn't run. Its SHA-256 is #{found}, and Pinky needs #{@sha256}.",
                               "download it again with #{download}. If it is refused again, the release changed: look for a newer Pinky, or report it at #{ISSUES}.")
          end
          # The jar names two others, CommunityModules.jar and CommunityModules-deps.jar, and Java loads them from beside it.
          other = Dir.children(File.dirname(@jar)).find { |file| file.downcase.end_with?(".jar") && file != File.basename(@jar) }
          raise NoAnswer.new("#{File.join(File.dirname(@jar), other)} is beside TLC, and could change what it checks.", "remove that file.") if other
        end

        def download(*options) = ["curl", "--fail", "--location", *options, "--output", @jar, FROM].shelljoin

        def check_spec(spec)
          raise NoAnswer.new("There is no spec #{spec}.", "correct the name, or write that file.") unless File.file?(spec) && spec.end_with?(".tla")

          folder = File.dirname(spec)
          beside = Dir.children(folder)
          # TLC takes the definitions of S from S.class, and those of any module from a class in tlc2/, and checks these instead.
          code = beside.find { |file| file.downcase.end_with?(".class") || file.casecmp?("tlc2") }
          raise NoAnswer.new("#{File.join(folder, code)} can hold Java code, which TLC would run in place of the spec.", "move it to another folder.") if code

          taken = beside.select { |file| file.downcase.end_with?(".tla") }.find { |file| takes_a_name?(File.join(folder, file)) }
          return unless taken

          raise NoAnswer.new("#{File.join(folder, taken)} has a module with the name of a module or a class that comes with TLC or Pinky. One would take the place of the other.",
                             "give it another name.")
        end

        # Also for a module inside another one, whose name isn't that of its file.
        def takes_a_name?(file)
          names = [File.basename(file, ".*"), *File.read(file, encoding: "UTF-8").scrub.scan(/\bMODULE\s+(\w+)/).flatten]
          names.any? { |name| [*STANDARD, *CLASSES, PINKYS].any? { |theirs| theirs.casecmp?(name.to_s) } }
        end
      end
    end
  end
end
