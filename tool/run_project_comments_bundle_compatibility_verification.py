"""Actual older-source bundle readers, isolated from installed app/user data.

Reuses installed Dart dependencies. No released binary, network or native audio.
"""
import argparse
import hashlib
import json
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
from urllib.parse import urljoin


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--flutter", required=True)
    parser.add_argument("--evidence", required=True, type=Path)
    args = parser.parse_args()
    repo = Path(__file__).resolve().parents[1]
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, "CI": "true", "FLUTTER_SUPPRESS_ANALYTICS": "true",
        "DART_SUPPRESS_ANALYTICS": "true"}

    def run(tree, test, name, extra):
        with (evidence / f"{name}.txt").open("w") as output:
            subprocess.run([args.flutter, "test", "--no-pub", "--no-test-assets",
                "--reporter", "expanded", test, *extra], cwd=tree, env=env,
                stdout=output, stderr=subprocess.STDOUT, check=True, timeout=180)

    sources = [("pre_comments", "34d9fd3d"), ("release_source", "6a22d97d71e1afdb01e77c15b1fc64afc97a3de7")]
    results = []
    with tempfile.TemporaryDirectory(prefix="pro11_bundle_contract_") as temporary:
        work = Path(temporary).resolve()
        define = f"--dart-define=PRO11_BUNDLE_COMPAT_ROOT={work}"
        current = "test/project_comments_bundle_compatibility_test.dart"
        run(repo, current, "produce", [define, "--dart-define=PRO11_BUNDLE_COMPAT_STAGE=produce"])
        for name, revision in sources:
            tree = work / f"source_{name}"
            tree.mkdir()
            archive = work / f"{name}.tar"
            with archive.open("wb") as output:
                subprocess.run(["git", "archive", revision, "lib", "pubspec.yaml", "pubspec.lock"],
                    cwd=repo, stdout=output, check=True)
            subprocess.run(["tar", "-xf", str(archive), "-C", str(tree)], check=True)
            config = json.loads((repo / ".dart_tool/package_config.json").read_text())
            for package in config["packages"]:
                package["rootUri"] = (tree.as_uri() + "/" if package["name"] == "mixroom" else
                    urljoin((repo / ".dart_tool").as_uri() + "/", package["rootUri"]))
            (tree / ".dart_tool").mkdir()
            (tree / ".dart_tool/package_config.json").write_text(json.dumps(config))
            shutil.copy(repo / ".dart_tool/package_graph.json", tree / ".dart_tool")
            shutil.copy(repo / ".flutter-plugins-dependencies", tree)
            (tree / "test").mkdir()
            shutil.copy(repo / "test/support/project_comments_legacy_bundle_case.dart",
                tree / "test/legacy_bundle_test.dart")
            manager = tree / "lib/helpers/project_manager.dart"
            before = hashlib.sha256(manager.read_bytes()).hexdigest()
            run(tree, "test/legacy_bundle_test.dart", name,
                [define, f"--dart-define=PRO11_BUNDLE_COMPAT_READER={name}"])
            assert before == hashlib.sha256(manager.read_bytes()).hexdigest()
            results.append({"reader": name, "source": subprocess.check_output(
                ["git", "rev-parse", revision], cwd=repo, text=True).strip(),
                "project_manager_sha256": before, "source_modified": False,
                "source_pubspec_version": next(line for line in (tree / "pubspec.yaml").read_text().splitlines()
                    if line.startswith("version:")), "projects": ["new", "legacy"],
                "root_sidecar_rejected": True, "metadata_import_save_export_passed": True})
        run(repo, current, "current_roundtrip", [define, "--dart-define=PRO11_BUNDLE_COMPAT_STAGE=verify"])
    (evidence / "older-source-results.json").write_text(json.dumps({
        "readers": results, "current_roundtrip_passed": True,
        "dependency_versions": "current installed package configuration",
        "released_binary_execution": False, "network_used": False,
    }, indent=2) + "\n")
    print("Both unchanged older-source readers and current round trips passed.")


if __name__ == "__main__":
    main()
