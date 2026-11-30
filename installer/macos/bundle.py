import argparse
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tomllib


def build_bundle(target_dir, app, lipo):
    repo = Path(__file__).resolve().parents[2]
    with (repo / "Cargo.toml").open("rb") as manifest:
        version = tomllib.load(manifest)["package"]["version"]
    contents = app / "Contents"
    binaries = contents / "MacOS"
    resources = contents / "Resources"
    binaries.mkdir(parents=True)
    resources.mkdir()
    for binary in ("easyflp", "easyflp-cli"):
        output = binaries / binary
        slices = [target_dir / f"{arch}-apple-darwin" / "release" / binary
                  for arch in ("aarch64", "x86_64")]
        subprocess.run([lipo, "-create", *slices, "-output", output], check=True)
        archs = subprocess.check_output([lipo, "-archs", output], text=True).split()
        if set(archs) != {"arm64", "x86_64"}:
            raise ValueError(f"{binary} has unexpected architectures: {archs}")
        output.chmod(0o755)
    shutil.copyfile(repo / "LICENSE", resources / "LICENSE")
    shutil.copyfile(Path(__file__).with_name("easyFLP.icns"), resources / "easyFLP.icns")
    with (contents / "Info.plist").open("wb") as stream:
        plistlib.dump({
            "CFBundleDevelopmentRegion": "en",
            "CFBundleDisplayName": "easyFLP",
            "CFBundleExecutable": "easyflp",
            "CFBundleIconFile": "easyFLP.icns",
            "CFBundleIdentifier": "io.github.mjkzy.easyflp",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": "easyFLP",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": version,
            "LSApplicationCategoryType": "public.app-category.music",
            "LSMinimumSystemVersion": os.environ["MACOSX_DEPLOYMENT_TARGET"],
            "NSHighResolutionCapable": True,
            "NSHumanReadableCopyright": "Copyright © 2026 mjkzy. MIT License.",
        }, stream)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("target_dir", type=Path)
    parser.add_argument("app", type=Path)
    parser.add_argument("--lipo", default="lipo")
    args = parser.parse_args()
    build_bundle(args.target_dir, args.app, args.lipo)
