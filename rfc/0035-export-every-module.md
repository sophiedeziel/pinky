# RFC 0035: Export the spec of every module at once

- **Status:** draft
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#520
- **Amends:** RFC 0008 (the command line: `pnk export tla` without a name), RFC 0016 ("Exporting a slice": several
  specs in one run)
- **History:** draft 2027-01-01

## Summary

`pnk export tla`, without a name, writes the first spec of each module that has none yet. It writes them one after
the other, the specs that others use first, so that a later spec uses an earlier one instead of guessing what it does.
A spec that is there already is left alone. When one export fails, the others are still written, and the exit code is 2.
`pnk export tla AGGREGATE` stays as it is.

## Motivation

Sophie asked for it on 2027-01-01: "I want to be able to export all please" (#517).

Today an app with many modules needs one command for each, and the names have to be looked up first. The to-do app has
12 aggregates in 10 modules. A first spec of each takes 10 commands, and **their order changes what they
write.** In the concert app of `examples/`, `Shows` has a flow that pays with a voucher:

| Order | What `spec/Shows.tla` gets for the vouchers |
|---|---|
| `Shows` first | `Neighbours_change`: any voucher changes, to anything that its rules allow |
| `Vouchers` first | `Vouchers == INSTANCE Vouchers WITH …`: what `spec/Vouchers.tla` says |

Both were run on `main` at `eabb03f`. Nobody should have to work that order out by hand.

## Scope

**In scope:**
- `pnk export tla` without a name, with or without `--to FOLDER`: which modules it writes, in what order, what it does
  with a spec that is there, with a failure, and what it prints.

**Out of scope:**
- **One spec with every aggregate of a module.** An export starts from one aggregate (RFC 0016, "What goes in"). A module
  whose aggregates no flow connects gets a spec of some of them (see "A module whose aggregates aren't connected").
  Writing them all in one spec changes what goes in, and is RFC work of its own.
- **Writing over a spec, or updating one.** An export still writes a spec once (RFC 0016).
- **Exporting in parallel.** It would save time, but a spec that uses another has to wait for it.

**Follow up:**
- #519: one spec for every aggregate of a module, when no flow connects them.

## Design

### An example, from start to end

The concert app of `examples/` sells seats of shows, and a flow pays for them with a voucher. It has no spec yet:

```sh
bundle exec pnk export tla
```

This is what it will say. It isn't built yet. Each module's lines are those that `pnk export tla` prints today for its
aggregate, in this order, on `main` at `eabb03f`:

```text
Vouchers: created spec/Vouchers.tla and spec/Vouchers.cfg.
Shows: created spec/Shows.tla and spec/Shows.cfg.
  It uses what spec/Vouchers.tla says now.
  What other modules do is here from the code, or from their own specs. What these lines say of it isn't used or checked here:
    spec/Vouchers.tla:37: Shows_BuyWithVoucher
  In spec/Shows.cfg:
    Of the values in the .cfg of other modules, not every one is tried here. Left out are:
      Vouchers_Grant_credits: 10, 11
    A call that needs one of these never runs here, so TLC says nothing about it, also when it finds no error.
Created 2 specs. An export never writes over them, so from here they are yours.
Next: read spec/Vouchers.tla, and correct what isn't what you meant. Then read the others in the order above.
```

Run again, it writes nothing:

```text
Vouchers: left alone, since spec/Vouchers.tla is there already.
Shows: left alone, since spec/Shows.tla is there already.
Every module has a spec. An export never writes over one.
Next: change a spec by hand. To export one again, write it elsewhere: pnk export tla --to tmp/spec.
```

*The specs that others use come first, so that each one can use them.*

```mermaid
sequenceDiagram
  actor Person
  participant Pnk as pnk
  participant App as The app's code
  participant Files as spec/
  Person->>Pnk: pnk export tla
  Pnk->>App: load it, and read its modules and flows
  App-->>Pnk: Shows holds vouchers, Vouchers holds nothing else
  Pnk->>Files: is there a spec of Vouchers or of Shows?
  Files-->>Pnk: no
  Pnk->>Files: write Vouchers.tla and Vouchers.cfg
  Pnk->>Files: read Vouchers.tla
  Pnk->>Files: write Shows.tla and Shows.cfg, which use it
  Pnk-->>Person: what it wrote, and exit code 0
```

### The rules

1. **One spec for each module that has an aggregate,** named after the module, as today: `spec/<Module>.tla` and its
   `.cfg`. A module without an aggregate has no spec.
2. **It starts from the aggregate that brings in the most of its module,** and from the first by name when two bring in
   as many. In the shop, `Sales::Counter` and `Sales::Order` bring in both, so the spec starts from `Sales::Counter`
   and has both. The top of the file names that aggregate, as today.
3. **A spec that is there is left alone,** and named on its own line. A later spec uses it, as `pnk export tla AGGREGATE`
   does today. This also holds for a `.tla` without its `.cfg`: it is left alone, and the line says that the `.cfg` is
   missing.
4. **The order: a spec that another one uses is written first.** A spec uses the modules whose records it has (RFC
   0016, "At the boundary"). Modules that use each other are written by name, and each gets its own copy of what it
   needs from the other (RFC 0016, "Flows"). The order doesn't depend on how the app's files are loaded.
5. **One failure doesn't stop the others.** What a failure prints is what `pnk export tla AGGREGATE` prints today, under
   the module's name. A spec that would have used the one that failed is written without it, as it would be today. The
   last line counts what was written and what failed. **Only a missing Z3 stops the run,** since every export needs it.
   What was written until then stays.
6. **`--to FOLDER`** writes every spec there, and looks for specs there, then in `spec/`, as today.
7. **Exit codes:** 0 when each module has a spec at the end, also when it wrote none. 2 when one failed, or for the
   reasons of today: a folder inside `app/`, a bundle without `pinky-tla`, an app that doesn't load. Before it writes
   anything, it refuses these as today.
8. **Nothing else changes.** What goes in a spec, the values it tries, the connection to other specs, and the way each
   file is written and never written over are those of RFC 0016.

### A module whose aggregates aren't connected

An export starts from one aggregate, and brings in the others of its module that its flows touch (RFC 0016, "What goes
in"). When no flow connects two aggregates of a module, one spec can't have both. The four apps have two such modules,
read from their code on `main` at `eabb03f`:

| App | Module | Aggregates | What each export brings in |
|---|---|---|---|
| social network | `Blocks` | `Ban`, `Silence` | `Ban` alone; `Silence` alone |
| social network | `Posts` | 5 | at most 3: `Mention`, `Post`, `Quotation` |

The other 21 modules of the four apps have one aggregate, or one that brings in all of them. **The spec then has only
those that it brings in,** and the module's line names the others:

```text
Blocks: created spec/Blocks.tla and spec/Blocks.cfg, from Blocks::Ban.
  No flow connects Blocks::Silence with Blocks::Ban, so this spec doesn't have it.
  Next: to add it, export it elsewhere, pnk export tla Blocks::Silence --to tmp/spec, then copy in what is missing.
```

That is the advice that RFC 0016 gives today, when a change touches an aggregate that the spec doesn't have.

### What it costs

Each module costs what `pnk export tla AGGREGATE` costs now, one after the other. Today's command, run once for each
module in this order on copies of the four apps, on `main` at `eabb03f`, with Java 17:

| App | Modules written | Left alone | Failed | Time |
|---|---|---|---|---|
| shop | 4 | 0 | 0 | 89 s, of which `Sales` 80 s |
| social network | 1 | 1 (`Posts`) | 5 | 65 s |
| to-do | 9 | 1 (`Attachments`) | 0 | 641 s, of which `Labels` 191 s |
| print farm | 2 | 0 | 0 | 27 s |
| concert tickets | 2 | 0 | 0 | 3 s |

A spec that uses others takes longest, since Pinky reads each of them with Java. In the to-do app, 6 of the 9 new specs
use one written before them, and 2 more compare their copies with one.

**The five failures show why one failure can't stop the rest,** and what a person meets. The social network's own
`spec/Posts.tla`, written by hand, uses `SubSeq` and `Permutations`, which Pinky doesn't read. Each new spec that holds
posts, or that is checked against the specs around it, fails on that file, with exit code 2 and the same message as
today. `Accounts` was written all the same. #518 is about the message of `Blocks`, which names `spec/Accounts.tla`
while the problem is in `spec/Posts.tla`.

## Contract changes

- `pnk export tla`: without a name, writes the first spec of each module that has none — so that an app doesn't list
  its aggregates, or work out their order, by hand. *Compatible*: it was refused with exit code 2 until now.

## Rule changes

None. Each spec is what `pnk export tla AGGREGATE` writes for it.

## Migration path

None. Nothing that works today changes.

## Prior art

- **`pnk check [MODULE]` and `pnk spec [MODULE]`** (RFC 0008, RFC 0016) take all modules when no name is given. This
  does the same.
- **`rails generate`** writes one file at a time, and asks before it writes over one that is there, or skips it with
  `--skip`. Here there is no asking: a spec is never written over.
- **`terraform apply`** builds what depends on nothing first, from a graph of what uses what, and builds what doesn't
  depend on each other in any order. The order of rule 4 is the same idea.

## Grounding

- **Evans, *Domain-Driven Design*, ch. 5 and ch. 6.** An aggregate is the unit of consistency, and a module groups what
  belongs together. A spec for each module, starting from an aggregate, keeps both. **Departure:** a module whose
  aggregates don't touch each other still gets one file, as RFC 0016 names files by module.
- **Lamport, *Specifying Systems*.** A TLA+ module uses another by `INSTANCE`, which has to be there to be read, and
  no two modules can use each other. Rule 4's order follows from that.

## Alternatives

1. **Do nothing,** and list the aggregates in `pnk export tla`'s refusal, in the right order. A person types each
   command. It saves building, but the order would still have to be read and followed, one command at a time.
2. **`pnk export tla --all`.** It says what it does, and a person who forgets the name gets the refusal of today instead of
   up to 10 new specs. But `pnk check` and `pnk spec` already take everything when no name is given, and a spec that
   is there is never touched. So nothing is lost when someone runs it by mistake: the new files can be removed.
3. **Stop at the first failure.** Simpler to read, and running it again goes on where it stopped. But the same failure
   comes back each time, in the same place: in the social network, the spec of `Posts` would stop every run after
   `Accounts`.
4. **One spec per aggregate,** named after the aggregate. It would have every aggregate, but it changes how specs are
   named and found, and RFC 0016 decided that a spec is a module's.

## Unresolved questions

None that block acceptance.

## Discussion

None yet.
