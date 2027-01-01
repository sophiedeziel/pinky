---- MODULE Crossings ----
\* What AcrossTest reads: the export of the app there, its requirements, and then each case.
EXTENDS Integers, TLC, Pinky
CONSTANTS
  SailingIds,
  SailingIds_elsewhere,
  TicketIds,
  TicketIds_elsewhere,
  OtherKinds,
  Schedule_capacity,
  Sell_seats
ASSUME SailingIds \cap (SailingIds_elsewhere \cup TicketIds \cup TicketIds_elsewhere \cup OtherKinds) = {}
ASSUME SailingIds_elsewhere \cap (TicketIds \cup TicketIds_elsewhere \cup OtherKinds) = {}
ASSUME TicketIds \cap (TicketIds_elsewhere \cup OtherKinds) = {}
ASSUME TicketIds_elsewhere \cap OtherKinds = {}
ASSUME Schedule_capacity \subseteq Int
ASSUME Sell_seats \subseteq Int
VARIABLES sailing, ticket

AnyId == SailingIds \cup SailingIds_elsewhere \cup TicketIds \cup TicketIds_elsewhere \cup OtherKinds
SailingIds_given == DOMAIN sailing \cup SailingIds_elsewhere
TicketIds_given == DOMAIN ticket \cup TicketIds_elsewhere
AnyId_given == SailingIds_given \cup TicketIds_given \cup OtherKinds

Needs == INSTANCE CrossingsRequirements

Init ==
  /\ sailing = <<>>
  /\ ticket = <<>>

Sailing == [capacity: 1..9, aboard: Nat]

Ticket == [sailing_id: AnyId, seats: 0..2]

Board_allowed(before, sailing_id, passengers) ==
  /\ not_found:: sailing_id \in DOMAIN before
  \* there is room
  /\ full:: before[sailing_id].capacity - before[sailing_id].aboard >= passengers

Board_after(before, sailing_id, passengers) ==
  [before EXCEPT ![sailing_id].aboard = before[sailing_id].aboard + passengers]

Issue_allowed(before, ticket_id, sailing_id, seats) == TRUE

Issue_after(before, ticket_id, sailing_id, seats) ==
  before @@ (ticket_id :> [sailing_id |-> sailing_id, seats |-> seats])

Land_allowed(before, sailing_id, passengers) ==
  /\ invalid_input:: sailing_id \in SailingIds \cup SailingIds_elsewhere
  /\ invalid_input__2:: passengers \in 0..2
  /\ not_found:: sailing_id \in DOMAIN before
  \* they are aboard
  /\ not_aboard:: before[sailing_id].aboard >= passengers

Land_after(before, sailing_id, passengers) ==
  [before EXCEPT ![sailing_id].aboard = before[sailing_id].aboard - passengers]

SeeTicket_allowed(before, ticket_id) == /\ not_found:: ticket_id \in DOMAIN before

SeeTicket_sailing_id(before, ticket_id) == before[ticket_id].sailing_id

SeeTicket_seats(before, ticket_id) == before[ticket_id].seats

Tear_allowed(before, ticket_id) == /\ not_found:: ticket_id \in DOMAIN before

Tear_after(before, ticket_id) == [before EXCEPT ![ticket_id].seats = 0]

Schedule(sailing_id, capacity) ==
  /\ invalid_input:: capacity \in 1..9
  /\ sailing' = sailing @@ (sailing_id :> [capacity |-> capacity, aboard |-> 0])
  /\ UNCHANGED ticket

Refund(ticket_id) ==
  LET sailing_id == SeeTicket_sailing_id(ticket, ticket_id)
      seats == SeeTicket_seats(ticket, ticket_id)
      sailing_1 == Land_after(sailing, sailing_id, seats)
      ticket_1 == Tear_after(ticket, ticket_id)
  IN /\ SeeTicket_allowed(ticket, ticket_id)
     /\ Land_allowed(sailing, sailing_id, seats)
     /\ Tear_allowed(ticket, ticket_id)
     /\ sailing' = sailing_1
     /\ ticket' = ticket_1

Sell(ticket_id, sailing_id, seats) ==
  LET sailing_1 == Board_after(sailing, sailing_id, seats)
      ticket_1 == Issue_after(ticket, ticket_id, sailing_id, seats)
  IN /\ invalid_input:: seats \in 1..2
     /\ Board_allowed(sailing, sailing_id, seats)
     /\ Issue_allowed(ticket, ticket_id, sailing_id, seats)
     /\ sailing' = sailing_1
     /\ ticket' = ticket_1

Sell_ensures(sailing_before, sailing_after, ticket_before, ticket_after, sailing_id, ticket_id, seats) ==
  \* the seats are aboard
  /\ sailing_after[sailing_id].aboard = sailing_before[sailing_id].aboard + seats

Operations ==
  \/ \E sailing_id \in SailingIds \ DOMAIN sailing, capacity \in Schedule_capacity : Schedule(sailing_id, capacity)
  \/ \E ticket_id \in TicketIds_given : Refund(ticket_id)
  \/ \E ticket_id \in TicketIds \ DOMAIN ticket,
        sailing_id \in SailingIds_given,
        seats \in Sell_seats :
       Sell(ticket_id, sailing_id, seats)

Environment == FALSE

Next == Operations \/ Environment

Within_steps == TLCGet("level") <= 5

Fields ==
  /\ \A sailing_id \in DOMAIN sailing : sailing[sailing_id] \in Sailing
  /\ \A ticket_id \in DOMAIN ticket : ticket[ticket_id] \in Ticket

\* nobody stands
Sailing_1 == \A sailing_id \in DOMAIN sailing : sailing[sailing_id].capacity >= sailing[sailing_id].aboard

\* AcrossTest puts one of these in the place of the definition before its __.
Cases == TRUE
Sell_ensures__wrong(sailing_before, sailing_after, ticket_before, ticket_after, sailing_id, ticket_id, seats) ==
  /\ sailing_after[sailing_id].aboard = sailing_before[sailing_id].aboard + seats
  /\ ticket_after[ticket_id].seats = 1
Sell_ensures__unknown(sailing_before, sailing_after, ticket_before, ticket_after, sailing_id, ticket_id, seats, price) ==
  /\ sailing_after[sailing_id].aboard = sailing_before[sailing_id].aboard + seats + price
\* The id of the sailing is what SeeTicket answers, and not an input of Refund.
Refund_ensures__answered(sailing_before, sailing_after, ticket_before, ticket_after, sailing_id, ticket_id) ==
  /\ sailing_after[sailing_id].aboard = sailing_before[sailing_id].aboard - ticket_before[ticket_id].seats
====
