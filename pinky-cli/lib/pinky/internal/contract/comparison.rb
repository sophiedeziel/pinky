# frozen_string_literal: true

# Plain data, without the prover.
require "pinky/internal/levels"

module Pinky
  module Internal
    class Contract
      # What changed from one contract of a module to another, each change sorted as RFC 0008 says ("Comparing two
      # contracts"). It reads the two contracts and nothing else, so it can compare any two versions, whichever build of
      # Pinky wrote them.
      #
      # `kind` is
      # - :breaking, when a call that worked may now fail or mean something else, as when a value of a flow comes from
      #   somewhere else (RFC 0019);
      # - :weakening, when a rule or the search claims less (RFC 0012, RFC 0017, RFC 0023);
      # - :not_judged, when a call may mean something else and often doesn't, as when a flow's parts are in another order;
      # - :shown, for what is never judged: events, constants, fields and moves (RFC 0008, RFC 0016);
      # - :compatible, for anything else.
      class Comparison
        # `where` is the module, with the call, the rule or the part that changed. `related` are the rules that a change may
        # leave weaker: those that name the code of a guard or a refusal that is gone, or that a search with fewer values
        # stands for.
        Change = Data.define(:kind, :where, :message, :related)

        # A rule, with the module that declares it.
        Related = Data.define(:module, :rule)

        KINDS = %i[breaking weakening not_judged shown compatible].freeze

        # What no contract shows, to say wherever a comparison is printed (RFC 0008, "A gap to name"; RFC 0016, "What
        # conformance can't see").
        GAP = "Some changes don't show here: a guard made stricter or a rule loosened under the same sentence, another where in " \
              "a listing, and a refusal's message or its next step. Only a review of the code can find them."

        # Compares the contracts of an app, by module name. A module on one side only is all gone, or all new.
        def self.of_app(before, after)
          (before.keys | after.keys).sort.flat_map do |name|
            was = before[name]
            now = after[name]
            new(was || nothing(name, now), now || nothing(name, was), app: [before, after]).changes
          end
        end

        # A module that promises nothing. It has the search of the other side, since a module that isn't there has none.
        def self.nothing(name, other)
          search = other&.search or raise ArgumentError, "no contract of #{name} was given.\nNext: give one, before or after."
          Contract.new(format: FORMAT, module: name, calls: [], rules: [], search:, constants: [], aggregates: [], events: [])
        end
        private_class_method :nothing

        # `app` are the contracts of the whole app on each side, by module name: a flow's guards are often another
        # module's, and so are the rules they protect.
        def initialize(before, after, app: [{ before.module => before }, { after.module => after }])
          unless before.module == after.module
            raise ArgumentError, "#{before.module} and #{after.module} are two modules.\nNext: compare two contracts of one module."
          end

          @before = before
          @after = after
          @app = app
        end

        # Every change, the breaking ones first. Each difference has a line of its own, whatever else changed: one that no
        # line named would be hidden by any other.
        def changes
          @changes = none
          compare_calls
          compare_rules
          compare_search
          compare_shown
          @changes.each_with_index.sort_by { |change, at| [KINDS.index(change.kind) || 0, at] }.map(&:first)
        end

        private

        def none = []

        def add(kind, where, message, related = [])
          @changes << Change.new(kind:, where: [@after.module, *where].join(": "), message:, related:)
        end

        # What is on one side only, and what is on both, by what `key` gives.
        def match(before, after, &key)
          was = before.to_h { |one| [key.call(one), one] }
          now = after.to_h { |one| [key.call(one), one] }
          pairs = was.filter_map do |known, one|
            other = now[known]
            pair(one, other) if other
          end
          [was.except(*now.keys).values, now.except(*was.keys).values, pairs]
        end

        def pair(one, other) = [one, other]

        # The order of what is on both sides, which nothing else says.
        def compare_order(where, what, before, after, kind: :shown)
          was = before & after
          now = after & before
          add(kind, where, "the order of #{what} was #{was.join(", ")}, and is now #{now.join(", ")}") unless was == now
        end

        def compare_calls
          gone, added, both = match(@before.calls, @after.calls) { |one| one.name }
          gone.each { |call| add(:breaking, call.name, "it is no longer exposed", protected_by(call.guards)) }
          added.each { |call| add(:compatible, call.name, "it is new, and exposed to #{call.to}") }
          both.each { |was, now| compare_call(was, now) }
          compare_order(nil, "its calls", @before.calls.map(&:name), @after.calls.map(&:name))
        end

        def compare_call(was, now)
          # Flows and callers use it in two ways, and neither can do what the other does.
          add(:breaking, now.name, "it was exposed to #{was.to}, and is now exposed to #{now.to}") unless was.to == now.to
          if (was.kind == "listing") != (now.kind == "listing")
            add(:breaking, now.name, "it was #{article(was.kind)}, and is now #{article(now.kind)}, which answers in another way")
          end
          # The file has the sources of a flow's values, and an operation has none to compare them with.
          add(:not_judged, now.name, "it was #{article(was.kind)}, and is now #{article(now.kind)}: the same call may now mean something else") if [was.kind, now.kind].sort == %w[flow operation]
          compare_inputs(was, now)
          compare_whole(was, now)
          compare_answers(was, now)
          compare_guards(was, now)
          compare_refusals(was, now)
          compare_sources(was, now)
        end

        def article(kind) = kind == "operation" ? "an operation" : "a #{kind}"

        def compare_inputs(was, now)
          gone, added, both = match(was.inputs, now.inputs) { |one| one.name }
          # A call that still gives it is refused with :invalid_input.
          gone.each { |input| add(:breaking, now.name, "the input #{input.name} is gone, so a call that gives it is refused") }
          added.each { |input| add(:breaking, now.name, "the input #{input.name} is new, and every input is required") }
          both.each do |before, after|
            compare_type(now.name, before, after)
            compare_limits(now.name, before, after)
            compare_tried(was, now, before, after)
          end
          compare_order(now.name, "its inputs", was.inputs.map(&:name), now.inputs.map(&:name))
        end

        # An id of any aggregate takes more than the id of one. Any other change of type refuses what was given before.
        def compare_type(name, before, after)
          return if [before.type, before.of] == [after.type, after.of]

          looser = before.type == after.type && after.of.nil?
          add(looser ? :compatible : :breaking, name, "the input #{after.name} was #{typed(before)}, and is now #{typed(after)}")
        end

        def typed(field) = field.of ? "an id of #{field.of}" : field.type

        def compare_limits(name, before, after)
          return unless before.type == after.type

          compare_limit(before.min, after.min, 1) do |kind|
            add(kind, name, "the input #{after.name} had #{limited(:min, before.min)}, and now has #{limited(:min, after.min)}")
          end
          compare_limit(before.max, after.max, -1) do |kind|
            add(kind, name, "the input #{after.name} had #{limited(:max, before.max)}, and now has #{limited(:max, after.max)}")
          end
        end

        # Yields what a changed limit is. Without one, every number is taken. `side` is where a tighter one is: 1 for a min:,
        # and -1 for a max:.
        def compare_limit(was, now, side)
          return if was == now

          yield !now.nil? && (was.nil? || (now <=> was) == side) ? :breaking : :compatible
        end

        def limited(limit, number) = number ? "#{limit}: #{number}" : "no #{limit}:"

        # A value that was tried once, and that the limits allow, has to be tried still (RFC 0012, "In the contract"; RFC
        # 0016, "The ratchet"; RFC 0017, "In `pnk diff`"). It is a loss for the rules, though no caller sees it.
        def compare_tried(was, now, before, after)
          name = now.name
          # An operation that only flows use now has nothing of its own tried: its new `to` says so already.
          return if before.tried.nil? || after.tried.nil? || before.type != after.type

          remembered = before.tried + (before.not_allowed || [])
          lost = (remembered - after.tried).select { |value| after.allows?(value) }
          if lost.any?
            # It was given values that no chosen input has, so more inputs may have them (RFC 0023).
            chosen = "\nNext: raise inputs: in pinky.yml, since the inputs tried have only some of the values it is given." if after.given && after.tried.size < after.given.to_i
            add(:weakening, name, "the search no longer tries #{written(lost)} for the input #{after.name}, which its limits allow#{chosen}", linked_rules)
          end
          forgotten = remembered - after.tried - (after.not_allowed || []) - lost
          if forgotten.any?
            add(:weakening, name, "the file no longer remembers that #{written(forgotten)} was tried for the input #{after.name}, " \
                                  "so nothing would notice if its limits allow it again")
          end
          more = after.tried - before.tried
          # In part both times, neither choice contains the other, so neither claims more (RFC 0023).
          add(was.in_part && now.in_part ? :shown : :compatible, name, "the search now tries #{written(more)} for the input #{after.name}") if more.any?
          unheard = (after.not_allowed || []) - remembered
          add(:shown, name, "the file remembers #{written(unheard)} for the input #{after.name}, which the one before doesn't have") if unheard.any?
          compare_order(name, "the values tried for the input #{after.name}", before.tried, after.tried)
          compare_order(name, "the values remembered for the input #{after.name}", before.not_allowed || [], after.not_allowed || [])
        end

        def written(values) = values.map(&:inspect).join(", ")

        # Whether every input of the call is tried, and which are when they aren't (RFC 0023, "In the contract, and in `pnk
        # diff`").
        def compare_whole(was, now)
          changed = given_changes(was, now)
          if was.in_part && now.in_part
            # The same places among as many inputs, with other values in them.
            changed += other_limits(was, now)
            return if changed.empty?

            add(:shown, now.name, "it is tried in part, and its chosen inputs changed: #{changed.join("; ")}.\n" \
                                  "The inputs tried before may not be tried any more. A run that broke a rule can be gone without a correction.\n" \
                                  "Next: if a search found a run with this call that broke a rule, write that run as a test.")
          elsif now.in_part then compare_newly_in_part(was, now, changed)
          else
            if was.in_part
              add(made?(now) ? :compatible : :shown, now.name, "it was tried in part, and #{made?(now) ? "every one of its inputs is tried now" : "the search no longer makes it"}")
            end
            compare_kinds(was, now)
          end
        end

        # A higher bound alone loses no run: from each state that was reached, the call has the inputs it had. Only new states,
        # with more ids, take it over the limit. A file that doesn't say what it was given can't show that.
        def compare_newly_in_part(was, now, changed)
          return add(:shown, now.name, "the search makes it for the first time, and tries it in part") unless made?(was)

          unsaid = was.inputs.select { |input| input.plain_id? && input.kinds.nil? && now.inputs.any? { |other| other.name == input.name } }.map(&:name)
          changed += ["the file before doesn't say which kinds #{unsaid.join(", ")} was given"] if unsaid.any?
          if changed.empty?
            return add(:shown, now.name, "every one of its inputs was tried, and now some are left out in some states. It has the same fields, with as " \
                                         "many values, so only the ids that exist there, or inputs:, can have changed that")
          end

          add(:weakening, now.name, "every one of its inputs was tried, and now some are left out: #{changed.join("; ")}.\n" \
                                    "Next: ask for less in this call, or raise inputs: in pinky.yml.", linked_rules)
        end

        # On a call that is tried whole now. The search says no less, and nothing else names it.
        def compare_kinds(was, now)
          _, _, both = match(was.inputs, now.inputs) { |one| one.name }
          both.each { |before, after| kinds_changed(before, after).each { |said| add(:shown, now.name, said) } }
        end

        # Whether the search made the call. If not, it says of each input that nothing was tried.
        def made?(call) = call.to == "everyone" && call.inputs.none? { |input| input.tried&.empty? || input.kinds&.empty? }

        # What a call is given that isn't as before: its fields, their order, the values of each and the kinds of a plain id.
        # A file that doesn't say one is no difference here.
        def given_changes(was, now)
          gone, added, both = match(was.inputs, now.inputs) { |one| one.name }
          changed = gone.map { |input| "it no longer has the field #{input.name}" } + added.map { |input| "it has the new field #{input.name}" }
          changed << "its fields are in another order" if in_another_order?(was, now)
          changed + both.flat_map { |before, after| field_changes(before, after) }
        end

        def in_another_order?(was, now)
          before = was.inputs.map(&:name)
          after = now.inputs.map(&:name)
          before & after != after & before
        end

        def field_changes(before, after)
          return ["#{after.name} was #{typed(before)}, and is now #{typed(after)}"] unless [before.type, before.of] == [after.type, after.of]

          was = valued(before)
          now = valued(after)
          return ["#{after.name} was given #{was} values, and is now given #{now}"] if was && now && was != now

          kinds_changed(before, after)
        end

        # The fields that have as many values as before, and not the same ones.
        def other_limits(was, now)
          _, _, both = match(was.inputs, now.inputs) { |one| one.name }
          both.select { |before, after| before.type == after.type && valued(before) == valued(after) && [before.min, before.max] != [after.min, after.max] }
              .map { |_, after| "#{after.name} has other limits, so other values" }
        end

        # How many values it had: in a call that was tried whole, each was tried.
        def valued(field) = field.given || field.tried&.size

        def kinds_changed(before, after)
          was = before.kinds
          now = after.kinds
          return [] if was.nil? || now.nil? || was == now

          ["#{after.name} was given the kinds #{listed(was)}, and is now given #{listed(now)}"]
        end

        def listed(kinds) = kinds.empty? ? "none" : kinds.join(", ")

        def compare_answers(was, now)
          gone, added, both = match(was.answers, now.answers) { |one| one.name }
          gone.each { |answer| add(:breaking, now.name, "it no longer answers #{answer.name}") }
          added.each { |answer| add(:compatible, now.name, "it now answers #{answer.name}") }
          both.each do |before, after|
            next if [before.type, before.of] == [after.type, after.of]

            add(:breaking, now.name, "its answer #{after.name} was #{typed(before)}, and is now #{typed(after)}")
          end
          compare_order(now.name, "its answers", was.answers.map(&:name), now.answers.map(&:name))
        end

        # A guard is known by its operation and its sentence, so a reworded one is one gone and one new. Two parts of a flow
        # may be one operation: then each guard is there twice, and is counted.
        def compare_guards(was, now)
          gone, added, both = match(counted(was.guards), counted(now.guards)) { |guard, nth| [*known_by(guard), nth] }
          gone.each { |guard, _| add(:compatible, now.name, "the guard #{guard.sentence.inspect} of #{guard.operation} is gone", protected_by([guard])) }
          added.each { |guard, _| add(:breaking, now.name, "the guard #{guard.sentence.inspect} of #{guard.operation} is new, and refuses with :#{guard.refusal}") }
          both.each { |(before, _), (after, _)| compare_guard(now.name, before, after) }
          before, after = [was, now].map { |call| counted(call.guards).map { |guard, nth| "#{guard.sentence.inspect} of #{guard.operation}#{" (#{nth})" if nth > 1}" } }
          # A call that two guards refuse gets the code of the first.
          compare_order(now.name, "its guards", before || [], after || [], kind: turned?(guard_points(was), guard_points(now)) ? :breaking : :shown)
        end

        # Whether two points that refuse with different codes have changed places. Each has what it is known by, and its code.
        # Only those on both sides count.
        def turned?(before, after)
          codes = after.to_h
          places = names_of(after).each_with_index.to_h
          kept = before.select { |known, _| codes.key?(known) }
          kept.each_with_index.any? do |(known, code), at|
            kept.drop(at + 1).any? do |other, its|
              places.fetch(other) < places.fetch(known) && (code != its || codes[known] != codes[other])
            end
          end
        end

        def names_of(points) = points.map { |known, _| known }

        def guard_points(call) = counted(call.guards).map { |guard, nth| point([*known_by(guard), nth].inspect, guard.refusal) }

        # Whether two refusals of different codes, in two parts, have changed places: a call that both refuse then gets
        # another code. Only those on both sides count. The order of the guards inside one part is compared apart.
        def parts_turned?(before, after)
          was = places(before)
          now = places(after)
          kept = was.keys & now.keys
          kept.combination(2).any? do |one, other|
            one && other && one.last != other.last && (was.fetch(one) <=> was.fetch(other)).to_i * (now.fetch(one) <=> now.fetch(other)).to_i < 0
          end
        end

        # Where each refusal of a flow's parts is judged: the part's place, then its input, whether its aggregate exists, and
        # its guards. A value is judged by the first part that asks the same of it, whichever that is. So :invalid_input is
        # known by where the value comes from and by what is asked, since two parts may ask for other limits, :not_found by
        # where the id comes from, and a guard's code by its part. The first part that asks something is known by itself too,
        # whatever its limit: the limit may change in the same edit, and the part has moved all the same (#260).
        def places(parts)
          found = Hash.new
          numbered(parts).each_with_index do |(part, nth), at|
            part.refusals.each do |code|
              case code
              when "invalid_input"
                part.takes.each do |taken|
                  asked = { type: taken.type, of: taken.of, min: taken.min, max: taken.max }.compact
                  asked.each do |ask, limit|
                    value = "#{source(taken, parts).inspect} #{ask}:"
                    next if found.key?(["#{value} #{limit}", code])

                    found[["#{value} #{limit}", code]] = found[["#{value} by #{part.operation} #{nth}", code]] = [at, 0]
                  end
                end
              when "not_found"
                # A part that looks for an aggregate takes its id first.
                part.takes.first(1).each { |taken| found[[source(taken, parts).inspect, code]] ||= [at, 1] }
              else found[["#{part.operation} #{nth}", code]] ||= [at, 2]
              end
            end
          end
          found
        end

        def point(known, code) = [known, code]

        def counted(guards)
          seen = Hash.new(0)
          guards.map { |guard| [guard, seen[known_by(guard)] += 1] }
        end

        # An app may write a guard with the words that the machine's own one has.
        def known_by(guard) = [guard.operation, guard.sentence, guard.statuses.nil?]

        def compare_guard(name, before, after)
          unless before.refusal == after.refusal
            add(:breaking, name, "the guard #{after.sentence.inspect} of #{after.operation} refused with :#{before.refusal}, and now refuses with :#{after.refusal}")
          end
          was = before.statuses || []
          now = after.statuses || []
          refused = was - now
          let_through = now - was
          add(:breaking, name, "#{after.operation} is now refused in the status #{refused.join(", ")}") if refused.any?
          add(:compatible, name, "#{after.operation} is now accepted in the status #{let_through.join(", ")}") if let_through.any?
          compare_order(name, "the statuses of #{after.operation}", was, now)
        end

        # The codes, and the order they are judged in, once those that are gone are left out.
        def compare_refusals(was, now)
          gone = was.refusals.uniq - now.refusals
          added = now.refusals.uniq - was.refusals
          gone.each { |code| add(:compatible, now.name, "it no longer refuses with :#{code}", protected_by(was.guards.select { |guard| guard.refusal == code })) }
          added.each { |code| add(:breaking, now.name, "it can now refuse with :#{code}") }
          before = was.refusals - gone
          after = now.refusals - added
          return if before == after
          # One code can be judged at several points. At fewer of them a call is refused less, but only when nothing changed
          # places: a point that moved beside another of its code looks like one that is gone.
          if within?(after, before) && in_place?(was, now)
            return add(:compatible, now.name, "it refuses with #{coded(more_of(before, after))} at fewer points: #{coded(now.refusals)}")
          end
          if within?(before, after)
            return add(:breaking, now.name, "it can now refuse with #{coded(more_of(after, before))} at more points: #{coded(now.refusals)}")
          end

          add(:breaking, now.name, "its refusals were judged in the order #{coded(was.refusals)}, and are now judged in the order #{coded(now.refusals)}")
        end

        # The codes that `some` has more often than `others`.
        def more_of(some, others) = some.tally.select { |code, times| times > others.count(code) }.keys

        # Whether the parts and the guards found on both sides are in the order they were. Guards of one code may change
        # places among themselves.
        def in_place?(was, now)
          before = numbered(was.parts || []).map { |part, nth| "#{part.operation} #{nth}" }
          after = numbered(now.parts || []).map { |part, nth| "#{part.operation} #{nth}" }
          before & after == after & before && !turned?(guard_points(was), guard_points(now))
        end

        # Whether every one of `some` is in `all`, in the same order.
        def within?(some, all)
          left = all.dup
          some.all? { |one| left.shift(left.index(one)&.succ || left.size).last == one }
        end

        def coded(codes) = codes.empty? ? "no code" : codes.map { |code| ":#{code}" }.join(", ")

        # The rules that name the code of one of these guards, in the module of the guard's operation, on either side: a rule
        # that is gone too was protected by it.
        def protected_by(guards)
          guards.flat_map { |guard| rules_of(guard.operation.rpartition("::").first).select { |related| related.rule.refusal == guard.refusal } }.uniq
        end

        def rules_of(name)
          both = @app.flat_map { |contracts| contracts[name]&.rules || [] }
          both.uniq { |rule| identity(rule) }.map { |rule| Related.new(module: name, rule:) }
        end

        # The rules of every module that was searched with this one: those that flows link it to, directly or through others
        # (RFC 0012, "One search per module").
        def linked_rules
          links = @app.flat_map(&:values).flat_map { |contract| contract.calls.flat_map(&:parts).compact.map { |part| [contract.module, part.operation.rpartition("::").first] } }
          names = [@after.module]
          while (more = links.select { |link| link.any? { |name| names.include?(name) } }.flatten - names).any?
            names |= more
          end
          names.sort.flat_map { |name| rules_of(name) }
        end

        # What its parts are, and where each value comes from: one that a part takes, or that the flow answers. A value that
        # comes from somewhere else can make the same call mean something else, whichever way it moved, so it is breaking.
        # Parts in another order may do so too, and often don't, so that isn't judged (RFC 0019). The parts are matched by
        # their operation, in order.
        def compare_sources(was, now)
          return if was.parts.nil? || now.parts.nil?

          before = was.parts.map(&:operation)
          after = now.parts.map(&:operation)
          unless before == after
            add(:not_judged, now.name, "its parts were #{before.join(", ")}, and are now #{after.join(", ")}: the same call may now mean something else")
          end
          # The list of codes can look the same: when each of two parts has a :not_found and a guard, and both guards one code.
          if parts_turned?(was.parts, now.parts)
            add(:breaking, now.name, "two of its parts that refuse with different codes changed places, so a call that both refuse gets another code")
          end
          _, _, both = match(numbered(was.parts), numbered(now.parts)) { |part, nth| [part.operation, nth] }
          both.each do |(before, _), (after, _)|
            # When the flow's list changed, its own line says so.
            if was.refusals == now.refusals && before.refusals != after.refusals
              # Of two parts that act on one aggregate, the first says that it isn't found. When they change places, a call
              # still gets that code.
              add(names_in_order?(was.parts, now.parts) ? :breaking : :not_judged, now.name,
                  "#{after.operation} refused with #{coded(before.refusals)}, and now with #{coded(after.refusals)}")
            end
            gone, added, inputs = match(before.takes, after.takes) { |one| one.name }
            gone.each do |one|
              add(:not_judged, now.name, "#{after.operation} no longer takes #{one.name}, which came from #{sourced(one, was.parts)}: the same call may now mean something else")
            end
            added.each do |one|
              add(:not_judged, now.name, "#{after.operation} now takes #{one.name}, from #{sourced(one, now.parts)}: the same call may now mean something else")
              compare_asked(now, after.operation, Taken.new(name: one.name, from: one.from), one)
            end
            compare_order(now.name, "what #{after.operation} takes", before.takes.map(&:name), after.takes.map(&:name))
            inputs.each do |one, other|
              compare_asked(now, after.operation, one, other)
              compare_source(was, now, "#{after.operation} takes #{other.name}", one, other)
            end
          end
          _, _, answers = match(was.answered || [], now.answered || []) { |one| one.name }
          answers.each { |one, other| compare_source(was, now, "it answers #{other.name}", one, other) }
        end

        def compare_source(was, now, what, before, after)
          return if source(before, was.parts || []) == source(after, now.parts || [])

          add(:breaking, now.name, "#{what} from #{sourced(after, now.parts)}, and it came from #{sourced(before, was.parts)}: the same call may now mean something else")
        end

        def names_in_order?(before, after) = before.map(&:operation) == after.map(&:operation)

        # What a part asks of an earlier part's answer. Whatever isn't in the file is sure to hold, so that what is new there can
        # refuse a call that went through. What comes from the caller is judged as the flow's own input.
        def compare_asked(now, operation, before, after)
          return if after.part.nil?

          name = now.name
          asked = "#{operation} takes #{after.name} from #{sourced(after, now.parts)}"
          compare_asked_type(name, "#{asked}, and", before, after)
          compare_limit(before.min, after.min, 1) { |kind| add(kind, name, "#{asked}, and #{refuses(:min, before.min, after.min)}") }
          compare_limit(before.max, after.max, -1) { |kind| add(kind, name, "#{asked}, and #{refuses(:max, before.max, after.max)}") }
        end

        def compare_asked_type(name, asked, before, after)
          return if [before.type, before.of] == [after.type, after.of]

          wanted = after.of ? "an id of #{after.of}" : after.type
          add(wanted ? :breaking : :compatible, name, wanted ? "#{asked} now refuses one that isn't #{wanted}" : "#{asked} no longer refuses one for its type or its kind")
        end

        def refuses(limit, was, now)
          return "no longer refuses one past #{limit}: #{was}" unless now

          "now refuses one past #{limit}: #{now}#{was ? ", where it was #{was}" : ", which couldn't come from there before"}"
        end

        def numbered(parts)
          seen = Hash.new(0)
          parts.map { |part| [part, seen[part.operation] += 1] }
        end

        # A part that only moved in the list is the same source.
        def source(taken, parts)
          at = taken.part or return [taken.from, taken.input]

          [taken.from, taken.answer, parts.take(at).count { |part| part.operation == taken.from }]
        end

        # `parts` tell which one it is, when several are the same operation.
        def sourced(taken, parts)
          return "the caller's #{taken.input}" if taken.input

          _, _, nth = source(taken, parts || [])
          "what #{taken.from}#{" (#{nth})" if nth.is_a?(Integer) && nth > 1} answers as #{taken.answer}"
        end

        def identity(rule) = [rule.on, rule.kind, rule.sentence]

        def compare_rules
          gone, added, both = match(@before.rules, @after.rules) { |rule| identity(rule) }
          gone.each { |rule| add(:weakening, rule.on, "the #{rule.kind} #{rule.sentence.inspect} is gone") }
          added.each { |rule| add(known?(rule.level) ? :compatible : :weakening, rule.on, "the #{rule.kind} #{rule.sentence.inspect} is new, and #{leveled(rule.level)}") }
          both.each { |was, now| compare_rule(was, now) }
          before, after = [@before, @after].map { |contract| contract.rules.map { |rule| "#{rule.sentence.inspect} of #{rule.on} (#{rule.kind})" } }
          compare_order(nil, "its rules", before || [], after || [])
        end

        # A level that this version doesn't know is never a pass (RFC 0007), even when it is the same on both sides.
        def compare_rule(was, now)
          about = "the #{now.kind} #{now.sentence.inspect}"
          if !known?(now.level) || !known?(was.level)
            add(:weakening, now.on, "#{about} was #{leveled(was.level)}, and is now #{leveled(now.level)}, so nothing shows that it isn't weaker")
          elsif was.level != now.level
            stronger = Levels.at_least?(now.level.to_sym, was.level.to_sym)
            add(stronger ? :compatible : :weakening, now.on, "#{about} was #{leveled(was.level)}, and is now #{leveled(now.level)}")
          end
          unless was.refusal == now.refusal
            add(:shown, now.on, "#{about} named #{was.refusal ? ":#{was.refusal}" : "no code"}, and now names #{now.refusal ? ":#{now.refusal}" : "no code"}")
          end
          return if [was.accept, was.because] == [now.accept, now.because]

          add(:shown, now.on, "#{about} #{accepted(was)}, and now #{accepted(now)}")
        end

        def known?(level) = Levels::KNOWN.any? { |known| known.name == level }
        def leveled(level) = known?(level) ? level : "#{level.inspect}, a level this version of Pinky doesn't know"
        def accepted(rule) = rule.accept ? "accepts #{rule.accept}, because: #{rule.because}" : "accepts no lower level"

        # RFC 0012, "In the contract", RFC 0017, "In `pnk diff`", and RFC 0023.
        def compare_search
          was = @before.search
          now = @after.search
          compare_bound("steps:", was.steps, now.steps)
          compare_bound("per_kind:", was.per_kind, now.per_kind)
          compare_bound("states:", was.states, now.states)
          compare_limit_of_inputs(was, now)
          compare_bound("steps covered", was.steps_covered, now.steps_covered)
          # Not judged by itself: a search with more steps can stop early and have covered as many (RFC 0012), and one that
          # reaches more ids can leave inputs out in new states only (RFC 0023).
          add(:shown, "search", "it #{finished(was)}, and now it #{finished(now)}") unless finished(was) == finished(now)
          return if was.values == now.values

          # Only going back to samples is known to try no less.
          more = [was.values, now.values] == %w[field_limits field_limits_and_samples]
          # A call in part both times gets other inputs, and no more of them (RFC 0023).
          _, _, both = match(@before.calls, @after.calls) { |one| one.name }
          in_part = both.any? { |one, other| one.in_part && other.in_part }
          add(more ? (in_part ? :shown : :compatible) : :weakening, "search", "values: went from #{was.values} to #{now.values}")
        end

        # The call may be another module's, so this never says that one of this module's was tried in part.
        def finished(search)
          return "finished" if search.exhausted
          return "stopped early" if search.steps_covered < search.steps

          "covered every step, but left inputs out of a call, of this module or of one that flows link to it"
        end

        # A file of format 1 has no `inputs:`. Every call was tried whole then, so nothing says that the bound was lower.
        def compare_limit_of_inputs(was, now)
          before, after = was.inputs, now.inputs
          return compare_bound("inputs:", before, after) if before && after
          return if before == after

          add(:shown, "search", before ? "inputs: was #{before}, and the file no longer says it: every call was tried whole" : "inputs: is #{after}, and the file before doesn't say it: every call was tried whole")
        end

        def compare_bound(name, before, after)
          return if before == after

          add(after < before ? :weakening : :compatible, "search", "#{name} went from #{before} to #{after}")
        end

        # Shown, and never judged.
        def compare_shown
          compare_listed(@before.constants, @after.constants, "the constant") { |constant| constant.value }
          compare_listed(@before.aggregates, @after.aggregates, "the aggregate") { |_| "" }
          _, _, both = match(@before.aggregates, @after.aggregates) { |one| one.name }
          both.each do |was, now|
            compare_listed(was.fields, now.fields, "the field", now.name) { |field| described(field) }
            compare_moves(was, now)
          end
          compare_events
        end

        def compare_listed(before, after, what, where = nil, &told)
          gone, added, both = match(before, after) { |one| one.name }
          gone.each { |one| add(:shown, where, "#{what} #{one.name} is gone") }
          added.each { |one| add(:shown, where, "#{what} #{one.name} is new#{said(told.call(one))}") }
          both.each do |was, now|
            add(:shown, where, "#{what} #{now.name} was #{told.call(was)}, and is now #{told.call(now)}") unless told.call(was) == told.call(now)
          end
          compare_order(where, "#{what.delete_prefix("the ")}s", names(before), names(after))
        end

        def names(listed) = listed.map(&:name)

        def said(text) = text.empty? ? "" : ": #{text}"

        def described(field) = [typed(field), *("min: #{field.min}" if field.min), *("max: #{field.max}" if field.max)].join(", ")

        def compare_moves(was, now)
          before = moves(was)
          after = moves(now)
          (before - after).each { |move| add(:shown, now.name, "its machine no longer has #{move}") }
          (after - before).each { |move| add(:shown, now.name, "its machine now has #{move}") }
          compare_order(now.name, "its machine's lines", before, after)
        end

        def moves(aggregate)
          machine = aggregate.machine or return []

          ["machine :#{machine.name}, refusal: :#{machine.refusal}"] + machine.moves.map do |move|
            ["on #{move.event}", *("from: :#{move.from}" if move.from), *("to: :#{move.to}" if move.to), *("refusal: :#{move.refusal}" if move.refusal)].join(", ")
          end
        end

        def compare_events
          compare_listed(@before.events, @after.events, "the event") { |_| "" }
          _, _, both = match(@before.events, @after.events) { |one| one.name }
          both.each { |was, now| compare_listed(was.fields, now.fields, "the field", now.name) { |field| described(field) } }
        end
      end
    end
  end
end
