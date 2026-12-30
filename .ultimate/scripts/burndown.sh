#!/bin/bash
# burndown.sh [--write]: draws v0.1.0's burndown from the issues labelled v0.1.0, one point per UTC day.
# Prints the block. With --write, puts it at the top of issue #6, between its two markers, and changes nothing else there.
# An issue counts from the day it was opened, even when it got the label later, and as closed for whatever reason.
set -euo pipefail

GH="$HOME/.ultimate/bin/gh-as"
REPO=sophiedeziel/pinky
WORK=$(mktemp -d /tmp/pinky-burndown.XXXXXX)

"$GH" maintainer issue list --repo "$REPO" --label v0.1.0 --state all --limit 1000 --json number,createdAt,closedAt > "$WORK/issues.json"
"$GH" maintainer issue view 6 --repo "$REPO" --json body > "$WORK/before.json"

python3 -I - "$WORK" <<'E'
import datetime as d, json, re, sys
work = sys.argv[1]
issues = json.load(open(f"{work}/issues.json"))
if not issues or len(issues) >= 1000:
    sys.exit(f"burndown: {len(issues)} issues, so the list is empty or cut short")
now = d.datetime.now(d.timezone.utc)
day, last = min(d.date.fromisoformat(i["createdAt"][:10]) for i in issues), now.date()
names, total, left = [], [], []
while day <= last:
    end = day.isoformat()
    opened = sum(i["createdAt"][:10] <= end for i in issues)
    closed = sum(bool(i["closedAt"]) and i["closedAt"][:10] <= end for i in issues)
    names.append(f'"{day:%b} {day.day}"'); total.append(opened); left.append(opened - closed)
    day += d.timedelta(days=1)
top = (max(total) // 20 + 1) * 20
block = f"""<!-- burndown:start -->
## v0.1.0 burndown

**{left[-1]} issues open, {total[-1] - left[-1]} of {total[-1]} closed.** Updated {now:%Y-%m-%d %H:%M} UTC.

```mermaid
xychart-beta
  title "v0.1.0: all issues (upper line), open issues (lower line)"
  x-axis [{", ".join(names)}]
  y-axis "Issues" 0 --> {top}
  line [{", ".join(map(str, total))}]
  line [{", ".join(map(str, left))}]
```

The upper line rises when new issues are added. v0.1.0 is done when the lower line reaches zero. [The open issues](https://github.com/sophiedeziel/pinky/issues?q=is%3Aissue+is%3Aopen+label%3Av0.1.0).
<!-- burndown:end -->"""
body = json.load(open(f"{work}/before.json"))["body"]
found = re.findall(r"<!-- burndown:(start|end) -->", body)
if found not in ([], ["start", "end"]):
    sys.exit(f"burndown: #6 has the markers {found}, so nothing was written")
if found:
    body = re.sub(r"<!-- burndown:start -->.*?<!-- burndown:end -->", lambda _: block, body, flags=re.S)
else:
    body = f"{block}\n\n{body}"
open(f"{work}/block.md", "w").write(block + "\n")
open(f"{work}/after.md", "w").write(body)
E

cat "$WORK/block.md"
[ "${1:-}" = --write ] || { echo "Not written. The new text of #6 is in $WORK/after.md"; exit 0; }

# Someone may have edited #6 since it was read.
"$GH" maintainer issue view 6 --repo "$REPO" --json body > "$WORK/now.json"
cmp -s "$WORK/before.json" "$WORK/now.json" || { echo "burndown: #6 changed meanwhile, so nothing was written. Run it again." >&2; exit 1; }
"$GH" maintainer issue edit 6 --repo "$REPO" --body-file "$WORK/after.md"
