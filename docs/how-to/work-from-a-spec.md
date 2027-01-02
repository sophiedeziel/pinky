# Work from a spec

A spec says what your app must do, in TLA+, apart from its code. A person writes what the business needs first. Pinky
then checks the design with `pnk spec`, before any Ruby is written. The code is written after that, in a change of its
own, and Pinky compares it with the spec.

This page shows the whole way on the to-do app of the [getting-started guide](../tutorials/getting-started.md): a new
feature, an extension of a feature, and a refactor. It also says how to choose how far TLC looks, how to keep two fields
that mirror each other, and how to hold a change to the spec until a person approves it.

## Before you start

**You need Java 11 or later,** for TLC, the model checker of TLA+. Check it with `java -version`. Without one,
`bundle exec pnk spec --fetch-java` fetches Pinky's pinned Java, about 48 MB, once per machine. Production never needs
Java.

**You need the app of the getting-started guide,** at the end of the guide. A copy is in
[`examples/getting-started/`](../../examples/getting-started/) of Pinky's repository. Add `pinky-tla` to its `Gemfile`,
in the block that has `pinky-cli`:

```ruby
# frozen_string_literal: true

source "https://rubygems.org"

git "https://github.com/sophiedeziel/pinky.git", branch: "main" do
  gem "pinky-core"
  gem "pinky-cli", group: :development, require: false
  gem "pinky-tla", group: :development, require: false
end

gem "minitest"
gem "rake"
```

```sh
bundle install
```

**Keep the app in Git,** so that each change is a commit of its own. Check the app, then commit it as it is:

```sh
git init -q
```

```sh
bundle exec pnk check
```

The output ends with:

```text
The check passed. Created sig/pinky/lists.rbs and sig/pinky/passes.rbs, for type checkers and editors. Commit sig/pinky/ with your code. Created contracts/lists.json and contracts/passes.json. Commit contracts/ with your code.
```

```sh
git add -A && git commit -qm "The to-do app, before its spec"
```

## The way of working

| Step | Who | With what |
|---|---|---|
| 1. Write what the business needs: the **requirements** | a person | `spec/ListsRequirements.tla` |
| 2. Get the spec of the code that exists, once | Pinky | `pnk export tla Lists::List` |
| 3. See which actions break a requirement | Pinky | `pnk spec Lists` |
| 4. Change the actions, or add some, until none does | a person, or an agent that drafts it | `spec/Lists.tla` |
| 5. **Approve the spec, and merge it** | **a person** | the change, and what `pnk spec` says |
| 6. Change the code | an agent, never the one that drafted the spec | the spec, and `pnk check` |
| 7. Keep what is done, at every change | Pinky | `pnk diff main --ratchet`, for modules without a spec so far |

**Steps 1 to 5 are a defining change, and step 6 an implementing change.** They are two commits, or two pull requests,
and two different parties make them. Whoever writes the code can't also change what is asked. It is like a test that
is edited until it passes.

| A change that is | May change | Can't change |
|---|---|---|
| **defining** | `spec/`, `pinky.yml`, and the files that run the checks: the `Gemfile` and its lock, the `Rakefile`, `bin/`, `.github/`, and any that the app adds | the app's code and its tests |
| **implementing** | the app's code and its tests: `app.rb`, `app/`, `lib/` and `test/` | everything above |

What Pinky writes itself, such as `contracts/` and `sig/`, can be in both.

**The same steps serve every kind of change:**

| | In the spec | In the code |
|---|---|---|
| **A new feature** | New requirements, actions and fields | New operations, often in existing modules |
| **Extending a feature** | A requirement is added or changed, then every action that breaks it | Each operation behind those actions |
| **A refactor** | Nothing: only steps 6 and 7 | Anything, as long as each call does the same |

## Hold a defining change until a person approves it

**Pinky can't check that a person approved a defining change.** It sees files, and not who wrote or approved them. An
agent could change the spec in one commit and the code in the next, and every check would pass. Signed approvals close
this gap in a later release, with `pnk approve`. Until then, **something that the implementer can't change decides which
side a change is on, and holds a defining change until a person approves it.**

**With pull requests on GitHub:** make the people who approve the spec code owners of its files. Put this in
`.github/CODEOWNERS`, with your own team:

```text
/spec/         @your-org/spec-approvers
/pinky.yml     @your-org/spec-approvers
/Gemfile       @your-org/spec-approvers
/Gemfile.lock  @your-org/spec-approvers
/Rakefile      @your-org/spec-approvers
/bin/          @your-org/spec-approvers
/.github/      @your-org/spec-approvers
```

Then, in the rule that protects `main`, select **Require review from Code Owners** and **Do not allow bypassing the
above settings**. The agent works on an account that isn't a code owner. `/.github/` is in the list, so a pull request
can't take itself off it. A code owner who approves a pull request that also changes the code approves both, so keep
the spec and the code in separate pull requests.

**Without pull requests:** the tool that lands your changes holds a defining one. First, say who approves, and put
the landing scripts on the defining side. In a new file, `pinky.yml`:

```yaml
defining:
  approvers: ["the person who owns the to-do app"]
  protected: ["script/"]
```

This script, `script/side`, says which side a commit is on, and whether it can land alone. The tool runs it with the
commit checked out, from the copy of the commit before, so a change can't edit the rule that judges it:

```bash
#!/bin/sh
# script/side COMMIT, with COMMIT checked out: 0, it implements and may land. 1, it mixes both sides, or fails its checks.
# 2, a person decides. Run the copy of the commit before: git show COMMIT~1:script/side | sh -s COMMIT
changed=$( { git diff --name-only "$1~1" "$1" -- . ':!contracts/' ':!sig/' ':!*.md'; git diff --name-only "$1~1" "$1" -- 'spec/*.md'; } )
defining=$(echo "$changed" | grep -E '^(spec/|pinky\.yml$|Gemfile|Rakefile$|bin/|\.github/|script/)')
if [ -n "$defining" ] && [ "$defining" != "$changed" ]; then echo "$1 mixes both sides: split it into two changes."; exit 1; fi
if [ -n "$defining" ]; then echo "$1 defines: it waits until a person approves it."; exit 2; fi
bundle exec pnk check > /dev/null || { echo "$1 fails pnk check."; exit 1; }
if ! ratchet=$(bundle exec pnk diff "$1~1" --ratchet); then
  echo "$ratchet" | grep -E '^(weakening|  This goes backwards|The ratchet)'
  echo "$1 implements, and goes backwards: it is held for a person."; exit 2
fi
if git diff "$1~1" "$1" -- test/ | grep -q '^-[^-]'; then echo "$1 implements, and changes or removes lines of tests: it is held for a person."; exit 2; fi
echo "$1 implements: it lands, since its checks pass and nothing went backwards."
```

