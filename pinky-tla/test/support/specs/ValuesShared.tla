---- MODULE ValuesShared ----
EXTENDS Integers
Shared(a) == a + 100
SharedMistake(a) == Shared(a) \div 0
====
