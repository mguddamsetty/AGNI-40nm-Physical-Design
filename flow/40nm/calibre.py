"""Launch Calibre from private, site-approved SVRF wrappers.

Run: python3 flow/40nm/calibre.py drc lvs dfm
Set AGNI_RUN to the same directory used by ICC2. Point AGNI_DRC_DECK,
AGNI_LVS_DECK and AGNI_DFM_DECK at standalone SVRF wrappers. Configure
each wrapper to read AGNI_LAYOUT and AGNI_TOP from the environment, and
AGNI_CDL for LVS. Use absolute includes and place reports and databases
in the current working directory. The DFM wrapper must be DRC-compatible.
"""

import argparse
import os
from pathlib import Path
import subprocess


def required(name):
    value = os.getenv(name, "").strip()
    if not value:
        raise SystemExit(f"Set {name} before launching Calibre")
    return Path(value).expanduser().resolve()


def checked(path):
    if not path.is_file() or not path.stat().st_size:
        raise SystemExit(f"Missing or empty signoff input: {path}")
    return str(path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checks", nargs="+", choices=["drc", "lvs", "dfm"])
    args = parser.parse_args()
    run = required("AGNI_RUN")
    env = dict(os.environ, AGNI_TOP="agni",
               AGNI_LAYOUT=checked(run / "icc2" / "agni.gds"))
    if "lvs" in args.checks:
        env["AGNI_CDL"] = checked(run / "icc2" / "agni.cdl")
    decks = {kind: checked(required(f"AGNI_{kind.upper()}_DECK"))
             for kind in args.checks}
    for kind, deck in decks.items():
        destination = run / "calibre" / kind
        destination.mkdir(parents=True, exist_ok=False)
        mode = "-lvs" if kind == "lvs" else "-drc"
        log = destination / "calibre.log"
        with log.open("xb") as stream:
            subprocess.run(["calibre", mode, "-hier", deck],
                           cwd=destination, env=env, stdout=stream,
                           stderr=subprocess.STDOUT, check=True)
        print(f"Review the {kind.upper()} results in {destination}. "
              "Process exit status alone does not establish signoff.")


if __name__ == "__main__":
    main()
