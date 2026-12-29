# frozen_string_literal: true

module Pinky
  module Internal
    class Search
      # A transaction of a scratch store, watched while one flow step is played: it notes each aggregate the step loads,
      # by the search's id, with the state it has in the system, or nil when there is none. That is all the step sees of
      # the system, and what `Played` knows it by. An aggregate the step created itself isn't noted: it comes from the
      # step, not from the system. It also notes the events the step appends, by the store's ids.
      class Reading
        # What was loaded, in the order it was first loaded, and what was appended in the transaction that is watched.
        attr_reader :read, :appended

        # `ours` gives the search's id for each of the store's.
        def initialize(ours, system)
          @ours = ours
          @system = system
          @read = {}
          @made = Set[]
          @appended = {}
          @transaction = nil
        end

        # Watches a transaction. A step may open a second one, to play the flow with a part unguarded (#74): what it
        # loads is noted in the same place, and what it appends starts again.
        def on(transaction)
          @transaction = transaction
          @appended = {}
          self
        end

        def create(kind, events) = transaction.create(kind, events).tap { |id| @made << id }

        def append(id, events)
          note(id)
          transaction.append(id, events)
          (@appended[id] ||= []).concat(events) unless @made.include?(id)
        end

        def load(id)
          note(id)
          transaction.load(id)
        end

        def made?(id) = transaction.made?(id)

        # No part of a flow lists: a listing is called on its own, and is no step (RFC 0006). The search couldn't know a
        # step by what it loaded if one did.
        def list(kind) = raise(NotImplementedError, "a flow step asked for every #{kind}, which no part of a flow does")

        private

        def transaction = @transaction || raise(ArgumentError, "no transaction is watched yet")

        def note(id)
          ours = @ours.fetch(id, id)
          @read[ours] = @system[ours] unless @made.include?(id) || @read.key?(ours)
        end
      end

      # The steps of one flow with one input that were played, each known by what it loaded: a tree. A step loads its
      # first aggregate whatever the system holds, and which one it loads next depends only on the states of those it
      # loaded before. So each node names the aggregate that is loaded there, and has one branch for each state it was
      # found in. States are compared by identity: the search keeps one object for each state (`known`).
      class Played
        # The aggregate loaded here, or nil at the end of a step, where `change` is what the step came to.
        attr_reader :id, :change

        def initialize
          @id = nil
          @change = nil
          @ended = false
          @branches = Hash.new.compare_by_identity
        end

        # The end of the step that was played on these states, or nil when none was.
        def from(system)
          node = root
          while (id = node.id)
            following = node.branch(system[id]) or return
            node = following
          end
          node if node.ended?
        end

        # Keeps a step that was played: what it loaded, in order, and what it came to. A step that doesn't fit the tree
        # isn't kept, and is played again each time: one that loaded another aggregate than an earlier step did from the
        # same states, which only code that isn't pure does.
        def keep(read, change)
          node = root
          read.each do |id, state|
            following = node.grow(id, state) or return
            node = following
          end
          node.finish(change)
        end

        # This node, as the one a walk starts at.
        def root = self

        def ended? = @ended

        def branch(state) = @branches[state]

        # The branch for the aggregate at `id` in this state, or nil when a step ended here or loaded another one.
        def grow(id, state)
          return if @ended || (@id && @id != id)

          @id = id
          @branches[state] ||= Played.new
        end

        def finish(change)
          return if @id

          @change = change
          @ended = true
        end
      end
    end
  end
end
