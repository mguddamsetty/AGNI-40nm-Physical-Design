#!/usr/bin/env python3
"""Summarize PrimeTime full-path reports from flow/40nm/pt.tcl as CSV.

The input directory contains <scenario>/max.rpt and/or <scenario>/min.rpt.
The flow assumes ns. WNS is the lowest reported slack, including a positive
margin. Reported TNS sums the worst negative slack per printed endpoint per
view. It excludes paths outside the report's path limit and is not chip TNS.
"""

import argparse
import csv
from decimal import Decimal
from pathlib import Path
import re
import sys


CHECKS = {"max": "setup", "min": "hold"}
SLACK = re.compile(
    r"slack\s*\((MET|VIOLATED)\)\s+"
    r"([+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?)\s*$", re.I
)


def summarize(report):
    """Reject incomplete paths and mismatched views instead of skipping them."""
    paths = 0
    worst = {}
    active = False
    endpoint = kind = None
    with report.open(encoding="utf-8", errors="strict") as stream:
        for number, raw in enumerate(stream, 1):
            line = raw.strip()
            if line.startswith("Startpoint:"):
                if active:
                    raise ValueError(f"{report}:{number}: previous path has no slack")
                active = True
                endpoint = kind = None
            elif active and line.startswith("Endpoint:"):
                words = line.split()
                endpoint = words[1] if len(words) > 1 else None
            elif active and line.startswith("Path Type:"):
                kind = line.partition(":")[2].strip().lower()
            elif active and line.lower().startswith("slack"):
                match = SLACK.fullmatch(line)
                if not match or not endpoint or kind != report.stem:
                    raise ValueError(f"{report}:{number}: malformed path or wrong delay type")
                verdict, value = match.groups()
                slack = Decimal(value)
                if (slack < 0) != (verdict.upper() == "VIOLATED"):
                    raise ValueError(f"{report}:{number}: check verdict and slack precision")
                worst[endpoint] = min(slack, worst.get(endpoint, slack))
                paths += 1
                active = False
    if active or not paths:
        raise ValueError(f"{report}: incomplete or empty timing report")
    worst_endpoint = min(worst, key=worst.get)
    negative = [v for v in worst.values() if v < 0]
    return (report.parent.name, CHECKS[report.stem], paths, len(worst),
            len(negative), worst[worst_endpoint], sum(negative, Decimal(0)), worst_endpoint)


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("pt", type=Path, help="PrimeTime results directory ($AGNI_RUN/pt)")
    parser.add_argument("--scenario", action="append", help="select a scenario, repeatable")
    parser.add_argument("--check", choices=CHECKS.values(), help="select setup or hold")
    parser.add_argument("-o", "--output", type=Path, help="new CSV file (default stdout)")
    args = parser.parse_args()
    if not args.pt.is_dir():
        parser.error(f"Missing directory: {args.pt}")
    reports = sorted(p for kind, check in CHECKS.items()
                     if args.check in (None, check)
                     for p in args.pt.glob(f"*/{kind}.rpt")
                     if not args.scenario or p.parent.name in args.scenario)
    missing = set(args.scenario or []) - {p.parent.name for p in reports}
    if missing:
        parser.error("No matching reports for " + ", ".join(sorted(missing)))
    if not reports:
        parser.error("No matching max.rpt or min.rpt files")
    try:
        rows = [summarize(p) for p in reports]
        header = ("scenario", "check", "paths", "reported_endpoints",
                  "violating_endpoints", "wns_ns", "reported_tns_ns", "worst_endpoint")
        if args.output:
            with args.output.open("x", encoding="utf-8", newline="") as stream:
                csv.writer(stream).writerows([header, *rows])
        else:
            csv.writer(sys.stdout, lineterminator="\n").writerows([header, *rows])
    except (OSError, ValueError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
