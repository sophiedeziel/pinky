# Getting started

In this lesson you build the start of a to-do app. You write one rule about its data, Pinky finds a call that breaks the
rule, and you fix it. Pinky then proves that no call can break it.

You need to know Ruby. You don't need to know anything about Pinky.

**The data lives in memory for now.** When the program ends, what it stored is gone.

## Before you start

You need four programs. Each command prints a version when the program is there:

| Program | Check it with | To install it |
|---|---|---|
| Ruby, 3.3 or later | `ruby --version` | [ruby-lang.org](https://www.ruby-lang.org/en/documentation/installation/) |
| Bundler | `bundle --version` | It comes with Ruby. |
| Git | `git --version` | [git-scm.com](https://git-scm.com/downloads) |
| Z3, which does the proofs | `z3 --version` | `brew install z3` or `apt-get install z3` |

Bundler downloads Pinky from [its repository on GitHub](https://github.com/sophiedeziel/pinky). The repository is public,
so you need no GitHub account.

**An app with a TLA+ spec** (see [Work from a spec](../how-to/work-from-a-spec.md)) also needs Java and TLA+ Tools, for
`pnk spec`, `pnk export tla`, and `pnk check` of that app. This lesson doesn't:

| Program | Check it with | To install it |
|---|---|---|
| Java, 11 or later | `java -version` | `brew install --cask temurin@21`, `apt-get install openjdk-21-jre-headless`, or [adoptium.net](https://adoptium.net) |
| TLA+ Tools 1.8.0 (TLC and SANY) | `ls ~/.local/share/pinky/tla2tools-1.8.0/tla2tools.jar` | the `curl` command below |

TLA+ Tools is one file, with no installer. This command puts it where `pnk` looks:

```bash
curl --fail --location --create-dirs --output ~/.local/share/pinky/tla2tools-1.8.0/tla2tools.jar https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar
```

When `XDG_DATA_HOME` is set, `pnk` looks in its folder instead of `~/.local/share`. To keep the file elsewhere, set
`PINKY_TLA2TOOLS` to its full path. `pnk` checks that the file is the one Pinky supports before each run.

If Z3 is missing, `pnk check`, which you run in step 1, prints this and stops with exit code 2:

```text
Z3 can't be started: there is no program called "z3".
Next: install Z3 ("brew install z3" or "apt-get install z3"), then try again.
```

## 1. Create the app

Make an empty folder, and go into it:

```sh
mkdir pinky-lesson
```

```sh
cd pinky-lesson
```

Put this in a new file, `Gemfile`. It says where Bundler finds Pinky:

```ruby
source "https://rubygems.org"

git "https://github.com/sophiedeziel/pinky.git", branch: "main" do
  gem "pinky-core"
  gem "pinky-cli"
end
```

Install Pinky. The output has a line that starts with `Bundle complete!`:

```sh
bundle install
```

You now have `pnk`, Pinky's command. Create an app named `todo`:

```sh
bundle exec pnk new todo
```

It also installs the app's gems, from the app's own `Gemfile`:

```text
Created todo, with one module: todo/app/passes.rb.
Installing its gems, with bundle install.
Installed the gems of todo.
Next: cd todo, then bundle exec rake test.
```

Do what `Next:` says:

```sh
cd todo
```

```sh
bundle exec rake test
```

The output ends with:

```text
2 runs, 4 assertions, 0 failures, 0 errors, 0 skips
```

The app starts in `app.rb`. It has two lines of code: the first loads Pinky, the second loads every file in `app/`.

```ruby
require "pinky"

Pinky.load_app(__dir__)
```

The app comes with one example, `Passes`: a ferry company that sells passes with prepaid rides. Ask Pinky to check it:

```sh
bundle exec pnk check
```

```text
Passes: 1 rule, 1 proved
  Searched up to 5 steps, with 2 of each kind and a few sample values per field.

What each cost, the slowest first: calls of the search, then paths of the proof. 13 states in all.
  Passes::UseRides  42 calls  0.0 s  5 paths  0.1 s
  Passes::Issue      8 calls  0.0 s  3 paths  0.0 s
  Passes::ShowPass  21 calls  0.0 s

The check passed. Created sig/pinky/passes.rbs, for type checkers and editors. Commit sig/pinky/ with your code. Created contracts/passes.json. Commit contracts/ with your code.
```

The first line is the one to read: `Passes` has one rule, and it is proved. The numbers under "What each cost" say how much
work that was. The times, and the order of those lines, differ from run to run.

The check also wrote two files. `contracts/passes.json` says what the module promises its callers, and
`sig/pinky/passes.rbs` describes its types for editors. When you put your app in Git, commit both folders.

## 2. Write a module of your own

You'll add a to-do list with a limit: once it is full, it takes no more tasks. To keep this short, a list only counts its
tasks.

In Pinky, a **module** is one part of your app, with the calls that the rest of the app may make. Create the folders of a
module named `Lists`:

```sh
mkdir -p app/lists/aggregates app/lists/operations
```

Put this in `app/lists.rb`. The `exposes` line names the calls that anyone may make:

```ruby
module Lists
  extend Pinky::BoundedContext
  exposes :start, :add_task, :change_limit
end
```

An **event** is something that happened, and is stored. Three things can happen to a list. Put this in
`app/lists/events.rb`:

```ruby
module Lists
  class ListStarted < Pinky::Event
    field :limit, Integer
  end

  class TaskAdded < Pinky::Event
  end

  class LimitChanged < Pinky::Event
    field :limit, Integer
  end
end
```

An **aggregate** is a thing that your app keeps, with the rules about it. Here it is the list. Put this in
`app/lists/aggregates/list.rb`:

```ruby
module Lists
  class List < Pinky::Aggregate
    field :limit, Integer
    field :tasks, Integer

    invariant("a list never has more tasks than its limit", refusal: :list_full) { |list| list.tasks <= list.limit }

    evolve do
      creates(ListStarted) { |event| new(limit: event.limit, tasks: 0) }
      on(TaskAdded) { |list, _event| list.with(tasks: list.tasks + 1) }
      on(LimitChanged) { |list, event| list.with(limit: event.limit) }
    end
  end
end
```

- **`invariant`** is the rule: a sentence that must always be true, and the code that tests it.
- **`evolve`** says what the list looks like after each event.

An **operation** is one thing that a caller can ask for. Its `decide` method gives the events that happen. The first one
starts a list. Put this in `app/lists/operations/start.rb`:

```ruby
module Lists
  class Start < Pinky::Operation
    creates List
    emits ListStarted
    input { field :limit, Integer, min: 1 }

    def decide(input) = [ListStarted.new(limit: input.limit)]
  end
end
```

The second one adds a task. Put this in `app/lists/operations/add_task.rb`:

```ruby
module Lists
  class AddTask < Pinky::Operation
    changes List
    emits TaskAdded

    requires("the list has room", refusal: :list_full, next: "Raise the limit first.") { |list| list.tasks < list.limit }

    def decide(_list, _input) = [TaskAdded.new]
  end
end
```

The `requires` line is a **guard**. When its sentence isn't true, the call is refused, and nothing changes.

The last one changes the limit. Put this in `app/lists/operations/change_limit.rb`:

```ruby
module Lists
  class ChangeLimit < Pinky::Operation
    changes List
    emits LimitChanged
    input { field :limit, Integer, min: 1 }

    def decide(_list, input) = [LimitChanged.new(limit: input.limit)]
  end
end
```

## 3. Let Pinky find the bug

The code above has a bug. Maybe you saw it. Ask Pinky:

```sh
bundle exec pnk check
```

```text
Lists: 1 rule, 1 checked at runtime only
  Searched up to 5 steps, with 2 of each kind and a few sample values per field.

What each cost, the slowest first: calls of the search, then paths of the proof. 30 states in all.
  Lists::AddTask      45 calls  0.0 s  4 paths  0.1 s
  Lists::ChangeLimit  90 calls  0.0 s  4 paths  0.1 s
  Lists::Start        12 calls  0.0 s  3 paths  0.0 s

Passes: 1 rule, 1 proved
  Searched up to 5 steps, with 2 of each kind and a few sample values per field.

What each cost, the slowest first: calls of the search, then paths of the proof. 13 states in all.
  Passes::Issue      8 calls  0.0 s  3 paths  0.1 s
  Passes::UseRides  42 calls  0.0 s  5 paths  0.1 s
  Passes::ShowPass  21 calls  0.0 s

Problem 1. A rule breaks: a list never has more tasks than its limit (Lists::ChangeLimit)
  1. Lists.start(limit: 2) # creates list_1
  2. Lists.add_task(list_id: list_1)
  3. Lists.add_task(list_id: list_1)
  4. Lists.change_limit(list_id: list_1, limit: 1)
  Lists::ChangeLimit broke the rule "a list never has more tasks than its limit".
  Next: add a guard that refuses this call, or correct decide or evolve.

The check failed: 1 problem, listed above. All in Lists: nothing has to be corrected in Passes.
The signatures weren't compared with the code, since only a check that passes does that.
Next: correct Problem 1, then run pnk check again.
```

Read `Problem 1`. It is a list of calls that you could make yourself: start a list for two tasks, add two, then lower the
limit to 1. The list then has more tasks than its limit.

`AddTask` has a guard for the limit, and `ChangeLimit` has none. Nobody wrote a test for that. Pinky tried short runs of
calls until one broke the rule.

The first line says `checked at runtime only`: Pinky can't promise more for this rule now than to stop a call that
breaks it.

## 4. Fix it

`Next:` says to add a guard. Replace what is in `app/lists/operations/change_limit.rb` with this:

```ruby
module Lists
  class ChangeLimit < Pinky::Operation
    changes List
    emits LimitChanged
    input { field :limit, Integer, min: 1 }

    requires("the new limit has room for every task", refusal: :list_full, next: "Choose a higher limit.") do |list, input|
      list.tasks <= input.limit
    end

    def decide(_list, input) = [LimitChanged.new(limit: input.limit)]
  end
end
```

The sentence says what must be true for the call to go ahead. Check again:

```sh
bundle exec pnk check
```

```text
Lists: 1 rule, 1 proved
  Searched up to 5 steps, with 2 of each kind and a few sample values per field.

What each cost, the slowest first: calls of the search, then paths of the proof. 30 states in all.
  Lists::AddTask      45 calls  0.0 s  4 paths  0.2 s
  Lists::Start        12 calls  0.0 s  3 paths  0.0 s
  Lists::ChangeLimit  90 calls  0.0 s  4 paths  0.0 s

Passes: 1 rule, 1 proved
  Searched up to 5 steps, with 2 of each kind and a few sample values per field.

What each cost, the slowest first: calls of the search, then paths of the proof. 13 states in all.
  Passes::Issue      8 calls  0.0 s  3 paths  0.1 s
  Passes::UseRides  42 calls  0.0 s  5 paths  0.0 s
  Passes::ShowPass  21 calls  0.0 s

The check passed. Created sig/pinky/lists.rbs, for type checkers and editors. Commit sig/pinky/ with your code. Created contracts/lists.json. Commit contracts/ with your code.
```

The check passes, and `Lists` has `1 proved`. **Proved** is more than a search that found nothing: no call can break the
rule, whatever the list and whatever the new limit.

`Lists` now has its own files in `contracts/` and `sig/pinky/`. Commit them too.

## 5. Read what your module promises

`pnk explain` says in words what the module does, from the code:

```sh
bundle exec pnk explain Lists
```

```text
Lists
It has 3 calls that anyone can make and 1 rule (1 proved).
:invalid_input is for an input that is missing, unknown, of another type, past its limits, or a text that isn't valid UTF-8.

What anyone can call:

  Lists.add_task(list_id:): changes a list
    list_id: the id of a list
    It answers list_id.
    It refuses, in this order:
      :invalid_input
      :not_found when there is no such list
      :list_full unless the list has room
        Next: Raise the limit first.

  Lists.change_limit(list_id:, limit:): changes a list
    list_id: the id of a list
    limit: a whole number, at least 1
    It answers list_id.
    It refuses, in this order:
      :invalid_input
      :not_found when there is no such list
      :list_full unless the new limit has room for every task
        Next: Choose a higher limit.

  Lists.start(limit:): creates a list
    limit: a whole number, at least 1
    It answers list_id.
    It refuses:
      :invalid_input

What must stay true, and how strongly that is known:

  Proved: no call can break these, whatever the state and the input. This trusts that the app's code reads nothing from outside, such as the clock.
    a list never has more tasks than its limit (List)
```

Your guards' sentences are there, after `unless`, and so is your rule, under `Proved`.

## 6. Try it yourself

`pnk console` opens a Ruby prompt with your app loaded. Type what follows each `>`, one line at a
time. These are the four calls of step 3:

```sh
bundle exec pnk console
```

```text
The app is loaded, on an empty store. What you do here is forgotten when you leave.
irb(main):001> list = Lists.start(limit: 2).value[:list_id]
=> #<Pinky::Id Lists::List 1>
irb(main):002> Lists.add_task(list_id: list)
=> ok {list_id: #<Pinky::Id Lists::List 1>}
irb(main):003> Lists.add_task(list_id: list)
=> ok {list_id: #<Pinky::Id Lists::List 1>}
irb(main):004> Lists.change_limit(list_id: list, limit: 1)
=> refused :list_full: needs: the new limit has room for every task (Next: Choose a higher limit.)
irb(main):005> exit
```

Ruby 3.3 prints `{:list_id=>…}` where later ones print `{list_id: …}`.

The last call is refused, and the list is as it was. The caller gets a code for the program, `:list_full`, your sentence
after `needs:`, and what to do next.

You wrote one rule, and Pinky found the call that you forgot to guard.

## What's next

- **Use your app from a server or a script:** [Call an app from other code](../how-to/call-an-app.md).
- **Write tests for it:** [Test an app](../how-to/test-an-app.md).
- **See everything a module can have:** [The keywords of an app](../reference/keywords.md).
- **Understand `proved` and `checked at runtime only`:** [How strongly a rule holds](../explanation/how-strongly-a-rule-holds.md).
- **Search longer runs of calls:** [Choose the bounds of the search](../how-to/choose-the-bounds.md), with the
  [settings in `pinky.yml`](../reference/settings.md).
- **Write what the app must do before its code:** [Work from a spec](../how-to/work-from-a-spec.md).
- **Know why Pinky works this way:** [Every operation is a contract](../explanation/every-operation-is-a-contract.md).
