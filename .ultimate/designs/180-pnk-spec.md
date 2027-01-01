# #180, part 1: `pnk spec` checks a design before its code

**What this part builds:** the command, its refusals, the run of TLC, the actions that never ran, "eventually" with every
state, and the saved result with its fingerprint. It also brings Pinky's own TLA+ module. #180 is larger than one pull
request, so this one is "Part of #180". What is left is listed at the end.

Checked against RFC 0016: "Where the spec lives", "The part of TLA+ that Pinky reads", "A call and a step", "Checking a
spec", "Java, for the checks only", and "Which command fails, and when".

## What it reads

`pnk spec [MODULE] [--fetch-java]`, in the app's folder.

- **With MODULE** (`Crossings`, or `Harbour::Crossings`): `spec/Crossings.tla` and `spec/Crossings.cfg`. A nested module
  is `spec/Harbour_Crossings.tla` (RFC 0016, "Where the spec lives").
- **Without MODULE:** every `spec/*.tla` but the `…Requirements.tla` files, one after the other. Each needs its `.cfg`.
- **The app is loaded,** as for `pnk export tla`. `TLA::Connection` needs the app's modules to see how the specs
  connect. The module of the spec need not exist yet.
- **`--fetch-java`** fetches the pinned Java first (`TLA::Runtime.fetch`), then checks.

## What it refuses: exit code 2, with the line and a `Next:` line

Nothing here is a broken rule, and nothing is a pass.

