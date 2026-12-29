# frozen_string_literal: true

module Pinky
  module Internal
    # What a search and a proof tell while they run, when nobody listens. `pnk check` gives an object of its own, to show
    # progress and what each operation cost. None of it is in a result: two runs of one check differ in time only.
    module Unwatched
      # The search has reached this many states, and covered this many steps.
      def self.reached(states, covered) = nil
      # The search is about to make this many calls of an operation or a flow from one state, and first a list of them all.
      def self.trying(called, calls) = nil
      # The search has made every call of an operation or a flow from one state.
      def self.called(called, calls, seconds) = nil
      # The search and the proof start again, and what was told before counts for nothing (Proof.run).
      def self.again = nil
      # The proof starts, with this many steps to judge: an operation against a rule each.
      def self.proving(steps) = nil
      # The proof has judged one of them.
      def self.judged(operation, paths, seconds) = nil
      # The proof looks at what checks nothing, and gives each rule its level.
      def self.leveling = nil

      def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
