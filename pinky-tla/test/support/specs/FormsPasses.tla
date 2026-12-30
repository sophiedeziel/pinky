---- MODULE FormsPasses ----
EXTENDS Integers
CONSTANT SailingIds
VARIABLE pass
\* Values has this name too, for nothing at all.
quiet == <<pass>>
UseRides_after(before, pass_id, rides) == [before EXCEPT ![pass_id].rides_left = @ - rides]
====
