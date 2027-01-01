---- MODULE Pinky ----
\* What comes with Pinky (RFC 0016, "The part of TLA+ that Pinky reads"). Each word means here what it means in Ruby and in
\* Pinky's prover. pnk spec checks a spec with this module.
EXTENDS Integers, Sequences, FiniteSets

\* The characters that [[:space:]] matches in Ruby (#135), but for two: a vertical tab and a form feed. SANY can't hand those
\* over, so no text of a spec or of its .cfg has them, and neither has a value that TLC makes from those texts.
LOCAL Spaces == {"\t", "\n", "\r", " ", "", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", " ", "　"}

\* Nothing but spaces, the text with nothing at all included.
Blank(text) == \A at \in 1..Len(text) : SubSeq(text, at, at) \in Spaces

RECURSIVE Added(_, _)
LOCAL Added(values, keys) == IF keys = {} THEN 0 ELSE LET key == CHOOSE one \in keys : TRUE IN values[key] + Added(values, keys \ {key})

\* The values of a function added up, such as the amounts of an order's payments.
Sum(values) == Added(values, DOMAIN values)

\* How many elements a set has.
Count(set) == Cardinality(set)

\* The value as it is. Conformance doesn't compare it with the code, and says why.
NotCompared(reason, value) == value

\* The value as it is. A person still has to write what the export couldn't follow there.
NotFollowed(where, value) == value
====