1. **What SANY can't read, and what Pinky doesn't read:** `TLA::Reader`. It refuses an `AXIOM`, which TLC never checks
   (issue comment from #213).
2. **A requirements file that the spec doesn't use:** `Spec#left_out` (issue comment from #331).
3. **Specs that connect in another way than Pinky works out,** and a `Next` that isn't exactly `Operations \/
   Environment`: `TLA::Connection#check`, which #297 built. It isn't built twice.
4. **A `Spec` that isn't `Init /\ [][Next]_vars` with all the variables, and then fairness:** the check that `Contents`
   has. **#445 adds RFC 0030's rule there:** fairness only about a step of `Next`, and no rule that assumes something.
5. **What the `.cfg` may not hold** (RFC 0016, "Checking a spec"). It may hold only:
   - `INIT Init` with `NEXT Next`, or `SPECIFICATION Spec`;
   - `CONSTANT` lines: a constant of the spec, or of a spec that it uses with `=[Module]`, given a value, or given a
     definition with `<-`. A definition that isn't a constant may take a number only when it is a limit: a number with no
     variable and no constant in it, such as `MaxKey`;
   - at most one `CONSTRAINT`, whose definition is exactly `TLCGet("level") <= N`;
   - `CHECK_DEADLOCK FALSE`;
   - `INVARIANT` and `PROPERTY` lines that name rules.

   Anything else is refused with its line: `VIEW`, `SYMMETRY`, `ALIAS`, `ACTION_CONSTRAINT`, `POSTCONDITION`, another
   `CONSTRAINT`, an action or a rule put in another one's place.
6. **A rule that the `.cfg` doesn't list** (issue comment from #331). The rules are those of the spec and of its
   requirements file, as `TLA::Contents` finds them, except one that another rule uses.
7. **A text above U+FFFF,** such as an emoji, in the spec or in the `.cfg`: TLC counts it as two characters, Ruby as one.
   The message says that a comment can cause it.
8. **No Java,** a run that was stopped or took too long, and anything else where TLC has no answer: `TLA::TLC#check`
   raises it already.

## What it runs

- **SANY,** through `TLA::Reader`, with Pinky's module in the library folder.
- **TLC once with the `.cfg` as it is,** with `-coverage`, so that it says how often each action ran. This run checks
  every rule about a state or a step. TLC's coverage names each branch of `Operations` and `Environment` by its place in
  the spec. Pinky gives it the name of the action that the branch calls.
- **TLC a second time without the `CONSTRAINT`,** only when a listed rule is about "eventually" and the `.cfg` has a
  bound. That run has only those rules. When it doesn't finish in time, the answer for them is "can't tell": exit code 2.

## What it prints

Each module, then one `Next:` line.

```text
spec/Crossings.tla: no rule is broken, and every action ran, within 5 steps. TLC saw 3,348 states.
Saved in spec/Crossings.result.json.
Next: commit spec/Crossings.result.json with the spec.
```

```text
spec/Crossings.tla: Sailing_1 is broken, within 5 steps. The shortest run that breaks it:
  1. Init
  2. Schedule
       sailing = (sailing_id_1 :> [name |-> "a", capacity |-> 2, aboard |-> 0, status |-> "boarding"])
  3. ChangeFerry
       sailing = (sailing_id_1 :> [name |-> "a", capacity |-> 1, aboard |-> 2, status |-> "boarding"])
Saved in spec/Crossings.result.json.
Next: change ChangeFerry so that it refuses this, or change Sailing_1.
```

```text
spec/Crossings.tla: no rule is broken within 5 steps, but BoardWithPass never ran. Either the design never allows it,
or the values in spec/Crossings.cfg never let it run, or it needs more steps.
Next: give BoardWithPass values in spec/Crossings.cfg with which it can run, or more steps. If it still never runs,
correct the design.
```

## Exit codes

| Code | When |
|---|---|
| 0 | No rule is broken, and every action ran at least once. |
| 1 | A rule is broken: the shortest run is shown. Or an action never ran: it is named, with the causes. |
| 2 | No answer: everything under "What it refuses", and "can't tell" for "eventually". |

With several modules, the exit code is the highest one.

## What it saves, and where

**`spec/<Module>.result.json`, beside the spec.** It is written after exit code 0 or 1, from what TLC answered. Nothing
is written after exit code 2, so a result that was saved before stays as it was. Either it is still about the same
files, or it is stale.

```json
{
  "format": 1,
  "spec": "Crossings",
  "exit_code": 0,
  "broken": [],
  "never_ran": [],
  "steps": 5,
  "states": 3348,
  "pinky": "482858d3…",
  "files": { "Crossings.cfg": "sha256…", "Crossings.tla": "sha256…", "CrossingsRequirements.tla": "sha256…" }
}
```

- **`files`** has every file of the spec's folder that SANY read for it, through `INSTANCE` or `EXTENDS`, directly or
  not, and the `.cfg`, each with its SHA-256. So a change in `Passes.tla` makes the result of `Crossings` stale (#162).
  Pinky's own module is covered by `pinky`.
- **`pinky`** is the Git revision of Pinky that ran the check, or `null` when Pinky can't establish one.
- **The same files and the same build give the same text:** no time, no path, no machine.

**Why a file of its own, and not the contract file.** RFC 0016 says that "the contract file keeps the result". `pnk spec`
runs before the module's code exists, and Pinky writes a contract file only for a module of the code. So `pnk spec`
saves the result beside the spec, and #183 copies it into the contract file when `pnk check` writes that. The file is in
`spec/`, so it is on the defining side: the ratchet (#184) refuses a change that touches it beside code.

## How "stale" is decided

`TLA::Saved.of(spec)` reads the file without Java, and answers one of these. Only the first one with exit code 0 is a
pass. #183 uses it for `--strict`.

| Answer | When |
|---|---|
| **current** | Every file in `files` has that SHA-256 now, and the Pinky that asks has a revision, the one in `pinky`. |
| **stale** | A file in `files` changed or is gone, or the revision is another one. |
| **no revision** | The saved result or the Pinky that asks has no revision. It never counts, and running `pnk spec` again can't help: `Next:` says to install a build that has one (#180's correction of RFC 0016). |
| **missing** | There is no saved result. |
| **unreadable** | The file isn't one that Pinky wrote. |

A changed file that the spec didn't use before can only be used through a file that changed too, so `files` is enough.

**Pinky's revision** is established, never taken from what the gem says:

- the files of `pinky-core`, `pinky-cli` and `pinky-tla` that run are in one Git checkout;
- `git status` finds nothing changed, nothing untracked and nothing ignored in those three folders;
- then the revision is that checkout's `HEAD`.

Bundler installs a gem from Git as such a checkout. A gem from RubyGems and a checkout with a local change have no
revision. A gem built from a revision with a patch has none either (tickoff's case).

## Pinky's own module

`pinky-tla/libexec/pinky/Pinky.tla` has `Blank`, `Sum`, `Count`, `NotCompared` and `NotFollowed`, with the meaning that
`TLA::Evaluator` gives them:

- `Blank(text)`: every character is one of the 25 that `[[:space:]]` matches (#135). TLA+ can't write a NUL, so `strip`
  has nothing more to take.
- `Sum(f)`: the values of the function `f` added up. `Count(s)`: how many elements the set `s` has.
- `NotCompared(reason, value)` and `NotFollowed(where, value)`: the value. They mark it for conformance.

`pnk spec` reads and checks with it. `pnk export tla` still reads with the stand-in in `libexec/only_to_read`, so that
none of its recorded answers change here. A later part takes the stand-in out, as the issue asks.

## Tests

`rake test` starts no Java: TLC's and SANY's answers are recorded (`RecordedJava`). Each case has its twin that passes.

- a spec whose rules hold: exit code 0, and the saved result;
- a rule that breaks, with its run: exit code 1. Its twin is the same spec with the guard;
- an action that never ran: exit code 1. Its twin gives it a value with which it runs;
- a spec that SANY refuses, and an `AXIOM`: exit code 2, nothing saved. Twins: the corrected spec, and an `ASSUME`;
- a `VIEW`, another `CONSTRAINT`, an action put in another one's place, a rule that the `.cfg` doesn't list, and a
  narrower `Spec`: exit code 2. Twins: the export's own `.cfg`, and `Init /\ [][Next]_vars`;
- "eventually": a payment that is stuck after five steps is found without the bound. A `CONSTRAINT` that hides a broken
  "eventually" is no pass (printfarm's case);
- a saved result that is missing, stale after a change in a spec that this one uses (#162), from another revision, and
  without a revision: none is a pass. Twin: the current one;
- the revision: a clean checkout has one, and one with a changed, an untracked or an ignored file has none.

## Part 2: what is checked besides the rules

**How:** Pinky writes a module that `EXTENDS` the spec, `Pinky_<Spec>`, beside copies of the spec's files in a folder of
its own. TLC checks it in the run with the bound, with `INIT Init` and `NEXT Pinky_next`. `Design::Printer` writes back
what Pinky read, with parentheses around every operator, and with another module's names as the spec sees them
(`Passes!UseRides_after`, `passes_pass`).

- **Each call, part by part** (`Design::Checks`): one invariant for each check. For `X_allowed(before, …)` with `X_after`:
  the conditions up to it imply `X_ensures(before, X_after(before, …), …)`, and the spec's own rules that read that
  variable, on `Pinky_state(…)!Rule`, an `INSTANCE` of the spec with the states between parts. The requirements are not
  checked between parts (RFC 0016). The action's own `_ensures`, and that of another module's action that it takes
  whole, as `~ENABLED (Action(…) /\ ~Action_ensures(v, v', …))`: that finds a call that changes nothing. With a bound,
  `TLCGet("level") < N =>` first.
- **Conditions that never refused:** for each label, directly or in what the action calls, a probe
  `TLCGet("level") < N /\ (\E … : the conditions before it /\ ~it) /\ UNCHANGED vars`, in `Pinky_next`. TLC's coverage
  counts each action, so a probe that was never taken names its condition. A probe adds no state, and no step that
  changes something. With `CHECK_DEADLOCK`, it needs `ENABLED Next`. The coverage of an expression inside an invariant
  was tried first, and TLC leaves out the parts of some expressions, so it can't be read.
- **"Eventually"** is now always checked in a run of its own, with `Spec`: the run with the checks has no fairness.
- **The forms of a part that Checks reads, and no other** (printfarm's rounds 1 and 2 on #472): `X_allowed(…)` as a
  condition of its own in the action's `/\` list, with or without a label, and `X_after(…)` as a `LET` without
  parameters or as the next value of a variable. Any other use of `X_allowed`, `X_after` or `X_ensures`, in the action
  or in a definition that it calls, is exit code 2 with its line (`Checks#refuse_hidden`). Round 2 found a part inside a
  definition, a `LET` and an `IF`; each new shape would have been one more patch, so every shape that isn't read is
  refused. A read, `X_allowed` without `X_after`, has its
  `X_ensures` checked of the state that it leaves as it was. A rule that reads several variables is checked after each
  part that changes one of them. A label that isn't in a `/\` list is named as one that Pinky can't tell about.
- **Limits never tried:** each definition that the `.cfg` gives a smaller number, on either side of 0.
- **ASSUMEs** of every module reached through `INSTANCE`, with or without a name, written as the spec sees them. TLC
  checks those of the spec and of what it `EXTENDS` only (tried with the real Java). A false one is exit code 2, with
  its own file and line.
- **Never ran:** with a bound, TLC runs again without it, for 60 s. Ran then: it needs more steps. Still not, with every
  state: it never runs with these values. A branch of `Environment` is a call of another module, which may run in its
  own spec.
- **`<-[Mod]`** (printfarm's question on #454): TLC reads the definition on the right in the spec that it runs, and not
  in `Mod`. Without one there, it stops. So `Allowed` reads it where TLC does.
- **A release's version stands for its revision** (decided on #180): when every library runs from the gem folder of a
  version that isn't a prerelease, such as `gems/pinky-tla-0.1.0/lib`. A `.dev` gem and a checkout with a change have
  neither.
- **`libexec/only_to_read` is gone:** the export reads other specs with Pinky's real module.

## Left after part 2

- the RFC correction about the revision (#180: "`pnk spec` has to run again"), now that a release counts: an RFC PR;
- the adversarial review of the leads with the `review-spec-conformance` skill.
