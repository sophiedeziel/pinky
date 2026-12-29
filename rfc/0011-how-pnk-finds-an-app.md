# RFC 0011: How `pnk` finds an app

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#57
- **Amends:** RFC 0008 (`app.rb` joins the public API)
- **History:** draft 2026-12-24 · discussion 2026-12-24 (revised after the first round of comments,
  2026-12-24) · accepted 2026-12-24 (merged as PR #57) ·
  amended 2026-12-25 by RFC 0013 (how an app's files are laid out) ·
  amended 2026-12-25 by RFC 0015 (the established names)

## Summary

An app has one entry file, `app.rb`, in its top folder. Loading it loads the whole app. Every `pnk` command that works
on an app starts there. The name is part of the public API, and it can't be configured.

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

**One entry file doesn't mean one file.** `app.rb` asks Pinky to load the others, which are laid out as RFC 0013 says:

```ruby
require "pinky"

Pinky.load_app(__dir__)
```

Order matters, since a flow names another module's operations. Pinky takes care of it (RFC 0013).

`pnk` loads one file, `app.rb`, and that file loads the rest. Here, someone types `pnk check`:

```mermaid
sequenceDiagram
  actor Dev as Developer
  participant Pnk as pnk
  participant App as app.rb
  participant Pinky as Pinky.load_app
  Dev->>Pnk: pnk check
  alt there is no app.rb in the current folder
    Pnk-->>Dev: exit code 2, with a Next: line
  else there is one
    Pnk->>App: load it
    App->>Pinky: the app's folder
    Pinky-->>App: every file under app/ is loaded
    App-->>Pnk: finished
    Note over Pnk: Checks every module that is loaded.
    Pnk-->>Dev: what it found, and pnk's own exit code
  end
```

### What `app.rb` must do

1. **Load every module.** `pnk` sees only what is loaded. A module left to Ruby's `autoload` isn't there yet, so no
   command sees it. `Pinky.load_app` loads them all.
2. **Need nothing from outside:** no database, no network, no secret. A check has to give the same result on any
   machine (RFC 0008). Starting a server or opening a connection belongs in another file, which requires `app.rb`.
3. **Finish.** It doesn't raise, and it doesn't end the program.

### When it doesn't

| Case | What `pnk` does |
|---|---|
| There is no `app.rb` in the current folder | Exit code 2, with a `Next:` line: go to the app's folder, or create an app |
| Loading raises, or runs out of memory or stack | Exit code 2, with the error, the app's own file and line before any of Pinky's, and a `Next:` line |
| The app ends the program with `exit` or `abort`, while it loads or later, from any thread | Exit code 2, whatever code the app gave |
| `Pinky.load_app` finds a file in the wrong place under `app/` (RFC 0013) | Loading raises, so exit code 2, as above |
| A Ruby file under `app/` wasn't loaded, because `app.rb` requires its files itself | `pnk check` reports a finding, exit code 1, with a `Next:` line: require the file, or remove it |

**The app never decides `pnk`'s exit code,** during the whole command and in every thread. `pnk` does its work, then
exits with its own code. An `exit` left in `app.rb`, or in a thread that it started, would otherwise end `pnk check`
with 0 in the middle of its work, and a script would read that as a pass.

**The last case is a check that checks nothing** (RFC 0007). The forgotten module may have tests that pass, because
they load it themselves. `app/` is where `pnk new` puts modules. An app may keep its files elsewhere, but this finding
only looks there. If an app ever needs a deliberate exception, it must look like `accept:`: one line with a reason,
never a silent pattern of file names. None is built now.

**Two gaps to name.** `exit!` and `exec` end or replace the process at once, and Ruby lets nobody catch them. And `pnk`
can't tell that loading reached for the outside when that succeeds. On a machine without it, loading fails, and says
so.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Hooks for libraries: commands, loading, configuration | It takes a library that needs them to judge them by (Alternatives 5). |

## Contract changes

- Exit code 2: also when the app ends the program before the command is done — otherwise a check that never finished
  could read as a pass. *Compatible.*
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
   RFC 0013 does it, in an order that Pinky knows from the folders.
4. **Look in the folders above too,** as Bundler does for a Gemfile. Convenient, and compatible to add later. Until
   someone asks, the current folder is the easier rule to explain.
5. **A registry for libraries, like Rails' Railties.** A library in the app's bundle would add its own `pnk` commands,
   hooks around loading, and configuration, and the app would write no code for it. Not now: `pinky-cli` is the only
   library, so the shape of the hooks would be a guess, and a public hook is the costliest thing to change (Hyrum's
   Law). RFC 0008 keeps the store's interface internal until a second store exists, for the same reason. It is
   compatible to add later: `app.rb` stays the place where the app's own code loads, and libraries hook around it. It
   gets its own RFC with the first adapter library, for the web or MCP.

## Unresolved questions

None that block acceptance. What is left out is listed under "Left to later RFCs".

## Discussion

### Before this RFC opened

The leads answered on #55, where `pnk console` first loaded `app.rb`.

- **storefront, chirp, tickoff and printfarm** all want `app.rb` on RFC 0008's list before the first tag.
- **chirp:** one entry file works at its size, about five modules with a few files each, if it is an entry point and
  not the only file. It prefers an explicit list to loading a folder, because of the order. Both are taken.
- **chirp:** a forgotten line would hide a module from the check, so warn about a file under `app/` that wasn't loaded.
  Taken as a finding, which fails the check: a warning that exits with 0 is what a script would miss.
- **printfarm:** an `app.rb` that ends the program must not decide `pnk`'s exit code. Taken, and fixed in #55.

### First round

All four leads approve, at `3463b65`, name no blocker, and mark their comments as final.

**Both questions of the pull request** have the same answer from all four. A file under `app/` that wasn't loaded is a
finding, and `app.rb` needs nothing from outside. storefront, chirp and printfarm will each start their servers from
another file that requires it.

**printfarm (lead):**
- A thread that `app.rb` starts can call `exit` after loading, in the middle of a check. Taken: the rule covers the
  whole command and every thread. It was tried, and it can be guaranteed for `exit` and `abort`. `exit!` and `exec`
  stay the gap.
- Its stronger form, a finding for a thread that outlives loading, isn't taken: the exit code is safe without it.

**tickoff (lead):**
- Show the app's own file and line before any of Pinky's. Taken.

**chirp (lead):**
- A deliberate exception to the finding should look like `accept:`. Taken as a constraint on later work.

**Sophie (decider):**
- Asked whether something similar to Railties was considered. Answered in Alternatives 5.
