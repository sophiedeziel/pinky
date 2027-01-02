# frozen_string_literal: true

require "digest/sha2" # Digest loads it only once it is asked for, which could be while the app's code is followed.

module Pinky
  module Internal
    module TLA
      # The jar with TLC and SANY that comes with Pinky: an unchanged copy of the release that tla2tools/README.md names.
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

        JAR = File.expand_path("../../../../tla2tools/tla2tools.jar", __dir__.to_s)
        SHA256 = "660e7b331afbf57249801377f8352d12d953c838bf94e1dedd6b4c42bc6766c8"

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

        def initialize(java, jar: JAR, library: nil)
          @java = java
          @library = library
          @jar = jar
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
          if File.file?(@jar) && Digest::SHA256.file(@jar).hexdigest == SHA256
            # The jar names two others, CommunityModules.jar and CommunityModules-deps.jar, and Java loads them from beside it.
            other = Dir.children(File.dirname(@jar)).find { |file| file.downcase.end_with?(".jar") && file != File.basename(@jar) }
            return unless other

            raise NoAnswer.new("#{File.join(File.dirname(@jar), other)} is beside TLC, and could change what it checks.", "remove that file.")
          end

          raise NoAnswer.new("#{@jar} isn't the TLC that came with Pinky, so it wasn't run.", "run bundle pristine pinky-tla, which puts the gem's own files back.")
        end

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
