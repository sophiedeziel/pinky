# Choose the bounds of the search

[`pnk check`](../reference/pnk.md#pnk-check-module) plays runs of calls, up to a number of steps, to find one that
breaks a rule. How far it goes is set by its **bounds**. This page says when to change them, and how to read what the
check says when they matter.

[The settings in `pinky.yml`](../reference/settings.md) lists every key and its default.

## Start without a file

Don't create `pinky.yml` until a check gives you a reason to. The defaults are 5 steps, 2 aggregates of each kind,
200,000 states and 10,000 inputs of one call. Run the check:

```sh
bundle exec pnk check
```

Then look in its report for one of these:

| It says | Go to |
|---|---|
| `stopped early` | [The search stopped early](#the-search-stopped-early) |
| `searched in part` | [A call was searched in part](#a-call-was-searched-in-part) |
| `Never seen` | [Something was never seen](#something-was-never-seen) |
| `The search didn't reach that state` | [A case isn't confirmed](#a-case-isnt-confirmed) |

If it says none of them, leave the bounds alone.

## The search stopped early

The search reached the most states it may explore, before it had played every run. This is a ferry app whose `states:`
was set to 3,000, to show the message:

```text
stopped early: at 3,000 states, before the search was finished
  Every state reachable in up to 3 steps was checked, with at most 2 aggregates of each kind. Some of 4 steps were too.
  Next: to look further, raise states: in pinky.yml.
        If 3 steps are enough for this module, set steps: to 3, to claim only what was covered. The search then finishes.
```

**What it means:** no run of up to 3 steps breaks a rule. Runs of 4 and 5 steps were not all played. The check can still
pass, so read this line even when it does.

**What to do:**

1. **Raise `states:` for that module.** The search plays the same runs and gets further. It takes more time and memory:

   ```yaml
   search:
     modules:
       Crossings:
         states: 400_000 # stopped early at 200,000
   ```

   If the number of steps covered stays the same, raising it more may not help either: go to step 2.

   Modules that flows link to this one are then searched once more, with their own settings. To avoid that, set it for
   all of them, or for the whole app. See [Which value counts](../reference/settings.md#which-value-counts).

2. **If that takes too long, or covers no more steps, choose what to give up:**

   | Change | What you give up |
   |---|---|
   | Lower `steps:` to the number that was covered | The longer runs, of which only some were played. The search then finishes. A flow that only a longer run reaches is then never seen, and its `ensures` fails the check. |
   | Set `values: field_limits` | The numbers between an input's `min:` and `max:`. It helps only if some inputs have both. |
   | Keep `states:` as it is | Nothing, but the report goes on saying that it stopped early. |

## A call was searched in part

A call had more inputs than the search tries from one state, so it tried only some of them. This flow books a cabin for six
kinds of travellers, each a number from 0 to 9:

```text
searched in part: some inputs were left out
  Cabins::Reserve: 10,000 of 15,625 inputs were tried.
  Every state reachable in up to 5 steps with the inputs tried was checked, with at most 2 aggregates of each kind.
  Next: to try more, raise inputs: above 10,000 in pinky.yml.
```

**What it means:** no run with the inputs that were tried breaks a rule. A bug that only another input shows isn't found.
The check can still pass, so read this line even when it does. It then writes no
[contract](../reference/pnk.md#the-contracts-it-writes) for the modules of that search, since the file can't record yet
what was left out.

**What to do:**

1. **Look at the call first.** The search multiplies the values of all its inputs: here five values for each of six, which
   makes 15,625. The rules of this app only look at how many people there are, so the call can ask for just that:

   ```ruby
   input { field :people, Integer, min: 0, max: 54 }
   ```

   Every input is then tried, with no setting. [RFC 0023](../../rfc/0023-inputs-tried-per-call.md) shows another way,
   which adds one kind of traveller at a time.
2. **If the call needs them all, raise `inputs:` for that module** to the number in the message:

   ```yaml
   search:
     modules:
       Cabins:
         inputs: 15_625 # six kinds of travellers, five values each
   ```

   It takes more time: every one of them is tried from every state.

[A call searched in part](../reference/pnk.md#a-call-searched-in-part) says how the inputs are chosen.

## Something was never seen

The search never saw something happen, such as a call being accepted. So the search
checked nothing there. A rule can still be proved.

In this example, a loyalty card gets one stamp per crossing, and 10 stamps pay for a free one. This is the guard of
`Redeem`:

```ruby
requires("the card has 10 stamps", refusal: :too_few_stamps) { |card, _input| card.stamps >= 10 }
```

A run of 5 steps never gets to 10 stamps:

```text
Never seen within the search's bounds: no run had Cards::Redeem accepted, so what it ensures wasn't searched.
Next: check its guards and its input's limits, or raise steps: or per_kind: in pinky.yml.
```

**If `Next:` starts with `raise inputs:`,** some inputs of a call were left out, and the one that shows it may be among them.
Don't remove a guard because of such a message. See [A call was searched in part](#a-call-was-searched-in-part).

**Otherwise:**

1. **Look for a mistake first.** A guard that is too strict, or an operation that nothing exposes, gives the same
   message.
2. **If the code is right, count the calls that the run needs,** and set that number. Here a card is opened, gets 10
   stamps and is redeemed, which makes 12 calls:

   ```yaml
   search:
     modules:
       Cards:
         steps: 12 # a card opens, gets 10 stamps, and is redeemed
   ```

   The message is then gone.
3. **If the message says that no higher bound would help,** the search has no value that leads there. For example, it
   only tries the texts `""` and `"a"`. Cover that case with a test of your own.

## A case isn't confirmed

The proof starts from any state that the invariants allow, also one that no run leads to. When it finds a state from
which a call breaks a rule, and the search never reached that state, the case is **unconfirmed**: it may be a bug, or
it may be impossible.

In this example, a pass counts the rides sold, used and left:

```text
Problem 1. A rule doesn't reach its level: no more rides are used than were sold (Passes::Pass)
  It is searched up to 5 steps, with 2 of each kind and a few sample values per field, and Pinky expects :proved of this rule.
  Passes::UseRides broke the rule "no more rides are used than were sold".
  This happens from #<Passes::Pass rides_sold: 0, rides_used: 0, rides_left: 1> with {rides: 1}. The search didn't reach that state, so it may be impossible.
  Next: if no run can lead there, add the invariant that is missing: one that this state breaks.
  Next: if a run can, correct the operation or its guards, or search further than 5 steps to see that run. The search may try no input that leads there, and then no number of steps shows it.
```

**What to do:** read the state, and ask whether it can happen. Here 0 rides were sold, and 1 is left.

**To find out, look for a call that sets each field to that value.** Here, `Issue` sets the rides sold and the rides
left to the same number, and `UseRides` takes from one what it adds to the other. No call leads to 0 sold and 1 left.

The proof starts from any value, so a field that doesn't matter can look odd too, such as
`an id that names no aggregate`.

- **It can't happen:** say why, as an invariant. This is the usual case, and no bound helps:

  ```ruby
  invariant("the rides sold are those used and those left") { |pass| pass.rides_sold == pass.rides_used + pass.rides_left }
  ```

  All three rules are then proved.
- **It can happen:** it is a bug. Correct the operation or its guard. If you want to see the calls that lead there,
  raise `steps:`.
- **You can't tell:** raise `steps:` by one or two. If a run gets there, the report shows its calls. But the search
  may try no input that leads there, and then no number of steps shows it. If the message names `inputs:`, some were left
  out: see [A call was searched in part](#a-call-was-searched-in-part).

If the app [accepts a lower level](../explanation/how-strongly-a-rule-holds.md#accepting-a-lower-level) for the rule,
with `accept:` beside it in the code, the check passes. The case is still in the report, marked `UNCONFIRMED`.

## Before you raise `steps:` or `per_kind:`

- **Have a run in mind,** such as "it takes three orders to overload the van". Each one multiplies the states. A ferry
  app with 18,371 states at the defaults has 43,727 with 6 steps, and 82,251 with 3 of each kind. If the search then
  stops early, it can cover fewer steps than before.
- **Set it for one module,** under `modules:`.
- **Write the reason beside the number,** as a comment. The next person can then tell whether it still holds.
- **Look at it again when the module gains operations, flows or inputs.** Those add states. More data in production
  doesn't.

## Read more

- [How strongly a rule holds](../explanation/how-strongly-a-rule-holds.md): what "searched" and "proved" tell you
- [RFC 0012](../../rfc/0012-search-bounds.md): why the bounds are in a file, and how the defaults were chosen
- [RFC 0017](../../rfc/0017-search-limit-values.md): `values: field_limits`, and what it can miss
- [RFC 0023](../../rfc/0023-inputs-tried-per-call.md): `inputs:`, and how the inputs are chosen
