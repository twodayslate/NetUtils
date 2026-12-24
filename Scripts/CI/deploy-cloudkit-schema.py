#!/usr/bin/env python3
"""Validate and deploy only the complete, model-derived, additive schema.

Requires asc 7.22.0, a management token, and (when Production needs changes)
an exported Apple Account web session. Never resets Development or deletes fields.
"""

import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from cloudkit_schema import desired_schema, full_contract, parse_schema, preservation_problems, render_schema


def run_asc(arguments, directory, label):
    # Keep credentials out of argv and diagnostics, and the session out of caches/artifacts.
    env = dict(os.environ, ASC_WEB_SESSION_CACHE_BACKEND="file",
               ASC_WEB_SESSION_CACHE_DIR=str(directory / "session"),
               ASC_WEB_NO_AUTO_LOGIN="1", ASC_NO_UPDATE="1", ASC_BYPASS_KEYCHAIN="1")
    try:
        subprocess.run(["asc", *arguments], check=True, capture_output=True, timeout=180, env=env)
    except (OSError, subprocess.SubprocessError):
        raise ValueError(f"{label} failed. Check Apple access, credential expiration, and network connectivity. Tool output was suppressed to protect credentials.") from None


def export_schema(environment, target, directory):
    output = directory / f"{environment}.ckdb"
    run_asc(["cloudkit", "schema", "export", *target, "--environment", environment,
             "--out", str(output), "--overwrite"], directory, f"Export {environment} schema")
    return parse_schema(output.read_text())


def require_preserved(environment, existing, desired):
    problems = preservation_problems(existing, desired)
    if problems:
        raise ValueError(f"{environment} has changes outside the generated plan: " + "; ".join(problems)
                         + ". Review the live export and update the compatibility baseline before retrying.")


def require_exact(environment, actual, expected):
    if actual != expected:
        raise ValueError(f"{environment} changed or differs from the generated plan. Deployment stopped; inspect the live schema before retrying.")


def deploy(directory, apply):
    if not os.environ.get("CLOUDKIT_MANAGEMENT_TOKEN"):
        raise ValueError("Missing CLOUDKIT_MANAGEMENT_TOKEN in the testflight environment")
    contract = full_contract()
    target = ["--team-id", contract["teamID"], "--container", contract["containerID"]]
    desired = desired_schema()
    path = directory / "desired.ckdb"
    path.write_text(render_schema(desired))
    production = export_schema("production", target, directory)
    development = export_schema("development", target, directory)
    require_preserved("Production", production, desired)
    require_preserved("Development", development, desired)
    for name, record in sorted(desired.items()):
        for key in sorted(record.fields):
            existing = production.get(name)
            if existing is None or key not in existing.fields:
                print(f"Production addition: {name}.{key} ({record.fields[key].type})")
    run_asc(["cloudkit", "schema", "validate", *target, "--file", str(path)], directory, "Apple schema validation")
    if not apply:
        print("Schema plan validated; no server changes made.")
        return
    needs_production = production != desired
    if needs_production:
        if not os.environ.get("ASC_WEB_SESSION"):
            raise ValueError("Missing ASC_WEB_SESSION: sign in with asc cloudkit console login, export the session, and save it in the testflight environment")
        run_asc(["web", "auth", "import", "--from-env"], directory, "Import Apple Account session")
        run_asc(["cloudkit", "console", "status"], directory, "Validate CloudKit Console session")

    # Re-export immediately before changing Development; reject concurrent edits.
    require_exact("Production", export_schema("production", target, directory), production)
    require_exact("Development", export_schema("development", target, directory), development)
    if development != desired:
        run_asc(["cloudkit", "schema", "import", *target, "--file", str(path)], directory, "Import additive Development schema")
    require_exact("Development", export_schema("development", target, directory), desired)
    require_exact("Production", export_schema("production", target, directory), production)
    if needs_production:
        # asc also refuses destructive/unknown Apple diff operations and verifies deployment.
        run_asc(["cloudkit", "schema", "deploy", *target, "--confirm", "--fail-on-breaking"], directory, "Deploy Production schema (it may have reached Apple; inspect before retrying)")
    require_exact("Production", export_schema("production", target, directory), desired)
    require_exact("Development", export_schema("development", target, directory), desired)
    print("All Core Data and credit schema verified in Production.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="Import safe additions and promote Development to Production")
    args = parser.parse_args()
    try:
        # Session cookies are removed on success and failure, outside .build and uploaded logs.
        with tempfile.TemporaryDirectory(prefix="netutils-cloudkit-", dir=os.environ.get("RUNNER_TEMP")) as directory:
            os.chmod(directory, 0o700)
            deploy(Path(directory), args.apply)
    except (OSError, ValueError) as error:
        print(f"CloudKit deployment failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
