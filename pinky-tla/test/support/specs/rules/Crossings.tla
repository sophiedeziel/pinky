---- MODULE Crossings ----
\* What RulesTest reads: the export of the app there, and then each case.
EXTENDS Integers, Sequences, TLC, Pinky
CONSTANTS
  SailingIds,
  SailingIds_elsewhere,
  Passes_PassIds,
  Passes_PassIds_elsewhere,
  Schedule_capacity,
  Schedule_name,
  BoardWithPass_passengers,
  Passes_Pass_rides
ASSUME SailingIds \cap (SailingIds_elsewhere \cup Passes_PassIds \cup Passes_PassIds_elsewhere) = {}
ASSUME SailingIds_elsewhere \cap (Passes_PassIds \cup Passes_PassIds_elsewhere) = {}
ASSUME Passes_PassIds \cap Passes_PassIds_elsewhere = {}
ASSUME Schedule_name \subseteq STRING
ASSUME Schedule_capacity \subseteq Int
ASSUME BoardWithPass_passengers \subseteq Int
ASSUME Passes_Pass_rides \subseteq Int
VARIABLES sailing, passes_pass

SailingIds_given == DOMAIN sailing \cup SailingIds_elsewhere
Passes_PassIds_given == DOMAIN passes_pass \cup Passes_PassIds_elsewhere

Needs == INSTANCE CrossingsRequirements

Init ==
  /\ sailing = <<>>
  /\ passes_pass = <<>>

Sailing == [capacity: 1..500, aboard: Nat, crew: 0..9, name: STRING, status: {"boarding", "departed"}]

Passes_Pass == [rides: Nat]

Board_allowed(before, sailing_id, passengers) ==
  /\ not_found:: sailing_id \in DOMAIN before
  /\ not_boarding:: before[sailing_id].status \in {"boarding"}
  \* there is room
  /\ full:: before[sailing_id].capacity - before[sailing_id].aboard >= passengers

Board_after(before, sailing_id, passengers) ==
  [before EXCEPT ![sailing_id].aboard = before[sailing_id].aboard + passengers]

Passes_UseRides_allowed(before, pass_id, rides) ==
  /\ not_found:: pass_id \in DOMAIN before
  \* it has the rides
  /\ too_few:: before[pass_id].rides >= rides

Passes_UseRides_after(before, pass_id, rides) == [before EXCEPT ![pass_id].rides = before[pass_id].rides - rides]

Depart(sailing_id) ==
  /\ not_found:: sailing_id \in DOMAIN sailing
  /\ not_boarding:: sailing[sailing_id].status \in {"boarding"}
  /\ sailing' = [sailing EXCEPT ![sailing_id].status = "departed"]
  /\ UNCHANGED passes_pass

Schedule(sailing_id, capacity, name) ==
  /\ invalid_input:: capacity \in 10..500
  /\ sailing' = sailing @@ (sailing_id :> [capacity |-> capacity,
                                aboard |-> 0,
                                crew |-> 2,
                                name |-> name,
                                status |-> "boarding"])
  /\ UNCHANGED passes_pass

BoardWithPass(pass_id, passengers, sailing_id) ==
  LET passes_pass_1 == Passes_UseRides_after(passes_pass, pass_id, passengers)
      sailing_1 == Board_after(sailing, sailing_id, passengers)
  IN /\ invalid_input:: passengers \in 1..20
     /\ Passes_UseRides_allowed(passes_pass, pass_id, passengers)
     /\ Board_allowed(sailing, sailing_id, passengers)
     /\ sailing' = sailing_1
     /\ passes_pass' = passes_pass_1

Passes_Pass_any == [rides: Passes_Pass_rides \cap Nat]

Passes_Pass_rules(record) ==
  \* a pass is for ten rides
  /\ record.rides <= 10

\* Everything else that other modules do to these records is replaced by this: any of them change at once,
\* each to any record that its rules allow, with ids that are made by then. It may be too loose. Write the
\* real actions where it matters.
\*   Passes_Pass: "a pass is for ten rides", not proved
Neighbours_change ==
  \E passes_pass_ids \in SUBSET Passes_PassIds :
    \E new_passes_pass \in [passes_pass_ids -> Passes_Pass_any] :
      /\ \A pass_id \in passes_pass_ids : Passes_Pass_rules(new_passes_pass[pass_id])
      /\ passes_pass' = new_passes_pass @@ passes_pass
      /\ UNCHANGED sailing

