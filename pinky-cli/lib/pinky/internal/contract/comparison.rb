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
        # stands for. `next_step` is what to do about it, when there is something to say of this change alone.
        # `subject` says what a weakening is about, for `--ratchet` (RFC 0016, "Loosening it"), and is nil for the rest.
        Change = Data.define(:kind, :module, :where, :message, :related, :next_step, :subject) do
          # @implements Change

          def initialize(kind:, module:, where:, message:, related:, next_step:, subject: nil) = super
        end

        # What a weakening is about. `what` is :rule_gone, :rule_lower, :bound, :values, :in_part or :lost, or for a row of a
        # spec :row_gone, :row_open, :row_lower or :outside. `on` is what declares the rule, the call, or the row's group. `name`
        # is the rule's sentence, the bound (steps, per_kind, states, inputs or steps_covered), `values:` as it is now, the
        # input, or the row's name. `level` is the rule's or the row's level now, `bound` the bound's value now, and `values`
        # those that are lost.
        Subject = Data.define(:what, :on, :name, :level, :bound, :values) do
          # @implements Subject

          def initialize(what:, on: nil, name: nil, level: nil, bound: nil, values: nil) = super
        end

        # A rule, with the module that declares it.
        Related = Data.define(:module, :rule)

        KINDS = %i[breaking weakening not_judged shown compatible].freeze

        # What no contract shows, to say wherever a comparison is printed (RFC 0008, "A gap to name"; RFC 0016, "What
        # conformance can't see").
        GAP = "Some changes don't show here: a guard made stricter or a rule loosened under the same sentence, what an operation does " \
              "with its inputs and which events it emits, another where in a listing, a refusal's message or its next step, what a method of the app computes for an answer, and another value of a constant that isn't written out in the code. Only a review of the code can find them."

        # RFC 0022, "What this costs".
        NOT_WRITTEN = "nothing, unless its value should be written out. It may come from outside the code, so the contract doesn't have it."
        private_constant :NOT_WRITTEN

        NEW_IN_PART = "it is new, and some of its inputs are left out"
        FIRST_MADE = "the search makes it for the first time, and tries it in part"
        private_constant :NEW_IN_PART, :FIRST_MADE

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
          compare_spec
          @changes.each_with_index.sort_by { |change, at| [KINDS.index(change.kind) || 0, at] }.map(&:first)
        end

        private

        def none = []

        def add(kind, where, message, related = [], next_step: nil, subject: nil)
          @changes << Change.new(kind:, module: @after.module, where: [@after.module, *where].join(": "), message:, related:, next_step:, subject:)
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
          added.each do |call|
            add(:compatible, call.name, "it is new, and exposed to #{call.to}")
            add(:shown, call.name, NEW_IN_PART) if call.in_part
          end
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
          lost = compare_lost(name, before, after)
          forgotten = remembered - after.tried - (after.not_allowed || []) - lost
          if forgotten.any?
            add(:weakening, name, "the file no longer remembers that #{written(forgotten)} was tried for the input #{after.name}, " \
                                  "so nothing would notice if its limits allow it again", subject: lost_values(name, after, forgotten))
          end
          compare_more(was, now, before, after)
          unheard = (after.not_allowed || []) - remembered
          add(:shown, name, "the file remembers #{written(unheard)} for the input #{after.name}, which the one before doesn't have") if unheard.any?
          compare_order(name, "the values remembered for the input #{after.name}", before.not_allowed || [], after.not_allowed || [])
        end

        # The values that were tried, that the limits allow, and that aren't tried any more.
        def compare_lost(name, before, after)
          tried = after.tried.to_a
          lost = (before.tried.to_a + before.not_allowed.to_a - tried).select { |value| after.allows?(value) }
          return lost if lost.empty?

          # It was given values that no chosen input has, so more inputs may have them (RFC 0023).
          chosen = "raise inputs: in pinky.yml, since the inputs tried have only some of the values it is given." if after.given && tried.size < after.given.to_i
          add(:weakening, name, "the search no longer tries #{written(lost)} for the input #{after.name}, which its limits allow", linked_rules,
              next_step: chosen, subject: lost_values(name, after, lost))
          lost
        end

        # A linked call is named "search: Module.call".
        def lost_values(name, input, values) = Subject.new(what: :lost, on: name.delete_prefix("search: "), name: input.name, values:)

        def over_inputs = Subject.new(what: :in_part, bound: @after.search.inputs)

        # The values that weren't tried before, and the order of the others.
        def compare_more(was, now, before, after)
          more = after.tried.to_a - before.tried.to_a
          # In part both times, neither choice contains the other, so neither claims more (RFC 0023).
          add(was.in_part && now.in_part ? :shown : :compatible, now.name, "the search now tries #{written(more)} for the input #{after.name}") if more.any?
          compare_order(now.name, "the values tried for the input #{after.name}", before.tried.to_a, after.tried.to_a)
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
                                  "The inputs tried before may not be tried any more. A run that broke a rule can be gone without a correction.",
                next_step: "if a search found a run with this call that broke a rule, write that run as a test.")
          elsif now.in_part then compare_newly_in_part(was, now, changed)
          else
            compare_whole_again(now) if was.in_part
            compare_kinds(was, now)
          end
        end

        # Not every call shows whether the search made it: one that only takes ids of a known kind has nothing that was tried.
        def compare_whole_again(now)
          if never_made?(now) then add(:shown, now.name, "it was tried in part, and the search no longer makes it")
          elsif now.inputs.any? { |input| input.tried || input.kinds } then add(:compatible, now.name, "it was tried in part, and every one of its inputs is tried now")
          else add(:shown, now.name, "it was tried in part, and none of its inputs is left out now. The file doesn't say whether the search still makes it")
          end
        end

        # A higher bound alone loses no run: from each state that was reached, the call has the inputs it had. Only new states,
        # with more ids, take it over the limit. A file that doesn't say what it was given can't show that.
        # `note` is what else a reader has to know of a loss.
        def compare_newly_in_part(was, now, changed, note = "")
          return add(:shown, now.name, FIRST_MADE) if never_made?(was)

          changed += unsaid(was, now)
          if changed.empty?
            return add(:shown, now.name, "none of its inputs was left out, and now some are left out in some states. It has the same fields, with as " \
                                         "many values, so only the ids that exist there, or inputs:, can have changed that")
          end

          add(:weakening, now.name, "none of its inputs was left out, and now some are: #{changed.join("; ")}.#{note}", linked_rules,
              next_step: "ask for less in this call, or raise inputs: in pinky.yml.", subject: over_inputs)
        end

        # What the earlier file doesn't say of the inputs on both sides.
        def unsaid(was, now)
          _, _, both = match(was.inputs, now.inputs) { |one| one.name }
          kinds = both.filter_map { |before, _| before.name if before.plain_id? && before.kinds.nil? }
          counts = both.filter_map { |before, after| before.name if valued(before).nil? && valued(after) }
          said = kinds.map { |name| "the file before doesn't say which kinds #{name} was given" }
          said + counts.map { |name| "the file before doesn't say how many values #{name} was given" }
        end

        # On a call that is tried whole now. The search says no less, and nothing else names it. The order of the kinds only
        # decides which inputs are chosen, so it says nothing of a call that was whole before too.
        def compare_kinds(was, now)
          _, _, both = match(was.inputs, now.inputs) { |one| one.name }
          both.each do |before, after|
            next if !was.in_part && before.kinds&.sort == after.kinds&.sort

            kinds_changed(before, after).each { |said| add(:shown, now.name, said) }
          end
        end

        # Whether the search never made the call, by what the file says: that nothing was tried of an input.
        def never_made?(call) = call.to != "everyone" || call.inputs.any? { |input| input.tried&.empty? || input.kinds&.empty? }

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
        def linked_rules = linked_modules(@app).sort.flat_map { |name| rules_of(name) }

        # This module and those that flows link it to in these apps, directly or through others: they are searched together.
        def linked_modules(apps)
          links = apps.flat_map(&:values).flat_map { |contract| contract.calls.flat_map(&:parts).compact.map { |part| [contract.module, part.operation.rpartition("::").first] } }
          names = [@after.module]
          while (more = links.select { |link| link.any? { |name| names.include?(name) } }.flatten - names).any?
            names |= more
          end
          names
        end

        # What its parts are, and where each value comes from: one that a part takes, or that the flow answers. A value that
        # comes from somewhere else can make the same call mean something else, whichever way it moved, so it is breaking.
        # Parts in another order may do so too, and often don't, so that isn't judged (RFC 0019). A part that is gone, and an
        # input that a part no longer takes, are breaking, whatever is new beside them: a new name can hide a value that moved
        # (RFC 0025). The parts are matched by their operation, in order.
        def compare_sources(was, now)
          # A flow that is now an operation has none of its parts, whatever the operation does in their place.
          gone_parts(was, now, was.parts || []) if now.kind == "operation"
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
          gone, new_parts, both = match(numbered(was.parts), numbered(now.parts)) { |part, nth| [part.operation, nth] }
          gone_parts(was, now, gone.map(&:first))
          new_parts.each { |part, _| compare_new_part(now.name, was.parts, now.parts, part) }
          both.each do |(before, _), (after, _)|
            # When the flow's list changed, its own line says so.
            if was.refusals == now.refusals && before.refusals != after.refusals
              # Of two parts that act on one aggregate, the first says that it isn't found. When they change places, a call
              # still gets that code.
              add(names_in_order?(was.parts, now.parts) ? :breaking : :not_judged, now.name,
                  "#{after.operation} refused with #{coded(before.refusals)}, #{after.refusals.empty? ? "which another part of the flow does now" : "and now with #{coded(after.refusals)}"}")
            end
            untaken, added, inputs = match(before.takes, after.takes) { |one| one.name }
            untaken.each do |one|
              add(:breaking, now.name, "#{after.operation} no longer takes #{one.name}, which came from #{sourced(one, was.parts)}: the same call may now mean something else")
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

        # Of several parts of one operation, no file tells which ones are gone (printfarm, on #323). So they are counted.
        def gone_parts(was, now, parts)
          parts.map(&:operation).tally.each do |operation, gone|
            all = was.parts.to_a.count { |part| part.operation == operation }
            which = if all == 1 then "its part"
                    elsif gone == all then "its #{all} parts"
                    else "#{gone == 1 ? "one" : gone} of its #{all} parts"
                    end
            add(:breaking, now.name, "#{which} #{operation} #{gone == 1 ? "is" : "are"} gone")
          end
        end

        def compare_source(was, now, what, before, after)
          return if source(before, was.parts || []) == source(after, now.parts || [])

          add(:breaking, now.name, "#{what} from #{sourced(after, now.parts)}, and it came from #{sourced(before, was.parts)}: the same call may now mean something else",
              next_step: moved(was, now, before, after))
        end

        # What to do about a value that comes from somewhere else (RFC 0019, "What `pnk diff` says"). When what moved it is an
        # answer that took the name of the one before, another name for the new one leads back.
        def moved(was, now, before, after)
          part = now.parts&.fetch(after.part - 1) if after.part
          unless part && !known_source?(was, after, now) && hidden?(was, now, before, after)
            return "make sure that every caller still means the same by this call, or take the value from where it came."
          end

          # No contract says that an operation stopped answering what its flow doesn't use.
          still = "if #{before.from} still answers #{before.answer}, " if before.part
          kept = "#{still}to keep #{sourced(before, was.parts)}, rename #{after.answer} of #{after.from}"
          # Another part may hide the value too, and no contract has an answer that is hidden and that nothing uses.
          equal = "#{"If not, answer it there again first. " if before.part}Then run pnk check and pnk diff again. If the two are always equal, say so in the pull request."
          # Its part line would rename what it takes too, and ask callers for a new input.
          if part.takes.any? { |taken| taken.name == after.answer }
            return "#{kept} in its answers. One that emits has it from its event, and one that reads from its aggregate, where a method can give it another name. #{equal}"
          end

          line = ", at its part #{after.part}" if now.parts.to_a.count { |one| one.operation == part.operation } > 1
          "#{kept} in the flow#{line}: part #{part.operation.delete_prefix("#{@after.module}::")}, #{after.answer}: :another_name. #{equal}"
        end

        # Whether a value of the flow came from there. A flow answers all that its parts answer.
        def known_source?(flow, after, now)
          place = source(after, now.parts || [])
          parts = flow.parts || []
          (parts.flat_map(&:takes) + (flow.answered || [])).any? { |taken| source(taken, parts) == place }
        end

        # Whether the new answer hides the one that the value came from. That one is in an earlier part then, and the flow
        # doesn't answer it: under another name, it would. What the caller gives is hidden by an answer of the same name only (chirp,
        # on #322).
        def hidden?(was, now, before, after)
          unless before.part
            place = source(after, now.parts || [])
            return (now.answered || []).none? { |taken| taken.name != before.input && source(taken, now.parts || []) == place }
          end

          operation, _, nth = source(before, was.parts || [])
          place = numbered(now.parts || []).index { |part, at| part.operation == operation && at == nth }
          !place.nil? && place + 1 < after.part.to_i && !known_answer?(now, before, was) && same_part?(was, now, before.part.to_i - 1, place)
        end

        # Whether the part at `place` is the one that was at `old`. Several parts of one operation are only known by their order,
        # and one that is added before another takes its place (chirp, on #322). Then it is the same only when what it takes
        # comes from where it did.
        def same_part?(was, now, old, place)
          before, after = was.parts || [], now.parts || []
          one, other = before.fetch(old), after.fetch(place)
          return true if [before, after].all? { |parts| parts.one? { |part| part.operation == one.operation } }

          one.takes.map { |taken| [taken.name, source(taken, before)] } == other.takes.map { |taken| [taken.name, source(taken, after)] }
        end

        def known_answer?(flow, before, was)
          place = source(before, was.parts || [])
          (flow.answered || []).any? { |taken| source(taken, flow.parts || []) == place }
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

        # A new part may ask more of an earlier part's answer than any part of the flow did. Then a call that went through
        # is refused, wherever the new part is (#328). What the parts asked before is what that value had to fit.
        def compare_new_part(name, before, after, part)
          part.takes.each do |taken|
            next unless taken.part

            place = source(taken, after)
            asked = before.flat_map(&:takes).select { |one| one.part && source(one, before) == place }
            fitted = Taken.new(name: taken.name, from: taken.from, type: (taken.type if asked.any? { |one| one.type == taken.type }),
                               of: (taken.of if asked.any? { |one| one.of == taken.of }), min: asked.filter_map(&:min).max, max: asked.filter_map(&:max).min)
            said = "its new part #{part.operation} takes #{taken.name} from #{sourced(taken, after)}"
            compare_new_type(name, said, fitted, taken)
            compare_limit(fitted.min, taken.min, 1) { |kind| add(kind, name, "#{said}, and refuses one past #{new_limit(:min, fitted.min, taken.min)}") if kind == :breaking }
            compare_limit(fitted.max, taken.max, -1) { |kind| add(kind, name, "#{said}, and refuses one past #{new_limit(:max, fitted.max, taken.max)}") if kind == :breaking }
          end
        end

        def compare_new_type(name, said, fitted, taken)
          wanted = taken.of ? "an id of #{taken.of}" : taken.type
          add(:breaking, name, "#{said}, and refuses one that isn't #{wanted}, which no part refused before") if wanted && [fitted.type, fitted.of] != [taken.type, taken.of]
        end

        def new_limit(limit, was, now) = "#{limit}: #{now}, #{was ? "where the flow refused one past #{limit}: #{was}" : "which no part refused before"}"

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
          gone.each { |rule| add(:weakening, rule.on, "the #{rule.kind} #{rule.sentence.inspect} is gone", subject: Subject.new(what: :rule_gone, on: rule.on, name: rule.sentence)) }
          added.each { |rule| add(known?(rule.level) ? :compatible : :weakening, rule.on, "the #{rule.kind} #{rule.sentence.inspect} is new, and #{leveled(rule.level, @after)}") }
          both.each { |was, now| compare_rule(was, now) }
          before, after = [@before, @after].map { |contract| contract.rules.map { |rule| "#{rule.sentence.inspect} of #{rule.on} (#{rule.kind})" } }
          compare_order(nil, "its rules", before || [], after || [])
        end

        # A level that this version doesn't know is never a pass (RFC 0007), even when it is the same on both sides.
        def compare_rule(was, now)
          about = "the #{now.kind} #{now.sentence.inspect}"
          if !known?(now.level) || !known?(was.level)
            add(:weakening, now.on, "#{about} was #{leveled(was.level, @before)}, and is now #{leveled(now.level, @after)}, so nothing shows that it isn't weaker")
          elsif was.level != now.level
            stronger = Levels.at_least?(now.level.to_sym, was.level.to_sym)
            add(stronger ? :compatible : :weakening, now.on, "#{about} was #{leveled(was.level, @before)}, and is now #{leveled(now.level, @after)}",
                subject: (Subject.new(what: :rule_lower, on: now.on, name: now.sentence, level: now.level) unless stronger))
          end
          unless was.refusal == now.refusal
            add(:shown, now.on, "#{about} named #{was.refusal ? ":#{was.refusal}" : "no code"}, and now names #{now.refusal ? ":#{now.refusal}" : "no code"}")
          end
          return if [was.accept, was.because] == [now.accept, now.because]

          add(:shown, now.on, "#{about} #{accepted(was)}, and now #{accepted(now)}")
        end

        def known?(level) = Levels::KNOWN.any? { |known| known.name == level }

        # A level in words. "searched" has the bounds of the search in `contract` beside it, as everywhere (RFC 0015, row 14; #112).
        def leveled(level, contract)
          return "#{level.inspect}, a level this version of Pinky doesn't know" unless known?(level)
          return level unless level == "searched"

          search = contract.search
          values = values(search.values) or return level
          # A contract records which calls were tried in part, and not how many inputs each one had.
          # escape: a contract names a call by its text, and the words only print it.
          left_out = (_ = [*contract.calls.select(&:in_part).map { |call| "#{contract.module}.#{call.name}" }, *linked(contract).keys].to_h { |name| [name, nil] })
          Levels::Search.new(steps: search.steps, per_kind: search.per_kind, states: search.states, exhausted: search.exhausted, covered: search.steps_covered,
                             values:, inputs: search.inputs.to_i, left_out:).words
        end

        # The values that a search tried, as a contract names them (RFC 0017), or nil for a choice that this version doesn't know.
        def values(named)
          case named
          when "field_limits" then :field_limits
          when "field_limits_and_samples" then :field_limits_and_samples
          end
        end

        def accepted(rule) = rule.accept ? "accepts #{rule.accept}, because: #{rule.because}" : "accepts no lower level"

        # RFC 0012, "In the contract", RFC 0017, "In `pnk diff`", and RFC 0023.
        def compare_search
          was = @before.search
          now = @after.search
          compare_bound("steps:", was.steps, now.steps, :steps)
          compare_bound("per_kind:", was.per_kind, now.per_kind, :per_kind)
          compare_bound("states:", was.states, now.states, :states)
          compare_limit_of_inputs(was, now)
          compare_bound("steps covered", was.steps_covered, now.steps_covered, :steps_covered)
          # Not judged by itself: a search with more steps can stop early and have covered as many (RFC 0012), and one that
          # reaches more ids can leave inputs out in new states only (RFC 0023).
          add(:shown, "search", "it #{finished(@before)}, and now it #{finished(@after)}") unless ending(was) == ending(now)
          compare_linked
          return if was.values == now.values

          # Only going back to samples is known to try no less.
          more = [was.values, now.values] == %w[field_limits field_limits_and_samples]
          # A call in part both times gets other inputs, and no more of them (RFC 0023).
          _, _, both = match(@before.calls, @after.calls) { |one| one.name }
          in_part = both.any? { |one, other| one.in_part && other.in_part } || (linked(@before).keys & linked(@after).keys).any?
          add(more ? (in_part ? :shown : :compatible) : :weakening, "search", "values: went from #{was.values} to #{now.values}", subject: (Subject.new(what: :values, name: now.values) unless more))
        end

        def ending(search)
          return :finished if search.exhausted

          search.steps_covered < search.steps ? :stopped : :in_part
        end

        def finished(contract)
          case ending(contract.search)
          when :finished then "finished"
          when :stopped then "stopped early"
          else "covered every step, but left inputs out of #{[*contract.calls.select(&:in_part).map(&:name), *linked(contract).keys].join(", ")}"
          end
        end

        # The calls of other modules that this module's search left inputs out of (RFC 0023). What this search gave one is
        # beside its name. When none was left out before, only the other module's file has what it was given then.
        def compare_linked
          was = linked(@before)
          now = linked(@after)
          now.each do |name, call|
            next if said_there?(name)

            before = was[name]
            if before
              compare_whole(before, call)
              _, _, both = match(before.inputs, call.inputs) { |one| one.name }
              both.select { |one, other| one.type == other.type }.each do |one, other|
                compare_lost(call.name, one, other)
                compare_more(before, call, one, other)
              end
            else compare_newly_linked(name, call)
            end
          end
          was.except(*now.keys).each { |name, call| compare_no_longer_linked(name, call) unless said_there?(name) }
        end

        # A call that this search left inputs out of, and doesn't any more. If it still has too many inputs, it isn't made: else
        # some would be left out. How many it has can come from the other module's file (`given_here`).
        def compare_no_longer_linked(name, was)
          home = @app.last&.fetch(name.rpartition(".").first, nil)
          now = home&.calls&.find { |call| call.name == name.rpartition(".").last }
          if home && !(now && now.to == "everyone" && linked_modules(@app.last(1)).include?(home.module))
            return add(:shown, was.name, "this search left some of its inputs out, and no longer makes it: it is gone, or no flow links it to this module")
          end

          given = given_here(now, home.search, @after.search, was, @before.search) if home && now
          least = given ? given.inputs.reduce(1) { |all, input| all * [input.kinds&.size || input.given.to_i, 1].max.to_i } : 0
          if least > (@after.search.inputs || least)
            return add(:weakening, was.name, "this search tried it in part, and no longer makes it: it has more inputs than inputs: allows, and none was left out", linked_rules,
                       next_step: "raise per_kind: or steps: in pinky.yml, so that the search makes it.", subject: over_inputs)
          end

          add(:shown, was.name, "this search left some of its inputs out, and now leaves none out. No file says whether it still makes it")
        end

        # By the module and the name, each as a call that this search made.
        def linked(contract)
          contract.search.linked_in_part.to_a.to_h do |call|
            name = "#{call.module}.#{call.name}"
            [name, Call.new(name: "search: #{name}", kind: "flow", to: "everyone", in_part: true, inputs: call.inputs, answers: [], guards: [], refusals: [],
                            parts: nil, answered: nil)]
          end
        end

        # Modules with the same bounds have one search, and then the other module's own line says it. So it isn't said twice.
        def said_there?(name)
          homes = @app.map { |contracts| contracts[name.rpartition(".").first] }
          calls = homes.map { |home| home&.calls&.find { |call| call.name == name.rpartition(".").last } }
          [@before, @after].zip(homes, calls).all? do |own, home, call|
            next false unless home && call && home.search.bounds == own.search.bounds

            here = linked(own)[name]
            here ? call.in_part && gave(call) == gave(here) : call.in_part.nil?
          end
        end

        def gave(call) = call.inputs.map { |input| [input.name, input.given, input.kinds] }

        def compare_newly_linked(name, now)
          home = name.rpartition(".").first
          before, after = @app.map { |contracts| contracts[home] }
          unless before || after
            return add(:weakening, now.name, "some of its inputs are left out, and no contract of #{home} was given, so nothing shows that they were before", linked_rules)
          end

          was = before&.calls&.find { |call| call.name == name.rpartition(".").last }
          return add(:shown, now.name, NEW_IN_PART) unless before && was
          # With no link between them, the two modules weren't searched together.
          return add(:shown, now.name, FIRST_MADE) unless linked_modules(@app.first(1)).include?(home)

          unless before.search.bounds == @before.search.bounds
            was = given_here(was, before.search, @before.search, now, @after.search)
            note = " No file says whether this search made the call before, so it counts as one that did."
          end
          was = was.with(in_part: nil)
          compare_newly_in_part(was, now, given_changes(was, now), note.to_s)
        end

        # What this module's search (`here`) gave a call that the file of its own module has from another search (`home`). The
        # number of values is the same when both had the same `values:`. It is also that of the `other` side, before or after,
        # when neither the limits of the field nor `values:` changed. The kinds are those of the modules that are searched
        # together, whatever the bounds. Else no file says it. Whether this search made the call isn't said either, so it counts
        # as made.
        def given_here(call, home, here, other, others)
          inputs = call.inputs.map do |input|
            there = other.inputs.find { |one| one.name == input.name }
            same = there && [input.type, input.min, input.max] == [there.type, there.min, there.max] && here.values == others.values
            count = valued(input)
            count = same ? there&.given : nil unless count.to_i.positive? && home.values == here.values
            kinds = input.kinds&.any? ? input.kinds : (there&.kinds if input.plain_id? && same_kinds?)
            input.with(tried: nil, given: count, kinds:)
          end
          call.with(inputs:)
        end

        # Whether the files show that a search of these modules has the same kinds of aggregate on both sides: the same modules
        # are linked, with the same calls, which take and answer the ids of the same kinds. A part that only reads may be an
        # operation that no module exposes. What it takes says which aggregate it reads, by the name of the id, and by its `of`
        # when a module inside has one with the same short name.
        def same_kinds?
          before, after = @app.map do |contracts|
            linked_modules([contracts]).sort.map do |name|
              contracts[name]&.calls&.map do |call|
                [call.name, call.to, call.parts.to_a.map { |part| [part.operation, part.takes.map { |taken| [taken.name, taken.of] }] }, (call.inputs + call.answers).filter_map(&:of)]
              end
            end
          end
          before == after && before.to_a.none?(&:nil?)
        end

        # A file of format 1 has no `inputs:`. Every call was tried whole then, so nothing says that the bound was lower.
        def compare_limit_of_inputs(was, now)
          before, after = was.inputs, now.inputs
          return compare_bound("inputs:", before, after, :inputs) if before && after
          return if before == after

          add(:shown, "search", before ? "inputs: was #{before}, and the file no longer says it: every call was tried whole" : "inputs: is #{after}, and the file before doesn't say it: every call was tried whole")
        end

        def compare_bound(name, before, after, bound)
          return if before == after

          weaker = after < before
          add(weaker ? :weakening : :compatible, "search", "#{name} went from #{before} to #{after}", subject: (Subject.new(what: :bound, name: bound.to_s, bound: after) if weaker))
        end

        # Shown, and never judged.
        # RFC 0016, "The ratchet": a row that was done and isn't, a lower level, a row that is gone, and something new outside the
        # spec go backwards. What the spec itself marks as not compared has its reason there, so it is only shown.
        def compare_spec
          was = @before.spec
          now = @after.spec
          return unless was || now
          return add(:compatible, "spec", "it is compared with #{now&.path} now: #{now&.rows&.count { |row| row.status == "done" }} of #{now&.rows&.size} rows done") if was.nil?

          where = now&.path || was.path
          add(:shown, "spec", "it was #{was.path}, and is now #{where}") unless was.path == where
          (now&.not_compared.to_a - was.not_compared).each { |name| add(:shown, name, "#{where} marks it as not compared now, and says why there") unless was.rows.any? { |row| row.name == name } }
          (was.not_compared - now&.not_compared.to_a).each { |name| add(:compatible, name, "#{where} no longer marks it as not compared") }
          changed = [*was.files.map(&:name), *now&.files&.map(&:name)].uniq.sort.reject { |name| was.files.find { |one| one.name == name } == now&.files&.find { |one| one.name == name } }
          if now && changed.any?
            *first, last = changed
            add(:shown, "spec", "#{where} has another text of #{first.empty? ? last : "#{first.join(", ")} and #{last}"}, so a row may ask for something else now. A person approves that")
          end
          gone, added, both = match(was.rows, now&.rows || []) { |row| [row.group, row.name] }
          gone.each do |row|
            if now&.not_compared&.include?(row.name)
              add(:shown, row.to_s, "#{where} marks it as not compared now, and says why there")
            else
              add(:weakening, row.to_s, "it was #{row_said(row)}, and is gone from #{where}#{" (the file is gone)" unless now}", subject: Subject.new(what: :row_gone, on: row.group, name: row.name))
            end
          end
          added.each { |row| add(:compatible, row.to_s, "it is new in #{where}, and #{row_said(row)}") }
          both.each { |one, other| compare_row(one, other) }
          outside_before = was.outside
          (now&.outside.to_a - outside_before).each { |name| add(:weakening, "outside #{name}", "it is new, and not in #{where}", subject: Subject.new(what: :outside, on: "outside", name:)) }
          (outside_before - now&.outside.to_a).each { |name| add(:compatible, "outside #{name}", "it is no longer outside #{where}") } if now
        end

        # The levels of a row that is done, strongest first, as the progress report orders them.
        ROW_LEVELS = %w[proved searched vacuous design_only runtime].freeze
        private_constant :ROW_LEVELS

        def compare_row(was, now)
          return if was == now

          weaker = was.status == "done" && (now.status != "done" || !row_at_least?(now.level, was.level))
          # escape: Steep reads either symbol as any Symbol.
          what = now.status == "done" ? :row_lower : :row_open #: Subject::what
          add(weaker ? :weakening : :compatible, now.to_s, "it was #{row_said(was)}, and is now #{row_said(now)}",
              subject: (Subject.new(what:, on: now.group, name: now.name, level: now.level) if weaker))
        end

        # A level that this version doesn't know is never as strong as anything (RFC 0007).
        def row_at_least?(level, floor)
          here = ROW_LEVELS.index(level)
          there = ROW_LEVELS.index(floor)
          !here.nil? && !there.nil? && here <= there
        end

        def row_said(row) = row.status == "done" ? "done, #{row.level.to_s.tr("_", " ")}" : row.status.tr("_", " ").sub("not built", "not built yet")

        def compare_shown
          compare_listed(@before.constants, @after.constants, "the constant", next_step: NOT_WRITTEN) { |constant| constant.value }
          compare_listed(@before.aggregates, @after.aggregates, "the aggregate") { |_| "" }
          _, _, both = match(@before.aggregates, @after.aggregates) { |one| one.name }
          both.each do |was, now|
            compare_listed(was.fields, now.fields, "the field", now.name) { |field| described(field) }
            compare_moves(was, now)
          end
          compare_events
        end

        # `next_step` goes with one whose value isn't in the file, the first time.
        def compare_listed(before, after, what, where = nil, next_step: nil, &told)
          gone, added, both = match(before, after) { |one| one.name }
          gone.each { |one| add(:shown, where, "#{what} #{one.name} is gone") }
          first = ->(text) { next_step if text == NOT_WRITTEN_OUT }
          added.each { |one| add(:shown, where, "#{what} #{one.name} is new#{said(told.call(one))}", next_step: first.call(told.call(one))) }
          both.each do |was, now|
            next if told.call(was) == told.call(now)

            add(:shown, where, "#{what} #{now.name} was #{told.call(was)}, and is now #{told.call(now)}", next_step: first.call(told.call(now)))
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
