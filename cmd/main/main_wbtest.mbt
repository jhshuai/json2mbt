///|
/// Runs the command on files held in memory, and on `stdin` as standard
/// input. A path that is not there cannot be read.
fn run_on(
  arguments : Array[String],
  files : Array[(String, String)],
  stdin? : String,
) -> Outcome {
  run(
    arguments[:],
    path => {
      for file in files {
        if file.0 == path {
          return Ok(@utf8.encode(file.1))
        }
      }
      Err("no such file")
    },
    () => {
      match stdin {
        Some(text) => Ok(@utf8.encode(text))
        None => Err("closed")
      }
    },
  )
}

///|
/// The first line of each struct of the code.
fn structs_of(code : String) -> String {
  code
  .split("\n")
  .filter(line => line.has_prefix("pub(all) struct"))
  .map(line => line.to_owned())
  .collect()
  .join("\n")
}

///|
test "help and argument errors" {
  let help = run_on(["--help"], [])
  inspect(help.status, content="0")
  assert_eq(help.stdout, usage)
  let none = run_on([], [])
  inspect(none.status, content="2")
  inspect(none.stderr.split("\n").next().unwrap(), content="error: no samples")
  inspect(
    run_on(["--yaml", "a.json"], []).stderr.split("\n").next().unwrap(),
    content="error: unknown option --yaml",
  )
  inspect(
    run_on(["a.json", "--name"], []).stderr.split("\n").next().unwrap(),
    content="error: --name needs a value",
  )
  inspect(
    run_on(["--name", "A", "a.json", "--name", "B"], []).stderr
    .split("\n")
    .next()
    .unwrap(),
    content="error: --name B has no samples after it",
  )
  let same = run_on(["-o", "t.mbt", "--test", "t.mbt", "a.json"], [])
  inspect(same.status, content="2")
  inspect(
    same.stderr.split("\n").next().unwrap(),
    content="error: the code, the test and the schema need files of their own",
  )
}

///|
test "--map makes the objects at a place maps" {
  let files = [("prices.json", "{\"rates\": {\"USD\": 1.0, \"EUR\": 0.92}}")]
  let fields = (outcome : Outcome) => {
    outcome.stdout
    .split("\n")
    .filter(line => line.has_prefix("  rates : "))
    .map(line => line.to_owned())
    .collect()
    .join("\n")
  }
  inspect(fields(run_on(["prices.json"], files)), content="  rates : Rates")
  inspect(
    fields(run_on(["--map", "/rates", "prices.json"], files)),
    content="  rates : Map[String, Double]",
  )
  let wrong = run_on(["--map", "/rate", "prices.json"], files)
  inspect(wrong.status, content="1")
  inspect(
    wrong.stderr.split("\n").next().unwrap(),
    content=(
      #|error[invalid-map]: "/rate" is given as a map, but no object of the samples is at that place
    ),
  )
  inspect(
    run_on(["prices.json", "--map"], files).stderr.split("\n").next().unwrap(),
    content="error: --map needs a value",
  )
}

///|
test "--tag tells objects apart by the string at a key" {
  let files = [
    (
      "events.json", "[{\"type\": \"push\", \"size\": 1}, {\"type\": \"watch\", \"action\": \"started\"}]",
    ),
  ]
  let outcome = run_on(["--tag", "/*/type", "events.json"], files)
  inspect(outcome.status, content="0")
  inspect(
    structs_of(outcome.stdout),
    content=(
      #|pub(all) struct Events(Array[Event])
      #|pub(all) struct PushEvent {
      #|pub(all) struct WatchEvent {
    ),
  )
  assert_true(outcome.stdout.contains("pub(all) enum Event {"))
  inspect(
    run_on(["events.json", "--tag"], files).stderr.split("\n").next().unwrap(),
    content="error: --tag needs a value",
  )
}

///|
test "- reads standard input, and JSON Lines a sample per line" {
  let lines = "{\"id\": 1}\n{\"id\": 2, \"tag\": \"x\"}\n"
  let piped = run_on(["--lines", "--test", "t.mbt", "-"], [], stdin=lines)
  inspect(piped.status, content="0")
  inspect(structs_of(piped.stdout), content="pub(all) struct Root {")
  assert_true(piped.files[0].1.contains("test \"Root: <stdin>:2\" {"))
  // A file named *.jsonl is JSON Lines, and its type is named for one line.
  let events = run_on(["events.jsonl"], [("events.jsonl", lines)])
  inspect(structs_of(events.stdout), content="pub(all) struct Event {")
  // Without --lines, standard input is one value.
  inspect(
    run_on(["-"], [], stdin=lines).stderr.split("\n").next().unwrap(),
    content="error[invalid-json] <stdin>:2:1: invalid character '{'",
  )
  inspect(
    run_on(["-"], []).stderr,
    content=(
      #|error[cannot-read] <stdin>: closed
      #|
    ),
  )
  inspect(
    run_on(["-", "--name", "B", "-"], [], stdin="1").stderr
    .split("\n")
    .next()
    .unwrap(),
    content="error: - is given twice, but standard input is read once",
  )
}

///|
test "--no-formats keeps dates String" {
  let files = [("day.json", "{\"on\": \"2024-05-01\"}")]
  assert_true(run_on(["day.json"], files).stdout.contains("  on : Date\n"))
  let plain = run_on(["--no-formats", "day.json"], files).stdout
  assert_true(plain.contains("  on : String\n"))
  assert_true(!plain.contains("struct Date"))
}

