# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "fileutils"
require "tmpdir"

# Code that starts another program reads what comes from outside the app, so the prover can't follow it (#416; RFC 0007).
#
# Each case runs in a process of its own, once as plain Ruby without the prover, and once as the prover follows it.
class OutsideProgramTest < Minitest::Test
  LIB = File.expand_path("../lib", __dir__)
  STARTS = "it starts another program, whose answer comes from outside the app"
  # Ruby 4 reads a name that begins with "|" as a file's.
  PIPES = RUBY_VERSION < "4"
  # Each starts a program that answers whether FLAG is there. `FLAG` is a path, and `n` the unknown value.
  WAYS = {
    "system" => "system('test', '-e', FLAG)",
    "Kernel.system" => "Kernel.system('test -e ' + FLAG)",
    "spawn" => "Process.wait(spawn('test', '-e', FLAG)) && $?.success?",
    "Kernel.spawn" => "Process.wait(Kernel.spawn('test', '-e', FLAG)) && $?.success?",
    "Process.spawn" => "Process.wait(Process.spawn('test', '-e', FLAG)) && $?.success?",
    "backticks" => "`test -e \#{FLAG} && echo yes` == \"yes\\n\"",
    "%x" => "%x(test -e \#{FLAG} && echo yes) == \"yes\\n\"",
    "IO.popen" => "IO.popen(['test', '-e', FLAG], &:read) && $?.success?",
    "File.popen" => "File.popen('test -e ' + FLAG, &:read) && $?.success?",
    "Open3.capture2" => "require 'open3'; Open3.capture2('test', '-e', FLAG)[1].success?",
    "PTY.spawn" => "require 'pty'; PTY.spawn('test', '-e', FLAG) { |_, _, pid| Process.wait(pid) }; $?.success?",
    "open with |" => "open('|test -e ' + FLAG, &:read) && $?.success?",
    "IO.read with |" => "IO.read('|test -e ' + FLAG) && $?.success?",
    "IO.readlines with |" => "IO.readlines('|test -e ' + FLAG) && $?.success?",
    "IO.foreach with |" => "IO.foreach('|test -e ' + FLAG).to_a && $?.success?",
    "IO.binread with |" => "IO.binread('|test -e ' + FLAG) && $?.success?",
    "IO.write with |" => "IO.write('|test -e ' + FLAG, '') && $?.success?",
    "IO.binwrite with |" => "IO.binwrite('|test -e ' + FLAG, '') && $?.success?"
  }.freeze

  def test_each_way_to_start_a_program_stops_the_walk
    Dir.mktmpdir do |folder|
      flag = File.join(folder, "flag")
      WAYS.each do |way, call|
        pipe = way.end_with?("|")
        next assert_equal("Errno::ENOENT", followed(flag, call), way) if pipe && !PIPES

        assert_equal [false, true], plainly(flag, call), way
        assert_equal STARTS, followed(flag, call), way
      end
    end
  end

  # The twins: the same files and names, with no program started.
  def test_code_that_starts_no_program_is_still_followed
    {
      "File.read(FLAG)" => "File.read(FLAG).empty?",
      "File.read of a name with |" => "begin; File.read('|true'); rescue SystemCallError; true; end",
      "IO.read of a file" => "IO.read(FLAG).empty? && IO.readlines(FLAG).empty? && IO.foreach(FLAG).none? && IO.binread(FLAG).empty?",
      "open of a file" => "open(FLAG, &:read).empty? && Kernel.open(FLAG, &:read).empty?",
      "a method of its own named system" => "Class.new { def system(*) = true; def spawn(*) = 1; def popen(*) = 1 }.new.then { |own| own.system && own.spawn == own.popen }",
      "a program that is never started" => "(system('true') if FLAG.empty?) || true",
      "a method taken, and not called" => "method(:system).arity == -1 && IO.method(:popen).owner == IO.singleton_class"
    }.each do |what, code|
      Dir.mktmpdir do |folder|
        flag = File.join(folder, "flag")
        File.write(flag, "")
        assert_equal "followed", followed(flag, code, made: "File.write(FLAG, '')"), what
      end
    end
  end

  # Pinky starts Z3 while it walks, maybe in another thread, as two checks in one process do. That isn't the app's code.
  def test_a_program_that_pinky_starts_in_another_thread_is_not_the_apps
    code = <<~RUBY
      require "pinky/internal/proof"
      include Pinky::Internal::Prover
      asked = answered = nil
      [-> { Solver.new.send(:z3).close }, -> { system("true") }].each do |start|
        worker = Thread.new { Thread.pass until asked; start.call; answered = true }
        outcome = Exploration.paths(:a) { |a| asked = true; Thread.pass until answered; a > 1 }.first.outcome
        puts outcome.respond_to?(:reason) ? outcome.reason : "followed"
        worker.join
        asked = answered = nil
      end
    RUBY
    assert_equal ["followed", "while the code runs, another thread does what it can't be trusted with: #{STARTS}"], ruby(code).lines(chomp: true)
  end

  # The whole check: the flag is missing as it runs and there before the call, so a level of "proved" would be false.
  def test_a_rule_that_rests_on_another_program_is_never_proved
    Dir.mktmpdir do |folder|
      flag = File.join(folder, "flag")
      %w[system backticks Process.spawn IO.popen].push(*("open with |" if PIPES)).each do |way|
        score = "(#{WAYS.fetch(way)}) ? -1 : 1"
        call = "File.write(FLAG, ''); begin; Shop.open(n: 1); puts 'kept'; rescue Pinky::Violation; puts 'broken'; ensure File.delete(FLAG); end"

        assert_equal "broken", ruby(shop(flag, score) + call), way
        assert_equal "searched", level(flag, score), way
      end
      assert_equal "proved", level(flag, "input.n.abs")
      assert_equal "proved", level(flag, "(system('test', '-e', FLAG) if FLAG.empty?) ? -1 : input.n.abs")
    end
  end

  private

  def follow(flag, code, made: nil) = "require 'pinky'\nFLAG = #{flag.inspect}\n#{made}\ndef follow(n) = (#{code})\n"

  def followed(flag, code, made: nil)
    ruby(follow(flag, code, made:) + <<~'RUBY')
      require "pinky/internal/proof"
      outcomes = Pinky::Internal::Prover::Exploration.paths(:n) { |n| follow(n) && n == 3 }.map(&:outcome)
      puts outcomes.map { |one| one.respond_to?(:reason) ? one.reason : one.respond_to?(:value) ? "followed" : one.error.class.name }.uniq
    RUBY
  end

  # Without the flag, and with it.
  def plainly(flag, code)
    eval(ruby("#{follow(flag, code)}p [follow(3), (File.write(FLAG, ''); follow(3))]"))
  ensure
    FileUtils.rm_f(flag)
  end

  def level(flag, score)
    ruby("#{shop(flag, score)}require 'pinky/internal/proof'\nputs Pinky::Internal::Proof.run(Shop).levels.rules.first.level")
  end

  def shop(flag, score)
    <<~RUBY
      require "pinky"
      FLAG = #{flag.inspect}
      module Shop
        extend Pinky::BoundedContext
        exposes :open
        class Opened < Pinky::Event; field :score, Integer; end
        class Box < Pinky::Aggregate
          field :score, Integer
          invariant("not negative") { |box| box.score >= 0 }
          evolve { creates(Opened) { |event| new(score: event.score) } }
        end
        class Open < Pinky::Operation
          creates Box
          emits Opened
          input { field :n, Integer }
          def decide(input) = [Opened.new(score: (#{score}))]
        end
      end
    RUBY
  end

  def ruby(code)
    out, status = Open3.capture2e(RbConfig.ruby, "-W0", "-I", LIB, "-e", code)
    assert status.success?, out
    out.chomp
  end
end
