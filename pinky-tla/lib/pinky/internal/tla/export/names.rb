# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # The names of a spec, or of one definition in it. TLA+ lets no name mean two things, not even a parameter and a
        # variable. So a name that is taken gets __2, as RFC 0016 writes a second label.
        class Names
          # The words of TLA+.
          WORDS = %w[
            ASSUME ASSUMPTION AXIOM BOOLEAN BY CASE CHOOSE CONSTANT CONSTANTS DEF DEFINE DEFS DOMAIN ELSE ENABLED EXCEPT EXTENDS FALSE HAVE
            HIDE IF IN INSTANCE LAMBDA LEMMA LET LOCAL MODULE NEW OBVIOUS OMITTED ONLY OTHER PICK PROOF PROVE QED RECURSIVE STATE STRING
            SUBSET SUFFICES TAKE TEMPORAL THEN THEOREM TRUE UNCHANGED UNION USE VARIABLE VARIABLES WITH WITNESS
          ].freeze
          # With them, what the modules that a spec extends define, and what every spec has or may be given.
          TAKEN = [*WORDS, *%w[
            Nat Int Real Infinity Seq Len Append Head Tail SubSeq SelectSeq
            Print PrintT Assert JavaTime TLCGet TLCSet Permutations SortSeq RandomElement Any ToString TLCEval
            Blank Sum Count NotCompared NotFollowed
            Init Next Spec vars Operations Environment Outside Fields Within_steps Neighbours_change AnyId AnyId_given OtherKinds
          ]].freeze
          # A name of TLA+: ASCII, with a letter. WF_ and SF_ start a fairness condition.
          NAME = /\A(?!WF_|SF_)(?=\w*[a-z])\w+\z/i
          private_constant :TAKEN, :NAME

          def self.check(name)
            return name if name.ascii_only? && name.match?(NAME)

            raise NoAnswer.new("TLA+ can't write the name #{name.inspect}.", "give it a name of ASCII letters, digits and _, with a letter in it.")
          end

          def self.short(named) = named.name.to_s.split("::").last.to_s

          def initialize(taken = TAKEN)
            @taken = taken.dup
          end

          # Names for the inside of a definition, which can take none of those outside.
          def inside = Names.new(@taken)

          # `name`, or the first of name__2, name__3, … that is free.
          def take(name)
            Names.check(name)
            free = [name].chain((2..).lazy.map { |count| "#{name}__#{count}" }).find { |one| !@taken.include?(one) }.to_s
            @taken << free
            free
          end
        end
      end
    end
  end
end