The line `changed=` leaves out what Pinky writes, and every `.md` file outside `spec/`, such as `README.md` or
`docs/x.md`. Those are on neither side. Its second `git diff` adds back the `.md` files in `spec/`, at any depth, since
they are part of the spec: a change to one is defining.

**An implementing change can still make a check weaker, so a person still reads it.** The script holds what Pinky can
see today: a rule that is lower or gone, a search that covers less, a row of the spec that was done and isn't, and a test
that changes. `pnk diff BASE --ratchet` finds all but the last. It doesn't see a test that the code no longer needs
([#184](https://github.com/sophiedeziel/pinky/issues/184)). Until it does, the script only sorts the changes: a person
still reads each implementing change before it lands, as they read code today.

`pinky.yml` and the script are both defining. Commit them alone:

```sh
git add pinky.yml script && git commit -qm "Who approves a defining change, and script/side"
```

**Both ways, the agent that implements may also get `spec/` as read-only.** It stops a mistake early, and no more: an
agent with a shell may find a way around it.

## Start from the code that exists

Nobody starts from an empty page. `pnk export tla` writes the spec of an aggregate from its code, once:

```sh
bundle exec pnk export tla Lists::List
```

```text
Created spec/Lists.tla and spec/Lists.cfg. An export never writes over them, so from here they are yours.
Next: read spec/Lists.tla, and correct what isn't what you meant.
```

It wrote this `spec/Lists.tla`:

<!-- compare -->
```tla
---- MODULE Lists ----
\* Written by pnk export tla from the code of Lists::List, once. It says what the code does, mistakes
\* included, and not what is needed: that goes in ListsRequirements.tla. Change this file by hand from here.
EXTENDS Integers, TLC
CONSTANTS
  ListIds,
  ListIds_elsewhere,
  ChangeLimit_limit,
  Start_limit
ASSUME ListIds \cap ListIds_elsewhere = {}
ASSUME ChangeLimit_limit \subseteq Int
ASSUME Start_limit \subseteq Int
VARIABLES list

ListIds_given == DOMAIN list \cup ListIds_elsewhere

Init ==
  /\ list = <<>>

List == [limit: Int, tasks: Int]

AddTask(list_id) ==
  /\ not_found:: list_id \in DOMAIN list
  \* the list has room
  /\ list_full:: list[list_id].tasks < list[list_id].limit
  /\ list' = [list EXCEPT ![list_id].tasks = list[list_id].tasks + 1]

ChangeLimit(list_id, limit) ==
  /\ invalid_input:: limit >= 1
  /\ not_found:: list_id \in DOMAIN list
  \* the new limit has room for every task
  /\ list_full:: limit >= list[list_id].tasks
  /\ list' = [list EXCEPT ![list_id].limit = limit]

Start(list_id, limit) ==
  /\ invalid_input:: limit >= 1
  /\ list' = list @@ (list_id :> [limit |-> limit, tasks |-> 0])

Operations ==
  \/ \E list_id \in ListIds_given : AddTask(list_id)
  \/ \E list_id \in ListIds_given, limit \in ChangeLimit_limit : ChangeLimit(list_id, limit)
  \/ \E list_id \in ListIds \ DOMAIN list, limit \in Start_limit : Start(list_id, limit)

Environment == FALSE

Next == Operations \/ Environment

Within_steps == TLCGet("level") <= 5

Fields == \A list_id \in DOMAIN list : list[list_id] \in List

\* a list never has more tasks than its limit
List_1 == \A list_id \in DOMAIN list : list[list_id].limit >= list[list_id].tasks
====
```

**It says what the code does, mistakes included.** So it is never a requirement. The export never writes the
requirements file.

**With several modules, export a spec after those that it uses.** A flow of one module that has a part of another one
makes the first use the second, and its spec then uses the other spec with `INSTANCE`. A spec exported too early has its own copy of the other module, and `pnk spec` refuses it
once the other spec is there: export it again into another folder, and put the new file in its place. Two modules that
use each other, directly or through others, are refused as the app loads, so the order always exists
([RFC 0036](../../rfc/0036-no-circles-between-modules.md)).

### The TLA+ you need

Pinky reads a small part of TLA+. This is what the file above uses:

| In the spec | What it means |
|---|---|
| `VARIABLES list` | All the lists, as a function from an id to a record. |
| `List == [limit: Int, tasks: Int]` | A record, with a set of values for each field. |
| `AddTask(list_id) == …` | An **action**: one operation, when it is allowed and what it changes. |
| `/\ list_full:: …` | A condition with a **label**. The label is the refusal code. The first condition that is false gives the code, so their order is the order of the checks. |
| `list' = …` | The value after the step. `list` is the value before. |
| `[list EXCEPT ![list_id].tasks = …]` | The same function, with one field of one record changed. |
| `list @@ (list_id :> […])` | The lists, with one more. `@@` keeps the value on its left when both sides have the id. |
| `\E list_id \in ListIds_given : …` | "For some id in that set": TLC tries each one. `ListIds_elsewhere` adds an id that no list has, so that TLC sees `:not_found` too. |
| `\A list_id \in DOMAIN list : …` | "For every list". `List_1` is the rule of the code, written this way. |
| `Fields == …` | Every list is a `List` record. TLC checks it like a rule. |

**`spec/Lists.cfg` holds the values that TLC tries,** and never what is allowed: that is in the labels. The export
takes a few on both sides of each limit. `limit` must be at least 1, so it tries 0, 1 and 2, in `spec/Lists.cfg`:

<!-- compare -->
```cfg
\* The values that TLC tries. They say how much is tried, and never what is allowed: that is in the .tla.
\* Each state has at most 21 calls to try.
INIT Init
NEXT Next
\* At most 5 steps. An app that can stop isn't a mistake.
CONSTRAINT Within_steps
CHECK_DEADLOCK FALSE
INVARIANTS
  Fields
  List_1
CONSTANTS
  ListIds = {list_id_1, list_id_2}
  ListIds_elsewhere = {list_id_elsewhere}
  ChangeLimit_limit = {0, 1, 2}
  Start_limit = {0, 1, 2}
```

For the rest of TLA+, read [Learn TLA+](https://learntla.com) by Hillel Wayne, or watch Leslie Lamport's
[video course](https://lamport.azurewebsites.net/video/videos.html).

## A new feature: finish a task

**1. Ask about one real case before you write a requirement.** Show the person one situation, what each answer does,
and your pick. They decide from the outcomes, without reading TLA+:

> A list has no tasks, and someone finishes one.
>
> - **Refuse it, with `:no_tasks`** (recommended). The list stays at 0 tasks, and the caller learns why.
> - **Accept it.** The list then has −1 tasks, and the next task added brings it to 0.

Ask only what the code, the tests and the documents don't settle. Keep the answer with the spec, as the comment of the
requirement.

**2. Write the requirement.** Only a person writes this file. It says what must be true, and never how. Put it in a new
file, `spec/ListsRequirements.tla`:

```tla
---- MODULE ListsRequirements ----
EXTENDS Integers
VARIABLE list
\* A list never has fewer than zero tasks. Asked on the case of an empty list: finishing a task there is refused.
NoneBelowZero == \A id \in DOMAIN list : list[id].tasks >= 0
====
```

The spec uses the requirements with `INSTANCE`. In `spec/Lists.tla`, add the line below `Next`:

```tla
Next == Operations \/ Environment

INSTANCE ListsRequirements
```

TLC checks only the rules that the `.cfg` lists. In `spec/Lists.cfg`, add `NoneBelowZero`:

```cfg
INIT Init
NEXT Next
CONSTRAINT Within_steps
CHECK_DEADLOCK FALSE
INVARIANTS
  Fields
  List_1
  NoneBelowZero
CONSTANTS
  ListIds = {list_id_1, list_id_2}
  ListIds_elsewhere = {list_id_elsewhere}
  ChangeLimit_limit = {0, 1, 2}
  Start_limit = {0, 1, 2}
```

**3. Add the action.** In `spec/Lists.tla`, add `FinishTask` above `Operations`, and its line in `Operations`. The
comment above the action is its meaning, for whoever builds it:

```tla
\* Someone finished a task, and it leaves the list.
FinishTask(list_id) ==
  /\ not_found:: list_id \in DOMAIN list
  /\ list' = [list EXCEPT ![list_id].tasks = list[list_id].tasks - 1]

Operations ==
  \/ \E list_id \in ListIds_given : AddTask(list_id)
  \/ \E list_id \in ListIds_given : FinishTask(list_id)
  \/ \E list_id \in ListIds_given, limit \in ChangeLimit_limit : ChangeLimit(list_id, limit)
  \/ \E list_id \in ListIds \ DOMAIN list, limit \in Start_limit : Start(list_id, limit)
```

**4. Check the design.** No Ruby is written yet:

```sh
bundle exec pnk spec Lists
```

```text
spec/Lists.tla: NoneBelowZero is broken, within 5 steps. The shortest run that breaks it:
  1. Init
       list = <<>>
  2. Start
       list = (list_id_1 :> [limit |-> 1, tasks |-> 0])
  3. FinishTask
       list = (list_id_1 :> [limit |-> 1, tasks |-> -1])
Saved in spec/Lists.result.json.
Next: change FinishTask so that it refuses this, or change NoneBelowZero. Then run pnk spec again.
```

Exit code 1. Read the run from the top: a list starts with 0 tasks, and finishing one leaves −1. The answer from step 1
says that this is refused. In `spec/Lists.tla`, give `FinishTask` its guard:

```tla
\* Someone finished a task, and it leaves the list.
FinishTask(list_id) ==
  /\ not_found:: list_id \in DOMAIN list
  /\ no_tasks:: list[list_id].tasks > 0
  /\ list' = [list EXCEPT ![list_id].tasks = list[list_id].tasks - 1]
```

```sh
bundle exec pnk spec Lists
```

```text
spec/Lists.tla: no rule is broken, and every action ran, within 5 steps. TLC saw 31 states.
Saved in spec/Lists.result.json.
Next: commit spec/Lists.result.json with the spec.
```

**5. A person approves the spec, and it lands,** with `spec/Lists.result.json`, as its `Next:` line says. It is a
defining change:

```sh
git add spec && git commit -qm "Lists: finishing a task"
```

```sh
git show HEAD~1:script/side | sh -s HEAD
```

```text
HEAD defines: it waits until a person approves it.
```

**6. Write the code, in a change of its own.** Whoever writes it reads the spec: each name in it is a name in the code.
The event, in `app/lists/events.rb`:

```ruby
# frozen_string_literal: true

module Lists
  class ListStarted < Pinky::Event
    field :limit, Integer
  end

  class TaskAdded < Pinky::Event
  end

  class TaskFinished < Pinky::Event
  end

  class LimitChanged < Pinky::Event
    field :limit, Integer
  end
end
```

The operation, in a new file, `app/lists/operations/finish_task.rb`. The label `no_tasks` is its refusal code:

```ruby
# frozen_string_literal: true

module Lists
  class FinishTask < Pinky::Operation
    changes List
    emits TaskFinished

    requires("the list has a task", refusal: :no_tasks, next: "Add a task first.") { |list| list.tasks > 0 }

    def decide(_list, _input) = [TaskFinished.new]
  end
end
```

What the event does, in `app/lists/aggregates/list.rb`:

```ruby
# frozen_string_literal: true

module Lists
  class List < Pinky::Aggregate
    field :limit, Integer
    field :tasks, Integer

    invariant("a list never has more tasks than its limit", refusal: :list_full) { |list| list.tasks <= list.limit }

    evolve do
      creates(ListStarted) { |event| new(limit: event.limit, tasks: 0) }
      on(TaskAdded) { |list, _event| list.with(tasks: list.tasks + 1) }
      on(TaskFinished) { |list, _event| list.with(tasks: list.tasks - 1) }
      on(LimitChanged) { |list, event| list.with(limit: event.limit) }
    end
  end
end
```

And the call, in `app/lists.rb`:

```ruby
# frozen_string_literal: true

module Lists
  extend Pinky::BoundedContext
  exposes :start, :add_task, :finish_task, :change_limit
end
```

```sh
bundle exec pnk check Lists
```

```text
Lists: 1 rule, 1 proved
  Searched up to 5 steps, with 2 of each kind and a few sample values per field.

What each cost, the slowest first: calls of the search, then paths of the proof. 30 states in all.
  Lists::AddTask      45 calls  0.0 s  4 paths  0.0 s
  Lists::Start        12 calls  0.0 s  3 paths  0.0 s
  Lists::FinishTask   45 calls  0.0 s  4 paths  0.0 s
  Lists::ChangeLimit  90 calls  0.0 s  4 paths  0.0 s

Conformance of Lists to spec/Lists.tla: 5 of 6 done

Open
  requirement NoneBelowZero (spec/ListsRequirements.tla:5)
    A list never has fewer than zero tasks. Asked on the case of an empty list: finishing a task there is refused.
    the module's rules allow a List that breaks it, for example with state limit 0, state tasks -1. No run is known to reach it

Done: 5, all proved (pnk check --json lists every row)

Not compared by Pinky yet: Environment (line 51), Fields (line 59).
Next: make the code do what requirement NoneBelowZero of spec/ListsRequirements.tla:5 says, then run pnk check again.
      If the spec is what's wrong, stop and say so: it changes on its own, with a person's approval.

Problem 1. A guard refuses for no rule: Lists::FinishTask
  1. Lists.start(limit: 1) # creates list_1
  2. Lists.finish_task(list_id: list_1)
  refused with :no_tasks (needs: the list has a task), but the call would have broken no rule that names :no_tasks.
  Next: if this guard protects a rule, give that rule the same refusal code (:no_tasks), or loosen the guard.

The check failed: 1 problem, listed above.
The signatures weren't compared with the code, since only a check that passes does that.
Next: correct Problem 1, then run pnk check again.
```

**Pinky asks that each refusal protects a rule of the code, with the same code.** The requirement is in the spec, and
the code needs its own rule too. In `app/lists/aggregates/list.rb`, add the invariant:

```ruby
# frozen_string_literal: true

module Lists
  class List < Pinky::Aggregate
    field :limit, Integer
    field :tasks, Integer

    invariant("a list never has more tasks than its limit", refusal: :list_full) { |list| list.tasks <= list.limit }
    invariant("a list never has fewer than zero tasks", refusal: :no_tasks) { |list| list.tasks >= 0 }

    evolve do
      creates(ListStarted) { |event| new(limit: event.limit, tasks: 0) }
      on(TaskAdded) { |list, _event| list.with(tasks: list.tasks + 1) }
      on(TaskFinished) { |list, _event| list.with(tasks: list.tasks - 1) }
      on(LimitChanged) { |list, event| list.with(limit: event.limit) }
    end
  end
end
```

```sh
bundle exec pnk check Lists
```

```text
Lists: 2 rules, 2 proved
  Searched up to 5 steps, with 2 of each kind and a few sample values per field.

What each cost, the slowest first: calls of the search, then paths of the proof. 30 states in all.
  Lists::AddTask      45 calls  0.0 s  10 paths  0.1 s
  Lists::Start        12 calls  0.0 s   5 paths  0.1 s
  Lists::FinishTask   45 calls  0.0 s  10 paths  0.0 s
  Lists::ChangeLimit  90 calls  0.0 s  10 paths  0.0 s

Conformance of Lists to spec/Lists.tla: 6 of 6 done

Done: 6, all proved (pnk check --json lists every row)

Not compared by Pinky yet: Environment (line 51), Fields (line 59).
Next: nothing for spec/Lists.tla: every row is done.

Problem 1. The signatures didn't match the app's code, so this check brought them up to date:
  - sig/pinky/lists.rbs: written again from the code
  Next: review it, for example with git diff sig/pinky, then run pnk check again.

The check failed: 1 problem, listed above. Every rule passes.
Next: review the change in Problem 1, then run pnk check again.
```

Every rule passes. The code has a new call, so Pinky wrote its signatures again, and asks you to look at them. Then
check again:

```sh
bundle exec pnk check Lists
```

```text
Lists: 2 rules, 2 proved
  Searched up to 5 steps, with 2 of each kind and a few sample values per field.

What each cost, the slowest first: calls of the search, then paths of the proof. 30 states in all.
  Lists::Start        12 calls  0.0 s   5 paths  0.1 s
  Lists::AddTask      45 calls  0.0 s  10 paths  0.1 s
  Lists::FinishTask   45 calls  0.0 s  10 paths  0.0 s
  Lists::ChangeLimit  90 calls  0.0 s  10 paths  0.0 s

Conformance of Lists to spec/Lists.tla: 6 of 6 done

Done: 6, all proved (pnk check --json lists every row)

Not compared by Pinky yet: Environment (line 51), Fields (line 59).
Next: nothing for spec/Lists.tla: every row is done.

The check passed. Updated contracts/lists.json. Review what changed there, and commit contracts/ with your code. The contract and the signatures of Passes weren't compared with the code: pnk check without a name does that.
```

**`pnk check` compares the code with the spec too,** in its progress report: one row for each thing that the spec asks
for. Before the rule, the requirement `NoneBelowZero` was open, since the module's rules allowed a list with fewer than zero
tasks. Now every row is done.

It is an implementing change:

```sh
git add -A && git commit -qm "Lists: finish a task"
```

```sh
git show HEAD~1:script/side | sh -s HEAD
```

```text
HEAD implements: it lands, since its checks pass and nothing went backwards.
```

## Extend a feature: no list holds more than 10 tasks

**Start from the need, and not from the operation that seems to need a change.** First, the case to ask about:

> A list has a limit of 10, and someone raises it to 12.
>
> - **Refuse it, with `:invalid_input`** (recommended). No list can ever take an 11th task.
> - **Accept it.** That list can take two more tasks, past what the business wants.

The person picks the first, and adds the requirement to `spec/ListsRequirements.tla`:

```tla
---- MODULE ListsRequirements ----
EXTENDS Integers
VARIABLE list
\* A list never has fewer than zero tasks. Asked on the case of an empty list: finishing a task there is refused.
NoneBelowZero == \A id \in DOMAIN list : list[id].tasks >= 0
\* No list holds more than 10 tasks. Asked on the case of a limit raised from 10 to 12: it is refused.
ShortLists == \A id \in DOMAIN list : list[id].tasks <= 10
====
```

The new number, 10, needs values on both sides of it. In `spec/Lists.cfg`, list the rule, and try 10 and 11 for each
limit:

```cfg
INIT Init
NEXT Next
CONSTRAINT Within_steps
CHECK_DEADLOCK FALSE
INVARIANTS
  Fields
  List_1
  NoneBelowZero
  ShortLists
CONSTANTS
  ListIds = {list_id_1, list_id_2}
  ListIds_elsewhere = {list_id_elsewhere}
  ChangeLimit_limit = {0, 1, 10, 11}
  Start_limit = {0, 1, 10, 11}
```

The tempting change is a limit on `Start`. In `spec/Lists.tla`:

```tla
Start(list_id, limit) ==
  /\ invalid_input:: limit \in 1..10
  /\ list' = list @@ (list_id :> [limit |-> limit, tasks |-> 0])
```

```sh
bundle exec pnk spec Lists
```

```text
spec/Lists.tla: no rule is broken, and every action ran, within 5 steps. TLC saw 52 states.
Saved in spec/Lists.result.json.
Next: commit spec/Lists.result.json with the spec.
```

**No rule is broken, and yet the design is wrong.** `ChangeLimit` can still raise a limit to 11, and 11 tasks can then
be added. But that run has 13 steps, and TLC looked at 5.

### Choose a bound on steps

**The bound has to be at least the longest run that the requirements speak of.** Count the calls of that run, and write
the count beside the bound. Here the requirement speaks of an 11th task:

| Calls | Why |
|---|---|
| 1 | `Start` makes a list. |
| 1 | `ChangeLimit` raises its limit to 11, since `Start` can't. |
| 11 | `AddTask` adds 11 tasks. |
| **13** | in all |

In `spec/Lists.tla`, raise the bound. It is in the spec, so it is a defining change as well:

```tla
\* At most 13 steps: a list starts, its limit is raised, and 11 tasks are added.
Within_steps == TLCGet("level") <= 13
```

```sh
bundle exec pnk spec Lists
```

```text
spec/Lists.tla: ShortLists is broken, within 13 steps. The shortest run that breaks it:
  1. Init
       list = <<>>
  2. Start
       list = (list_id_1 :> [limit |-> 1, tasks |-> 0])
  3. AddTask
       list = (list_id_1 :> [limit |-> 1, tasks |-> 1])
  4. ChangeLimit
       list = (list_id_1 :> [limit |-> 11, tasks |-> 1])
  5. AddTask
       list = (list_id_1 :> [limit |-> 11, tasks |-> 2])
  6. AddTask
       list = (list_id_1 :> [limit |-> 11, tasks |-> 3])
  7. AddTask
       list = (list_id_1 :> [limit |-> 11, tasks |-> 4])
  8. AddTask
       list = (list_id_1 :> [limit |-> 11, tasks |-> 5])
  9. AddTask
       list = (list_id_1 :> [limit |-> 11, tasks |-> 6])
  10. AddTask
       list = (list_id_1 :> [limit |-> 11, tasks |-> 7])
  11. AddTask
       list = (list_id_1 :> [limit |-> 11, tasks |-> 8])
  12. AddTask
       list = (list_id_1 :> [limit |-> 11, tasks |-> 9])
  13. AddTask
       list = (list_id_1 :> [limit |-> 11, tasks |-> 10])
  14. AddTask
       list = (list_id_1 :> [limit |-> 11, tasks |-> 11])
Saved in spec/Lists.result.json.
Next: change AddTask so that it refuses this, or change ShortLists. Then run pnk spec again.
```

**Read the run from the top, and not only its `Next:` line.** `Next:` names the last action, `AddTask`. But `AddTask`
did what it should: the list had room. The cause is at number 4, where `ChangeLimit` raised the limit to 11. **This is the
action that nobody thought of.** Had only `Start` changed, with no requirement written, every check would have passed.
In `spec/Lists.tla`, `ChangeLimit` refuses it too:

```tla
ChangeLimit(list_id, limit) ==
  /\ invalid_input:: limit \in 1..10
  /\ not_found:: list_id \in DOMAIN list
  \* the new limit has room for every task
  /\ list_full:: limit >= list[list_id].tasks
  /\ list' = [list EXCEPT ![list_id].limit = limit]
```

```sh
bundle exec pnk spec Lists
```

```text
spec/Lists.tla: no rule is broken, and every action ran, within 13 steps. TLC saw 139 states.
Saved in spec/Lists.result.json.
Next: commit spec/Lists.result.json with the spec.
```

A person approves it, and it lands:

```sh
git add spec && git commit -qm "Lists: no list holds more than 10 tasks"
```

Then the code, in a change of its own. In `app/lists/operations/start.rb`:

```ruby
# frozen_string_literal: true

module Lists
  class Start < Pinky::Operation
    creates List
    emits ListStarted
    input { field :limit, Integer, min: 1, max: 10 }

    def decide(input) = [ListStarted.new(limit: input.limit)]
  end
end
```

And in `app/lists/operations/change_limit.rb`:

```ruby
# frozen_string_literal: true

module Lists
  class ChangeLimit < Pinky::Operation
    changes List
    emits LimitChanged
    input { field :limit, Integer, min: 1, max: 10 }

    requires("the new limit has room for every task", refusal: :list_full, next: "Choose a higher limit.") do |list, input|
      list.tasks <= input.limit
    end

    def decide(_list, input) = [LimitChanged.new(limit: input.limit)]
  end
end
```

```sh
bundle exec pnk check Lists
```

The output ends with:

```text
The check passed. Updated contracts/lists.json. Review what changed there, and commit contracts/ with your code. The contract and the signatures of Passes weren't compared with the code: pnk check without a name does that.
```

`pnk diff` shows what callers will see. A caller that asked for a limit of 11 is now refused, so it is breaking, with
exit code 1. The requirement asked for exactly that:

```sh
bundle exec pnk diff HEAD
```

```text
Compared contracts/ with HEAD (3f937a8).

breaking  Lists: change_limit: the input limit had no max:, and now has max: 10
breaking  Lists: start: the input limit had no max:, and now has max: 10

shown  Lists: spec: spec/Lists.tla has another text of Lists.tla and ListsRequirements.tla, so a row may ask for something else now. A person approves that
compatible  Lists: change_limit: the search now tries 9, 10 for the input limit
compatible  Lists: start: the search now tries 9, 10 for the input limit
compatible  Lists: requirement ShortLists: it is new in spec/Lists.tla, and open

Some changes don't show here: a guard made stricter or a rule loosened under the same sentence, what an operation does with its inputs and which events it emits, another where in a listing, a refusal's message or its next step, what a method of the app computes for an answer, and another value of a constant that isn't written out in the code. Only a review of the code can find them.

Found 2 breaking changes, listed first. This compares contract files, which only a pnk check that passes writes. If the code has changed since, run pnk check first, then this again.
Next: make sure that every caller can take what is breaking. Say why in the pull request, or change the code back.
```

```sh
git add -A && git commit -qm "Lists: a limit is at most 10"
```

## A refactor

**A refactor changes no line of the spec.** Only steps 6 and 7 apply. Here the guard of `AddTask` moves into a method of
the list. In `app/lists/aggregates/list.rb`:

```ruby
# frozen_string_literal: true

module Lists
  class List < Pinky::Aggregate
    field :limit, Integer
    field :tasks, Integer

    invariant("a list never has more tasks than its limit", refusal: :list_full) { |list| list.tasks <= list.limit }
    invariant("a list never has fewer than zero tasks", refusal: :no_tasks) { |list| list.tasks >= 0 }

    evolve do
      creates(ListStarted) { |event| new(limit: event.limit, tasks: 0) }
      on(TaskAdded) { |list, _event| list.with(tasks: list.tasks + 1) }
      on(TaskFinished) { |list, _event| list.with(tasks: list.tasks - 1) }
      on(LimitChanged) { |list, event| list.with(limit: event.limit) }
    end

    def room? = tasks < limit
  end
end
```

In `app/lists/operations/add_task.rb`:

```ruby
# frozen_string_literal: true

module Lists
  class AddTask < Pinky::Operation
    changes List
    emits TaskAdded

    requires("the list has room", refusal: :list_full, next: "Raise the limit first.") { |list| list.room? }

    def decide(_list, _input) = [TaskAdded.new]
  end
end
```

```sh
bundle exec pnk check Lists
```

The output ends with:

```text
The check passed. The contract and the signatures of Passes weren't compared with the code: pnk check without a name does that.
```

```sh
bundle exec pnk diff HEAD
```

```text
Compared contracts/ with HEAD (75fd093).

Some changes don't show here: a guard made stricter or a rule loosened under the same sentence, what an operation does with its inputs and which events it emits, another where in a listing, a refusal's message or its next step, what a method of the app computes for an answer, and another value of a constant that isn't written out in the code. Only a review of the code can find them.

No contract differs from HEAD (75fd093). This compares contract files, which only a pnk check that passes writes. If the code has changed since, run pnk check first, then this again.
```

**That doesn't show that every call does the same as before.** A spec can leave a choice open, and two versions of the
code can both follow it. The app's tests cover the rest.

**Every row of the progress report stays done,** and `script/side` checks it: the contract file records each row, and
`pnk diff --ratchet` fails when a change undoes one.

```sh
git add -A && git commit -qm "Lists: the list says whether it has room"
```

```sh
git show HEAD~1:script/side | sh -s HEAD
```

```text
HEAD implements: it lands, since its checks pass and nothing went backwards.
```

### A change that goes backwards is held

A change to the code alone can still make a check weaker. Here, a rule of `List` is written in a way that the proof
can't follow, and `accept:` settles for less, so that `pnk check` still passes. In `app/lists/aggregates/list.rb`:

```ruby
# frozen_string_literal: true

module Lists
  class List < Pinky::Aggregate
    field :limit, Integer
    field :tasks, Integer

    invariant("a list never has more tasks than its limit", refusal: :list_full) { |list| list.tasks <= list.limit }
    invariant("a list never has fewer than zero tasks", refusal: :no_tasks,
              accept: :runtime, because: "a sign is easier to read") { |list| !list.tasks.to_s.start_with?("-") }

    evolve do
      creates(ListStarted) { |event| new(limit: event.limit, tasks: 0) }
      on(TaskAdded) { |list, _event| list.with(tasks: list.tasks + 1) }
      on(TaskFinished) { |list, _event| list.with(tasks: list.tasks - 1) }
      on(LimitChanged) { |list, event| list.with(limit: event.limit) }
    end

    def room? = tasks < limit
  end
end
```

```sh
bundle exec pnk check Lists
```

The output ends with:

```text
The check passed. Updated contracts/lists.json. Review what changed there, and commit contracts/ with your code. The contract and the signatures of Passes weren't compared with the code: pnk check without a name does that.
```

`script/side` runs `pnk diff --ratchet`. It sees both rules go from proved to searched, since a rule that the proof
can't follow can cost the others their proof. The rows of the spec that rest on them go down too, and the requirement
`NoneBelowZero` is open again. The script holds the change:

```sh
git add -A && git commit -qm "Lists: the sign of the tasks"
```

```sh
git show HEAD~1:script/side | sh -s HEAD
```

```text
weakening  Lists: List: the invariant "a list never has fewer than zero tasks" was proved, and is now searched up to 5 steps, with 2 of each kind and a few sample values per field
  This goes backwards, and no entry under ratchet: in pinky.yml lets it.
weakening  Lists: List: the invariant "a list never has more tasks than its limit" was proved, and is now searched up to 5 steps, with 2 of each kind and a few sample values per field
  This goes backwards, and no entry under ratchet: in pinky.yml lets it.
weakening  Lists: action AddTask: it was done, proved, and is now done, searched
  This goes backwards, and no entry under ratchet: in pinky.yml lets it.
weakening  Lists: action ChangeLimit: it was done, proved, and is now done, searched
  This goes backwards, and no entry under ratchet: in pinky.yml lets it.
weakening  Lists: action FinishTask: it was done, proved, and is now done, searched
  This goes backwards, and no entry under ratchet: in pinky.yml lets it.
weakening  Lists: invariant List_1: it was done, proved, and is now done, searched
  This goes backwards, and no entry under ratchet: in pinky.yml lets it.
weakening  Lists: requirement NoneBelowZero: it was done, proved, and is now open
  This goes backwards, and no entry under ratchet: in pinky.yml lets it.
The ratchet fails: 7 weakenings that no entry in pinky.yml lets go, listed above. This compares contract files, which only a pnk check that passes writes. If the code has changed since, run pnk check first, then this again.
HEAD implements, and goes backwards: it is held for a person.
```

The person reads it, and refuses it. The commit goes:

```sh
git reset -q --hard HEAD~1
```

**The ratchet doesn't see a test that is removed.** `script/side` holds any change to the lines of `test/`. Here one
test of `test/lists_test.rb` is gone:

```ruby
# frozen_string_literal: true

require "minitest/autorun"
require_relative "../app"

# The four calls of step 3 of the guide: with the guard of step 4, the last one is refused.
class ListsTest < Minitest::Test
  def run = Pinky.from_empty { super }

  def test_a_full_list_takes_no_more_tasks
    list = Lists.start(limit: 1).value[:list_id]
    Lists.add_task(list_id: list)

    assert_equal :list_full, Lists.add_task(list_id: list).refusal.code
  end
end
```

```sh
git add -A && git commit -qm "Tests: one fewer"
```

```sh
git show HEAD~1:script/side | sh -s HEAD
```

```text
HEAD implements, and changes or removes lines of tests: it is held for a person.
```

```sh
git reset -q --hard HEAD~1
```

## What is done, and what stays done

**`pnk check` prints the progress report** of each module that has a spec, as above: one row for each thing that the spec
asks for, open, not built yet or done, and its `Next:` line as the first task. A module that is half built passes.
**`pnk check --strict` fails** until every row is done, nothing is outside the spec, and the saved result of `pnk spec` is
current and passed. An app runs it before a release. See [the progress report](../reference/pnk.md#the-progress-report-of-a-module-with-a-spec).

**What is done stays done.** The contract file records each row, and `pnk diff main --ratchet` fails when a change
undoes one: a row that was done and is open, a lower level, a row that is gone, or something new outside the spec. It
fails too when a rule of the module is lower or gone, or the search covers less, and when a change mixes both sides.
Above, it held the sign of the tasks. A row at a lower level or gone needs an entry under `ratchet:` in `pinky.yml`, in a
defining change of its own, such as `lower: [{ action: AddTask, to: searched, because: "…" }]`. A row that is open
again has none: the code has to do it again. See [`pnk diff BASE --ratchet`](../reference/pnk.md#pnk-diff-base---ratchet).

An agent that implements is done when `pnk check --strict` and `pnk diff main --ratchet` both exit with 0.

## Rules about "eventually", and fairness

**A rule about a run is made of claims.** Each claim is about every run, and `P` and `Q` are each about one state:

| Claim | Means |
|---|---|
| `<>P` | Eventually `P`. |
| `[]<>P` | `P` again and again. |
| `<>[]P` | From some point on, always `P`. |
| `P ~> Q` | Each time that `P` is true, `Q` is true then or later. |
| `[][A]_v` | Each step is an `A` step, or leaves `v` as it is. |

Only `/\` and `\A` may stand around the claims. For "one or the other", write `<>(A \/ B)`, and not `<>A \/ <>B`.
A rule that assumes something, such as `~<>(pass = 1) => <>(pass = 0)`, is exit code 2: it can hold with nothing
checked.

**A run can stop,** so no "eventually" holds without fairness. Fairness stands in `Spec` alone, and every rule assumes
it. The action in each `WF_vars(…)` or `SF_vars(…)` is `Next`, `Operations` or `Environment`, or a step joined to one of
them with `/\`, such as `WF_vars(Settle(id) /\ Next)`. Any other is exit code 2. A step that `Next` doesn't have would
drop the runs that break a rule.

- **`WF_vars(Next)` doesn't make each operation run.** It says only that some step happens while one is possible. One
  operation can then run forever, and another never.
- **Add the weakest fairness that the app really gives,** on the one step that a rule needs: `WF`, and not `SF`.
  Fairness added for one rule can make another one hold that is broken without it.
- **Pinky doesn't compare fairness with the code.** A rule about "eventually" stays "design only".

> **Not built yet** ([#445](https://github.com/sophiedeziel/pinky/issues/445)): each result naming the fairness that it
> holds under, and a `P ~> Q` whose `P` no run reaches counting as checking nothing.

See [RFC 0030](../../rfc/0030-fairness-a-spec-may-assume.md).

## The bound on steps, in short

- **Count the calls of the longest run that the requirements speak of,** and set `Within_steps` to at least that. Write
  the count in the comment above it. A requirement about the 11th task needs every run that reaches 11 tasks.
- **Count every way there,** and not only the one that comes to mind. Above, the obvious way was through `Start`. The
  way through `ChangeLimit` takes one more call.
- **"No rule is broken" only covers the steps that TLC looked at.** On one app's spec, 5 steps missed two planted
  mistakes, and 9 found both.
- **Try the bound on a planted mistake.** Break a guard on purpose, and run `pnk spec`. If it finds nothing, the bound
  or the values are too small. Then put the guard back.
- **Values matter as much as steps.** Try each limit on both sides: above, without 11 in the `.cfg`, no number of steps
  would have found the mistake.
- **More steps cost more states.** Compare the states that TLC saw above, within 5 steps and within 13. Raise the bound
  for a reason, and look at it again when the spec gains actions.

The search of `pnk check` has bounds of its own, in `pinky.yml`: see [Choose the bounds of the
search](choose-the-bounds.md).

## Choosing bounds that finish

**Lower the values first, and the steps last.** `pnk spec` gives each run of TLC 600 seconds. A run that is still going
then has no answer: exit code 2, and nothing is saved. `pnk spec` then says how far TLC got, which actions made the most
moves, and which values to lower. This is what it said of a spec of chirp, one of Pinky's example apps:

```text
spec/Likes.tla: TLC was stopped after 600 s, before it had an answer. It got 335 s of processor time in those 600 s.
At its last count, it had reached step 5 of the 5 that Within_steps allows, with 35,481 states found, and 23,768 whose moves it hadn't tried yet.
The actions that made the most moves: Blocks_Block (37%), Blocks_Unblock (37%), Neighbours_change (22%).
Next: give fewer values to Accounts_BlockList_handle (spec/Likes.cfg:49), Accounts_BlockList_blocking (spec/Likes.cfg:50) or Accounts_BlockList_blocked_by (spec/Likes.cfg:51), or lower the bound on steps in Within_steps (spec/Likes.tla:357). Then run pnk spec again.
```

Read it in this order:

- **Which values to lower.** The `Next:` line names the constants that cost the most, with their line in the `.cfg`.
  Each `\E` in an action tries each of its values. So an action that takes three values for each of six fields tries
  3 × 3 × 3 × 3 × 3 × 3 = 729 calls, and 1 call with one value for each. Give a field one value when nothing in the
  spec asks about it. Keep both sides of each limit, as in the section above.
- **Where the moves went.** One action often makes most of them. Its values are the ones to lower. If that action is in
  `Environment`, it stands for another module: its own spec tries it with more values.
- **Which step TLC had reached.** TLC looks at all the runs of 1 step, then all those of 2, and so on. The last step costs the
  most: in Pinky's example apps, the 5th step had from 1.2 to 490 times as many states as the first 4 together. Lower
  the bound only to what the requirements need, as [Choose a bound on steps](#choose-a-bound-on-steps) says. With fewer
  steps, TLC misses every run that is longer.
- **How much processor time TLC got.** The 600 seconds are measured by the clock. On a busy machine, TLC gets only part of
  that time. Then it says so, and running `pnk spec` again on a quieter machine may be enough.

**Each value that you leave out is one that TLC never tries.** Write in a comment in the `.cfg` which values you left out,
and why. The export does the same for the values that it leaves out.

## Two fields that mirror each other

Suppose that the app gains members, who can block each other. Each member has two lists: whom they block, and who blocks them. The two mirror
each other. The code keeps each list as names in a text, and Pinky can't compare a text with a set. **Give each field
its meaning as a set in the spec, and mark it `NotCompared`, with the reason.** TLC then checks the design with the
sets, and Pinky doesn't compare those two fields with the code.

In a new file, `spec/MembersRequirements.tla`:

```tla
---- MODULE MembersRequirements ----
VARIABLE member
\* When one member blocks another, the other is blocked by them, and only then.
Mirrored ==
  \A a, b \in DOMAIN member :
    /\ b \in member[a].blocking => a \in member[b].blocked_by
    /\ a \in member[b].blocked_by => b \in member[a].blocking
====
```

In a new file, `spec/Members.tla`. `Pinky` is Pinky's own module of TLA+, which brings `NotCompared`. **One action
changes both lists,** in one step, so that they can't drift apart:

```tla
---- MODULE Members ----
EXTENDS Integers, TLC, Pinky
CONSTANTS MemberIds, MemberIds_elsewhere
ASSUME MemberIds \cap MemberIds_elsewhere = {}
VARIABLE member

MemberIds_given == DOMAIN member \cup MemberIds_elsewhere

\* The code keeps each list as names in a text, which Pinky can't compare.
Member == [blocking:   NotCompared("a list kept in a text", SUBSET MemberIds),
           blocked_by: NotCompared("a list kept in a text", SUBSET MemberIds)]

Init == member = <<>>

Join(member_id) ==
  /\ member' = member @@ (member_id :> [blocking |-> {}, blocked_by |-> {}])

Block(member_id, other_id) ==
  /\ not_found:: member_id \in DOMAIN member
  /\ not_found__2:: other_id \in DOMAIN member
  /\ itself:: member_id /= other_id
  /\ member' = [member EXCEPT ![member_id].blocking = @ \cup {other_id},
                              ![other_id].blocked_by = @ \cup {member_id}]

Unblock(member_id, other_id) ==
  /\ not_found:: member_id \in DOMAIN member
  /\ not_found__2:: other_id \in DOMAIN member
  /\ itself:: member_id /= other_id
  /\ member' = [member EXCEPT ![member_id].blocking = @ \ {other_id},
                              ![other_id].blocked_by = @ \ {member_id}]

Operations ==
  \/ \E member_id \in MemberIds \ DOMAIN member : Join(member_id)
  \/ \E member_id, other_id \in MemberIds_given : Block(member_id, other_id)
  \/ \E member_id, other_id \in MemberIds_given : Unblock(member_id, other_id)
Environment == FALSE
Next == Operations \/ Environment

INSTANCE MembersRequirements

\* At most 5 steps: two members join, one blocks the other, and unblocks them.
Within_steps == TLCGet("level") <= 5

Fields == \A member_id \in DOMAIN member : member[member_id] \in Member
====
```

- `not_found__2::` is a second guard with the same code: two labels in one action can't share a name.
- `/=` means "is not": nobody blocks themselves.
- `@` in `EXCEPT` is the value before, so `@ \cup {other_id}` adds one name to the set.

In a new file, `spec/Members.cfg`:

```cfg
INIT Init
NEXT Next
CONSTRAINT Within_steps
CHECK_DEADLOCK FALSE
INVARIANTS
  Fields
  Mirrored
CONSTANTS
  MemberIds = {m1, m2}
  MemberIds_elsewhere = {m_elsewhere}
```

```sh
bundle exec pnk spec Members
```

```text
spec/Members.tla: no rule is broken, and every action ran, within 5 steps. TLC saw 7 states.
Saved in spec/Members.result.json.
Next: commit spec/Members.result.json with the spec.
```

The module `Members` isn't written yet. `pnk spec` needs only the spec. **The rule guards the design:** if `Unblock`
forgets the other list, `pnk spec` finds it. Try it in `spec/Members.tla`:

```tla
Unblock(member_id, other_id) ==
  /\ not_found:: member_id \in DOMAIN member
  /\ not_found__2:: other_id \in DOMAIN member
  /\ itself:: member_id /= other_id
  /\ member' = [member EXCEPT ![member_id].blocking = @ \ {other_id}]
```

```sh
bundle exec pnk spec Members
```

```text
spec/Members.tla: Mirrored is broken, within 5 steps. The shortest run that breaks it:
  1. Init
       member = <<>>
  2. Join
       member = (m1 :> [blocking |-> {}, blocked_by |-> {}])
  3. Join
       member = (m1 :> [blocking |-> {}, blocked_by |-> {}] @@ m2 :> [blocking |-> {}, blocked_by |-> {}])
  4. Block
       member = (m1 :> [blocking |-> {}, blocked_by |-> {m2}] @@ m2 :> [blocking |-> {m1}, blocked_by |-> {}])
  5. Unblock
       member = (m1 :> [blocking |-> {}, blocked_by |-> {m2}] @@ m2 :> [blocking |-> {}, blocked_by |-> {}])
Saved in spec/Members.result.json.
Next: change Unblock so that it refuses this, or change Mirrored. Then run pnk spec again.
```

Then put the line back as it was.

**What is left to the code's tests.** Pinky compares the rest of each call with the spec: the guards, the order of the
refusal codes, and any other field. It doesn't compare what a call writes into the two texts. So `Mirrored` is
checked in the design only, and code that forgets to write one of the texts passes. Write a test that blocks and
unblocks, and reads both members each time.

In the code, changing two members in one call is a flow, with a part for each member. Keep both texts in the same flow,
so that no call can write one without the other.

## Read more

- [RFC 0016](../../rfc/0016-plan-with-the-spec.md): the spec comes first, with all the reasons
- [`pnk export tla`](../reference/pnk.md#pnk-export-tla-aggregate) and [`pnk spec`](../reference/pnk.md#pnk-spec-module): every option, and what
  they refuse
- [Every operation is a contract](../explanation/every-operation-is-a-contract.md): what the checks of the code can and
  can't see
- [Learn TLA+](https://learntla.com), by Hillel Wayne
