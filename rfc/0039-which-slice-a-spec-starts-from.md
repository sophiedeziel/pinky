# RFC 0039: Which slice a module's spec starts from

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#582
- **Amends:** RFC 0035 (rule 2: the aggregate that a module's spec starts from)
- **History:** draft 2027-01-02 · discussion 2027-01-02 (revised 2027-01-02, after the first review)

## Summary

`pnk export tla` without a name writes one spec for each module, starting from one aggregate. RFC 0035 picks the aggregate
that brings in the most of its module, and the first by name on a tie. This RFC makes that choice for all the modules at
once. Pinky tries every choice of a starting aggregate for each module to write, and keeps those in which each spec has
every aggregate that the other specs need from it. Of those, rule 2's order picks one. When no choice fits, a module that
can't have what the others need isn't written, nor the modules that need it, and their lines give the named exports in an
order that works. The other modules are still written, as RFC 0035's rule 6 says.

## Motivation

In the ferry company's app, `Passes` has two aggregates, `Card` and `Pass`, and no flow connects them. So a spec of `Passes`
has one of them. Each brings in one aggregate, so RFC 0035's rule 2 takes `Passes::Card`, the first by name. But a flow of
`Crossings` uses passes, so the spec of `Crossings` needs `Pass` from `spec/Passes.tla`.

A review of the build found what follows, at `2822f9ba`:

- The first `pnk export tla` writes `spec/Passes.tla` with `VARIABLES card`. Then `Crossings` fails, with exit code 2:
  ```text
  Crossings: spec/Passes.tla has no the records of Passes::Pass, and this spec needs it from there.
    Next: add it to that file, or write this one where no spec of Passes is.
  ```
- Every later run leaves `spec/Passes.tla` alone, as RFC 0035 says, and fails the same way.
- `pnk export tla Crossings::Sailing`, which worked before the batch run, now fails too.
- No `Next:` line leads out of it, short of merging two specs of `Passes` by hand.

So the batch run wrote the file that blocks it, and nothing it says gets the person out.

## Scope

**In scope:**
- Which slice each module's spec starts from, in `pnk export tla` without a name.
- What the command does when no slice of a module has everything that the others need.
- What it does when a spec that is already there lacks what a module needs.

**Out of scope:**
- `pnk export tla AGGREGATE`: it starts from the aggregate that it is given, as today.
- One spec with every aggregate of a module: that is #519.

**Follow up:**
- #519: one spec for every aggregate of a module, when no flow connects them. Then no module has to choose.

## Design

### Example

The ferry company's app, with `Passes::Card` beside `Passes::Pass`, and no spec yet:

```sh
bundle exec pnk export tla
```

This is what it says, at `d83adccd`:

```text
Passes: created spec/Passes.tla and spec/Passes.cfg, from Passes::Pass, which Crossings needs.
  No flow connects Passes::Card with Passes::Pass, so this spec doesn't have it.
  Next: to add it, export it elsewhere, pnk export tla Passes::Card --to tmp/spec, then copy in what is missing.
Crossings: created spec/Crossings.tla and spec/Crossings.cfg.
  It uses what spec/Passes.tla says now.
  What other modules do is here from the code, or from their own specs. What these lines say of it isn't used or checked here:
    spec/Passes.tla:40: Crossings_BoardWithPass
    spec/Passes.tla:47: Crossings_OpenWithPass
Created 2 specs. An export never writes over them, so from here they are yours.
1 aggregate is in no spec: Passes::Card.
Next: read spec/Passes.tla, and correct what isn't what you meant. Then read the others in the order above. Then add the aggregate that no spec has, as the lines above say.
```

The exit code is 1, since `Passes::Card` is in no spec. `spec/Crossings.tla` uses `spec/Passes.tla` by `INSTANCE`.

### The rule

RFC 0035's rule 2 becomes:

2. **Each module to write starts from one of its slices, chosen for all the modules at once.** A choice fits when the spec
   of each module has every aggregate of it that another module's spec needs. A spec needs an aggregate when it has that
   aggregate's records (RFC 0016, "At the boundary"). Pinky tries every choice. Of those that fit, it takes the one with
   the fewest modules that don't start from rule 2's own pick: the slice that brings in the most of its module, then the
   first by name. On a tie it takes the first by the modules' names. A module whose line starts from another slice names
   the module that needs it.

The choice of a module that needs something can change too, not only that of the module it needs. This three-module app
shows it:

| Module | Its slices | What each slice's flows need |
|---|---|---|
| `A` | `A::P`, `A::Q`, and no flow connects them | nothing |
| `B` | `B::B1`, `B::B2` | `B::B1` needs `A::P`, `B::B2` needs `A::Q` |
| `C` | `C::C1` | `A::Q` |

Rule 2 alone takes `A::P`, `B::B1` and `C::C1`. Then `A`'s spec would need both `A::P` and `A::Q`, and no slice has both.
The choice `A::Q`, `B::B2` and `C::C1` fits. Pinky takes it, and all three are written: `B` and `C` use `spec/A.tla`
by `INSTANCE`.

**The search has a limit,** of 10,000 choices. An app beyond it gets a module line that says "Pinky stopped looking after
10,000 choices of aggregates", never that no flow connects them.

### When no choice fits

Say that a flow of `Berths` gives cards, while `Crossings` needs passes. No spec of `Passes` can have both. Then `Passes`
isn't written, nor `Berths` and `Crossings`, which need it. Each says why, and gives the same next step, at `6b99afd7`:

```text
Passes: not written: no spec of Passes can have both Passes::Card, which Berths needs, and Passes::Pass, which Crossings needs, since no flow connects them.
  Next: export the modules that need it by name first, while there is no spec/Passes.tla: pnk export tla Berths::Berth, then pnk export tla Crossings::Sailing. Then export the aggregate that spec/Passes.tla should have, such as pnk export tla Passes::Card, and run pnk export tla again.
Berths: not written: it needs spec/Passes.tla, which can't be written now, as the line of Passes says.
  Next: (the same)
Crossings: not written: it needs spec/Passes.tla, which can't be written now, as the line of Passes says.
  Next: (the same)
```

The exit code is 2. Any other module is still written, as rule 6 says. The order in the `Next:` works: each of the
modules that need `Passes` is written while there is no spec of `Passes`, so it has its own part of what it needs. Then
the spec of `Passes` is written last. After that, `pnk export tla` leaves all three alone, and names `Passes::Pass` as in
no spec, with exit code 1.

### A spec that is there

A spec that is there is left alone, as RFC 0035 says, and is never chosen again. When it lacks an aggregate that a module
needs, that module isn't exported, and its line says how to add it:

```text
Crossings: spec/Passes.tla has no variable for Passes::Pass, and the spec of Crossings needs it from there, so it wasn't written.
  Next: add Passes::Pass to spec/Passes.tla: export it elsewhere, pnk export tla Passes::Pass --to tmp/spec, then copy in what is missing. Then run pnk export tla again.
```

RFC 0035's other rules don't change. A slice that brings in fewer of its module's aggregates can be picked, when only
such a choice fits.

## Contract changes

None. `pnk export tla` without a name isn't released yet.

## Rule changes

None.

## Migration path

None.

## Grounding

- **Evans, *Domain-Driven Design*, ch. 14, "Context Map".** A downstream context depends on what the upstream one exposes
  to it. The spec of `Passes` is upstream of the spec of `Crossings`, so it has to hold what `Crossings` reads from it.

## Alternatives

1. **Keep rule 2, and only refuse when the pick lacks what another module needs.** That is simpler, but it refuses a case
   that has an answer: here, another slice of `Passes` works.
2. **Fix up rule 2's picks one module at a time, until none changes.** This was the first version of this RFC. It misses
   choices that fit, as in the three-module app, since it never changes the pick of the module that needs. In tries on
   random apps, it also stopped before it settled.
3. **Refuse the whole run when no choice fits.** It says less to read, but it stops modules that have nothing to do with
   the one that can't be written, against RFC 0035's rule 6.
4. **Write the module that needs it first, with its own copy.** RFC 0036 took out the copies between specs, so this is no
   longer possible.

## Unresolved questions

None.

## Discussion

### First round

- **printfarm** (request changes, at `1f991b72`). **Blocker 1:** the rule re-chose only the module that is needed, so it
  refused the three-module app, where a choice fits. **Taken:** every choice is tried at once (rule 2 above, and
  Alternative 2). **Blocker 2:** "nothing is written" stopped every module, against rule 6. **Taken:** only the module that
  no choice fits, and those that need it, aren't written.
- **tickoff**, on the build (#556, approve with two points). The refusal's `Next:` led back into the trap. **Taken:** it
  names the modules that need it first, then it. The fix-up loop could stop before it settled. **Taken,** with the search
  of every choice.

