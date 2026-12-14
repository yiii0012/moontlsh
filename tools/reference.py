"""Check all four TLSH 4.9.3 example_data profiles without vendoring the corpus."""
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

REV = "2cb6a04fa5bec627a3c255aec7fb6c622fa2960a"
CLI = Path("_build/native/release/build/cmd/moontlsh/moontlsh")
if CLI.with_suffix(".exe").is_file():
    CLI = CLI.with_suffix(".exe")


def rows(*args):
    result = subprocess.run([CLI, *args], check=True, stdout=subprocess.PIPE)
    return [json.loads(line) for line in result.stdout.splitlines()]


def compare(name, expected, actual):
    failures = [k for k in actual.keys() | expected.keys()
                if actual.get(k) != expected.get(k)]
    if failures:
        k = sorted(failures)[0]
        raise AssertionError(f"{name}: {len(failures)} mismatches. "
                             f"{k}: expected {expected.get(k)}, got {actual.get(k)}")
    print(name, len(expected), "OK")


def check(archive, root):
    for name in archive.namelist():
        if name.startswith("Testing/example_data/") and not name.endswith("/"):
            (root / Path(name).name).write_bytes(archive.read(name))

    for profile in ("128.1", "128.3", "256.1", "256.3"):
        prefix = "Testing/exp/example_data." + profile + "."
        options = ["--profile", profile.replace(".", ":")]
        if profile != "128.1":
            options.append("--legacy")
        expected = {}
        for line in archive.read(prefix + "len.out_EXP").decode().splitlines():
            digest, path = line.split("\t")
            expected[Path(path).name] = digest
        # The non-standard expected files omit the two small samples.
        paths = {p.name for p in root.iterdir()}
        omitted = paths - expected.keys()
        if omitted != (set() if profile == "128.1" else {"small.txt", "small2.txt"}):
            raise AssertionError(f"unexpected fixture set: {omitted}")
        actual = {Path(p).name: h for p, h in rows("hash", root, *options)}
        compare(profile, expected, {k: v for k, v in actual.items() if k not in omitted})
        for mode in ("len", "xlen"):
            scores = {}
            for line in archive.read(prefix + mode + ".xref.scores_EXP").decode().splitlines():
                a, b, score = line.split("\t")
                scores[tuple(sorted((Path(a).name, Path(b).name)))] = int(score)
            args = ["compare", root, *options[:2]]
            if mode == "xlen":
                args.append("--no-length")
            actual_scores = {}
            for a, b, score in rows(*args):
                key = tuple(sorted((Path(a).name, Path(b).name)))
                if not omitted.intersection(key):
                    actual_scores[key] = score
            compare(profile + "/" + mode, scores, actual_scores)


if __name__ == "__main__":
    repo = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(".reference")
    # Git objects avoid CRLF conversion by Windows checkouts.
    data = subprocess.check_output([
        "git", "-C", repo, "-c", "core.autocrlf=false", "archive", "--format=zip",
        REV, "Testing/example_data", "Testing/exp",
    ])
    with zipfile.ZipFile(io.BytesIO(data)) as z, tempfile.TemporaryDirectory() as tmp:
        check(z, Path(tmp))

