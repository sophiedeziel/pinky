---- MODULE Crossings ----
\* What DeclaredTest reads. It agrees with the app there. A case takes the place of a definition, or is added to it.
EXTENDS Integers, Sequences, TLC, Pinky
CONSTANTS
  SailingIds,
  SailingIds_elsewhere,
  OtherKinds,
  Board_passengers,
  Schedule_capacity,
  Schedule_name,
  BoardNext_passengers,
  BoardTwice_first,
  BoardTwice_second,
  MoveOver_moved
ASSUME SailingIds \cap (SailingIds_elsewhere \cup OtherKinds) = {}
ASSUME SailingIds_elsewhere \cap OtherKinds = {}
ASSUME Schedule_name \subseteq STRING
ASSUME Board_passengers \subseteq Int
ASSUME Schedule_capacity \subseteq Int
ASSUME BoardNext_passengers \subseteq Int
ASSUME BoardTwice_first \subseteq Int
ASSUME BoardTwice_second \subseteq Int
ASSUME MoveOver_moved \subseteq Int
VARIABLES sailing

AnyId == SailingIds \cup SailingIds_elsewhere \cup OtherKinds
SailingIds_given == DOMAIN sailing \cup SailingIds_elsewhere
AnyId_given == SailingIds_given \cup OtherKinds

Init ==
  /\ sailing = <<>>

Sailing == [capacity: 1..500, aboard: Nat, name: STRING, ferry_id: AnyId, status: {"boarding", "departed"}]

Board_allowed(before, sailing_id, passengers) ==
  /\ invalid_input:: sailing_id \in SailingIds \cup SailingIds_elsewhere
  /\ invalid_input__2:: passengers \in 1..20
  /\ not_found:: sailing_id \in DOMAIN before
  /\ not_boarding:: before[sailing_id].status \in {"boarding"}
  \* there is room
  /\ full:: before[sailing_id].capacity - before[sailing_id].aboard >= passengers

Board_after(before, sailing_id, passengers) ==
  [before EXCEPT ![sailing_id].aboard = before[sailing_id].aboard + passengers]

Lookup_allowed(before, sailing_id) == /\ not_found:: sailing_id \in DOMAIN before

Lookup_ferry_id(before, sailing_id) == before[sailing_id].ferry_id

Unload_allowed(before, sailing_id, passengers) ==
  /\ not_found:: sailing_id \in DOMAIN before
  /\ not_boarding:: before[sailing_id].status \in {"boarding"}
  \* they are aboard
  /\ not_aboard:: before[sailing_id].aboard >= passengers

Unload_passengers(before, sailing_id, passengers) == passengers

Unload_after(before, sailing_id, passengers) ==
  [before EXCEPT ![sailing_id].aboard = before[sailing_id].aboard - passengers]

Board(sailing_id, passengers) ==
  LET sailing_1 == Board_after(sailing, sailing_id, passengers)
  IN /\ invalid_input:: passengers \in 1..20
     /\ Board_allowed(sailing, sailing_id, passengers)
     /\ sailing' = sailing_1

Depart(sailing_id) ==
  /\ not_found:: sailing_id \in DOMAIN sailing
  /\ not_boarding:: sailing[sailing_id].status \in {"boarding"}
  /\ sailing' = [sailing EXCEPT ![sailing_id].status = "departed"]

Schedule(sailing_id, capacity, name, ferry_id) ==
  /\ invalid_input:: capacity \in 1..500
  /\ sailing' = sailing @@ (sailing_id :> [capacity |-> capacity,
                                aboard |-> 0,
                                name |-> name,
                                ferry_id |-> ferry_id,
                                status |-> "boarding"])

BoardNext(from_id, passengers) ==
  LET ferry_id == Lookup_ferry_id(sailing, from_id)
      sailing_1 == Board_after(sailing, ferry_id, passengers)
  IN /\ invalid_input:: passengers \in 1..20
     /\ Lookup_allowed(sailing, from_id)
     /\ Board_allowed(sailing, ferry_id, passengers)
     /\ sailing' = sailing_1

BoardTwice(sailing_id, first, second) ==
  LET sailing_1 == Board_after(sailing, sailing_id, first)
      sailing_2 == Board_after(sailing_1, sailing_id, second)
  IN /\ invalid_input:: first \in 1..20
     /\ invalid_input__2:: second \in 1..20
     /\ Board_allowed(sailing, sailing_id, first)
     /\ Board_allowed(sailing_1, sailing_id, second)
     /\ sailing' = sailing_2

MoveOver(from_id, moved, sailing_id) ==
  LET sailing_1 == Unload_after(sailing, from_id, moved)
      moved__2 == Unload_passengers(sailing, from_id, moved)
      sailing_2 == Board_after(sailing_1, sailing_id, moved__2)
  IN /\ invalid_input:: moved >= 1
     /\ Unload_allowed(sailing, from_id, moved)
     /\ Board_allowed(sailing_1, sailing_id, moved__2)
     /\ sailing' = sailing_2

Operations ==
  \/ \E sailing_id \in SailingIds_given, passengers \in Board_passengers : Board(sailing_id, passengers)
  \/ \E sailing_id \in SailingIds_given : Depart(sailing_id)
  \/ \E sailing_id \in SailingIds \ DOMAIN sailing,
        capacity \in Schedule_capacity,
        name \in Schedule_name,
        ferry_id \in AnyId_given :
       Schedule(sailing_id, capacity, name, ferry_id)
  \/ \E from_id \in SailingIds_given, passengers \in BoardNext_passengers : BoardNext(from_id, passengers)
  \/ \E sailing_id \in SailingIds_given,
        first \in BoardTwice_first,
        second \in BoardTwice_second :
       BoardTwice(sailing_id, first, second)
  \/ \E from_id \in SailingIds_given,
        moved \in MoveOver_moved,
        sailing_id \in SailingIds_given :
       MoveOver(from_id, moved, sailing_id)

Environment == FALSE

Next == Operations \/ Environment

Within_steps == TLCGet("level") <= 5

Fields == \A sailing_id \in DOMAIN sailing : sailing[sailing_id] \in Sailing
====
