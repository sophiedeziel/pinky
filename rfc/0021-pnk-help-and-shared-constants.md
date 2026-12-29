# RFC 0021: `pnk help`, and a shared constant left in one class's file

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#207
- **Amends:** RFC 0008 (one row in the command table), RFC 0013 (one row in "A file in the wrong place")
- **History:** draft 2026-12-29 · discussion 2026-12-29 · accepted 2026-12-29 (merged as PR #207)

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
| A file that names a constant which a file of the module's folder assigns | The file, the constant, and what was loaded so far | Move it from that file to the module's file, `app/passes.rb` |

"Assigns" means in that file's code, where the module's classes could share it: at the top of the file, in the module's
body or in the body of one of its classes. Text in a heredoc isn't an assignment, and neither is a constant of a class
nested in another.

A constant asked of a class, such as `Order::MAX_LINES`, read from another file than `Order`'s, keeps the earlier
line. So does one asked of another module.

**What it doesn't promise.** This is advice from reading files that haven't all run, so some cases keep the earlier
line, such as a constant made with `const_set`, an assignment written with the module's name in front
(`Passes::MAX_RIDES = 9`), or one inside an `if`. Pinky can't tell a shared constant from one that a class keeps for
itself. If another class forgot to write its own, an app that follows the line loads, and that class takes the first
one's value. When several classes have a constant of that name, Pinky names the first it finds. The other classes keep
their own.

A constant read only inside a block, such as a rule's, is looked up when the block runs. The app then loads, and the
first call that needs it raises Ruby's `NameError`. A constant whose value names a class of the module can't go in the
module's file, which loads first. The line still says to move it there.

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
