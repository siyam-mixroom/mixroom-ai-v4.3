import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "tool/publish_windows_installer.sh"


class WindowsPublisherTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.installer = self.root / "installer.exe"
        self.installer.write_bytes(b"MZfixture")
        self.policy = self.root / "policy.json"
        self.policy.write_text(json.dumps({
            "ios": {"latestVersion": "7.0.0"},
            "windows": {"latestVersion": "1.2.0"},
        }))
        aws = self.root / "aws"
        aws.write_text('''#!/usr/bin/env python3
import os, pathlib, shutil, sys
args = sys.argv[1:]
with open(os.environ["TEST_CALLS"], "a") as f:
    f.write(" ".join(args) + "\\n")
if args[:2] == ["s3", "cp"]:
    if args[2].startswith("s3://"):
        shutil.copyfile(os.environ["TEST_POLICY"], args[3])
    elif args[3].endswith("version-policy.json"):
        shutil.copyfile(args[2], os.environ["TEST_PUBLISHED_POLICY"])
''')
        aws.chmod(0o755)
        self.env = dict(os.environ, PATH=f"{self.root}:{os.environ['PATH']}",
                        MIXROOM_R2_ACCESS_KEY_ID="test", MIXROOM_R2_SECRET_ACCESS_KEY="test",
                        TEST_CALLS=str(self.root / "calls"), TEST_POLICY=str(self.policy),
                        TEST_PUBLISHED_POLICY=str(self.root / "published.json"))

    def run_publisher(self, version):
        return subprocess.run(["bash", str(SCRIPT), str(self.installer), "--version", version],
                              env=self.env, text=True, capture_output=True)

    def test_publishes_installer_before_preserving_and_updating_policy(self):
        result = self.run_publisher("1.3.0")
        self.assertEqual(result.returncode, 0, result.stderr)
        policy = json.loads((self.root / "published.json").read_text())
        self.assertEqual(policy["ios"]["latestVersion"], "7.0.0")
        self.assertEqual(policy["windows"]["latestVersion"], "1.3.0")
        self.assertEqual(policy["windows"]["minSupportedVersion"], "")
        calls = (self.root / "calls").read_text().splitlines()
        stable = next(i for i, line in enumerate(calls) if "windows/Mixroom-Setup.exe" in line)
        policy_upload = next(i for i, line in enumerate(calls) if "version-policy.json --region" in line and not line.startswith("s3 cp s3://"))
        self.assertLess(stable, policy_upload)

    def test_refuses_version_rollback_before_upload(self):
        result = self.run_publisher("1.1.0")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("windows/Mixroom-Setup.exe", (self.root / "calls").read_text())


if __name__ == "__main__":
    unittest.main()
