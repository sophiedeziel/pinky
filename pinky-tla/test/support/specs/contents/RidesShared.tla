---- MODULE RidesShared ----
EXTENDS Integers, RidesDeepest
CONSTANT Shared_counts
ASSUME Shared_counts \subseteq Int
Counts == Shared_counts
Even(a) == a % 2 = 0
ASSUME Even(2)
Shared(a) == a > 0
\* Rides has an Inner too.
Shared_let == LET Inner == 1 IN Inner = 1
====
