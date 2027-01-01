# Example apps

These small apps are written for Pinky, and guard it. Before each pull request merges, the maintainer's check
(`.ultimate/scripts/check-pr.sh`) runs each app's `pnk check` twice: with the libraries of `main`, then with those of the
pull request. It then compares the two contracts with `pnk diff` (RFC 0009). A change that is breaking or weaker fails the
pull request, unless an accepted RFC lists it.

| App | What it has |
|---|---|
| `getting-started/` | The app of [the getting-started guide](../docs/tutorials/getting-started.md), at its end: passes with rides, and to-do lists with a limit. |
| `concert-tickets/` | Shows that sell seats, and vouchers that pay for them. A flow pays and sells as one transaction. Its tests have 12 threads that race for the last seats of one show. |

**Each app loads Pinky's libraries by path,** from this repository: see its `Gemfile`. The check makes sure that each run
loaded the libraries of the pull request, and not others.

**An app runs as it is on `main`.** A pull request that changes a library can't also change an existing app here, so
it can't hide its own weakening. Change an app in a pull request of its own. A pull request may add a new app: the check
runs it once, with the pull request's libraries.

**An RFC lists a change** by quoting its line as `pnk diff` prints it, without the kind, under Contract changes or Rule
changes. For example: `Lists: search: steps: went from 5 to 4`. The RFC must be accepted, and on `main`, before the
pull request's check.

**A fix that lowers a level that was wrong** (RFC 0018) needs no RFC. Its pull request names each weaker line in
`examples/WEAKER`, one per line: the example, the bug issue it fixes, then the line as `pnk diff` prints it, without
the kind:

```text
getting-started #123 Lists: the invariant "a list never has more tasks than its limit" was proved, and is now ...
```

- The check accepts a line only when the issue exists and has the label `bug`. It accepts a weakening only, never a
  breaking change.
- Only the lines that the pull request adds count. A line that is already on `main` accepts nothing, so the file may stay.
- A line that matches no weakening fails the check, as does a line whose issue isn't a bug.
- The check prints the accepted lines just above its RESULT line. Whoever merges reads them, and the tests that show
  why each old level was wrong.

**Run one yourself:** in its folder, `bundle install`, then `bundle exec pnk check`, then `bundle exec rake test`. Don't
commit what these write (`Gemfile.lock`, `contracts/`, `sig/pinky/`): each check makes them again.
