---- MODULE FormsPasses ----
EXTENDS Integers
CONSTANT SailingIds
VARIABLE pass
UseRides_after(before, pass_id, rides) == [before EXCEPT ![pass_id].rides_left = @ - rides]
====
