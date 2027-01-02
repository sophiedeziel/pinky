---- MODULE Values ----
\* What EvaluatorTest evaluates, with Pinky and with TLC: each form of RFC 0016 in a definition of its own.
EXTENDS Integers, Sequences, TLC, Pinky, ValuesShared
CONSTANTS One, Two, Unknown
Other == INSTANCE FormsPasses WITH SailingIds <- {One, Two}
Moved == INSTANCE ValuesShared WITH sailing <- [id \in DOMAIN sailing |-> [aboard |-> -1]]
Between == INSTANCE ValuesBetween

Plus(a, b) == a + b
Minus(a, b) == a - b
Times(a, b) == a * b
Div(a, b) == a \div b
Mod(a, b) == a % b
Negative(a) == -a
Less(a, b) == a < b
More(a, b) == a > b
AtMost(a, b) == a <= b
AtLeast(a, b) == a >= b
Same(a, b) == a = b
Differs(a, b) == a /= b

And(a, b) == a /\ b
Or(a, b) == a \/ b
Implies(a, b) == a => b
Not(a) == ~a
If(a, b, c) == IF a THEN b ELSE c
Case(a, b) == CASE a = 1 -> "one" [] b = 1 -> "two" [] OTHER -> "more"
NoOther(a) == CASE a = 1 -> "one" [] a = 2 -> "two"
Let(a) == LET twice(b) == b + b
              four == twice(2)
              shadow(c) == c + a + four
          IN twice(four) + shadow(1)
Nested(a) == Plus(Times(a, a), Shared(a))

In(a, s) == a \in s
NotIn(a, s) == a \notin s
InRange(a, b, c) == a \in b..c
Range(a, b) == a..b
Union(s, t) == s \cup t
Both(s, t) == s \cap t
Without(s, t) == s \ t
Within(s, t) == s \subseteq t
Subsets(s) == SUBSET s
InSubsets(a, s) == a \in SUBSET s
InInt(a) == a \in Int
InNat(a) == a \in Nat
InText(a) == a \in STRING
FromTwo(a) == a \in Nat \ (0..1)
Members(a, b) == {a, b, a}
UnionWithin(s, t) == {} \subseteq (s \cup t)
UnionInSubsets(s, t) == {} \in SUBSET (s \cup t)
UnionInFunctions(s, t) == <<>> \in [{} -> s \cup t]
UnionBoth(s, t) == {} \cap (s \cup t) = {}
UnionWithout(s, t) == {} \ (s \cup t) = {}
UnionMember(s, t) == (s \cup t) \in {}
UnionField(s, t) == [a |-> 1] \in [b: s \cup t]
UnionEndless(t) == {} \subseteq (Nat \cup t)
UnionOfRange(a, b, t) == {} \subseteq ((a..b) \cup t)
Every(s, a) == \A x \in s : x > a
Some(s, a) == \E x \in s : x > a
EachTrue(s) == \A x \in s : x
Pairs(s) == \E x, y \in s : x + y = 5
Quotients(s) == \E x \in s : 6 \div x = 6
Endless(a) == \E x \in Nat : x = a

Record(a, b) == [capacity |-> a, aboard |-> b]
Records(a) == a \in [capacity: 1..3, aboard: Nat]
Capacity(r) == r.capacity
Empty == <<>>
Maps(a, b) == a :> b
Over(f, g) == f @@ g
Apply(f, a) == f[a]
Domain(f) == DOMAIN f
Function(s, a) == [x \in s |-> x + a]
Functions(a) == a \in [{1, 2} -> Nat]
AllFunctions == [{1, 2} -> {3, 4}]
AllRecords == [a: {1, 2}, b: {"x"}]
Boards(f, a) == [f EXCEPT ![a].aboard = @ + 1, ![a].capacity = 9]
Twice(f, a) == [f EXCEPT ![a] = @ + 1, ![a] = @ * 5]
NestedAt(f, a) == [f EXCEPT ![a] = [@ EXCEPT !.aboard = @ + 1]]
AtInLet(f, a) == [f EXCEPT ![a] = LET more == @ + 1 IN more * @]
AtInQuantifier(f, a) == [f EXCEPT ![a] = IF \E x \in {1, 2} : x = @ THEN 7 ELSE 8]
AtInFunction(f, a) == [f EXCEPT ![a] = [x \in {1} |-> @ + x][1]]
AtInPath(f, g, a) == [f EXCEPT ![a] = [g EXCEPT ![@] = 9][@]]
Fields(r, a) == [r EXCEPT !.aboard = a]
Misspelled(r, a) == [r EXCEPT !.abord = a]
Length(a) == Len(a)

