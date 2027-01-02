# frozen_string_literal: true

require "tempfile"
require "pinky/internal/clock"

# A clock for Pinky's time limits that moves only when a test says so (Pinky::Internal::Clock.use), so that no test waits
# for a real limit (#526). A child process (Prover::TimeLimit) that moves it writes how far in a file, so that its parent
# sees it too. This process keeps its own moves in memory: a Mutex or a file in a walk of the prover would change the walk.
class MovedClock
  # In seconds: how often a wait for a child process looks whether the child moved the clock, or answered. It waits for
  # that, never for a time.
  LOOK = 0.001

  def initialize
    @file = Tempfile.new("moved-clock")
    @pid = Process.pid
    @here = 0.0
    @there = 0.0
    @sleeps = 0
    @lock = Mutex.new
    @moved = ConditionVariable.new
    @slept = ConditionVariable.new
  end

  # Uses the clock for the block.
  def self.use(&) = new.then { |clock| Pinky::Internal::Clock.use(clock) { yield clock } }

  # What this process moved, before any fork too, and what its child processes moved. This process reads the file only while
  # it waits for a child (`wait_readable`), which is when a child runs: a read lets code in a loop in another thread take
  # Ruby's lock, for a tenth of a second at each turn.
  def now = @lock.synchronize { passed }

  def move(seconds)
    @lock.synchronize do
      if Process.pid == @pid
        @here += seconds
      else
        File.open(@file.path, "ab") { |file| file.write([seconds].pack("E")) }
      end
      @moved.broadcast
    end
  end

  # Moves the clock, and waits until a clock's thread in this process starts its next wait: it has looked at the time.
  def move_and_wait(seconds)
    @lock.synchronize do
      waits = @sleeps
      @here += seconds
      @moved.broadcast
      @slept.wait(@lock) until @sleeps > waits
    end
  end

  # It waits for a move in this process, which wakes it.
  def sleep(seconds)
    @lock.synchronize do
      @sleeps += 1
      @slept.broadcast
      until_then = passed + seconds
      @moved.wait(@lock) while passed < until_then
    end
  end

  # A child process's answer, or nil once the clock passed `seconds`, as the child may move it.
  def wait_readable(io, seconds)
    until_then = now + seconds
    loop do
      answered = io.wait_readable(LOOK)
      @lock.synchronize do
        @there = moved_there
        @moved.broadcast
      end
      return io if answered
      return if now >= until_then
    end
  end

  private

  def passed = Process.pid == @pid ? @here + @there : @here + moved_there

  def moved_there = File.binread(@file.path).unpack("E*").sum(0.0)
end

# For a test class whose every test runs on a moved clock, `@time`.
module OnAMovedClock
  # In seconds: more than any of Pinky's limits.
  DAY = 86_400

  def run = MovedClock.use { |time| (@time = time).then { super() } }

  # Code that takes this many seconds: it moves the clock. Only in a child process, where Pinky runs the app's code on a
  # time limit (Prover::TimeLimit). A walk of the prover in this process has limits of its own, which only a wait that
  # lasts for seconds reaches, so there it takes no time.
  def taking(seconds)
    time = @time
    tests = Process.pid
    -> { time.move(seconds) unless Process.pid == tests }
  end

  # Code that runs past every limit of Pinky's: in a child process, it moves the clock by a day, and then waits until it is
  # stopped. In a walk of this process, it makes the same call as a real wait of a second, and goes on at once.
  def late(seconds = DAY)
    moved = taking(seconds)
    -> { moved.call ? sleep : sleep(0) }
  end
end
