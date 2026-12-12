#!/usr/bin/env python3
"""Keeps the examples what json2mbt writes for their samples.

  python3 tools/examples.py check COMMAND   the code, tests and schema of each example
                                            are what COMMAND writes now
  python3 tools/examples.py write COMMAND   write them anew
  python3 tools/examples.py samples         the samples are the examples of the
                                            file they come from, at its commit

COMMAND runs json2mbt, for example
"_build/native/release/build/jhshuai/json2mbt-cli/main/main.exe".
"""

import hashlib
import json
import os
import shlex
import subprocess
import sys
import tempfile
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Each sample of github_issue is the `value` of an example in
# `components.examples` of GitHub's REST API description (for a list, its
# first item), written as json.dumps(value, indent=2) and a newline.
GITHUB = {
    "url": "https://raw.githubusercontent.com/github/rest-api-description/"
    "96e7bb2a6ec9eef6ca66235fe2fd6cc19d438f39/"
    "descriptions/api.github.com/api.github.com.2026-03-10.json",
    "sha256": "fdd295336f4167778a06084bf5063b756a9ef2109354ac687ab1463e45a45236",
}

EXAMPLES = [
    {
        "directory": "examples/github_issue",
        "name": "Issue",
        "code": "issue.mbt",
        "tests": "issue_wbtest.mbt",
        "schema": "issue.schema.json",
        # File, and the example it is.
        "samples": [
            ("samples/issue.json", "issue"),
            ("samples/issue-with-pinned-comment.json", "issue-with-pinned-comment"),
            ("samples/issue-items-0.json", "issue-items"),
            ("samples/issue-with-repo-items-0.json", "issue-with-repo-items"),
        ],
    },
    {
        "directory": "examples/formats",
        "name": "Delivery",
        "code": "delivery.mbt",
        "tests": "delivery_wbtest.mbt",
        "schema": "delivery.schema.json",
        # Written for json2mbt, so not from GitHub's API description.
        "samples": [("samples/deliveries.jsonl", None)],
    },
]


def generate(command, example, directory):
    """Runs json2mbt for the example, writing into `directory`."""
    code = os.path.join(directory, example["code"])
    tests = os.path.join(directory, example["tests"])
    schema = os.path.join(directory, example["schema"])
    # The command runs in the directory of the example, so that the samples
    # keep their short names in the tests; files it names are taken from
    # where this script runs.
    program = [os.path.abspath(part) if os.path.exists(part) else part
               for part in shlex.split(command)]
    result = subprocess.run(
        program
        + ["--name", example["name"], "-o", code, "--test", tests, "--schema", schema]
        + [path for path, _ in example["samples"]],
        cwd=os.path.join(ROOT, example["directory"]),
        capture_output=True, text=True, encoding="utf-8", errors="replace",
    )
    if result.returncode != 0:
        raise SystemExit(f"json2mbt failed for {example['directory']}:\n{result.stderr}")
    return code, tests, schema


def check(command):
    failed = False
    for example in EXAMPLES:
        with tempfile.TemporaryDirectory() as directory:
            for written in generate(command, example, directory):
                name = os.path.basename(written)
                committed = os.path.join(ROOT, example["directory"], name)
                with open(written, "rb") as a, open(committed, "rb") as b:
                    if a.read() != b.read():
                        print(f"{example['directory']}/{name} is not what json2mbt "
                              f"writes now; run tools/examples.py write")
                        failed = True
    if failed:
        sys.exit(1)
    print("every example is what json2mbt writes")


def write(command):
    for example in EXAMPLES:
        generate(command, example, os.path.join(ROOT, example["directory"]))


def samples():
    with urllib.request.urlopen(GITHUB["url"], timeout=300) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != GITHUB["sha256"]:
        raise SystemExit("the API description does not match its SHA-256")
    found = json.loads(data)["components"]["examples"]
    failed = False
    for example in EXAMPLES:
        for path, name in example["samples"]:
            if name is None:
                continue
            value = found[name]["value"]
            if isinstance(value, list):
                value = value[0]
            text = json.dumps(value, indent=2) + "\n"
            with open(os.path.join(ROOT, example["directory"], path), "rb") as f:
                if f.read() != text.encode("utf-8"):
                    print(f"{example['directory']}/{path} is not the example {name}")
                    failed = True
    if failed:
        sys.exit(1)
    print("every sample is the example it says it is")


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "check":
        check(sys.argv[2])
    elif len(sys.argv) == 3 and sys.argv[1] == "write":
        write(sys.argv[2])
    elif len(sys.argv) == 2 and sys.argv[1] == "samples":
        samples()
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
