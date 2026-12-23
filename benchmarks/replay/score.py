"""Score results.jsonl. Standard library only.

found    the most recent turn that changed the definition is in the answer
correct  share of returned turns that really changed it
"""

import json
import sys
from collections import defaultdict


def score(rows, form):
    found = sum(r["turns"][0] in r[form] for r in rows)
    returned = [(t in r["turns"]) for r in rows for t in r[form]]
    return found, len(rows), sum(returned), len(returned)


def table(rows, form):
    groups = defaultdict(list)
    for r in rows:
        groups[r["kind"]].append(r)
        groups["project " + r["project"]].append(r)
        groups["all"].append(r)
    for g in sorted(groups):
        f, n, c, m = score(groups[g], form)
        print(f"{form:10} {g:18} found {f:4}/{n:<4} {f / n:6.1%}   correct {c:4}/{m:<4} {c / m if m else 0:6.1%}")


if __name__ == "__main__":
    rows = [json.loads(l) for l in open(sys.argv[1])]
    for form in ("bare", "qualified"):
        table(rows, form)
        print()
