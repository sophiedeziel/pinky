# RFC 0017: An app can search a field's limits only

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#141
- **Amends:** RFC 0012 (a fourth thing to set in `pinky.yml`, and which values the search tries)
- **History:** draft 2026-12-28 · discussion 2026-12-28 · accepted 2026-12-28 (merged as PR #141) ·
  amended 2026-12-29 by RFC 0023 (the values tried in a call that is tried in part)

## Summary

An app may set `values: field_limits` in `pinky.yml`. The search then gives each integer field that has a `min:` and a
`max:` those two numbers only. It tries fewer values, so it can go more steps. It is a weakening, the app states it in a
reviewed file, and every "searched" level says it. The default doesn't change.

## Motivation

A search of a shop with payments, all four of its modules linked by flows, stops at the default 200,000 states before
any run pays. Its bugs worth finding are deep, such as a refund after a payment. With RFC 0012 an app can raise
`states:` or lower `steps:`, and neither is enough (#133):

| Values | Bounds | States | Result | Accepted |
|---|---|---|---|---|
| RFC 0012's | 7 steps, 1 per kind, 200,000 states | 200,000 | stopped, 4 steps covered | no payment |
| RFC 0012's | 7 steps, 1 per kind, 2,000,000 states | 2,000,000 | stopped, 5 steps covered, about 6 min, 1.85 GB | a payment, no refund |
| field limits only | 8 steps, 1 per kind, 200,000 states | 75,856 | **finished, 15 s** | payment, refund and return |

## Design

### New names

| Name | Meaning |
|---|---|
| **`values:`** | Which integers the search tries. A fourth entry beside `steps:`, `per_kind:` and `states:`. |
| **`field_limits_and_samples`** | The default: RFC 0012's union. "Samples" is from "a few sample values per field", which a report already says. |
| **`field_limits`** | A field's `min:` and `max:` only. "Limit" is Pinky's word for them, and "field" keeps them apart from the search's own limits, `steps:`, `per_kind:` and `states:`. Testing says "boundary values", which usually includes the values beside each boundary, the very ones this drops. |

### Setting it

**Most apps never set this.** It's for a module whose search stops early, when raising `states:` didn't help.

```yaml
search:
  modules:
    Crossings:
      values: field_limits # each field's min: and max: only. With samples, no run reached a departure within the cap
      steps: 8
      per_kind: 1
```

It is set and looked up like the other three (RFC 0012, "Setting them"): under `search:` for the app, or under a module,
and the module's wins, else the app's, else Pinky's. So a module can return to `field_limits_and_samples` when the app
says `field_limits`. Any other word is exit code 2.

### Linked modules that differ

RFC 0012's rule doesn't change: a module is searched together with every module that flows link it to, under **its own**
bounds, `values:` included, and its rules get their level from that search. Modules with the same bounds share one.

So say a flow links `Passes` to `Crossings`, and only `Crossings` says `field_limits`. The two are searched twice:

| Search | Values, for the fields of both modules | Levels it gives | Each level says |
|---|---|---|---|
| under `Crossings`' bounds | `field_limits` | the rules of `Crossings`, its flows' included | field limits only |
| under `Passes`' bounds | the default | the rules of `Passes` | a few sample values |

A rule that either search breaks is a finding. A field doesn't take the values of its own module: that would mix the two
in one search, and no level could say in one sentence what had been tried.

### What is tried

| Field | `field_limits_and_samples` | `field_limits` |
|---|---|---|
| `min: 1, max: 1000` | 1, 2, 999, 1000 | 1, 1000 |
| `min: -5, max: 5` | -5, -4, -1, 0, 1, 2, 4, 5 | -5, 5 |
| `min: 0` | 0, 1, 2 | 0, 1, 2 |
| no limits | -1, 0, 1, 2 | -1, 0, 1, 2 |

**A field with one limit or none is tried as before.** Its limits alone would give it one value, or none, and a call
that takes it would then never be played.

Only integers change. Strings and ids are tried as RFC 0012 says.

**What is lost:** every run that needs a call to be given 2, or any number between the limits. A guard that is wrong for
a quantity of 2, and right for 1 and 1000, is no longer found by the search. The proof doesn't depend on `values:`.

**It can miss a bug at bounds where samples find it, and still finish.** A shop's reserve guard was broken on purpose,
to compare the order with all the units instead of the units still free. Three of its modules were searched with 2 of
each kind:

| Values | Steps | States | Result |
|---|---|---|---|
| with samples | 5 | 200,000, stopped with 4 steps covered | the oversell is **found** |
| field limits only | 5 | 8,267, finished | **no finding** |
| field limits only | 6 | 46,751, finished | **found** |

The run needs 1 unit in stock, and a new item is stocked with 0 or the most it can hold. One more step, a restock of 1,
made that unit. Not every value between two limits can be built by other calls, and then no number of steps helps.

### The level says it

Wherever a level says "searched", it says which values:

> searched up to 8 steps, with 1 of each kind and each input with two limits tried at those limits only

A search that stopped early says the same after its count of aggregates. The other sentence, "a few sample values per
field", is never used for a search with `values: field_limits`.

**The words are about inputs, not states.** No call is given a value between an input's two limits, but a stored number
can still be in between: two calls of 1 make 2, and a flow passes an earlier part's answer on. An input with one limit
or none is still tried with sample values, which the words don't claim. The contract file records `values` beside the
three bounds.

### A finding names `values:`

With `field_limits`, a guard that refuses only the values in between reads as never refused, and one that accepts only
those reads as never accepted. So in such a search, a finding that something was never refused, accepted or seen names
`values: field_limits_and_samples` for the module in its `Next:`. The missing values may be the reason, and raising
`steps:` or `states:` gives no input a new value, though more steps may build a number in a state. Without this, an app
could be told to remove a guard that works.

### In `pnk diff`

Going from `field_limits_and_samples` to `field_limits` is a **weakening**, even when the search then covers more steps:
runs that were played are no longer played. The other way isn't one. RFC 0012's rule about fewer covered steps still
applies. Under `field_limits`, changing a field's `min:` or `max:` also changes the values tried, from `{1, 10}` to
`{1, 20}` for example. The same comparison of what is tried catches it: a value that was tried before, is still valid and
is no longer tried is a weakening (#145).

### When to use it

After `states:`, for a module whose search stops before the run you care about. Raise `steps:` with it, or it only
claims less. Write the reason beside it.

- **It can miss a bug that needs a value between the limits,** such as two orders competing for the last units, when no
  calls within the steps build that value (see "What is tried"). Keep a search with samples beside it: leave a module of
  the linked group at the default. That search covers the whole group, so it goes only as far as its cap allows. For all
  four modules of the shop above, 1,000,000 states with samples covered 3 steps and didn't find the oversell. Searching
  only some modules of a group is #140.
- **It changes nothing where no integer field has both `min:` and `max:`,** in the module or in those linked to it.

## Contract changes

- `pinky.yml`: takes `values:`, `field_limits_and_samples` or `field_limits`, under `search:` and each module — depth
  for values, in a reviewed file. *Compatible.*
- The contract file: records `values` — it is part of the claim. *Compatible*: the file isn't built yet.
- `pnk diff`: `field_limits` in place of `field_limits_and_samples` is a weakening — fewer runs are played.
  *Compatible*: the command isn't built yet.

## Rule changes

None by default. An app can now lower what "searched" claims for its own rules, and the level says so.

## Migration path

None. An app that changes nothing is searched as before.

## Prior art

The motivation's numbers were measured on Pinky at `04f7964`, on a shared 10-core Mac, with `field_limits` imitated by
replacing the search's list of values. The maintainer ran the `field_limits` row again with the rule above, and got the
same states and the same accepted calls. The same shop at RFC 0012's default bounds, with field limits only, stops with
4 of 5 steps covered and no payment. The maintainer also ran the planted oversell, on the same Pinky.

## Grounding

- **Jackson, *Software Abstractions*, the small scope hypothesis.** Most bugs show up in small instances. It speaks of a
  scope searched to the end, which is what fewer values buy here. **Departure:** a field's two limits aren't the
  smallest values, so this trades part of that small scope for depth. That is why it isn't the default.
- **Ousterhout, *A Philosophy of Software Design*, ch. 8.** A setting pushes a decision onto the user. This adds one,
  for an app that has no other way to reach its deep runs.

## Alternatives

1. **Do nothing:** the flows that move money stay checked at runtime, and tests carry them.
2. **More states only.** For the whole shop it costs minutes and gigabytes, and still reaches no refund.
3. **Values an app sets for one field.** Finer, and RFC 0012 leaves it to a later RFC. It needs names for fields in
   `pinky.yml`, and a way for a level to say what was chosen.
4. **Make `field_limits` the default.** It would drop 2 for every app, which RFC 0012 kept for a bug it showed.

## Unresolved questions

None that block acceptance.

**Not decided here:** that shop's shortest run that pays has 6 steps, and the default is 5. So a search at the default
bounds reaches no payment whatever its values. The defaults are #69's question. Searching only some calls of a linked
group is #140.

## Discussion

- **storefront (lead)** raised the need and measured it (#133). It approves, with a final comment. Its oversell is in
  "What is tried". Taken: the trade is stated under "When to use it", and "Linked modules that differ" is new. It will
  set this per module, never app-wide.
- **tickoff (lead)** approves, with a final comment. Taken: "most apps never set this" comes before the example, the
  level says that no value between the limits is tried (in printfarm's words, below), and `limits` became
  `field_limits`, since beside `steps:` and `states:` it read as the search's own limits.
- **chirp (lead)** approves, with a final comment. Taken: it changes nothing without a field that has both limits.
  Whether a report should say so goes with the output of `pnk check` (#29). It found `limits` clear; the longer name is
  for the reader tickoff described.
- **printfarm (lead)** approves, with a final comment. Taken: the level speaks of inputs, in its words, since a state can
  still hold a number in between, and a finding's `Next:` names `values:`. It confirms that the change is a weakening even
  with more steps covered.
