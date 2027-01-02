# #498: why 10 of the apps' specs run past pnk spec's 600 s

**Pick: do two things. First, count the values that an action takes inside its own body (the `any_…` of each
`NotFollowed`, and an id such as `blocker_id`) in the export's "calls to try", so the export's limit of 4,096 cuts them.
Second, when TLC runs out of time, pnk spec keeps what TLC said and names the step it reached, the states it found, the action
that made the most moves, and the bound to lower, in a `Next:` line.** Keep 5 steps, 1 worker and coverage as they are.

The measurements say:
- The time doesn't go into `Init`. Every spec starts from 1 state.
- It goes into the 5th step. All 10 specs get to depth 5. 9 of them have found all their states before the limit, but they
  still have thousands of states whose moves TLC hasn't tried.
- In chirp, one action makes most of the moves: `Blocks_Block`, and `Blocks_Unblock` beside it (78 to 100% of the moves that
  TLC counted; in Blocks, its own Block and Unblock). The export says "1,680 calls to try" for `Accounts.cfg`. But `Blocks_Block` alone tries up to 19,683 calls
  from one state: 3 sessions × 3 blockers × 3 blockees × 3⁶ values for the six `NotFollowed` fields of `app/accounts.rb:24`.
  The export never counts these six fields, so its limit of 4,096 (`Export::Config::MOST`) never cuts them.
- This machine gave TLC 28 to 38% of a processor (load 33 to 46 on 10 cores). So 600 s of wall time was only 170 to 228 s of
  processor time.

## Measured

I ran the four apps' exports from the #472 branch. TLC ran as pnk spec runs it (`-workers 1 -seed 0 -fp 0 -coverage 1`, the
same jar and `Pinky.tla`), on copies, with the real Java 21. I read TLC's progress lines (message 2200) and its last coverage
(2201/2221). "Processor" is the user time that `time -p` gave. "To finish" is an estimate. It takes the processor time
of the 4 step run, and adds the time for the 5th step at the rate that TLC went at before the limit. That only holds if each state
of the 5th step costs about the same.

| Spec | Calls per state (.cfg) | States in 600 s (depth 5) | Still to try | States within 4 steps | Processor in 600 s | 4 steps: wall / processor | To finish 5 steps, processor | Most moves from |
|---|---|---|---|---|---|---|---|---|
| chirp Accounts | 1,680 | 643,332, still growing | 625,133 | more than 106,921: no end in 600 s | 171 s | out of time / 221 s | hours | Blocks_Block, Blocks_Unblock 94% |
| chirp Blocks | 306 | 188,193 | 186,573 | 385 | 172 s | 104 s / 40 s | about 20,000 s | its own Block and Unblock 99% |
| chirp Bookmarks | 795 + 81 changes | 35,481 | 22,169 | 3,281 | 170 s | 58 s / 21 s | about 500 s | Blocks_Block, Blocks_Unblock 78% |
| chirp Follows | 672 | 13,017 | 2,806 | 625 | 170 s | 21 s / 8 s | about 220 s | Blocks_Block, Blocks_Unblock 99% |
| chirp Likes | 795 + 81 changes | 35,481 | 22,026 | 3,281 | 170 s | 56 s / 20 s | about 490 s | Blocks_Block, Blocks_Unblock 78% |
| chirp Posts | 6,789 | 46,713 | 28,925 | 1,553 | 228 s | 42 s / 18 s | about 600 s | Blocks_Block, Blocks_Unblock 92% |
| chirp Reposts | 957 | 16,761 | 5,836 | 785 | 228 s | 21 s / 12 s | about 350 s | Blocks_Block, Blocks_Unblock 100% |
| tickoff Sections | 2,319 + 81 changes | 97,695 | 35,650 | 30,303 | 227 s | 315 s / 137 s | about 330 s | Neighbours_change 92% |
| tickoff Tasks | 14,250 | 59,849 | 32,909 | 5,443 | 228 s | 106 s / 50 s | about 500 s | SetPriority, AddTask, RenameTask: no one action |
| printfarm Printers | 19,022 | 16,809 | 7,947 | 7,649 | 227 s | 431 s / 170 s | about 600 s | its operations, each alike: 19,022 calls, most refused |

Checks beside it:
- **With one value for each block-list field** (`BlockList_handle`, `_blocking` and `_blocked_by` set to `{"a"}` in the
  .cfg), 6 of the 7 chirp specs finish 5 steps under the same load: Blocks in 3 s (1,825 states), Follows in 4 s, Reposts in
  22 s, Likes in 48 s, Bookmarks in 53 s, and Posts in 121 s (30,593 states). Accounts still runs out. It has 891,721 states at
  depth 5, with 133,385 still to try.
- **Pinky's added checks.** I counted the moves per second of processor time. Taking coverage out (`-coverage 1`) makes TLC
  1.3 to 1.5 times as fast. Taking out the invariants as well makes it 2 to 3 times as fast. As plain TLC, only Follows
  (385 s), Reposts (384 s) and Sections (405 s) finish within 600 s. The invariants are the spec's own rules, and coverage is
  how pnk spec tells which actions never ran. So neither is waste.
