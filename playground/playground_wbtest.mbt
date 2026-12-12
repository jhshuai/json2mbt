///|
/// The answer to the request in `text`.
fn answer_of(text : String) -> Map[String, Json] {
  guard (Some(@json.parse(generate(text))) catch { _ => None })
    is Some(Object(answer)) else {
    abort("the answer is not a JSON object")
  }
  answer
}

///|
/// The answer to a request with `fields`.
fn ask(fields : Map[String, Json]) -> Map[String, Json] {
  answer_of(Json::object(fields).stringify())
}

///|
/// The text of `key` in an answer.
fn text_of(answer : Map[String, Json], key : String) -> String {
  match answer.get(key) {
    Some(String(text)) => text
    Some(Array(items)) =>
      items
      .map(item => {
        guard item is String(text) else { abort("not a string") }
        text
      })
      .join("\n")
    _ => abort("no \{key}")
  }
}

///|
/// The lines of `text` that begin with `prefix`, or with an empty prefix,
/// the declarations of the types in the code.
fn lines_with(text : String, prefix : String) -> String {
  let lines = []
  let mut inside = false
  for line in text.split("\n") {
    if prefix == "" {
      if line.has_prefix("pub(all) struct") || line.has_prefix("pub(all) enum") {
        inside = true
      }
      if inside {
        lines.push(line.to_owned())
      }
      if line == "}" {
        inside = false
      }
    } else if line.has_prefix(prefix) {
      lines.push(line.to_owned())
    }
  }
  lines.join("\n")
}

///|
test "a sample gives code, a test and a schema" {
  let answer = ask({
    "name": "User",
    "samples": "{\"id\": 1, \"at\": \"2024-05-01T12:30:00Z\", \"plan\": null}",
  })
  inspect(
    answer.keys().collect().join(", "),
    content="code, tests, schema, warnings",
  )
  inspect(
    lines_with(text_of(answer, "code"), ""),
    content=(
      #|pub(all) struct User {
      #|  id : Int32
      #|  at : DateTime
      #|  /// Json: every value in the samples was null.
      #|  plan : Json
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
    ),
  )
  inspect(
    lines_with(text_of(answer, "tests"), "test "),
    content=(
      #|test "User: sample.json" {
    ),
  )
  inspect(
    lines_with(text_of(answer, "schema"), "  \"title\""),
    content=(
      #|  "title": "User",
    ),
  )
  inspect(
    text_of(answer, "warnings"),
    content=(
      #|warning[only-null] at /plan: every value here is null, so its type is unknown; typed as Json
      #|  hint: add a sample where it has a value
    ),
  )
}

///|
test "JSON Lines and the options" {
  let answer = ask({
    "name": "Event",
    "samples": "{\"type\": \"push\", \"id\": 1, \"at\": \"2024-05-01\", \"n\": {\"1\": 2}}\n\n{\"type\": \"watch\", \"id\": 2, \"by\": {\"usd\": 1}}\n",
    "lines": true,
    "rejectUnknownKeys": true,
    "int64": true,
    "formats": false,
    "maps": ["/by"],
    "tags": ["/type"],
  })
  inspect(
    lines_with(text_of(answer, "code"), ""),
    content=(
      #|pub(all) enum Event {
      #|  /// "type" is "push".
      #|  Push(PushEvent)
      #|  /// "type" is "watch".
      #|  Watch(WatchEvent)
      #|}
      #|pub(all) struct PushEvent {
      #|  id : Int64
      #|  at : String
      #|  n : Map[String, Int64]
      #|}
      #|pub(all) struct WatchEvent {
      #|  id : Int64
      #|  by : Map[String, Int64]
      #|}
    ),
  )
  inspect(
    lines_with(text_of(answer, "tests"), "test "),
    content=(
      #|test "Event: samples.jsonl:1" {
      #|test "Event: samples.jsonl:3" {
    ),
  )
}

///|
test "a schema of an answer widens with new samples" {
  let first = ask({ "samples": "{\"id\": 1, \"name\": \"a\"}" })
  let widened = ask({
    "samples": "{\"id\": 3000000000}",
    "widen": Json::string(text_of(first, "schema")),
  })
  inspect(
    lines_with(text_of(widened, "code"), ""),
    content=(
      #|pub(all) struct Root {
      #|  id : Int64
      #|  /// `None` when the key is missing.
      #|  name : String?
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
    ),
  )
  // The schema alone gives the same code.
  let again = ask({ "widen": Json::string(text_of(first, "schema")) })
  assert_true(text_of(again, "code") == text_of(first, "code"))
}

///|
test "what json2mbt rejects, and requests that are wrong" {
  let errors = (fields : Map[String, Json]) => text_of(ask(fields), "errors")
  inspect(
    errors({ "samples": "{\"id\": 1, \"id\": 2}" }),
    content=(
      #|error[duplicate-key] sample.json:1:11: the key "id" appears twice in one object
      #|  hint: keep one of them; readers of JSON disagree on which one counts, and a struct has room for one
    ),
  )
  inspect(
    errors({ "samples": " \n" }),
    content=(
      #|error[no-samples]: Root has no samples
      #|  hint: give at least one sample of it
    ),
  )
  inspect(
    errors({ "name": "user", "samples": "1" }),
    content=(
      #|error[invalid-name]: "user" cannot name a struct
      #|  hint: use an uppercase ASCII letter, then ASCII letters, digits or underscores, and not the name of a builtin type such as String or Json
    ),
  )
  inspect(
    errors({ "samples": "1", "widen": "{\"type\": \"integer\"}" }),
    content=(
      #|error[invalid-schema] saved.schema.json: this is not a JSON Schema that json2mbt wrote: it has no "$schema": "https://json-schema.org/draft/2020-12/schema"
      #|  hint: give a file that json2mbt wrote with --schema
    ),
  )
  // A blank name is Root.
  assert_true(text_of(ask({ "samples": "1" }), "code").contains("Root"))
  assert_true(
    text_of(ask({ "name": "  ", "samples": "1" }), "schema").contains(
      "\"title\": \"Root\"",
    ),
  )
  inspect(
    text_of(answer_of("{"), "errors"),
    content=(
      #|the request is not JSON
    ),
  )
  inspect(
    text_of(answer_of("[]"), "errors"),
    content=(
      #|the request is not a JSON object
    ),
  )
  inspect(
    text_of(ask({ "name": 1 }), "errors"),
    content=(
      #|"name" of the request is not a string
    ),
  )
  inspect(
    text_of(ask({ "lines": "yes" }), "errors"),
    content=(
      #|"lines" of the request is not true or false
    ),
  )
  inspect(
    text_of(ask({ "maps": ["/a", 1] }), "errors"),
    content=(
      #|"maps" of the request is not an array of strings
    ),
  )
}
