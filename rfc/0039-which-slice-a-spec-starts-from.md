# RFC 0039: Which slice a module's spec starts from

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#PR_NUMBER
- **Amends:** RFC 0035 (rule 2: the aggregate that a module's spec starts from)
- **History:** draft 2027-01-02 · discussion 2027-01-02

## Summary

`pnk export tla` without a name writes one spec for each module, starting from one aggregate. RFC 0035 picks the aggregate
that brings in the most of its module, and the first by name on a tie. This RFC adds one condition. When another module
still to be written needs an aggregate of this module, the spec starts from a slice that has it. When no slice has every
aggregate that the others need, nothing is written, and the message says which modules need what.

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

2. **It starts from the aggregate that brings in the most of its module, and from the first by name when two bring in as
   many, unless a module still to be written needs an aggregate that this slice doesn't have.** A module needs an aggregate
   when its spec has that aggregate's records (RFC 0016, "At the boundary"). The spec then starts from the first slice, in
   that same order, that has every aggregate the others need. The module's line names the module that needs it. A choice can
   change what the others need, so the choices are made again until none changes.

Two cases that follow from it:

- **No slice has everything the others need.** Then nothing is written, and the exit code is 2. Say that a flow of `Berths`
  also gives cards:
  ```text
  No spec was written: no spec of Passes can have both Passes::Card, which Berths needs, and Passes::Pass, which Crossings needs, since no flow connects them.
  Next: choose which of them spec/Passes.tla has, and export it by name first, such as pnk export tla Passes::Card. Then run pnk export tla again.
  ```
  After that, the module that needs the other aggregate is stopped as in the next case, with a `Next:` that adds it.
- **A spec that is there lacks what a module needs.** It is left alone, as RFC 0035 says. The module that needs the missing
  aggregate isn't exported, and its line says how to add it:
  ```text
  Crossings: spec/Passes.tla has no variable for Passes::Pass, and the spec of Crossings needs it from there, so it wasn't written.
    Next: add Passes::Pass to spec/Passes.tla: export it elsewhere, pnk export tla Passes::Pass --to tmp/spec, then copy in what is missing. Then run pnk export tla again.
  ```

RFC 0035's other rules don't change. This one changes only which aggregate a spec starts from. A slice that brings in fewer
of its module's aggregates can be picked too, when it is the only one that has what another module needs.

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
2. **Write the module that needs it first, with its own copy.** RFC 0036 took out the copies between specs, so this is no
   longer possible.

## Unresolved questions

None.

## Discussion
