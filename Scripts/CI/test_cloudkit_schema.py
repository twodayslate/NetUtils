import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch


SPEC = importlib.util.spec_from_file_location("cloudkit_schema", Path(__file__).with_name("check-cloudkit-schema.py"))
CHECK = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECK)
CONTRACT = json.loads(CHECK.CONTRACT_PATH.read_text())
SCHEMA = """DEFINE SCHEMA
    RECORD TYPE CD_PingItem (CD_error STRING QUERYABLE SEARCHABLE SORTABLE);
    RECORD TYPE NetUtilsCreditWallet (
        "___recordID" REFERENCE,
        balance INT64, revision INT64, accountToken STRING, reservations BYTES,
        GRANT WRITE TO "_creator", GRANT CREATE TO "_icloud"
    );
    RECORD TYPE "NetUtilsCreditEntry" ("payload" BYTES);
"""


class CloudKitSchemaTests(unittest.TestCase):
    def test_exported_production_snapshot_matches_release_contract(self):
        snapshot = CHECK.CONTRACT_PATH.with_name("CloudKitProduction.ckdb").read_text()
        self.assertEqual(CHECK.schema_problems(snapshot, CONTRACT), [])

    def test_valid_schema_allows_unrelated_types_and_indexes(self):
        schema = SCHEMA.replace("balance INT64", "balance INT64 SORTABLE QUERYABLE")
        self.assertEqual(CHECK.schema_problems(schema, CONTRACT), [])

    def test_missing_types_fail(self):
        self.assertEqual(CHECK.schema_problems("DEFINE SCHEMA", CONTRACT), [
            "Missing record type: NetUtilsCreditWallet", "Missing record type: NetUtilsCreditEntry",
        ])

    def test_missing_field_reports_exact_repair(self):
        self.assertEqual(CHECK.schema_problems(SCHEMA.replace("revision INT64,", ""), CONTRACT), [
            "Missing field: NetUtilsCreditWallet.revision (INT64)",
        ])

    def test_wrong_type_and_list_type_fail(self):
        for wrong_type in ["STRING", "DOUBLE", "LIST<INT64>", "ENCRYPTED INT64"]:
            problems = CHECK.schema_problems(SCHEMA.replace("balance INT64", f"balance {wrong_type}"), CONTRACT)
            self.assertEqual(problems, [f"Wrong type: NetUtilsCreditWallet.balance: expected INT64, found {wrong_type}"])

    def test_comments_cannot_satisfy_missing_schema(self):
        for comment in [f"/* {SCHEMA} */", "\n".join("// " + line for line in SCHEMA.splitlines()),
                        "\n".join("-- " + line for line in SCHEMA.splitlines())]:
            self.assertEqual(len(CHECK.schema_problems("DEFINE SCHEMA\n" + comment, CONTRACT)), 2)

    def test_duplicate_definitions_are_rejected(self):
        for schema in [SCHEMA + 'RECORD TYPE NetUtilsCreditEntry (payload BYTES);',
                       SCHEMA.replace("balance INT64", "balance STRING, balance INT64")]:
            with self.assertRaises(ValueError):
                CHECK.schema_problems(schema, CONTRACT)

    def test_non_schema_response_is_rejected(self):
        with self.assertRaises(ValueError):
            CHECK.schema_problems("<html>Sign in</html>", CONTRACT)

    def test_live_check_fails_without_token_before_running_cktool(self):
        with patch.dict(os.environ, {}, clear=True), patch.object(CHECK.subprocess, "run") as run:
            with self.assertRaisesRegex(ValueError, "Missing CLOUDKIT_MANAGEMENT_TOKEN"):
                CHECK.export_production_schema(CONTRACT)
            run.assert_not_called()

    def test_live_check_exports_only_production_for_the_expected_team_and_container(self):
        def export(command, **kwargs):
            self.assertEqual(command[:3], ["xcrun", "cktool", "export-schema"])
            self.assertNotIn("--token", command)
            self.assertNotIn("test-secret", command)
            self.assertEqual(os.environ["CLOUDKIT_MANAGEMENT_TOKEN"], "test-secret")
            for flag, value in [("--environment", "production"), ("--team-id", CONTRACT["teamID"]),
                                ("--container-id", CONTRACT["containerID"])]:
                self.assertEqual(command[command.index(flag) + 1], value)
            self.assertTrue(kwargs["capture_output"])
            Path(command[command.index("--output-file") + 1]).write_text(SCHEMA)

        with patch.dict(os.environ, {"CLOUDKIT_MANAGEMENT_TOKEN": "test-secret"}), \
                patch.object(CHECK.subprocess, "run", side_effect=export):
            self.assertEqual(CHECK.export_production_schema(CONTRACT), SCHEMA)

    def test_failed_export_does_not_print_token_or_raw_tool_output(self):
        failure = subprocess.CalledProcessError(1, ["cktool", "--token", "test-secret"], stderr="test-secret")
        output = io.StringIO()
        with patch.dict(os.environ, {"CLOUDKIT_MANAGEMENT_TOKEN": "test-secret"}), \
                patch.object(CHECK.subprocess, "run", side_effect=failure), \
                patch.object(CHECK.sys, "argv", ["check-cloudkit-schema.py", "--live"]), \
                contextlib.redirect_stderr(output):
            self.assertEqual(CHECK.main(), 1)
        self.assertIn("Could not export", output.getvalue())
        self.assertNotIn("test-secret", output.getvalue())


if __name__ == "__main__":
    unittest.main()
