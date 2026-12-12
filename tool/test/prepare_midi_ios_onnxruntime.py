"""Stage the pinned ONNX Runtime iOS pods from verified upstream artifacts."""

import argparse
import hashlib
import io
import json
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import zipfile


VERSION = "1.22.0"
COMMIT = "731cb2fe24574eede4e44f325b1e4c05fe440a28"
NUGET = ("https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/"
         f"{VERSION}/microsoft.ml.onnxruntime.{VERSION}.nupkg")
NUGET_SHA = "d571e63a2329baacb713f441e65ad75284de354db6e1ac435fe4bebbb417986a"
SOURCE = f"https://codeload.github.com/microsoft/onnxruntime/tar.gz/{COMMIT}"
SOURCE_SHA = "1a9733ef98a858d3e63d7cb6a0fa0be2b74f8698e945dcf0ccaa1a4a3364f679"
SPECS = {
    "onnxruntime-c": ("3/a/a", "ee8e95986c8ab2ca7901f4a64be620347f2da7da717c9c33d3e22a0dcd26307b"),
    "onnxruntime-objc": ("8/2/b", "cc64eb6b6170588f2e126d2c164ff670d4a2cc4d137c96b67c2330b4e3f6a9f2"),
}


def verified(url: str, path: Path, digest: str) -> Path:
    if not path.exists():
        subprocess.run(
            ["curl", "--fail", "--silent", "--show-error", "--location",
             "--proto", "=https", "--proto-redir", "=https", "--retry", "2",
             "--output", str(path), url],
            check=True,
        )
    with path.open("rb") as file:
        actual = hashlib.file_digest(file, "sha256").hexdigest()
    if actual != digest:
        raise ValueError(f"SHA-256 mismatch for {path.name}")
    return path


def prepare(output: Path, downloads: Path) -> None:
    downloads.mkdir(parents=True, exist_ok=True)
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists():
        raise FileExistsError(f"Use a new output directory: {output}")
    nuget = verified(NUGET, downloads / "ort-1.22.0.nupkg", NUGET_SHA)
    source = verified(SOURCE, downloads / "ort-src-1.22.0.tar.gz", SOURCE_SHA)
    with tempfile.TemporaryDirectory(dir=output.parent) as scratch:
        stage = Path(scratch) / "pods"
        c = stage / "onnxruntime-c"
        objc = stage / "onnxruntime-objc"
        c.mkdir(parents=True)
        objc.mkdir()
        with zipfile.ZipFile(nuget) as package:
            with zipfile.ZipFile(io.BytesIO(package.read(
                "runtimes/ios/native/onnxruntime.xcframework.zip"
            ))) as framework:
                framework.extractall(c)
            headers = c / "Headers"
            headers.mkdir()
            for name in package.namelist():
                if name.startswith("build/native/include/") and name.endswith(".h"):
                    (headers / Path(name).name).write_bytes(package.read(name))
            for notice in ["LICENSE", "ThirdPartyNotices.txt"]:
                (c / notice).write_bytes(package.read(notice))
        root = f"onnxruntime-{COMMIT}"
        with tarfile.open(source) as archive:
            archive.extractall(
                scratch,
                (member for member in archive if
                 member.name.startswith(f"{root}/objectivec/") or
                 member.name == f"{root}/LICENSE"),
                filter="data",
            )
        shutil.move(Path(scratch) / root / "objectivec", objc)
        shutil.move(Path(scratch) / root / "LICENSE", objc)
        for name, (prefix, checksum) in SPECS.items():
            spec = verified(
                f"https://cdn.cocoapods.org/Specs/{prefix}/{name}/{VERSION}/{name}.podspec.json",
                downloads / f"{name}.podspec.json", checksum,
            )
            shutil.copyfile(spec, stage / name / f"{name}.podspec.json")
        info = c / "onnxruntime.xcframework" / "Info.plist"
        if not info.is_file():
            raise ValueError("The pinned archive has no iOS XCFramework")
        stamp = {"version": VERSION, "nugetSha256": NUGET_SHA, "sourceCommit": COMMIT}
        (stage / "provenance.json").write_text(json.dumps(stamp) + "\n")
        stage.rename(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--downloads", required=True, type=Path)
    args = parser.parse_args()
    prepare(args.output.resolve(), args.downloads.resolve())
