---- MODULE Rides ----
\* What ContentsTest reads. The right spec comes first. Each definition after it is a case, which a test adds to that spec, or
\* puts in the place of one of its own.
EXTENDS Integers, TLC, Pinky, RidesShared
CONSTANTS PassIds, PassIds_elsewhere, Issue_rides, UseRides_rides, Flag
VARIABLES pass
Needs == INSTANCE RidesRequirements
Positive(set) == set \subseteq Int
ASSUME Positive(Issue_rides)
ASSUME UseRides_rides \subseteq Int
ASSUME Flag \in {TRUE, FALSE}
ASSUME Assumed_hidden == PassIds = {} \/ NotFollowed("pass.rb:12", TRUE)
ASSUME Assumed_apart == NotCompared("a list kept in a text", TRUE)
vars == <<pass>>
PassIds_given == DOMAIN pass \cup PassIds_elsewhere
Most == 50
Init == pass = <<>>
Pass == [rides: Int]
UseRides_allowed(before, pass_id, rides) ==
  /\ not_found:: pass_id \in DOMAIN before
  /\ not_enough_rides:: before[pass_id].rides >= rides
UseRides_after(before, pass_id, rides) == [before EXCEPT ![pass_id].rides = @ - rides]
UseRides_ensures(before, after, pass_id, rides) == after[pass_id].rides = before[pass_id].rides - rides
Issue(pass_id, rides) ==
  /\ invalid_input:: rides \in 1..Most
  /\ pass' = pass @@ (pass_id :> [rides |-> rides])
UseRides(pass_id, rides) ==
  LET pass_1 == UseRides_after(pass, pass_id, rides)
  IN /\ invalid_input:: rides \in 1..50
     /\ UseRides_allowed(pass, pass_id, rides)
     /\ pass' = pass_1
Operations ==
  \/ \E pass_id \in PassIds \ DOMAIN pass, rides \in Issue_rides : Issue(pass_id, rides)
  \/ \E pass_id \in PassIds_given, rides \in UseRides_rides : UseRides(pass_id, rides)
Environment == FALSE
Next == Operations \/ Environment
Within_steps == TLCGet("level") <= 5
Fields == \A pass_id \in DOMAIN pass : pass[pass_id] \in Pass /\ pass[pass_id].rides <= Most
\* a pass never has fewer than zero rides left
Pass_1 == \A pass_id \in DOMAIN pass : pass[pass_id].rides >= 0

