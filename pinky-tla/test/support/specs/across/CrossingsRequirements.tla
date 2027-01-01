---- MODULE CrossingsRequirements ----
\* What the business needs of the sailings and tickets of AcrossTest: rules about several aggregates. Each case takes the place
\* of the rule before its __, and AcrossTest keeps only the rules that a test asks for.
EXTENDS Integers, Pinky
VARIABLES sailing, ticket
SeatsOf(tickets, id) == Sum([one \in DOMAIN tickets |-> IF tickets[one].sailing_id = id THEN tickets[one].seats ELSE 0])
\* the seats of the tickets of a sailing are those aboard
Tally == \A id \in DOMAIN sailing : SeatsOf(ticket, id) = sailing[id].aboard
\* the tickets of a sailing fit in it
Fits == \A id \in DOMAIN sailing : SeatsOf(ticket, id) <= sailing[id].capacity
\* every ticket names a sailing
Named == \A id \in DOMAIN ticket : ticket[id].sailing_id \in DOMAIN sailing
\* each step sells what it boards
Sold == [][\A id \in DOMAIN sailing : SeatsOf(ticket', id) - SeatsOf(ticket, id) = sailing'[id].aboard - sailing[id].aboard]_<<sailing, ticket>>
\* no sailing is ever full
Roomy == \A id \in DOMAIN sailing : SeatsOf(ticket, id) < sailing[id].capacity \/ ticket = <<>>
Tally__design == \A id \in DOMAIN sailing : NotCompared("the tally is kept by hand", SeatsOf(ticket, id) = sailing[id].aboard)
Sold__moves == [][sailing' /= sailing \/ ticket' /= ticket]_<<sailing, ticket>>
Sold__half == [][\A id \in DOMAIN sailing : SeatsOf(ticket', id) >= SeatsOf(ticket, id)]_<<sailing, ticket>>
====
