---- MODULE Crossings ----
\* What EnvironmentTest reads: the export of the app there, with a notice board outside the app and a rule about a step that only
\* TLC checks, and then each case.
EXTENDS Integers, Sequences, TLC, Pinky
CONSTANTS
  SailingIds,
  SailingIds_elsewhere,
  Crew_MemberIds,
  Crew_MemberIds_elsewhere,
  Schedule_capacity,
  Crew_Member_name
ASSUME SailingIds \cap (SailingIds_elsewhere \cup Crew_MemberIds \cup Crew_MemberIds_elsewhere) = {}
ASSUME SailingIds_elsewhere \cap (Crew_MemberIds \cup Crew_MemberIds_elsewhere) = {}
ASSUME Crew_MemberIds \cap Crew_MemberIds_elsewhere = {}
ASSUME Crew_Member_name \subseteq STRING
ASSUME Schedule_capacity \subseteq Int
VARIABLES sailing, crew_member, notice

Outside == <<notice>>

SailingIds_given == DOMAIN sailing \cup SailingIds_elsewhere
Crew_MemberIds_given == DOMAIN crew_member \cup Crew_MemberIds_elsewhere

Init ==
  /\ sailing = <<>>
  /\ crew_member = <<>>
  /\ notice = ""

Sailing == [capacity: 1..500, crew: Nat]

Crew_Member == [name: STRING, status: {"active", "left"}]

AddCrew_allowed(before, sailing_id) == /\ not_found:: sailing_id \in DOMAIN before

AddCrew_after(before, sailing_id) == [before EXCEPT ![sailing_id].crew = before[sailing_id].crew + 1]

Crew_Leave_allowed(before, member_id) ==
  /\ not_found:: member_id \in DOMAIN before
  /\ gone:: before[member_id].status \in {"active"}

Crew_Leave_after(before, member_id) == [before EXCEPT ![member_id].status = "left"]

Schedule(sailing_id, capacity) ==
  /\ invalid_input:: capacity \in 1..500
  /\ sailing' = sailing @@ (sailing_id :> [capacity |-> capacity, crew |-> 0])
  /\ UNCHANGED <<crew_member, notice>>

Staff(member_id, sailing_id) ==
  LET crew_member_1 == Crew_Leave_after(crew_member, member_id)
      sailing_1 == AddCrew_after(sailing, sailing_id)
  IN /\ Crew_Leave_allowed(crew_member, member_id)
     /\ AddCrew_allowed(sailing, sailing_id)
     /\ sailing' = sailing_1
     /\ crew_member' = crew_member_1
     /\ UNCHANGED notice

Crew_Member_any == [name: Crew_Member_name, status: {"active", "left"}]

Crew_Member_rules(record) ==
  \* a member has a name
  /\ Len(record.name) # 0

\* Everything else that other modules do to these records is replaced by this: any of them change at once,
\* each to any record that its rules allow, with ids that are made by then. It may be too loose. Write the
\* real actions where it matters.
\*   Crew_Member: "a member has a name", proved
Neighbours_change ==
  \E crew_member_ids \in SUBSET Crew_MemberIds :
    \E new_crew_member \in [crew_member_ids -> Crew_Member_any] :
      /\ \A member_id \in crew_member_ids : Crew_Member_rules(new_crew_member[member_id])
      /\ crew_member' = new_crew_member @@ crew_member
      /\ UNCHANGED <<sailing, notice>>

Operations ==
  \/ \E sailing_id \in SailingIds \ DOMAIN sailing, capacity \in Schedule_capacity : Schedule(sailing_id, capacity)
  \/ \E member_id \in Crew_MemberIds_given, sailing_id \in SailingIds_given : Staff(member_id, sailing_id)

Environment == \/ Neighbours_change

Next == Operations \/ Environment

Within_steps == TLCGet("level") <= 5

Fields ==
  /\ \A sailing_id \in DOMAIN sailing : sailing[sailing_id] \in Sailing
  /\ \A member_id \in DOMAIN crew_member : crew_member[member_id] \in Crew_Member

\* a member has a name
Crew_Member_1 == \A member_id \in DOMAIN crew_member : Len(crew_member[member_id].name) # 0

\* Only TLC checks it.
Names_kept == [][\A member_id \in DOMAIN crew_member : NotCompared("names", crew_member'[member_id].name = crew_member[member_id].name)]_crew_member

Cases == TRUE
\* One record at a time, where RenameBoth changes two.
Neighbours_change__one_at_a_time ==
  \E member_id \in Crew_MemberIds, new \in Crew_Member_any :
    /\ Crew_Member_rules(new)
    /\ crew_member' = (member_id :> new) @@ crew_member
    /\ UNCHANGED <<sailing, notice>>
\* A status of the code that is missing: Retire leaves a member that has left.
Crew_Member_any__never_leaves == [name: Crew_Member_name, status: {"active"}]
\* One fixed value for a field, where Join takes any name.
Crew_Member_any__one_name == [name: {"b"}, status: {"active", "left"}]
\* Every name that TLC tries, but "a": a constant beside other values, which Pinky can't compare with the code.
Crew_Member_any__no_a == [name: Crew_Member_name \ {"a"}, status: {"active", "left"}]
\* The values that TLC tries, within a limit that the code keeps.
Crew_Member_any__limited == [name: Crew_Member_name \cap STRING, status: {"active", "left"}]
\* Every name that the search tries.
Crew_Member_any__tried_names == [name: {"", "a", "b"}, status: {"active", "left"}]
\* A rule about the new records that the code doesn't have.
Neighbours_change__active ==
  \E crew_member_ids \in SUBSET Crew_MemberIds :
    \E new_crew_member \in [crew_member_ids -> Crew_Member_any] :
      /\ \A member_id \in crew_member_ids : Crew_Member_rules(new_crew_member[member_id])
      /\ \A member_id \in crew_member_ids : new_crew_member[member_id].status = "active"
      /\ crew_member' = new_crew_member @@ crew_member
      /\ UNCHANGED <<sailing, notice>>
\* One that the code keeps.
Neighbours_change__named ==
  \E crew_member_ids \in SUBSET Crew_MemberIds :
    \E new_crew_member \in [crew_member_ids -> Crew_Member_any] :
      /\ \A member_id \in crew_member_ids : Crew_Member_rules(new_crew_member[member_id])
      /\ \A member_id \in crew_member_ids : new_crew_member[member_id].name # ""
      /\ crew_member' = new_crew_member @@ crew_member
      /\ UNCHANGED <<sailing, notice>>
\* Rules of the aggregate that say more than the code's.
Crew_Member_rules__active(record) ==
  /\ Len(record.name) # 0
  /\ record.status = "active"
\* A rule that nobody has written yet.
Crew_Member_rules__unwritten(record) == /\ NotFollowed("app/crew.rb:11", TRUE)
====
