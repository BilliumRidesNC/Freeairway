"""Check complete anonymous release downloads against the exact APK indexes."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys

base = Path("assets/charts")
east = json.loads((base/"nc-east.json").read_text())
east["id"] = "NC-East"
doc = json.loads((base/"regions.json").read_text())
assert sys.argv[1].endswith("/"+doc["tag"])
for entry in [east, *doc["regions"]]:
    path = Path(entry["id"] + ".fapack")
    subprocess.run(["curl", "-fsSL", "--retry", "3", "--max-time", "300",
                    sys.argv[1]+"/"+path.name, "-o", str(path)], check=True)
    assert path.stat().st_size == entry["bytes"]
    with path.open("rb") as src:
        for key, (length, expected) in entry["tiles"].items():
            assert hashlib.sha256(src.read(length)).hexdigest() == expected, (path, key)
        assert not src.read(1)
    print("VERIFIED DOWNLOAD",path,entry["bytes"],flush=True)
    if entry["id"] not in {"coast","NC-East"}:
        path.unlink()