Operations ==
  \/ \E sailing_id \in SailingIds_given : Depart(sailing_id)
  \/ \E sailing_id \in SailingIds \ DOMAIN sailing,
        capacity \in Schedule_capacity,
        name \in Schedule_name :
       Schedule(sailing_id, capacity, name)
  \/ \E pass_id \in Passes_PassIds_given,
        passengers \in BoardWithPass_passengers,
        sailing_id \in SailingIds_given :
       BoardWithPass(pass_id, passengers, sailing_id)

Environment == \/ Neighbours_change

Next == Operations \/ Environment

Within_steps == TLCGet("level") <= 5

Fields ==
  /\ \A sailing_id \in DOMAIN sailing : sailing[sailing_id] \in Sailing
  /\ \A pass_id \in DOMAIN passes_pass : passes_pass[pass_id] \in Passes_Pass

\* nobody stands
Sailing_1 == \A sailing_id \in DOMAIN sailing : sailing[sailing_id].capacity >= sailing[sailing_id].aboard

\* the crew has a boat of ten
Sailing_2 == \A sailing_id \in DOMAIN sailing : sailing[sailing_id].capacity >= 10

\* a pass is for ten rides
Passes_Pass_1 == \A pass_id \in DOMAIN passes_pass : passes_pass[pass_id].rides <= 10

\* The requirements have this name too, for something else.
Spare(record) == record.capacity - 90

\* Each of these is right, and compared.
Listed_named == Sailing_1
Listed_joined == Sailing_1 /\ Passes_Pass_1
Room(record) == record.capacity - record.aboard
Room_of(id) == Room(sailing[id])
Listed_called == \A id \in DOMAIN sailing : Room_of(id) >= 0
Listed_let == \A id \in DOMAIN sailing : LET boat == sailing[id]
                                             left(less) == boat.capacity - less
                                         IN left(boat.aboard) >= 0
Listed_if == \A id \in DOMAIN sailing : IF sailing[id].status = "boarding" THEN sailing[id].crew < 10 ELSE sailing[id].crew \in 0..9
Listed_case == \A id \in DOMAIN sailing : CASE sailing[id].status = "boarding" -> sailing[id].crew >= 0 [] OTHER -> sailing[id].capacity > 9
Listed_premise == \A id \in DOMAIN sailing : sailing[id].aboard > 100 => sailing[id].capacity > 100
Listed_div == \A id \in DOMAIN sailing : 100 \div sailing[id].capacity <= 10

Low(id) == id >= 10
Listed_given == \A id \in DOMAIN sailing : Low(sailing[id].capacity)
Listed_arms == \A id \in DOMAIN sailing : CASE sailing[id].status = "boarding" -> sailing[id].capacity >= 10
                                            [] sailing[id].status = "departed" -> sailing[id].capacity >= 10

\* Each of these is broken by a record that the module's rules allow.
Broken_over == \A id \in DOMAIN sailing : sailing[id].capacity > sailing[id].aboard
Broken_crew == \A id \in DOMAIN sailing : sailing[id].crew <= 8
Broken_status == \A id \in DOMAIN sailing : sailing[id].status = "departed" => sailing[id].aboard > 0
Broken_let == \A id \in DOMAIN sailing : LET boat == sailing[id] IN boat.capacity >= 11
Broken_second == Sailing_1 /\ \A id \in DOMAIN passes_pass : passes_pass[id].rides <= 9
Broken_text == \A id \in DOMAIN sailing : ~Blank(sailing[id].name)

Broken_given == \A id \in DOMAIN sailing : Low(sailing[id].crew)
Most(id) == LET most == 499 IN sailing[id].capacity <= most
Broken_most == \A id \in DOMAIN sailing : LET most == 500 IN sailing[id].capacity <= most /\ Most(id)
Broken_else == \A id \in DOMAIN sailing : IF sailing[id].status = "boarding" THEN TRUE ELSE sailing[id].crew < 9

