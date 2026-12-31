---- MODULE Crossings ----
\* What EnsuresTest reads: the export of the app there, and then each case, under the name that it takes the place of.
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


Cases == TRUE

\* Right ones.
Board_ensures__right(before, after, sailing_id, passengers) ==
  after[sailing_id].aboard = before[sailing_id].aboard + passengers /\ after[sailing_id].capacity = before[sailing_id].capacity
Grown__new(was, now, by) == now.aboard = was.aboard + by
Aboard__new(states, id) == states[id].aboard
Board_ensures__called(before, after, sailing_id, passengers) ==
  Grown__new(before[sailing_id], after[sailing_id], passengers)
Board_ensures__state_given(before, after, sailing_id, passengers) ==
  Aboard__new(after, sailing_id) = Aboard__new(before, sailing_id) + passengers
Board_ensures__let(before, after, sailing_id, passengers) ==
  LET was == before[sailing_id] IN after[sailing_id].aboard - was.aboard = passengers
Board_ensures__premise(before, after, sailing_id, passengers) ==
  passengers > 5 => after[sailing_id].aboard > 5
Board_ensures__divides_by_boarded(before, after, sailing_id, passengers) ==
  100 \div (after[sailing_id].aboard - before[sailing_id].aboard) >= 0
Schedule_ensures__right(before, after, sailing_id, capacity, name) ==
  after[sailing_id].capacity = capacity /\ after[sailing_id].status = "boarding"
Depart_ensures__right(before, after, sailing_id) ==
  before[sailing_id].status = "boarding" /\ after[sailing_id].status = "departed"
Passes_UseRides_ensures__right(before, after, pass_id, rides) ==
  after[pass_id].rides = before[pass_id].rides - rides

\* The code breaks these.
Board_ensures__off_by_one(before, after, sailing_id, passengers) ==
  after[sailing_id].aboard > before[sailing_id].aboard + 1
Board_ensures__swapped(before, after, sailing_id, passengers) ==
  before[sailing_id].aboard = after[sailing_id].aboard + passengers
Schedule_ensures__wrong(before, after, sailing_id, capacity, name) ==
  after[sailing_id].capacity > 10
Depart_ensures__wrong(before, after, sailing_id) ==
  after[sailing_id].status = before[sailing_id].status

\* These check nothing.
Board_ensures__never_false(before, after, sailing_id, passengers) ==
  after[sailing_id].aboard = after[sailing_id].aboard
Board_ensures__no_premise(before, after, sailing_id, passengers) ==
  passengers > 20 => after[sailing_id].aboard = 0
Board_ensures__no_premise_state(before, after, sailing_id, passengers) ==
  before[sailing_id].status = "departed" => after[sailing_id].aboard = 0
Board_ensures__unasked(before, after, sailing_id, passengers) ==
  after[sailing_id].aboard >= 0 \/ (passengers = 1 => passengers = 2)
Board_ensures__untold(before, after, sailing_id, passengers) ==
  100 \div before[sailing_id].capacity >= 0

\* None of these is compared.
Board_ensures__whole(before, after, sailing_id, passengers) ==
  after /= before
Board_ensures__variable(before, after, sailing_id, passengers) ==
  sailing[sailing_id].aboard >= 0
Board_ensures__variable_let(before, after, sailing_id, passengers) ==
  LET all == sailing IN after[sailing_id].aboard >= 0
Board_ensures__primed(before, after, sailing_id, passengers) ==
  sailing'[sailing_id].aboard >= 0
Board_ensures__value(before, after, sailing_id, passengers) ==
  after[sailing_id].aboard + passengers
Board_ensures__id(before, after, sailing_id, passengers) ==
  sailing_id \in SailingIds
Board_ensures__at_input(before, after, sailing_id, passengers) ==
  after[passengers].aboard >= 0
Board_ensures__input_at(before, after, sailing_id, passengers) ==
  passengers[sailing_id].aboard >= 0
Board_ensures__all(before, after, sailing_id, passengers) ==
  \A one \in DOMAIN after : after[one].aboard >= 0
Board_ensures__constant(before, after, sailing_id, passengers) ==
  after[sailing_id].aboard \in BoardWithPass_passengers \cup Nat
