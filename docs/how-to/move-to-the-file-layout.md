# Move an app to the file layout

This page takes an app that keeps each module in one file, and splits it into one small file per class. Pinky then
loads the files in the right order, so `app.rb` no longer lists them.

No class is renamed and no call changes. Pinky accepts the whole layout or none of it, so the app won't load until you
have moved every module. Do it on a branch.

The example is a ferry company with two modules. `Passes` sells passes with prepaid rides, and `Crossings` boards
passengers.

| Before | After |
|---|---|
| `app.rb` | `app.rb` |
| `lib/limits.rb` | `app/limits.rb` |
| `lib/departures.rb` | `lib/departures.rb` |
| `app/passes.rb` | `app/passes.rb`<br>`app/passes/events.rb`<br>`app/passes/aggregates/pass.rb`<br>`app/passes/operations/issue.rb`<br>`app/passes/operations/show_pass.rb`<br>`app/passes/operations/use_rides.rb` |
| `app/crossings.rb` | `app/crossings.rb`<br>`app/crossings/events.rb`<br>`app/crossings/aggregates/sailing.rb`<br>`app/crossings/operations/board.rb`<br>`app/crossings/operations/schedule.rb`<br>`app/crossings/operations/show_sailing.rb`<br>`app/crossings/flows/board_with_pass.rb`<br>`app/crossings/listings/sailings_with_room.rb` |

## 1. Move each class to its file

A class goes in its module's folder, in the place for what it is:

| Class under | Goes in |
|---|---|
| `Pinky::Event` | `events.rb`, with all the module's other events |
| `Pinky::Aggregate` | `aggregates/` |
| `Pinky::Operation` | `operations/`, even if only a flow uses it |
| `Pinky::Flow` | `flows/` |
| `Pinky::Listing` | `listings/` |

Name the file after the class: `ShowPass` goes in `show_pass.rb`. In the file, open the module, then the class. This is
the whole of `app/passes/operations/show_pass.rb`:

```ruby
module Passes
  class ShowPass < Pinky::Operation
    reads Pass
    answers :rides_left
  end
end
```

A rule moves with the class it is written in. So do the comment above the class, and plain Ruby that only this class
uses. If your files start with `# frozen_string_literal: true`, repeat that line at the top of each new file: Ruby
applies it to one file at a time.

**What stays is the module's file,** such as `app/crossings.rb`. It keeps `extend Pinky::BoundedContext`, `exposes` (what
anyone may call), `exposes …, to: :flows` (what only flows may use), and the plain Ruby that several of the module's
classes share. Any module's flow may use an operation exposed to flows, and calling it on its own is refused:

```ruby
# The same company boards passengers on sailings.
module Crossings
  extend Pinky::BoundedContext
  exposes :schedule, :board_with_pass, :show_sailing, :sailings_with_room

  PLACES = { min: 1, max: Limits::MOST_PASSENGERS } # the limits of a field, in Schedule and in Board
end
```

`PLACES` stays because both `Schedule` and `Board` use it. The module's file loads before the module's classes, so it
can't name one of them while it loads.

## 2. Move the code that belongs to no module

- **Limits that several modules share** go in `app/limits.rb`, as constants of a plain Ruby module:

  ```ruby
  module Limits
    MOST_PASSENGERS = 50
  end
  ```

- **Any other plain Ruby** goes outside `app/`, for example in `lib/`. It may call your modules. Don't define a Pinky
  module there: each one has its file under `app/`
  ([RFC 0014](../../rfc/0014-a-pinky-module-outside-app.md)). A module that only a test uses may stay in a file under
  `test/`.
- **Any file that isn't Ruby** goes outside `app/` too. Pinky ignores hidden files, such as `.DS_Store`.

## 3. Let Pinky load the files

Do this once every class has moved. Until then, the app won't load: Pinky refuses a class that is still in its module's file.

Before, `app.rb` listed the files, in an order you had to get right:

```ruby
require "pinky"

require_relative "lib/limits"
require_relative "app/passes"
require_relative "app/crossings" # after passes: its flow uses Passes::UseRides
require_relative "lib/departures"
```

