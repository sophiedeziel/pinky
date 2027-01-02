---- MODULE Fares ----
\* The cases of RFC 0030 (#445), each a Spec or a rule of its own. FairnessTest takes what comes before the cases, and some of them.
EXTENDS Integers, TLC
CONSTANTS PassIds, PassIds_elsewhere
VARIABLES pass
Other == INSTANCE FaresOther
Let == INSTANCE FaresLet
vars == <<pass>>
PassIds_given == DOMAIN pass \cup PassIds_elsewhere
Init == pass = <<>>
Issue(id) == pass' = pass @@ (id :> [rides_left |-> 3])
UseReturn(id) ==
  /\ not_found:: id \in DOMAIN pass
  /\ too_few:: pass[id].rides_left >= 2
  /\ pass' = [pass EXCEPT ![id].rides_left = @ - 2]
Operations ==
  \/ \E id \in PassIds \ DOMAIN pass : Issue(id)
  \/ \E id \in PassIds_given : UseReturn(id)
Environment == FALSE
Next == Operations \/ Environment
\* The step of one ride, which the app doesn't have.
One(id) == id \in DOMAIN pass /\ pass[id].rides_left > 0 /\ pass' = [pass EXCEPT ![id].rides_left = @ - 1]
Some_at(n) == \E id \in DOMAIN pass : pass[id].rides_left = n
All_at(n) == \A id \in PassIds : id \in DOMAIN pass /\ pass[id].rides_left = n
Wrap(F) == F
Part(n) == ~<>Some_at(n) => <>All_at(0)
Fair_with(id, N) == UseReturn(id) /\ N
Step(id) == UseReturn(id) /\ Next
Hidden == <>All_at(1)

\* Fairness that only some cases use.
Fair(id) == WF_vars(UseReturn(id) /\ Next)
Fair_branch == \A id \in PassIds : WF_vars(UseReturn(id))

\* Fairness that is refused.
Spec_one == Init /\ [][Next]_vars /\ WF_vars(Next) /\ \A id \in PassIds : WF_vars(One(id))
Spec_or == Init /\ [][Next]_vars /\ \A id \in PassIds : WF_vars(One(id) \/ (UseReturn(id) /\ Next))
Spec_exists == Init /\ [][Next]_vars /\ WF_vars(\E id \in PassIds : UseReturn(id) /\ Next)
Spec_if == Init /\ [][Next]_vars /\ \A id \in PassIds : WF_vars(IF id = id THEN UseReturn(id) /\ Next ELSE FALSE)
Spec_parameter == Init /\ [][Next]_vars /\ \A id \in PassIds : WF_vars(Fair_with(id, Next))
Spec_branch == Init /\ [][Next]_vars /\ \A id \in PassIds : WF_vars(UseReturn(id))
Spec_branch_strong == Init /\ [][Next]_vars /\ \A id \in PassIds : SF_vars(UseReturn(id))
Spec_branch_named == Init /\ [][Next]_vars /\ Fair_branch
Spec_other == Init /\ [][Next]_vars /\ WF_vars(Other!Next)
Spec_let == Init /\ [][Next]_vars /\ WF_vars(Let!Fair_step)
\* Their twins.
Spec_one_next == Init /\ [][Next]_vars /\ WF_vars(Next) /\ \A id \in PassIds : WF_vars(One(id) /\ Next)
Spec_next == Init /\ [][Next]_vars /\ WF_vars(Next)
Spec_operations == Init /\ [][Next]_vars /\ \A id \in PassIds : WF_vars(UseReturn(id) /\ Operations)
Spec_named == Init /\ [][Next]_vars /\ \A id \in PassIds : Fair(id)
Spec_step == Init /\ [][Next]_vars /\ \A id \in PassIds : SF_pass(Step(id))
Spec_environment == Init /\ [][Next]_vars /\ WF_vars(Environment)

\* Rules that assume something of the run.
Rule_fair == (\A id \in PassIds : WF_vars(One(id))) => <>All_at(0)
Rule_not_reached == ~<>Some_at(1) => <>All_at(0)
Rule_stops == (~<>[][FALSE]_vars) => <>All_at(0)
Rule_or == <>All_at(0) \/ <>All_at(1)
Rule_state_first == All_at(3) => <>All_at(0)
Rule_exists == \E id \in PassIds : <>(id \in DOMAIN pass /\ pass[id].rides_left = 0)
Rule_not == ~<>Some_at(3)
Rule_if == IF Some_at(3) THEN <>All_at(0) ELSE TRUE
Rule_nested == <>[]<>All_at(1)
Rule_step_inside == <>[][pass' = pass]_vars
Rule_wrapped == Wrap(~<>Some_at(1) => <>All_at(0))
Rule_part == Part(1) /\ <>All_at(1)
Rule_let == LET Live == ~<>Some_at(1) => <>All_at(0) IN Live
Rule_instance == Other!If_so(~<>Some_at(1), <>All_at(0))
Rule_hidden == <>Hidden
\* Their twins: claims, with /\ and \A around them.
Rule_both == <>All_at(1) /\ \A id \in PassIds : <>(id \in DOMAIN pass)
Rule_step == [][\A id \in DOMAIN pass : pass'[id].rides_left <= pass[id].rides_left]_pass
Rule_leads == \A id \in PassIds : (id \in DOMAIN pass) ~> (id \in DOMAIN pass /\ pass[id].rides_left = 1)
Rule_often == []<>All_at(1)
Rule_settles == <>[]All_at(1)
Rule_first == pass = <<>> /\ <>All_at(1)
Rule_wrapped_claim == Wrap(<>All_at(1))
Rule_let_claim == LET Live == <>All_at(1) IN Live /\ []<>All_at(1)
Rule_instance_claim == Other!Both(<>[]All_at(1), Some_at(3) ~> Some_at(1))

\* Fairness that Spec doesn't use.
Unused == \A id \in PassIds : WF_vars(UseReturn(id) /\ Next)
====
