# RFC 0013: How an app's files are laid out

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#87
- **Amends:** RFC 0011 (Pinky loads the files under `app/`, not a list in `app.rb`), RFC 0008 (`Pinky.load_app` and the
  layout join the public surface)
- **History:** draft 2026-12-25 · discussion 2026-12-25

## Summary

Each module gets a page, `app/passes.rb`, that says what it shows to others, and a folder, `app/passes/`, with one small
file per concept. The folder a file is in says its kind. `app.rb` calls `Pinky.load_app(__dir__)`, and Pinky loads every
module's files in the order of their kinds, so nobody writes or maintains that order. A file that Pinky can't place stops
the app from loading, with the reason.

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
| **module's page** | `app/<module>.rb`. It says what the module shows to others. |
| **kind** | What a file defines: events, an aggregate, an operation, a flow or a listing. |
| **`Pinky.load_app(folder)`** | Loads every Ruby file under the folder's `app/`, in the order of their kinds. |

### The layout

```text
app.rb
app/
  limits.rb                 # numbers that modules share, if there are any
  passes.rb                 # the module's page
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
```

**The module's page** is the one a reviewer opens first. It holds `extend Pinky::Module`, `exposes`, `offers`, and the
limits that only this module uses. The rest of the module is in its folder.

```ruby
# A ferry company sells passes with prepaid rides.
module Passes
  extend Pinky::Module
  exposes :issue, :show_pass
  offers :use_rides
end
```

**Every other file** opens the module again, and defines one class:

```ruby
module Passes
  class ShowPass < Pinky::Operation
    reads Pass
    answers :rides_left
  end
end
```

- **A file is named after its class,** the way a call is (RFC 0008): `ShowPass` is in `show_pass.rb`. The kind's folder
  isn't part of the class's name. It is `Passes::ShowPass`, as today.
- **A rule lives with what it protects.** Invariants and the machine are in the aggregate's file. An `ensures` is in the
  file of its operation or flow.
- **A module's events share one file.** An event is a name and a few fields. The aggregate's `evolve` reads them
  together, and so does whoever asks what can happen in this module. They are also what stored history must keep
  reading, so a change to any of them shows in one place.
- **A folder exists once it has a file.** A module without flows has no `flows/`.
- **Shared limits are in `app/limits.rb`,** as constants of a plain Ruby module: `Limits::MOST_PASSENGERS`. The file is
  optional, and it is the only one under `app/` that belongs to no module. So no Pinky module can be called `Limits`.

**Plain Ruby that has no kind** can sit beside the one class that uses it, in the same file. If several modules use it,
it goes outside `app/`, for example in `lib/`, and `app.rb` requires it before it calls `load_app`.

### Loading

```ruby
require "pinky"

Pinky.load_app(__dir__)
```

Pinky loads one kind at a time, **across all modules**:

1. `app/limits.rb`
2. every module's page
3. every module's events
4. every module's aggregates
5. every module's operations
6. every module's flows
7. every module's listings

**So modules need no order between them.** When the flow in `Crossings` loads, every operation of `Passes` is already there.
Two modules can even use each other's operations, which no list of whole modules could order.

**Within one kind, order never matters,** because no concept names another of its own kind while it loads. Pinky goes by
name, so that every machine does the same.

**Everything is loaded at once.** Nothing waits for its first use, so RFC 0011's rule on `autoload` holds by itself.

### A file in the wrong place

**The folder decides, and Pinky checks it against the class.** The folder is known before the file runs, which is when the
order is needed. Once everything is loaded, Pinky compares each class with its place. Any mismatch raises:

| Case | What Pinky says |
|---|---|
| `passes/operation/issue.rb`: no such kind, or a folder without its module's page | It can't place the file, and which places there are |
| `ShowPass`, an operation, in `aggregates/` | Move it to `app/passes/operations/show_pass.rb` |
| `Issue` in `isue.rb`, an event outside `events.rb`, or two operations in one file | Move it to the file it belongs in |
| A file that names something of a later kind, often because its folder is too early in the order | The file, the constant, and the kinds loaded so far |
| A file that doesn't define what its name says, such as an empty one | The class it should define |
| `exposes` or `offers` a name that no file defines | The class to define, or the name to correct |

