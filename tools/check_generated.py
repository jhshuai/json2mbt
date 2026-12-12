#!/usr/bin/env python3
"""Runs json2mbt on many samples and checks the code it writes.

Every JSON file given (directories are searched) is one root. For each file
that json2mbt accepts, the code and the round-trip test go into a package of
a scratch module, and then:

  - `moon fmt` must not change them,
  - `moon check --deny-warn` must pass,
  - `moon test` must pass: every sample decodes and encodes back unchanged,
  - the schema of each root, widened alone, gives the same code and schema;
    and for roots with more than one sample, the schema of the first half,
    widened with the rest, gives code that every sample goes through,
  - with --schemas, every sample is valid against the JSON Schema json2mbt
    writes, as the `jsonschema` package of Python checks it, and the schema
    is valid against its metaschema.

A file that json2mbt rejects is listed with the reason; that is not a failure.
Anything else is: json2mbt crashing, or code that fails one of the checks.

Files named in CORPUS_OPTIONS below are checked once more with the options
given there, such as `--tag` for the events of GitHub's API.

--synthetic adds samples made for the edges of the generated code: keys,
struct names, enum names and types just below and above the 80 columns where
`moon fmt` breaks lines, keys that are keywords or hold characters that end a
line of MoonBit source, places with every kind of value, maps, objects told
apart by a key, roots that are not objects, files of JSON Lines, strings in a
format, the options, and a sample longer than one definition of MoonBit may
be.

Usage: python3 tools/check_generated.py --cli "COMMAND" --target TARGET
           [--synthetic] [--schemas] [--work DIR] [PATH...]

COMMAND runs json2mbt, for example
"_build/native/release/build/jhshuai/json2mbt-cli/main/main.exe" or
"moonrun _build/wasm-gc/release/build/jhshuai/json2mbt-cli/main/main.wasm --".
"""

import argparse
import json
import os
import shlex
import shutil
import subprocess
import sys


# Options of json2mbt for synthetic cases, by the name of the case.
SYNTHETIC_OPTIONS = {}

# Names of the roots of synthetic cases other than Sample.
SYNTHETIC_NAMES = {}

# Files of the corpus that are also checked with options, by file name: the
# events of GitHub's API, told apart by their "type".
CORPUS_OPTIONS = {
    "github-events.json": ["--tag", "/*/type"],
}


