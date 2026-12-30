---- MODULE Pinky ----
\* Only to read a spec with SANY, which has to find each name. It says nothing of what they mean, so TLC stops at every one.
\* The module that a spec is checked with comes with pnk spec (#180), and takes the place of this file.
EXTENDS TLC
Only_to_read == Assert(FALSE, "This Pinky.tla is only for reading a spec, and TLC was given it. The one to check with comes with pnk spec.")
Blank(text) == Only_to_read
Sum(values) == Only_to_read
Count(set) == Only_to_read
NotCompared(reason, value) == Only_to_read
NotFollowed(where, value) == Only_to_read
====
