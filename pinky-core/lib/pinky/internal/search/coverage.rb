# frozen_string_literal: true

module Pinky
  module Internal
    class Search
      # What the search did, beside what it found: a rule can only be called "searched" if the search reached what it is
      # about (#26, RFC 0004 "Levels of guarantee"). `created` are the kinds of which some reached state has an
      # aggregate, and `statuses` each [kind, status] that an aggregate with a machine had in one. `accepted` are the
      # operations and flows accepted at least once, a part counting only when its flow was accepted. `refused` are each
      # [operation, guard] where a written guard refused a call, and `moves` each [kind, move] where an accepted step
      # took a machine's line, with `statuses` also each status a line led to. `broken` are the rules that some step broke,
      # every one of them, where a finding names only the first. `full` are each [operation or flow, kind] where `per_kind`
      # left a call unmade: it creates, and there was no room for one more of the kind. `deeper` says that the
      # search reached states in its last step, which it didn't go on from: `steps` cut runs short. `tried` are the values
      # that each input of an operation or a flow was given, by its name, once every call was made from some state. Of a call
      # with too many inputs, they are those that some chosen input had, in any state (RFC 0023). Ids aren't among them,
      # since each run makes its own (RFC 0016, "The ratchet"). `left_out` are the operations and flows that had more inputs
      # than the bounds allow, each with the most it had in a state. Each list is in the order first seen. `kinds` are those
      # that a plain id is given one of, in the order it is given them.
      Coverage = Data.define(:created, :statuses, :accepted, :refused, :moves, :broken, :full, :deeper, :tried, :left_out, :kinds)

      # Takes down the coverage of one search, as it goes.
      class Recorder
        def initialize(kinds = [])
          @kinds = kinds
          @created = Set.new
          @statuses = Set.new
          @accepted = Set.new
          @refused = Set.new
          @moves = Set.new
          @full = Set.new
          @deeper = false
          @tried = {}
          @left_out = {}
          # Two rules with the same sentence and block are equal values, and each must be known as itself.
          @broken = Set.new.compare_by_identity
        end

        # The rules that one step broke.
        def broke(rules) = @broken.merge(rules)

        # A call that wasn't made, since it would create more of a kind than `per_kind` allows.
        def full(called, kind) = @full << [called, kind]

        # The search has states left that it had no step to go on from.
        def deeper = @deeper = true

        # The calls that were all played from one state. The values other than ids are given from every state, but a call with
        # too many inputs may have been given some of them only from another one.
        def tried(called, fields, calls)
          return if calls.size.zero?

          @tried[called] = calls.tried(fields.reject { |field| field.type == Id }.map(&:name), @tried[called])
        end

        # A call that is made with only some of its `count` inputs.
        def left_out(called, count) = @left_out[called] = [@left_out.fetch(called, 0), count].max

        # The calls of a step that was accepted: one operation, or a flow and its parts.
        def accepted(*called) = @accepted.merge(called)

        # The written guard that gave this refusal, if one did: its sentence is its own in its operation, and the
        # machine's status guard isn't a written one.
        def refused(operation, refusal)
          guard = operation.guards.find { |g| g.refusal == refusal.code && refusal.message == "needs: #{g.sentence}" }
          @refused << [operation, guard] if guard
        end

        # What an accepted step reached, from a system and its streams: the state after it, and the machine's lines
        # that the events it appended took. Returns what it reached.
        def step(system, streams, reached)
          after, kept = reached
          after.each do |id, aggregate|
            @created << id.kind
            machine = id.kind.machine
            next unless machine

            status = machine.status_of(aggregate)
            @statuses << [id.kind, status] if status
          end
          kept.each { |id, events| took(id.kind, system[id], events.drop(streams[id]&.size || 0)) }
          reached
        end

        # What has been taken down so far, as a value.
        def coverage
          Coverage.new(created: @created.to_a.freeze, statuses: @statuses.to_a.freeze, accepted: @accepted.to_a.freeze,
                       refused: @refused.to_a.freeze, moves: @moves.to_a.freeze,
                       broken: @broken.to_a.freeze, full: @full.to_a.freeze, deeper: @deeper, tried: @tried.dup.freeze,
                       left_out: @left_out.dup.freeze, kinds: @kinds.dup.freeze)
        end

        private

        # The lines that these events took, from the state before them, which is nil for a creation.
        def took(kind, before, events)
          machine = kind.machine
          return unless machine

          status = machine.status_of(before)
          events.each do |event|
            move = machine.moves.find { |line| line.event == event.class && line.from == status }
            @moves << [kind, move] if move
            status = move&.to || status
            # A status that a flow passes through, before a later part leaves it, was reached too.
            @statuses << [kind, status] if status
          end
        end
      end
    end
  end
end