Board_ensures__called_wrong(before, after, sailing_id, passengers) ==
  Aboard__new(after, passengers) >= 0
Board_ensures__field(before, after, sailing_id, passengers) ==
  after[sailing_id].lifeboats = 0
Board_ensures__divides(before, after, sailing_id, passengers) ==
  100 \div after[sailing_id].crew >= 0
Board_ensures__unwritten(before, after, sailing_id, passengers) ==
  /\ after[sailing_id].aboard >= 0
  /\ NotFollowed("app/crossings.rb:1", TRUE)
Board_ensures__later(before, after, sailing_id, passengers) ==
  NotCompared("the rates", after[sailing_id].aboard >= 0)
Board_ensures__other_way(after, before, sailing_id, passengers) ==
  after[sailing_id].aboard = before[sailing_id].aboard + passengers
Board_ensures__other_names(was, now, sailing_id, passengers) ==
  now[sailing_id].aboard = was[sailing_id].aboard + passengers
Board_ensures__other_input(before, after, sailing_id, people) ==
  after[sailing_id].aboard >= people
Board_ensures__fewer(before, after, sailing_id) ==
  after[sailing_id].aboard >= 0
Schedule_ensures__before(before, after, sailing_id, capacity, name) ==
  before[sailing_id].capacity <= capacity
BoardWithPass_ensures__flow(before, after, sailing_id, pass_id, passengers) ==
  after[sailing_id].aboard >= passengers
Fly_ensures__unknown(before, after, sailing_id) ==
  after[sailing_id].aboard >= 0

\* Rules about a step, for what is asked of one operation together. The first two are right, and the others can't be read, each in its own way.
Step__right == [][\A id \in DOMAIN sailing : sailing'[id].aboard >= sailing[id].aboard]_sailing
Step__broken == [][\A id \in DOMAIN sailing : sailing'[id].aboard = sailing[id].aboard]_sailing
Step__number == [][\A id \in DOMAIN sailing : sailing'[id].aboard]_sailing
Step__text == [][\A id \in DOMAIN sailing : sailing'[id].name]_sailing
Step__inside == [][\A id \in DOMAIN sailing : sailing'[id].aboard >= 0 /\ sailing[id].capacity]_sailing
Step__mixed == [][\A id \in DOMAIN sailing : sailing'[id].name = 3]_sailing
Step__divides == [][\A id \in DOMAIN sailing : 100 \div sailing[id].crew >= 0]_sailing
Step__no_arm == [][\A id \in DOMAIN sailing : CASE sailing[id].crew < 5 -> TRUE]_sailing
Step__sets == [][\A id \in DOMAIN sailing : {sailing'[id].aboard, sailing[id].capacity} = {sailing[id].capacity, sailing'[id].aboard}]_sailing
\* At most twenty board in one step: the most that an input allows.
Step__at_most == [][\A id \in DOMAIN sailing : sailing'[id].aboard <= sailing[id].aboard + 20]_sailing
\* While it boards, it only grows, in a way that the prover can't follow. A step that leaves it as it is breaks it.
Step__grows == [][\A id \in DOMAIN sailing : sailing'[id].status = "boarding" => {sailing'[id].aboard, sailing[id].capacity} = {sailing[id].capacity, sailing'[id].aboard} /\ sailing'[id].aboard > sailing[id].aboard]_sailing
\* The same in a postcondition.
Board_ensures__bad_number(before, after, sailing_id, passengers) ==
  IF passengers > 0 THEN after[sailing_id].aboard ELSE after[sailing_id].aboard
Board_ensures__bad_inside(before, after, sailing_id, passengers) ==
  after[sailing_id].aboard >= 0 /\ before[sailing_id].capacity
Board_ensures__bad_mixed(before, after, sailing_id, passengers) ==
  after[sailing_id].name = 3
Board_ensures__bad_divides(before, after, sailing_id, passengers) ==
  100 \div before[sailing_id].crew >= 0
Board_ensures__bad_sets(before, after, sailing_id, passengers) ==
  {after[sailing_id].aboard, before[sailing_id].capacity} = {before[sailing_id].capacity, after[sailing_id].aboard}
====
