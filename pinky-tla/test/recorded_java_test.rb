# frozen_string_literal: true

require "minitest/autorun"
require "digest"
require "open3"
require_relative "support/programs"

# How the tests record what Java answers, with a small program in the place of Java and each run in a Ruby of its own.
class RecordedJavaTest < Minitest::Test
  include Programs

  ASKING = <<~RUBY
    require "minitest/autorun"
    require "%<support>s/programs"
    # The jar that these tests accept: a small file of their own, with its fingerprint.
    Pinky::Internal::TLA::Tools.send(:remove_const, :SHA256)
    Pinky::Internal::TLA::Tools.const_set(:SHA256, ENV.fetch("TOOLS_SHA256"))
    class AskingTest < Minitest::Test
      include Programs
      def ask(body) = TLA::SANY.new(real_java).xml(write("Ferry.tla", "---- MODULE Ferry ----\\n\#{body}\\n====\\n"))
      def test_one = assert_includes(ask("A == 1"), "in \#{@folder}")
      def test_two = assert_includes(ask(ENV.fetch("BODY", "B == 2")), "</modules>")
      # As pnk does: a program of its own, which looks for a Java.
      def test_across
        spec = write("Ferry.tla", "---- MODULE Ferry ----\n\#{ENV.fetch("ACROSS")}\n====\n")
        code = "require 'pinky-tla'; tla = Pinky::Internal::TLA; tla::Tools.send(:remove_const, :SHA256); tla::Tools.const_set(:SHA256, ENV.fetch('TOOLS_SHA256')); " \\
               "print tla::SANY.new(tla::Java.find).xml(ARGV[0])"
        out = RecordedJava.across { |option, env| IO.popen([env, RbConfig.ruby, *$LOAD_PATH.grep(/pinky/).map { |one| "-I\#{one}" }, option, "-e", code, spec, { err: File::NULL }], &:read) }
        assert_includes out, "in \#{@folder}"
      end if ENV["ACROSS"]
      def test_that_starts_one = system("java", "-version", err: File::NULL) if ENV["STARTS"]
    end
  RUBY

  JAR = "a jar"

  # Runs that file, and gives whether it passed and what it said. The Java says its version, and `says` as SANY's XML. The jar
  # holds `jar`, and only JAR is accepted.
  def asking(*options, says: "one", jar: JAR, **env)
    jar ? write("tools/tla2tools.jar", jar) : FileUtils.rm_f(path("tools/tla2tools.jar"))
    write("asking_test.rb", format(ASKING, support: File.join(__dir__, "support")))
    program("jdk/bin/java", <<~SH)
      case "$*" in
        *-version*) #{Programs.version(12)} ;;
        *XMLExporter*) echo x >> '#{path("asked")}'; echo "<modules>#{says} in $PWD</modules>" ;;
      esac
    SH
    env = { "RECORD" => nil, "RECORDED" => nil, "JAVA_HOME" => path("jdk"), "RECORDED_ANSWERS" => path("answers"), "PINKY_TLA2TOOLS" => path("tools/tla2tools.jar"),
            "TOOLS_SHA256" => Digest::SHA256.hexdigest(JAR), **env.transform_keys(&:to_s) }
    said, status = Open3.capture2e(env, RbConfig.ruby, *$LOAD_PATH.grep(/pinky/).map { |folder| "-I#{folder}" }, path("asking_test.rb"), *options)
    [status.success?, said]
  end

  def answers = File.binread(path("answers/asking_test.gz"))
  def asked = File.file?(path("asked")) ? File.readlines(path("asked")).size : 0

  def test_an_answer_that_is_not_recorded_fails_its_test_and_says_what_to_do
    passed, said = asking

    refute passed
    assert_match(/There is no recorded answer of tla2sany\.xml\.XMLExporter of Ferry\.tla.*\nNext: read what changed in the spec first\..* RECORD=1 bundle exec ruby .*asking_test\.rb/, said)
    assert_match(/2 runs, .* 2 failures, 0 errors, 0 skips/, said)
    assert_equal 0, asked
  end

  # A wrong or missing jar records nothing, and the Java isn't asked. A replay needs no jar.
  def test_recording_and_comparing_check_the_jar_and_a_replay_needs_none
    [[{ RECORD: "1" }, "a changed jar"], [{ RECORD: "1" }, nil], [{ RECORDED: "compare" }, "a changed jar"]].each do |mode, jar|
      passed, said = asking(jar:, **mode)

      refute passed, "#{mode} with #{jar.inspect}"
      assert_match(jar ? /isn't the TLA\+ Tools 1\.8\.0 that Pinky supports, so it wasn't run\./ : /pnk needs TLA\+ Tools 1\.8\.0, and there is no /, said)
      refute_path_exists path("answers/asking_test.gz")
      assert_equal 0, asked
    end

    assert asking(RECORD: "1").first
    assert_path_exists path("answers/asking_test.gz")
    assert_equal [true, 2], [asking(jar: nil).first, asked]
  end

  def test_what_is_recorded_is_replayed_in_another_folder_without_java
    passed, said = asking(RECORD: "1")
    assert passed, said
    assert_match(/4 new answers and 0 dropped, asked for by:\n  AskingTest#test_(one|two): /, said)
    assert_match(/read what changed in the text of these specs/, said)
    refute_includes Zlib.gunzip(answers), @folder
    assert_equal [true, 2], [asking.first, asked]
  end

  def test_the_same_answers_make_the_same_file_and_those_that_nothing_asks_for_are_dropped
    asking("--seed", "1", RECORD: "1")
    first = answers
    FileUtils.rm_r(path("answers"))
    asking("--seed", "2", RECORD: "1")
    assert_equal first, answers

    # With one test left out, nothing says that its answers aren't needed.
    asking("-n", "test_one", RECORD: "1")
    assert_equal first, answers
    assert_match(/2 new answers and 2 dropped/, asking(RECORD: "1", BODY: "C == 3").last)
    refute asking.first
    assert asking(BODY: "C == 3").first
  end

  def test_a_java_that_starts_fails_the_test_that_started_it
    asking(RECORD: "1")
    passed, said = asking(STARTS: "1")

    refute passed
    assert_match(/AskingTest#test_that_starts_one.*\n?.*A Java was started, with "-version", and rake test never starts one\.\nNext: /, said)
    assert_match(/3 runs, .* 1 failures, 0 errors, 0 skips/, said)
  end

  def test_what_a_program_that_a_test_starts_asks_is_recorded_too
    passed, said = asking(ACROSS: "A == 1")
    refute passed
    assert_match(/AskingTest#test_across .*\n?There is no recorded answer of tla2sany\.xml\.XMLExporter of Ferry\.tla/, said)

    passed, said = asking(RECORD: "1", ACROSS: "D == 4")
    assert passed, said
    assert_match(/6 new answers and 0 dropped.*AskingTest#test_across: /m, said)
    before = asked
    assert_equal [true, before], [asking(ACROSS: "D == 4").first, asked]
    # It isn't dropped as one that nothing asks for.
    first = answers
    asking(RECORD: "1", ACROSS: "D == 4")
    assert_equal first, answers

    passed, said = asking(RECORDED: "compare", ACROSS: "D == 4", says: "another")
    refute passed
    assert_match(/3 runs, .* 3 failures/, said)
  end

  # What TLC writes of itself is made the same, and what the spec prints is kept (storefront, on #390).
  def test_only_the_times_that_java_writes_are_replaced
    places = [["/tmp/one".b, "{SCRATCH}".b]]
    calm = ->(text) { RecordedJava.send(:plain, text, places) }
    said = ->(date, took, speed, number, machine) { <<~TEXT }
      Running breadth-first search Model-Checking with fp 0 and seed 0 with 1 worker on #{machine}
      Parsing file /tmp/one/tlc-#{number}/Integers.tla (jar:file:x.jar!/Integers.tla)
      Starting... (#{date})
      Finished computing initial states: 1 distinct state generated at #{date}.
      Progress(2) at #{date}: 17 states generated (#{speed} s/min), 5 distinct states found (#{speed} ds/min), 0 states left on queue.
      Checking temporal properties for the complete state space with 4 total distinct states at (#{date})
      Finished checking temporal properties in #{took} at #{date}
      Finished in #{took} at (#{date})
      The coverage statistics at #{date} (see https://explain.tlapl.us/module-coverage-statistics for how to interpret the following statistics).
    TEXT

    assert_equal calm.(said.("2026-12-30 04:11:13", "117ms", "3,763", 163, "10 cores")), calm.(said.("2027-01-02 05:00:00", "01min 02s", "9", 7, "2 cores"))
    ['"seen 2026-01-01 00:00:00"', '"Finished in 3s at (2026-01-01 00:00:00)"', '"Parsing file /x/tlc-7"', '<<"Progress(2)", "(5 s/min)">>', "<StringValue>in 3s at 2026-01-01 00:00:00</StringValue>"].each do |text|
      assert_equal text.b, calm.(text)
    end
  end

  # TLC's reports along the way depend on how fast it runs, and what it found doesn't (#463).
  def test_only_the_progress_that_tlc_reports_along_the_way_is_left_out_of_the_comparison
    report = ->(left, generated = "529,872") { "@!@!@STARTMSG 2200:0 @!@!@\nProgress(2) at 2000-01-01 00:00:00: #{generated} states generated (0 s/min), 2,562 distinct states found (0 ds/min), #{left} states left on queue.\n@!@!@ENDMSG 2200 @!@!@\n" }
    said = lambda do |along, last: report.("0", "3,681,995"), counts: "3681995 states generated, 2562 distinct states found", found: "No error has been found."|
      "@!@!@STARTMSG 2190:0 @!@!@\nFinished computing initial states: 1 distinct state generated at 2000-01-01 00:00:00.\n@!@!@ENDMSG 2190 @!@!@\n#{along}" \
        "@!@!@STARTMSG 2193:0 @!@!@\nModel checking completed. #{found}\n@!@!@ENDMSG 2193 @!@!@\n#{last}" \
        "@!@!@STARTMSG 2199:0 @!@!@\n#{counts}, 0 states left on queue.\n@!@!@ENDMSG 2199 @!@!@\n"
    end
    compare = ->(fresh, held: said.(report.("2,187"))) { RecordedJava.send(:compare, [held, "", 0, nil], [fresh, "", 0, nil], "tlc2.TLC of Boards.tla") }

    [said.(report.("2,358", "287,959")), said.(""), said.(report.("1,246") + report.("2,187"))].each { |fresh| assert_nil compare.(fresh) }
    [said.(report.("2,187"), found: "Invariant Safe is violated."), said.(report.("2,187"), counts: "3681995 states generated, 2563 distinct states found"),
     said.(report.("2,187"), last: report.("0", "3,681,996")), said.(report.("0")), said.(report.("2,187"), last: "")].each do |fresh|
      assert_raises(Minitest::Assertion, fresh) { compare.(fresh) }
    end
    assert_raises(Minitest::Assertion) { RecordedJava.send(:compare, [said.(""), "", 0, nil], [said.(""), "", 12, nil], "tlc2.TLC of Boards.tla") }
  end

  def test_another_answer_than_the_recorded_one_is_found
    asking(RECORD: "1")
    assert_equal true, asking(RECORDED: "compare").first
    passed, said = asking(RECORDED: "compare", says: "another")

    refute passed
    assert_match(/another answer than the recorded one, for tla2sany\.xml\.XMLExporter of Ferry\.tla: line 1 of its output was\n  <modules>one in \{FOLDER\}<\/modules>\nand is now\n  <modules>another in /, said)
  end
end