\* Nothing can break these, or their premise is never true.
Empty_always == \A id \in DOMAIN sailing : sailing[id].aboard = sailing[id].aboard
Empty_status == \A id \in DOMAIN sailing : sailing[id].status /= "borading" \/ sailing[id].aboard = 0
Empty_premise == \A id \in DOMAIN sailing : sailing[id].capacity < 5 => sailing[id].aboard > 400
Empty_second == \A id \in DOMAIN sailing : /\ sailing[id].aboard > 100 => sailing[id].capacity > 100
                                           /\ sailing[id].crew > 9 => sailing[id].aboard = 0
Over(record, most) == record.capacity < most => record.aboard > 400
Empty_called == \A id \in DOMAIN sailing : Over(sailing[id], 5)
Empty_unasked == \A id \in DOMAIN sailing : sailing[id].aboard <= sailing[id].capacity \/ (sailing[id].crew = 1 => sailing[id].crew = 2)

Within(record, most) == record.capacity < most => record.capacity <= 500
Empty_twice == \A id \in DOMAIN sailing : Within(sailing[id], 5) /\ Within(sailing[id], 600)

\* Only a capacity that the field can't have leaves it without a value.
Empty_untold == \A id \in DOMAIN sailing : 100 \div sailing[id].capacity >= 0
Empty_text == \A id \in DOMAIN sailing : Blank(sailing[id].name) /\ Len(sailing[id].name) = 1 => sailing[id].capacity >= 10

\* None of these is on the list.
Off_exists == ~\E id \in DOMAIN sailing : sailing[id].aboard > sailing[id].capacity
Off_two == \A id \in DOMAIN sailing : \A other \in DOMAIN sailing : sailing[id].capacity >= sailing[other].aboard
Off_whole == \A id \in DOMAIN sailing : sailing /= <<>>
Off_other == \A id \in DOMAIN sailing : passes_pass[id].rides <= 10
Off_id == \A id \in DOMAIN sailing : id \in SailingIds
Off_constant == \A id \in DOMAIN sailing : sailing[id].capacity \in Schedule_capacity \cup Nat
Off_state == DOMAIN sailing \subseteq SailingIds
Off_set == \A id \in SailingIds : id \in DOMAIN sailing => sailing[id].capacity >= 10
Off_let == \A id \in DOMAIN sailing : LET all == DOMAIN passes_pass IN sailing[id].capacity >= 10 \/ all = {}
Off_inside == \A id \in DOMAIN sailing : sailing[id].capacity >= 10 \/ Off_state
Off_or == Sailing_1 \/ Sailing_2
Off_field == \A id \in DOMAIN sailing : sailing[id].lifeboats >= 1
Off_div == \A id \in DOMAIN sailing : 100 \div sailing[id].crew >= 0
Off_domain == \A id \in DOMAIN passes_pass : sailing[id].capacity >= 10
Off_domain_called == \A id \in DOMAIN passes_pass : Most(id)
Off_domain_named == \A id \in SailingIds_given : sailing[id].capacity >= 10
Off_given == \A id \in DOMAIN sailing : Most(sailing[id].crew)
Off_joined == Sailing_1 /\ passes_pass = <<>>
Off_joined_true == Sailing_1 /\ TRUE
Off_arms == \A id \in DOMAIN sailing : CASE sailing[id].status = "boarding" -> TRUE
Off_arms_premise == \A id \in DOMAIN sailing : (CASE sailing[id].crew < 9 -> FALSE) => sailing[id].capacity >= 10
Off_run == <>(sailing /= <<>>)
Off_later == \A id \in DOMAIN sailing : NotCompared("the rates", sailing[id].capacity >= 10)
Off_unwritten == \A id \in DOMAIN sailing : NotFollowed("app/crossings.rb:1", TRUE)

