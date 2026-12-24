# RFC 0010: Types

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#PRNUM
- **Amends:** RFC 0008 (`pnk check` also writes signatures, and signatures join the public surface)
- **History:** draft 2026-12-24 · discussion 2026-12-24

## Summary

Pinky's own code is type-checked by Steep, against RBS signatures kept in `sig/`. For an app, Pinky writes the signatures
of everything the app declares: its states, events, inputs, guards, rules and `decide`. An app that wants its code
type-checked runs Steep on them, and an app that doesn't loses nothing. No type tool is ever loaded in production.

**The principle: "typed" is never a guarantee level.** A type says what a value is. A rule says what must stay true, and
only the levels of RFC 0004 say how strongly it holds.

## Motivation

Sophie asked for RBS and Steep, "for type safety, and potentially benefit from the tools for static analysis". RFC 0005
left the choice open until it could be tried on real core code. That code now exists, and types are cheapest while it is
small.

An app gains more than the core does. Take the ferry of RFC 0004, with a typing error in a guard:

```ruby
requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.pasengers <= sailing.places_left }
```

Today this fails at the first call that reaches the guard. Ruby can't see it earlier, and an editor can't either, because
no line of the app defines the method `passengers`: `field` does, when the app loads. Pinky knows what was declared, so
Pinky can say.

## Design

### Names

| Name | Meaning |
|---|---|
| **signature** | The RBS declaration of a class or a method: what it takes and what it returns. |
| **generated signatures** | The signatures Pinky writes from what an app declares. |
| **escape** | A place where the core tells Steep to stop checking: `untyped` in a signature, or an assertion in the code. |

### The core

- **Steep checks it, at its strictest preset,** from the first pull request. A library's signatures are in its own `sig/`.
- **Every escape has a written reason** beside it. Some are honest: a caller's input can be anything until it is judged.
- **`rake types` runs the check,** and Pinky's checks on a pull request run it. A type error refuses the pull request, as a
  failing test does.
- **Steep and RBS are development tools.** The core keeps no runtime dependency (RFC 0005). Their exact versions are
  pinned, because a new version can find new errors in unchanged code.

### An app

**A passing `pnk check` writes the generated signatures,** as it writes the contract files (RFC 0008): one file per
module, in the app's `sig/pinky/`. Nobody edits them, and the same code gives the same file. `pinky-cli` holds the
generator. It only writes text, so it doesn't need the rbs gem.

| Declared | Generated |
|---|---|
| a state's or an event's fields | a reader for each, and the arguments of `new` and `with` |
| `evolve` | for each event's line, the state and the event its block receives, and the state it returns |
| `input` | a reader for each input |
| `requires`, `ensures`, `invariant` | what the block receives, and that it returns `true` or `false` |
| `emits` | what `decide` takes, and that it returns a list of those events |

**A method the app writes itself is left out,** such as `places_left`. Pinky can't know what it returns, and declaring a
method twice is an error in RBS. The app writes its signature in a file of its own, beside the generated one. Steep names
each method that lacks one.

**Types are optional for an app.** `pnk check` doesn't run Steep and never fails on a type error. An app that wants the
check adds Steep to its own development tools, and decides when it runs. The generated files are written either way, so
that an editor can use them.

### What types don't say

- **They are not a guarantee level.** Neither a contract file nor a report counts a typed rule as proved, searched or
  checked. `accept:` can't name types.
- **They replace no check at runtime.** Input is still judged on every call, and a block that returns neither `true` nor
  `false` is still a violation. An app without Steep is protected as before.
- **They don't see limits.** `min: 1` is not part of a type, so `Integer` is all that Steep knows of `passengers`.

### Public surface

Two entries join RFC 0008's list, both provisional in v0.1.0 like its other formats:

- **the signatures of the public DSL,** which the gem ships in `sig/`. Those under `Pinky::Internal` ship too, because
  the others refer to them, and they stay internal;
