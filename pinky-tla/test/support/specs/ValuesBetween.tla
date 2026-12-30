---- MODULE ValuesBetween ----
EXTENDS Integers
VARIABLES sailing, pass
Moved == INSTANCE ValuesShared WITH sailing <- [id \in DOMAIN sailing |-> [aboard |-> -1]]
====
