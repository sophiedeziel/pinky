---- MODULE RidesShared ----
EXTENDS Integers, RidesDeepest
Shared(a) == a > 0
\* Rides has an Inner too.
Shared_let == LET Inner == 1 IN Inner = 1
====
