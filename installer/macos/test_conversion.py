from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import zipfile


def fixture(kind, release="25.1.4.4951"):
    version = release.encode("ascii") + b"\0"
    events = (bytes([0xC7, len(version)]) + version
              + struct.pack("<BIBI", 0x9F, 4951, 0x9C, 128000)
              + struct.pack("<BHBH", 0x40, 0, 0x68, 3))
    return (struct.pack("<4sIHHH4sI", b"FLhd", 6, kind, 1, 96, b"FLdt", len(events))
            + events)


def check(cli, *args):
    return subprocess.check_output([cli, *args], text=True, encoding="utf-8", errors="replace")


def test(cli, directory):
    directory.mkdir(parents=True)
    project = directory / "project.flp"
    preset = directory / "preset.fst"
    package = directory / "loop.zip"
    project.write_bytes(fixture(0))
    preset.write_bytes(fixture(0x20))
    with zipfile.ZipFile(package, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("nested/project.flp", project.read_bytes())
        archive.writestr("samples/beat.raw", bytes(range(256)))
    for source in (project, preset, package):
        original = source.read_bytes()
        assert "25.1.4.4951" in check(cli, "info", source)
        for flags, suffix, version in [
            ([], "_easy", "20.0.5.681"),
            (["--fl20.8.3"], "_easy2083", "20.8.3.1574"),
            (["--fl24"], "_easy24", "24.2.2.4597"),
            (["--fl21"], "_easy21", "21.2.3.4004"),
            (["--fl10"], "_easy10", "10.0.9"),
        ]:
            check(cli, "convert", *flags, source)
            out = source.with_stem(source.stem + suffix)
            info = check(cli, "info", out)
            assert re.search(r"^version\s+" + re.escape(version) + r"(?:\s|$)", info, re.M), info
            assert "roundtrip  FAILED" not in info
            if source == package:
                with zipfile.ZipFile(out) as archive:
                    assert set(archive.namelist()) == {"nested/project.flp", "samples/beat.raw"}
                    assert archive.read("samples/beat.raw") == bytes(range(256))
                    assert archive.read("nested/project.flp") == project.with_stem("project" + suffix).read_bytes()
            else:
                assert out.read_bytes()[:14] == original[:14]
            assert source.read_bytes() == original
            print(f"{source.suffix} -> {version}: OK")
    adjacent = directory / "adjacent.flp"
    for version in ("20.8.4.2576", "20.9.0.2734", "20.8.3.2304", "20.8.3.1574", "20.7.0.1702"):
        adjacent.write_bytes(fixture(0, version))
        out = adjacent.with_stem("adjacent_easy2083")
        out.unlink(missing_ok=True)
        result = subprocess.run([cli, "convert", "--fl20.8.3", adjacent], capture_output=True)
        expected = version.startswith(("20.8.4.", "20.9."))
        assert (result.returncode == 0) == expected and out.exists() == expected, version
        if expected:
            assert "20.8.3.1574" in check(cli, "info", out)
    for name in ("picker", "drop"):
        shutil.copyfile(project, directory / f"{name}.flp")


if __name__ == "__main__":
    test(Path(sys.argv[1]).resolve(), Path(sys.argv[2]))
