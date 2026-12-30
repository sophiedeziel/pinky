---- MODULE Crossings ----
\* What PartsTest reads: the export of the app there, and then each case.
EXTENDS Integers, TLC, Pinky
CONSTANTS
  SailingIds,
  SailingIds_elsewhere,
  Passes_PassIds,
  Passes_PassIds_elsewhere,
  Schedule_capacity,
  BoardWithPass_passengers,
  Passes_Pass_rides
ASSUME SailingIds \cap (SailingIds_elsewhere \cup Passes_PassIds \cup Passes_PassIds_elsewhere) = {}
ASSUME SailingIds_elsewhere \cap (Passes_PassIds \cup Passes_PassIds_elsewhere) = {}
ASSUME Passes_PassIds \cap Passes_PassIds_elsewhere = {}
ASSUME Schedule_capacity \subseteq Int
ASSUME BoardWithPass_passengers \subseteq Int
ASSUME Passes_Pass_rides \subseteq Int
VARIABLES sailing, passes_pass

SailingIds_given == DOMAIN sailing \cup SailingIds_elsewhere
Passes_PassIds_given == DOMAIN passes_pass \cup Passes_PassIds_elsewhere

Init ==
  /\ sailing = <<>>
  /\ passes_pass = <<>>

Sailing == [capacity: 1..500, aboard: Nat]

Passes_Pass == [rides: Nat]