\* Rules, however they are written.
Rule_not_some == ~ \E id \in DOMAIN pass : pass[id].rides < 0
Rule_every == \A id \in DOMAIN pass : pass[id].rides >= 0
Rule_named == Pass_1
Rule_if == IF pass = <<>> THEN TRUE ELSE Pass_1
Rule_half_known == IF pass = <<>> THEN pass[1].paid ELSE Pass_1
Rule_both == Pass_1 /\ Fields
Rule_let == LET none == Pass_1 IN none
Rule_case == CASE pass = <<>> -> TRUE [] OTHER -> FALSE
Rule_not_followed == NotFollowed("a.rb:1", TRUE)
Rule_blank == Blank("a")
Step_every == [][\A id \in DOMAIN pass : pass'[id].rides <= pass[id].rides]_vars
Step_action == [][UseRides(1, 1)]_vars
alone == pass
Step_one_variable == [][pass' = pass]_alone
Run_ends == <>(pass = <<>>)
Run_fair == WF_vars(Next)

\* Values, which are neither true nor false.
Value_number == 5
Value_sum == Most + 1
Value_set == {1, 2}
Value_text == "none"
Value_domain == DOMAIN pass
Value_if == IF pass = <<>> THEN 1 ELSE 2
Value_let == LET two == 2 IN two
Value_record == [rides |-> 1]
Value_named == Most
Value_tried == UseRides_rides
Value_tried_not_followed == NotFollowed("a.rb:1", UseRides_rides)
Value_not_followed == NotFollowed("a.rb:1", 7)

\* pass[1].paid may be true or false, or not.
Unclear == pass[1].paid
Unclear_named == Unclear
Unclear_constant == Issue_rides
Unclear_flag == Flag
Unclear_if == IF pass = <<>> THEN pass[1].paid ELSE pass[2].paid
Unclear_case == CASE pass = <<>> -> pass[1].paid [] OTHER -> pass[2].paid
Uses_unclear == Unclear = TRUE

\* Each one uses the one before it.
Inner == \A id \in DOMAIN pass : pass[id].rides < 99
Middle == ~Inner
Outer == ~Middle
Help(id) == pass[id].rides < 9
Helped == \A id \in DOMAIN pass : Help(id)
Shares == \A id \in DOMAIN pass : Shared(pass[id].rides)

\* Pass_1 is asked by a guard too, and a postcondition by an action.
Asks_a_rule(before, pass_id, rides) == /\ closed:: Pass_1
                                       /\ not_found:: pass_id \in DOMAIN before
Asks_a_postcondition(pass_id, rides) ==
  LET pass_1 == UseRides_after(pass, pass_id, rides)
  IN /\ UseRides_allowed(pass, pass_id, rides)
     /\ UseRides_ensures(pass, pass_1, pass_id, rides)
     /\ pass' = pass_1
Unclear_ensures(before, after, pass_id, rides) == after[pass_id].paid
Calls_through(pass_id, rides) == UseRides(pass_id, rides)

\* No evaluation gets to these.
Hidden == FALSE /\ NotFollowed("pass.rb:12", TRUE)
Hidden_helped(a) == FALSE /\ NotFollowed("pass.rb:12", TRUE)
Uses_hidden == \A id \in DOMAIN pass : Hidden_helped(id)
Hidden_in_steps == [][NotFollowed("pass.rb:12", TRUE)]_vars
Hidden_in_fairness == WF_vars(NotFollowed("pass.rb:12", TRUE))
Hidden_in_let == LET none == FALSE /\ NotFollowed("pass.rb:12", TRUE) IN TRUE
Hidden_guard(before, pass_id, rides) == not_found:: pass_id \in DOMAIN before \/ (FALSE /\ NotFollowed("pass.rb:12", TRUE))
Uses_needed == NotFollowed("needs.rb:1", TRUE) /\ Needs!Needed
Compared_not == NotCompared("a list kept in a text", Pass_1)

\* Nothing uses these.
Show_allowed(before, pass_id) == not_found:: pass_id \in DOMAIN before
Show_rides(before, pass_id) == before[pass_id].rides
Show_hidden(before, pass_id) == blocked:: NotFollowed("pass.rb:12", TRUE)
Drop(pass_id) == pass' = <<>>
Left_alone == UNCHANGED pass

Not_a_bound == TLCGet("level") = 5
Outside == <<pass>>
Fair_each == \A id \in PassIds : WF_vars(UseRides(id, 1))
Fair_unused == SF_vars(Next)
Fair == WF_vars(Next)
Spec_right == Init /\ [][Next]_vars /\ Fair
Spec_fair_each == Init /\ [][Next]_vars /\ \A id \in PassIds : WF_vars(UseRides(id, 1))
Spec_fair_named == Init /\ [][Next]_vars /\ Fair_each
Spec_with_a_rule_for_each == Init /\ [][Next]_vars /\ \A id \in PassIds : Pass_1
Spec_fair_with_a_rule == Init /\ [][Next]_vars /\ \A id \in PassIds : (WF_vars(UseRides(id, 1)) /\ Pass_1)
Spec_listed == Init /\ [][Next]_<<pass>>
Spec_alone == Init /\ [][Next]_pass
Spec_filtered == Init /\ [][Next /\ pass' # pass]_vars
Spec_of_nothing == Init /\ [][Next]_<<>>
Spec_without_init == [][Next]_vars
Spec_with_a_rule == Init /\ [][Next]_vars /\ Pass_1
Spec_with_its_own_start == pass = <<>> /\ [][Next]_vars
Spec_of_operations == Init /\ [][Operations]_vars
Spec_of_a_start == Init
====
