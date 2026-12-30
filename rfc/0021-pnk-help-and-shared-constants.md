# RFC 0021: `pnk help`, and a shared constant left in one class's file

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#207
- **Amends:** RFC 0008 (one row in the command table), RFC 0013 (one row in "A file in the wrong place")
- **History:** draft 2026-12-29 · discussion 2026-12-29 · accepted 2026-12-29 (merged as PR #207) ·
  corrected what `Next:` says for several constants of one name, and for a value that names a class (PR #286)

## Summary

`pnk help` lists the commands and exits 0, and so do `pnk -h` and `pnk --help`. When an app doesn't load because a
constant that several classes share was left in one class's file, the `Next:` line says to move it to the module's file.

## Motivation

- `pnk help` and `pnk -h` are what people type to find the commands. They were unknown commands, with exit code 2, while
  `pnk --help` answered. RFC 0008's table lists none of the three, and says each new command needs an RFC (#108).
- RFC 0013 puts what a module's classes share in the module's file. Left in one class's file, a shared constant can make
  another file fail to load, and the `Next:` said to move the class or correct the name. Neither works, and RFC 0008 wants
  every failure to end with a `Next:` line that says what to do (#106).

## Design

### Using it

**Finding the commands.** `check` and `explain` are on `main`; `help` isn't built there yet, so this is what it will say
(run on the branch that builds it). The wording of the list isn't promised.

```console
$ bundle exec pnk help
pnk new NAME         Create an app with one small module.
pnk check [MODULE]   Search and prove the app's rules, and say what was found.
pnk explain [MODULE] Say what a module does, what it refuses, and how strongly its rules hold.
pnk console          Open a Ruby prompt with the app loaded, on an empty store.
pnk help             List the commands. Also -h and --help.
$ echo $?
0
```

**A constant that two operations share.** In the app of `pnk new ferry`, a newcomer limits the rides of a pass. They write
the limit in `Issue`, and use it in `UseRides` too.

`app/passes/operations/issue.rb`:

```ruby
module Passes
  class Issue < Pinky::Operation
    MAX_RIDES = 100

    creates Pass
    emits PassIssued
    input { field :rides, Integer, min: 1, max: MAX_RIDES }

    def decide(input) = [PassIssued.new(rides: input.rides)]
  end
end
```

`app/passes/operations/use_rides.rb`:

```ruby
module Passes
  class UseRides < Pinky::Operation
    changes Pass
    emits RidesUsed
    input { field :rides, Integer, min: 1, max: MAX_RIDES }

    requires("the pass has enough rides", refusal: :not_enough_rides, next: "Buy more rides.") do |pass, input|
      input.rides <= pass.rides_left
    end

    def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
  end
end
```

The app doesn't load, and Pinky says where the constant goes:

```console
$ bundle exec pnk console
The app doesn't load: app/passes/operations/use_rides.rb names Passes::UseRides::MAX_RIDES, which isn't loaded yet. (ArgumentError, at app/passes/operations/use_rides.rb:5)
Loaded before it: each module's file, events, aggregates.
Next: move MAX_RIDES from app/passes/operations/issue.rb to the module's file, app/passes.rb. Every class of the module then finds it as MAX_RIDES.
```

```mermaid
sequenceDiagram
    actor You
    participant pnk
    participant Pinky
    participant Files as app/
    You->>pnk: bundle exec pnk console
    pnk->>Pinky: load the app
    Pinky->>Files: load passes.rb, the events, the aggregate
    Pinky->>Files: load operations/issue.rb, which assigns MAX_RIDES
    Pinky->>Files: load the next operations, up to use_rides.rb
    Files-->>Pinky: use_rides.rb names MAX_RIDES, which isn't loaded
    Pinky->>Files: which file of app/passes/ assigns MAX_RIDES?
    Files-->>Pinky: operations/issue.rb
    Pinky-->>pnk: the app doesn't load, with a Next: line
    pnk-->>You: Next: move MAX_RIDES to app/passes.rb
```

They follow the line. `MAX_RIDES = 100` leaves `issue.rb`, and `use_rides.rb` stays as it was.

`app/passes.rb`:

```ruby
# A ferry company sells passes with prepaid rides.
module Passes
  extend Pinky::Module
  exposes :issue, :use_rides, :show_pass

  MAX_RIDES = 100
end
```

`app/passes/operations/issue.rb`:

```ruby
module Passes
  class Issue < Pinky::Operation
    creates Pass
    emits PassIssued
    input { field :rides, Integer, min: 1, max: MAX_RIDES }

    def decide(input) = [PassIssued.new(rides: input.rides)]
  end
end
```

The app loads:

```console
$ bundle exec pnk console
The app is loaded, on an empty store. What you do here is forgotten when you leave.
irb(main):001> id = Passes.issue(rides: 3).value[:pass_id]
=> #<Pinky::Id Passes::Pass 1>
irb(main):002> Passes.use_rides(pass_id: id, rides: 2)
=> ok {pass_id: #<Pinky::Id Passes::Pass 1>}
irb(main):003> Passes.show_pass(pass_id: id)
=> ok {rides_left: 1}
irb(main):004> exit
```

### New names

| Name | Meaning | Source |
|---|---|---|
| `pnk help` | Lists the commands. `-h` and `--help` are other spellings of it. | `git help`, `bundle help`, `gem help` |

### The command table of RFC 0008

| Command | What it does |
|---|---|
| `pnk help` | Lists the commands on standard output, with exit code 0. It needs no app. Also `pnk -h` and `pnk --help`. |

Today, words after `help`, `-h` or `--help` are ignored: `pnk help check` prints the same list, and exits 0.

**Left out:** help for a single command. `pnk new -h` and `pnk console --help` stay wrong arguments, with exit code 2.
A later RFC may give a command help of its own, and then `pnk help <command>` would show it.

### The table "A file in the wrong place" of RFC 0013

| Case | What Pinky says | `Next:` |
|---|---|---|
| A file that names a constant which a file of the module's folder assigns | The file, the constant, and what was loaded so far | Move it from that file to the module's file, `app/passes.rb`. Two cases below differ |

"Assigns" means in that file's code, where the module's classes could share it: at the top of the file, in the module's
body or in the body of one of its classes. Text in a heredoc isn't an assignment, and neither is a constant of a class
nested in another.

A constant asked of a class, such as `Order::MAX_LINES`, read from another file than `Order`'s, keeps the earlier
line. So does one asked of another module.

**What it doesn't promise.** This is advice from reading files that haven't all run, so some cases keep the earlier
line, such as a constant made with `const_set`, an assignment written with the module's name in front
(`Passes::MAX_RIDES = 9`), or one inside an `if`. Pinky can't tell a shared constant from one that a class keeps for
itself. If another class forgot to write its own, an app that follows the line loads, and that class takes the first
one's value.

**When several files assign a constant of that name,** or one file does so more than once, the `Next:` names each file and
says to choose: assign a value of its own in the file that failed, or move one to the module's file (as a method, if one
of the values names a class). The other classes keep their own.

A constant read only inside a block, such as a rule's, is looked up when the block runs. The app then loads, and the
first call that needs it raises Ruby's `NameError`.

**When the constant's value names a class of the module,** it can't go in the module's file, which loads first. The `Next:`
says to write it as a method there, such as `def self.most`. Pinky doesn't always see the class: not when the value
reaches it through a method or another constant, and not when it is an event that isn't loaded yet. The line then still
says to move the constant.

## Contract changes

- `pnk help`, `pnk -h`, `pnk --help`: listed in the command table, so an app may rely on the command and its exit
  code. The wording of the list isn't promised. **Compatible.**
  The promise is for `help`, `-h` and `--help` alone. What words after them do may change when a command gets help of
  its own.
- The `Next:` line for a shared constant: different wording. RFC 0008 doesn't promise the wording. **Compatible.**

## Rule changes

None.

## Migration path

Nothing to do. A script that relied on `pnk help` or `pnk -h` failing would now see exit code 0.

## Prior art

`git`, Bundler and RubyGems each have a `help` command, and answer `-h` and `--help`.

## Grounding

- **Winters, Manshreck and Wright, *Software Engineering at Google*, Hyrum's Law.** `pnk --help` already answered, and
  what answers gets relied on. Listing it makes that a promise, and a small one: the command and its exit code, not the
  text.
- **Ousterhout, *A Philosophy of Software Design*, "Define errors out of existence" (ch. 10).** **Departure:** the
  misplaced constant stays an error. Finding it for the app would hide where shared code lives, which RFC 0013 wants a
  reader to see.

## Alternatives

1. **Do nothing:** two common spellings keep failing, and the `Next:` for a shared constant leads nowhere.
2. **Only `--help`,** as today. Less to promise, and a newcomer's first try still fails.
3. **A general line for the constant,** such as "move it to the module's file if several classes use it". No file
   reading, and no wrong file named, but the reader has to find the constant.

## Unresolved questions

None.

## Discussion

**Round 1,** from the reviews of the pull request:

- **What becomes a promise.** Promising exit code 0 with words after `help` would get in the way once commands have help
  of their own, when an unknown one may have to fail. Taken: the promise is for `help`, `-h` and `--help` alone.
- **A qualified name.** Saying that every qualified name keeps the earlier line would be wrong: the module's own name in
  front gets the new one. Taken: the sentence speaks of a constant asked of a class, or of another module.
- **More cases that keep the earlier line.** Taken: an assignment with the module's name in front, and one inside an
  `if`, are named beside `const_set`.
- **The same name in two classes.** One class with the constant is enough for the advice to mislead, not two. Taken: the
  paragraph says so, and that the other classes keep their own.
- **A constant read only inside a block** doesn't stop the load, so no line is printed and the first call raises. Taken:
  the paragraph says so, and the Motivation says that a shared constant *can* make a file fail to load.
- **A constant whose value names a class** can't go in the module's file, though the line says to move it there. Taken:
  the paragraph says so.

**After acceptance,** Sophie asked for an example of use and, where one applies, a sequence diagram. No decision changed.
