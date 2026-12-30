# frozen_string_literal: true

require "digest"
require "fileutils"
require "rbconfig"
require "tmpdir"
require "zlib"
require_relative "quick_java"

# What SANY and TLC answered to each spec of the tests, so that no test starts Java. What Pinky makes of an answer is real.
#
# An answer is kept under a fingerprint of all that Java was given: the jar, the arguments, the spec with the modules beside it
# and in the library, and the .cfg. So a changed spec has no answer, and its test fails until someone records it:
#
#   RECORD=1 bundle exec ruby -Ipinky-tla/lib -Ipinky-tla/test pinky-tla/test/export_test.rb
#
# That needs a Java. It asks only for what is missing, names the tests that asked, and, when all the tests of the file ran and passed,
# drops the answers that none of them asked for. `rake recorded` asks the real Java everything again, and compares.
#
# The answers of a test file are one file in answers/. Nobody edits or merges it: after a conflict, take the one of main and
# record again.
module RecordedJava
  TLA = Pinky::Internal::TLA
  # Its own test records elsewhere.
  FOLDER = ENV.fetch("RECORDED_ANSWERS", File.join(__dir__, "answers"))
  REPOSITORY = File.expand_path("../../..", __dir__)
  MODE = if ENV["RECORD"] then :record
         elsif ENV["RECORDED"] == "compare" then :compare
         else :replay
         end
  # What stands for Java in a replay. No program is there.
  PROGRAM = "/recorded/java"
  # The programs of the jar.
  ASKED = /\A(?:tla2sany|tlc2)\./

  Status = Data.define(:exitstatus, :termsig) do
    def success? = exitstatus == 0
    def signaled? = !termsig.nil?
  end

  # The answers of one test file.
  class Answers
    attr_reader :new

    def initialize(test_file)
      @test_file = test_file
      @file = File.join(FOLDER, "#{File.basename(test_file, ".rb")}.gz")
      @held = File.file?(@file) ? read : {}
      @asked = {}
      @new = Hash.new { |all, test| all[test] = [] }
      @passed = 0
    end

    def [](key)
      @asked[key] = true
      @held[key]
    end

    def add(key, answer, test, what)
      @held[key] = answer
      @new[test] << what
    end

    def passed = @passed += 1

    # Writes the file when something in it changed, and says what did.
    def save(tests)
      unused = @passed == tests ? @held.keys - @asked.keys : []
      unused.each { |key| @held.delete(key) }
      return if @new.empty? && unused.empty?

      FileUtils.mkdir_p(FOLDER)
      @held.empty? ? FileUtils.rm_f(@file) : write
      said = @new.map { |test, what| "\n  #{test}: #{what.tally.map { |one, times| times > 1 ? "#{one} (#{times} times)" : one }.join(", ")}" }
      warn "recorded: #{File.basename(@file)}, #{@new.values.sum(&:size)} new answers and #{unused.size} dropped#{", asked for by:" if said.any?}#{said.join}"
      return if @new.empty?

      warn "recorded: before you commit it, read what changed in the text of these specs. If it comes from the export, a mistake there is now in the answers too."
    end

    private

    # The parts of an answer that are in others too, such as what SANY gives for Integers, are there once. In the order of
    # their fingerprints, and with no time, so that the same answers make the same file.
    def write
      parts = {}
      number = ->(text) { text.split(/(?<=<\/entry>)/n).map { |part| parts[part] ||= parts.size } }
      answers = @held.sort.map { |key, (out, err, code, signal)| [key.b, number.(out), number.(err), code, signal] }
      Zlib::GzipWriter.open(@file, Zlib::BEST_COMPRESSION) do |file|
        file.mtime = 1
        file.write(Marshal.dump([parts.keys, answers]))
      end
    end

    def read
      parts, answers = Marshal.load(Zlib::GzipReader.open(@file, &:read))
      answers.to_h { |key, out, err, code, signal| [key, [parts.values_at(*out).join, parts.values_at(*err).join, code, signal]] }
    rescue Zlib::Error, TypeError, ArgumentError => e
      raise "#{@file} can't be read (#{e.message}).\nNext: take the one of main, then #{RecordedJava.again(@test_file)}"
    end
  end

  # What differs from one run or one machine to another, and what is always there in its place. TLC names the machine and its
  # Java in the line that starts with Running.
  CALM = {
    /\d{4}-\d\d-\d\d \d\d:\d\d:\d\d/n => "2000-01-01 00:00:00", /\([\d,]+ (d?s)\/min\)/n => '(0 \1/min)', /\btlc-\d+/n => "tlc-1",
    /^(Running .*? with \d+ workers?) on .*$/n => '\1 on a machine.', /\bin (?:\d+d )?(?:\d+h )?(?:\d+min )?\d+m?s at\b/n => "in 0s at"
  }.freeze

  @files = {}
  @real = []

  class << self
    attr_accessor :test, :test_file

    # The Java for a test. `as_it_is` starts it as Pinky does, and otherwise it starts faster (QuickJava).
    def java(as_it_is: false)
      return TLA::Java.find if as_it_is || MODE == :replay

      QuickJava.find.tap { |java| real(java) }
    end

    # Notes a Java whose answers are recorded or compared.
    def real(java)
      @real |= [java.program]
      java
    end

    # Runs the block with a Java that nothing notes, for a test about Java itself.
    def unrecorded
      @apart = true
      yield QuickJava.find
    ensure
      @apart = false
    end

    def asked?(program, arguments) = !@apart && (program == PROGRAM || @real.include?(program)) && arguments.any?(ASKED)

    # The answer to these arguments. The block asks the real Java.
    def answer(arguments, folder)
      places = places(arguments, folder)
      key = fingerprint(arguments, folder, places)
      answers = files(test_file)
      held = answers[key]
      return done(held, places) if held && MODE != :compare

      what = "#{arguments.grep(ASKED).first} of #{arguments.last}"
      missing(what) if held.nil? && MODE != :record
      done = yield
      fresh = [plain(done.out, places), plain(done.err, places), done.status.exitstatus, done.status.termsig]
      held ? compare(held, fresh, what) : answers.add(key, fresh, test, what)
      done(fresh, places)
    end

    # A spec that several test files read, from SANY's XML in `recorded`: a file of its own, beside the spec. `files` are all that
    # SANY reads for it. RECORD=1 writes it again, and `rake recorded` compares it.
    def spec(spec, recorded, files, library:)
      given = Digest::SHA256.hexdigest(files.map { |file| File.read(file) }.join)
      if MODE != :replay
        fresh = unrecorded { |java| TLA::SANY.new(java, tools: TLA::Tools.new(java, library:)).xml(spec) }
        write_spec(recorded, given, fresh) if MODE == :record
      end
      comment, xml = Zlib::GzipReader.open(recorded) { |file| [file.comment, file.read] }
      raise "#{spec} or what it uses changed since it was recorded.\nNext: run this file once with RECORD=1 and a Java." if comment != given
      raise "SANY now gives something else for #{spec} than what was recorded.\nNext: find out why, since the spec is the same." if fresh && fresh.b != xml.b

      sany = Object.new
      sany.define_singleton_method(:xml) { |*, **| xml }
      sany.define_singleton_method(:library) { library }
      TLA::Reader.new(nil, sany:).read(spec)
    end

    def files(test_file) = @files[test_file] ||= Answers.new(test_file)

    def save
      all = Minitest::Runnable.runnables.flat_map { |tests| tests.runnable_methods.map { |name| tests.instance_method(name).source_location.first } }.tally
      @files.each { |file, answers| answers.save(all[file]) }
    end

    def again(test_file) = "RECORD=1 bundle exec ruby -Ipinky-tla/lib -Ipinky-tla/test pinky-tla/test/#{File.basename(test_file)}, with a Java."

    # Not a NoAnswer, which a test may expect.
    def missing(what)
      raise Minitest::Assertion, "There is no recorded answer of #{what}: the spec, its .cfg or what it uses changed.\n" \
                                 "Next: read what changed in the spec first. If that is what you meant, #{again(test_file)} " \
                                 "After a merge conflict in answers/, take the file of main, then do the same."
    end

    private

    def write_spec(recorded, given, xml)
      Zlib::GzipWriter.open(recorded) do |file|
        file.comment = given
        file.mtime = 1
        file.write(xml)
      end
    end

    def done(answer, places)
      out, err, exitstatus, termsig = answer
      TLA::Command::Done.new(out: back(out, places), err: back(err, places), status: Status.new(exitstatus:, termsig:))
    end

    # The folders of this run, each with its name in what is recorded. The longest first, since one can be inside another.
    def places(arguments, folder)
      scratch = arguments.grep(/\A-Djava\.io\.tmpdir=/).fetch(0).split("=", 2).last
      library = arguments.grep(/\A-DTLA-Library=/).first&.split("=", 2)&.last
      config = arguments[arguments.index("-config") + 1] if arguments.include?("-config")
      { "{FOLDER}" => folder, "{CONFIG}" => config && File.dirname(config), "{LIBRARY}" => library, "{SCRATCH}" => scratch, "{REPOSITORY}" => REPOSITORY }
        .compact.flat_map { |name, path| [path, File.realpath(path)].uniq.map { |one| [one.b, name.b] } }
        .uniq(&:first).sort_by { |path, _| -path.size }
    end

    def plain(text, places)
      text = places.reduce(text.b) { |all, (path, name)| all.gsub(path, name) }
      CALM.reduce(text) { |all, (varies, always)| all.gsub(varies, always) }
    end

    def back(text, places) = places.reduce(text.b) { |all, (path, name)| all.gsub(name) { path } }.force_encoding(Encoding::UTF_8)

    # The -XX options only say how Java runs, and QuickJava has others.
    def fingerprint(arguments, folder, places)
      config = arguments[arguments.index("-config") + 1] if arguments.include?("-config")
      library = arguments.grep(/\A-DTLA-Library=/).first&.split("=", 2)&.last
      files = [folder, library].compact.flat_map { |from| Dir.children(from).grep(/\.tla\z/i).sort.map { |name| File.join(from, name) } } + [*config]
      given = arguments.reject { |one| one.start_with?("-XX:") } + files.flat_map { |file| [file, Digest::SHA256.file(file).hexdigest] }
      Digest::SHA256.hexdigest([TLA::Tools::SHA256, *given.map { |one| plain(one, places) }].join("\0"))
    end

    def compare(held, fresh, what)
      return if held == fresh

      at = %w[output errors exit\ code signal].zip(held, fresh).find { |_, one, other| one != other }
      one, other = at.drop(1).map { |value| value.is_a?(String) ? value.lines : [value.inspect] }
      line = one.zip(other).index { |was, is| was != is } || one.size
      raise Minitest::Assertion, "Java now gives another answer than the recorded one, for #{what}: line #{line + 1} of its #{at.first} was\n" \
                                 "  #{one[line].to_s.strip[0, 300]}\nand is now\n  #{other[line].to_s.strip[0, 300]}\n" \
                                 "Next: find out why, since nothing that it was given changed. Then remove #{File.basename(test_file, ".rb")}.gz from answers/, and #{again(test_file)}"
    end
  end

  # Fails the test that starts a Java all the same, also from another program: in a replay, the Java of this machine is one
  # that only notes it. One that is started by its own path isn't seen.
  module Guard
    STARTED = (File.join(Dir.mktmpdir("no-java"), "started") if MODE == :replay)

    def self.set
      home = File.dirname(STARTED)
      mine = Process.pid
      Minitest.after_run { FileUtils.remove_entry(home) if Process.pid == mine }
      java = File.join(home, "bin/java")
      FileUtils.mkdir_p(File.dirname(java))
      File.write(java, "#!/bin/sh\necho \"$*\" >> '#{STARTED}'\necho 'No test starts a Java (recorded_java.rb).' >&2\nexit 97\n")
      File.chmod(0o755, java)
      ENV["JAVA_HOME"] = home
      ENV["PATH"] = [File.dirname(java), ENV.fetch("PATH", nil)].compact.join(File::PATH_SEPARATOR)
    end

    def self.check
      return unless STARTED && File.file?(STARTED)

      with = File.read(STARTED).lines.map(&:strip)
      File.delete(STARTED)
      raise Minitest::Assertion, "A Java was started, with #{with.first[0, 200].inspect}, and rake test never starts one.\n" \
                                 "Next: take the Java that real_java gives, whose answers are recorded."
    end
  end

  # Which test asks.
  module Asking
    def before_setup
      RecordedJava.test = "#{self.class}##{name}"
      RecordedJava.test_file = method(name).source_location.first
      super
    end

    def after_teardown
      super
      Guard.check
      RecordedJava.files(RecordedJava.test_file).passed if passed?
    end
  end

  Minitest::Test.prepend(Asking)
  Guard.set if MODE == :replay
  Minitest.after_run { save } if MODE == :record

  # The export looks for a Java by itself. A test of Java.find says where to look, and gets the real method.
  TLA::Java.singleton_class.prepend(Module.new do
    def find(**where)
      return super unless where.empty?

      MODE == :replay ? new(program: PROGRAM, version: 21) : RecordedJava.real(super)
    end
  end)

  TLA::Command.singleton_class.prepend(Module.new do
    def run(program, *arguments, folder: Dir.pwd, **)
      return super unless RecordedJava.asked?(program, arguments)

      RecordedJava.answer(arguments, folder) { super }
    end
  end)
end
