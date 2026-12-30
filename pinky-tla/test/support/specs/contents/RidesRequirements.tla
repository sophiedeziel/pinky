---- MODULE RidesRequirements ----
EXTENDS Integers, Pinky
CONSTANT UseRides_rides
VARIABLE pass
Given == UseRides_rides
\* Rides has these names too, for something else.
Calm == pass = <<>>
Steady == WF_pass(pass' = <<>>)
Every == <<>>
Outside == pass
Calm_named == Calm
Steady_named == Steady
Every_named == Every
All_named == <<pass>>
Calm_let == LET Quiet == pass = <<>> IN Quiet
Needed ==
  /\ TRUE
  /\ NotFollowed("needs.rb:2", TRUE)
Few == \A id \in DOMAIN pass : pass[id].rides <= 3
Fewer(id) == pass'[id].rides <= pass[id].rides
Falls == [][\A id \in DOMAIN pass : Fewer(id)]_pass
Take == pass' = <<>>
Takes == [][Take]_pass
Keep == UNCHANGED pass
Take_one(id) == pass' = [pass EXCEPT ![id].rides = 0]
====