Board_allowed(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  \* there is room
  /\ full:: before[sailing_id].capacity - before[sailing_id].aboard >= passengers

Board_after(before, sailing_id, passengers) ==
  [before EXCEPT ![sailing_id].aboard = before[sailing_id].aboard + passengers]

Passes_UseRides_allowed(before, pass_id, rides) ==
  /\ not_found:: pass_id \in DOMAIN before
  \* it has the rides
  /\ too_few:: before[pass_id].rides >= rides

Passes_UseRides_after(before, pass_id, rides) == [before EXCEPT ![pass_id].rides = before[pass_id].rides - rides]

Passes_SeePass_allowed(before, pass_id) == /\ not_found:: pass_id \in DOMAIN before

Passes_SeePass_rides(before, pass_id) == before[pass_id].rides

Schedule(sailing_id, capacity) ==
  /\ invalid_input:: capacity \in 1..500
  /\ sailing' = sailing @@ (sailing_id :> [capacity |-> capacity, aboard |-> 0])
  /\ UNCHANGED passes_pass

BoardWithPass(pass_id, passengers, sailing_id) ==
  LET passes_pass_1 == Passes_UseRides_after(passes_pass, pass_id, passengers)
      sailing_1 == Board_after(sailing, sailing_id, passengers)
  IN /\ invalid_input:: passengers \in 1..20
     /\ Passes_UseRides_allowed(passes_pass, pass_id, passengers)
     /\ Board_allowed(sailing, sailing_id, passengers)
     /\ sailing' = sailing_1
     /\ passes_pass' = passes_pass_1

Fill(pass_id, sailing_id) ==
  LET passengers == Passes_SeePass_rides(passes_pass, pass_id)
      sailing_1 == Board_after(sailing, sailing_id, passengers)
  IN /\ Passes_SeePass_allowed(passes_pass, pass_id)
     /\ Board_allowed(sailing, sailing_id, passengers)
     /\ sailing' = sailing_1
     /\ UNCHANGED passes_pass

Passes_Pass_any == [rides: Passes_Pass_rides \cap Nat]

\* Everything else that other modules do to these records is replaced by this: any of them change at once,
\* each to any record that its rules allow, with ids that are made by then. It may be too loose. Write the
\* real actions where it matters.
\*   Passes_Pass has no rule.
Neighbours_change ==
  \E passes_pass_ids \in SUBSET Passes_PassIds :
    \E new_passes_pass \in [passes_pass_ids -> Passes_Pass_any] :
      /\ passes_pass' = new_passes_pass @@ passes_pass
      /\ UNCHANGED sailing

Operations ==
  \/ \E sailing_id \in SailingIds \ DOMAIN sailing, capacity \in Schedule_capacity : Schedule(sailing_id, capacity)
  \/ \E pass_id \in Passes_PassIds_given,
        passengers \in BoardWithPass_passengers,
        sailing_id \in SailingIds_given :
       BoardWithPass(pass_id, passengers, sailing_id)
  \/ \E pass_id \in Passes_PassIds_given, sailing_id \in SailingIds_given : Fill(pass_id, sailing_id)

Environment == \/ Neighbours_change

Next == Operations \/ Environment

Within_steps == TLCGet("level") <= 5

Fields ==
  /\ \A sailing_id \in DOMAIN sailing : sailing[sailing_id] \in Sailing
  /\ \A pass_id \in DOMAIN passes_pass : passes_pass[pass_id] \in Passes_Pass

\* PartsTest puts one of these in the place of the definition before its __.
Cases == TRUE
Board_allowed__guard(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ full:: before[sailing_id].capacity - before[sailing_id].aboard > passengers
Board_allowed__limit(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..21
  /\ not_found:: sailing_id \in DOMAIN before
  /\ full:: before[sailing_id].capacity - before[sailing_id].aboard >= passengers
Board_allowed__unlabelled(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ passengers /= 7
  /\ full:: before[sailing_id].capacity - before[sailing_id].aboard >= passengers
Board_allowed__unwritten(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ full:: NotFollowed("app/crossings.rb:12", TRUE)
Board_allowed__stale(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ full:: sailing[sailing_id].capacity - sailing[sailing_id].aboard >= passengers
Room_left__new(id) == sailing[id].capacity - sailing[id].aboard
Board_allowed__stale_definition(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ full:: Room_left__new(sailing_id) >= passengers
Board_allowed__stale_let(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ full:: LET boats == sailing IN boats[sailing_id].capacity - boats[sailing_id].aboard >= passengers
Board_allowed__stale_domain(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN sailing
  /\ full:: before[sailing_id].capacity - before[sailing_id].aboard >= passengers
Board_allowed__stale_primed(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ full:: sailing'[sailing_id].aboard >= 0
Board_allowed__stale_unchanged(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ full:: (UNCHANGED <<sailing>>) \/ before[sailing_id].capacity - before[sailing_id].aboard >= passengers
Board_allowed__stale_other(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ full:: before[sailing_id].capacity - before[sailing_id].aboard >= passengers /\ passes_pass = passes_pass
Room_of__new(boats, id) == boats[id].capacity - boats[id].aboard
Board_allowed__through(before, sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ full:: Room_of__new(before, sailing_id) >= passengers
Board_after__stale(before, sailing_id, passengers) == [sailing EXCEPT ![sailing_id].aboard = sailing[sailing_id].aboard + passengers]
Board_after__stale_value(before, sailing_id, passengers) == [before EXCEPT ![sailing_id].aboard = sailing[sailing_id].aboard + passengers]
Passes_SeePass_rides__primed(before, pass_id) == passes_pass'[pass_id].rides
Board_after__primed(before, sailing_id, passengers) == [before EXCEPT ![sailing_id].aboard = sailing'[sailing_id].aboard]
Passes_SeePass_rides__stale(before, pass_id) == passes_pass[pass_id].rides
Passes_UseRides_allowed__stale(before, pass_id, rides) ==
  /\ not_found:: pass_id \in DOMAIN before
  /\ too_few:: passes_pass[pass_id].rides >= rides
Board_allowed__nothing(before, sailing_id, passengers) == TRUE
Board_after__effect(before, sailing_id, passengers) == [before EXCEPT ![sailing_id].aboard = @ + passengers + 1]
Board_after__any(before, sailing_id, passengers, any_aboard) == [before EXCEPT ![sailing_id].aboard = any_aboard]
Passes_UseRides_allowed__copy(before, pass_id, rides) ==
  /\ not_found:: pass_id \in DOMAIN before
  /\ too_few:: before[pass_id].rides > rides
Passes_SeePass_rides__answer(before, pass_id) == before[pass_id].rides + 1
Passes_SeePass_rides__unwritten(before, pass_id) == NotFollowed("app/passes.rb:9", before[pass_id].rides)
Passes_SeePass_after__read(before, pass_id) == [before EXCEPT ![pass_id].rides = 0]
Fill__any(pass_id, sailing_id) ==
  \E any_aboard \in Nat : LET passengers == Passes_SeePass_rides(passes_pass, pass_id)
      sailing_1 == Board_after__any(sailing, sailing_id, passengers, any_aboard)
  IN /\ Passes_SeePass_allowed(passes_pass, pass_id)
     /\ Board_allowed(sailing, sailing_id, passengers)
     /\ sailing' = sailing_1
     /\ UNCHANGED passes_pass
BoardWithPass__any(pass_id, passengers, sailing_id) ==
  /\ invalid_input:: passengers \in 1..20
  /\ \E any_aboard \in Nat :
       LET passes_pass_1 == Passes_UseRides_after(passes_pass, pass_id, passengers)
           sailing_1 == Board_after__any(sailing, sailing_id, passengers, any_aboard)
       IN /\ Passes_UseRides_allowed(passes_pass, pass_id, passengers)
          /\ Board_allowed(sailing, sailing_id, passengers)
          /\ sailing' = sailing_1
          /\ passes_pass' = passes_pass_1
Fill__inline(pass_id, sailing_id) ==
  LET passengers == Passes_SeePass_rides(passes_pass, pass_id)
      sailing_1 == [sailing EXCEPT ![sailing_id].aboard = @ + passengers]
  IN /\ Passes_SeePass_allowed(passes_pass, pass_id)
     /\ Board_allowed(sailing, sailing_id, passengers)
     /\ sailing' = sailing_1
     /\ UNCHANGED passes_pass
BoardWithPass__inline(pass_id, passengers, sailing_id) ==
  LET passes_pass_1 == Passes_UseRides_after(passes_pass, pass_id, passengers)
      sailing_1 == [sailing EXCEPT ![sailing_id].aboard = @ + passengers]
  IN /\ invalid_input:: passengers \in 1..20
     /\ Passes_UseRides_allowed(passes_pass, pass_id, passengers)
     /\ Board_allowed(sailing, sailing_id, passengers)
     /\ sailing' = sailing_1
     /\ passes_pass' = passes_pass_1
Fill__no_answer(pass_id, sailing_id) ==
  LET passengers == passes_pass[pass_id].rides
      sailing_1 == Board_after(sailing, sailing_id, passengers)
  IN /\ Passes_SeePass_allowed(passes_pass, pass_id)
     /\ Board_allowed(sailing, sailing_id, passengers)
     /\ sailing' = sailing_1
     /\ UNCHANGED passes_pass
Ghost_allowed__new(before, sailing_id) == /\ not_found:: sailing_id \in DOMAIN before
Fill__ghost(pass_id, sailing_id) ==
  LET passengers == Passes_SeePass_rides(passes_pass, pass_id)
      sailing_1 == Board_after(sailing, sailing_id, passengers)
  IN /\ Passes_SeePass_allowed(passes_pass, pass_id)
     /\ Ghost_allowed__new(sailing, sailing_id)
     /\ Board_allowed(sailing, sailing_id, passengers)
     /\ sailing' = sailing_1
     /\ UNCHANGED passes_pass
Depart_after__new(before, sailing_id) == before
====
