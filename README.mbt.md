# json2mbt

Generates MoonBit types from samples of JSON, with `FromJson` and `ToJson`
implementations written out in full. It writes code only if every sample
decodes with the generated types and encodes back to the same JSON value;
otherwise it reports the sample and the place, and writes nothing.

It is for code that reads JSON whose shape is known only from examples: the
responses of an HTTP API, configuration files, exported data. It also writes a
test that runs every sample through the generated code, so the test fails as
soon as the code and the samples disagree.

## An example

Two samples of a user, `user1.json` and `user2.json`:

```text
{"id": 1, "login": "octocat", "site_admin": false, "plan": {"name": "pro", "space": 976562499}}
{"id": 2, "login": "hubot", "site_admin": true, "plan": null, "email": "hubot@example.com"}
```

`json2mbt --name User user1.json user2.json` prints, among the code that decodes and
encodes them:

```text
pub(all) struct User {
  id : Int32
  login : String
  site_admin : Bool
  /// `None` when the value is null.
  plan : Plan?
  /// `None` when the key is missing.
  email : String?
  /// Keys that no sample had, with their values. A key that is also a
  /// field above is left out when encoding.
  extra : Map[String, Json]
}

pub impl @json.FromJson for User with fn from_json(json, path) {
  let fields = ObjectReader::new(json, path)
  {
    id: fields.required("id", read_int32()),
    login: fields.required("login", read_string()),
    site_admin: fields.required("site_admin", read_bool()),
    plan: fields.required("plan", read_nullable(read_value())),
    email: fields.optional("email", read_string()),
    extra: fields.rest(),
  }
}
```

The code needs `moonbitlang/core/json` and nothing else. It defines private
helpers (`ObjectReader`, `read_int32` and so on, only those it uses), so it
belongs in a package of its own. It is laid out as `moon fmt` lays it out, and
compiles without warnings.

## The command

```text
json2mbt [OPTIONS] [--name NAME] SAMPLE... [--name NAME SAMPLE...]...

  SAMPLE                 a file with one JSON value, in UTF-8, or - for
                         standard input. A file named *.jsonl or *.ndjson
                         holds a JSON value on each line, as JSON Lines
  --name NAME            the name of the type of the samples after it; by
                         default it comes from the first file name, so
                         issue.json gives Issue, events.jsonl gives Event
                         and standard input gives Root
  --lines                read every SAMPLE as JSON Lines, a JSON value on
                         each line, such as standard input from a log
  -o, --output FILE      write the code to FILE instead of printing it
  --test FILE            also write a white-box test, to name *_wbtest.mbt,
                         that runs every sample through the code and
                         checks that it comes back unchanged
  --schema FILE          also write a JSON Schema (draft 2020-12) of the
                         type, to check JSON with other tools; for one
                         --name group only
  --widen SCHEMA         widen the type of a JSON Schema that json2mbt wrote
                         before with --schema: the new type fits the
                         samples the schema was made from as well as the
                         new ones, of which there may be none, and then
                         is named after the schema unless --name is given;
                         for one --name group only
  --reject-unknown-keys  make the decoders fail on a key that no sample
                         had, instead of keeping it in a field `extra`
  --int64                use Int64 for every integer, not only for those
                         beyond Int32
  --no-formats           keep strings String where they are all dates and
                         times, dates or UUIDs, which otherwise get the
                         type DateTime, Date or Uuid
  --map POINTER          type the objects at POINTER as Map[String, T], for
                         objects whose keys are data such as names of
                         currencies; POINTER is a JSON Pointer with * for
                         any array index or key of a map, such as
                         /items/*/scores. Objects whose keys all start with
                         a digit are maps anyway. May be given more than once
  --tag POINTER          tell the objects at the place of POINTER apart by
                         the string at the key it ends with, such as
                         /events/*/type: they become an enum with a struct
                         for each string seen. May be given more than once
```

