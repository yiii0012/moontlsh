"""Check the Mooncakes archive and run its packaged example in isolation."""

from pathlib import Path
import subprocess
import tempfile
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[1]
REQUIRED = {
    "LICENSE",
    "NOTICE",
    "README.md",
    "moon.mod",
    "pkg.generated.mbti",
    "cmd/moontlsh/moon.pkg",
    "examples/demo/moon.pkg",
    "examples/demo/main.mbt",
}


def main():
    files = subprocess.check_output(
        ["git", "ls-files", "-z"], cwd=ROOT
    ).decode("utf-8")
    tracked = set(files.rstrip("\0").split("\0"))

    with tempfile.TemporaryDirectory(prefix="moontlsh-package-") as tmp:
        target = Path(tmp) / "build"
        subprocess.run(
            ["moon", "package", "--target-dir", str(target)], cwd=ROOT, check=True
        )
        archives = sorted((target / "publish").glob("*.zip"))
        if len(archives) != 1:
            raise RuntimeError(f"expected one Mooncakes archive, found {archives}")

        packaged = Path(tmp) / "module"
        with ZipFile(archives[0]) as archive:
            members = [entry.filename for entry in archive.infolist() if not entry.is_dir()]
            names = set(members)
            missing = REQUIRED - names
            extra = names - tracked
            if missing or extra or len(names) != len(members):
                raise RuntimeError(
                    f"unexpected archive contents: missing {sorted(missing)}, "
                    f"untracked {sorted(extra)}, duplicates {len(members) - len(names)}"
                )
            for name in members:
                if archive.read(name) != (ROOT / name).read_bytes():
                    raise RuntimeError(f"packaged file differs from checkout: {name}")
            archive.extractall(packaged)

        result = subprocess.check_output(
            ["moon", "run", "examples/demo", "--target", "wasm-gc"],
            cwd=packaged,
            text=True,
        )
        expected = ["distance 4", "0  edited", "4  original"]
        if result.splitlines()[-3:] != expected:
            raise RuntimeError(f"unexpected packaged example output: {result!r}")
        print(f"{archives[0].name}: archive contents and example passed")


if __name__ == "__main__":
    main()
