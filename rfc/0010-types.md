# RFC 0010: Types

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#43
- **Amends:** RFC 0008 (`pnk check` also writes signatures, and signatures join the public API)
- **History:** draft 2026-12-24 · discussion 2026-12-24 (revised after the first round of comments,
  2026-12-24) · accepted 2026-12-24 (merged as PR #43) ·
  amended 2026-12-25 by RFC 0015 (the established names) ·
  amended 2026-12-29 by RFC 0025 (old names stay in the generated signatures while they work)

## Summary
Steep is a tool that finds mistakes such as a mistyped name before the code runs. RBS is the file format it reads.
Nobody needs either to use Pinky.

Pinky's own code is type-checked by Steep, against RBS signatures kept in `sig/`. For an app, Pinky writes the
signatures of everything the app declares: its states, events, inputs, guards, rules and `decide`. An app that wants
its code type-checked runs Steep on them, and an app that doesn't loses nothing. No type tool is ever loaded in
production.

**The principle: "typed" is never a guarantee level.** A type says what a value is. A rule says what must stay true,
and only the levels of RFC 0004 say how strongly it holds.

## Motivation

Sophie asked for RBS and Steep, "for type safety, and potentially benefit from the tools for static analysis". RFC 0005
left the choice open until it could be tried on real core code. That code now exists, and types are cheapest while it
is small.

An app gains more than the core does. Take the ferry of RFC 0004, with a typing error in a guard:

```ruby
requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.pasengers <= sailing.places_left }
```

Today this fails at the first call that reaches the guard. Ruby can't see it earlier, and an editor can't either,
because no line of the app defines the method `passengers`: `field` does, when the app loads. Pinky knows what was
declared, so Pinky can say.

## Design

### Names

| Name | Meaning |
|---|---|
| **signature** | The RBS declaration of a class or a method: what it takes and what it returns. |
| **generated signatures** | The signatures Pinky writes from what an app declares. |
| **escape** | A place where the core tells Steep to stop checking: `untyped` in a signature, or an assertion in the code. |

### The core

- **Steep checks it, at its strictest preset,** from the first pull request. A library's signatures are in its own
  `sig/`.
- **Every escape has a written reason** beside it. Some are honest: a caller's input can be anything until it is
  judged.
- **`rake types` runs the check,** and Pinky's checks on a pull request run it. A type error refuses the pull request,
  as a failing test does. It also prints how many escapes the core has, so that a review sees the number grow.
- **Steep and RBS are development tools.** The core keeps no runtime dependency (RFC 0005). Their exact versions are
  pinned, because a new version can find new errors in unchanged code.

### An app

**A passing `pnk check` writes the generated signatures,** as it writes the contract files (RFC 0008): one file per
module, in the app's `sig/pinky/`. Nobody edits them, and the same code gives the same file. `pinky-cli` holds the
generator. It only writes text, so it doesn't need the rbs gem. Each file starts with a line that says what wrote it
and that it isn't edited by hand. A file whose content hasn't changed isn't written again.

**A check that passes means the signatures match the code.** Suppose a field is removed and a guard still reads it.
Against yesterday's file, Steep would find nothing wrong. So when every rule passes but a file on disk differs from
what Pinky would write, `pnk check` writes the new one and fails that run, as a lockfile check does. Its `Next:` line
says to review the change and run it again. A file left by a module that is gone counts as different too, and is
removed. A file that is missing is written, and fails nothing. An app runs Steep after `pnk check`, so that Steep never
reads an old picture of the app.

For example, `Sailing` gains a field, and every rule still passes:

```ruby
class Sailing < Pinky::Aggregate
  field :capacity, Integer
  field :aboard, Integer
  field :bikes, Integer # new
  # The rest is left out.
end
```

Its signature in `sig/pinky/crossings.rbs` then gains a reader, among other lines:

```rbs
attr_reader bikes: Integer
```

Steep runs last, so it always reads signatures that match the code. On 2026-12-29, `pnk check` doesn't write them yet.
This is what it will do after that change:

```mermaid
sequenceDiagram
  actor Dev as Developer
  participant Check as pnk check
  participant Sig as sig/pinky/
  participant Steep
  Dev->>Check: run it
  Check->>Sig: compare with what Pinky would write
  Sig-->>Check: one file differs
  Check->>Sig: write the new one
  Check-->>Dev: exit code 1. Next: review the change, and run it again
  Dev->>Check: run it again
  Check-->>Dev: nothing differs: exit code 0
  Dev->>Steep: check the app's code
  Steep->>Sig: read the signatures
  Steep-->>Dev: the lines that don't fit them
```

| Declared | Generated |
|---|---|
| a state's or an event's fields | a reader for each, and the arguments of `new` and `with` |
| `evolve` | for each event's line, the state and the event its block receives, and the state it returns |
| `input` | a reader for each input |
| `deprecated_by` | the old name too, for as long as the code has it (RFC 0025) |
| `requires`, `ensures`, `invariant` | what the block receives, and that it returns `true` or `false` |
| `emits` | what `decide` takes, and that it returns a list of those events |

**A method the app writes itself is left out,** such as `places_left`. Pinky can't know what it returns, and declaring
a method twice is an error in RBS. The app writes its signature in a file of its own, beside the generated one. Steep
names each method that lacks one.

**Types are optional for an app.** `pnk check` doesn't run Steep and never fails on a type error. A missing signature
matters only to an app that runs Steep. An app that wants the check adds Steep to its own development tools, and
decides when it runs. The generated files are written either way, so that an editor can use them.

### What types don't say

- **They are not a guarantee level.** Neither a contract file nor a report counts a typed rule as proved, searched or
  checked. `accept:` can't name types.
- **They replace no check at runtime.** Input is still judged on every call, and a block that returns neither `true`
  nor `false` is still a violation. An app without Steep is protected as before.
- **They don't see limits.** `min: 1` is not part of a type, so `Integer` is all that Steep knows of `passengers`.
  Limits are checked at runtime, and searched or proved by verification. A passing type check says nothing about them.

### Public API

Two entries join RFC 0008's list, both provisional in v0.1.0 like its other formats:

- **the signatures of the public DSL,** which the gem ships in `sig/`. Those under `Pinky::Internal` ship too, because
  the others refer to them, and they stay internal;
- **where the generated signatures are written, and that they are RBS.** Their content follows the app's own code.

### Order of work

Core signatures come first, in one pull request. Generated signatures are a second issue, also for v0.1.0, and it waits
for `pnk check`. Code written before this RFC is accepted gets its signatures afterwards.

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
- `pnk check`: exit code 1 when a signature file on disk was out of date — an old file could hide a type error.
  *Compatible*, for the same reason.
- `sig/` in each gem: new, provisional — an app's signatures refer to Pinky's. *Compatible.*

## Rule changes

None. Types add no guarantee level and lower none.

## Migration path

None is needed. An app that wants types adds Steep, points it at its `sig/`, and writes the signatures of its own
methods.

## Prior art

**The prototype** (`pinky-shop-sample` at `125f690`, `docs/design/types.md`; read for reasons, no code taken) chose
Sorbet, with RBS written in comments.

- **Kept:** types are generated from declarations, committed, and never loaded in production.
- **Changed:**
  - **The tool.** Its RBS mode needed two flags marked experimental (F1), and had no type for a symbol literal such as
    `:draft` (F3).
  - **Where field types come from.** It inferred them from the states its checker had reached (§7), because fields
    declared no type. Pinky's do (RFC 0008), so they are simply read.
- **Better there:** speed. It checked 11,300 lines in 0.14 s (F13).

**A throwaway spike** (Steep 2.2.0, RBS 4.4.0, Ruby 3.4.4, one Mac) covered 8 of the core's files, 396 of its 959
lines, and a small ferry app.

| Question | Result |
|---|---|
| Can the core's metaprogramming be typed? | Yes. 14 errors at the strictest preset became 0 by changing 16 lines, with three escapes in the code. All 98 tests still passed. None of the 14 was a real bug. |
| Do generated signatures find mistakes? | All 13 planted in the ferry app were found: names mistyped in guards, rules and `evolve`, a missing field, a wrong event, a wrong `decide`, a number returned as a verdict. The signature of `places_left` was supplied by hand. |
| How long does a check take? | About 1.5 s for the core's 8 files, and 2.0 to 2.3 s for 2,400 lines of app code |
| How long does generating take? | About 1 ms for the ferry app's module, and 3 to 4 ms for 50 copies of it, with a throwaway generator |
| Does it run without a network? | Yes, in the sandbox that Pinky's checks use |

It shows that the approach holds, on part of the core. The other files haven't been tried.

## Grounding

- **Martin, *Clean Architecture*, the dependency rule.** Signatures and their tools sit outside the core, and the
  core's code doesn't know them. That is why they are not a runtime dependency.
- **Ousterhout, *A Philosophy of Software Design*, ch. 4 (deep modules).** An app gets its types from declarations it
  has already written. **Departure:** he would want comments and interfaces beside the code, and `sig/` is a second
  place to edit. Steep's inline form rejected `class << self` and classes built on `Data.define`, which the core uses
  throughout.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 20 (static analysis).** An analysis is used
  when it is quick, runs in the normal workflow and is rarely wrong. That is the case for running it on every pull
  request here, and for leaving each app to decide.

## Alternatives

1. **Do nothing.** Tests and runtime checks already catch these mistakes, but only when a line runs.
2. **Sorbet with RBS comments.** Much faster, and signatures sit beside the code. It relies on the experimental flags
   above, and would type the DSL through files in a second format, RBI.
3. **Ship signatures for the DSL and never check them.** Far less work, and editors still complete names. But nothing
   would stop the signatures from drifting away from the code.
4. **Let apps write their own signatures.** Every field would then be declared twice, and the two could disagree.

## Unresolved questions

None that block acceptance. What is left out is listed under "Left to later RFCs".

## Discussion

### First round

All four leads approve, at `22fc6bb`, and name no blocker. tickoff marked its comment as final.

**All four** accept generated files in their reviews and writing the signatures of their own methods. None wants `pnk
check` to fail on a type error: it stays about rules. storefront, chirp and printfarm will run Steep in their own
checks.

**printfarm (lead):**
- A removed field could leave a guard type-checking against an old file. Taken: `pnk check` fails when a file on disk
  differs from what it would write.
- Count the core's escapes in the output of `rake types`. Taken.

**storefront (lead):**
- Write a file only when it changes. Taken, and chirp supports it.
- Say that limits are checked at runtime, searched or proved, and never typed. Taken, and chirp supports it.
- When money arrives, give it a real signature, never `untyped` or `Float`. Noted for the RFC on money.

**tickoff (lead):**
- Start each generated file with a line that says what it is. Taken.
- Say that a missing signature is harmless to an app that doesn't run Steep. Taken, and the guide will repeat it.
- Say what Steep and RBS are before using the words. Taken, at the top of the Summary.

**chirp (lead):**
- Say how long generating takes. Taken: measured, in Prior art.
- Give each row of a listing its id and its named fields. Noted with "Types for flows and listings".

**The maintainer:** failing on a stale file and writing it only when the check passes would leave an app stuck, with no
way to get a new file. So the run that finds the difference writes the file and fails, and the next one passes.
