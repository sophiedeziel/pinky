# RFC 0013: How an app's files are laid out

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#87
- **Amends:** RFC 0011 (Pinky loads the files under `app/`, not a list in `app.rb`), RFC 0008 (`Pinky.load_app` and the
  layout join the public API)
- **History:** draft 2026-12-25 · discussion 2026-12-25 (revised after the first round of comments,
  2026-12-25) · accepted 2026-12-25 (merged as PR #87) ·
  amended 2026-12-25 by RFC 0014 (a Pinky module outside `app/`) ·
  amended 2026-12-25 by RFC 0015 (the established names, PR #109) ·
  amended 2026-12-28 by RFC 0016 (the folder `spec/`) ·
  amended 2026-12-29 by RFC 0021 (a shared constant left in one class's file) · corrected that row (PR #286) ·
  amended 2027-01-01 by RFC 0036 (two modules that use each other don't load)

## Summary

Each module has its file, `app/passes.rb`, that says what it shows to others, and a folder, `app/passes/`, with one
small file per concept. The folder a file is in says what it defines. `app.rb` calls `Pinky.load_app(__dir__)`, and
Pinky loads every module's files in a fixed order, the same for every app, so nobody writes or maintains that order. A
file that Pinky can't place stops the app from loading, with the reason.

## Motivation

Sophie asked for it in #76: modules are huge files, and an app should be split "in a convention of smaller files split by
concept". The apps' own numbers there, after only a few features:

| App | Module files, in lines |
|---|---|
| to-do | 131 (14 classes) and 141 (17 classes) |
| shop | 144 and 108 |
| social network | 174 |

Every new feature lands in the middle of one of them, and finding out what a module can do means reading all of it.

Splitting them brings back a problem that one file hides: **order matters**. An aggregate names its events, an operation
names its aggregate, and a flow names operations, often another module's. RFC 0011 left that order to a list of requires in
`app.rb`. With ten files per module, that list is long, and each new file is a chance to get it wrong. Sophie, in #76: it is
"a strong point for letting the framework load the files in a specific order and not let new devs make mistakes".

This comes before the first tag, because every app copies the layout that `pnk new` creates.

## Design

### New names

| Name | Meaning |
|---|---|
| **the module's file** | `app/<module>.rb`, beside the module's folder. It says what the module shows to others, and holds the plain Ruby its classes share. |
| **`Pinky.load_app(folder)`** | Loads every file under the folder's `app/`, in the order given under "Loading". |

### The layout

```text
app.rb
app/
  limits.rb                 # numbers that modules share, if there are any
  passes.rb                 # the module's file
  passes/
    events.rb               # all its events
    aggregates/pass.rb      # Pass, its invariants, its machine and its evolve
    operations/issue.rb     # Issue, with its guards and its ensures
    operations/show_pass.rb
    operations/use_rides.rb
  crossings.rb
  crossings/
    events.rb
    aggregates/sailing.rb
    operations/board.rb
    flows/board_with_pass.rb           # BoardWithPass, with its ensures
    listings/sailings_with_room.rb
spec/                       # what Crossings must do, if it has a spec (RFC 0016). Never loaded.
  CrossingsRequirements.tla # what the business needs
  Crossings.tla             # the actions that keep it true
  Crossings.cfg             # the values to try
```

**The module's file** is the one a reviewer opens first. It holds `extend Pinky::Module`, `exposes`, and the plain Ruby
that the module's classes share. The rest of the module is in its folder.

```ruby
# A ferry company sells passes with prepaid rides.
module Passes
  extend Pinky::Module
  exposes :issue, :show_pass
  exposes :use_rides, to: :flows

  RIDES = { min: 1, max: 100 } # the limits of a field, for the inputs of Issue and UseRides

  # Read by the invariant of Pass and by the guard of UseRides, so that the two can't drift apart.
  def self.enough_rides?(pass, rides) = rides <= pass.rides_left
end
```

**What the module's classes share goes in the module's file:** a limit, a predicate that an invariant and a guard both
use, a group of fields, a table such as a machine's moves, or a helper written as a module method. That file loads
before the modules' events and classes, so they all find it there. Without a shared home, each file would get its own
copy, and a guard could stop matching the invariant it keeps.

- **The module's file holds what the module's classes use, never code that needs them.** None of them is loaded yet when
  it runs. A constant there that names `Pass` stops the load. A method that only names it when called does load, so for
  those the boundary is a convention.
- **Constants in the module's file are private,** as everywhere in a module. A module method isn't: other modules can
  call it. A helper that must stay inside goes in a plain Ruby module in that file, whose name is private.

**Every other file** opens the module again, and defines one class:

```ruby
module Passes
  class ShowPass < Pinky::Operation
    reads Pass
    answers :rides_left
  end
end
```

- **A file is named after its class,** the way a call is (RFC 0008): `ShowPass` is in `show_pass.rb`. The folder, such
  as `operations/`, isn't part of the class's name. It is `Passes::ShowPass`, as today.
- **The folder follows what the class is, not who may call it.** An operation that is only a part of a flow, and isn't
  exposed at all, still goes in `operations/`.
- **A rule lives with what it protects.** Invariants and the machine are in the aggregate's file. An `ensures` is in the
  file of its operation or flow.
- **A module's events share one file.** An event is a name and a few fields. The aggregate's `evolve` reads them
  together, and so does whoever asks what can happen in this module. They are also what stored history must keep
  reading, so a change to any of them shows in one place.
- **A folder exists once it has a file.** A module without flows has no `flows/`.
- **Shared limits are in `app/limits.rb`,** as constants of a plain Ruby module: `Limits::MOST_PASSENGERS`. The file is
  optional, and it is the only one under `app/` that belongs to no module. So no Pinky module can be called `Limits`.

**Plain Ruby that isn't an event, an aggregate, an operation, a flow or a listing** has three homes, depending on who
uses it:

| Used by | Where it goes |
|---|---|
| One class | Beside it, in the same file |
| Several classes of one module | The module's file |
| Several modules, or code outside the modules | Outside `app/`, for example in `lib/`. `app.rb` requires it |

Code in `lib/` can be required before or after `load_app`. What the modules use while they load comes before. What names
the modules while it loads, such as a constant or a `Data.define` over a module's fields, comes after. The guide's
example shows the second, since it is the one that fails in the wrong place.

### Loading

```ruby
require "pinky"

Pinky.load_app(__dir__)
```

Pinky loads one place at a time, **across all modules**:

1. `app/limits.rb`
2. every module's file, such as `app/passes.rb`
3. every module's events
4. every module's aggregates
5. every module's operations
6. every module's flows
7. every module's listings

For example, `app/crossings/flows/board_with_pass.rb` names an operation of the other module, and requires nothing:

```ruby
module Crossings
  class BoardWithPass < Pinky::Flow
    part Passes::UseRides, rides: :passengers
    part Board
    # Its ensures is left out.
  end
end
```

Pinky goes through the places in order, across both modules of the ferry company, and compares classes with their places
at the end:

```mermaid
sequenceDiagram
  participant App as app.rb
  participant Pinky as Pinky.load_app
  participant Files as Files under app/
  App->>Pinky: the app's folder
  Pinky->>Files: limits.rb
  Pinky->>Files: crossings.rb and passes.rb
  Pinky->>Files: the events.rb of both modules
  Pinky->>Files: both aggregates/, then both operations/
  Pinky->>Files: flows/: BoardWithPass finds Passes::UseRides
  Pinky->>Files: listings/
  Note over Pinky: Compares each class with its place.
  alt every class is in its place
    Pinky-->>App: the app is loaded
  else one isn't
    Pinky-->>App: raises, with a Next: line
  end
```

**So modules need no order between them.** When the flow in `Crossings` loads, every operation of `Passes` is already there.
Two modules could load with each other's operations, which no list of whole modules could order, but Pinky bans
two modules that use each other (RFC 0036).

**Within one place, order never matters today:** no aggregate names another aggregate while it loads, no operation names
another operation, and so on. Pinky still fixes one, so that every machine does the same: the files' paths, compared
byte by byte.

**A gap to name: typed ids will break this.** They are planned after v0.1.0. An aggregate could then name another
aggregate in a field while it loads, and an event could name an aggregate, which loads later. The RFC that adds them has
to say how such a name is found.

**A file runs once.** Pinky uses `require`, so a file that a test or `app.rb` has already required isn't run again, and no
guard is declared twice. It is still checked like the others. If it was required too early and names
something that wasn't loaded yet, Ruby has already raised.

**Everything is loaded at once.** Nothing waits for its first use, so RFC 0011's rule on `autoload` holds by itself.

### A file in the wrong place

**The folder decides, and Pinky checks it against the class.** The folder is known before the file runs, which is when
the order is needed. Once everything is loaded, Pinky compares each class with its place: its module, what it is and its
name. Any mismatch raises, and every message ends with a `Next:` line:

| Case | What Pinky says | `Next:` |
|---|---|---|
| `passes/operation/issue.rb`: no such place | It can't place the file | Move it to one of the module's places, which it lists: `events.rb`, `aggregates/`, `operations/`, `flows/`, `listings/` |
| `passes/operations/admin/issue.rb`: a folder inside `operations/` | The same | The same |
| A folder without its module's file | The same | Write the module's file, `app/passes.rb`, or move this one to a module's folder |
| `issue.rb.orig` or `issue.RB`: not an `.rb` file | The same | Remove it, or move it out of `app/` |
| `ShowPass`, an operation, in `aggregates/` | The class, and the file that defines it | Move it to `app/passes/operations/show_pass.rb` |
| `Issue` in `isue.rb`, an event outside `events.rb`, or two operations in one file | The same | Move it to the file it belongs in |
| `Issue` in the module's file itself | The same | Move it to `app/passes/operations/issue.rb` |
| `Passes::Issue` in `crossings/operations/`, in a file that opens the other module | The same | Move it to `app/passes/operations/issue.rb` |
| A file that names something not loaded yet, often because its folder is too early in the order | The file, the constant, and what was loaded so far | Move the class to the place for what it is, by its path. If it is there already, correct the name |
| A file that names a constant which a file of the module's folder assigns (RFC 0021) | The file, the constant, and what was loaded so far | Move it from that file to the module's file, `app/passes.rb`. RFC 0021 has two cases that differ: several files assign it, or its value names a class |
| `class Passes::Issue`, which doesn't find `Pass` | The same | Open the module, then the class |
| A file that doesn't define what its name says, such as an empty one | The class it should define | Define it, or remove the file |
| `exposes` a name that no file defines, with or without `to: :flows` | The name | Define the class, or correct the name |
| A Pinky module outside its file, such as `Shipping` in `lib/shipping.rb` (RFC 0014) | The file that makes it one, and the module's file | Write `module Shipping` in `app/shipping.rb`, and put its classes in `app/shipping/` |

**Hidden files are ignored,** those whose name starts with a dot. Otherwise the `.DS_Store` that macOS leaves in a folder
would stop the app.

**The file that defines a class** is the one where its constant is first assigned, as Ruby's
`Module#const_source_location` reports it. So a class can be built by a helper in the module's file, as long as its own
file assigns it: `RecordOffline = recording(:offline)`. If the helper calls `const_set` itself, the class counts as
defined in the module's file.

**This replaces most of RFC 0011's finding, and is stricter.** That finding is for a forgotten line in `app.rb`, and
only `pnk check` was to report it. There is no line to forget now. What can go wrong is a file in the wrong place,
and it stops the tests, the server and every `pnk` command (exit code 2: the app doesn't load).

**The finding stays for the rest:** an `app.rb` that doesn't call `load_app`, and requires files itself. It is plain
Ruby, so it still loads, and `pnk check` is still to report any Ruby file under `app/` that it left out. `pnk new` and
the guide teach only `load_app`.

**A gap to name:** Ruby lets any file open a class again. An invariant added to `Pass` from an operation's file loads, and
Pinky doesn't notice. The rule still counts, but a reader won't find it where it should be.

### `app.rb`

It loads the libraries the app needs, calls `load_app`, then requires the code that needs the loaded modules, if there is
any. It no longer lists the files under `app/`. The rest of RFC 0011 holds: its name, that loading it loads the whole app,
that it needs nothing from outside, and that it finishes.

### `pnk new`

It creates this layout: `app.rb` with `load_app`, the module's file `app/passes.rb`, and under `app/passes/` one file of
events, one aggregate and three operations. Today, `app/passes.rb` holds all of it in 53 lines. There is no `limits.rb`,
since one module shares nothing.

### Zeitwerk and Rails

**The layout doesn't follow Zeitwerk,** the loader that Rails uses, and doesn't have to. Zeitwerk expects
`passes/operations/issue.rb` to define `Passes::Operations::Issue`. Following it would put the folder in every name, as
in `part Passes::Operations::UseRides`, and nobody in the domain says that.

A Rails app can keep its Pinky app in a folder of its own, with its own `app.rb` and `app/`, and tell Rails' loader to
ignore it. `load_app` takes a folder for that reason. Reloading code while a server runs is left to later.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Other things a file could define, such as pages or jobs | Each comes with its own RFC, which gives it a folder and a place in the order. An unknown folder is refused today, so a new name can't clash with an app's. |
| A place for app code that reads and decides nothing, such as a timeline, a feed or a report | It lives outside `app/` for now. Listings with an order and pages come first, since much of this code may then become a listing. |
| Typed ids | They come after v0.1.0, and need names that are found after loading (see "Loading"). |
| Modules inside modules, such as `Harbour::Crossings` | Nobody has asked for them. `load_app` takes only modules at the top of `app/`. |
| An `events/` folder for a module with very many | Nobody has asked for it. It can be added beside `events.rb`. |
| Where tests go inside `test/` | Pinky doesn't load them. Only the name `test/` counts, for a test's own modules (RFC 0014). The guide can suggest `test/<module>/`. |
| Reloading, and a library for Rails | It takes a first Rails app to judge them by. |

## Contract changes

- `Pinky.load_app`: new, public — Pinky loads an app's files, so that no app keeps an order by hand. *Compatible.*
- The layout: new, public — the folder names, the file names, `events.rb` and `limits.rb`. `load_app` depends on them.
  *Compatible.* Renaming a folder later would be breaking.
- `app.rb`: calls `load_app` instead of listing files — the list was where mistakes were made. *Compatible*: one that
  requires its files still loads.
- `pnk new`: creates the new layout — every app copies what it creates. *Compatible.*

## Rule changes

None is removed or weakened. One is stronger: with `load_app`, a file in the wrong place under `app/` stops every command
and the tests. Before, only `pnk check` was to report one that wasn't loaded.

## Migration path

**Nothing breaks on the day an app updates Pinky.** The work comes when it switches to `load_app`, which accepts the whole
layout or nothing:

1. Move each class to its file. In it, open the module, then the class: `module Tasks`, and `class CreateTask` inside it.
   Never write `class Tasks::CreateTask`, which doesn't find the module's other names. Leave `extend Pinky::Module`,
   the `exposes` lines and the plain Ruby that the module's classes share in the module's file.
2. Move the limits that modules share to `app/limits.rb`, and other code that isn't part of one module out of `app/`.
3. Replace the requires of files under `app/` in `app.rb` with `Pinky.load_app(__dir__)`. Code that names the modules
   while it loads is required after it.
4. Run the tests. Each error names the file and where it goes.

No class is renamed and no call changes, so tests that load `app.rb` stay as they are. Pinky ships no codemod, since the
errors lead the way. The guide may link a small script that splits a module, such as the 40 lines used for the trial under
Prior art.

## Prior art

- **The prototype** (`pinky-shop-sample` at `62a5b22`; read for reasons, no code taken) has a folder per module, then
  one for each thing a file can define, and loads them one after the other across modules (`docs/guides/conventions.md`,
  §2).
  - **Kept:** that order. It needs none between modules.
  - **Changed: one concept, one file.** There, an order's state, its machine and its invariants are three files in three
    folders (88, 23 and 101 lines). Here they are one, because they change together.
  - **Changed: one operation per file.** `app/sales/operations/orders.rb` holds nine, in 254 lines, and the file's name
    gives none of them.
- **Rails** sorts by what a class is first: `app/models`, `app/controllers`. One feature is then spread over the whole
  tree.
- **Hanami** divides an app into slices, each with its own folders inside, such as `actions/`. Module first, and what
  the class is second, is the same choice. **Changed:** a slice's folders are in its classes' names, and ours aren't.
- **Tried in a sketch,** which is in the pull request: the ferry company of RFC 0008 in this layout.
  - It loads, and its flow works across modules.
  - It also loads with the files of each place in reverse order.
  - Loaded in plain alphabetical order, it fails at its first aggregate, which can't find its event.
  - Every case in the table of wrong places raises, and hidden files don't.
  - A predicate and a field's limits in the module's file serve an invariant, a guard and two inputs.
  - A file required before `load_app` runs once.
  - Zeitwerk refuses the layout. Told to skip those folders in names, it still refuses `events.rb`.
- **Tried on a whole app:** the social network, at `edb538d`, split into this layout and loaded with the first version of
  that sketch. Its lead reports the results on the pull request.
  - Its 4 modules, 467 lines, became the 4 modules' files and 35 others. The largest has 23 lines.
  - All 52 tests pass, unchanged, and the search reports the same as before the split.
  - It also loads with the files of each place in reverse order.
  - Three times, a class was put in the wrong file, and each error named the right one.
  - The four `require_relative` lines in its `app.rb`, with comments on their order, are gone.

## Grounding

- **Parnas, "On the Criteria To Be Used in Decomposing Systems into Modules".** Divide by the decisions likely to
  change, not by the steps of the processing. So modules come first, and what changes together shares a file: an
  aggregate with its rules. **Departure:** the folders inside a module follow what a class is, which hides no decision.
  They are there for the reader and the loader. The module is still the only boundary, and the folder is in no name.
- **Evans, *Domain-Driven Design*, "Modules" (ch. 5).** Modules should tell the story of the domain, and their names
  belong to its language. He warns against packaging by technical role that pulls one concept's code apart. So `ls app`
  lists the domain's own words, and one concept is never split over several folders.
- **Ousterhout, *A Philosophy of Software Design*, "Define errors out of existence" (ch. 10).** A wrong order can't be
  written, because there is nowhere to write it. **Departure:** he also warns against many shallow pieces. These files
  are small, but they aren't boundaries: the module's file stays the one interface.

## Alternatives

1. **Do nothing.** Each app would split its files its own way, or not at all.
2. **Each module's file requires the others, in order.** Explicit, and plain Ruby. But the order is then written by hand
   in every module, and modules still need one between them.
3. **No folders inside a module:** `passes/issue.rb`, with its place in the order taken from the class. Nobody could
   pick the wrong folder. But Pinky would have to run a file to learn when to run it. It could load each file when its
   name is first used, and guess the constant from the file's name. That needs exceptions for names like `SMSSent`, and
   makes the order depend on the code. The folders also answer "what can this module do?" at a glance.
4. **What the class is first, then the module:** `app/operations/passes/`. The order would be plain to see, and every
   module scattered.
5. **One file per event.** The most regular. But a module with ten events gets ten files of about five lines, and
   `evolve` is read beside all of them. In the social network, the four `events.rb` have 8 to 20 lines, and a file each
   would add 12 files of 3 to 6 lines.
6. **Report a misplaced file only in `pnk check`,** as RFC 0011 does. The tests would pass without the file.
7. **A `shared.rb` in the module's folder,** for what its classes share. The module's file would hold only the
   interface. But it already loads before them, so this adds a file and a step in the order for nothing new.
8. **Refuse a file that was required before `load_app`.** `require` already runs it once, and the checks still cover it, so
   there is nothing left to protect.

## Unresolved questions

None. The first round of comments closed both: a module's events share one file, and the plain Ruby that its classes
share goes in the module's file.

## Discussion

### Before this RFC opened

On #76:

- **Sophie (decider)** asked for the split, and for the framework to load the files in order. Taken.
- **tickoff, chirp and storefront (leads)** agree on a folder per module, a file per concept, the module's file as its
  table of contents, and `pnk new` creating it. Taken.
- **storefront:** a rule lives next to what it protects, and shared limits have one home. Taken. It would keep the order
  between modules explicit. Not taken: loading kind by kind leaves no such order to write.
- **tickoff:** events can sit together. Taken. chirp's example had one file each, so it was an open question.
- **chirp:** constants must stay private when a module is split. They do: Pinky makes each one private as it is defined,
  in any file. A class written as `class Passes::Issue` doesn't find `Pass`, so the guide shows only the nested form.

### First round of comments

**All four leads** approve. storefront, tickoff and chirp name no blocker, and mark their comments as final. printfarm
names one. tickoff, chirp and printfarm want one `events.rb` per module, and storefront raises no objection.

**printfarm (lead):**
- **Its blocker:** some Ruby without a kind is shared by several kinds of one module: predicates used by invariants and
  guards, a group of fields, the table of a machine's moves. Neither home in the first version fits, and the likely result
  is a copy that drifts. Taken: it goes in the module's file. This closes the second open question.
- Six cases that the table of wrong places left out. Taken: a class in the module's file, a file that opens another
  module, a file that isn't `.rb`, a deeper folder, byte order, and a file that was already required.
- For that last one, it asked that `load_app` refuse the file. Not taken: see Alternatives 8.
- Say how Pinky knows which file defines a class. Taken.
- Typed ids will break "order never matters". Taken, as a gap under "Loading".

**storefront (lead):**
- A helper that several of a module's classes use, such as the shop's shipping fee, goes in the module's file as a
  module method. Taken, with printfarm's point.

**tickoff (lead)** placed all 31 classes of the to-do app on paper, each on the first try.
- The migration should warn against `class Tasks::CreateTask`. Taken, and the error says so too.
- Two errors didn't say what to do. Taken: every one has a `Next:` line.
- Say that the folder follows the kind, not who may call it. Taken.
- It has no Ruby without a kind.

**chirp (lead)** tried the layout on its whole app (see Prior art).
- It changed its position on events, with the sizes of its own files: one `events.rb` is right. This closes the first open
  question.
- Its timeline reads two modules' listings, so code in `lib/` may have to come after `load_app`. Taken: both orders are
  allowed.
- Name a kind for such code as later work. Taken.
- It supports printfarm's blocker, since its own modules' files already hold shared Ruby, and adds a boundary: that file
  holds what the kinds share, not code that needs them. Taken.
- The guide could link a script that splits a module. Taken, as an option.

### After it was accepted

- **Sophie (decider),** on RFC 0014 (#91): use official names when they exist, and not too much jargon of our own. This
  RFC called `app/<module>.rb` "the module's page", a word that Pinky made up. No official name was found for it, so it
  is now "the module's file", in plain words. Only the name changed, here and in Pinky's messages.
