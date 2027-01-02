# RFC 0037: `Pinky::Module` becomes `Pinky::BoundedContext`

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#533
- **Amends:** RFC 0008 (the public API names `Pinky::Module`), RFC 0015 (row 5: the word "module" stays, and now
  the constant takes the usual term)
- **History:** draft 2027-01-01 · discussion 2027-01-01 · accepted 2027-01-01 (merged as PR #533)

## Summary

An app makes a Ruby module one of its modules with `extend Pinky::Module`. Inside `module Pinky`, that constant hides
Ruby's own `Module`, so a bare `Module` there means Pinky's and gives wrong answers without an error. This RFC renames the
constant to `Pinky::BoundedContext`, the term of Domain-Driven Design for what the line makes. The word "module" stays
everywhere a person reads it: in the docs, the messages and `pnk`'s output, as RFC 0015 decided. Nothing is released yet,
so the rename needs no deprecation. The old name raises an error that says what to write.

## Motivation

**Inside `module Pinky`, a bare `Module` is Pinky's, and Ruby says nothing.** This short script shows where the trap is.
It runs today, on `main`:

```ruby
# Where a bare Module names Ruby's, and where it names Pinky's.
require "pinky"

module Passes
  extend Pinky::Module
  puts "in the app's module:        #{Module}"
  class Pass < Pinky::Aggregate
    puts "in its aggregate:           #{Module}"
  end
end

class Helper
  include Pinky # to write Aggregate instead of Pinky::Aggregate
  puts "in a class that includes Pinky: #{Module}"
end

module Pinky
  puts "inside module Pinky:        #{Module}"
  puts "Passes.is_a?(Module) there: #{Passes.is_a?(Module)}"
  puts "Helper.is_a?(Module) there: #{Helper.is_a?(Module)}"
end
```

```text
in the app's module:        Module
in its aggregate:           Module
in a class that includes Pinky: Pinky::Module
inside module Pinky:        Pinky::Module
Passes.is_a?(Module) there: true
Helper.is_a?(Module) there: false
```

The last line is the trap. `Helper` is a class, so it is a Ruby module, and `Helper.is_a?(Module)` answers `false`. No
error is raised. The check that was meant is "is it a Ruby module?", and the one that runs is "is it one of the app's
modules?".

**An app's own code is not hit.** The first two lines show it: inside `module Passes … extend Pinky::Module`, and inside
its classes, `Module` is Ruby's. `extend` doesn't add Pinky's constants to the module's lookup. Only code inside
`module Pinky`, or in a class or module that includes `Pinky`, is hit. In the four apps built on Pinky, no line reopens
`module Pinky` or includes it, and no line writes `::Module` (`git grep`, at the commits under Migration path).

**Pinky's own code pays for it.** All of Pinky's libraries are written inside `module Pinky`. So each of their lines that
means Ruby's `Module` has to write `::Module`. On `main` at `324fd0c`, that is 151 lines: 16 in the libraries' code and
135 in their signatures. A line that forgets the `::` still runs, and gives the wrong answer shown above. One line
already depends on both meanings at once (`pinky-core/lib/pinky/module.rb:147`):

```ruby
return unless ::Module.method_defined?(name) || Module.method_defined?(name)
```

The first `Module` is Ruby's, and the second is Pinky's. A reader has to know the rule to read it.

**After v0.1.0, the rename costs a deprecation.** The constant is on the line every app writes. Once it is released,
changing it takes the three steps of RFC 0001 and two minor releases. Before the release, it takes one pull request.

### What the rename doesn't change

The issue that asked for this RFC also counted two other costs. Neither comes from the name:

- **The Steep escapes in `pinky-core/lib/pinky/module.rb`.** There are three, at lines 82, 86 and 92. Line 82 says that
  Ruby's own signature of `define_singleton_method` forgets that `self` is still the module. Line 86 says that Steep looks
  for the `super` of the wrong method. Line 92 says that Steep doesn't narrow a union. All three stay after the rename.
  Only the spelling of line 83 changes, from `# @type self: ::Module & Module` to
  `# @type self: ::Module & BoundedContext`.
- **`RUBYS`, at line 16,** lists the methods that Ruby itself calls on a module, such as `method_missing`. It exists
  because an operation's call is a method of the app's module, and could have one of those names. It stays too.

## Scope

**In scope:**

- The new name of the constant, and of the file that defines it.
- What the old name does after the rename.
- Which words stay: "module" in prose, messages and `pnk`'s output.

**Out of scope:**

- **The word "module" in prose.** RFC 0015 kept it on purpose, and the reason still holds: an app writes a Ruby
  `module`. This RFC changes only the constant.
- **Pinky's other constants.** No other one has the name of one of Ruby's: `Pinky.constants` shares only `:Module` with
  `Object` on `main`.
- **The text of accepted RFCs.** Their examples keep `extend Pinky::Module`, as RFC 0015 kept the words of earlier
  Discussion sections. The amended RFCs get a line in their History. A reader who copies an old example gets the error
  under "The old name", with the line to write.
- **Removing the 151 `::Module` prefixes.** After the rename they are correct and no longer needed. Taking them out is
  a clean-up, with no change of behaviour, so it needs no RFC.

**Follow up:** None. Building what this RFC decides is its implementation, not a follow up.

**Build issue:** #512. The build also fixes one link the codemod breaks. In `docs/reference/keywords.md`, the table
links to `#extend-pinkymodule`. The codemod renames the heading to `extend Pinky::BoundedContext`, so that anchor no
longer exists. The build changes the link to `#extend-pinkyboundedcontext`.

## Design

### Example

**An app writes the new line.** This is the module of the ferry company in `pnk new`'s app, after the rename:

```ruby
# A ferry company sells passes with prepaid rides.
module Passes
  extend Pinky::BoundedContext
  exposes :issue, :use_rides, :show_pass
end
```

**It gets the same module as today.** `Passes.issue(…)` runs the operation `Issue`, `pnk check Passes` checks it, and
its messages don't change. For example, `Passes.inputs(:isue)` still says, on the same copy:

```text
Passes exposes no call isue. Did you mean issue?
Next: write one of the calls it exposes: issue, use_rides, show_pass.
```

**The likely mistake is the old line,** from an older example or from habit:

```ruby
module Passes
  extend Pinky::Module
end
```

It raises, when the file loads:

```text
Pinky::Module is now Pinky::BoundedContext. (NameError)
Next: write extend Pinky::BoundedContext.
```

This output is from a throwaway copy of Pinky, described under Trial. It isn't built on `main` (2027-01-01).

**Inside `module Pinky`, `Module` is Ruby's again.** The script of the Motivation, on the same copy, prints:

```text
in a class that includes Pinky: Module
inside module Pinky:            Module
Helper.is_a?(Module) there:     true
```

No call diagram: the rename changes no call, only the name on one line.

### New names

| Name | Meaning | Source |
|---|---|---|
| `Pinky::BoundedContext` | What a Ruby module extends to become one of the app's modules. Replaces `Pinky::Module`. | Evans, *Domain-Driven Design*, ch. 14: a bounded context is the boundary inside which one model applies. RFC 0004 already defines a Pinky module as one. |

### How the name was chosen

Each name was judged by the rule of RFC 0015: an established term first, and only if it means exactly the same thing.

| # | Name | Established? | Verdict |
|---|---|---|---|
| a | **`Pinky::BoundedContext`** | Yes: DDD's term for exactly this (Evans, ch. 14). RFC 0004 and the glossary (`docs/reference/glossary.md`) already give it as the usual term for a module. | **Picked.** |
| b | `Pinky::Context` | Yes, but for other things. In DCI, a Context is the object that enacts one use case (Reenskaug). In Rails, a validation context is the `on:` of a validation. RSpec's `context` groups tests. | Misleads those who know any of the three. |
| c | `Pinky::Package` | Yes: Packwerk's package is a folder of a Rails app with a public part and declared dependencies, and its dependency graph must be acyclic. Close to a Pinky module, which refuses circles (RFC 0036). | Close, not the same: a package is a folder, and a Pinky module is a Ruby module with its own model. It also means a gem, or a Java package. |
| d | `Pinky::Module`, kept | Ruby's own word. | The trap stays, and a later rename costs a deprecation. See Alternatives 1. |

**Why not a word with "module" in it,** such as `Pinky::AppModule`: no source uses it, so it would be a coined word.
RFC 0015 allows one only when no established term fits, and option a fits.

**The line reads as what it does.** `module Passes` is Ruby's word for the construct. `extend Pinky::BoundedContext`
says what Pinky makes of it. It reads like `include Comparable`: the module gains a role, and keeps its Ruby name.

### What stays

**The word "module",** in every place a person reads it:

- the docs, as in "a module exposes its operations";
- the messages, as in "Passes exposes no call isue";
- `pnk`'s output, as in `pnk check` naming modules and flows.

The glossary keeps its row: a **module** is a bounded context, in DDD. Only the five messages that quote the line itself
change, as the next section says.

### What changes

Counts from `git grep` on `main` at `324fd0c`. `Pinky::Module` appears on 434 lines in 143 files. Of those,
`extend Pinky::Module` is 316 lines in 96 files.

| Where | Lines | Files | What changes |
|---|---|---|---|
| The example apps, `examples/` | 4 | 4 | the line |
| `pnk new`'s app, `pinky-cli/template/` | 1 | 1 | the line |
| The docs, `docs/` | 7 | 4 | the line; the reference's heading becomes `extend Pinky::BoundedContext` |
| The libraries' code, `pinky-*/lib` | 17 | 10 | the name; 5 messages that quote the line; the signature that `pnk check` writes for each module (`pinky-cli/lib/pinky/internal/signatures/module_text.rb:21`) |
| The libraries' signatures, `pinky-*/sig` | 101 | 40 | the name |
| The libraries' tests, `pinky-*/test` | 281 | 75 | the name |
| Accepted RFCs, `rfc/` | 23 | 9 | nothing: see Scope |

The file `pinky-core/lib/pinky/module.rb` becomes `bounded_context.rb`, and its signature file with it. The one line that
means Pinky's constant by a bare `Module` (line 147) writes `BoundedContext` instead.

**Steep's escapes:** the three in `module.rb` stay, as the Motivation says. One changes spelling. Every signature
that writes `Pinky::Module` as a type, such as `Array[Pinky::Module]`, writes the new name. No escape is added.

**The recorded answers of Java** (`test/support/answers/*.gz`, and the `.xml.gz` files of the specs) don't change. None of
the 45 holds the name, so none has to be recorded again.

### The old name

After the rename, Pinky has no constant `Module`. Pinky's `const_missing` catches the one name, and raises:

```text
Pinky::Module is now Pinky::BoundedContext.
Next: write extend Pinky::BoundedContext.
```

- **Only `Pinky::Module`, written in full, reaches it.** Inside `module Pinky`, a bare `Module` is found in `Object`
  first, so it is Ruby's, and `const_missing` isn't called.
- **Any other missing constant** gets Ruby's own `NameError`, as today.
- **It is not a deprecation.** The old line doesn't work. It raises, as `offers` does since RFC 0015.

### Why no deprecation

RFC 0001's three steps, announce, deprecate and remove, protect an app that depends on a release. No version of Pinky
is released yet, so no app pins one. RFC 0015 renamed `offers` on the same ground. An app that tracks `main` runs the
codemod under Migration path once. Keeping both names for a while would keep the trap for that while, since the trap
is the constant itself.

## What it costs

- **Every app changes.** The four apps change 25 lines of Ruby and 4 lines of their own notes. `pnk check` writes their
  13 lines of signatures again by itself.
- **One pull request touches 134 files of Pinky.** It is a mechanical rename, but a big diff to review.
- **Two words for one thing.** The code says `BoundedContext` and the prose says "module". The glossary already joins
  them, and the line reads as "this module is a bounded context".
- **A longer line.** `extend Pinky::BoundedContext` is 28 characters, against 20. It is written once per module.
- **A departure from Evans remains.** In his book a bounded context can hold several modules. A Pinky module is one
  bounded context, as RFC 0004 already says. The new name makes that reading more visible, not less.

## Contract changes

- `Pinky::Module`: removed, replaced by `Pinky::BoundedContext` — inside `module Pinky` it hides Ruby's `Module`.
  *Breaking.* Nothing is released, so it goes without a deprecation.
- `Pinky::BoundedContext`: new — what a Ruby module extends to become one of the app's modules, with `exposes` and
  `inputs` as before. *Compatible.*

Five messages change their wording, and that wording isn't public (RFC 0008).

## Rule changes

None. No guarantee, and nothing about how a call is judged, changes.

## Migration path

**Every app runs one codemod,** from its folder:

```sh
if git diff --quiet HEAD; then
  git grep -lz 'Pinky::Module' -- '*.rb' '*.rbs' '*.md' | xargs -0 ruby -e '
    ARGV.each do |file|
      old = File.binread(file)
      new = old.gsub(/\bPinky::Module\b/, "Pinky::BoundedContext")
      File.binwrite(file, new) unless new == old
    end'
else
  echo "Not run: this needs a git repository with nothing uncommitted." >&2
  false
fi
```

It edits only the files that git tracks, and writes no backup: git is the backup, and `git checkout -- .` undoes it. So
it doesn't run while a tracked file has uncommitted changes. Then run `pnk check`, which writes the signatures in
`sig/pinky/` again, and the tests.

| App | Lines of Ruby | Lines of signatures | Other lines |
|---|---|---|---|
| shop | 4 | 4 | 0 |
| social network | 7 | 7 | 4, in its notes |
| to-do | 10 | 0 | 0 |
| print farm | 4 | 2 | 0 |

Counted at `1c75502` (shop), `59d6b85` (social network), `52c93b5` (to-do) and `970b358` (print farm).

## Trial

**The rename was tried on a throwaway copy of `main` at `324fd0c`.** The substitution of the codemod above
renamed every `Pinky::Module` outside `rfc/`. By hand: the file and its signature file were moved, the `module Module`
lines and line 147 were renamed, and the `const_missing` of "The old name" was added. 134 files changed.

| What ran | Result |
|---|---|
| The script of the Motivation | the output under Example |
| `pinky-core`: `module_test`, `load_app_test`, `module_inputs_test`, `flow_declaration_test` | 122 runs, 0 failures |
| `pinky-cli`: `settings_test`, `contract_files_test`, `check_test` | 111 runs, 0 failures |
| `bundle exec rake types` | passes, with no error |

**The codemod was also tried on a copy of one of the four apps.** It changed 18 lines in 18 files, and left no
`Pinky::Module`. On a copy with an uncommitted change, it said "Not run" and exited with 1.

The copy shows that the rename works. It isn't the implementation, and the whole test suite wasn't run on it.

## Prior art

- **How Ruby finds a constant.** It looks in the lexical scope first, then in the ancestors, then in `Object`. So a
  library's constant with the name of a core class wins inside the library's namespace. The script of the Motivation
  shows each case.
- **RFC 0015, row 1,** renamed `offers` before v0.1.0 with the same reasoning: one codemod, no deprecation, and an
  error with its `Next:` for the old spelling.

**Sources read for this RFC,** on 2027-01-01:

- Packwerk, [`USAGE.md`](https://github.com/Shopify/packwerk/blob/main/USAGE.md): "A package is a folder containing
  autoloaded code", and "The dependency graph within the package system also has to be acyclic".
- Wikipedia, ["Data, context and interaction"](https://en.wikipedia.org/wiki/Data,_context_and_interaction): the
  context "is the class (or its instance) whose code includes the Roles for a given algorithm, scenario, or use case".

## Grounding

- **Evans, *Domain-Driven Design*, ch. 14, bounded context.** The name is his. **Departure:** his bounded context can
  hold several of his modules. A Pinky module is exactly one bounded context, as RFC 0004 says.
- **Evans, ubiquitous language.** One word for one thing. This RFC keeps one word for people, "module", and gives the
  code the term of the field, so that a reader who knows DDD recognises it.
- **Ousterhout, *A Philosophy of Software Design*, choosing names.** A name that means two things, depending on where
  it is read, is the case he warns against. Inside `module Pinky`, `Module` is such a name today.

## Alternatives

1. **Keep `Pinky::Module`.** Apps are not hit, as the Motivation shows, so this costs them nothing. Pinky's code keeps
   writing `::Module`, 151 lines of it, and a forgotten `::` stays a silent wrong answer. After v0.1.0 the choice is
   final, unless a deprecation of the line every app writes is worth it.
2. **`Pinky::Context`.** Shorter, and it is the name the issue suggested. It means something else in DCI, in Rails'
   validations and in RSpec (option b).
3. **`Pinky::Package`.** The Ruby ecosystem's nearest tool calls its boundaries so. It names a folder, and Pinky's
   boundary is a Ruby module (option c).
4. **Rename, and keep `Pinky::Module` as a deprecated alias.** Gentler for an app that tracks `main`. But the alias is
   the constant that hides Ruby's, so the trap would stay until the alias goes.

## Unresolved questions

None.

## Discussion

- **Sophie Déziel, the decider, on the question "Is the trap worth the rename?"** (2027-01-01): "yes it is". The
  question asked whether the rename is worth it, now that it is known to touch only Pinky's own code and not the
  apps'. It is settled, so "Unresolved questions" says "None."
- **printfarm** approved at `b0f2ff4`, with one fix: the link `#extend-pinkymodule` in `docs/reference/keywords.md`
  points nowhere once the codemod renames its heading. **Taken:** the build changes it, as Scope says under #512.
