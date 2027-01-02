# frozen_string_literal: true

require "tempfile"
require "pinky/internal/clock"

# A clock for Pinky's time limits that moves only when a test says so (Pinky::Internal::Clock.use), so that no test waits
# for a real limit (#526). How far it moved is kept in a file: a child process that moves it (Prover::TimeLimit) moves it
# for its parent too.
class MovedClock
  # In seconds: how often a wait looks whether the clock moved, or an answer came. It waits for that, never for a time.
  LOOK = 0.001

  def initialize
    @file = Tempfile.new("moved-clock")
    @sleeps = 0
    @lock = Mutex.new
    @slept = ConditionVariable.new
  end

  # Uses the clock for the block.
  def self.use(&) = new.then { |clock| Pinky::Internal::Clock.use(clock) { yield clock } }

  def now = File.binread(@file.path).unpack("E*").sum(0.0)
  def move(seconds) = File.open(@file.path, "ab") { |file| file.write([seconds].pack("E")) }

  # Moves the clock, and waits until a clock's thread in this process starts its next wait: it has looked at the time.
  def move_and_wait(seconds)
    @lock.synchronize do
      waits = @sleeps
      move(seconds)
      @slept.wait(@lock) until @sleeps > waits
    end
  end

  # The end of the wait is read with the lock held, so a move by `move_and_wait` comes after it.
  def sleep(seconds)
    until_then = @lock.synchronize do
      @sleeps += 1
      @slept.broadcast
      now + seconds
    end
    Kernel.sleep(LOOK) while now < until_then
  end

  def wait_readable(io, seconds)
    until_then = now + seconds
    loop do
      return io if io.wait_readable(LOOK)
      return if now >= until_then
    end
  end
end
