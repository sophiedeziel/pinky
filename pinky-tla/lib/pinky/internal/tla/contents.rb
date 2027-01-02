# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      # What each definition of a spec is for, as plain data: an action, a rule, a part of one, and so on. A comparison with the
      # code starts from it (RFC 0016, "Conformance"), so that nothing in the spec is left out in silence.
      #
      #   contents = TLA::Contents.of(TLA::Reader.new(java).read("spec/Crossings.tla"))
      #   contents.items # every definition of the spec, of what it EXTENDS, of its requirements file and of the specs that it uses, and each ASSUME
      #                  # or INSTANCE with a mark
      #   contents.open  # those that nothing compares with the code yet, or whose use Pinky can't tell, each with the reason
      #
      # A use comes from what a definition says and from what calls it. Its name counts only where RFC 0016 gives the name: Init,
      # Next, Operations, Environment, Spec, Outside and …_ensures.
      #
      # Fairness stands in Spec alone, about a step of Next, and a rule about a run is made of claims (RFC 0030): anything else raises
      # NoAnswer. One limit: a variable that is true or false, under a name that is also used as a list of variables, isn't open.
      #
      # It reads the spec alone, and not the code. It says nothing of the variables, what the ASSUMEs say and the sets that a branch takes
      # its values from: what is wrong there is no answer, and never an open item (#186).
      #
      # `fairness` has each WF_v(…) and SF_v(…) that Spec assumes, with the \A right around it, in its order: every rule about a run holds
      # only under them (RFC 0030).
      Contents = Data.define(:items, :fairness) do
        # @implements Contents

        # Raises NoAnswer for requirements that use another module's spec, for a spec that leaves out its requirements file, and for what RFC 0016
        # refuses in a definition. With `connected`, the requirements may use another module's spec too: pnk spec reads only the items of the
        # spec and of its requirements then, since what the others are for is said in their own spec.
        def self.of(spec, connected: false)
          finder = Contents::Finder.new(spec, connected:)
          items = finder.items
          new(items:, fairness: finder.fairness)
        end

        def open = items.select(&:reason)
      end

      class Contents
        # A definition, in the module `unit`, with its line and the comment above it. `uses` are all that it is for:
        #
        #   :start, :next, :operations, :environment, :spec, :outside  the definitions that have these names in RFC 0016
        #   :action, :part             what a branch calls, directly or not: it says what happens to a variable, or it doesn't
        #   :rule, :step_rule          true or false of each state; of each step, with [][…]_v
        #   :run_rule                  about a whole run, such as <>: only TLC checks it
        #   :postcondition             …_ensures, with parameters
        #   :of_rule, :of_assumption   what a rule, a postcondition or Init uses; what an ASSUME uses
        #   :records, :variables       a set of records, also inside a LET, an IF or a NotCompared; a list of variables
        #   :bound                     TLCGet("level") <= N
        #   :assumption                an ASSUME that has a NotFollowed or a NotCompared. Its name is ASSUME when it has none.
        #   :given                     an INSTANCE with a NotFollowed or a NotCompared after WITH. Its name is the module's when it has none.
        #   :value                     any other value without parameters. It is neither true nor false, so it can't be a rule.
        #   :other                     a definition of another module's spec that this one uses, or of what that one uses: it is compared
        #                              with the code in its own spec. Its reason names what it reads that this spec gives as empty.
        #
        # With none of them, Pinky can't tell what it is for. `marks` are the NotFollowed and NotCompared in it and in all that it
        # uses, also where no evaluation gets to them. `reason` says why the item is open, or is nil.
        Item = Data.define(:unit, :name, :line, :meaning, :uses, :marks, :reason)

        # `word` is NotFollowed or NotCompared, and `said` the text that it is given: a place in the code, or a reason.
        Mark = Data.define(:word, :said, :unit, :line) do
          # @implements Mark

          def to_s = "#{word}#{": #{said}" if said} (#{unit}.tla:#{line})"
        end
      end
    end
  end
end

require_relative "contents/text"
require_relative "contents/finder"
