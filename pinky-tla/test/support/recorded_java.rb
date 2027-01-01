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
# The answers of a test file are one file in support/answers/, beside it. Nobody edits or merges it: after a conflict, take the one of main and
# record again.
module RecordedJava
  TLA = Pinky::Internal::TLA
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
      # The test of this file records elsewhere.
      folder = ENV.fetch("RECORDED_ANSWERS", File.join(File.dirname(test_file), "support/answers"))
      @file = File.join(folder, "#{File.basename(test_file, ".rb")}.gz")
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

      FileUtils.mkdir_p(File.dirname(@file))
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

  # What differs from one run or one machine to another, and what is always there in its place. Each is only looked for in the lines
  # where TLC or SANY writes it, so that a time in a text of the spec stays: TLC prints such a text after a quote. TLC names the
  # machine and its Java in the line that starts with Running.
  DATE = /\d{4}-\d\d-\d\d \d\d:\d\d:\d\d/n
  CALM = {
    /^((?:Starting\.\.\.|Finished|Progress\(\d+\)|Checking temporal properties|The coverage statistics) [^"\n]*?)#{DATE}/n => '\12000-01-01 00:00:00',
    /^(Progress\(\d+\) at [^"\n]*?)\([\d,]+ s\/min\)([^"\n]*?)\([\d,]+ ds\/min\)/n => '\1(0 s/min)\2(0 ds/min)',
    /^(Finished (?:checking temporal properties )?in )(?:\d+d )?(?:\d+h )?(?:\d+min )?\d+m?s(?= at )/n => '\10s',
    /^(Running [^"\n]*? with \d+ workers?) on .*$/n => '\1 on a machine.', /^(Parsing file \{SCRATCH\}\/tlc-)\d+/n => '\11'
  }.freeze
  # While states are left on its queue, TLC reports its progress from time to time: a slower run has more of these reports, with other
  # counts (#463). The comparison leaves them out. The last report, with 0 states left, and the counts at the end, stay compared.
  ON_THE_WAY = /^@!@!@STARTMSG 2200:0 @!@!@\nProgress\(\d+\) at [^"\n]*?, [\d,]*[1-9][\d,]* states left on queue\.\n@!@!@ENDMSG 2200 @!@!@\n/n

  @files = {}
  @real = []

  class << self
    attr_accessor :test, :test_file

    # The Java for a test. `as_it_is` starts it as Pinky does, and otherwise it starts faster (QuickJava).
    def java(as_it_is: false)
      return TLA::Java.find if as_it_is || MODE == :replay

      real_jar
      QuickJava.find.tap { |java| real(java) }
    end

    # The answers are those of the one jar that Pinky supports. RecordedJavaTest records with a program of its own, elsewhere.
    def real_jar
      jar = TLA::Tools.jar
      return if ENV["RECORDED_ANSWERS"] || (File.file?(jar) && Digest::SHA256.file(jar).hexdigest == TLA::Tools::SHA256)

      raise TLA::NoAnswer.new("Recording needs TLA+ Tools #{TLA::Tools::RELEASE}, and #{jar} isn't that file.", "install it as the installation guide says.")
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
      tell(:asked, key)
      return done(held, places) if held && MODE != :compare

      what = "#{arguments.grep(ASKED).first} of #{arguments.last}"
      missing(what) if held.nil? && MODE != :record
      done = yield
      fresh = [plain(done.out, places), plain(done.err, places), done.status.exitstatus, done.status.termsig]
      if held then compare(held, fresh, what)
      else
        answers.add(key, fresh, test, what)
        tell(:new, key, fresh, what)
      end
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

    # Starts a program that asks Java by itself, such as pnk: the block gets the option that makes Ruby load this file there, and the
    # environment to give it. What it asked counts as asked by this test, and an answer that it missed fails the test.
    def across
      Dir.mktmpdir("recorded-java") do |folder|
        told = File.join(folder, "told")
        File.write(told, "")
        yield("-r#{__FILE__}", { "RECORDED_TO" => told, "RECORDED_FOR" => test_file }).tap { hear(told) }
      end
    end

    def files(test_file) = @files[test_file] ||= Answers.new(test_file)

    def save
      all = Minitest::Runnable.runnables.flat_map { |tests| tests.runnable_methods.map { |name| File.expand_path(tests.instance_method(name).source_location.first) } }.tally
      @files.each { |file, answers| answers.save(all[file]) }
    end

    def again(test_file)
      file = test_file.delete_prefix("#{REPOSITORY}/")
      library = file[/\Apinky-\w+/] || "pinky-tla"
      "RECORD=1 bundle exec ruby -I#{library}/lib -I#{library}/test #{file}, with a Java."
    end

    # Not a NoAnswer, which a test may expect.
    def missing(what)
      wrong "There is no recorded answer of #{what}: the spec, its .cfg or what it uses changed.\n" \
            "Next: read what changed in the spec first. If that is what you meant, #{again(test_file)} " \
            "After a merge conflict in answers/, take the file of main, then do the same."
    end

    private

    # In a program that a test started, the test hears of it (across).
    def wrong(problem)
      raise Minitest::Assertion, problem unless ENV["RECORDED_TO"]

      tell(:wrong, problem)
      raise problem
    end

    def tell(*what) = ENV["RECORDED_TO"] && File.open(ENV["RECORDED_TO"], "ab") { |file| file.write(Marshal.dump(what)) }

    def hear(told)
      File.open(told, "rb") do |file|
        until file.eof?
          kind, *given = Marshal.load(file)
          case kind
          when :asked then files(test_file)[given.first]
          when :new then given.then { |key, answer, what| files(test_file).add(key, answer, test, what) }
          when :wrong then raise Minitest::Assertion, given.first
          end
        end
      end
    end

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
      # The jar is where each machine installed it, outside the repository. A replay has none.
      jar = arguments[arguments.index("-cp") + 1] if arguments.include?("-cp")
      { "{FOLDER}" => folder, "{CONFIG}" => config && File.dirname(config), "{LIBRARY}" => library, "{SCRATCH}" => scratch, "{JAR}" => jar,
        "{REPOSITORY}" => REPOSITORY }
        .compact.flat_map { |name, path| [path, *(File.realpath(path) if File.exist?(path))].uniq.map { |one| [one.b, name.b] } }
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
      held, fresh = [held, fresh].map { |out, *rest| [out.gsub(ON_THE_WAY, ""), *rest] }
      return if held == fresh

      at = %w[output errors exit\ code signal].zip(held, fresh).find { |_, one, other| one != other }
      one, other = at.drop(1).map { |value| value.is_a?(String) ? value.lines : [value.inspect] }
      line = one.zip(other).index { |was, is| was != is } || one.size
      wrong "Java now gives another answer than the recorded one, for #{what}: line #{line + 1} of its #{at.first} was\n" \
            "  #{one[line].to_s.strip[0, 300]}\nand is now\n  #{other[line].to_s.strip[0, 300]}\n" \
            "Next: find out why, since nothing that it was given changed. Then remove #{File.basename(test_file, ".rb")}.gz from answers/, and #{again(test_file)}"
    end
  end

  # Fails the test that starts a Java all the same, also from another program: in a replay, the Java of this machine is one
  # that only notes it. One that is started by its own path isn't seen.
  module Guard
    STARTED = (File.join(Dir.mktmpdir("no-java"), "started") if MODE == :replay && !ENV["RECORDED_TO"])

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
      RecordedJava.test_file = File.expand_path(method(name).source_location.first)
      super
    end

    def after_teardown
      super
      Guard.check
      RecordedJava.files(RecordedJava.test_file).passed if passed?
    end
  end

  if ENV["RECORDED_TO"] # In a program that a test started.
    self.test_file = ENV.fetch("RECORDED_FOR")
  else
    Minitest::Test.prepend(Asking)
    Guard.set if MODE == :replay
    Minitest.after_run { save } if MODE == :record
  end

  # The export looks for a Java by itself. A test of Java.find says where to look, and gets the real method.
  TLA::Java.singleton_class.prepend(Module.new do
    def find(**where)
      return super unless where.empty?

      MODE == :replay ? new(program: PROGRAM, version: 21) : RecordedJava.real(super)
    end
  end)

  # No test reads the real jar: a replay runs no Java, and a program that stands for Java reads nothing. So a machine without the
  # jar runs them all. ToolsTest gives a file and a fingerprint of its own, which are checked. Recording and `rake recorded` check
  # the real one once, before the first answer (RecordedJava.java).
  TLA::Tools.prepend(Module.new do
    private

    def check_jar = (super unless @sha256 == TLA::Tools::SHA256)
  end)

  TLA::Command.singleton_class.prepend(Module.new do
    def run(program, *arguments, folder: Dir.pwd, **)
      return super unless RecordedJava.asked?(program, arguments)

      RecordedJava.answer(arguments, folder) { super }
    end
  end)
end
