---- MODULE FormsRequirements ----
EXTENDS Integers
VARIABLE sailing
CrewSeat == \A id \in DOMAIN sailing : sailing[id].aboard + 1 <= sailing[id].capacity
Final == [][\A id \in DOMAIN sailing : sailing'[id] = sailing[id]]_sailing
====