Several `--name` groups make several types in one file, which share the
structs they have in common. In [JSON Lines](https://jsonlines.org), each line
that is not blank is a sample of its own, named by its line in diagnostics and
tests, such as `events.jsonl:3`; a line may end with CRLF. Logs and exports
are often JSON Lines, and can be piped in:

```text
$ tail -n 1000 events.jsonl | json2mbt --lines --name Event --tag /type -
```

A file of several values that is not read as JSON Lines is an error whose hint
says to read it so. Warnings and errors go to the standard error; the
exit status is 0 if code was written, 1 if the samples were rejected and 2 if
the arguments are wrong.

The command is the module `jhshuai/json2mbt-cli` in `cmd/`, which is not on
mooncakes. From a clone of this repository:

```text
moon run cmd/main --target native -- --name User user1.json user2.json
```

It runs on every backend; it reads files with `moonbitlang/x/fs`, and standard
input in a way of its own on each: C's `fread` on native, Node's
`fs.readFileSync(0)` on js, and on wasm and wasm-gc a host function of moonrun,
`read_bytes_from_stdin`, which moonrun marks unstable; where standard input
cannot be read, such as a directory, moonrun stops the program with the
error of the system and a stack trace instead of `error[cannot-read]`. On wasm-gc, moonrun
1.0.0-rc2 prints what a program writes to the standard error to the standard
output, so there use `-o` to keep warnings out of the code.

## A real example

`examples/github_issue/` holds the code, the test and the schema that json2mbt
wrote for four issues from GitHub's REST API description (MIT; where they come
from is in `samples/SOURCE.md`):

```text
cd examples/github_issue
json2mbt --name Issue -o issue.mbt --test issue_wbtest.mbt \
  --schema issue.schema.json samples/issue.json \
  samples/issue-with-pinned-comment.json samples/issue-items-0.json \
  samples/issue-with-repo-items-0.json
```

That gives ten structs (`Issue`, `User`, `Label`, `Milestone`, `Repository`
and others), with `DateTime` for `created_at` and the other times, and two
warnings: `closed_at` and `repository.language` are null in every sample, so
they are `Json`. `examples/demo/` is a program that reads
issues with these types:

```text
$ moon run examples/demo -- examples/github_issue/samples/issue-with-repo-items-0.json
examples/github_issue/samples/issue-with-repo-items-0.json: #1347 "Found a bug" by octocat, open, labels: bug, 1 assignee, in octocat/Hello-World
```

The types say what the samples showed, and no more. An issue whose
`closed_at` is a date still decodes, as `Json`, and a key that no sample had
goes into `extra`; but `"assignee": null`, which none of the four samples has,
is an error: `not an issue at /assignee: expected an object`. More samples,
such as a closed issue without an assignee, make the types fit more responses.
`tools/examples.py check` makes sure the files are what json2mbt writes now.

## How the types are chosen

All samples of a type are read together, and every place in them (the root,
`/plan`, `/labels/*/name`) gets one type that fits every value seen there.

| Values seen at a place                        | MoonBit type                      |
| --------------------------------------------- | --------------------------------- |
| `true`, `false`                               | `Bool`                            |
| integers in the range of Int32                | `Int32`                           |
| integers beyond Int32, within Int64           | `Int64`                           |
| numbers with fractions or exponents           | `Double`, if it holds each one exactly |
| strings                                       | `String`                          |
| strings that are all dates and times, dates or UUIDs | `DateTime`, `Date` or `Uuid`, below |
| arrays                                        | `Array[T]` of the type of their items |
| objects                                       | a struct, with a field per key    |
| objects whose keys are data, such as ids      | `Map[String, T]` of the type of their values |
| several kinds, such as numbers and strings    | an enum with a variant per kind   |
| objects told apart by a key given with `--tag` | an enum with a struct per string at the key |
| also `null`                                   | `T?`                              |
| a key missing from some objects               | a field `T?`, or `T??` if it is also null |
| only `null`, or only `[]`                     | `Json`, with a warning            |

Numbers are taken by their exact decimal value. `1.0` and `1e2` count as
fractions, and a place where an integer is beyond 2^53 and other numbers have
fractions is `Json`, as no Double holds such an integer exactly. So is a place
with an integer beyond Int64, or a number such as `0.10000000000000000001` that
no Double holds; `Json` keeps every digit. `Int64` values are encoded with all
their digits, and decoded from the text of the number, which the parser of
`moonbitlang/core/json` keeps for integers from 2^53 on. Without that text,
the decoder takes integers only below 2^53, and fails on others rather than
guess.