**This replaces most of RFC 0011's finding, and is stricter.** That finding is for a forgotten line in `app.rb`, and
only `pnk check` was to report it. There is no line to forget now. What can go wrong is a file that Pinky can't place,
and it stops the tests, the server and every `pnk` command (exit code 2: the app doesn't load).

**The finding stays for the rest:** an `app.rb` that doesn't call `load_app`, and requires files itself. It is plain
Ruby, so it still loads, and `pnk check` is still to report any Ruby file under `app/` that it left out. `pnk new` and
the guide teach only `load_app`.

**A gap to name:** Ruby lets any file open a class again. An invariant added to `Pass` from an operation's file loads, and
Pinky doesn't notice. The rule still counts, but a reader won't find it where it should be.

### `app.rb`

It loads the libraries the app needs, then calls `load_app`. It no longer lists files or modules. The rest of RFC 0011 holds:
its name, that loading it loads the whole app, that it needs nothing from outside, and that it finishes.

### `pnk new`

It creates this layout: `app.rb` with `load_app`, the page `app/passes.rb`, and under `app/passes/` one file of events, one
aggregate and three operations. Today, `app/passes.rb` holds all of it in 53 lines. There is no `limits.rb`, since one module
shares nothing.

### Zeitwerk and Rails

**The layout doesn't follow Zeitwerk,** the loader that Rails uses, and doesn't have to. Zeitwerk expects
`passes/operations/issue.rb` to define `Passes::Operations::Issue`. Following it would put the kind in every name, as in
`part Passes::Operations::UseRides`, and nobody in the domain says that.

A Rails app can keep its Pinky app in a folder of its own, with its own `app.rb` and `app/`, and tell Rails' loader to
ignore it. `load_app` takes a folder for that reason. Reloading code while a server runs is left to later.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Other kinds, such as pages or jobs | Each comes with its own RFC, which gives it a folder and a place in the order. An unknown folder is refused today, so a new name can't clash with an app's. |
| Modules inside modules, such as `Harbour::Crossings` | Nobody has asked for them. `load_app` takes only modules at the top of `app/`. |
| An `events/` folder for a module with very many | Nobody has asked for it. It can be added beside `events.rb`. |
| Where tests go | Pinky doesn't load them, so nothing depends on it. The guide can suggest `test/<module>/`. |
| Reloading, and a library for Rails | It takes a first Rails app to judge them by. |

## Contract changes

- `Pinky.load_app`: new, public — Pinky loads an app's files, so that no app keeps an order by hand. *Compatible.*
- The layout: new, public — the folder names, the file names, `events.rb` and `limits.rb`. `load_app` depends on them.
  *Compatible.* Renaming a folder later would be breaking.
- `app.rb`: calls `load_app` instead of listing files — the list was where mistakes were made. *Compatible*: one that
  requires its files still loads.
- `pnk new`: creates the new layout — every app copies what it creates. *Compatible.*

## Rule changes

None is removed or weakened. One is stronger: with `load_app`, a file under `app/` that Pinky can't place stops every command
and the tests, where only `pnk check` was to report it.

## Migration path

**Nothing breaks on the day an app updates Pinky.** The work comes when it switches to `load_app`, which accepts the whole
layout or nothing:

1. Move each class to its file. Leave `extend Pinky::Module`, `exposes`, `offers` and the module's own limits on its page.
2. Move shared limits to `app/limits.rb`, and any other Ruby that has no kind out of `app/`.
3. Replace the requires in `app.rb` with `Pinky.load_app(__dir__)`.
4. Run the tests. Each error names the file and where it goes.

No class is renamed and no call changes, so tests that load `app.rb` stay as they are. There is no codemod: the files
are few, and the errors lead the way.

## Prior art

- **The prototype** (`pinky-shop-sample` at `62a5b22`; read for reasons, no code taken) has a folder per module, then
  one per kind, and loads kind by kind across modules (`docs/guides/conventions.md`, §2).
  - **Kept:** that order. It needs none between modules.
  - **Changed: one concept, one file.** There, an order's state, its machine and its invariants are three files in three
    folders (88, 23 and 101 lines). Here they are one, because they change together.
  - **Changed: one operation per file.** `app/sales/operations/orders.rb` holds nine, in 254 lines, and the file's name
    gives none of them.
- **Rails** sorts by kind first: `app/models`, `app/controllers`. One feature is then spread over the whole tree.
- **Hanami** divides an app into slices, each with its own folders inside, such as `actions/`. Module first and kind
  second is the same choice. **Changed:** a slice's folders are in its classes' names, and ours aren't.
- **Tried in a sketch,** which is in the pull request: the ferry company of RFC 0008 in this layout.
  - It loads, and its flow works across modules.
  - It also loads with the files of each kind in reverse order.
  - Loaded in plain alphabetical order, it fails at its first aggregate, which can't find its event.
  - Every case in the table of wrong places raises.
  - Zeitwerk refuses the layout. Told to skip the kinds' folders in names, it still refuses `events.rb`.

## Grounding

- **Parnas, "On the Criteria To Be Used in Decomposing Systems into Modules".** Divide by the decisions likely to
  change, not by the steps of the processing. So modules come first, and what changes together shares a file: an
  aggregate with its rules. **Departure:** the folders inside a module follow kinds, which hide no decision. They are
  there for the reader and the loader. The module is still the only boundary, and the kind is in no name.
- **Evans, *Domain-Driven Design*, "Modules" (ch. 5).** Modules should tell the story of the domain, and their names
  belong to its language. He warns against packaging by technical role that pulls one concept's code apart. So `ls app`
  lists the domain's own words, and one concept is never split over kinds.
- **Ousterhout, *A Philosophy of Software Design*, "Define errors out of existence" (ch. 10).** A wrong order can't be
  written, because there is nowhere to write it. **Departure:** he also warns against many shallow pieces. These files
  are small, but they aren't boundaries: the module's page stays the one interface.

## Alternatives

1. **Do nothing.** Each app would split its files its own way, or not at all.
2. **Each module's page requires its files, in order.** Explicit, and plain Ruby. But the order is then written by hand
   in every module, and modules still need one between them.
3. **No kind folders:** `passes/issue.rb`, with the kind taken from the class. Nobody could pick the wrong folder. But
   Pinky would have to run a file to learn when to run it. It could load each file when its name is first used, and
   guess the constant from the file's name. That needs exceptions for names like `SMSSent`, and makes the order depend
   on the code. The folders also answer "what can this module do?" at a glance.
4. **Kinds first:** `app/operations/passes/`. The order would be plain to see, and every module scattered.
5. **One file per event.** The most regular. But a module with ten events gets ten files of about five lines, and
   `evolve` is read beside all of them.
6. **Report a misplaced file only in `pnk check`,** as RFC 0011 does. The tests would pass without the file.

## Unresolved questions

1. **Do events share one file?** The alternative is one file each.
2. **Is there Ruby under `app/` that has no kind,** and that would be worse off beside its class or outside `app/`?

## Discussion

### Before this RFC opened

On #76:

- **Sophie (decider)** asked for the split, and for the framework to load the files in order. Taken.
- **tickoff, chirp and storefront (leads)** agree on a folder per module, a file per concept, the module's file as its
  table of contents, and `pnk new` creating it. Taken.
- **storefront:** a rule lives next to what it protects, and shared limits have one home. Taken. It would keep the order
  between modules explicit. Not taken: loading kind by kind leaves no such order to write.
- **tickoff:** events can sit together. Taken. chirp's example has one file each, so it is the first open question.
- **chirp:** constants must stay private when a module is split. They do: Pinky makes each one private as it is defined,
  in any file. A class written as `class Passes::Issue` doesn't find `Pass`, so the guide shows only the nested form.
