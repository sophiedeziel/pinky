# RFC 0011: How `pnk` finds an app

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#PRNUM
- **Amends:** RFC 0008 (`app.rb` joins the public surface)
- **History:** draft 2026-12-24 · discussion 2026-12-24

## Summary

An app has one entry file, `app.rb`, in its top folder. Loading it loads the whole app. Every `pnk` command that works
on an app starts there. The name is public surface, and it can't be configured.

## Motivation

RFC 0008 gives `pnk` four commands that work on an app, `check`, `explain`, `diff` and `console`, and says that an app
that doesn't load is exit code 2. It never says how `pnk` finds the app. `pnk console` is the first command to need an
answer, and every app will write that answer once and depend on it. It has to be settled before the first tag.

All four leads were asked while `console` was in review (#55), and all four want one entry file, on the public list.

## Design

| Name | Meaning |
|---|---|
| **entry file** | `app.rb`, in the app's top folder. Requiring it loads the whole app. |

**`pnk` loads the `app.rb` of the current folder.** It looks nowhere else, and no option or setting names another file.
An app's tests and its server can load the same file, so that they all run the same app.

**One entry file doesn't mean one file.** `app.rb` requires the others, usually one per module, and those can require
more:

```ruby
require "pinky"

require_relative "app/passes"
require_relative "app/crossings" # after Passes, because its flow names one of Passes' operations
```

The list is explicit because its order matters: a flow names another module's operations, so that module comes first.

### What `app.rb` must do

1. **Load every module.** `pnk` sees only what is loaded. A module left to Ruby's `autoload` isn't there yet, so no
   command sees it.
2. **Need nothing from outside:** no database, no network, no secret. A check has to give the same result on any
   machine (RFC 0008). Starting a server or opening a connection belongs in another file, which requires `app.rb`.
3. **Finish.** It doesn't raise, and it doesn't end the program.

### When it doesn't

| Case | What `pnk` does |
|---|---|
| There is no `app.rb` in the current folder | Exit code 2, with a `Next:` line: go to the app's folder, or create an app |
| Loading raises, or runs out of memory or stack | Exit code 2, with the error, its place and a `Next:` line |
| Loading ends the program, with `exit` or `abort` | Exit code 2, whatever code the app gave |
| A Ruby file under `app/` wasn't loaded | `pnk check` reports a finding, exit code 1, with a `Next:` line: require the file, or remove it |

**The app never decides `pnk`'s exit code.** An `exit` left in `app.rb` would otherwise end `pnk check` with 0 before
it had checked anything, and a script would read that as a pass.

**The last case is a check that checks nothing** (RFC 0007). The forgotten module may have tests that pass, because
they load it themselves. `app/` is where `pnk new` puts modules. An app may keep its files elsewhere, but this finding
only looks there.

**Two gaps to name.** `exit!` and `exec` end or replace the process at once, and Ruby lets nobody catch them. And `pnk`
can't tell that loading reached for the outside when that succeeds. On a machine without it, loading fails, and says
so.

## Contract changes

- `app.rb`: new, public — every command that works on an app starts from it. *Compatible.* Renaming it later, or
  looking elsewhere first, would be breaking.
- `pnk check`: a Ruby file under `app/` that wasn't loaded is a finding — a forgotten module must not look checked.
  *Compatible*: the command isn't built yet.

## Rule changes

None is removed or weakened. One is added to what `pnk check` reports: a file under `app/` that it never saw.

## Migration path

None: nothing is released. `pnk new` already creates `app.rb`.

## Prior art

- **The prototype** (`pinky-shop-sample` at `ed51252`; read for reasons, no code taken). Every process of the shop
  starts from `config/boot.rb`, and its comment says why: so that each gets the same app. Its console has several ways
  to boot (`vendor/pinky-cli/lib/pinky/cli/console.rb`): the boot file when it defines a certain constant, or else a
  store built from options, an environment variable or another configuration file. **Kept:** one file that everything
  starts from. **Changed:** one way to load an app, and that file opens nothing.
- **Rack's `config.ru`** is a file with a fixed name in the app's top folder, which `rackup` loads by default. It can
  be given another file.
- **Tried with `pnk console`** (#55). An `app.rb` that requires two modules, one of them split over files, shows both.
  With one left to `autoload`, only the other is there. Before the fix in that pull request, an `app.rb` with `exit 0`
  made `pnk` exit with 0.

## Grounding

- **Ousterhout, *A Philosophy of Software Design*, on configuration parameters (ch. 8).** An option that the tool could
  settle itself pushes a decision onto every user. No app has a reason to call this file something else.
- **Martin, *Clean Architecture*, "The Main Component" (ch. 26).** Main is the outermost detail: it knows every module,
  and no module knows it. **Departure:** his Main also builds what the app needs from outside. Here that is left to the
  file that starts a server, because a check has to load the app without it.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, Hyrum's Law (ch. 1).** Apps would depend on the
  name as soon as `pnk new` wrote it. So it is listed.

## Alternatives

1. **Do nothing.** The name would be public in fact, and missing from the list that says what is.
2. **A path that can be configured,** by an option or a settings file. The setting would then need a fixed name and
   place of its own. It can be added later without breaking an app.
3. **Load every file under `app/`.** Nobody could forget one. But the order would be implicit, and it matters.
4. **Look in the folders above too,** as Bundler does for a Gemfile. Convenient, and compatible to add later. Until
   someone asks, the current folder is the easier rule to explain.

## Unresolved questions

None that block acceptance.

## Discussion

### Before this RFC opened

The leads answered on #55, where `pnk console` first loaded `app.rb`.

- **storefront, chirp, tickoff and printfarm** all want `app.rb` on RFC 0008's list before the first tag.
- **chirp:** one entry file works at its size, about five modules with a few files each, if it is an entry point and
  not the only file. It prefers an explicit list to loading a folder, because of the order. Both are taken.
- **chirp:** a forgotten line would hide a module from the check, so warn about a file under `app/` that wasn't loaded.
  Taken as a finding, which fails the check: a warning that exits with 0 is what a script would miss.
- **printfarm:** an `app.rb` that ends the program must not decide `pnk`'s exit code. Taken, and fixed in #55.