A place where the samples have more than one kind of value gets an enum with
a variant for each kind, named after the kind and holding the type of the
values of that kind. In a listing of reddit posts in the corpus described
below (`misc/29f47.json`), `edited` is `false` or the time of the edit:

```text
pub(all) enum Edited {
  Bool(Bool)
  Number(Double)
}

pub impl @json.FromJson for Edited with fn from_json(json, path) {
  match json {
    True | False => Bool(read_bool()(json, path))
    Number(_, ..) => Number(read_double()(json, path))
    _ => raise path.error("expected a boolean or a number")
  }
}
```

The variants are `Bool`, `Number`, `String`, `Array` and `Object`, at most one
of each, so the decoder picks the variant by the kind of the JSON value and
never has to guess. The struct of an `Object` variant is named after the place
with `Object` added, as the enum has the name of the place. Two objects of
different shapes at one place are still one struct, with a field per key
seen in any of them.

Objects whose keys are data rather than names, such as ids or names of
currencies, are maps, `Map[String, T]`, where `T` fits the values under every
key. Objects are maps where every key seen starts with a digit, as ids, dates,
versions and HTTP status codes do and names of fields do not, and at the
places given with `--map`:

```text
$ json2mbt --map /rates prices.json     # {"rates": {"USD": 1.0, "EUR": 0.92}}
pub(all) struct Prices {
  rates : Map[String, Double]
```

A place is a JSON Pointer from the root, with `*` for any array index or key
of a map: the values of the map at `/rates` are at `/rates/*`. A `--map` place
where the samples have no object is an error, as it is likely a typo. Git Bash
on Windows turns an argument such as `/rates` into a path of its own unless
`MSYS_NO_PATHCONV=1` is set.

Objects of several shapes at one place, told apart by the string at a key such
as `"type"`, become an enum with a variant and a struct for each string, when
the key is given with `--tag`. The events of GitHub's API in the corpus
(`samples/github-events.json`) are an array of six types of event:

```text
$ json2mbt --tag '/*/type' github-events.json
pub(all) struct GithubEvents(Array[GithubEvent])

/// Found at /*, told apart by "type".
pub(all) enum GithubEvent {
  /// "type" is "PushEvent".
  PushEvent(PushEvent)
  /// "type" is "IssueCommentEvent".
  IssueCommentEvent(IssueCommentEvent)
  ...
  /// Any other string at "type": the object as it is.
  Other(Json)
}

pub impl @json.FromJson for GithubEvent with fn from_json(json, path) {
  match tag_of("type")(json, path) {
    "PushEvent" => PushEvent(read_value()(json, path))
    "IssueCommentEvent" => IssueCommentEvent(read_value()(json, path))
    ...
    _ => Other(json)
  }
}
```

Each struct has the fields seen with its string, so `PushEvent` has a
`payload : Payload` with the commits and `WatchEvent` a
`payload : WatchEventPayload` with the action. The key is not a field: the
decoder of the struct checks the string and the encoder writes it. An object
with another string decodes as `Other` with the object as it is, or is an
error with `--reject-unknown-keys`, which has no `Other`. A variant is named
after its string, as a type would be, except that it never takes the name of
a constructor of `Option`, `Result` or `Json`, nor `Other`; two strings that
give one name, such as `push` and `Push`, are numbered. An object at the
place without a string at the key is an error, as is a place where the
samples have no object.

Objects with the same keys and types, wherever they are, share one struct, and
enums with the same variants share one enum.
A struct is named after its key (`plan` gives `Plan`); the items of an array
after the singular of its key (`labels` gives `Label`, `people` gives
`Person`). A name that is taken gets the name of its parent in front, then a
number. Fields are the keys in snake case (`htmlUrl` gives `html_url`); a
keyword gets a `_` at the end and a key that starts with a digit one in front,
and the key is in a comment wherever the name differs. A root that is not an
object is a tuple struct, such as `pub(all) struct Users(Array[User])`, and a
root with several kinds of values is an enum, or a tuple struct around one if
it is also `null`.

Decoders fail with a `JsonDecodeError` and its path on a value that does not
fit, such as a missing key, `null` where none was seen, `1.5` for an
`Int32`, or a string where an enum has no `String` variant. Keys that no sample had go into the field `extra`, and come back
when encoding, unless `--reject-unknown-keys` makes them an error.

