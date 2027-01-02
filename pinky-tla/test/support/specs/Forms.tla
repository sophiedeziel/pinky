---- MODULE Forms ----
\* Every form of RFC 0016, "The part of TLA+ that Pinky reads", each in a definition of its own.
EXTENDS Integers, Sequences, TLC, Pinky
CONSTANTS SailingIds, Board_passengers
VARIABLES sailing, passes_pass
ASSUME Board_passengers \subseteq Int
ASSUME Apart == SailingIds \cap {"none"} = {}
Passes == INSTANCE FormsPasses WITH pass <- passes_pass
INSTANCE FormsRequirements

Arithmetic(a, b) == a + b - (((2 * a) \div 3) % 4)
Negative == -1
Large == 67108864 * 134217728 - 1
Comparisons(a, b) == a = b \/ a # b \/ a < b \/ a > b \/ a <= b \/ a >= b
Logic(a, b) == ~a => (a /\ b)
List(a, b) ==
  /\ a
  /\ \/ b
     \/ TRUE
     \/ FALSE
\* The first comment.
\* The second.
Labels(sailing_id, passengers) ==
  /\ invalid_input:: passengers \in 1..500
  /\ full__2:: passengers <= sailing[sailing_id].capacity
(* A boxed one. *)
Every == \A a, b \in {1, 2}, c \in {} : a = b
Some == \E a \in SailingIds : a \notin DOMAIN sailing
If(a) == IF a THEN 1 ELSE 2
Case(a) == CASE a = 1 -> "one" [] a = 2 -> "two" [] OTHER -> "more"
Case_without_other(a) == CASE a = 1 -> "one"
Case_of_a_text == CASE "$Other" -> 1
Let(a) == LET twice(b) == b + b
              four == twice(2)
          IN twice(four) + a
Sets(s, t) == (s \ t) \cup (s \cap t) \subseteq SUBSET s
Types == [capacity: 1..500, aboard: Nat, name: STRING]
Record == [capacity |-> 2, aboard |-> 0]
Empty == <<>>
Create(id) == sailing @@ (id :> Record)
Function(s) == [id \in s |-> 0]
Functions(s) == [s -> Types]
Except(id) == [sailing EXCEPT ![id].aboard = @ + 1, ![id].capacity = 5]
Step(id) == sailing' = Except(id) /\ UNCHANGED passes_pass
Same == UNCHANGED <<sailing, passes_pass>>
Text(a) == a = "é 🚢 \"q\" \\ \t <&>]]>" /\ Len(a) > 0 /\ Blank(a)
Marked(a) == NotCompared("a list kept in a text", a) /\ NotFollowed("board.rb:12", TRUE)
Totals(s) == Sum([id \in s |-> 1]) + Count(s)
Part(id) == passes_pass' = Passes!UseRides_after(passes_pass, id, 1)
Required == CrewSeat
Within_steps == TLCGet("level") <= 5
vars == <<sailing, passes_pass>>
Fairness == WF_vars(Same) /\ SF_vars(Same)
Spec == Required /\ [][Same]_vars /\ Fairness
Ends == \A id \in SailingIds : <>(id \in DOMAIN sailing)
Leads == \A id \in SailingIds : (id \in DOMAIN sailing) ~> (sailing = <<>>)
Often == []<>(sailing = <<>>)
Settles == <>[](sailing = <<>>)
Stops == <>[][Same]_vars
====
