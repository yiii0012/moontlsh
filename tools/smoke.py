"""Exercise the release CLI against synthetic inputs in a temporary directory."""
import json
from pathlib import Path
import subprocess
import tempfile

from reference import CLI


def cli(*args, success=True):
    p = subprocess.run([CLI, *args], capture_output=True)
    if (p.returncode == 0) != success:
        raise AssertionError((args, p.returncode, p.stderr))
    if not success:
        assert p.stderr and not p.stdout, (args, p.stderr, p.stdout)
        return
    return [json.loads(line) for line in p.stdout.splitlines()]


def smoke(root):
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
    cli("hash", invalid, success=False)
    cli("score", "TNULL", "TNULL", success=False)
    cli("cluster", data, success=False)
    cli("search", data, a, "--top", "-1", success=False)
    hashes = {Path(p): h for p, h in cli("hash", data)}
    assert set(hashes) == {a, b, c}
    assert hashes[a] == hashes[b] != hashes[c]
    assert cli("diff", a, b) == [0]
    assert cli("score", hashes[a], hashes[c]) == cli("diff", a, c)
    assert len(cli("compare", data)) == 3
    assert len(cli("compare", data, nested)) == 6
    assert len(cli("compare", data, "--threshold", "0")) == 1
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
        snapshot.write_text("{", encoding="utf-8")
        cli("query", snapshot, a, success=False)
    print("CLI smoke tests OK")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        smoke(Path(tmp))
