# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Gives each rule its level from what the proof and the search found, and adds what the search never reached to the
      # vacuity findings (#26). It decides nothing new about a rule: it reads the claims, the search's findings and coverage,
      # and the prover's vacuity findings, and it never gives a rule a level that one of them didn't earn.
      class Leveling
        # `claims` are the proof's, `search` the one that the levels are judged on and `seeds` the proof's own, which may be
        # the same. `operations` and `flows` are those that the modules expose, which the search calls, `vacuous` what the
        # prover showed checks nothing, `vacuity` the prover that is asked whether a guard can refuse, and `solver` the one Z3
        # that the proof and `vacuity` ask.
        def initialize(claims:, search:, seeds:, aggregates:, operations:, flows:, writing:, vacuity:, vacuous:, solver:)
          @claims = claims
          # escape: an empty Hash doesn't say what it will hold.
          @looked = {} #: Hash[Integer, Vacuity::answer]
          @solver = solver
          @search = search
          @searches = [search, seeds].uniq(&:object_id)
          @coverage = search.coverage
          @aggregates = aggregates
          @exposed = [*operations, *flows]
          @flow_parts = flows.to_h { |flow| [flow, flow.parts.map(&:operation)] }
          # A flow's parts are called by the search too, inside it.
          @called = (operations + flows.flat_map { |flow| flow.parts.map(&:operation) }).uniq
          @bounds = bounds_of(search)
          @writing = writing
          @texts = TriedTexts.new(search.bounds.strings, @coverage.refused, vacuity)
          # What the prover shows no call gets past, whatever the text.
          @impassable = vacuous.select { |found| found.what == :never_passes }.map(&:on)
          @vacuity = vacuity
          kept, vacuous = vacuous.partition { |found| kept?(found) }
          @kept = kept.to_h { |found| [found.subject.object_id, justification(found)] }
          @vacuous = vacuous.map { |found| undecided(found) } + never_created + never_reached + never_accepted + never_refuses + never_moves
        end

        # Why no rule is proved when a walk stopped, or nil: a gap of Pinky's (#236). Known once `levels` was asked.
        attr_reader :elsewhere

        # `past` is the gap of a walk for files that was left at its limit (FileWalks), or nil.
        def levels(past = nil)
          # Before the rules are leveled, so that every one of them hears it.
          @elsewhere = stopped_elsewhere || past
          rules = @claims.map { |claim| guarantee(claim) }
          Levels.new(rules:, vacuous: @vacuous, search: @bounds, unsteady:)
        end

        private

        # What comes after the place where a walk stopped was never followed, and a file that it would load can change what
        # any rule of the check rests on (#236). A walk that only looks for what checks nothing is left out when the proof
        # followed that operation, or an operation of that aggregate: the steps of the induction say where it stopped. The
        # walks that `unshown` makes later are of that kind, since only a proved rule is tried.
        def stopped_elsewhere
          followed = @claims.flat_map(&:steps).select { |step| step.paths.positive? }.filter_map(&:operation)
          followed += followed.map(&:aggregate)
          places = @solver.stops.reject { |about, _| followed.include?(about) }.filter_map { |_, path| place(path) }.uniq
          return if places.empty?

          others = places.size - 1
          PinkyGap.new("Not proved: #{places.first}" \
                       "#{", and there #{others == 1 ? "is" : "are"} #{Levels.counted(others, "other such place")}" if others.positive?}. A file that the code would load " \
                       "after that was never read, and could change what this rule rests on. This is a gap in Pinky, or code " \
                       "that the prover can't follow, so the rule still passes: taking out what stops the proof there brings proved back.")
        end

        # Where a walk stopped, or why one was never started, unless no values take that path.
        def place(path)
          outcome = path.outcome
          return unless outcome.is_a?(Prover::NoTranslation) && !@solver.ask(path.conditions, path.unknowns).is_a?(Prover::Unsatisfiable)

          # An aggregate with its own way of being made is no place in the code, and what to change is that.
          own = @aggregates.any? { |kind| kind.name == outcome.location }
          own ? outcome.reason : "Pinky stopped following the code at #{outcome.location}"
        end

        def bounds_of(search)
          Levels::Search.new(steps: search.bounds.steps, per_kind: search.bounds.per_kind, states: search.states,
                             exhausted: search.exhausted, covered: search.steps_covered, values: search.bounds.values,
                             inputs: search.bounds.inputs, left_out: search.left_out)
        end

        # Looked at last, since each guarantee may walk through the code and ask Z3 too.
        def unsteady
          found = @solver.unsteady or return
          reason = found.is_a?(Prover::NoTranslation) ? "the prover stopped following the code at #{found.location}: #{found.reason}" : found.reason
          Levels::Unsteady.new(reason:, next_step: found.next_step)
        end

        # A rule is proved when every step proves it and nothing shows it checks nothing; searched when no run broke it and
        # the search reached what it is about; else it is only checked at runtime (RFC 0004, "Levels of guarantee").
        def guarantee(claim)
          rule = claim.rule
          findings = claim.steps.flat_map(&:findings)
          gaps = claim.steps.flat_map(&:gaps).uniq
          pinkys = gaps.any?(PinkyGap)
          empty = @vacuous.select { |found| about?(found, claim) && found.evidence == :shown_impossible }
          # The runs that break the rule: the proof's, and those of the search the levels are judged on, which may go further.
          wrong = findings.select { |found| %i[counterexample fault].include?(found.kind) }.map(&:message)
          named = found_by_search.select { |found| found.rule.equal?(rule) }.map { |found| found.message.to_s } if wrong.empty?
          wrong += named.to_a
          # A rule that a finding names was broken alone, or first: no other finding is needed.
          broken = broken_in_search(claim) if wrong.empty?
          proved = claim.proved? && empty.empty? && named.to_a.empty? && broken.nil?
          untold = unshown(claim) if proved
          elsewhere = @elsewhere if proved && !untold
          pinkys ||= !elsewhere.nil?
          # Where the proof doesn't count, the search must have accepted every operation.
          unseen = unsearched(claim, proved_steps: !untold && !elsewhere) || broken || failed_in_search(claim)
          level = if proved && !untold && !elsewhere then :proved
                  elsif wrong.empty? && empty.empty? && unseen.nil? then :searched
                  else :runtime
                  end
          expected = pinkys ? :searched : :proved
          reasons = [*empty.map(&:message), *wrong, *findings.select { |found| found.kind == :unconfirmed }.map(&:message), *gaps.map { |gap| told(gap, level, rule.accept) }]
          reasons << untold_reason(claim, untold, level) if untold
          reasons << told(elsewhere, level, rule.accept) if elsewhere
          reasons << unseen if unseen && level != :proved
          reasons << FLOW_VACUITY if claim.on < Flow && level == :searched
          accept = rule.accept
          because = rule.because
          Levels::Guarantee.new(on: claim.on, rule:, level:, expected:, reason: (reasons.uniq.join("\n") unless level == :proved),
                                pinkys:, accept:, because:, search: @bounds,
                                problems: problems(rule, level, expected, [*wrong, *broken].compact, reasons),
                                notes: [*@kept[rule.object_id], *notes(level, expected, accept, pinkys)], out_of_time: untold == :out_of_time)
        end

        # Why nothing shows that a rule which would be proved checks anything, or nil when something does: it may be true
        # whatever happens, in a way that the prover can't follow, while every step gave it values it could. One that names
        # a limit is true by design.
        def unshown(claim)
          rule = claim.rule
          return unless rule.is_a?(Rule) && !@kept.key?(rule.object_id)

          # Kept, since `levels` may be asked twice: a second look, under its clock, could come to something else.
          found = @looked.fetch(claim.object_id) { @looked[claim.object_id] = @vacuity.falsified(claim.on, rule) }
          found unless found == :shown
        end

        # It leads with "Not proved": after "searched up to 5 steps", a reader takes what follows for a pass (tickoff). The
        # states of an aggregate with its own way of making one aren't known, so nothing was tried: that is the reason.
        def untold_reason(claim, untold, level)
          lead = "Not proved: Pinky couldn't tell whether this rule checks anything"
          on = claim.on
          kind = on < Operation ? on.aggregate : on
          own = Proof.own_making(kind) if kind < Aggregate
          return "#{lead}: #{own.reason}.\nNext: #{own.next_step}." if own

          follows = "write it with what the prover follows, such as a comparison like n.revision > 0"
          # No accept: here, since a level that the time lowered gives no contract, whatever the app accepts.
          if untold == :out_of_time
            return "#{lead}: trying it ran past the #{Vacuity::GUARD_SECONDS} seconds that Pinky gives a rule, " \
                   "so on a less loaded machine the level may differ.\nNext: make the rule quicker, or #{follows}."
          end

          "#{lead}: it found no state that breaks it, and can't follow it far enough to say that none does.\n" \
            "Next: #{follows}, or keep it with accept: #{level.inspect} and a because:."
        end

        ACCEPT_IT = /, or #{Regexp.escape(Prover::ACCEPT)}(?:, until it is translated)?/
        private_constant :ACCEPT_IT

        # What a gap says at this level. A rule that is only checked at runtime fails, so the app has something to do, even
        # where the gap is Pinky's. An app that accepts :searched or less isn't told to do so (#284).
        def told(gap, level, accept)
          message = gap.message.to_s
          message = message.sub(ACCEPT_IT, "") if accept && Levels.at_least?(:searched, accept)
          level == :runtime ? message.sub(/, so (the app has nothing to change|the rule still passes)[^\n]*\z/, ".") : message
        end

        # An invariant that is true whatever the state is how the app names a limit of the fields, and isn't vacuous, when
        # it is the limits that make it true and a guard refuses with its code (RFC 0008: a refusal code needs a rule).
        # The code alone shows nothing: `n == n` may carry any.
        def kept?(found)
          on = found.on
          rule = found.subject
          return false unless found.what == :always_true && on < Aggregate && rule.is_a?(Rule)

          !justified(found).empty? && @solver.about(on) { @vacuity.restates_limits?(on, rule) }
        end

        # Such a rule with a guard's code may name a real limit in a way that the prover can't settle. Then removing it
        # would be wrong advice, since it may be the rule that the code needs.
        def undecided(found)
          on = found.on
          rule = found.subject
          return found unless found.what == :always_true && on < Aggregate && rule.is_a?(Rule)
          return found if justified(found).empty? || @solver.about(on) { @vacuity.true_without_limits?(on, rule) }

          found.with(message: "may protect nothing: the rule #{rule.sentence.inspect} of #{on} is true whatever the state that " \
                              "the fields' limits allow, and Pinky couldn't tell whether the limits are what make it true.\n" \
                              "Next: write the limit plainly, such as n >= 1 for a field with min: 1, or keep the rule, " \
                              "with accept: :runtime and a because:.")
        end

        # The operations whose guards refuse with the code of an invariant that is true whatever the state.
        def justified(found)
          code = code_of(found) or return []
          @writing.select { |operation| operation.aggregate == found.on && operation.guards.any? { |guard| guard.refusal == code } }
        end

        # The refusal code that an invariant names, when the finding is about one.
        def code_of(found)
          rule = found.subject
          rule.refusal if found.on < Aggregate && rule.is_a?(Rule)
        end

        def justification(found)
          "This rule restates the fields' limits. It's kept because it justifies #{code_of(found).inspect} " \
            "(#{justified(found).join(", ")})."
        end

        # What both searches found. The proof's own is among them when the levels are judged on another one, so that
        # nothing it saw go wrong is forgotten.
        def found_by_search = @searches.flat_map(&:findings)

        NO_BOUND = "compare what it asks with the values the search tries, as no higher bound would give it others"

        # Pinky checks an operation's postcondition for one that is true whatever happens, and can't do so for a flow's yet.
        FLOW_VACUITY = "Pinky can't check yet whether a flow's postcondition is true whatever the flow does, so this " \
                       "\"searched\" may be vacuous. This is a gap in Pinky too."

        # Why the rule isn't searched though no finding names it: a step broke it together with an earlier rule, which the
        # finding names alone.
        def broken_in_search(claim)
          search = @searches.find { |one| one.coverage.broken.any? { |rule| rule.equal?(claim.rule) } } or return

          "A run of the search broke this rule, beside an earlier one that its finding names, #{bounds_of(search).words}.\n" \
            "Next: correct the guards that let this run through: the finding for the earlier rule shows the run."
        end

        # Why the rule isn't searched: a run ended in an error, or in a fault of Pinky's, in a call that could break it, so
        # the rule wasn't checked in that run.
        def failed_in_search(claim)
          @searches.each do |search|
            failed = search.findings.select { |found| %i[error fault].include?(found.kind) }.map { |found| found.run.steps.last&.operation }
            called = failed.compact.find { |one| could_break?(one, claim.on) } or next
            return "A run of the search ended in an error in #{called}, so it didn't check this rule in that run, #{bounds_of(search).words}."
          end
          nil
        end

        # Whether a call to an operation or a flow can break a rule declared on `on`. A read changes nothing, so it breaks
        # no rule, and a flow's own postconditions are broken only by the flow.
        def could_break?(called, on)
          return true if called == on
          return on < Aggregate && called.verb != :reads && called.aggregate == on if called < Operation
          return false if on < Flow

          parts = @flow_parts.fetch(called, []).reject { |part| part.verb == :reads }
          parts.include?(on) || parts.any? { |part| part.aggregate == on }
        end

        # Why the search didn't check the rule, or nil when it did. A rule is as strong as its weakest step (RFC 0007), so
        # the search must have accepted every operation whose step isn't proved, and created the aggregate an invariant or
        # a machine is about, or accepted the flow whose postcondition it is. Where nothing shows that the rule checks
        # anything, no step's proof counts: `proved_steps` is false, and every operation must have been accepted.
        def unsearched(claim, proved_steps:)
          on = claim.on
          if on < Aggregate && !@coverage.created.include?(on)
            return "No run of the search created #{article(on)}, so it never checked this rule, #{@bounds.words}."
          end
          return unaccepted(on) if on < Flow && !@coverage.accepted.include?(on)

          missed = claim.steps.reject { |step| proved_steps && step.proved? }.filter_map(&:operation).uniq.reject { |operation| @coverage.accepted.include?(operation) }
          return if missed.empty?

          "No run of the search accepted #{missed.join(", ")}, so the search never checked #{missed.size == 1 ? "its step" : "their steps"} " \
            "against this rule, #{@bounds.words}."
        end

        # Whether a vacuity finding is about this rule: the rule itself, the operation whose postcondition it is, or the
        # aggregate whose invariants or machine it is.
        def about?(found, claim)
          case found.what
          when :always_true then found.subject.equal?(claim.rule)
          when :never_passes then found.on == claim.on || unborn?(found, claim)
          # Everything follows from invariants that contradict each other, and every step from a state assumes them.
          when :contradictory then found.on == claim.on || (claim.on < Operation && claim.on.verb != :creates && claim.on.aggregate == found.on)
          else false
          end
        end

        def unaccepted(flow)
          # The search never calls a flow that isn't exposed, so no value it left out is the reason.
          next_step = if @exposed.include?(flow)
                        stopped_text([flow]) || with_values("check its guards and its input's limits, or #{further([flow])}.", [flow])
                      else
                        "expose it, so that the search calls it."
                      end
          "No run of the search accepted #{flow}, so it never checked this rule, #{@bounds.words}.\nNext: #{next_step}"
        end

        # When no call of any operation that creates the aggregate gets past its guards, no aggregate exists, and its rules
        # hold of nothing.
        def unborn?(found, claim)
          on = claim.on
          kind = on < Operation ? on.aggregate : on
          return false unless kind < Aggregate

          creating = @writing.select { |operation| operation.aggregate == kind && operation.verb == :creates }
          creating.include?(found.on) && creating.all? do |operation|
            @vacuous.any? { |other| other.what == :never_passes && other.evidence == :shown_impossible && other.on == operation }
          end
        end

        # Why the rule fails the check, each with what to do next. A broken rule and a fault in Pinky fail whatever the app
        # accepted: `wrong` says why.
        def problems(rule, level, expected, wrong, reasons)
          problems = wrong.dup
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
            creating = @writing.select { |operation| operation.aggregate == kind && operation.verb == :creates }
            seen(:never_created, kind, nil, "no run created #{article(kind)}, so #{rules == 1 ? "its rule wasn't" : "its #{rules} rules weren't"} searched",
                 stopped_text(creating) || to_create(creating), cause(creating))
          end
        end

        # When nothing exposed creates one, no bound and no value changes that.
        def to_create(creating)
          expose = "expose an operation or a flow that creates one"
          (creating & (@called | @exposed)).empty? ? "#{expose}." : with_values("#{expose}, or #{further(creating)}.", creating)
        end

        def never_reached
          @aggregates.select { |kind| @coverage.created.include?(kind) }.flat_map do |kind|
            machine = kind.machine or next []

            machine.statuses.reject { |status| @coverage.statuses.include?([kind, status]) }.map do |status|
              leading = machine.moves.select { |move| move.to == status }.map(&:event)
              calls = emitting(kind, leading)
              seen(:never_reached, kind, status, "no run brought #{article(kind)} to the status #{status}",
                   stopped_text(calls) || with_values("check that an operation leads there and that its guards let a call through, or #{further(calls)}.", calls), cause(calls))
            end
          end
        end

        def never_accepted
          @exposed.reject { |called| @coverage.accepted.include?(called) }.map do |called|
            seen(:never_accepted, called, nil, "no run had #{called} accepted#{", so what it ensures wasn't searched" if called.postconditions.any?}",
                 stopped_text([called]) || with_values("check its guards and its input's limits, or #{further([called])}.", [called]), cause([called]))
          end
        end

        # RFC 0004: every guard can refuse. Only the guards of what the search calls. One that the solver shows to keep a
        # rule can refuse, though the search's few values never made it: it isn't a finding.
        def never_refuses
          @called.flat_map do |operation|
            silent = operation.guards.reject { |guard| @coverage.refused.include?([operation, guard]) || @solver.unnoted { @vacuity.keeps_a_rule?(operation, guard) } }
            silent.map do |guard|
              seen(:never_refuses, operation, guard, "the guard #{guard.sentence.inspect} of #{operation} never refused a call",
                   stopped_text([operation], guard) ||
                   with_values("if it protects a rule, a run should show it refuse: #{further([operation])}.", [operation],
                               last: " If nothing can make it refuse, remove it."),
                   cause([operation], guard))
            end
          end
        end

        # RFC 0004: every move of a machine can happen.
        def never_moves
          @aggregates.flat_map do |kind|
            machine = kind.machine or next []

            machine.moves.reject { |move| @coverage.moves.include?([kind, move]) }.map do |move|
              event = move.event.name.to_s.split("::").last
              line = "on #{event}#{", from: :#{move.from}" if move.from}#{", to: :#{move.to}" if move.to}"
              calls = emitting(kind, [move.event])
              seen(:never_moves, kind, move, "no run took the line `#{line}` of #{kind}'s machine",
                   stopped_text(calls) || with_values("check that an operation emits #{event} from that status, or #{further(calls)}.", calls), cause(calls))
            end
          end
        end

        def emitting(kind, events)
          @writing.select { |operation| operation.aggregate == kind && !(operation.emits & events).empty? }
        end

        # What to do when a guard refuses every text that the search tries in each way there is to make these calls, or nil
        # when that isn't what stops them (#143). With `silent`, the guard must come before that one.
        def stopped_text(calls, silent = nil)
          stops = ways(calls).map { |way| @texts.stopping(way, silent) || uncreated(way, silent) }
          stop = stops.first
          return unless stop && stops.all? && !@impassable.include?(stop.operation)

          tried = @search.bounds.strings.map(&:inspect).join(" and ")
          "no text the search tries gets past the guard #{stop.guard.sentence.inspect} of #{stop.operation} (#{stop.field.name}). " \
            "The search tries #{tried}, and no bound changes that: write a test in test/ that makes the call with a text the guard allows."
        end

        # The next step where no text is what stops the calls: with field limits only, it names `values:` first (RFC 0017).
        # `values:` changes integers alone, so it can't help where a text is. When inputs were left out, the one that shows it
        # may be among them, so `inputs:` comes before all else, and neither `last` nor that no bound helps is known (RFC 0023,
        # "When something was never seen").
        def with_values(next_step, calls, last: "")
          short = short_of(calls).any?
          inputs = raise_inputs(calls) or return @search.bounds.next_step(next_step, bound: short, last:)

          @search.bounds.next_step("#{inputs}#{" If that doesn't help, #{further(calls)}." if short}", bound: true)
        end

        # What to do when a left-out input may be what hides these calls, or nil. None hides what the search never calls.
        def raise_inputs(calls) = (@search.raise_inputs(ways(calls)) if (calls & (@called | @exposed)).any?)

        # What the search calls to make one of these calls: itself, or each flow it is a part of.
        def ways(calls)
          flows = @flow_parts.filter_map { |flow, parts| flow unless (parts & calls).empty? }
          ((calls & @exposed) + flows).uniq
        end

        # The guard that keeps every creation from making an aggregate that this call needs, when no run made one.
        def uncreated(way, silent)
          parts = @texts.parts_of(way).map(&:operation)
          last = parts.index { |part| part.guards.any? { |guard| guard.equal?(silent) } }
          needing = parts.take(last ? last + 1 : parts.size).find { |part| part.verb != :creates && !@coverage.created.include?(part.aggregate) }
          return unless needing

          stops = ways(@writing.select { |one| one.verb == :creates && one.aggregate == needing.aggregate }).map { |creating| @texts.stopping(creating) }
          stops.first if stops.all?
        end

        # What of the search may have hidden these calls, as `stopped_text`, `with_values` and `further` say it in words.
        def cause(calls, silent = nil)
          return [:texts] if stopped_text(calls, silent)

          causes = short_of(calls)
          causes.unshift(:values) if @search.bounds.field_limits?
          causes.unshift(:inputs) if raise_inputs(calls)
          causes
        end

        # The bounds that can have cut a run of these calls short. A search that stopped at its cap is short of states. Calls
        # that only create, and are given no id, are tried from the start with every value they will ever get, so no bound
        # changes what they are given: a search that covered the first step gave them all it has. When `per_kind` left some
        # call unmade and `steps` cut runs short too, the search can't tell which one the missing run needed.
        def short_of(calls)
          calls &= @called | @exposed
          # An operation that the search never calls isn't helped by any bound.
          return [] if calls.empty? || (@search.steps_covered >= 1 && (calls + flows_of(calls)).all? { |called| tried_at_once?(called) })
          return [:states] if @search.stopped?

          full = @coverage.full.any?
          return @coverage.deeper ? %i[steps per_kind] : [:per_kind] if full

          @coverage.deeper ? [:steps] : []
        end

        # The flows among these calls, and those that have one as a part.
        def flows_of(calls) = @flow_parts.filter_map { |flow, parts| flow if calls.include?(flow) || !(parts & calls).empty? }

        # What to do to search further for these calls (#26), with the bounds that can have cut a run short. A kind that was
        # full where a flow that has one of the calls wasn't made is named.
        def further(calls)
          return "expose one that does" if (calls & (@called | @exposed)).empty?

          short = short_of(calls)
          return NO_BOUND if short.empty?
          return "raise #{short.first}: in pinky.yml" unless short.include?(:per_kind)

          flows = flows_of(calls & (@called | @exposed))
          full = @coverage.full.filter_map { |called, kind| kind if flows.include?(called) }.uniq
          unless full.empty?
            steps = "steps:, or " if @coverage.deeper
            return "raise #{steps}per_kind: to #{@search.bounds.per_kind + 1} for #{full.join(" and ")} in pinky.yml"
          end

          # A kind was full, but not where these calls are made: whether more of it would give them other states, the search
          # can't tell.
          @coverage.deeper ? "raise steps: or per_kind: in pinky.yml" : "#{NO_BOUND.split(",").first}, or raise per_kind: in pinky.yml"
        end

        # Whether the search tries a call from the empty system with all it will ever give it: an operation or a flow that
        # only creates, and no more of a kind than `per_kind` allows. An id field is given more ids in longer runs.
        def tried_at_once?(called)
          if called < Operation
            return called.verb == :creates && without_ids?(called.input)
          end

          parts = @flow_parts.fetch(called, [])
          parts.all? { |part| part.verb == :creates && without_ids?(part.input) } &&
            parts.map(&:aggregate).tally.values.all? { |count| count <= @search.bounds.per_kind }
        end

        def without_ids?(input) = input.fields.none? { |field| field.type == Id }

        def seen(what, on, subject, problem, next_step, cause)
          Vacuous.new(what:, on:, subject:, evidence: :never_seen, problem:, cause:,
                      message: "Never seen within the search's bounds: #{problem}, #{@bounds.words}.\nNext: #{next_step}")
        end
      end
    end
  end
end
