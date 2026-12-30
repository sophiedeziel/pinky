---- MODULE Crossings ----
\* Written by hand for ConnectionTest. Crew has no spec.
EXTENDS Integers, TLC, Pinky
CONSTANTS SailingIds, SailingIds_elsewhere, Passes_PassIds, Passes_PassIds_elsewhere, Passes_HolderIds, Passes_HolderIds_elsewhere,
          Crew_MemberIds, Crew_MemberIds_elsewhere, OtherKinds, Passes_Renew_rides, Load_cars, Crew_Member_name, Crew_Member_holder_id
ASSUME Load_cars \subseteq Int
ASSUME Passes_Renew_rides \subseteq Int
VARIABLES sailing, passes_pass, passes_holder, crew_member
Passes == INSTANCE Passes WITH pass <- passes_pass, holder <- passes_holder, PassIds <- Passes_PassIds,
            PassIds_elsewhere <- Passes_PassIds_elsewhere, HolderIds <- Passes_HolderIds,
            HolderIds_elsewhere <- Passes_HolderIds_elsewhere, Renew_rides <- Passes_Renew_rides,
            OtherKinds <- SailingIds \cup SailingIds_elsewhere \cup Crew_MemberIds \cup Crew_MemberIds_elsewhere \cup OtherKinds
SailingIds_given == DOMAIN sailing \cup SailingIds_elsewhere
AnyId_given == SailingIds_given \cup Passes!PassIds_given \cup Passes!HolderIds_given \cup DOMAIN crew_member \cup Crew_MemberIds_elsewhere \cup OtherKinds
AnyId == SailingIds \cup SailingIds_elsewhere \cup Passes_PassIds \cup Passes_PassIds_elsewhere \cup Passes_HolderIds \cup Passes_HolderIds_elsewhere
           \cup Crew_MemberIds \cup Crew_MemberIds_elsewhere \cup OtherKinds
ASSUME Crew_Member_holder_id \subseteq AnyId
Init == sailing = <<>> /\ passes_pass = <<>> /\ passes_holder = <<>> /\ crew_member = <<>>

Schedule(sailing_id) ==
  /\ sailing' = sailing @@ (sailing_id :> [aboard |-> 0])
  /\ UNCHANGED <<passes_pass, passes_holder, crew_member>>
Board(sailing_id, pass_id) ==
  LET passes_pass_1 == Passes!UseRide_after(passes_pass, pass_id)
  IN /\ not_found:: sailing_id \in DOMAIN sailing
     /\ Passes!UseRide_allowed(passes_pass, pass_id)
     /\ sailing' = [sailing EXCEPT ![sailing_id].aboard = @ + 1]
     /\ passes_pass' = passes_pass_1
     /\ UNCHANGED <<passes_holder, crew_member>>
\* It reads a sailing, and changes only what another module has.
Hold(sailing_id, pass_id) ==
  /\ not_found:: sailing_id \in DOMAIN sailing
  /\ Passes!UseRide_allowed(passes_pass, pass_id)
  /\ passes_pass' = Passes!UseRide_after(passes_pass, pass_id)
  /\ UNCHANGED <<sailing, passes_holder, crew_member>>
Load(sailing_id, cars) ==
  /\ not_found:: sailing_id \in DOMAIN sailing
  /\ sailing' = [sailing EXCEPT ![sailing_id].aboard = @ + cars]
  /\ UNCHANGED <<passes_pass, passes_holder, crew_member>>
Issue(pass_id) ==
  /\ Passes!Print_allowed(passes_pass, pass_id)
  /\ passes_pass' = Passes!Print_after(passes_pass, pass_id)
  /\ UNCHANGED <<sailing, passes_holder, crew_member>>
Crew_Member_any == [name: Crew_Member_name, holder_id: Crew_Member_holder_id, status: {"active", "left"}]
Crew_Member_rules(record) ==
  /\ NotFollowed("app/crew.rb:12", TRUE)
  /\ record.name # ""
Neighbours_change ==
  \E crew_member_ids \in SUBSET Crew_MemberIds :
    \E new_crew_member \in [crew_member_ids -> Crew_Member_any] :
      /\ \A member_id \in crew_member_ids : Crew_Member_rules(new_crew_member[member_id])
      /\ \A id \in crew_member_ids : new_crew_member[id].holder_id \in AnyId_given \cup crew_member_ids
      /\ crew_member' = new_crew_member @@ crew_member
      /\ UNCHANGED <<sailing, passes_pass, passes_holder>>
Passes_Renew(pass_id, rides) == Passes!Renew(pass_id, rides) /\ UNCHANGED <<sailing, crew_member>>
Passes_Note(pass_id, about_id) == Passes!Note(pass_id, about_id) /\ UNCHANGED <<sailing, crew_member>>
Passes_Register(holder_id) == Passes!Register(holder_id) /\ UNCHANGED <<sailing, crew_member>>
Passes_Sell(pass_id, holder_id) == Passes!Sell(pass_id, holder_id) /\ UNCHANGED <<sailing, crew_member>>

Operations ==
  \/ \E sailing_id \in SailingIds \ DOMAIN sailing : Schedule(sailing_id)
  \/ \E sailing_id \in SailingIds_given, pass_id \in Passes!PassIds_given : Board(sailing_id, pass_id)
  \/ \E sailing_id \in SailingIds_given, pass_id \in Passes!PassIds_given : Hold(sailing_id, pass_id)
  \/ \E sailing_id \in SailingIds_given, cars \in Load_cars : Load(sailing_id, cars)
  \/ \E pass_id \in Passes_PassIds \ DOMAIN passes_pass : Issue(pass_id)
Environment ==
  \/ \E pass_id \in Passes!PassIds_given, about_id \in AnyId_given : Passes_Note(pass_id, about_id)
  \/ \E pass_id \in Passes!PassIds_given, rides \in Passes_Renew_rides : Passes_Renew(pass_id, rides)
  \/ \E holder_id \in Passes_HolderIds \ DOMAIN passes_holder : Passes_Register(holder_id)
  \/ \E pass_id \in Passes_PassIds \ DOMAIN passes_pass, holder_id \in Passes!HolderIds_given : Passes_Sell(pass_id, holder_id)
  \/ Neighbours_change
Next == Operations \/ Environment
Sailing_1 == \A sailing_id \in DOMAIN sailing : sailing[sailing_id].aboard >= 0
====
