#!/usr/bin/env python3
"""Check all model-derived Core Data and credit fields. Never modify CloudKit."""

import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from cloudkit_schema import CONTRACT_PATH, full_contract, parse_schema as parse_export

def parse_schema(schema):
    return {name: {key: value.type for key, value in record.fields.items()}
            for name, record in parse_export(schema).items()}


def schema_problems(schema, contract):
    records = parse_schema(schema)
    problems = []
    for name, required_fields in contract["recordTypes"].items():
        if name not in records:
            problems.append(f"Missing record type: {name}")
            continue
        for field, expected_type in required_fields.items():
            actual_type = records[name].get(field)
            if actual_type is None:
                problems.append(f"Missing field: {name}.{field} ({expected_type})")
            elif actual_type != expected_type:
                problems.append(f"Wrong type: {name}.{field}: expected {expected_type}, found {actual_type}")
    return problems


def export_production_schema(contract):
    token = os.environ.get("CLOUDKIT_MANAGEMENT_TOKEN")
    if not token:
        raise ValueError("Missing CLOUDKIT_MANAGEMENT_TOKEN; configure the testflight environment secret before publishing")
    with tempfile.TemporaryDirectory(prefix="netutils-schema-") as directory:
        output = Path(directory) / "production.ckdb"
        try:
            subprocess.run(
                ["xcrun", "cktool", "export-schema",
                 "--team-id", contract["teamID"], "--container-id", contract["containerID"],
                 "--environment", "production", "--output-file", str(output)],
                check=True, capture_output=True, timeout=120,
            )
        except (OSError, subprocess.SubprocessError):
            # cktool output/exception strings may include command arguments or secrets.
            raise ValueError("Could not export the production schema; check the CloudKit token, team access, network, and selected Xcode") from None
        return output.read_text()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--schema", type=Path, help="Schema downloaded from CloudKit Console (select Production)")
    source.add_argument("--live", action="store_true", help="Export Production using CLOUDKIT_MANAGEMENT_TOKEN and xcrun cktool")
    args = parser.parse_args()
    try:
        contract = full_contract()
        schema = export_production_schema(contract) if args.live else args.schema.read_text()
        problems = schema_problems(schema, contract)
        if problems:
            for problem in problems:
                print(problem, file=sys.stderr)
            print("Run the schema deployment step before publishing, or deploy the additions in CloudKit Console.", file=sys.stderr)
            return 1
    except (OSError, ValueError) as error:
        print(f"CloudKit schema check failed: {error}", file=sys.stderr)
        return 1
    print(f"All Core Data and credit schema fields verified for {contract['containerID']} ({'Production' if args.live else 'supplied export'}).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
