# RFC 0017: An app can search a field's limits only

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#141
- **Amends:** RFC 0012 (a fourth thing to set in `pinky.yml`, and which values the search tries)
- **History:** draft 2026-12-28 · discussion 2026-12-28

## Summary

An app may set `values: limits` in `pinky.yml`. The search then gives each integer field that has a `min:` and a `max:`
those two numbers only. It tries fewer values, so it can go more steps. It is a weakening, the app states it in a reviewed
file, and every "searched" level says it. The default doesn't change.

## Motivation

A search of a shop with payments, all four of its modules linked by flows, stops at the default 200,000 states before any
run pays. Its bugs worth finding are deep, such as a refund after a payment. With RFC 0012 an app can raise `states:` or
lower `steps:`, and neither is enough (#133):

| Values | Bounds | States | Result | Accepted |
|---|---|---|---|---|
| RFC 0012's | 7 steps, 1 per kind, 200,000 states | 200,000 | stopped, 4 steps covered | no payment |
| RFC 0012's | 7 steps, 1 per kind, 2,000,000 states | 2,000,000 | stopped, 5 steps covered, about 6 min, 1.85 GB | a payment, no refund |
| limits only | 8 steps, 1 per kind, 200,000 states | 75,856 | **finished, 15 s** | payment, refund and return |

## Design

### New names

| Name | Meaning |
|---|---|
| **`values:`** | Which integers the search tries. A fourth entry beside `steps:`, `per_kind:` and `states:`. |
| **`limits_and_samples`** | The default: RFC 0012's union. It takes its name from "a few sample values per field", which a report already says. |
| **`limits`** | A field's limits only. "Limit" is Pinky's word for `min:` and `max:`. Testing says "boundary values", which usually includes the values beside each boundary, the very ones this drops. |

### Setting it

```yaml
search:
  modules:
    Payments:
      values: limits # no run paid within the cap with sample values
      steps: 8
      per_kind: 1
```

It is set and looked up like the other three (RFC 0012, "Setting them"): under `search:` for the app, or under a module,
and the module's wins, else the app's, else Pinky's. So a module can return to `limits_and_samples` when the app says
`limits`. Any other word is exit code 2. Linked modules share a search when all their bounds are the same, `values:`
included.

### What is tried

| Field | `limits_and_samples` | `limits` |
|---|---|---|
| `min: 1, max: 1000` | 1, 2, 999, 1000 | 1, 1000 |
| `min: -5, max: 5` | -5, -4, -1, 0, 1, 2, 4, 5 | -5, 5 |
| `min: 0` | 0, 1, 2 | 0, 1, 2 |
| no limits | -1, 0, 1, 2 | -1, 0, 1, 2 |

**A field with one limit or none is tried as before.** Its limits alone would give it one value, or none, and a call that
takes it would then never be played.

Only integers change. Strings and ids are tried as RFC 0012 says.

**What is lost:** every run that needs 2, or any number between the limits. A guard that is wrong for a quantity of 2,
and right for 1 and 1000, is no longer found by the search. The proof doesn't depend on `values:`.

### The level says it

Wherever a level says "searched", it says which values:

> searched up to 8 steps, with 1 of each kind and each field's limits only

A search that stopped early says the same after its count of aggregates. The other sentence, "a few sample values per
field", is never used for a search with `values: limits`. A field with one limit or none is tried with more than the
sentence names, never with less, so the level doesn't claim too much. The contract file records `values` beside the
three bounds.

### In `pnk diff`

Going from `limits_and_samples` to `limits` is a **weakening**, even when the search then covers more steps: runs that
were played are no longer played. The other way isn't one. RFC 0012's rule about fewer covered steps still applies.

### When to use it

After `states:`, for a module whose search stops before the run you care about. Raise `steps:` with it, or it only claims
less. Write the reason beside it.

## Contract changes

- `pinky.yml`: takes `values:`, `limits_and_samples` or `limits`, under `search:` and each module — depth for values, in a
  reviewed file. *Compatible.*
- The contract file: records `values` — it is part of the claim. *Compatible*: the file isn't built yet.
- `pnk diff`: `limits` in place of `limits_and_samples` is a weakening — fewer runs are played. *Compatible*: the command
  isn't built yet.

## Rule changes

None by default. An app can now lower what "searched" claims for its own rules, and the level says so.

## Migration path

None. An app that changes nothing is searched as before.

## Prior art

The motivation's numbers were measured on Pinky at `04f7964`, on a shared 10-core Mac, with `limits` imitated by replacing
the search's list of values. The maintainer ran the `limits` row again with the rule above, and got the same states and
the same accepted calls. The same shop at RFC 0012's default bounds, with limits only, stops with 4 of 5 steps covered and
no payment.

## Grounding

- **Jackson, *Software Abstractions*, the small scope hypothesis.** Most bugs show up in small instances. It speaks of a
  scope searched to the end, which is what fewer values buy here. **Departure:** a field's two limits aren't the smallest
  values, so this trades part of that small scope for depth. That is why it isn't the default.
- **Ousterhout, *A Philosophy of Software Design*, ch. 8.** A setting pushes a decision onto the user. This adds one, for
  an app that has no other way to reach its deep runs.

## Alternatives

1. **Do nothing:** the flows that move money stay checked at runtime, and tests carry them.
2. **More states only.** For the whole shop it costs minutes and gigabytes, and still reaches no refund.
3. **Values an app sets for one field.** Finer, and RFC 0012 leaves it to a later RFC. It needs names for fields in
   `pinky.yml`, and a way for a level to say what was chosen.
4. **Make `limits` the default.** It would drop 2 for every app, which RFC 0012 kept for a bug it showed.

## Unresolved questions

None that block acceptance.

**Not decided here:** that shop's shortest run that pays has 6 steps, and the default is 5. So a search at the default
bounds reaches no payment whatever its values. The defaults are #69's question. Searching only some calls of a linked
group is #140.

## Discussion

- **storefront (lead)** raised the need and measured it (#133).