Replace every `require` of a file under `app/` with one call:

```ruby
require "pinky"

Pinky.load_app(__dir__)

require_relative "lib/departures"
```

**Modules need no order between them.** Pinky loads the operations of every module before any flow, so the flow in
`Crossings` finds `Passes::UseRides`.

**Require the code in `lib/` after `load_app`,** so that it finds your modules. The exception is code that your modules
use while they load: require that before.

## 4. Load the app, then run the tests

`pnk console` loads the app, and shows a loading error without Ruby's long backtrace. It comes in the gem `pinky-cli`:

```sh
bundle exec pnk console
```

If a file is in the wrong place, the app doesn't load. Pinky reports one problem at a time, so fix it and run the
command again. When you get a prompt, every file under `app/` is in its place. Type `exit`, then run the tests:

```sh
bundle exec rake test
```

Tests that load `app.rb` stay as they are. A test that required `app/passes.rb` directly must now require `app.rb`.

## Common mistakes

### The class is written with its module's name in front

```ruby
class Passes::ShowPass < Pinky::Operation
  reads Pass
  answers :rides_left
end
```

Written this way, Ruby doesn't look for `Pass` inside `Passes`:

```text
The app doesn't load: app/passes/operations/show_pass.rb names Passes::ShowPass::Pass, which it doesn't find. (ArgumentError, at app/passes/operations/show_pass.rb:2)
Loaded before it: the limits, each module's file, events, aggregates.
Next: open the module, then the class: module Passes, and the class inside it.
```

Write the class as in step 1.

### The class is in the wrong folder

Here, `Issue`, an operation, was put in `aggregates/`:

```text
The app doesn't load: app/passes/aggregates/issue.rb names Passes::Issue::Pass, which isn't loaded yet. (ArgumentError, at app/passes/aggregates/issue.rb:3)
Loaded before it: the limits, each module's file, events.
Next: move the class in app/passes/aggregates/issue.rb to the place for what it is: events.rb, aggregates/, operations/, flows/ or listings/. If it is there already, correct the name.
```

The table in step 1 gives the place for each class. `Issue` is a `Pinky::Operation`, so it goes in
`app/passes/operations/issue.rb`.

If everything the class names happens to be loaded already, Pinky gets further, and names the right place itself. This
is `ShowPass` in `aggregates/`:

```text
The app doesn't load: Passes::ShowPass, an operation, is defined in app/passes/aggregates/show_pass.rb. (ArgumentError, at app.rb:3)
Next: move it to app/passes/operations/show_pass.rb.
```

### The class is still in the module's file

Here, `Issue` was left in `app/passes.rb`. That file loads first, so `Pass` isn't there yet. Pinky names the class, and the
file it goes in:

```text
The app doesn't load: app/passes.rb names Passes::Issue::Pass, which isn't loaded yet. (ArgumentError, at app/passes.rb:5)
Loaded before it: the limits.
Next: move Passes::Issue, an operation, to app/passes/operations/issue.rb.
```

### A shared constant was left in one class's file

Here, `Again` and `Issue` both use `MAX_RIDES`, which is in the file of `Issue`:

```text
The app doesn't load: app/passes/operations/again.rb names Passes::Again::MAX_RIDES, which isn't loaded yet. (ArgumentError, at app/passes/operations/again.rb:5)
Loaded before it: the limits, each module's file, events, aggregates.
Next: move MAX_RIDES from app/passes/operations/issue.rb to the module's file, app/passes.rb. Every class of the module then finds it as MAX_RIDES.
```

Pinky says something else in two cases:

- **The value names a class of the module,** such as `KINDS = [Pass]`. The module's file loads before `Pass`, so write a
  method there instead: `def self.kinds = [Pass]`. The classes call `Passes.kinds`.
- **Several files assign a constant of that name.** Pinky names them all, and you choose: give `Again` a value of its own, or
  share one of theirs.

## See also

- [The `pnk` command](../reference/pnk.md)
- [RFC 0013](../../rfc/0013-how-an-apps-files-are-laid-out.md): the layout, every case that Pinky refuses, and why
