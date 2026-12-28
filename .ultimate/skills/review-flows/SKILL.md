---
name: review-flows
description: Use when reviewing Pinky operations, flow parts, answers, IDs, refusal justification, event storage or transaction isolation. Trace one external call through all its parts, replay and commit.
---

# One call, ordered parts, one transaction

Start at the exposed operation or flow, not a private helper. A flow is one step of a run. Its parts run in
order and see earlier appends. An operation exposed only `to: :flows` isn't a separate external step.
Read [RFC 0004](../../../rfc/0004-domain-model.md) and [RFC 0006](../../../rfc/0006-the-store.md).

## Draw the call

For each part, write down `input name and source | kind and id | state read | answer or refusal | events`.
Follow renames in `flow_declaration.rb` and execution in [FlowRun](../../../pinky-core/lib/pinky/internal/flow_run.rb).

1. Trace each value back to the caller, an earlier read, a created id or a named answer from an event.
   Add an answer with the same name as a caller input. Did it silently replace the input or change which
   arguments the flow requires? A read can affect a write without changing any state itself.
2. Test input order. A bad caller-supplied quantity fails at entry. If a closed quote refuses before
   answering, its stored zero rate cannot cause an earlier input failure. With an open quote, the part
   consuming that zero must check it against its own limits.
3. Try two distinct ids, one id under two names, a missing id and the same raw key in two kinds (#38).
   A wrong-kind target must never change the other record. With aliases, compare every name's before and
   after against the original and final stream, not one part's intermediate state
   ([#146](https://github.com/sophiedeziel/pinky/issues/146)).
4. Reverse the collision: **one name, two ids** ([#164](https://github.com/sophiedeziel/pinky/issues/164)).
   Create A. In a flow, create B, save its id in another record, then let a read return A's id under the
   name used for B's id. Use the saved id to break a rule only on B. Rename only the late answer and
   repeat. If the contract forbids the clash, require an explicit rejection. Otherwise search and replay
   must follow the id the creating part made, not the last answer under that name. Compare with production
   even when both searches reach the same number of states.

## Which object supplies the value?

- Give a record and an input different `author_id` values. With `reads` or `changes`, a guard written
  with `|input|` receives the **record**. [That can type-check](https://github.com/sophiedeziel/pinky/issues/31#issuecomment-8164234286).
  Use `|record, input|` and vary only the caller's id. Does the guard notice the mismatch?
- Hide another module's `Account` but give the flow's own `Follow` an `account` reader. `after.account`
  must fail; `after.follow.account` must still work. Check the receiver, not just the method name
  ([#64](https://github.com/sophiedeziel/pinky/issues/64)).

## Stop at each boundary

Start with a successful checkout. Confirm the parts join the same transaction rather than opening their
own. Reserve an order number, then refuse the order. The next successful checkout must still get that
number (#9). This is a domain counter, **not** a promise of gapless store ids.
Repeat with a violation and an exception, at the first, middle and last parts. Reload every affected stream
from outside the transaction. Nothing should persist on failure or leak to the next search branch.

Check each part's invariants and postconditions **before** the next part. Make an early part break its rule
and a later one refuse: the violation must still surface. Check flow postconditions only after all parts
succeed. Compare production, bounded search and replay on this same trace.

## Is a refusal too strict?

In a scratch transaction, replay the same prefix and input. Bypass the refusing part's written guards as the
checker does, not the machine, input checks or guards on later parts. Follow the rest of the flow.

- If a part or flow rule actually breaks with the refusal code, it justifies the refusal. A matching label
  on a rule that still holds isn't evidence. Check all broken rules, not just the first.
- In [#78](https://github.com/sophiedeziel/pinky/pull/78#pullrequestreview-6503002633), bypassing the parent
  guard still led to an author-id refusal. That's not a successful call the guard wrongly prevented.
- Give the author a valid id and remove the matching rule. A now successful, harmless call should reveal
  `:unjustified_refusal`. A standalone read isn't judged this way, but a read **part** can protect the flow.
  Try the cases in [search_reads_test.rb](../../../pinky-core/test/search_reads_test.rb).

## Could two valid calls make an invalid history?

Let A and B both try to take the last place. Include a case where the record read to decide is not the
record written. Compare with both possible serial orders. Serial execution is fine; if a stale decision
loses a conflict, it must be made again on fresh state, not appended or turned into a domain refusal.
Repeated conflicts must end visibly, not wait forever. Use the [shared store tests](../../../pinky-core/test/support/store_promises.rb).

Report the call, first differing part, observed answer and persisted history. Block a wrong outcome,
not a different choice of locking strategy that preserves the same promises.
