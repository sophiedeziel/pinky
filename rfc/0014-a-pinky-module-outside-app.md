# RFC 0014: A Pinky module outside `app/`

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#91
- **Amends:** RFC 0013 (a Pinky module outside its file under `app/` is one more file in the wrong place, and `test/`
  gets a meaning)
- **History:** draft 2026-12-25 · discussion 2026-12-25 (revised after the first round of comments,
  2026-12-25) · accepted 2026-12-25 (merged as PR #91) ·
  amended 2026-12-25 by RFC 0015 (the established names, PR #109)

## Summary

A Pinky module that has no file of its own under `app/`, such as one in `lib/shipping.rb`, stops the app from loading,
with the reason and what to do. This holds before and after `Pinky.load_app`. Only a test may make a module of its own,
in a file under the app's `test/`.

**The module's file** is `app/<module>.rb`, beside the module's folder, such as `app/passes.rb` for `Passes`: it holds
`extend Pinky::Module`, `exposes`, and the plain Ruby that the module's classes share
([RFC 0013](0013-how-an-apps-files-are-laid-out.md), "New names").

## Motivation

RFC 0013 checks every file under `app/`, and every class of a module that has its file there. A whole module defined
elsewhere gets neither check. It loads, it can be called, and nothing says that its files are out of place. The print
farm's lead found this while reviewing the code for RFC 0013 (#89).

It is a likely mistake. `lib/` is where a beginner first puts something shared, and the module's rules would go there
with it. "Every module has its file under `app/`" would then be true only of the modules that Pinky happened to look at.

## Design

**One more case of a file in the wrong place** (RFC 0013), and like the others it ends with a `Next:` line:

| Case | What Pinky says | `Next:` |
|---|---|---|
| A Pinky module outside its file, such as `Shipping` in `lib/shipping.rb` | The file that makes it one, and the module's file | Write `module Shipping` in `app/shipping.rb`, and put its classes in `app/shipping/` |
| A Pinky module inside another one, such as `Passes::Rides` | The same, and that modules can't be nested yet | Make it a module of its own: `module Rides` at the top level, in `app/rides.rb` |

- **What makes a module Pinky's is `extend Pinky::Module`,** so the module's file has to say it. One that only requires
  `lib/shipping.rb` is refused.
- **Repeating that line elsewhere is allowed,** for a module whose file says it. It changes nothing.
- **A Pinky module inside another one is refused too.** It can't have a file under `app/`, since RFC 0013 leaves modules
  inside modules to later.

**Modules made after `load_app` are refused as well,** at the line that extends them. Otherwise a file that `app.rb`
requires next would escape the check. While `load_app` runs, Pinky only notes each module and its file, and it checks
them all at the end.

For example, someone writes a module in `lib/shipping.rb`:

```ruby
module Shipping
  extend Pinky::Module
end
```

And `app.rb` requires it:

```ruby
require "pinky"
require_relative "lib/shipping"

Pinky.load_app(__dir__)
```

The app doesn't load, and says why:

```text
lib/shipping.rb makes Shipping a Pinky module, and Shipping's file is app/shipping.rb.
Next: write module Shipping in app/shipping.rb, with extend Pinky::Module, and put its classes in app/shipping/. A module that only tests use goes in a file under test/.
```

The module is refused whenever it is loaded, and only the moment differs. Here, `app.rb` requires `lib/shipping.rb`
before `load_app`, as above, or after it:

```mermaid
sequenceDiagram
  participant App as app.rb
  participant Lib as lib/shipping.rb
  participant Pinky
  alt required before load_app
    App->>Lib: require
    Lib->>Pinky: extend Pinky::Module
    App->>Pinky: load_app
    Note over Pinky: Loads every file under app/, then checks<br/>that each module has its file there.
    Pinky-->>App: raises. Next: write module Shipping in app/shipping.rb
  else required after load_app
    App->>Pinky: load_app
    Pinky-->>App: the app is loaded
    App->>Lib: require
    Lib->>Pinky: extend Pinky::Module
    Pinky-->>Lib: raises at that line, with the same Next:
  end
```

**Plain Ruby outside `app/` is still allowed,** before or after `load_app`, as RFC 0013 says. It may call the modules.

**A test may make a module of its own,** for example to bring the search to a state in one call. So a Pinky module in
a file under `test/`, in the app's top folder, is left alone. No other folder has this exception. This is the first
meaning Pinky gives to the name `test/`. It still loads nothing from there.

**Two gaps to name:**

- **`app.rb` can require a file under `test/`.** A module made there is part of the app, and Pinky doesn't notice.
  The same goes for a module that such a file opens first and that a file in `lib/` extends later, since Ruby gives the
  first place as the one that defines it.
- **An app that doesn't call `load_app` gets no such check,** as with the rest of RFC 0013's layout.

## Contract changes

- `Pinky.load_app`: refuses a Pinky module that has no file under `app/`, then and later — so that every module's layout
  is checked. *Breaking*: an app with such a module loads today. Nothing is released, and none of the four apps has one.
- `test/`: new, public — the one other folder where a Pinky module may be. *Compatible.* Renaming it later would be
  breaking.

## Rule changes

None is removed or weakened. One is stronger: with `load_app`, every Pinky module outside `test/` has its file under
`app/`.

## Migration path

Give the module its file and its folder under `app/`, as in RFC 0013's own migration. A module that only tests use moves
to a file under `test/`. The four apps have nothing to do.

## Trial

The code is in #94. On copies of the three apps that use `load_app`, every test passes unchanged: the social network's
52, the print farm's 31 and the to-do app's 15. The print farm's include a search test that makes its own module.

## Prior art

- **RFC 0013** already refuses a class added to a module after `load_app`. This does the same for a whole module.

## Grounding

- **Evans, *Domain-Driven Design*, "Modules" (ch. 5).** Modules tell the story of the domain. If one can sit outside
  `app/`, `ls app` leaves out a part of that story.
- **Ousterhout, *A Philosophy of Software Design*, "Define errors out of existence" (ch. 10).** **Departure:** this
  adds an error. Loading the module from `lib/` would need no error, but would give a module two homes.

## Alternatives

1. **Do nothing, and name the gap,** as RFC 0013 does for a class that is opened again. A reader would then have to
   know that a module may be missing from `app/`.
2. **Report it only in `pnk check`.** The tests and the server would run with a module that nobody placed.
3. **No exception for tests.** Simpler, but a search test that makes its own module would stop working, and that
   module has no place in `app/`.
4. **A mark on the module instead of a folder,** such as a second line under `extend Pinky::Module`. It would work in
   any folder. But it is a new public name, and an app's own module could carry it to escape the check.
5. **Allow any module made by a file outside the app's folder.** Libraries may need this one day. None makes a Pinky
   module today, so it can wait for one that does.

## Unresolved questions

None. The first round of comments closed the one this RFC opened with: `test/` is the only exception.

## Discussion

### Before this RFC opened

On #90:

- **chirp (lead):** refuse it. Its own `lib/` only calls modules, so it loses nothing, and a beginner's rules would
  otherwise escape the check unnoticed. Taken.
- **printfarm (lead):** refuse it, and name the file in the message. Taken. A test that makes its own module must keep
  working, by its folder or by a mark. Taken, by its folder.

### First round of comments

All four leads approve, name no blocker, and mark their comments as final.

**Decided: `test/` is the only exception.** This RFC opened with that question, and all four leads agree. A module made
in `spec/` or `bench/` is refused.

- **Sophie (decider)** asked what "page" means, a word this RFC took from RFC 0013 without saying so, and whether Ruby
  uses it. It doesn't: Pinky made it up. Her rule: use official names when they exist, since too much jargon of our own
  hides the concepts. Taken. No official name was found for this file, so both RFCs, and Pinky's messages, now say "the
  module's file", in plain words.
  - Zeitwerk, the loader Rails uses, calls the module an "explicit namespace", defined in an "ordinary file". Its
    "namespace file" is another one, inside the folder.
  - RubyGems says "main file" only for a whole gem.
- **printfarm (lead):** the exception is for a module that is defined under `test/`, not for one that a helper there
  extends. That is what the Design says, and the code now follows it.
- **tickoff and chirp (leads),** on the code: a module inside another one was told to get a file under `app/`, which it
  can't have. Taken, as a row of its own in the table.
- **chirp:** an app that keeps its tests in `spec/` needs a line in the guide. Left to the guide.