Guarded(a, b) == IF b > 0 THEN a \div b ELSE 0
Skipped(a, b) == FALSE /\ a \div b = 1
Unasked(a, b) == LET never == a \div b IN 7
UnaskedToo(a, b) == Shared(1) + If(TRUE, 1, a \div b)

Step(a) ==
  /\ full:: sailing[a].aboard < sailing[a].capacity
  /\ sailing' = [sailing EXCEPT ![a].aboard = @ + 1]
  /\ UNCHANGED pass
vars == <<sailing, pass>>
Kept == UNCHANGED vars
KeptPass == UNCHANGED <<pass>>

Bare(a) == Blank(a)
Total(s) == Sum([x \in s |-> x * 2])
TotalOf(f) == Sum(f)
Counted(s) == Count(s)
Compared(a) == NotCompared("a list kept in a text", a)
Followed(a) == NotFollowed("board.rb:12", a)
Level == TLCGet("level") <= 5
Always == [][Kept]_vars
Ends == <>(pass = 0)
Leads == (pass = 1) ~> (pass = 0)
Often == []<>(pass = 0)
Settles == <>[](pass = 0)
Weak == WF_vars(Kept)
Strong == SF_vars(Kept)
Theirs == Other!UseRides_after(pass, 1, 1)
UsesUnknown == Unknown
Deep(a) == SharedMistake(a)
FromTwoLevels(a) == Deepest(a) + 1

\* Actions, for EvaluatorWithUnknownsTest: the right ones first, and then each mistake.
Board(a, n) ==
  /\ invalid_input:: n \in 1..20
  /\ not_found:: a \in DOMAIN sailing
  /\ not_boarding:: sailing[a].status = "boarding"
  /\ full:: sailing[a].aboard + n <= sailing[a].capacity
  /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n]
  /\ UNCHANGED pass
Rename(a, name) ==
  /\ not_found:: a \in DOMAIN sailing
  /\ blank:: ~Blank(name)
  /\ same_name:: name /= sailing[a].name
  /\ sailing' = [sailing EXCEPT ![a].name = name]
  /\ UNCHANGED pass
Sail(a, capacity, name, captain) ==
  /\ invalid_input:: capacity \in 1..500
  /\ blank:: ~Blank(name)
  /\ sailing' = sailing @@ (a :> [aboard |-> 0, capacity |-> capacity, name |-> name, captain |-> captain, status |-> "boarding"])
  /\ UNCHANGED pass
Board_one_more(a, n) ==
  /\ invalid_input:: n \in 1..21
  /\ not_found:: a \in DOMAIN sailing
  /\ not_boarding:: sailing[a].status = "boarding"
  /\ full:: sailing[a].aboard + n <= sailing[a].capacity
  /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n]
  /\ UNCHANGED pass
Board_full_first(a, n) ==
  /\ invalid_input:: n \in 1..20
  /\ not_found:: a \in DOMAIN sailing
  /\ full:: sailing[a].aboard + n <= sailing[a].capacity
  /\ not_boarding:: sailing[a].status = "boarding"
  /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n]
  /\ UNCHANGED pass
Board_never_missing(a, n) ==
  /\ invalid_input:: n \in 1..20
  /\ not_boarding:: sailing[a].status = "boarding"
  /\ full:: sailing[a].aboard + n <= sailing[a].capacity
  /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n]
  /\ UNCHANGED pass
