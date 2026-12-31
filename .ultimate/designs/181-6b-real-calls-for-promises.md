# Part 6b of #181: postconditions and rules about a step, compared by real calls

**In short:** when the prover can't follow a postcondition (`Board_ensures`) or a rule about a step, Pinky now makes real calls, as 6a does for an action. Such a row reads "searched", never "done". A call that breaks it leaves the row open, with the run that leads to it.

## When real calls are made

Only when all of these are true:

1. Real calls were given (`Promises.of(…, tries:)`). Without them, every row is the same as on `main`.
2. The proof found nothing wrong: no call breaks it, no code raises, the spec has a value everywhere.
3. Each reason that keeps the row open says that nobody can tell: the prover can't follow the code or the spec ("Pinky can't follow it: …"), or Z3 gives no answer.
4. Nothing else keeps it open. A flow that changes a record in two parts (#182), a rule that can't be read, an operation that no call reaches: these stay open, and no call is made.

Then real calls are made for every operation that the row is about: the one of a postcondition, or each operation that changes the record of a rule about a step. An operation that the proof settled is called too: that is simpler, and only adds calls that agree or show a break.

## What is compared, and from which states

- **The states:** those that a search already reached, as in 6a (`Tries`). Pinky never searches by itself. The same limit of 20,000 calls holds for each operation, picked by RFC 0023's shuffle.
- **The values:** those that the search tries for each field, the field's limits among them. A value past a limit isn't tried here: Pinky refuses it before the code, so it never reaches a postcondition. An id that is in no record isn't tried either, for the same reason.
- **The call:** the same as the proof's walk. Pinky refuses what doesn't fit the input; the status and the guards may refuse; a refused call is not compared. An accepted call gives the record before and after, and the postcondition or the rule is evaluated on them, with the call's values.
- **A rule about a step** is also asked of each reached record, left as it is (before = after), when that part of the proof could not be followed. That isn't counted as a call.

## What a row says

| Row | When |
|---|---|
| done | the proof settles it, as before. No real call is made |
| searched | the proof couldn't follow it, at least one accepted call was compared, and none breaks it. The row says how many calls were tried out of how many, and how far the search went |
| open | a real call breaks it, with an example of the values and the run; the spec has no value for a real call (such as `\div` by 0), with the values; the code raises; Pinky can't evaluate the spec for real values either; or no call that was tried got through |

- A row's level is still the lowest of what it rests on: `rests_on` is the same as the proof's.
- "Checks nothing" (#172) is still worked out from the spec alone. What the real calls met counts, so a premise that a real call made true is not called "never true".
- The counts of several operations (a rule about a step over every operation that changes a record) are added up.

## Odd app code that I tried it on

- **Code that keeps a value between calls** (a counter in a class variable, which makes `decide` wrong from the third call): open, with the values of the call that broke it. The run may not repeat the break by itself, since the counter is outside the run. The row says no more than "this call broke it".
- **A postcondition that reads a global** (a variable of the spec, or a constant): `RuleForm` refuses it before any walk, so the row is open with its reason, and no real call is made. Code that reads a Ruby global in `decide` is code that the prover can't follow, and is compared by real calls.
- **A rule about a step that raises:** a `\div` by 0 or a `CASE` with no arm for a real call leaves the row open, with the values. Code that raises in a real call leaves the row open with "the code raises …".

## Tests

Each new row has its correct twin:

- a postcondition broken by one (#152), in code that the prover can't follow: open, caught by real calls. Its twin is searched;
- a rule about a step broken only past a limit (more than 20 boarded in one call, the input's max): open. Its twin is searched;
- a rule that the prover can't follow (a set), with code that keeps it: searched;
- no reached state: open, "none of the calls tried got through";
- a row that the proof settles stays the same with real calls, and makes none;
- the three kinds of odd code above.

## Not here

- No `pnk` command shows these rows yet (#183).
- Flows, the environment and rules about several aggregates (#182).
