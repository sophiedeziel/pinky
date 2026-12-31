# frozen_string_literal: true

module Pinky
  module Internal
    # How strongly each rule of the checked modules is known to hold, and what the checks found that checks nothing (RFC
    # 0007, "Guarantee levels" and "Checks that check nothing"; RFC 0008, "Accepting a lower level"). It is plain data,
    # so that a command can print it without the prover: `pnk check` (#29), and the contract (#27).
    #
    # `rules` has one Guarantee per rule, `vacuous` the findings about what nothing checked, and `search` the bounds of
    # the search that the levels "searched" rest on. `unsteady` is nil, or why this check may give other levels on another run.
    # Then any level may be wrong, in either direction: a step isn't proved, or a check that checks nothing goes unseen and
    # its rule reads as proved (#218).
    Levels = Data.define(:rules, :vacuous, :search, :unsteady) do
      # @implements Levels

      # Whether every rule passes. A vacuity finding fails nothing by itself: the rules it is about drop to a lower level,
      # and fail there unless the app accepts it.
      def pass? = rules.all?(&:pass?)
    end

    class Levels
      # The levels this version knows, strongest first (RFC 0008: `:proved`, `:searched`, `:runtime`). The list is open
      # (RFC 0007): a level that isn't here is never a pass.
      KNOWN = Rule::LEVELS

      # Whether `level` is as strong as `floor`. A level that this version doesn't know is never as strong as anything,
      # and nothing is as strong as a floor it doesn't know (RFC 0007, "Guarantee levels").
      def self.at_least?(level, floor)
        here = KNOWN.index(level)
        there = KNOWN.index(floor)
        !here.nil? && !there.nil? && here <= there
      end

      # What a clock or another thread did to the check, and what to do about it.
      Unsteady = Data.define(:reason, :next_step)

      # How the problem starts that says which level a rule reached, and below what (Proof::Leveling#problems). An app's own
      # message may start with "It is " too.
      LEVEL_SAID = /\AIt is [^\n]*, (?:below the level the app accepts,|and Pinky expects) :\w+/
      private_constant :LEVEL_SAID

      # These levels when part of the check was made without what `why` says (#229). Every rule reads as checked at runtime
      # only, and fails, whatever the app accepted, since `pass?` doesn't look at `unsteady`. What broke a rule stays.
      def unanswered(why)
        said = "No answer: #{why.reason}.\nNext: #{why.next_step}."
        told = rules.map do |rule|
          # "It is searched …, below …" says a level that the rule no longer has. What follows it is the reason, which stays
          # whole, also for a rule that passed: an unconfirmed counterexample is in nothing else.
          reason = rule.reason
          kept = rule.problems.reject { |problem| LEVEL_SAID.match?(problem) || reason.to_s.include?(problem) }
          problems = [said, *reason, *kept]
          rule.with(level: :runtime, reason: said, problems:, notes: [], out_of_time: false)
        end
        with(rules: told, unsteady: why)
      end

      # The bounds of a search, said in plain words wherever "searched" is said (RFC 0012; RFC 0015, row 14; #112).
      # `exhausted` is false when the search stopped at its cap on states, before every run within the other bounds was
      # played, or left inputs out: neither ever reads like a search that finished. `covered` is the steps it covered: every
      # state reachable in that many steps, with the inputs that were tried, was checked (RFC 0012, "A search that stops").
      # `values` says which integers it tried (RFC 0017): a search with field limits only never reads like one with samples.
      # `inputs` is the most inputs of one call that it tried, and `left_out` the calls that had more, each with how many
      # (RFC 0023). A count is nil where it isn't known, as in a contract file, which records which calls had more but not how many.
      Search = Data.define(:steps, :per_kind, :states, :exhausted, :covered, :values, :inputs, :left_out) do
        # @implements Search

        # Of what a search found.
        def self.of(search)
          new(steps: search.bounds.steps, per_kind: search.bounds.per_kind, states: search.states, exhausted: search.exhausted,
              covered: search.steps_covered, values: search.bounds.values, inputs: search.bounds.inputs, left_out: search.left_out)
        end

        def words
          kinds = "with #{per_kind} of each kind and #{values == :field_limits ? Internal::Search::FIELD_LIMITS : "a few sample values per field"}"
          return "searched up to #{Levels.counted(steps, "step")}, #{kinds}" if exhausted
          return "searched in part, up to #{Levels.counted(steps, "step")}, #{kinds}, #{some_inputs}" if covered == steps

          stopped = "stopped early: at #{Levels.grouped(states)} states, every run of up to #{Levels.counted(covered, "step")} of #{steps}"
          return "searched, #{stopped}, #{kinds}" if left_out.empty?

          "searched in part, and #{stopped} with the inputs tried, #{kinds}, #{some_inputs}"
        end

        private

        # The call that had the most inputs, and how many others were tried in part.
        def some_inputs
          called, count = left_out.max_by { |_, inputs| inputs.to_i }
          others = left_out.size - 1
          "and #{Levels.grouped(inputs)} of the #{"#{Levels.grouped(count)} " if count}inputs of #{called}" \
            "#{" (#{Levels.counted(others, "other call")} #{others == 1 ? "was" : "were"} tried in part too)" if others.positive?}"
        end
      end

      # The guarantee of one rule. `on` is what declares it: an aggregate, for an invariant or its machine, or an
      # operation or a flow, for a postcondition. `level` is what it reaches, `expected` the highest level Pinky can give
      # a rule of its sort today, and `reason` why `level` is below `expected`, or nil. `pinkys` says that the gap is
      # Pinky's, not the app's: then it needs no `accept:` (RFC 0008, "A gap in Pinky is not the app's choice").
      # `accept` and `because` are the app's own line, and `search` the bounds that "searched" rests on. `problems` are why
      # the rule fails the check, each with a `Next:` line, and `notes` what else to tell the app: why a rule that is true
      # whatever the state is kept, or that it may remove an `accept:` the rule no longer needs. `out_of_time` says that
      # `level` is below :proved because the time to try the rule ran out: with the same code, another run may give more.
      Guarantee = Data.define(:on, :rule, :level, :expected, :reason, :pinkys, :accept, :because, :search, :problems, :notes, :out_of_time) do
        # @implements Guarantee

        def pass? = problems.empty? && Levels.at_least?(level, floor)

        # The level below which the rule fails: the one the app accepted, else the one expected.
        def floor = accept || expected

        def sentence
          rule = self.rule
          rule.is_a?(Machine) ? "the machine #{rule.name}" : rule.sentence
        end

        # The level in plain words, with the search's bounds when it is "searched".
        def words
          level = self.level
          return search.words if level == :searched
          return "proved" if level == :proved
          return "checked at runtime" if level == :runtime

          "#{level.inspect}, a level this version of Pinky doesn't know, so it isn't a pass"
        end

        # One line for a person: the rule, its level, and why it isn't higher.
        def to_s = "#{on.name}: #{sentence}: #{words}#{": #{reason}" if reason}"
      end

      # A number with its noun: "1 step", "5 steps".
      def self.counted(number, noun) = "#{number} #{noun}#{"s" unless number == 1}"

      # A number as a person writes it: 10,000.
      def self.grouped(number) = number.to_s.reverse.scan(/\d{1,3}/).join(",").reverse
    end
  end
end
