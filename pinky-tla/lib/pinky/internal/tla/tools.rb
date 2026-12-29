# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      # The jar with TLC and SANY that comes with Pinky: an unchanged copy of the release that tla2tools/README.md names.
      class Tools
        JAR = File.expand_path("../../../../tla2tools/tla2tools.jar", __dir__.to_s)
        SHA256 = "660e7b331afbf57249801377f8352d12d953c838bf94e1dedd6b4c42bc6766c8"

        # What the jar's own modules are called. TLC takes a file of the spec's folder first, so one with such a name would
        # give `+` or `Nat` another meaning.
        STANDARD = %w[
          Bags FiniteSets Integers Json Naturals Randomization RealTime Reals Sequences TLC TLCExt Toolbox
          _CBORTrace _DotTrace _JsonTrace _Possible _TLAPlusCounterExample _TLCActionTrace _TLCTESpec _TLCTrace _TLCTracePlain
        ].freeze

        # The module that comes with Pinky, with Blank, Sum, Count, NotCompared and NotFollowed. #180 writes it.
        PINKYS = "Pinky"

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
        rescue Command::TookTooLong
          raise NoAnswer.new("#{program} was stopped after #{timeout} s, before it had an answer about #{spec}.",
                             "give it fewer values to try in the .cfg, or more time.")
        rescue SystemCallError => e
          raise NoAnswer.new("#{program} couldn't be run on #{spec}: #{e.message}.", "correct that, then run this again.")
        end

        private

        def check_jar
          return if File.file?(@jar) && Digest::SHA256.file(@jar).hexdigest == SHA256

          raise NoAnswer.new("#{@jar} isn't the TLC that came with Pinky, so it wasn't run.", "run bundle pristine pinky-tla, which puts the gem's own files back.")
        end

        def check_spec(spec)
          raise NoAnswer.new("There is no spec #{spec}.", "correct the name, or write that file.") unless File.file?(spec) && spec.end_with?(".tla")

          taken = Dir.children(File.dirname(spec)).find { |file| [*STANDARD, PINKYS].any? { |name| "#{name}.tla".casecmp?(file) } }
          return unless taken

          raise NoAnswer.new("#{File.join(File.dirname(spec), taken)} takes the place of a module that comes with TLA+ or Pinky.", "give it another name.")
        end
      end
    end
  end
end