def synthetic_samples(directory):
    """Writes samples whose generated lines cross 80 columns."""
    os.makedirs(directory, exist_ok=True)
    cases = {}
    lengths = range(1, 91)
    cases["keys_scalars"] = [
        {("k" * n): kind for n in lengths}
        for kind in ("x", 1)
    ]
    cases["keys_nullable_optional"] = [
        {**{("n" * n): None for n in lengths}, **{("o" * n): 1.5 for n in lengths}},
        {("n" * n): 3000000000 for n in lengths},
    ]
    cases["keys_deep_types"] = [
        {("d" * n): [[[{"a": n}, None]]] for n in lengths},
    ]
    cases["struct_names"] = [
        {("x" * n): {f"f{n}": n} for n in range(5, 70)},
    ]
    cases["struct_names_in_arrays"] = [
        {("y" * n + "s"): [[{f"g{n}": [n, None]}]] for n in range(5, 70)},
    ]
    cases["unicode_keys"] = [
        {("é" * n): n for n in range(1, 60)},
    ]
    cases["escaped_keys"] = [
        {("\"\\\n" * n): n for n in range(1, 30)},
    ]
    # Keywords of MoonBit, words it reserves, and U+2028 and U+2029, which
    # JSON allows in strings but which end a line of MoonBit source.
    separators = "\u2028\u2029"
    cases["reserved_and_separators"] = [
        {
            **{word: 1 for word in ("finally", "atomic", "asm", "enumview", "test",
                                    "method", "self", "Self", "extra", "_")},
            "key" + separators: "value" + separators,
            separators: {"a" + separators: [separators]},
        },
    ]
    # Places with more than one kind of value, which become enums: their
    # names, the types in their variants and the arms of their matches cross
    # 80 columns.
    # Enums of the same variants are one enum, so each key gets variants of
    # its own: an object with a key of its own, or arrays of another depth.
    cases["unions_names"] = [
        {("u" * n): {f"f{n}": n} for n in lengths},
        {("u" * n): "x" for n in lengths},
    ]

    def nested(depth):
        value = {"a": 1}
        for _ in range(depth):
            value = [value]
        return value
    cases["unions_deep"] = [
        {("v" * n): nested(n % 9 + 1) for n in range(60, 90)},
        {("v" * n): 2.5 for n in range(60, 90)},
        {("v" * n): None for n in range(60, 90)},
    ]
    cases["unions_objects"] = [
        {("w" * n): {f"b{n}": True} for n in range(5, 70)},
        {("w" * n): [n] for n in range(5, 70)},
        {("w" * n): False for n in range(5, 70)},
    ]
    cases["unions_every_kind"] = [
        {"all": [True, 1, "s", [1, None], {"a": 1}, None],
         "numbers": [3000000000, "x", 123456789012345678901234567890],
         "fractions": [0.5, "y", [0.10000000000000000001]]},
    ]
    # Objects whose keys all start with a digit, which become maps: of long
    # names, inside each other and inside enums.
    cases["maps_names"] = [
        {("m" * n): {str(k): {f"f{n}": k} for k in range(2)} for n in lengths},
    ]
    cases["maps_nested"] = [
        {"m": {"1": {"2": [{"3": 1.5}, None]}, "4": {}}, "n": {"2024-01-01": [1]}},
        {"m": {"5": {"6": []}}, "n": {"2024-01-02": [3000000000]}},
    ]
    cases["maps_in_unions"] = [
        {("q" * n): {"1": {f"g{n}": n}} for n in range(5, 80)},
        {("q" * n): [n] for n in range(5, 80)},
    ]
    # Objects told apart by a key: strings of every length and of characters
    # that need escapes, keys whose `match` crosses 80 columns, and tagged
    # enums inside each other, inside an enum by kind and at the root.
    strings = ["k" * n for n in range(1, 91, 3)] + [
        "a b", 'with "quotes"', "é" * 30, "line\u2028end", "Some", "None",
        "other", "Other", "true", "", "1st", "sample", "sample_item", "kind",
    ]
    cases["tagged_strings"] = [
        [{"kind": s, f"f{i}": i} for i, s in enumerate(strings)],
    ]
    SYNTHETIC_OPTIONS["tagged_strings"] = ["--tag", "/*/kind"]
    long_keys = range(40, 91)
    cases["tagged_keys"] = [
        {("p" * n): [{("t" * n): "a", "x": n}, {("t" * n): "b", "y": [n]}]
         for n in long_keys},
    ]
    SYNTHETIC_OPTIONS["tagged_keys"] = [
        option for n in long_keys
        for option in ("--tag", f"/{'p' * n}/*/{'t' * n}")
    ]
    cases["tagged_nested"] = [
        {"type": "outer", "inner": {"k": "x", "a": 1}, "u": {"t": "one"}},
        {"type": "outer", "inner": {"k": "y", "b": [2]}, "u": [1]},
        {"type": "other_outer", "c": None},
    ]
    SYNTHETIC_OPTIONS["tagged_nested"] = [
        "--tag", "/type", "--tag", "/inner/k", "--tag", "/u/t",
    ]
    # Strings in a format: at keys that cross 80 columns, and in arrays, maps,
    # enums and nullable places; the same with --no-formats; and a root that
    # takes the name of the type of a format.
    times = [
        "2024-05-01T12:30:00Z", "2024-02-29t23:59:60.123456789123z", "0000-01-01T00:00:00+23:59",
        "9999-12-31T23:59:59.5-00:30",
    ]
    dates = ["2024-05-01", "2000-02-29", "0000-01-01", "9999-12-31"]
    uuids = ["123e4567-e89b-12d3-a456-426614174000", "FFFFFFFF-0000-ABCD-ef01-23456789abcd"]
    cases["formats"] = [
        {
            **{("t" * n): times[n % 4] for n in lengths},
            **{("d" * n): dates[n % 4] for n in lengths},
            **{("u" * n): uuids[n % 2] for n in lengths},
            "times": times, "dates": [[d] for d in dates], "byId": {"1": uuids[0], "2": uuids[1]},
            "late": None, "either": 1, "mixed": dates[0], "maybe": dates[1],
        },
        {
            **{("t" * n): times[(n + 1) % 4] for n in lengths},
            **{("d" * n): dates[(n + 1) % 4] for n in lengths},
            **{("u" * n): uuids[(n + 1) % 2] for n in lengths},
            "times": [], "dates": [], "byId": {}, "late": times[0], "either": times[1],
            "mixed": times[2],
        },
    ]
    SYNTHETIC_OPTIONS["formats_plain"] = ["--no-formats"]
    cases["formats_plain"] = cases["formats"]
    cases["formats_renamed"] = [
        {"at": times[0], "date": {"on": dates[0], "id": uuids[0]}},
        {"at": times[1], "date": {"on": dates[1], "id": uuids[1]}},
    ]
    SYNTHETIC_NAMES["formats_renamed"] = "DateTime"
    paths = []
    for name, samples in cases.items():
        for i, sample in enumerate(samples):
            path = os.path.join(directory, f"{name}.{i}.json")
            with open(path, "w", encoding="utf-8", newline="\n") as f:
                json.dump(sample, f, ensure_ascii=False)
            paths.append(path)
    # The same samples once more with the other options.
    for options in ("reject", "int64"):
        for name in ("keys_nullable_optional", "struct_names", "tagged_keys"):
            path = os.path.join(directory, f"{name}.{options}.json")
            shutil.copy(os.path.join(directory, f"{name}.0.json"), path)
            paths.append(path)
    # Roots that are enums, or a tuple struct around one.
    for name, values in {
        "root_union": [1, "x", [True]],
        "root_union_nullable": [{"a": 1}, None, 2],
        "root_map": [{"1": {"a": 1}, "2": {"a": 2, "b": None}}, {"3": {"a": 3}}],
    }.items():
        for i, value in enumerate(values):
            path = os.path.join(directory, f"{name}.{i}.json")
            with open(path, "w", encoding="utf-8", newline="\n") as f:
                json.dump(value, f)
            paths.append(path)
    # Roots that are not objects.
    for name, value in {
        "root_array": [[{"a": 1}], [{"a": None}]],
        "root_scalar": 1.25,
        "root_long_tuple": [[[[{"some_rather_long_key_name_for_a_type": 1}]]]],
        # More lines than one definition of the test file may hold.
        "root_long_sample": [{"n": i, "s": "x" * (i % 7)} for i in range(5000)],
    }.items():
        path = os.path.join(directory, f"{name}.json")
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            json.dump(value, f)
        paths.append(path)
    # Files of JSON Lines, each line a sample: with a byte order mark, CRLF
    # and LF line ends and blank lines, events told apart by "type", and a
    # value of another kind on each line.
    events = []
    for i in range(300):
        kind = "abcde"[i % 5]
        event = {"type": kind, "id": i * 7919 % 100003, "at": f"2026-12-{i % 28 + 1:02}"}
        if kind == "a":
            event["text"] = "é" * (i % 40) + 'with "quotes"' * (i % 3)
        elif kind == "b":
            event["items"] = [{"n": j, "v": None if j % 2 else j / 4} for j in range(i % 6)]
        elif kind == "c":
            event["big"] = 2 ** 53 + i
        elif kind == "d" and i % 2:
            event["optional"] = {"k": "v" * i}
        events.append(event)
    lines = {
        "lines_events": [json.dumps(e, ensure_ascii=False) for e in events],
        "lines_kinds": [json.dumps(v) for v in (1, "x", [True], {"a": 1}, None, 2.5)],
    }
    SYNTHETIC_OPTIONS["lines_events"] = ["--tag", "/type"]
    for name, rows in lines.items():
        path = os.path.join(directory, f"{name}.jsonl")
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write("\ufeff")
            for i, row in enumerate(rows):
                f.write(row + ("\r\n" if i % 2 else "\n"))
                if i % 7 == 3:
                    f.write(" \t\n")
        paths.append(path)
    return paths


