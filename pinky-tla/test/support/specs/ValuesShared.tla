---- MODULE ValuesShared ----
EXTENDS Integers, ValuesDeepest
VARIABLES sailing, pass
Shared(a) == a + 100
SharedMistake(a) == Shared(a) \div 0
LetOfOne == LET named == 1 IN named
Adds(given) == given + 1
LetOp(n) == LET op(q) == q + n IN op(1)
SharedKeptByLet == LET listed == <<sailing>> IN UNCHANGED listed
SharedKeptByLetAlone == LET alone == <<sailing>> IN UNCHANGED alone
shared_vars == <<sailing>>
shared_pass == <<pass>>
SharedRise(listed, n) == LET named == listed + n IN named
SharedNameAfter(a) == LET named == sailing'[a].name IN named
SharedGiven(given) == given
shared_alias == shared_vars
Afloat(a) == full:: sailing[a].aboard >= 0
Weight(a) == sailing[a].aboard
====