- **Workers.** With `-workers 4`, TLC got the same processor time (96 to 148 s in 300 s) and went at the same rate. On a busy
  machine, more workers give nothing. I didn't measure an idle machine.
- **Memory.** It isn't the limit. The most states were 1.47 million (plain Accounts), which is about 12 MB of fingerprints. So
  `-fpmem` wouldn't help.
- **The two others in the #472 run.** storefront's Inventory gave exit 2 with TLC's code 150 there. On the same export, with
  this branch's main, it gives exit 0 in 15 s with 961 states, so I couldn't reproduce it. Sales gives exit 1 because some
  actions never ran. That is a verdict, not a time problem.

## Where the time goes

1. **The last step.** TLC plays every move from each state of the 5th step, checks the rules on what it finds, and keeps none
   of it (`CONSTRAINT Within_steps`). Within 4 steps, all but Accounts finish, in 21 to 431 s of wall time. The 5th step has
   1.2 to 490 times as many states as the first 4 steps together (Printers: 7,649, then 9,160 more; Blocks: 385, then 187,808 more). Printers is the other way round: its 19,022 calls per state already make 4 steps take 170 s of processor time.
2. **Values that the export doesn't count.** `Export::Actions` counts only the values in front of an action in `Operations`
   and `Environment` (`Branch#takes`). The `\E` inside the action isn't counted. That covers the `any_…` of each `NotFollowed`,
   and values that a flow leaves open, such as `\E person_id \in AnyId_given`. So the "calls to try" line and the limit of
   4,096 see only part of it. In chirp, these values make nearly all the moves. They also make most of the states, because each
   value makes its own block list.
3. **The machine.** The limit is in wall time, and TLC got only a third of a processor. On an idle machine, the estimates say
   that Follows, Reposts and Sections would finish within 600 s, and that Bookmarks, Likes, Tasks, Posts and Printers would come
   close (490 to 600 s of processor). Blocks and Accounts would not.

## Options

| | What it does | Cost | What it would miss |
|---|---|---|---|
| **A. Count the values inside an action** | The export counts each `\E` that an action takes inside its body, in "calls to try" and in `trim`. So the limit of 4,096 leaves values out, and the .cfg names them, as it already does for other values. | Small to medium: `Export::Actions`, `Config#calls_of`, tests on export output. The .cfg of the apps changes, so `check-pr.sh` shows new exports. | The values that are left out. The .cfg names each one, as it does today. With a `NotFollowed`, a person has to write what the code does anyway. |
| **B. Say where TLC was when it ran out** | On a stop, keep TLC's output. `Command` now drops it with `TookTooLong`. Read the last progress and coverage lines, then say: "TLC reached step 5 of 5, with 35,481 states and 22,169 still to try. Blocks_Block made 78% of the moves." End with "Next: give fewer values to Accounts_BlockList_handle in spec/Likes.cfg, or write Within_steps == TLCGet("level") <= 4 in spec/Likes.tla." | Small to medium: `Command`, `TLC#check`, `Messages`, and tests with recorded output. | Nothing. It checks the same, and only says more. |
| C. 4 steps by default | `bounds.steps` goes from 5 to 4 for specs. | One line, and a new export for each app. | Every run that needs 5 steps. printfarm's pinky.yml relies on 5 steps for `unknown_recovers`. |
| D. More workers | `-workers N`. On a broken rule, it runs again with 1 worker to get the shortest run. | Small. | Nothing, but it gained nothing here (same processor time, same rate). |
| E. No coverage | Saves 1.3 to 1.5 times. | Small. | Which actions never ran, the check of RFC 0016. |
| F. Processor time as the limit | The 600 s counts TLC's processor time, not wall time. | Small: `Command` reads the child's usage. | Nothing, but a busy machine then waits longer in wall time. |

## Decisions

1. What pnk spec does first:
   a. A and B together. **(pick)** A removes the cause in chirp, and B covers what is left (Accounts, Tasks, Printers, and any
      app's next spec). Together, they meet "Resolved when" in #498.
   b. B alone. It meets the issue's minimum, but chirp's 7 specs still run out until a person changes each .cfg.
   c. C. It gets 9 of the 10 specs through, but it misses every 5-step run.
2. Whether the limit counts wall time or processor time:
   a. Wall time, as now, and B says how much processor time TLC got. **(pick)** Then a person on a busy machine sees the reason.
   b. Processor time (F).
3. The guide: a section "Choosing bounds that finish" that comes with B. The 5th step had 1.2 to 490 times the states of the first 4 here. The
   `any_…` values multiply the moves of their action. Lower the values first and the steps last. **(pick: yes)**

## Not measured

- Whether A alone makes Accounts finish. With one value for each block-list field, Accounts still ran out (891,721 states).
  Its own `SignUp` and its fields would need a smaller set, or 4 steps.
- An idle machine. Every number here is from a machine at load 33 to 46.