def groups_of(paths):
    """The roots to generate: each file on its own, except that synthetic
    files `name.0.json`, `name.1.json` are samples of one root."""
    groups = {}
    for path in paths:
        base = os.path.basename(path)
        parts = base.split(".")
        if len(parts) == 3 and parts[1].isdigit():
            key = os.path.join(os.path.dirname(path), parts[0])
        else:
            key = path
        groups.setdefault(key, []).append(path)
    return sorted(groups.items())


def sample_values(path):
    """The JSON values of a sample file: one, or one per line that is not
    blank for JSON Lines, as json2mbt reads them."""
    with open(path, encoding="utf-8-sig") as f:
        text = f.read()
    if path.lower().endswith((".jsonl", ".ndjson")):
        return [(f"{path}:{n}", json.loads(line))
                for n, line in enumerate(text.split("\n"), 1) if line.strip(" \t\r")]
    return [(path, json.loads(text))]


def check_schemas(cases):
    """Every sample must be valid against the schema of its root. jsonschema
    4 checks draft 2020-12; jsonschema 3 knows draft 7 at most, whose rules
    for the keywords json2mbt uses are the same."""
    import jsonschema
    validator = getattr(jsonschema, "Draft202012Validator", None) or jsonschema.Draft7Validator
    print(f"schemas checked with {validator.__name__} of jsonschema {jsonschema.__version__}")
    failures = []
    for label, path, paths in cases:
        with open(path, encoding="utf-8") as f:
            schema = json.load(f)
        try:
            validator.check_schema(schema)
        except jsonschema.SchemaError as error:
            failures.append(f"{label}: the schema is not valid: {error.message}")
            continue
        checker = validator(schema)
        for sample in paths:
            for name, value in sample_values(sample):
                error = next(iter(checker.iter_errors(value)), None)
                if error is not None:
                    where = "/".join(str(p) for p in error.absolute_path)
                    failures.append(f"{name}: not valid against {path} at /{where}: "
                                    f"{error.message[:300]}")
                    break
    return failures


