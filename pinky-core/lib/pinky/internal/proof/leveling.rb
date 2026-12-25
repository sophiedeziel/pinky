# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Gives each rule its level from what the proof and the search found, and adds what the search never reached to the
      # vacuity findings (#26). It decides nothing new about a rule: it reads the claims, the search's coverage and the
      # prover's vacuity findings, and it never gives a rule a level that one of them didn't earn.
      class Leveling
        # `claims` and `search` are the proof's, `operations` and `flows` those that the modules expose, which the search
        # calls, and `vacuous` what the prover showed checks nothing.
        def initialize(claims:, search:, aggregates:, operations:, flows:, vacuous:)
          @claims = claims
          @search = search
          @coverage = search.coverage
          @aggregates = aggregates
          @exposed = [*operations, *flows]
          # A flow's parts are called by the search too, inside it.
          @called = (operations + flows.flat_map { |flow| flow.parts.map(&:operation) }).uniq
          @bounds = Levels::Search.new(steps: search.bounds.steps, per_kind: search.bounds.per_kind, states: search.states,
                                       exhausted: search.exhausted)
          @vacuous = vacuous + never_created + never_reached + never_accepted + never_refuses + never_moves
        end

        def levels = Levels.new(rules: @claims.map { |claim| guarantee(claim) }, vacuous: @vacuous, search: @bounds)

        private

        # A rule is proved when every step proves it and nothing shows it checks nothing; searched when no run broke it and
        # the search reached what it is about; else it is only checked at runtime (RFC 0004, "Levels of guarantee").
        def guarantee(claim)
          rule = claim.rule
          findings = claim.steps.flat_map(&:findings)
          gaps = claim.steps.flat_map(&:gaps).uniq
          pinkys = gaps.any?(PinkyGap)
          empty = @vacuous.select { |found| about?(found, claim) && found.evidence == :shown_impossible }
          wrong = findings.select { |found| %i[counterexample fault].include?(found.kind) }
          unseen = unsearched(claim)
          level = if claim.proved? && empty.empty? then :proved
                  elsif wrong.empty? && empty.empty? && unseen.nil? then :searched
                  else :runtime
                  end
          expected = pinkys ? :searched : :proved
          reasons = [*empty, *wrong, *findings.select { |found| found.kind == :unconfirmed }, *gaps].map(&:message)
          reasons << unseen if unseen && level != :proved
          accept = rule.accept
          because = rule.because
          Levels::Guarantee.new(on: claim.on, rule:, level:, expected:, reason: (reasons.uniq.join("\n") unless level == :proved),
                                pinkys:, accept:, because:, search: @bounds,
                                problems: problems(rule, level, expected, wrong, reasons),
                                notes: notes(level, expected, accept, pinkys))
        end

        # Why the search didn't check the rule, or nil when it did. A rule is as strong as its weakest step (RFC 0007), so
        # the search must have accepted every operation whose step isn't proved, and created the aggregate an invariant or
        # a machine is about, or accepted the flow whose postcondition it is.
        def unsearched(claim)
          on = claim.on
          if on < Aggregate && !@coverage.created.include?(on)
            return "No run of the search created #{article(on)}, so it never checked this rule, #{@bounds.words}."
          end
          return "No run of the search accepted #{on}, so it never checked this rule, #{@bounds.words}." if on < Flow && !@coverage.accepted.include?(on)

          missed = claim.steps.reject(&:proved?).filter_map(&:operation).uniq.reject { |operation| @coverage.accepted.include?(operation) }
          return if missed.empty?

          "No run of the search accepted #{missed.join(", ")}, so the search never checked #{missed.size == 1 ? "its step" : "their steps"} " \
            "against this rule, #{@bounds.words}."
        end

        # Whether a vacuity finding is about this rule: the rule itself, the operation whose postcondition it is, or the
        # aggregate whose invariants or machine it is.
        def about?(found, claim)
          case found.what
          when :always_true then found.subject.equal?(claim.rule)
          when :never_passes then found.on == claim.on
          # Everything follows from invariants that contradict each other, and every step assumes them.
          when :contradictory then found.on == claim.on || (claim.on < Operation && claim.on.aggregate == found.on)
          else false
          end
        end

        # Why the rule fails the check, each with what to do next. A broken rule and a fault in Pinky fail whatever the app
        # accepted.
        def problems(rule, level, expected, wrong, reasons)
          problems = wrong.map(&:message)
          accept = rule.accept
          if accept && rule.because.to_s.strip.empty?
            problems << "accept: #{accept.inspect} needs a reason, and because: is #{rule.because ? "empty" : "missing"}.\n" \
                        "Next: write why the app settles for this level, with because: \"your reason\"."
          end
          floor = accept || expected
          unless Levels.at_least?(level, floor)
            below = accept ? "below the level the app accepts, #{accept.inspect}" : "and Pinky expects #{expected.inspect} of this rule"
            problems << ["It is #{written(level)}, #{below}.", *reasons].join("\n")
          end
          problems.uniq
        end

        # What the app may still do, though the rule passes: take out an accept: that lowers nothing.
        def notes(level, expected, accept, pinkys)
          return [] unless accept

          remove = "Next: remove accept: and because: from this rule."
          if level != accept && Levels.at_least?(level, accept)
            ["It is #{written(level)}, above the level the app accepts, #{accept.inspect}.\n#{remove}"]
          elsif accept == expected
            whose = pinkys ? ": the gap is Pinky's, not the app's" : ""
            ["accept: #{accept.inspect} lowers nothing, since Pinky expects #{expected.inspect} of this rule today#{whose}.\n#{remove}"]
          else
            []
          end
        end

        def written(level) = level == :searched ? @bounds.words : { proved: "proved", runtime: "checked at runtime only" }.fetch(level)

        def article(aggregate) = "any #{aggregate.name}"

        # The search's side of "checks that check nothing" (RFC 0007): what no explored run reached. Each one was never
        # seen within the bounds, which doesn't show it impossible.
        def never_created
          @aggregates.reject { |kind| @coverage.created.include?(kind) }.map do |kind|
            rules = kind.invariants.size + (kind.machine ? 1 : 0)
            seen(:never_created, kind, nil, "no run created #{article(kind)}, so #{rules == 1 ? "its rule wasn't" : "its #{rules} rules weren't"} searched",
                 "expose an operation or a flow that creates one, or check its bounds.")
          end
        end

        def never_reached
          @aggregates.select { |kind| @coverage.created.include?(kind) }.flat_map do |kind|
            machine = kind.machine or next []

            machine.statuses.reject { |status| @coverage.statuses.include?([kind, status]) }.map do |status|
              seen(:never_reached, kind, status, "no run brought #{article(kind)} to the status #{status}",
                   "check that an operation leads there and that its guards let a call through, or check the bounds.")
            end
          end
        end

        def never_accepted
          @exposed.reject { |called| @coverage.accepted.include?(called) }.map do |called|
            seen(:never_accepted, called, nil, "no run had #{called} accepted, so what it ensures wasn't searched",
                 "check its guards and its input's limits, or check the bounds.")
          end
        end

        # RFC 0004: every guard can refuse. Only the guards of what the search calls.
        def never_refuses
          @called.flat_map do |operation|
            operation.guards.reject { |guard| @coverage.refused.include?([operation, guard]) }.map do |guard|
              seen(:never_refuses, operation, guard, "the guard #{guard.sentence.inspect} of #{operation} never refused a call",
                   "if it protects a rule, a run should show it refuse: check the bounds. If nothing can make it refuse, remove it.")
            end
          end
        end

        # RFC 0004: every move of a machine can happen.
        def never_moves
          @aggregates.flat_map do |kind|
            machine = kind.machine or next []

            machine.moves.reject { |move| @coverage.moves.include?([kind, move]) }.map do |move|
              line = "on #{move.event.name.to_s.split("::").last}#{", from: :#{move.from}" if move.from}#{", to: :#{move.to}" if move.to}"
              seen(:never_moves, kind, move, "no run took the line `#{line}` of #{kind}'s machine",
                   "check that an operation emits #{move.event.name.to_s.split("::").last} from that status, or check the bounds.")
            end
          end
        end

        def seen(what, on, subject, problem, next_step)
          Vacuous.new(what:, on:, subject:, evidence: :never_seen,
                      message: "Never seen within the search's bounds: #{problem}, #{@bounds.words}.\nNext: #{next_step}")
        end
      end
    end
  end
end
