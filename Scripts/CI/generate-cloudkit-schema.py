#!/usr/bin/env python3
"""Generate the complete schema from every current app Core Data model and credits."""

import argparse
import json
from pathlib import Path
import sys

from cloudkit_schema import CORE_DATA_PATH, core_data_contract, desired_schema, render_schema


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True, help="Complete .ckdb output (includes the production compatibility baseline)")
    parser.add_argument("--check", action="store_true", help="Check that the bundled model contract is current instead of updating it")
    args = parser.parse_args()
    try:
        content = json.dumps(core_data_contract(), indent=2, sort_keys=True) + "\n"
        schema = render_schema(desired_schema())
        if args.check:
            if not CORE_DATA_PATH.exists() or CORE_DATA_PATH.read_text() != content:
                raise ValueError("Regenerate CloudKitCoreData.json: run this command without --check")
        else:
            CORE_DATA_PATH.write_text(content)
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(schema)
    except (OSError, ValueError) as error:
        print(f"CloudKit schema generation failed: {error}", file=sys.stderr)
        return 1
    print(f"Generated {len(core_data_contract()['models'])} Core Data models plus credits: {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
