---- MODULE FormsPasses ----
EXTENDS Integers
CONSTANT SailingIds
VARIABLE pass
\* Values has this name too, for nothing at all.
quiet == <<pass>>
Most_people == 5
Fits(n) == full:: n <= Most_people
Few_people == 5
Fits_few(n) == full:: n <= Few_people
UseRides_after(before, pass_id, rides) == [before EXCEPT ![pass_id].rides_left = @ - rides]
====
