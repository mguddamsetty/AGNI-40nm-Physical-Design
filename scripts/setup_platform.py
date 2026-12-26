"""Install or check the pinned OpenROAD Nangate45 platform in this checkout."""
from pathlib import Path
import argparse
import hashlib
import json
import urllib.request

target = Path(__file__).resolve().parents[1] / "pdk" / "nangate45"
manifest = json.loads((target / "manifest.json").read_text(encoding="utf8"))
origin = ("https://raw.githubusercontent.com/The-OpenROAD-Project/"
          f"OpenROAD-flow-scripts/{manifest['revision']}/flow/platforms/nangate45/")


def validate(data, expected, name):
    if hashlib.sha256(data).hexdigest() != expected:
        raise SystemExit(f"Checksum mismatch for {name}. No existing files were replaced.")


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    action = cli.add_mutually_exclusive_group(required=True)
    action.add_argument("--check", action="store_true", help="Check installed files offline")
    action.add_argument("--from-dir", type=Path, help="Local OpenROAD flow/platforms/nangate45")
    action.add_argument("--fetch", action="store_true", help="Download the pinned OpenROAD platform")
    args = cli.parse_args()
    pending = {}
    for name, digest in manifest["sha256"].items():
        dest = (target / name).resolve()
        if not dest.is_relative_to(target):
            raise SystemExit(f"Invalid destination in platform manifest: {name}")
        if dest.exists():
            validate(dest.read_bytes(), digest, name)
        else:
            if args.check:
                raise SystemExit(f"Missing {name}. Use --fetch or --from-dir to install the platform.")
            if args.from_dir:
                content = (args.from_dir / name).read_bytes()
            else:
                print(f"Fetching {name}", flush=True)
                with urllib.request.urlopen(origin + name, timeout=60) as source:
                    content = source.read()
            validate(content, digest, name)
            pending[dest] = content
    for dest, data in pending.items():
        dest.parent.mkdir(parents=True, exist_ok=True)
        with dest.open("xb") as handle:
            handle.write(data)
    print(f"Verified {len(manifest['sha256'])} platform files at {manifest['revision']}")


if __name__ == "__main__":
    main()
