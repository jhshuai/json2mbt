#!/usr/bin/env python3
"""Builds the playground, a page that runs json2mbt in the browser, and
checks it with Node.

  python3 tools/playground.py build [OUT]
      builds playground/ for JavaScript and puts the page in OUT, by default
      _build/playground: index.html, style.css, playground.js, examples.js
      and json2mbt.js, which is json2mbt compiled to JavaScript;
  python3 tools/playground.py check [OUT]
      runs every example of the page through json2mbt.js in Node: each must
      give code, a test and a schema, and the schema alone the same code.

Serve OUT over HTTP to use the page, such as with
`python3 -m http.server -d _build/playground`.
"""

import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WEB = os.path.join(ROOT, "playground", "web")
BUILT = os.path.join(ROOT, "_build", "js", "release", "build", "jhshuai",
                     "json2mbt-playground", "json2mbt-playground.js")
PAGE = ["index.html", "style.css", "playground.js", "examples.js"]

CHECK = r"""
import { pathToFileURL } from "node:url";
import { join } from "node:path";
const out = process.argv[1];
const { generate } = await import(pathToFileURL(join(out, "json2mbt.js")).href);
const { examples, request } = await import(pathToFileURL(join(out, "examples.js")).href);
let failed = 0;
for (const example of examples) {
  const answer = JSON.parse(generate(request(example)));
  const problems = [];
  if (answer.errors) problems.push(...answer.errors);
  for (const key of ["code", "tests", "schema"]) {
    if (!answer.errors && !answer[key]) problems.push(`no ${key}`);
  }
  if (!answer.errors) {
    const again = JSON.parse(generate(request({ ...example, samples: "", widen: answer.schema })));
    if (again.code !== answer.code) problems.push("the schema alone gives other code");
  }
  const warnings = (answer.warnings || []).length;
  console.log(`${problems.length ? "FAIL" : "ok"}  ${example.title}` +
              (warnings ? ` (${warnings} warnings)` : ""));
  for (const problem of problems) console.log(`      ${problem}`);
  if (problems.length) failed += 1;
}
console.log(`${examples.length - failed} of ${examples.length} examples go through json2mbt`);
process.exit(failed ? 1 : 0);
"""


def build(out):
    result = subprocess.run(["moon", "build", "--target", "js", "--release"], cwd=ROOT)
    if result.returncode != 0:
        sys.exit(result.returncode)
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    for name in PAGE:
        shutil.copy(os.path.join(WEB, name), os.path.join(out, name))
    shutil.copy(BUILT, os.path.join(out, "json2mbt.js"))
    print(f"the playground is in {out}; serve it with python3 -m http.server -d {out}")


def check(out):
    for name in PAGE + ["json2mbt.js"]:
        if not os.path.exists(os.path.join(out, name)):
            sys.exit(f"{os.path.join(out, name)} is missing; run tools/playground.py build first")
    result = subprocess.run(["node", "--input-type=module", "-e", CHECK, os.path.abspath(out)])
    sys.exit(result.returncode)


def main():
    if len(sys.argv) not in (2, 3) or sys.argv[1] not in ("build", "check"):
        sys.exit(__doc__)
    out = sys.argv[2] if len(sys.argv) == 3 else os.path.join(ROOT, "_build", "playground")
    (build if sys.argv[1] == "build" else check)(out)


if __name__ == "__main__":
    main()
