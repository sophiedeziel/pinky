# RFC 0036: Pinky refuses modules that use each other

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#523
- **Amends:** RFC 0016 ("Flows": two specs that use each other; "At the boundary": a spec that doesn't use the other
  module's spec), RFC 0035 (rule 5: modules that use each other)
- **History:** draft 2027-01-01 · discussion 2027-01-01 (revised 2027-01-01, after the first review)

## Summary

Two modules use each other when a flow of each one has a part of the other, directly or through other modules. Pinky
refuses that. `pnk check` reports it as a finding, with exit code 1. `pnk export tla` writes no spec for a module that is
in such a circle, with exit code 2. Both name the modules, and every flow that closes the circle, with its file and line.
The `Next:` line says which flows to move, and into which module, when one module can take them all. A spec that has
another module's records must also use that module's spec, when it is there: `pnk spec` refuses it otherwise, with exit
code 2, and says to export it again. So no spec holds a copy of another spec any more, and Pinky no longer has to
compare copies. The code that compared them goes.

## Motivation

**TLA+ lets no two files use each other.** SANY, its parser, stops with "Circular dependency among .tla files". RFC 0016
says that in that case "one of them writes the parts it needs". Since #462, both specs in a circle write a copy of what
they need from the other one, and Pinky compares each copy with the spec it came from. A spec exported before the spec
of a module that it needs has copies too, and is accepted when they agree.

**A copy of a spec can pass where the spec would fail.** The spec that has copies doesn't run the other module's real
actions. It runs `Neighbours_change`, which gives the other module's records any value that the copy tries and that
their rules allow. Three rounds of review, on a proposal to keep the copies, each found a new false pass:

1. a copy of the other module's rules that is stricter than that module's invariants;
2. a copy that tries fewer values for a field than the other spec tries (#521);
3. a copy that tries every value the other spec tries, and still misses a value that several steps reach: 1 ride, then
   2 more.

**It happens on `main` today, outside a circle too.** In the ferry company of RFC 0008, the desk sells passes. Its spec
was exported before the spec of `Passes`, so it has its own copy of passes. A person adds a rule of the desk, "a desk
never holds a pass with 3 rides or more". The app breaks it: a pass is sold with 1 ride, then topped up with 2.

| `spec/Desk.tla` | `pnk spec Desk` on `main` at `a824306` |
|---|---|
| exported before `spec/Passes.tla`, with copies | "no rule is broken, and every action ran, within 5 steps. TLC saw 104 states." Exit code 0. |
| exported again beside `spec/Passes.tla`, with `INSTANCE Passes` | "Under_three is broken, within 5 steps", by `Sell` then `Passes_TopUp` to 3 rides. Exit code 1. |

The app is that of Pinky's test for specs that connect (`pinky-tla/test/support/connected.rb`, without `Mall`). The rule
was added by hand to each `spec/Desk.tla`, as `Under_three`, and to its `.cfg`.

**In the four apps, one has a circle.** The to-do app has three modules that use each other, through three flows. Each
aggregate of the four apps was exported in two orders, by name and the reverse, each beside the specs exported before
it, on `main` at `a824306`: 68 exports. 4 of them have copies in a circle, all in the to-do app. None says `NOT
CONNECTED`, and none is refused. Before #462, 13 exports of the to-do app said `NOT CONNECTED` because of this circle.
RFC 0032 (not merged) also counted 3 exports of the social network, but those weren't a circle: a spec of `Posts`
exported before the spec of `Accounts` had a copy of it.

## Scope

**In scope:**
- what it means for one module to use another, and what a circle is;
- what `pnk check`, `pnk export tla` and `pnk spec` do with a circle, their exit codes and their messages;
- a spec that has another module's records and doesn't use that module's spec: refused when that spec is there;
- what the build removes from `main`.

**Out of scope:**
- **Events between modules.** Splitting a circle often means that one module reacts to another's events. Pinky has no
  such reaction: a module's events stay inside it (RFC 0004). This RFC doesn't add one.
- **A module without a spec.** A spec that has its records still writes their parts, and `Neighbours_change` for their
  other calls, as RFC 0016 says ("At the boundary"). Its values are those that the export tries, so a rule about those
  records is checked only for them, and the top of the file says that `Neighbours_change` may be too loose. There is no
  other spec to compare with, and this RFC doesn't change that.
- **A flow that touches nothing of its own module** (#186). It stays a flow that no spec has whole. Only what the export
  does when it changes records of a spec changes (rule 6).
- **Moving a flow for the app.** Pinky names the flows and the module. It doesn't edit the app's code.

**Follow up:** None. Building this is #522.

## Design

### Example

**A circle is found in the code, before any spec exists.** The ferry company's `Desk` sells passes, and its flows have
parts of `Passes`. Now `Passes` also opens a till when a pass is used at the desk:

```ruby
# app/passes/flows/open_desk.rb
module Passes
  class OpenDesk < Pinky::Flow
    part UseRide
    part Desk::OpenTill
  end
end
```

Today, `pnk check` passes, and both exports are written. The second one says, on `main` at `a824306`:

```text
Created spec/Passes.tla and spec/Passes.cfg. An export never writes over them, so from here they are yours.
Passes and Desk use each other, and TLA+ lets no two files use each other. So this file doesn't use spec/Desk.tla: it has its own copy of what it needs from there, and Pinky compares each copy with spec/Desk.tla.
Next: read spec/Passes.tla, and correct what isn't what you meant.
```

With this RFC, `pnk check` has a finding, and exit code 1. This is what it will say (not built, 2027-01-01):

```text
Desk and Passes use each other: a flow of each one has a part of another one.
  Desk::Ride (app/desk/flows/ride.rb:4) has a part of Passes: Passes::UseRide.
  Desk::Sell (app/desk/flows/sell.rb:4) has a part of Passes: Passes::SellPass.
  Passes::OpenDesk (app/passes/flows/open_desk.rb:4) has a part of Desk: Desk::OpenTill.
Next: move Passes::OpenDesk into Desk, so that Desk uses the others and none of them uses Desk. Then run pnk check again.
```

`pnk export tla Passes::Pass` writes nothing, with exit code 2. It says the same, after one line of its own:

```text
Passes can't have a spec yet. Desk and Passes use each other: a flow of each one has a part of another one.
  Desk::Ride (app/desk/flows/ride.rb:4) has a part of Passes: Passes::UseRide.
  Desk::Sell (app/desk/flows/sell.rb:4) has a part of Passes: Passes::SellPass.
  Passes::OpenDesk (app/passes/flows/open_desk.rb:4) has a part of Desk: Desk::OpenTill.
Next: move Passes::OpenDesk into Desk, so that Desk uses the others and none of them uses Desk. Then export Passes::Pass again.
```

The person moves the flow into `Desk`, as `Desk::OpenDesk`. Its callers then call `Desk.open_desk`. `Passes::UseRide` is
exposed to flows already, so nothing else changes. Both exports are then written, and the spec of `Desk` uses the spec of
`Passes` with `INSTANCE`.

These three outputs come from a throwaway script that reads the same declarations as `pnk export tla` does, on the
ferry app of Pinky's test for circles (`pinky-tla/test/support/connected.rb`, with `Passes::OpenDesk` added, and `Mall`
left out).

**The likely mistake is to keep a spec with copies.** Say that `spec/Desk.tla` was exported before `spec/Passes.tla`,
as in Motivation. `pnk spec Desk` refuses it, with exit code 2. This is what it will say (not built, 2027-01-01, written by
hand from that export, whose line 17 is `VARIABLES till, passes_pass`):

```text
spec/Desk.tla has records of Passes, and doesn't use spec/Passes.tla, so it checks its own copy of passes instead of what Passes does.
  spec/Desk.tla:17: passes_pass, the records of Passes::Pass.
Next: export Desk again into another folder, pnk export tla Desk::Till --to tmp/spec. Then put that file in the place of spec/Desk.tla, with what you changed there by hand.
```

*Pinky reads the modules' flows first, and writes a spec only for a module outside every circle.*

```mermaid
sequenceDiagram
  actor Person
  participant Pnk as pnk
  participant Code as app/
  participant Specs as spec/
  Person->>Pnk: pnk check, or pnk export tla Passes::Pass
  Pnk->>Code: read each flow's parts, and their modules
  Code-->>Pnk: Desk uses Passes, Passes uses Desk
  Pnk-->>Person: the circle, each flow with its file and line, and exit code 1 or 2
  Person->>Code: move Passes::OpenDesk into Desk
  Person->>Pnk: pnk export tla Passes::Pass, then Desk::Till
  Pnk->>Specs: write Passes.tla, then Desk.tla with INSTANCE Passes
  Pnk-->>Person: Created spec/Desk.tla, and exit code 0
```

### New names

| Name | Meaning | Source |
|---|---|---|
| **uses** | Module A uses module B when a flow of A has a part that is an operation of B. | RFC 0004: "A flow's part is the only place where one module names another, so the flows show every dependency between modules." |
| **circle** | Two or more modules that each use the others, directly or through other modules. | The dependency cycle of the acyclic dependencies principle (Martin, *Clean Architecture*). "Circle" is the plain word, and RFC 0016 already uses "use each other". |

### The rules

1. **Only a flow's part counts as a use.** A flow of `A` uses `B` when one of its parts is an operation of `B`, whether
   the operation creates, changes or reads. This is the only way that Pinky reads, and the only way that RFC 0004 lets
   one module name another:
   - Another module's aggregates, events and other constants are private, so the code can't name them.
   - A flow's rules see another module's records only through the reads that are its parts.
   - A call inside another call raises at runtime, as a `Pinky::Violation` with its `Next:` line
     (`pinky-core/lib/pinky/internal/current.rb`). So a guard, `decide` or `evolve` that calls another module fails its
     first call, in the check's search too.
   - An id of another module's record, such as `pass_id`, is not a use. It names a record, and never runs anything.
   - Code outside `app/` is plain Ruby (RFC 0013). Pinky doesn't read it, and it uses nothing in this sense.
2. **A circle is refused.** Pinky reads the uses of every module, and finds each group of modules that reach each
   other. Each group is one circle, reported once, with its modules in the order of their names.
3. **The message names every flow that closes the circle.** That is each flow of a module in the circle that has a part
   of another module in the circle. Each line gives the flow, its file and line, and those parts.
4. **The `Next:` line names a module that can take those flows, when there is one.** A module of the circle can take
   them when each flow that another module declares has a part of it. Moving them there ends the circle: that module
   then uses the others, and none of them uses it back. Each moved flow has a part of its new module, so none of them
   touches nothing of its own module (#186). When several modules can, the one with the fewest flows to move is named,
   then the first by name. The line also names the operations that a moved flow takes from its old module and that
   aren't exposed to flows yet. When no module can take them, the line says so, and gives the two ways that are left:
   take a part of another module out of one flow and keep only the record's id, or put the flows into a new module,
   with an aggregate that each of them changes.
5. **Where it is refused:**

   | Command | What it does with a circle | Exit code |
   |---|---|---|
   | `pnk check`, and `pnk check MODULE` for a module in the circle | reports it as a finding, runs the rest of the check, and writes no contract file, since the check didn't pass | 1 |
   | `pnk check MODULE` for a module outside every circle | nothing | as today |
   | `pnk export tla AGGREGATE` of a module in a circle | writes no file | 2 |
   | `pnk export tla` without a name (RFC 0035) | writes no spec for the modules in a circle, each with this message, and writes the others | 2 |
   | `pnk spec MODULE` | see rule 7 | 2 |

   A circle is a finding for `pnk check`: the check could answer, and the answer is no (RFC 0008). It is exit code 2 for
   the export, since no spec can be written that Pinky could connect.
6. **A module that uses a module in a circle still gets its spec.** The module in the circle has no spec, so this spec
   writes its parts, and `Neighbours_change` for its other calls, as for any module without a spec (RFC 0016, "At the
   boundary"). **And when Pinky can't connect a spec to another one that is there** (#186), the export writes no file,
   with exit code 2, instead of a file marked `NOT CONNECTED` with copies. Today that is a flow that touches nothing of
   its own module and changes records of that spec. None of the four apps has such a flow. The `Next:` line says to give
   the flow a part of its own module, or to move it into a module that it has a part of.
7. **A spec that has another module's records uses that module's spec, when it is there.** What counts is what the
   export copies for a module without a spec:
   - a variable for that module's records, such as `passes_pass` for `Passes::Pass`;
   - a part of that module written out, that is a definition named after it that ends in `_allowed` or `_after`, such
     as `Passes_UseRide_allowed`. `main` already refuses such a part when the other spec has no original of it.

   Any other definition named after that module is the spec's own, as on `main` today: `Passes_Note == 1` in
   `spec/Desk.tla` isn't refused (`pinky-tla/test/export_circles_test.rb`, lines 67 to 73). So is a
   definition that takes the other spec's part, such as `Passes_TopUp`, which is `Passes!TopUp` (RFC 0016). "Uses" means
   through `INSTANCE`, directly or through another spec that it uses. Otherwise `pnk spec` refuses it, with exit code 2,
   and names each such line. `pnk check` says the same when it compares the code with that spec, with exit code 2, as it
   does today for a spec that doesn't connect. **The `Next:` line says to export the spec again, and to put the new file
   in the place of the old one,** with what the person changed there by hand. Adding only the `INSTANCE` isn't enough:
   the old copies and `Neighbours_change` would stay, and Pinky refuses both beside a spec that is used. A change to
   the used spec's records has to go through that spec's parts (`Connection::Calls`, `calls.rb:493`), and
   `Neighbours_change` may only change records whose module has no spec (`calls.rb:707`). When the code has a circle,
   the message of rule 3 comes instead, since no export can be written then.
8. **A spec that has the records of a module without a spec is accepted,** as today (RFC 0016, "At the boundary"). It
   is refused once that module's spec is there, by rule 7.

### Back to the example

`Passes::OpenDesk` has a part of `Desk`, and `Desk::Ride` and `Desk::Sell` have parts of `Passes`, so `Desk` and `Passes`
are a circle (rules 1 and 2). All three flows close it (rule 3). `Desk` can take `Passes::OpenDesk`, since that flow has
`Desk::OpenTill` as a part. `Passes` could take the other two, but that is two flows to move, so `Desk` is named (rule 4).
`pnk check` has a finding, and the export writes nothing (rule 5). After the move, `Desk` uses `Passes` and `Passes` uses
nothing, so each spec is written in that order, and `spec/Desk.tla` uses `spec/Passes.tla`. A `spec/Desk.tla` that was
exported earlier, with its own copy of passes, is refused until it is exported again (rule 7). So the desk's rule of
Motivation is checked against what `Passes` really does, and TLC finds it broken.

### What the build removes

The build is #522 (label v0.1.0, implementation). It removes:

- **the copies in a circle:** `Export::Others#partners`, `Export.partners` and the note it writes ("… use each other,
  and TLA+ lets no two files use each other …"), and the path of `Export.of` that exports a spec in a circle
  (`pinky-tla/lib/pinky/internal/tla/export.rb`, lines 34 to 36);
- **the comparison of copies** with the other spec, from #462, #476 and #489: `Connection::Copies`
  (`connection/copies.rb`, 226 lines, with its 42 lines of signatures), its use in `Connection#problems`, which reads
  the other specs apart, and the refusal for a copy that differs in `Export::Connecting#refuse`;
- **the files marked `NOT CONNECTED`:** the note of `Export.notes` (`export.rb`, lines 68 to 80), and the write of a
  spec with copies when `Others#obstacle` finds something in the way (`export.rb:42`, `export/others.rb:63-68`), which
  becomes rule 6's refusal;
- **their tests:** `pinky-tla/test/export_circles_test.rb` (250 lines) and its recorded answers, and the cases of
  `connection_test.rb`, `export_connected_test.rb`, `export_beside_test.rb` and `pinky-cli/test/export_test.rb` that
  expect copies of a spec. Each is replaced by a test of the refusal, with its correct twin: the same app after the
  move;
- **the docs:** the two items about modules that use each other and about specs that can't be connected, in
  `docs/reference/pnk.md`.

It adds the rules above, and a test for each case of #521 and of Motivation: a spec with a copy of a spec that is there
is refused.

### What it costs

- **An app with a circle has to change its code.** `pnk check` fails until it does. In the to-do app, the circle is
  `People`, `Projects` and `Sections`, through `People::SignUp`, `Projects::CreateProject` and `Sections::AddSection`.
  Rule 4 names `Projects`: move `People::SignUp` and `Sections::AddSection` into it, and expose `People::MakePerson` and
  `Sections::MakeSection` to flows. That was tried on a copy of the app (see Trial): 23 files, 65 lines changed, most of them
  callers that now call `Projects.sign_up` and `Projects.add_section`. The app's 248 tests pass.
- **The public calls of the moved flows change.** `People.sign_up` becomes `Projects.sign_up`. That is a breaking change
  of the app's own contract, and the app's choice of names.
- **A module that another module naturally owns can end up in the wrong one.** `SignUp` reads as a flow of `People`.
  Rule 4 names the module that ends the circle with the fewest moves, not the one whose language fits. The person may
  pick another module, or a new one.
- **A spec exported too early must be exported again.** Its copies no longer count. In the 68 exports of Motivation,
  taken one at a time in the order of their names, 17 module specs outside the circle had the records of a module
  whose spec came later: 9 with the names in order, 8 in the reverse order. Rule 7 would refuse each of them once that
  spec is there. RFC 0035 exports the specs that others use first, so `pnk export tla` without a name writes none of
  these.
- **A spec written by hand is refused the same way.** The social network's own `spec/Posts.tla` has the records of
  `Accounts`, and no `INSTANCE`. It stays accepted while `Accounts` has no spec (rule 8). Once `spec/Accounts.tla` is
  there, the person replaces its connection to `Accounts` by hand: the `INSTANCE`, the calls of `Accounts!` parts and
  the actions of `Accounts` in `Environment`, in the place of its copies and `Neighbours_change`. A fresh export of
  `Posts` into another folder shows what to write.
- **A spec first, code later:** a person who writes two specs that have each other's records, before the code, gets the
  refusal of rule 7 on both. That is the same design problem, found earlier.

## Contract changes

- `pnk check`: a circle of modules is a finding, exit code 1 — *breaking*: an app with a circle passed until now. No
  release has been made, so there is nothing to deprecate (RFC 0001, RFC 0018). The first release notes say what to
  move.
- `pnk export tla`: a module in a circle gets no spec, exit code 2 — *breaking*: it was written, with copies.
- `pnk export tla`: a spec that Pinky can't connect to one that is there is refused, exit code 2 — *breaking*: it was
  written, marked `NOT CONNECTED`.
- `pnk spec`: a spec that has another module's records and doesn't use its spec, when it is there, is refused, exit code
  2 — *breaking*: it was accepted when its copies agreed (#462).

## Rule changes

- **Added:** two modules that use each other, directly or not, are refused.
- **Added:** a spec that has another module's records uses its spec, when it is there.
- **Removed:** the comparison of a copy with the other spec, and with its limits in the other `.cfg` (#462, #476, #489).
  Nothing that it checked is left unchecked: a spec that would have a copy is refused.

## Migration path

- **An app with a circle** moves the flows that rule 4 names, or takes another way from rule 4. A codemod isn't offered:
  which module a flow belongs in is a choice of the app's language, and the callers' calls change with it.
- **A spec with copies** is exported again into another folder. The new file takes the place of the old one, with what
  was changed there by hand. Adding only the `INSTANCE` to the old file isn't enough (rule 7).
- **An app without a circle and without such a spec** does nothing. Three of the four apps are in that case.

## Trial

**The to-do app, split on a copy** (at its commit `52c93b5`, with Pinky at `ff35e12` as the app pins it):

- `People::SignUp` moved into `Projects`, with `part People::MakePerson`. `Sections::AddSection` moved into `Projects`,
  with `part Sections::MakeSection`. `People` exposes `make_person` to flows, and `Sections` exposes `make_section`.
- Every caller, test and doc that named `People.sign_up` or `Sections.add_section` was changed by search and replace.
- The circle is gone: the throwaway script finds none, and rule 4's `Next:` line for the original is exactly this move.
- `rake test`: 248 runs, 651 assertions, 0 failures, as before the move.
- Every aggregate of the moved copy exported in two orders, each beside the specs exported before it, with Pinky's
  `main` at `a824306`: 24 exports, none refused, none with a copy of a spec or `NOT CONNECTED`. 11 use a spec written
  before them.
- `pnk check` with Pinky's `main` at `a824306`, before and after the move: "58 rules, 29 proved, 29 searched", and "The
  check passed", the same on both. Both then end with exit code 2 for the same reason: the app's own
  `spec/Attachments.tla` has lines that `pnk spec` asks to correct. That spec doesn't touch the circle.
- **The ferry app, after the move of the example:** the script finds no circle, and `pnk export tla Passes::Pass`, then
  `Desk::Till`, write both specs with exit code 0. `spec/Desk.tla` has `Passes == INSTANCE Passes WITH …`.

## Prior art

- **SANY,** TLA+'s parser, refuses a module that reaches itself by `EXTENDS` or `INSTANCE`: "Circular dependency among
  .tla files". That is why a spec can't use a spec that uses it.
- **Go:** "It is illegal for a package to import itself, directly or indirectly" (The Go Programming Language
  Specification, "Import declarations", read 2027-01-01). Go programs are split the same way: a third package that uses both,
  or an interface.
- **Packwerk,** Shopify's tool for packages in a Rails app: "The dependency graph within the package system also has to
  be acyclic" (`USAGE.md` in `Shopify/packwerk`, read 2027-01-01). So a Ruby app can already be held to this.
- **RFC 0032** (not merged) kept circles, with a copy in each spec, compared with the other spec. See Alternatives.

## Grounding

- **Martin, *Clean Architecture*, ch. 14, the acyclic dependencies principle.** The graph of dependencies between
  components has no cycle. A cycle is broken by a new component that both depend on, or by turning one dependency
  around. Rule 4's move is the first: the flows go to the module that uses the others. **Departure:** the book's other
  way, turning a dependency around through an interface, has no form in Pinky. A module can't call back into a module
  that uses it.
- **Evans, *Domain-Driven Design*, context map: customer/supplier.** Between two bounded contexts, one is upstream and
  the other downstream. A circle makes each one the other's customer, so neither can change first. Refusing it makes
  each relation one way.
- **Parnas, "On the Criteria To Be Used in Decomposing Systems into Modules".** Parnas also asks for a hierarchy of
  "uses" without loops, so that a system can be built, and checked, a level at a time ("Designing Software for Ease of
  Extension and Contraction", 1979). A spec that uses only the specs below it is checked that way.
- **Lamport, *Specifying Systems*,** as in RFC 0016: a spec is its initial states and its next-state relation. With
  `INSTANCE`, the other module's real actions are in that relation. A copy replaces them with `Neighbours_change`, which
  is why it checks less.

## Alternatives

1. **Keep circles with copies** (RFC 0032, #470, not merged). Each spec in a circle has its own copy of what it needs
   from the other, and Pinky compares each copy with the other spec. Three review rounds each found a new way that a
   copy gives a false pass: a stricter copy of the other module's rules; fewer values tried for its fields (#521); and,
   with every value tried, a value that several steps reach (round 3, `5dc7b9ef`). Each fix makes the comparison more
   complex, and the third has no small fix: the copy would have to cover what the other spec reaches, which only a run
   of TLC on that spec knows. Refusing circles removes the copies, and all three with them.
2. **Do nothing.** `main` keeps the copies and the false pass of Motivation.
3. **Refuse circles, and keep a compared copy for a spec exported too early.** Smaller for a person who exported in the
   wrong order. But the copy gives the false pass of Motivation, outside any circle, and the comparison code stays
   for that case alone. Exporting again gives the stronger `INSTANCE`.
4. **Exit code 2 for `pnk check`.** The check would stop before it runs anything. But the search and the proof can still
   answer, and they do for an app with a circle today. RFC 0008 gives 1 to "the check has a finding", as for a Ruby file
   that wasn't loaded (RFC 0011).
5. **Refuse a circle when the app loads**, as a wrong declaration. That would stop the app in production too, for a
   problem that only its specs have.
6. **Count only flows that change records.** A read part would then close no circle. But the spec of the module with
   the flow has the records it reads, so the specs would still use each other.

## Unresolved questions

None.

## Discussion

### First round

**chirp** approved at `2ac2e5b`, with no blocker, and two points that don't block. Both are taken:

- **Rule 7 went by the name alone,** so a definition such as `Passes_Note == 1` would have been refused, where `main`
  allows it as the spec's own. Rule 7 now counts only what the export copies: a variable for the other module's
  records, and a part of it written out (`…_allowed`, `…_after`).
- **"Copy in the `INSTANCE`" was too short.** The old copies and `Neighbours_change` would stay, and Pinky refuses both
  beside a spec that is used. The `Next:` line, the Migration path and the social network's case now say to take the
  fresh export in the place of the old file, or to replace the whole old connection.
