# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# The Java that Pinky fetches (`--fetch-java`), with a small archive in the place of the real one.
class RuntimeTest < Minitest::Test
  include Programs

  # An archive as Eclipse Temurin's: one folder, with Java in it.
  def archive(script = Programs.version(21), java: "jdk-21-jre/bin/java")
    program("source/#{java}", script)
    path("made.tar.gz").tap { |file| assert system("tar", "-czf", file, "-C", path("source"), "jdk-21-jre") }
  end

  def fetch(from, folder: path("cache/java"), machine: "x64-linux")
    @fetched = []
    TLA::Runtime.fetch(folder:, machine:, fetch: lambda { |download, to|
      @fetched << download
      from.is_a?(Exception) ? raise(from) : FileUtils.cp(from, to)
    })
  end

  def test_the_java_is_unpacked_into_a_folder_of_its_own_and_found_there
    java = fetch(archive)

    assert_equal TLA::Java.new(program: path("cache/java/bin/java"), version: 21), java
    assert_equal [java.program], TLA::Runtime.fetched(folder: path("cache/java"))
    assert_equal %w[fetching.lock java], Dir.children(path("cache")).sort
    assert_equal [TLA::Runtime::DOWNLOADS["x64-linux"]], @fetched
  end

  # The first one waits, inside its fetch, until the others have had time to start. A broken Java is there before them.
  def test_fetches_at_once_all_get_the_same_java_and_fetch_it_once
    made = archive
    program("cache/java/bin/java", "exit 1")
    fetched = Queue.new
    slow = lambda do |_, to|
      fetched << 1
      sleep 0.5
      FileUtils.cp(made, to)
    end
    javas = Array.new(4) { Thread.new { TLA::Runtime.fetch(folder: path("cache/java"), machine: "x64-linux", fetch: slow) } }.map(&:value)

    assert_equal [path("cache/java/bin/java")], javas.map(&:program).uniq
    assert_equal 1, fetched.size
  end

  def test_what_a_killed_fetch_left_goes_with_the_next_one_and_not_while_it_runs
    made = archive
    write("cache/fetching-1/java.tar.gz", "half")
    during = nil
    TLA::Runtime.fetch(folder: path("cache/java"), machine: "x64-linux", fetch: lambda { |_, to|
      during = Dir.glob("fetching-*", base: path("cache"))
      FileUtils.cp(made, to)
    })

    assert_equal [1, false], [during.size, during.include?("fetching-1")]
    assert_equal %w[fetching.lock java], Dir.children(path("cache")).sort
  end

  def test_the_layout_of_macos_is_found_too
    assert_equal path("cache/java/Contents/Home/bin/java"), fetch(archive(java: "jdk-21-jre/Contents/Home/bin/java")).program
  end

  def test_a_java_that_works_is_not_fetched_again_and_a_broken_one_is
    fetch(made = archive)
    fetch(made)
    assert_empty @fetched

    program("cache/java/bin/java", "exit 1")
    assert_equal 21, fetch(made).version
    assert_equal 1, @fetched.size
  end

  def test_a_download_that_is_refused_leaves_nothing
    assert_no_answer(/wrong/) { fetch(TLA::NoAnswer.new("wrong", "try again.")) }
    assert_equal ["fetching.lock"], Dir.children(path("cache"))
  end

  def test_an_archive_that_is_cut_short_leaves_nothing
    cut = write("cut.tar.gz", File.binread(archive)[0, 60])

    assert_no_answer(/couldn't be unpacked/) { fetch(cut) }
    assert_equal ["fetching.lock"], Dir.children(path("cache"))
  end

  def test_a_java_that_does_not_run_here_is_no_answer
    assert_no_answer(/doesn't work here/) { fetch(archive("exit 1")) }
  end

  def test_a_machine_without_a_pinned_java_is_named
    assert_no_answer(/no Java to fetch for this machine \(riscv64-linux\)/) { fetch(archive, machine: "riscv64-linux") }
    assert_empty @fetched
  end

  def test_the_machines_that_ruby_names
    names = { "arm64-darwin25" => "aarch64-mac", "x86_64-darwin24" => "x64-mac", "x86_64-linux" => "x64-linux",
              "aarch64-linux" => "aarch64-linux", "aarch64-linux-gnu" => "aarch64-linux", "x86_64-linux-musl" => "x64-linux-musl",
              "aarch64-linux-musl" => "aarch64-linux-musl" }

    names.each do |platform, machine|
      assert_equal machine, TLA::Runtime.machine(platform)
      assert TLA::Runtime::DOWNLOADS.key?(machine)
    end
    refute TLA::Runtime::DOWNLOADS.key?(TLA::Runtime.machine("x64-mingw-ucrt"))
  end

  def test_the_folder_is_in_the_cache_of_the_person
    assert_equal "/c/pinky/java-21.0.13.1+2", TLA::Runtime.folder(env: { "XDG_CACHE_HOME" => "/c" })
    assert_equal "#{Dir.home}/.cache/pinky/java-21.0.13.1+2", TLA::Runtime.folder(env: {})
  end
end