///|
test "--widen widens the type of a schema with new samples" {
  let first = run_on(["--schema", "user.schema.json", "user.json"], [
    ("user.json", "{\"id\": 1}"),
  ])
  let schema = first.files[0].1
  let files = [("user.schema.json", schema), ("new.json", "{\"id\": 1.5}")]
  let widened = run_on(["--widen", "user.schema.json", "new.json"], files)
  inspect(widened.status, content="0")
  // Named after the first sample, as without --widen.
  assert_true(widened.stdout.contains("pub(all) struct New {\n  id : Double\n"))
  // A schema alone is named after its title.
  let again = run_on(["--widen", "user.schema.json"], files)
  assert_true(again.stdout.contains("pub(all) struct User {\n  id : Int32\n"))
  let first_line = (arguments : Array[String]) => {
    run_on(arguments, files).stderr.split("\n").next().unwrap()
  }
  inspect(
    first_line([
      "--widen", "user.schema.json", "new.json", "--name", "B", "new.json",
    ]),
    content="error: --widen widens the type of one --name group, but 2 are given",
  )
  inspect(
    first_line(["--widen", "new.json"]),
    content="error[invalid-schema] new.json: it has no \"title\" to name the type",
  )
  inspect(
    first_line(["--widen", "missing.json"]),
    content="error[cannot-read] missing.json: no such file",
  )
}

///|
test "--schema writes a JSON Schema of the type" {
  let files = [("user.json", "{\"id\": 1}")]
  let outcome = run_on(["--schema", "user.schema.json", "user.json"], files)
  inspect(outcome.status, content="0")
  inspect(outcome.files[0].0, content="user.schema.json")
  assert_true(outcome.files[0].1.contains("\"title\": \"User\""))
  let first_line = (arguments : Array[String]) => {
    run_on(arguments, files).stderr.split("\n").next().unwrap()
  }
  inspect(
    first_line(["--schema", "s.json", "user.json", "--name", "B", "user.json"]),
    content="error: --schema writes the schema of one type, but 2 --name groups are given",
  )
  inspect(
    first_line(["--schema", "s.json", "--test", "s.json", "user.json"]),
    content="error: the code, the test and the schema need files of their own",
  )
}

///|
test "the type is named after the first file unless --name is given" {
  let files = [
    ("samples/github-issue.json", "{\"id\": 1}"),
    ("b.json", "{\"id\": 2, \"x\": true}"),
  ]
  let outcome = run_on(["samples/github-issue.json", "b.json"], files)
  inspect(outcome.status, content="0")
  inspect(outcome.stderr, content="")
  inspect(structs_of(outcome.stdout), content="pub(all) struct GithubIssue {")
  inspect(
    structs_of(
      run_on(["--name", "Issue", "b.json", "--name", "Other", "b.json"], files).stdout,
    ),
    content=(
      #|pub(all) struct Issue {
      #|pub(all) struct Other {
    ),
  )
}

///|
test "code and test go to files" {
  let outcome = run_on(
    [
      "--reject-unknown-keys", "--int64", "-o", "out/types.mbt", "--test", "out/types_wbtest.mbt",
      "a.json",
    ],
    [("a.json", "{\"n\": 1}")],
  )
  inspect(outcome.status, content="0")
  inspect(outcome.stdout, content="")
  inspect(
    outcome.files.map(file => file.0).join(", "),
    content=(
      #|out/types.mbt, out/types_wbtest.mbt
    ),
  )
  assert_true(outcome.files[0].1.contains("  n : Int64\n"))
  assert_true(outcome.files[0].1.contains("fields.end()"))
  assert_true(outcome.files[1].1.contains("test \"A: a.json\" {"))
}

///|
test "every file that cannot be read is reported" {
  let outcome = run_on(["missing.json", "latin1.json", "ok.json"], [
    ("ok.json", "{}"),
  ])
  inspect(outcome.status, content="1")
  inspect(outcome.files.length(), content="0")
  inspect(outcome.stdout, content="")
  // The UTF-8 check needs bytes that are not UTF-8, which a String cannot
  // hold, so it gets a reader of its own.
  let latin1 = run(["latin1.json"][:], _ => Ok(b"{\"caf\xe9\": 1}"), () => {
    Err("closed")
  })
  inspect(
    outcome.stderr.split("\n").next().unwrap() + "\n" + latin1.stderr,
    content=(
      #|error[cannot-read] missing.json: no such file
      #|error[invalid-utf8] latin1.json: the text is not UTF-8
      #|  hint: JSON exchanged between systems must be UTF-8 (RFC 8259); convert it first
      #|
    ),
  )
}

///|
test "rejected samples and warnings go to stderr" {
  let rejected = run_on(["a.json", "b.json"], [
    ("a.json", "{\"a\": 1, \"a\": 2}"),
    ("b.json", "[1,"),
  ])
  inspect(rejected.status, content="1")
  inspect(rejected.stdout, content="")
  inspect(
    rejected.stderr,
    content=(
      #|error[duplicate-key] a.json:1:10: the key "a" appears twice in one object
      #|  hint: keep one of them; readers of JSON disagree on which one counts, and a struct has room for one
      #|error[invalid-json] b.json: unexpected end of file
      #|
    ),
  )
  let warned = run_on(["a.json"], [("a.json", "{\"a\": null}")])
  inspect(warned.status, content="0")
  inspect(
    warned.stderr,
    content=(
      #|warning[only-null] at /a: every value here is null, so its type is unknown; typed as Json
      #|  hint: add a sample where it has a value
      #|
    ),
  )
}
