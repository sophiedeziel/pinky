---- MODULE RidesRequirements ----
EXTENDS Integers, Pinky
CONSTANT UseRides_rides
VARIABLE pass
Given == UseRides_rides
Needed ==
  /\ TRUE
  /\ NotFollowed("needs.rb:2", TRUE)
Few == \A id \in DOMAIN pass : pass[id].rides <= 3
Fewer(id) == pass'[id].rides <= pass[id].rides
Falls == [][\A id \in DOMAIN pass : Fewer(id)]_pass
Take == pass' = <<>>
Keep == UNCHANGED pass
Take_one(id) == pass' = [pass EXCEPT ![id].rides = 0]
====
