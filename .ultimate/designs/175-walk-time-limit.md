# #175: a time limit for every walk

**Pick: stop a walk that runs past 10 seconds from a timer thread in the same process. Code that holds the stop off for
5 more seconds ends the check with "No answer". No fork.**

## The fault

A walk runs the app's code with unknown values. Nothing limits how long one walk runs (`TimeLimit.hearing` uses
`Float::INFINITY`). The issue's rule asks `n.revision.to_s != "1"`. The walk answers yes, and the rule then loops for ever.
No real state has that value, but the walk never ends, so `pnk check` never ends. It hangs in `Assumed.gap`, called from
`Vacuity#contradictory`, and in the same way without `rescue` and before #441. Reproduced on `main` at `8a6911bb`: killed
after 20 s. Its twin that ends gives `:searched` in 0.6 s.

## What a walk costs today (the four apps, `main` at `8a6911bb`)

Walks in the parent process, without printfarm's Printers, measured with a patch that times `Exploration#follow`. The
four checks ran at the same time, so the times are high.

| App | Explorations | Walks | Longest walk |
|---|---|---|---|
| chirp | 461 | 1,511 | 0.052 s |
| tickoff | 548 | 3,317 | 0.049 s |
| storefront | 905 | 37,003 | 0.167 s |
| printfarm | 95 | 2,102 | 0.091 s |

So a limit of 10 s for one walk is 60 times the longest real one. It is 10 s and not 5 s because the stop can land in
the code's own `ensure`, and code that works for more than 5 s before it waits must keep its cleanup (`Watch::LONGEST_WAIT`,
`test_a_cleanup_after_slow_code_is_not_cut`).

## Options

**A. Each exploration in a child process, as #441 does for calls.** SIGKILL stops any code. But:
- A fork and a pipe took 4 ms (printfarm, 57 MB) to 48 ms (storefront, 320 MB) each. For storefront that is 905 × 42 ms of
  the parent's CPU, about 38 s on top of a check of 204 s (+19%). The child's copies of memory come on top.
- Paths don't pass through Marshal as they are: 135 of chirp's 461 explorations, 114 of tickoff's 548 and 53 of
  storefront's 905 hold a symbolic value or an object of the app. Every caller (`Assumed.gap`, the induction,
  `FileWalks`, `Vacuity`) would need paths that carry only what it reads.
- What a walk loads (autoload, `require`) would stay in the child, as with #441, and be loaded again by each walk.

**B. A step count on walks.** It counts nothing in `loop { }` or `while true; end`: they make no call that a hook sees.
A `:line` or `:b_call` hook on every walk would see the first, not the second, and would slow every walk.

**C. A timer thread for each exploration (the pick).** It sleeps until the running walk is 10 s old. Then it notes the
walk's failure, "it ran for more than 10 seconds", and raises `Walk::Stopped` in the walk's thread, in the same way that
Ctrl-C stops a walk (hooks off, wait until the code is out of them, raise, hooks on: #220, #312). The walk ends like one
that the prover can't follow, so the rule isn't proved and the check goes on.
- `rescue Interrupt` doesn't catch it, since `Walk::Stopped` isn't an Interrupt. After the stop every question to an
  unknown value, every wait and every 1,000th call raises it again, as for a walk that another thread ended.
- Code that rescues `Exception` and loops again without a call can still run for ever. So if the walk hasn't ended
  5 s after the stop, the check ends at once with "No answer", names the code, and says what to change. That is what a
  call with a time limit does on a Ruby without fork (#441). The check ends; only this case loses its other answers.
- Cost: one sleeping thread per exploration (905 in storefront), nothing per walk.

## Decisions

1. **Steady or unsteady.** A walk stopped by the clock depends on how busy the machine is. But a real walk takes at most
   0.17 s, and marking it unsteady would say "No level in this report can be trusted" for the whole app. So the stop is a
   steady one, like "it branches more than 200 times". Its reason names the time.
2. **The search.** A rule, guard or `decide` that loops for **real** values also hangs `pnk check`, in the search
   (`Transition#play`, seen on `main`). That is not a walk, so it is left out here: a new issue.

## What people see

For the issue's rule, the rule is `searched`, not `proved`, and the report says where Pinky stopped following the code
and why. The check takes about 10 s more for each walk that loops: 40 s in all for the issue's rule in a small app, where the
twin that ends takes 0.2 s. With `rescue Exception` the check ends with "No answer" and exit code 2 after 15 s.

## Measured

`compare-apps.sh --runs 1` at `542f6a33` against `main` at `81cbd69e`: RESULT SAME, the same levels and reasons in all
four apps. CPU: chirp 97.6 s to 95.6 s (-2%), tickoff 64.7 s both (+0%), storefront 247.2 s to 231.5 s (-6%), printfarm
4.3 s to 4.5 s (+5%). The machine was loaded (load 38 to 95), so these are noise: the change adds one sleeping thread per
exploration.

## Risks

- The stop can land in the code's `ensure`, and cut it short: a Mutex of the app may stay locked. Only code that ran for
  10 s in one walk meets it, and it used to hang the check.
- Ruby's own `Timeout` has the same limit. Only a child process avoids it (option A).