\* These take the conditions of Board, and say what happens after them.
Board_wrong_at_ten(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + (IF n = 10 THEN 9 ELSE n)] /\ UNCHANGED pass
Board_wrong_where_no_run_gets(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + (IF sailing[a].capacity = 777 THEN 0 ELSE n)] /\ UNCHANGED pass
Board_wrong_against_a_rule(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + (IF @ > sailing[a].capacity THEN 0 ELSE n)] /\ UNCHANGED pass
Board_every(a, n) == sailing' = [x \in DOMAIN sailing |-> [sailing[x] EXCEPT !.aboard = @ + n]] /\ UNCHANGED pass
Board_another_too(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n, ![Two].aboard = 0] /\ UNCHANGED pass
Board_one_that_may_be_there(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n, ![One].aboard = 0] /\ UNCHANGED pass
Board_and_a_pass(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ pass' = [pass EXCEPT ![Two].rides = @ - 1]
Board_without_a_word_on_the_boats(a, n) == UNCHANGED pass
Board_and_no_word_of_the_others(a, n) == sailing'[a] = [sailing[a] EXCEPT !.aboard = @ + n] /\ sailing'[Two] = sailing[Two] /\ UNCHANGED pass
Board_and_the_pass_or_three(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ (UNCHANGED pass \/ pass[Two].rides = 3)
Board_and_three_or_the_pass(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ (pass[Two].rides = 3 \/ UNCHANGED pass)
Board_and_the_pass_if_not_three(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ (IF pass[Two].rides = 3 THEN TRUE ELSE UNCHANGED pass)
Board_and_the_pass_or_one_unknown(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ (UNCHANGED pass \/ pass[One].rides = 3)
Board_and_one_unknown_or_the_pass(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ (pass[One].rides = 3 \/ UNCHANGED pass)
Board_and_the_pass(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
\* These are wrong only for a boat that the spec names.
Board_wrong_for_two(a, n) == sailing' = [sailing EXCEPT ![a].aboard = IF a = Two THEN 0 ELSE @ + n] /\ UNCHANGED pass
Board_wrong_for_one(a, n) == sailing' = [sailing EXCEPT ![a].aboard = IF a = One THEN 0 ELSE @ + n] /\ UNCHANGED pass
Board_and_the_pass_but_for_named(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ (UNCHANGED pass \/ a \in {One, Two})
Board_right_for_two(a, n) == sailing' = [sailing EXCEPT ![a].aboard = IF a = Two THEN n + @ ELSE @ + n] /\ UNCHANGED pass
Board_not_two(a, n) ==
  /\ invalid_input:: n \in 1..20
  /\ not_found:: a \in DOMAIN sailing /\ a /= Two
  /\ not_boarding:: sailing[a].status = "boarding"
  /\ full:: sailing[a].aboard + n <= sailing[a].capacity
  /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n]
  /\ UNCHANGED pass
Sail_wrong_for_two(a, capacity, name, captain) ==
  /\ invalid_input:: capacity \in 1..500
  /\ blank:: ~Blank(name)
  /\ sailing' = sailing @@ (a :> [aboard |-> IF a = Two THEN 1 ELSE 0, capacity |-> capacity, name |-> name, captain |-> captain, status |-> "boarding"])
  /\ UNCHANGED pass
\* These leave one field free.
Board_any_name(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n, ![a].name = sailing'[a].name] /\ UNCHANGED pass
Name_after(a) == sailing'[a].name
Board_any_name_by_another_name(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n, ![a].name = Name_after(a)] /\ UNCHANGED pass
Sail_any_captain(a, capacity, name, captain) ==
  /\ invalid_input:: capacity \in 1..500
  /\ blank:: ~Blank(name)
  /\ sailing' = sailing @@ (a :> [aboard |-> 0, capacity |-> capacity, name |-> name, captain |-> sailing'[a].captain, status |-> "boarding"])
  /\ UNCHANGED pass
Sail_any_status(a, capacity, name, captain) ==
  /\ invalid_input:: capacity \in 1..500
  /\ blank:: ~Blank(name)
  /\ sailing' = sailing @@ (a :> [aboard |-> 0, capacity |-> capacity, name |-> name, captain |-> captain, status |-> sailing'[a].status])
  /\ UNCHANGED pass
Sail_at_least(a, capacity, name, captain) ==
  /\ invalid_input:: capacity \in 1..500
  /\ blank:: ~Blank(name)
  /\ sailing' = sailing @@ (a :> [aboard |-> sailing'[a].aboard, capacity |-> capacity, name |-> name, captain |-> captain, status |-> "boarding"])
  /\ sailing'[a].aboard >= 0
  /\ UNCHANGED pass
Sail_at_most(a, capacity, name, captain) ==
  /\ invalid_input:: capacity \in 1..500
  /\ blank:: ~Blank(name)
  /\ sailing' = sailing @@ (a :> [aboard |-> sailing'[a].aboard, capacity |-> capacity, name |-> name, captain |-> captain, status |-> "boarding"])
  /\ sailing'[a].aboard <= 0
  /\ UNCHANGED pass
