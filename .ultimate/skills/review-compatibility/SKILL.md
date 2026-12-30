---
name: review-compatibility
description: Use when reviewing a Pinky RFC, public API or DSL change, stored format, type coverage, contract diff, guarantee ratchet, migration or release. Compare the old caller's promises against the proposed version.
---

# What would an unchanged app lose?

Identify the existing caller and its smallest working example. Read the [public surface](../../../rfc/0008-public-surface.md)
and the accepted RFC that owns the decision. Keep three questions separate: does a call still work, is the
same guarantee still earned, and is any loss visible and authorised?

## Freeze what judges the change

Use the **base revision's** example apps, test domains and `pinky.yml` twice. Change only the library, from
the base to the proposed version. Compare contracts where available and run the actual calls too. A change
in retry behaviour or a stricter guard with the same sentence may leave the contract text unchanged.

In a throwaway comparison, lower a rule from `proved` to `searched` and edit the example to accept it.
The old example must still expose the loss. A library change can't edit its existing examples to pass
([#36](https://github.com/sophiedeziel/pinky/pull/36#issuecomment-8046051029)). Use client reports to find
cases, not client repositories as a [condition of Pinky's build](../../../rfc/0009-no-cross-app-gate.md).

## Make one real call on both sides

A comparison verdict is right only if a real call agrees with it. For each verdict the PR adds, make the edit,
call the flow before and after, and compare the code it refuses with. Try two parts swapped, **both** limits
changed in the same edit, a code that appears twice, and a part that isn't exposed. A call that answers
differently under `compatible` or `shown` blocks (#217, #260, #320). Under `not judged`, it blocks only where an RFC
says breaking: some changes are left to a person on purpose. For a rule in an RFC,
grep it for "never", "no", "every" and build one case against each (#266), and find the other RFC line that
decides the same case: two answers block (#197).

## Compare by meaning

| Surface | Try this |
|---|---|
| Names and inputs (#12) | Prefer an established term. Does one word now mean both an atomic step and a flow part? Trace the reserved `pinky` input through direct calls, generated names and flow renames. |
| Existing callers (#38) | Try an input at yesterday's limit, a new guard under an old code, and two failing guards in both orders. Making an untyped id field accept only one kind narrows the contract; offering a new opt-in type need not. |
| Answers and history | Replay an old caller through a flow after adding an answer. Does a later part now use it instead of the caller's value? Read old events after migration and compare both the folded values and their invariants. |
| Types (#63) | Compare `bundle exec rake types` and [what it counts](../../../tasks/types.rb) on both versions. For each new `untyped`, assertion or ignored error, try a narrower signature. Ask why each remaining escape is needed, not for a magic total. |

## Could the comparison hide a weaker rule?

- Match each rule to its declaration. Try the same sentence on two owners, a change to a constant the
  rule reads, and a module without a spec. A removed rule, unknown level or unreadable baseline must
  not turn into "no change".
- Compare actual levels, completed search depth and inputs tried, not just configured bounds or a
  "done" label. With field limits only, widening `1..10` to `1..20` loses the still-legal sample `10`.
  The input is looser but the [search is weaker](../../../rfc/0017-search-limit-values.md).
- `accept:` with a reason is a floor. With `:searched` accepted, report `proved` if earned and fail
  below `searched`. It doesn't erase a violation or authorise future regressions. If a design allows a
  one-use lowering or retirement, try it on the other owner and again on a later change. Both must fail.

## What must the migration leave alone?

Run the documented recipe in a disposable repository. For [RFC 0015](../../../rfc/0015-use-the-established-names.md),
put a simple `offers` line with a trailing comment in a tracked path containing a space. Add a continued
declaration, a same-name backup, an unrelated backup and an untracked Ruby file. Save their bytes first.
Only the intended declaration should change, keeping the comment. Compare the other files byte for byte,
not just `git diff` ([#148](https://github.com/sophiedeziel/pinky/issues/148)).

From a clean tree containing the result, run it again: nothing should change. Try the recipe with a dirty
tracked file and outside Git. It must stop before editing in either case.

## Decide what needs holding

For a new public decision, require the [RFC process](../../../rfc/0001-how-rfcs-work.md). Don't treat
an open dependency as accepted. If the foundation is undecided, name what it must leave possible rather
than settling an entire later feature (#4, #5). A fix restoring documented behaviour isn't a new promise.

Report the old and new observable results, affected callers, the accepted authority for any break and
the migration. A framework weakening is breaking. Check the changelog, upgrade instructions and, for
removals, at least two minor releases after deprecation, not two patches. Separate a release condition
from a blocker for the current PR. A wording change alone isn't a contract break.