## Dates, times and UUIDs

A place whose strings are all in one of these formats gets a type that the
generated code defines:

| Type       | Strings                                                           |
| ---------- | ----------------------------------------------------------------- |
| `DateTime` | a date and time with an offset, as RFC 3339 writes it: `2024-05-01T12:30:00Z`, `2024-05-01t12:30:00.25+05:30` |
| `Date`     | a date as RFC 3339 writes it: `2024-05-01`                         |
| `Uuid`     | 32 hexadecimal digits in groups of 8-4-4-4-12, in either case      |

The decoder checks the text, down to the days each month has, and keeps it, so
that a value encodes as it was: `2024-05-01T12:30:00+00:00` stays so, and
is not rewritten as `...Z`. `DateTime::parse` and the others take a string
and give `None` if it is not in the format, and `Show` writes the text.
`DateTime` gives `year`, `month`, `day`, `hour`, `minute`, `second` (60 for a
leap second), `nanosecond`, `offset_minutes` and `unix_seconds`, the seconds
since 1970-01-01T00:00:00Z without leap seconds; `Date` gives `year`, `month`,
`day` and `unix_days`.

```text
let delivery : @formats.Delivery = @json.from_json(@json.parse(text))
let tries = delivery.attempts
tries[1].at.unix_seconds() - tries[0].at.unix_seconds()  // 2, across offsets
```

One string in another format makes the place `String` again, as does
`--no-formats` everywhere. A date and time without an offset, such as
`2024-05-01T12:30:00`, is not RFC 3339 and stays `String`, as do times
without a date, URIs, e-mail addresses and numbers written as strings. The
type of a format keeps its name unless a root has it, when it gets a number
(`DateTime2`); a struct that would have its name, such as one at a key `date`,
gets the name of its parent in front. `examples/formats/` holds the code for
a sample with every format, and tests of the types.

## The JSON Schema

`--schema FILE` writes a [JSON Schema](https://json-schema.org) (draft
2020-12) of the type, for validators, editors and other languages: the values
its decoder accepts. Each struct and enum it uses is in `$defs` under its
MoonBit name.

| MoonBit type          | Schema                                                   |
| --------------------- | -------------------------------------------------------- |
| `Bool`, `String`      | `"type": "boolean"`, `"type": "string"`                   |
| `DateTime`, `Date`, `Uuid` | `"type": "string"` with the `format` (`date-time`, `date`, `uuid`) and a `pattern` |
| `Int32`, `Int64`      | `"type": "integer"` with the `minimum` and `maximum` of the type |
| `Double`              | `"type": "number"`                                       |
| `Array[T]`            | `"type": "array"` with `items`                            |
| `Map[String, T]`      | `"type": "object"` with `additionalProperties`            |
| a struct              | `"type": "object"` with `properties` and `required`, and `"additionalProperties": false` with `--reject-unknown-keys` |
| `T?`                  | `T` or `"type": "null"`                                   |
| an enum by kind       | `anyOf` its variants                                      |
| a tagged enum         | `anyOf` the structs, each with a `const` at the key, and an object with any other string there unless unknown keys are rejected |
| `Json`                | any value, with the reason in `description`               |

The schema is made to accept every sample it comes from, and
`tools/check_generated.py --schemas` checks that it does for the corpus and
the synthetic samples below, with the `jsonschema` package of Python; json2mbt
itself does not run a validator. An integer is any
number without a fraction, as in the decoders, so `1.0` is one. Where JSON
Schema cannot say what the decoders do, the schema accepts more:

- an `Int64` from 2^53 on written with a fraction or exponent, such as
  `1e17`, which the decoder rejects rather than read through a Double;
- a number too large for a Double, such as `1e400`, which the decoder
  rejects as not finite;
- a date that its month does not have, such as `2023-02-29`: the `pattern`
  knows months and hours, but not how many days each month has, and
  validators need not check `format`.

## Widening a type

The schema that `--schema` writes keeps what the samples showed of the type,
and `--widen` reads it back as if it were those samples. So a type can be
widened with new samples when the earlier ones are gone, too large to keep, or
not yours:

```text
json2mbt --name Issue --schema issue.schema.json -o issue.mbt may/*.json
json2mbt --name Issue --widen issue.schema.json --schema issue.schema.json \
  -o issue.mbt june/*.json
```

The second command gives types that every sample of May and June decodes
into. A field that June lacks becomes optional, `Int32` becomes `Int64` for a
larger integer, and a place that was always a date becomes `String` once a
sample has other text there. With no new samples, the schema gives the same
code and schema again, as the checks below confirm for every type they make.
The test file has the new samples only. Without `--name` and samples, the type
is named after the `title` of the schema. In the library:

```mbt check
///|
test "widen a type with new samples" {
  let may = @json2mbt.generate([
    {
      name: "Issue",
      samples: [
        @json2mbt.Sample::new("may.json", "{\"id\": 1, \"title\": \"a\"}"),
      ],
    },
  ])
  let saved = @json2mbt.SavedSchema::{
    label: "issue.schema.json",
    text: may.schemas["Issue"],
  }
  let june = @json2mbt.generate(
    [
      {
        name: "Issue",
        samples: [@json2mbt.Sample::new("june.json", "{\"id\": 3000000000}")],
      },
    ],
    widen=Map([("Issue", saved)]),
  )
  assert_true(june.code.contains("  id : Int64\n"))
  assert_true(june.code.contains("  title : String?\n"))
}
```

The schema keeps no more than the types, so widening is not always what running
on all the samples together would give:

- a map stays a map, and objects told apart by a key stay so, without `--map`
  or `--tag` given again, even if new samples have objects there whose keys
  would not make them so;
- an `Int64` place where new samples have fractions becomes `Json`, with a
  warning, not `Double`: the earlier integers may have been beyond 2^53,
  which a Double cannot hold exactly;
- places that are `Int64` or `String` because the schema was written with
  `--int64` or `--no-formats` stay so without them; given now, the options
  act on every place.

Unknown keys must be kept or rejected as when the schema was written, and a
key given with `--tag` must be the one of the schema; otherwise it is an
error. With several roots in the library, the maps and keys that tell objects
apart of one schema hold for every root, as `--map` and `--tag` do. A schema
is read for what json2mbt writes in one: a type, format, reference or
description that json2mbt does not write is an `error[invalid-schema]` with
the place in the schema, and other keywords, such as `minLength` added by
hand, are passed over.

## What "the same JSON value" means

Before writing anything, json2mbt decodes and encodes every sample with a
model of the generated code, and compares the result with the sample: the same
keys with the same values, numbers equal by their exact decimal value. What
JSON does not count as part of the value may differ: the order of keys,
spaces, and the spelling of numbers (`1.50` comes back as `1.5`, `1e2` as
`100`). If a sample does not come back, that is a bug in json2mbt, and it says
so with an error `round-trip` instead of writing code.

The test that `--test` writes does the same with the generated code itself, on
every backend that runs it.

## What it rejects

Every problem is reported, not only the first, as `error[code]` with the
sample, its line and column or the JSON Pointer of the place, and often a hint.

