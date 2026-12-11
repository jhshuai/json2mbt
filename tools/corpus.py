#!/usr/bin/env python3
"""Fetches the JSON test inputs of quicktype at a pinned commit.

The files are listed with their SHA-256 in quicktype-corpus.sha256; a file
that does not match is an error. They are not part of this repository:
quicktype (https://github.com/glideapps/quicktype) is under the Apache License
2.0, and the files come from many sources.

Usage: python3 tools/corpus.py DIR
"""

import hashlib
import os
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

COMMIT = "c39af7d303b025280e2668a1b2d29913093593c9"
PREFIX = "test/inputs/json/"
HERE = os.path.dirname(os.path.abspath(__file__))


def manifest():
    entries = []
    with open(os.path.join(HERE, "quicktype-corpus.sha256"), encoding="utf-8") as f:
        for line in f:
            digest, path = line.rstrip("\n").split("  ", 1)
            entries.append((digest, path))
    return entries


def fetch(entry, target):
    digest, path = entry
    url = f"https://raw.githubusercontent.com/glideapps/quicktype/{COMMIT}/{path}"
    error = None
    for _ in range(4):
        try:
            with urllib.request.urlopen(url, timeout=120) as response:
                data = response.read()
            break
        except OSError as e:
            error = e
    else:
        raise SystemExit(f"cannot fetch {url}: {error}")
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit(f"{path}: SHA-256 does not match the manifest")
    destination = os.path.join(target, path[len(PREFIX):])
    os.makedirs(os.path.dirname(destination), exist_ok=True)
    with open(destination, "wb") as f:
        f.write(data)


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    target = sys.argv[1]
    entries = manifest()
    with ThreadPoolExecutor(8) as pool:
        list(pool.map(lambda entry: fetch(entry, target), entries))
    print(f"fetched {len(entries)} files of quicktype {COMMIT[:12]} into {target}")


if __name__ == "__main__":
    main()
