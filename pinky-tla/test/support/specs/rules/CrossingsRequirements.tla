---- MODULE CrossingsRequirements ----
\* What the business needs of the sailings of RulesTest. Spare is something else in Crossings.
EXTENDS Integers
CONSTANT Schedule_capacity
VARIABLES sailing, passes_pass
Spare(record) == record.capacity - 9
Needed_room == \A id \in DOMAIN sailing : Spare(sailing[id]) > 0
Needed_more == \A id \in DOMAIN sailing : Spare(sailing[id]) > 1
Longer(id) == sailing'[id].capacity - 9 = Spare(sailing[id])
Needed_step == [][\A id \in DOMAIN sailing : Longer(id)]_sailing
Needed_step_wrong == [][\A id \in DOMAIN sailing : sailing'[id].aboard - 9 < Spare(sailing[id])]_sailing
Needed_run == <>(sailing /= <<>>)
====