def widen(cli, work, cases, failures):
    """Widening, for every root that json2mbt accepted. Its schema alone must
    give the same code and schema again, without --tag and --map, which the
    schema keeps. And where it has more than one sample, the schema of the
    first half of them, widened with the rest, must give code that every
    sample goes through: the package of that code gets the test file of all
    the samples. Gives those packages, how many split, and the codes of the
    errors with which json2mbt rejected first halves alone."""
    packages = []
    split = 0
    unsplit = {}
    for label, package, schema, paths, options, name in cases:
        base = os.path.basename(package)
        kept = [o for o in options if o in ("--reject-unknown-keys", "--int64")]
        again = os.path.join(work, "again", base)
        os.makedirs(again)
        result = run(cli + kept + [
            "--widen", schema,
            "-o", os.path.join(again, "types.mbt"),
            "--schema", os.path.join(again, "schema.json"),
        ])
        if result.returncode != 0:
            failures.append(f"{label}: json2mbt cannot widen its schema alone:\n"
                            f"{result.stderr[:2000]}")
            continue
        for written, original in (("types.mbt", os.path.join(package, "types.mbt")),
                                  ("schema.json", schema)):
            with open(os.path.join(again, written), "rb") as a, open(original, "rb") as b:
                if a.read() != b.read():
                    failures.append(f"{label}: its schema alone gives other {written}: "
                                    f"diff {original} {os.path.join(again, written)}")
        halves = split_samples(paths, os.path.join(work, "halves", base))
        if halves is None:
            continue
        first, rest = halves
        os.makedirs(os.path.join(work, "halves", base), exist_ok=True)
        part = os.path.join(work, "halves", base, "first.schema.json")
        result = run(cli + options + ["--name", name, "--schema", part] + first)
        if result.returncode != 0:
            # Such as a place given with --tag that the first half lacks.
            for code in sorted({line.split("]")[0][6:] for line in result.stderr.splitlines()
                                if line.startswith("error[")}) or ["none"]:
                unsplit[code] = unsplit.get(code, 0) + 1
            continue
        split += 1
        widened = package + "w"
        os.makedirs(widened)
        result = run(cli + options + [
            "--name", name, "--widen", part,
            "-o", os.path.join(widened, "types.mbt"),
        ] + rest)
        if result.returncode != 0:
            shutil.rmtree(widened)
            failures.append(f"{label}: json2mbt cannot widen the schema of the first "
                            f"samples with the rest:\n{result.stderr[:2000]}")
            continue
        shutil.copy(os.path.join(package, "types_wbtest.mbt"), widened)
        shutil.copy(os.path.join(package, "moon.pkg"), widened)
        packages.append((label + " (widened)", widened))
    return packages, split, unsplit


