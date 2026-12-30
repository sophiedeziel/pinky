---- MODULE Passes ----
\* Written by hand for ConnectionTest. A pass belongs to a holder.
EXTENDS Integers, TLC
CONSTANTS PassIds, PassIds_elsewhere, HolderIds, HolderIds_elsewhere, OtherKinds, Renew_rides
ASSUME Renew_rides \subseteq Int
VARIABLES pass, holder
PassIds_given == DOMAIN pass \cup PassIds_elsewhere
HolderIds_given == DOMAIN holder \cup HolderIds_elsewhere
AnyId_given == PassIds_given \cup HolderIds_given \cup OtherKinds
Init == pass = <<>> /\ holder = <<>>

UseRide_allowed(before, pass_id) ==
  /\ not_found:: pass_id \in DOMAIN before
  /\ no_rides:: before[pass_id].rides > 0
UseRide_after(before, pass_id) == [before EXCEPT ![pass_id].rides = @ - 1]
Print_allowed(before, pass_id) == TRUE
Print_after(before, pass_id) == before @@ (pass_id :> [rides |-> 1])

Renew(pass_id, rides) ==
  /\ not_found:: pass_id \in DOMAIN pass
  /\ pass' = [pass EXCEPT ![pass_id].rides = rides]
  /\ UNCHANGED holder
Register(holder_id) ==
  /\ holder' = holder @@ (holder_id :> [status |-> "active"])
  /\ UNCHANGED pass
Sell(pass_id, holder_id) ==
  /\ not_found:: holder_id \in DOMAIN holder
  /\ pass' = pass @@ (pass_id :> [rides |-> 1])
  /\ UNCHANGED holder
\* What it is about can be of any kind.
Note(pass_id, about_id) ==
  /\ not_found:: pass_id \in DOMAIN pass
  /\ pass' = [pass EXCEPT ![pass_id].about_id = about_id]
  /\ UNCHANGED holder

Operations ==
  \/ \E pass_id \in PassIds_given, about_id \in AnyId_given : Note(pass_id, about_id)
  \/ \E pass_id \in PassIds_given, rides \in Renew_rides : Renew(pass_id, rides)
  \/ \E holder_id \in HolderIds \ DOMAIN holder : Register(holder_id)
  \/ \E pass_id \in PassIds \ DOMAIN pass, holder_id \in HolderIds_given : Sell(pass_id, holder_id)
Environment == FALSE
Next == Operations \/ Environment
Pass_1 == \A pass_id \in DOMAIN pass : pass[pass_id].rides >= 0
Holder_1 == \A holder_id \in DOMAIN holder : holder[holder_id].status = "active"
====
