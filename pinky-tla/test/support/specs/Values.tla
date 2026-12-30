---- MODULE Values ----
\* What EvaluatorTest evaluates, with Pinky and with TLC: each form of RFC 0016 in a definition of its own.
EXTENDS Integers, Sequences, TLC, Pinky, ValuesShared
CONSTANTS One, Two, Unknown
Other == INSTANCE FormsPasses WITH SailingIds <- {One, Two}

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
Weak == WF_vars(Kept)
Strong == SF_vars(Kept)
Theirs == Other!UseRides_after(pass, 1, 1)
UsesUnknown == Unknown
Deep(a) == SharedMistake(a)
FromTwoLevels(a) == Deepest(a) + 1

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