def split_samples(paths, directory):
    """The samples in two halves, or None: files; or the lines of one file of
    JSON Lines, or the items of one array, written to `directory`."""
    if len(paths) > 1:
        middle = len(paths) // 2
        return paths[:middle], paths[middle:]
    try:
        with open(paths[0], encoding="utf-8-sig") as f:
            text = f.read()
    except (OSError, UnicodeDecodeError):
        return None
    if paths[0].lower().endswith(".jsonl"):
        lines = [line for line in text.split("\n") if line.strip(" \t\r")]
        if len(lines) < 2:
            return None
        middle = len(lines) // 2
        parts = ("\n".join(lines[:middle]) + "\n", "\n".join(lines[middle:]) + "\n")
        extension = ".jsonl"
    else:
        items = array_items(text)
        if items is None or len(items) < 2:
            return None
        middle = len(items) // 2
        parts = ("[" + ",".join(items[:middle]) + "]", "[" + ",".join(items[middle:]) + "]")
        extension = ".json"
    os.makedirs(directory, exist_ok=True)
    halves = []
    for name, part in zip(("first", "rest"), parts):
        path = os.path.join(directory, name + extension)
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(part)
        halves.append([path])
    return halves[0], halves[1]


def array_items(text):
    """The text of each item of the array that `text` is, as written, or None
    if it is not an array of valid JSON."""
    try:
        json.loads(text)
    except ValueError:
        return None
    text = text.strip(" \t\r\n")
    if not text.startswith("["):
        return None
    items, depth, start, in_string, escaped = [], 0, 1, False, False
    for i, c in enumerate(text):
        if in_string:
            if escaped:
                escaped = False
            elif c == "\\":
                escaped = True
            elif c == '"':
                in_string = False
        elif c == '"':
            in_string = True
        elif c in "[{":
            depth += 1
        elif c in "]}":
            depth -= 1
            if depth == 0:
                item = text[start:i].strip(" \t\r\n")
                if item:
                    items.append(item)
        elif c == "," and depth == 1:
            items.append(text[start:i].strip(" \t\r\n"))
            start = i + 1
    return items


