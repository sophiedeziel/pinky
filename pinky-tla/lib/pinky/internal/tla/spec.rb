# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      # What a spec says, as plain data: `modules` has the one named `name` and every module of the app that it uses, by
      # name. TLA+'s own modules aren't in it. `left_out` has each of them whose …Requirements.tla is beside it, and which doesn't use it.
      Spec = Data.define(:name, :modules, :left_out) do
        # @implements Spec

        def root = modules.fetch(name)
      end

      class Spec
        # One module, with what its own file declares, and not what it takes from others. `constants` and `variables` give
        # the line of each name.
        Unit = Data.define(:name, :extends, :constants, :variables, :assumptions, :definitions, :instances)

        # `name(parameters) == body`. `comment` is the one above it, without its \*. SANY also counts a
        # comment at the end of the line before as one above.
        Definition = Data.define(:name, :parameters, :body, :comment, :line)

        # `ASSUME body`, or `ASSUME name == body`.
        Assumption = Data.define(:name, :body, :line)

        # `name == INSTANCE of WITH …`, or `INSTANCE of`, whose name is nil. `with` has every constant and variable of that
        # module, also those that take the one of the same name without saying so.
        Instance = Data.define(:name, :of, :with, :line)

        # One expression. `value` and `parts` depend on its `form`:
        #
        #   :number, :text                    value: the number or the text
        #   :constant, :variable, :parameter  value: its name. A parameter is also what \A, \E or a function binds.
        #   :primed                           value: the variable's name
        #   :call                             value: the definition's name, such as Board or Passes!UseRides_after; parts: what it is given
        #   :operator                         value: + - * \div % = /= < > <= >= /\ \/ ~ => .. \in \notin \ \cup \cap \subseteq SUBSET
        #                                     DOMAIN @@ :> Int Nat STRING TRUE FALSE Len TLCGet Blank Sum Count NotCompared NotFollowed;
        #                                     parts: its operands. /\ and \/ have one or more, in order, and - has one or two.
        #   :label                            value: the label; parts: the condition
        #   :all, :exists, :function          value: the name it binds; parts: the set, the body. \A i, j \in S is one inside the other.
        #   :if                               parts: the condition, then, else
        #   :case                             parts: a condition and its value, for each arm, then OTHER's value when there is one
        #   :let                              definitions: those of the LET; parts: the body
        #   :set, :tuple                      parts: what is in it. A tuple is <<>>, or has only variables.
        #   :record, :record_set              value: the names of the fields; parts: the value or the set of each
        #   :field                            value: its name; parts: the record
        #   :apply                            parts: the function, what it is applied to
        #   :functions                        parts: S and T of [S -> T]
        #   :except                           parts: the function or record, then one :change for each !
        #   :change                           parts: the new value, then the path to it. A field is a :text.
        #   :at                               @: in a new value, what was at that path. In a path, that of the EXCEPT around.
        #   :unchanged                        parts: what doesn't change
        #   :always, :eventually              parts: A and v of [][A]_v; the formula of <>
        #   :infinitely_often                 parts: P of []<>P
        #   :eventually_always                parts: P of <>[]P
        #   :leads_to                         parts: P and Q of P ~> Q
        #   :weak_fairness, :strong_fairness  parts: v and A of WF_v(A)
        #
        # `place` says where SANY found it, so that a result can name it as the spec writes it. One that Pinky makes has none.
        Expression = Data.define(:form, :value, :parts, :definitions, :line, :place) do
          # @implements Expression

          def initialize(form:, value:, parts:, definitions:, line:, place: nil) = super
        end

        # Where an expression is written: the module, and its first and last line and column, as SANY counts them from 1.
        Place = Data.define(:unit, :line, :column, :last_line, :last_column)
      end
    end
  end
end