\* Rules about a step. Each of these is right, and compared.
Step_kept == [][\A id \in DOMAIN sailing : sailing'[id].capacity = sailing[id].capacity /\ sailing'[id].name = sailing[id].name]_sailing
Step_grows == [][\A id \in DOMAIN sailing : sailing'[id].aboard >= sailing[id].aboard]_sailing
Step_final == [][\A id \in DOMAIN sailing : sailing[id].status = "departed" => sailing'[id].aboard = sailing[id].aboard /\ sailing'[id].status = "departed"]_sailing
Same_places(id) == sailing'[id].capacity = sailing[id].capacity
Step_called == [][\A id \in DOMAIN sailing : Same_places(id)]_sailing
Grew(was, now) == now.aboard >= was.aboard
Step_given == [][\A id \in DOMAIN sailing : Grew(sailing[id], sailing'[id])]_sailing
Step_let == [][\A id \in DOMAIN sailing : LET now == sailing'[id] IN now.aboard - sailing[id].aboard \in 0..20]_sailing
Step_named == Step_kept
Step_joined == Step_kept /\ Step_grows
Both == <<sailing, passes_pass>>
Step_listed == [][\A id \in DOMAIN sailing : Same_places(id)]_Both
Step_two == [][(\A id \in DOMAIN sailing : Same_places(id)) /\ (\A id \in DOMAIN passes_pass : passes_pass'[id].rides <= passes_pass[id].rides)]_<<sailing, passes_pass>>
Step_pass == [][\A id \in DOMAIN passes_pass : passes_pass'[id].rides < passes_pass[id].rides \/ passes_pass'[id].rides = passes_pass[id].rides]_passes_pass

\* The code breaks each of these.
Step_broken_aboard == [][\A id \in DOMAIN sailing : sailing'[id].aboard = sailing[id].aboard]_sailing
Step_broken_few == [][\A id \in DOMAIN sailing : sailing'[id].aboard <= sailing[id].aboard + 19]_sailing
Step_broken_status == [][\A id \in DOMAIN sailing : sailing'[id].status = "departed" => sailing[id].status = "departed"]_sailing
Step_broken_alone == [][\A id \in DOMAIN sailing : sailing'[id].aboard > sailing[id].aboard \/ sailing'[id].status = "departed"]_sailing
Step_broken_second == Step_kept /\ [][\A id \in DOMAIN passes_pass : passes_pass'[id].rides = passes_pass[id].rides]_passes_pass

\* These check nothing.
Step_empty == [][\A id \in DOMAIN sailing : sailing'[id].aboard = sailing'[id].aboard]_sailing
Step_empty_premise == [][\A id \in DOMAIN sailing : sailing[id].capacity < 10 => sailing'[id].aboard = 0]_sailing
Step_empty_status == [][\A id \in DOMAIN sailing : sailing[id].status = "departed" /\ sailing'[id].status = "boarding" => sailing'[id].aboard = 0]_sailing

\* None of these is on the list.
Step_primed == \A id \in DOMAIN sailing : sailing'[id].capacity >= 10
Step_off_whole == [][\A id \in DOMAIN sailing : sailing' = sailing]_sailing
Step_off_domain == [][\A id \in DOMAIN sailing : id \in DOMAIN sailing']_sailing
Step_off_other == [][\A id \in DOMAIN sailing : passes_pass'[id].rides >= 0]_sailing
Step_off_two == [][\A id \in DOMAIN sailing : \A other \in DOMAIN sailing : sailing'[id].aboard >= sailing[other].aboard]_sailing
Step_off_after == [][\A id \in DOMAIN sailing' : sailing'[id].capacity >= 10]_sailing
Step_off_let_through == [][\A id \in DOMAIN sailing : Same_places(id)]_passes_pass
Step_off_nothing == [][\A id \in DOMAIN sailing : Same_places(id)]_<<>>
Step_off_first == Sailing_1 /\ Step_kept
Step_off_not == ~Step_kept
Step_off_action == [][Depart("a")]_sailing
Step_off_unchanged == [][UNCHANGED sailing]_sailing
Step_off_constant == [][\A id \in DOMAIN sailing : sailing'[id].capacity \in Schedule_capacity]_sailing
Step_off_field == [][\A id \in DOMAIN sailing : sailing'[id].lifeboats = sailing[id].lifeboats]_sailing
Step_off_divides == [][\A id \in DOMAIN sailing : sailing'[id].capacity \div sailing[id].crew >= 0]_sailing
Step_off_unwritten == [][\A id \in DOMAIN sailing : NotFollowed("app/crossings.rb:1", TRUE)]_sailing
Step_off_later == [][\A id \in DOMAIN sailing : NotCompared("the rates", TRUE)]_sailing
====
