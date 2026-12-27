import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
project = (ROOT / "ec3730.xcodeproj/project.xcproj").read_text()
project = re.sub(r'("(?:[^"\\]|\\.)*")|,(?=\s*[}\]])', lambda m: m[1] or "", project)
phases = next(target for target in json.loads(project)["targets"] if target["name"] == "ec3730")["build-phases"]
SCRIPTS = {phase["name"]: "\n".join(phase["script"]) for phase in phases if isinstance(phase, dict)}
BINARIES = {
    "SwiftFormat": ".build/release/swiftformat",
    "SwiftLint": ".build/artifacts/swiftlint/SwiftLintBinary/SwiftLintBinary.artifactbundle/macos/swiftlint",
}

# Model the tools' write modes, and reject iOS SDK inheritance in the SwiftPM
# entry point. Execute the actual Xcode phase scripts against these tools.
TOOL = "#!" + sys.executable + '''
import os
from pathlib import Path
import sys

args = sys.argv[1:]
if Path(sys.argv[0]).name == "swift":
    if "SDKROOT" in os.environ:
        sys.exit(91)
    Path(os.environ["SRCROOT"], "swiftpm-used").touch()
    args = args[4:]
if "--fix" in args or ("--lint" not in args and "lint" not in args):
    Path(os.environ["SRCROOT"], "Fixture.swift").write_text("rewritten")
sys.exit(int(os.environ.get("TOOL_EXIT_CODE", "0")))
'''


class BuildToolTests(unittest.TestCase):
    def run_phase(self, name, prepared, exit_code=0):
        with tempfile.TemporaryDirectory(prefix="NetUtils build tools ") as directory:
            root = Path(directory)
            (root / "BuildTools").mkdir()
            fixture = root / "Fixture.swift"
            fixture.write_text("let    value=1\n")
            binary = root / "bin/swift"
            binary.parent.mkdir()
            binary.write_text(TOOL)
            binary.chmod(0o755)
            if prepared:
                cached = root / "BuildTools" / BINARIES[name]
                cached.parent.mkdir(parents=True)
                cached.write_text(TOOL)
                cached.chmod(0o755)
            result = subprocess.run(
                ["/bin/sh", "-c", SCRIPTS[name]], cwd=root,
                env={**os.environ, "SRCROOT": str(root), "SDKROOT": "/iPhoneSimulator.sdk",
                     "PATH": str(root / "bin") + os.pathsep + os.environ["PATH"],
                     "TOOL_EXIT_CODE": str(exit_code)},
                capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, exit_code, result.stderr)
            self.assertEqual(fixture.read_text(), "let    value=1\n", "Builds must not rewrite source")
            self.assertEqual((root / "swiftpm-used").exists(), not prepared)

    def test_unprepared_host_tools_ignore_the_ios_sdk_and_preserve_source(self):
        for name in BINARIES:
            with self.subTest(tool=name):
                self.run_phase(name, prepared=False)

    def test_prepared_tools_preserve_source(self):
        for name in BINARIES:
            with self.subTest(tool=name):
                self.run_phase(name, prepared=True)

    def test_tool_failures_still_fail_the_build(self):
        for name in BINARIES:
            for prepared in (False, True):
                with self.subTest(tool=name, prepared=prepared):
                    self.run_phase(name, prepared=prepared, exit_code=42)


if __name__ == "__main__":
    unittest.main()