def run(command, cwd=None):
    return subprocess.run(
        command, cwd=cwd, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", required=True)
    parser.add_argument("--target", required=True)
    parser.add_argument("--synthetic", action="store_true")
    parser.add_argument("--schemas", action="store_true")
    parser.add_argument("--work", default="_build/check_generated")
    parser.add_argument("paths", nargs="*")
    arguments = parser.parse_args()

    work = os.path.abspath(arguments.work)
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    files = []
    for path in arguments.paths:
        if os.path.isdir(path):
            for root, _, names in os.walk(path):
                files += [os.path.join(root, n) for n in names if n.endswith(".json")]
        else:
            files.append(path)
    if arguments.synthetic:
        files += synthetic_samples(os.path.join(work, "synthetic"))
    options_of = {}
    for path in list(files):
        options = CORPUS_OPTIONS.get(os.path.basename(path))
        if options:
            copy = os.path.join(work, "options", os.path.basename(path)[:-5] + ".options.json")
            os.makedirs(os.path.dirname(copy), exist_ok=True)
            shutil.copy(path, copy)
            files.append(copy)
            options_of[copy] = options

    module = os.path.join(work, "module")
    os.makedirs(module)
    with open(os.path.join(module, "moon.mod"), "w") as f:
        f.write('name = "check/generated"\n\nversion = "0.0.1"\n')
    cli = shlex.split(arguments.cli)
    schemas = os.path.join(work, "schemas")
    os.makedirs(schemas)
    schema_cases = []
    widen_cases = []
    accepted, rejected, failures = [], [], []
    for i, (key, paths) in enumerate(groups_of(files)):
        package = os.path.join(module, f"p{i:03}")
        os.makedirs(package)
        options = []
        if ".reject." in key or key.endswith(".reject.json"):
            options.append("--reject-unknown-keys")
        if ".int64." in key or key.endswith(".int64.json"):
            options.append("--int64")
        if arguments.synthetic:
            options += SYNTHETIC_OPTIONS.get(os.path.basename(key).split(".")[0], [])
        options += options_of.get(key, [])
        schema = os.path.join(schemas, f"p{i:03}.json")
        name = "Sample"
        if arguments.synthetic:
            name = SYNTHETIC_NAMES.get(os.path.basename(key).split(".")[0], name)
        result = run(cli + options + [
            "--name", name,
            "-o", os.path.join(package, "types.mbt"),
            "--test", os.path.join(package, "types_wbtest.mbt"),
            "--schema", schema,
        ] + paths)
        label = os.path.relpath(key)
        if result.returncode == 0:
            with open(os.path.join(package, "moon.pkg"), "w") as f:
                f.write('import {\n  "moonbitlang/core/json",\n}\n')
            accepted.append((label, package))
            schema_cases.append((label, schema, paths))
            widen_cases.append((label, package, schema, paths, options, name))
        elif result.returncode == 1 and result.stderr.startswith("error["):
            shutil.rmtree(package)
            codes = sorted({line.split("]")[0][6:] for line in result.stderr.splitlines()
                            if line.startswith("error[")})
            rejected.append((label, ", ".join(codes)))
        else:
            shutil.rmtree(package)
            failures.append(f"{label}: json2mbt exited with {result.returncode}\n"
                            f"{result.stdout}{result.stderr}")

    widened, split, unsplit = widen(cli, work, widen_cases, failures)
    accepted += widened

    # The code must be laid out as `moon fmt` lays it out.
    before = {}
    for _, package in accepted:
        for name in ("types.mbt", "types_wbtest.mbt"):
            path = os.path.join(package, name)
            with open(path, encoding="utf-8") as f:
                before[path] = f.read()
    formatted = run(["moon", "fmt"], cwd=module)
    if formatted.returncode != 0:
        failures.append(f"moon fmt failed:\n{formatted.stdout}{formatted.stderr}")
    for label, package in accepted:
        for name in ("types.mbt", "types_wbtest.mbt"):
            path = os.path.join(package, name)
            with open(path, encoding="utf-8") as f:
                if f.read() != before[path]:
                    original = os.path.join(work, "unformatted",
                                            os.path.basename(package), name)
                    os.makedirs(os.path.dirname(original), exist_ok=True)
                    with open(original, "w", encoding="utf-8", newline="\n") as out:
                        out.write(before[path])
                    failures.append(f"{label}: moon fmt changes {name}: "
                                    f"diff {original} {path}")

    if accepted:
        checked = run(["moon", "check", "--deny-warn", "--target", arguments.target],
                      cwd=module)
        if checked.returncode != 0:
            failures.append(f"moon check failed:\n{checked.stdout[-20000:]}"
                            f"{checked.stderr[-20000:]}")
        tested = run(["moon", "test", "--target", arguments.target], cwd=module)
        if tested.returncode != 0:
            failures.append(f"moon test failed:\n{tested.stdout[-20000:]}"
                            f"{tested.stderr[-20000:]}")
        else:
            print(tested.stdout.strip().splitlines()[-1])

    if arguments.schemas:
        failures += check_schemas(schema_cases)

    print(f"widening: the schemas of {len(widen_cases)} roots alone gave their code "
          f"again; {split} roots split: the schema of the first half of their samples, "
          f"widened with the rest, gave {len(widened)} packages; first halves rejected: "
          f"{', '.join(f'{code} {n}' for code, n in sorted(unsplit.items())) or 'none'}")
    print(f"{len(accepted) - len(widened)} accepted, {len(rejected)} rejected, "
          f"{len(failures)} failures")
    for label, codes in rejected:
        print(f"  rejected {label}: {codes}")
    for failure in failures:
        print(f"FAIL {failure}")
        if os.environ.get("GITHUB_ACTIONS"):
            # Annotations can be read without signing in, unlike the log.
            text = failure[:4000].replace("%", "%25").replace("\r", "%0D")
            print(f"::error title=check_generated::{text.replace(chr(10), '%0A')}")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
