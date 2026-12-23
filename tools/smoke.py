"""Exercise the release CLI against synthetic inputs in a temporary directory."""
from codecs import BOM_UTF8
import json
from multiprocessing.connection import Listener
import os
from pathlib import Path
import subprocess
import tempfile
from uuid import uuid4

from reference import CLI


def cli(*args, success=True, error=None):
    p = subprocess.run([CLI, *args], capture_output=True, timeout=20)
    if (p.returncode == 0) != success:
        raise AssertionError((args, p.returncode, p.stderr))
    if not success:
        assert p.returncode == 1 and p.stderr and not p.stdout, (
            args, p.returncode, p.stderr, p.stdout
        )
        if error is not None:
            assert error in p.stderr, (args, p.stderr)
        return
    return [json.loads(line) for line in p.stdout.splitlines()]


def check_special_files(root, regular_file, snapshot, digest):
    # Keep the pipe open with no writer or data to expose a blocking read.
    commands = [
        lambda pipe: ("diff", regular_file, pipe),
        lambda pipe: ("query", pipe, regular_file),
        lambda pipe: ("query-digest", pipe, digest),
        lambda pipe: ("query", snapshot, pipe),
        lambda pipe: ("search", root, pipe),
    ]
    for i, command in enumerate(commands):
        opts = {"success": False, "error": b"expected a regular file"}
        if os.name == "nt":
            pipe = r"\\.\pipe\moontlsh-smoke-" + uuid4().hex
            with Listener(pipe, family="AF_PIPE"):
                cli(*command(pipe), **opts)
        else:
            pipe = root / f"fifo-{i}"
            os.mkfifo(pipe)
            cli(*command(pipe), **opts)
    pipe_type = "Windows named pipe" if os.name == "nt" else "POSIX FIFO"
    print(f"{pipe_type} regression passed ({len(commands)} cases)")


def smoke(root):
    for args in [("--help",), ("-h",), ("compare", "--help"), ("query-digest", "-h")]:
        help_output = subprocess.run([CLI, *args], capture_output=True, check=True, timeout=20)
        assert b"moontlsh COMMAND" in help_output.stdout and not help_output.stderr
    cli("unknown-command", "--help", success=False, error=b"unknown command")

    data = root / "files"
    nested = data / "nested"
    nested.mkdir(parents=True)
    a = data / "original.bin"
    b = nested / "copy with spaces.bin"
    c = nested / "modified.bin"
    invalid = data / "empty"
    payload = bytes((i * 37 + i // 7) % 256 for i in range(140001))
    a.write_bytes(payload)
    b.write_bytes(payload)
    c.write_bytes(payload[:5000] + bytes(range(256)) * 200 + payload[56200:])
    invalid.write_bytes(b"")
    (root / "--help").write_bytes(payload)
    literal = subprocess.run(
        [CLI.resolve(), "hash", "--", "--help"], cwd=root, capture_output=True,
        check=True, timeout=20,
    )
    assert json.loads(literal.stdout)[0] == "--help"
    cli("hash", invalid, success=False)
    cli("score", "TNULL", "TNULL", success=False)
    cli("cluster", data, success=False)
    cli("search", data, a, "--top", "-1", success=False)
    hashes = {Path(p): h for p, h in cli("hash", data)}
    assert set(hashes) == {a, b, c}
    assert hashes[a] == hashes[b] != hashes[c]
    assert cli("diff", a, b) == [0]
    assert cli("score", hashes[a], hashes[c]) == cli("diff", a, c)
    for paths, pair_count in [((data,), 3), ((data, nested), 6)]:
        for opts in [[], ["--profile", "256:3", "--no-length"]]:
            full = cli("compare", *paths, *opts)
            assert len(full) == pair_count
            positive = min(row[2] for row in full if row[2] > 0)
            for limit in (0, positive, 2147483647):
                assert cli("compare", *paths, *opts, "--threshold", str(limit)) == [
                    row for row in full if row[2] <= limit
                ]
    empty = root / "empty-directory"
    empty.mkdir()
    assert cli("compare", empty, "--threshold", "0") == []
    assert cli("compare", data, empty, "--threshold", "0") == []
    assert sorted(map(len, cli("cluster", data, "--threshold", "0"))) == [1, 2]
    for profile in ("128:1", "256:3"):
        opts = ["--profile", profile, "--no-length"]
        snapshot = root / (profile.replace(":", "-") + ".json")
        assert cli("index", data, snapshot, *opts) == [3]
        cli("index", data, snapshot, *opts, success=False)
        hits = cli("query", snapshot, a)
        assert hits == cli("search", data, a, *opts)
        assert len(hits) == 3 and hits[0][0] == hits[1][0] == 0 < hits[2][0]
        assert cli("query", snapshot, a, "--top", "1") == hits[:1]
        assert cli("query", snapshot, a, "--threshold", "0") == hits[:2]
        digest = cli("hash", a, "--profile", profile)[0][1]
        assert cli("query-digest", snapshot, digest) == hits
        assert cli("query-digest", snapshot, digest[2:].lower(), "--threshold", "0") == hits[:2]
        assert cli("query-digest", snapshot, digest, "--top", "1") == hits[:1]
        cli("query-digest", snapshot, "TNULL", success=False, error=b"invalid TLSH digest")
        if profile == "128:1":
            check_special_files(root, a, snapshot, digest)
            snapshot.write_bytes(BOM_UTF8 + snapshot.read_bytes())
            assert cli("query", snapshot, a) == hits
            assert cli("query-digest", snapshot, digest) == hits
            snapshot.write_bytes(BOM_UTF8 + snapshot.read_bytes())
            cli("query-digest", snapshot, digest, success=False, error=b"invalid or unsupported VP-tree snapshot")
        else:
            cli("query-digest", snapshot, hashes[a], success=False, error=b"incompatible TLSH profiles")
        snapshot.write_text("{", encoding="utf-8")
        cli("query", snapshot, a, success=False)
    print("CLI smoke tests OK")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        smoke(Path(tmp))