| Code                   | Meaning                                                    |
| ---------------------- | ---------------------------------------------------------- |
| `invalid-json`         | the sample is not JSON (the parser's message)              |
| `duplicate-key`        | an object has a key twice; readers of JSON disagree on which one counts |
| `too-deep`             | nesting deeper than 128 arrays and objects                 |
| `invalid-name`         | a `--name` that cannot name a struct, or one given twice   |
| `invalid-map`          | a `--map` place where the samples have no object           |
| `invalid-tag`          | a `--tag` that is not a pointer to a key, a place where the samples have no object, an object there without a string at the key, or a place inside the values of a map |
| `no-samples`           | a type without samples, or JSON Lines without a value      |
| `too-large`            | a definition would take more than 16,000 lines, near the limit of moonc |
| `round-trip`           | a sample would not come back unchanged (a bug in json2mbt) |
| `cannot-read`, `invalid-utf8`, `cannot-write` | the command cannot read a sample or write a file |

Warnings (`only-null`, `only-empty-arrays`, `only-empty-objects`,
`integer-out-of-range`, `inexact-number`) say where a place became `Json`, and
why. A byte order mark at the start of a sample is skipped.

## The library

```mbt check
///|
test "generate types from samples" {
  let samples = [
    @json2mbt.Sample::new("a.json", "{\"id\": 1, \"tags\": [\"x\"]}"),
    @json2mbt.Sample::new("b.json", "{\"id\": 3000000000, \"tags\": []}"),
  ]
  let generated = @json2mbt.generate([{ name: "Item", samples, }])
  assert_true(generated.code.contains("  id : Int64\n"))
  assert_true(generated.code.contains("  tags : Array[String]\n"))
  // One test per sample.
  assert_true(generated.tests.contains("test \"Item: b.json\" {"))
  assert_eq(generated.warnings, [])
}

///|
test "samples that cannot be typed safely" {
  let samples = [
    @json2mbt.Sample::new("a.json", "{\"id\": 1, \"id\": 2}"),
    @json2mbt.Sample::new("b.json", "[1, 2"),
  ]
  let found = try @json2mbt.generate([{ name: "Item", samples, }]) catch {
    GenerateError(found) => found
  } noraise {
    _ => []
  }
  inspect(
    found.map(item => item.to_string()).join("\n"),
    content=(
      #|error[duplicate-key] a.json:1:11: the key "id" appears twice in one object
      #|  hint: keep one of them; readers of JSON disagree on which one counts, and a struct has room for one
      #|error[invalid-json] b.json: unexpected end of file
    ),
  )
}
```

A sample is made with `Sample::new(label, text)`, or
`Sample::new(label, text, json_lines=true)` for JSON Lines, whose values are
then samples labelled with their lines. `generate` takes the roots, each a
name and its samples, and the options
`unknown_keys` (`Keep` or `Reject`), `integers` (`Smallest` or
`AlwaysInt64`), `maps` (the places of `--map`), `tags` (the keys of
`--tag`), `formats` (`false` for `--no-formats`) and `widen` (a
`SavedSchema`, its label and text, for roots by name, as `--widen`). It gives
the code, the test file, a JSON Schema of each root and the warnings, or raises
`GenerateError` with every error. `type_name_for` turns a file name into a type
name as the command does, with `item=true` for a file of JSON Lines.

## The playground

`playground/` is a page that runs json2mbt in the browser. The samples and
options are on one side, and on the other, as you type, the code, the test,
the schema, and the errors and warnings. A button keeps the schema to widen
the type with new samples. The module `jhshuai/json2mbt-playground` exports
`generate`, which takes the samples and options as JSON text and gives the
answer as JSON text; built for JavaScript, it is what the page calls. The
page makes no network requests, so the samples stay in it. To build and serve
it:

```text
python3 tools/playground.py build
python3 -m http.server -d _build/playground 8000
```

and open `http://localhost:8000`; browsers such as Chrome do not load
JavaScript modules into a page opened as a file. json2mbt compiled to JavaScript is about
750 KB. CI builds the page, runs each of its examples through json2mbt in
Node with `tools/playground.py check`, and keeps the page as the artifact
`playground` of the run. It is not hosted anywhere yet.

## Status

Implemented, and tested on wasm, wasm-gc, js and native:

- inference of `Bool`, `Int32`, `Int64`, `Double`, `String`, arrays, structs,
  nullable and optional fields, with `Json` and a warning where no type fits;
- enums for places with several kinds of values, a variant per kind;
- maps for objects whose keys all start with a digit, or at a place given;
- enums for objects told apart by a key given, a struct per string, with
  `Other` for the strings no sample had;
- exact numbers: no type is chosen that would round a number of a sample;
- one struct for objects of the same shape, and names that are valid,
  distinct and readable for any key;
- unknown keys kept in `extra`, or rejected;
- the check that every sample comes back unchanged, and the test file;
- JSON Lines, a sample per line, and samples from the standard input;
- types for dates and times, dates and UUIDs, which check and keep the text;
- a JSON Schema of each type, checked against every sample;
- widening a type with new samples from its schema, without the earlier
  samples;
- a playground that runs json2mbt in the browser, the page on js only;
- the command, with every problem reported at once.

Not implemented yet:

- finding a key that tells objects apart without `--tag`: objects of several
  shapes at one place are otherwise one struct with a field per key seen;
- telling apart objects that are the values of a map, or at places that the
  types of json2mbt cannot name, such as the nested types of a tree of any
  depth;
- telling maps from structs by more than the first character of the keys:
  objects keyed by names, such as currencies, are maps only when given;
- formats of strings other than RFC 3339 dates and times and UUIDs, such as
  times without a date, URIs or numbers written as strings, which stay
  `String`;
- a hosted copy of the playground: CI builds it, but it is not published.

## How the generated code is checked

Beyond the unit tests, `tools/check_generated.py` runs the command on many
samples, puts the code and the test for each into a package of a scratch
module, and requires that `moon fmt` changes nothing, that
`moon check --deny-warn` passes, and that the round-trip tests pass. It also
widens the schema of each type alone, which must give the same code and
schema again, and, where the samples are several files, lines of JSON Lines
or items of an array, widens the schema of the first half of them with the
rest, and puts that code to the round-trip tests of all of them. With
`--schemas`, it also checks that every sample is valid against the schema of its type:

```text
python3 tools/corpus.py corpus
python3 tools/check_generated.py --target native --synthetic --schemas \
  --cli _build/native/release/build/jhshuai/json2mbt-cli/main/main.exe corpus
```

`tools/corpus.py` fetches the 220 JSON files that quicktype uses in its tests
(`test/inputs/json`), at a pinned commit, and checks each against the SHA-256 in
`tools/quicktype-corpus.sha256`. They are mostly API responses and data sets
of many kinds, the largest about 600 KB. `--synthetic` adds samples made for
the edges of the generated code: keys, struct names and enum names just below
and above the 80 columns where `moon fmt` breaks lines, keys that are keywords
or hold characters that end a line of MoonBit source (U+2028 and U+2029),
places with every kind of value, maps, objects told apart by a key, roots that
are not objects, files of JSON Lines with CRLF, blank lines and a byte order
mark, strings in each format, a root named `DateTime`, the options, and a sample longer than moonc accepts in one definition. `samples/github-events.json` is also checked with `--tag /*/type`.

CI runs both for wasm, wasm-gc, js and native, and checks the schemas with
jsonschema 4 from Ubuntu's `python3-jsonschema`, which knows draft 2020-12.
With 1.0.0-rc2, json2mbt accepts all 220 files, and the code for every one of
them, for the events with `--tag`, and for the 36 synthetic roots, passes the
three checks, and every sample is valid against its schema. The schema of
each of the 257 types alone gives its code again, and 62 types widened from
half their samples pass the round-trip tests of all of them. 28 of the files have places with
several kinds of values, which give 165 enums, and 17 have maps, such as the
responses of OpenAPI descriptions, keyed by HTTP status codes.

## Development

```text
moon fmt --check
moon info
moon check --deny-warn --target wasm-gc
moon test --target wasm-gc     # also wasm, js and native
```

CI runs all of this on Linux, Windows and macOS, for all four backends, with
MoonBit 1.0.0-rc2. Native tests need a C compiler: on Windows, CI uses MSVC.

## Licence and origins

Apache-2.0; see `LICENSE`. All code was written for this project; it reuses no
code from elsewhere. The count of days in `Date::unix_days` and
`DateTime::unix_seconds` is the algorithm `days_from_civil` of Howard
Hinnant's [chrono-Compatible Low-Level Date Algorithms](http://howardhinnant.github.io/date_algorithms.html),
written anew in MoonBit from its description. Reading standard input follows how `moonbitlang/x/fs`
(Apache-2.0) reaches the host: the js backend gets Node's `fs` module with
`process.getBuiltinModule`, and on wasm and wasm-gc moonrun's byte arrays are
read with the same host functions. The samples in the tests are written by
hand.

The JSON files that `tools/corpus.py` fetches come from the tests of
[quicktype](https://github.com/glideapps/quicktype), commit `c39af7d3`, which
is under the Apache License 2.0; quicktype collected them from many sources.
They are used only to check json2mbt and are not part of this repository.

The sample in `examples/formats/samples/` and the examples of the playground,
in `playground/web/examples.js`, were written for json2mbt. The
samples in `examples/github_issue/samples/` are examples from GitHub's
[REST API description](https://github.com/github/rest-api-description), commit
`96e7bb2a`, under the MIT License, which is next to them in `LICENSE.md`.
