---- MODULE FaresOther ----
EXTENDS Integers
VARIABLES pass
Next == pass' = pass
If_so(p, q) == p => q
Both(p, q) == p /\ q
====