- **where the generated signatures are written, and that they are RBS.** Their content follows the app's own code.

### Order of work

Core signatures come first, in one pull request. Generated signatures are a second issue, also for v0.1.0, and it waits for
`pnk check`. Code written before this RFC is accepted gets its signatures afterwards.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| The types of an answer | A call goes through the module's own methods, which are being built. Until then an answer's `value` is untyped. |
| An id that belongs to one kind of aggregate | It is a new type in the DSL, with questions of its own. |
| Types for flows and listings | They don't exist yet. The generator covers them once they do. |
| Requiring types from apps | We need to see how apps use them first. |

## Contract changes

- `pnk check`: also writes `sig/pinky/`, one file per module — an app's declarations are invisible to a type checker
  otherwise. *Compatible*: the command isn't built yet.
- `sig/` in each gem: new, provisional — an app's signatures refer to Pinky's. *Compatible.*

## Rule changes

None. Types add no guarantee level and lower none.

## Migration path

None is needed. An app that wants types adds Steep, points it at its `sig/`, and writes the signatures of its own methods.

## Prior art

**The prototype** (`pinky-shop-sample` at `125f690`, `docs/design/types.md`; read for reasons, no code taken) chose Sorbet,
with RBS written in comments.

- **Kept:** types are generated from declarations, committed, and never loaded in production.
- **Changed:**
  - **The tool.** Its RBS mode needed two flags marked experimental (F1), and had no type for a symbol literal such as
    `:draft` (F3).
  - **Where field types come from.** It inferred them from the states its checker had reached (§7), because fields
    declared no type. Pinky's do (RFC 0008), so they are simply read.
- **Better there:** speed. It checked 11,300 lines in 0.14 s (F13).

**A throwaway spike** (Steep 2.2.0, RBS 4.4.0, Ruby 3.4.4, one Mac) covered 8 of the core's files, 396 of its 959 lines, and
a small ferry app.

| Question | Result |
|---|---|
| Can the core's metaprogramming be typed? | Yes. 14 errors at the strictest preset became 0 by changing 16 lines, with three escapes in the code. All 98 tests still passed. None of the 14 was a real bug. |
| Do generated signatures find mistakes? | All 13 planted in the ferry app were found: names mistyped in guards, rules and `evolve`, a missing field, a wrong event, a wrong `decide`, a number returned as a verdict. The signature of `places_left` was supplied by hand. |
| How long does a check take? | About 1.5 s for the core's 8 files, and 2.0 to 2.3 s for 2,400 lines of app code |
| Does it run without a network? | Yes, in the sandbox that Pinky's checks use |

It shows that the approach holds, on part of the core. The other files haven't been tried.

## Grounding

- **Martin, *Clean Architecture*, the dependency rule.** Signatures and their tools sit outside the core, and the core's
  code doesn't know them. That is why they are not a runtime dependency.
- **Ousterhout, *A Philosophy of Software Design*, ch. 4 (deep modules).** An app gets its types from declarations it has
  already written. **Departure:** he would want comments and interfaces beside the code, and `sig/` is a second place to
  edit. Steep's inline form rejected `class << self` and classes built on `Data.define`, which the core uses throughout.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 20 (static analysis).** An analysis is used when
  it is quick, runs in the normal workflow and is rarely wrong. That is the case for running it on every pull request
  here, and for leaving each app to decide.

## Alternatives

1. **Do nothing.** Tests and runtime checks already catch these mistakes, but only when a line runs.
2. **Sorbet with RBS comments.** Much faster, and signatures sit beside the code. It relies on the experimental flags above,
   and would type the DSL through files in a second format, RBI.
3. **Ship signatures for the DSL and never check them.** Far less work, and editors still complete names. But nothing would
   stop the signatures from drifting away from the code.
4. **Let apps write their own signatures.** Every field would then be declared twice, and the two could disagree.

## Unresolved questions

None that block acceptance. What is left out is listed under "Left to later RFCs".

## Discussion

No comments yet.
