---
name: review-loading-and-cli
description: Use when reviewing Pinky.load_app, file layout, generated apps, pnk commands and exit codes, machine refusals, error messages, Next steps or how an adapter reports failures. Check what the app can call and what the user actually sees.
---

# Try it as the user and as a script

Use a fresh directory and a new Ruby process per case. Capture the command, files, stdout, stderr and
exit status. A unit test of the exception object won't tell you what Ruby prints or what a script sees.

## Can a new app start?

Follow the documented `pnk new` path with the generated Gemfile unchanged. Resolve its actual branch or
tag, install, run the generated tests and call the example. Don't let a local path override, an existing
bundle or a manually required file supply the missing dependency. In #55 the console worked in the
checkout while a first install couldn't find the gem. Identify whether the candidate, the advertised
dependency or the release packaging is at fault.

## Can something run that the loader didn't check?

Start with a working app under [RFC 0013](../../../rfc/0013-how-an-apps-files-are-laid-out.md). Put a
predicate used by both a guard and an invariant in the module's file. It must load before both consumers;
copying the predicate into two files would hide a missing place for shared Ruby (#87).

| Vary one thing | Observe |
|---|---|
| Require a valid file early, then load normally | It runs once and is still checked. Plain Ruby may call the loaded modules. |
| Leave an operation to `autoload` from `lib/` or a hidden folder | Try exposed and unexposed constants, then first use. An unchecked definition must not slip through (#89). |
| Add a class to the app module after `Pinky.load_app` | Try a normal declaration and constant assignment. Check whether the class actually becomes callable. |
| Move the declaration, not the helper (#94) | A module defined under `test/` is exempt. A helper there calling `extend` on a module defined in `lib/` must not exempt it. Distinguish the definition from the line to report. |

Use [load_app_test.rb](../../../pinky-core/test/load_app_test.rb) for fixtures. Check the named limits in
[RFC 0014](../../../rfc/0014-a-pinky-module-outside-app.md) before escalating an unusual reopening.

## Who supplied the diagnostic?

In a writer, try `changs` for `changes`, then separately omit `emits`. Run each under plain Ruby,
`Pinky.load_app`, `pnk console` and the test runner. Compare the app's file and line, `Next:` and when
the error appears. A runner can add a hint that
[plain Ruby never printed](https://github.com/sophiedeziel/pinky/issues/118#issuecomment-8061226446).
An unrelated Ruby typo stays Ruby's error. The missing `emits` is visible at load time; returning an
undeclared event from `decide` takes a call to discover (#116).

Repeat on the oldest supported Ruby. Compare an explicit block parameter with `_1` and implicit `it`.
The [fix for #71](https://github.com/sophiedeziel/pinky/pull/73) corrected the test, not the library:
`it` is an implicit block parameter only from Ruby 3.4.

## Who chose the exit status?

Use a command that loads the app. Compare a normal completion (`0`), a genuine negative finding (`1`)
and no answer (`2`). Try a load error, `exit 0`, `abort` and a worker that exits before the command
finishes. None should look like a completed check or an ordinary finding. Inspect the last output as
well as the status. [RFC 0011](../../../rfc/0011-how-pnk-finds-an-app.md) distinguishes a misplaced file
that prevents loading from a forgotten file in a manually loaded app. Test only commands present on
the reviewed revision; see [pnk_test.rb](../../../pinky-cli/test/pnk_test.rb).

## Follow every `Next:` to the end

On a copy, do exactly what each new `Next:` says, rerun the command, then the original call. Repeat in the
opposite situation (the file exists, the folder is taken, a person saved meanwhile). It blocks when the rerun
refuses again or loses a person's file (#247, #322). For a value the advice reads,
try `self::X`, a method's name, an accented constant and `""`: a crash where `main` printed the line blocks (#286).

## Can the reader follow the advice?

- Cross each event with the statuses it cannot start from. Check the refusal **code, message and `Next:`**
  separately. A derived status guard runs before a written guard. Renaming an archived project and
  unarchiving an active one cannot both be fixed by "unarchive it" (#46). Try event-specific guidance
  and the fallback from the rule when the guard has none.
- Trigger a name error through the real command. Look for the app's file and line and **one** diagnostic,
  not a second raw Ruby cause. Try a top-level, nested and anonymous module. For `Harbour::Crossings`,
  moving the file alone doesn't make the class path top-level. Apply the exact advice and run again
  ([#94](https://github.com/sophiedeziel/pinky/pull/94#pullrequestreview-6505452370)).
- Finish the original operation after following `Next:`. A rename that makes checkout load mustn't let
  it check customer A and record B ([#136](https://github.com/sophiedeziel/pinky/issues/136)). Check and
  record A with one id. Keep a case that really needs two ids. If the advice raises a bound, show it
  can [reach the missing call](../review-verification/SKILL.md).

## What reaches the caller?

For an adapter, compare a populated result and a genuinely empty one with a refusal, a `Pinky::Violation`
and a misspelled answer key. Inspect the status **and** rendered content outside the test runner.
`rescue StandardError` misses `Pinky::Violation`.
[One app returned an empty HTTP 200](https://github.com/sophiedeziel/pinky/issues/31#issuecomment-8162918354).
That's an adapter failure, not a Pinky HTTP contract. Reword the message but keep the refusal code.
The caller should still take the same path, not parse prose or turn a failure into an empty result or zero.

Report the smallest folder or call, actual output, status and what happened after following the advice.
Block an unchecked callable, false success or impossible recovery. For wording alone, use
[writing-docs](../writing-docs/SKILL.md) and distinguish a preference from incorrect guidance.