Board_any_captain_beside(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n, ![Two].captain = IF a = Two THEN @ ELSE sailing'[Two].captain] /\ UNCHANGED pass
Board_any_capacity_beside(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n, ![Two].capacity = sailing'[Two].capacity] /\ UNCHANGED pass
\* Another module has each of these names too, for something else.
quiet == <<>>
Board_quiet(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED quiet
Board_quiet_there(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED shared_pass
Board_rises_there(a, n) == sailing' = [sailing EXCEPT ![a].aboard = SharedRise(@, n)] /\ UNCHANGED pass
Board_any_name_by_a_let(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n, ![a].name = SharedNameAfter(a)] /\ UNCHANGED pass
Board_any_name_by_a_parameter(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n, ![a].name = SharedGiven(sailing'[a].name)] /\ UNCHANGED pass
\* The code never does the second one. RFC 0016 asks only that the state after is one that the spec allows.
Sail_or_one_more(a, capacity, name, captain) ==
  /\ invalid_input:: capacity \in 1..500
  /\ blank:: ~Blank(name)
  /\ (sailing' = sailing @@ (a :> [aboard |-> 0, capacity |-> capacity, name |-> name, captain |-> captain, status |-> "boarding"]) \/ sailing' = sailing @@ (a :> [aboard |-> 1, capacity |-> capacity, name |-> name, captain |-> captain, status |-> "boarding"]))
  /\ UNCHANGED pass
Board_over(a, n) == sailing' = (a :> [sailing[a] EXCEPT !.aboard = @ + n]) @@ sailing /\ UNCHANGED pass
Board_over_another_too(a, n) == sailing' = (a :> [sailing[a] EXCEPT !.aboard = @ + n]) @@ (Two :> [sailing[Two] EXCEPT !.aboard = 0]) @@ sailing /\ UNCHANGED pass
Board_and_no_word_of_the_pass(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n]
Sail_with_one(a, capacity, name, captain) ==
  /\ invalid_input:: capacity \in 1..500
  /\ blank:: ~Blank(name)
  /\ sailing' = sailing @@ (a :> [aboard |-> 1, capacity |-> capacity, name |-> name, captain |-> captain, status |-> "boarding"])
  /\ UNCHANGED pass
Rename_to_blank(a, name) ==
  /\ not_found:: a \in DOMAIN sailing
  /\ same_name:: name /= sailing[a].name
  /\ sailing' = [sailing EXCEPT ![a].name = name]
  /\ UNCHANGED pass

\* What the form of an action says, for ActionTest.
Most_people == 100
Board_other(a, n) == Other!Fits(n) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Board_other_few(a, n) == Other!Fits_few(n) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Board_other_value(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n + Other!Few_people] /\ UNCHANGED pass
Board_afloat(a, n) == Afloat(a) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Board_moved(a, n) == Moved!Afloat(a) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Afloat_moved(a) == Moved!Afloat(a)
Board_moved_through(a, n) == Afloat_moved(a) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Board_moved_there(a, n) == Between!Moved!Afloat(a) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Board_moved_value(a, n) == sailing' = [sailing EXCEPT ![a].aboard = Moved!Weight(a) + n] /\ UNCHANGED pass
Board_moved_let(a, n) == (LET low == Moved!Weight(a) IN full:: low >= 0) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Heavy(m) == full:: m >= 0
Board_moved_given(a, n) == Heavy(Moved!Weight(a)) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Board_two_calls(a, n) == Board(a, 1) \/ Board(a, 2)
Board_twice(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n + 1] /\ UNCHANGED pass
Board_twice_the_same(a, n) == sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ sailing' = [sailing EXCEPT ![a].aboard = n + @] /\ UNCHANGED pass
Board_label_after(a, n) == (full:: sailing'[a].aboard <= 5) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Board_if_one_way(a, n) == (IF n = 1 THEN sailing' = [sailing EXCEPT ![a].aboard = @ + n] ELSE TRUE) /\ UNCHANGED pass
Board_or_one_way(a, n) == (sailing' = [sailing EXCEPT ![a].aboard = @ + n] \/ n = 1) /\ UNCHANGED pass
Board_if(a, n) == (IF n = 1 THEN sailing' = [sailing EXCEPT ![a].aboard = @ + 1] ELSE sailing' = [sailing EXCEPT ![a].aboard = @ + n]) /\ UNCHANGED pass
Board_ways(a, n) == ((n = 1 /\ sailing' = [sailing EXCEPT ![a].aboard = @ + 1]) \/ (n /= 1 /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n])) /\ UNCHANGED pass
Board_ways_crossed(a, n) == ((n = 1 /\ sailing' = [sailing EXCEPT ![a].aboard = @ + 2]) \/ (n = 2 /\ sailing' = [sailing EXCEPT ![a].aboard = @ + 1]) \/ (n > 2 /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n])) /\ UNCHANGED pass
Board_without_a_label(a, n) == n /= 7 /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Board_label_on_one_way(a, n) == (((small:: n = 1) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + 1]) \/ sailing' = [sailing EXCEPT ![a].aboard = @ + n]) /\ UNCHANGED pass
Board_in_a_set(a, n) == sailing' \in {[sailing EXCEPT ![a].aboard = @ + n]} /\ UNCHANGED pass
Board_pair(a, n) == sailing' = [sailing EXCEPT ![a].aboard = sailing'[a].aboard, ![a].capacity = sailing'[a].capacity] /\ sailing'[a].aboard - sailing'[a].capacity = sailing[a].aboard + n - sailing[a].capacity /\ UNCHANGED pass
Board_in_a_let(a, n) == LET more == n + 0 IN sailing' = [sailing EXCEPT ![a].aboard = @ + more] /\ UNCHANGED <<pass>>
\* The export writes these where the prover can't follow the code.
Any_name == NotFollowed("app/boats.rb:12", STRING)
Board_unwritten(a, n) == \E any \in Any_name : sailing' = [sailing EXCEPT ![a].aboard = @ + n, ![a].name = any] /\ UNCHANGED pass
Board_unwritten_unasked(a, n) == (full:: (TRUE \/ NotFollowed("app/boats.rb:14", TRUE))) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass
Asked(boats, id) == (not_found:: id \in DOMAIN boats) /\ (not_boarding:: boats[id].status = "boarding")
Board_asked(a, n) == Asked(sailing, a) /\ sailing' = [sailing EXCEPT ![a].aboard = @ + n] /\ UNCHANGED pass

\* Names that ValuesShared uses too, for a LET or a parameter of its own.
listed == <<pass>>
named == 50
given == 60
op(z) == 70
Taken(a) == LetOfOne + Adds(a) + LetOp(a)
KeptByLet == SharedKeptByLet
KeptByLetAlone == SharedKeptByLetAlone
KeptByName == UNCHANGED shared_alias
====
