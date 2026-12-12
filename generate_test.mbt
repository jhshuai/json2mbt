///|
/// Generates code for one root named `Root` from the texts, labelled `s0`,
/// `s1` and so on.
fn generate_root(
  texts : Array[String],
  unknown_keys~ : @json2mbt.UnknownKeys = Keep,
  integers~ : @json2mbt.Integers = Smallest,
  maps~ : Array[String] = [],
  tags~ : Array[String] = [],
  formats~ : Bool = true,
) -> @json2mbt.Generated raise @json2mbt.GenerateError {
  let samples = texts.mapi((i, text) => @json2mbt.Sample::new("s\{i}", text))
  @json2mbt.generate(
    [{ name: "Root", samples, }],
    unknown_keys~,
    integers~,
    maps~,
    tags~,
    formats~,
  )
}

///|
/// The names of the types the code defines that are not structs or enums of
/// the samples: those of the formats.
fn format_types(code : String) -> String {
  code
  .split("\n")
  .filter(line => line.has_prefix("pub struct "))
  .map(line => line.to_owned())
  .collect()
  .join("\n")
}

///|
/// The struct and enum definitions of the code, without the implementations
/// and the helpers: the part that shows which types were inferred.
fn structs(code : String) -> String {
  let out = StringBuilder()
  let mut inside = false
  for line in code.split("\n") {
    if line.has_prefix("pub(all) struct") || line.has_prefix("pub(all) enum") {
      inside = true
    }
    if inside {
      out.write_string(line.to_owned())
      out.write_char('\n')
    }
    // A tuple struct ends where it starts.
    if inside &&
      (line == "}" || (!line.has_prefix(" ") && line.has_suffix(")"))) {
      inside = false
      out.write_char('\n')
    }
  }
  out.to_string()
}

///|
/// The diagnostics of a failed generation, one per line.
fn errors_of(texts : Array[String]) -> String {
  try generate_root(texts) catch {
    GenerateError(found) => found.map(d => d.to_string()).join("\n")
  } noraise {
    _ => "no error"
  }
}

///|
fn warnings_of(texts : Array[String]) -> String raise {
  generate_root(texts).warnings.map(d => d.to_string()).join("\n")
}

///|
test "required, optional, nullable and both" {
  let generated = generate_root([
    (
      #|{"id": 1, "name": "a", "note": null, "tag": "x", "both": 1}
    ),
    (
      #|{"id": 2, "name": "b", "note": "n", "both": null}
    ),
    (
      #|{"id": 3, "name": "c", "note": null}
    ),
  ])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Root {
      #|  id : Int32
      #|  name : String
      #|  /// `None` when the value is null.
      #|  note : String?
      #|  /// `None` when the key is missing.
      #|  tag : String?
      #|  /// `None` when the key is missing, `Some(None)` when it is null.
      #|  both : Int32??
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|
    ),
  )
  inspect(generated.warnings.length(), content="0")
}

///|
test "integer boundaries" {
  let int32 = (text : String) => {
    structs(generate_root(["{\"n\": \{text}}"]).code).contains("n : Int32")
  }
  let int64 = (text : String) => {
    structs(generate_root(["{\"n\": \{text}}"]).code).contains("n : Int64")
  }
  assert_true(int32("2147483647"))
  assert_true(int32("-2147483648"))
  assert_true(int32("-0"))
  assert_true(int64("2147483648"))
  assert_true(int64("-2147483649"))
  assert_true(int64("9007199254740993"))
  assert_true(int64("9223372036854775807"))
  assert_true(int64("-9223372036854775808"))
  // Beyond Int64: kept as Json, with a warning, rather than rounded.
  let beyond = generate_root(["{\"n\": 9223372036854775808}"])
  assert_true(structs(beyond.code).contains("n : Json"))
  inspect(
    beyond.warnings.map(d => d.to_string()).join("\n"),
    content="warning[integer-out-of-range] at /n: 9223372036854775808 in s0 at /n is beyond Int64; typed as Json, which keeps every digit",
  )
  // One sample beyond Int32 is enough for Int64.
  assert_true(
    structs(generate_root(["{\"n\": 1}", "{\"n\": 3000000000}"]).code).contains(
      "n : Int64",
    ),
  )
  // `AlwaysInt64` widens small integers too.
  assert_true(
    structs(generate_root(["{\"n\": 1}"], integers=AlwaysInt64).code).contains(
      "n : Int64",
    ),
  )
}

///|
test "fractions" {
  let type_of = (text : String) => {
    let code = structs(generate_root(["{\"n\": \{text}}"]).code)
    let line = code.split("\n").find_first(line => line.has_prefix("  n : "))
    line.unwrap().to_owned()
  }
  inspect(type_of("1.0"), content="  n : Double")
  inspect(type_of("1e2"), content="  n : Double")
  inspect(type_of("-0.5E-3"), content="  n : Double")
  inspect(type_of("0.1"), content="  n : Double")
  inspect(type_of("1.5e300"), content="  n : Double")
  // More digits than a Double holds, or beyond its range.
  inspect(type_of("0.10000000000000000001"), content="  n : Json")
  inspect(type_of("1e400"), content="  n : Json")
  inspect(type_of("-1e400"), content="  n : Json")
  // Integers and fractions together give Double ...
  inspect(
    structs(generate_root(["{\"n\": 1}", "{\"n\": 2.5}"]).code).contains(
      "n : Double",
    ),
    content="true",
  )
  // ... unless a Double cannot hold one of the integers.
  let mixed = generate_root(["{\"n\": 9007199254740993}", "{\"n\": 2.5}"])
  assert_true(structs(mixed.code).contains("n : Json"))
  inspect(
    mixed.warnings.map(d => d.to_string()).join("\n"),
    content="warning[inexact-number] at /n: the numbers here have fractions, and a Double cannot hold the integer 9007199254740993 in s0 at /n exactly; typed as Json, which keeps every digit",
  )
}

///|
test "values without a type fall back to Json with a warning" {
  inspect(
    warnings_of([
      (
        #|{"a": null, "b": []}
      ),
      (
        #|{"a": null, "b": []}
      ),
    ]),
    content=(
      #|warning[only-null] at /a: every value here is null, so its type is unknown; typed as Json
      #|  hint: add a sample where it has a value
      #|warning[only-empty-arrays] at /b: every array here is empty, so the type of its items is unknown; typed as Array[Json]
      #|  hint: add a sample where it has items
    ),
  )
}

///|
test "places with several kinds of values become enums" {
  let generated = generate_root([
    (
      #|{"id": 1, "tags": "a", "owner": {"login": "x"}, "v": [[1]], "w": null,
      #| "big": 123456789012345678901234567890}
    ),
    (
      #|{"id": "x-2", "tags": ["a", "b"], "owner": "nobody", "v": 2.5,
      #| "w": [true, {"q": 1}, false], "big": "many"}
    ),
  ])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Root {
      #|  id : Id
      #|  tags : Tags
      #|  owner : Owner
      #|  v : V
      #|  /// `None` when the value is null.
      #|  w : Array[WItem]?
      #|  big : Big
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) enum Id {
      #|  Number(Int32)
      #|  String(String)
      #|}
      #|
      #|pub(all) enum Tags {
      #|  String(String)
      #|  Array(Array[String])
      #|}
      #|
      #|pub(all) enum Owner {
      #|  String(String)
      #|  Object(OwnerObject)
      #|}
      #|
      #|pub(all) struct OwnerObject {
      #|  login : String
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) enum V {
      #|  Number(Double)
      #|  Array(Array[Array[Int32]])
      #|}
      #|
      #|pub(all) enum WItem {
      #|  Bool(Bool)
      #|  Object(WItemObject)
      #|}
      #|
      #|pub(all) struct WItemObject {
      #|  q : Int32
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) enum Big {
      #|  /// Json: an integer in the samples is beyond Int64.
      #|  Number(Json)
      #|  String(String)
      #|}
      #|
      #|
    ),
  )
  // Only the integer beyond Int64 is less precise than it could be.
  inspect(
    generated.warnings.map(d => d.to_string()).join("\n"),
    content=(
      #|warning[integer-out-of-range] at /big: 123456789012345678901234567890 in s0 at /big is beyond Int64; typed as Json, which keeps every digit
    ),
  )
  // The decoder picks the variant by the kind of the JSON value.
  let code = generated.code
  let start = code.find("pub impl @json.FromJson for Id ").unwrap()
  let end = code.find("\n///|\n/// Found at /tags.").unwrap()
  inspect(
    code.unsafe_substring(start~, end~),
    content=(
      #|pub impl @json.FromJson for Id with fn from_json(json, path) {
      #|  match json {
      #|    Number(_, ..) => Number(read_int32()(json, path))
      #|    String(_) => String(read_string()(json, path))
      #|    _ => raise path.error("expected a number or a string")
      #|  }
      #|}
      #|
      #|///|
      #|pub impl @json.ToJson for Id with fn to_json(self) {
      #|  match self {
      #|    Number(value) => write_int32()(value)
      #|    String(value) => write_string()(value)
      #|  }
      #|}
      #|
    ),
  )
}

///|
test "objects whose keys are data become maps" {
  let samples = [
    (
      #|{"rates": {"USD": 1.0, "EUR": 0.92},
      #| "users": {"17": {"name": "a"}, "42": {"name": "b", "admin": true}},
      #| "codes": {"200": "OK"}, "empty": {}, "v": {"1": 2}}
    ),
    (
      #|{"rates": {"JPY": 151.5}, "users": {},
      #| "codes": {"404": "Not Found", "500": null}, "empty": {}, "v": "x"}
    ),
  ]
  let generated = generate_root(samples, maps=["/rates", "/empty"])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Root {
      #|  rates : Map[String, Double]
      #|  users : Map[String, User]
      #|  codes : Map[String, String?]
      #|  empty : Map[String, Json]
      #|  v : V
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) struct User {
      #|  name : String
      #|  /// `None` when the key is missing.
      #|  admin : Bool?
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) enum V {
      #|  String(String)
      #|  Object(Map[String, Int32])
      #|}
      #|
      #|
    ),
  )
  inspect(
    generated.warnings.map(d => d.to_string()).join("\n"),
    content=(
      #|warning[only-empty-objects] at /empty: every object here is empty, so the type of its values is unknown; typed as Map[String, Json]
      #|  hint: add a sample where it has keys
    ),
  )
  assert_true(
    generated.code.contains(
      "    rates: fields.required(\"rates\", read_map(read_double())),\n",
    ),
  )
  // A place given as a map must have objects. The values of the map at
  // /rates are at /rates/*, not under each currency.
  inspect(
    try generate_root(samples, maps=["/nope", "/rates/USD", "/rates"]) catch {
      GenerateError(found) => found.map(d => d.to_string()).join("\n")
    } noraise {
      _ => "no error"
    },
    content=(
      #|error[invalid-map]: "/nope" is given as a map, but no object of the samples is at that place
      #|  hint: give the place as a JSON Pointer from the root, with * for any array index or key of a map, such as /items/*/scores
      #|error[invalid-map]: "/rates/USD" is given as a map, but no object of the samples is at that place
      #|  hint: give the place as a JSON Pointer from the root, with * for any array index or key of a map, such as /items/*/scores
    ),
  )
  // The root itself can be a map.
  let root = generate_root(["{\"a1\": 1, \"b2\": [2]}"], maps=[""])
  inspect(
    structs(root.code),
    content=(
      #|pub(all) struct Root(Map[String, RootItem])
      #|
      #|pub(all) enum RootItem {
      #|  Number(Int32)
      #|  Array(Array[Int32])
      #|}
      #|
      #|
    ),
  )
}

///|
test "a JSON Schema of each root says what its decoder accepts" {
  let generated = generate_root([
    "{\"id\": 1, \"big\": 9007199254740993, \"plan\": null, \"ids\": {\"7\": 2.5}, \"v\": true}",
    "{\"id\": 2, \"big\": 1, \"plan\": {\"name\": \"p\"}, \"ids\": {}, \"v\": \"s\", \"note\": null}",
  ])
  inspect(generated.schemas.keys().collect().join(", "), content="Root")
  inspect(
    generated.schemas["Root"],
    content=(
      #|{
      #|  "$schema": "https://json-schema.org/draft/2020-12/schema",
      #|  "title": "Root",
      #|  "type": "object",
      #|  "properties": {
      #|    "id": {
      #|      "type": "integer",
      #|      "minimum": -2147483648,
      #|      "maximum": 2147483647
      #|    },
      #|    "big": {
      #|      "type": "integer",
      #|      "minimum": -9223372036854775808,
      #|      "maximum": 9223372036854775807
      #|    },
      #|    "plan": {
      #|      "anyOf": [
      #|        {
      #|          "$ref": "#/$defs/Plan"
      #|        },
      #|        {
      #|          "type": "null"
      #|        }
      #|      ]
      #|    },
      #|    "ids": {
      #|      "type": "object",
      #|      "additionalProperties": {
      #|        "type": "number"
      #|      }
      #|    },
      #|    "v": {
      #|      "$ref": "#/$defs/V"
      #|    },
      #|    "note": {
      #|      "description": "Any JSON value: every value in the samples was null."
      #|    }
      #|  },
      #|  "required": [
      #|    "id",
      #|    "big",
      #|    "plan",
      #|    "ids",
      #|    "v"
      #|  ],
      #|  "$defs": {
      #|    "Plan": {
      #|      "type": "object",
      #|      "properties": {
      #|        "name": {
      #|          "type": "string"
      #|        }
      #|      },
      #|      "required": [
      #|        "name"
      #|      ]
      #|    },
      #|    "V": {
      #|      "anyOf": [
      #|        {
      #|          "type": "boolean"
      #|        },
      #|        {
      #|          "type": "string"
      #|        }
      #|      ]
      #|    }
      #|  }
      #|}
      #|
    ),
  )
}

///|
test "the schema of a tagged enum, with unknown keys rejected" {
  let generated = generate_root(
    ["{\"kind\": \"a\", \"x\": [1]}", "{\"kind\": \"b\"}"],
    tags=["/kind"],
    unknown_keys=Reject,
  )
  inspect(
    generated.schemas["Root"],
    content=(
      #|{
      #|  "$schema": "https://json-schema.org/draft/2020-12/schema",
      #|  "title": "Root",
      #|  "anyOf": [
      #|    {
      #|      "$ref": "#/$defs/ARoot"
      #|    },
      #|    {
      #|      "$ref": "#/$defs/BRoot"
      #|    }
      #|  ],
      #|  "$defs": {
      #|    "ARoot": {
      #|      "type": "object",
      #|      "properties": {
      #|        "kind": {
      #|          "const": "a"
      #|        },
      #|        "x": {
      #|          "type": "array",
      #|          "items": {
      #|            "type": "integer",
      #|            "minimum": -2147483648,
      #|            "maximum": 2147483647
      #|          }
      #|        }
      #|      },
      #|      "required": [
      #|        "kind",
      #|        "x"
      #|      ],
      #|      "additionalProperties": false
      #|    },
      #|    "BRoot": {
      #|      "type": "object",
      #|      "properties": {
      #|        "kind": {
      #|          "const": "b"
      #|        }
      #|      },
      #|      "required": [
      #|        "kind"
      #|      ],
      #|      "additionalProperties": false
      #|    }
      #|  }
      #|}
      #|
    ),
  )
  // Unknown keys kept, and so an object with another string at the key.
  let kept = generate_root(["{\"kind\": \"a\"}"], tags=["/kind"])
  inspect(
    @json.parse(kept.schemas["Root"]).stringify(),
    content=(
      #|{"$schema":"https://json-schema.org/draft/2020-12/schema","title":"Root","anyOf":[{"$ref":"#/$defs/ARoot"},{"type":"object","properties":{"kind":{"type":"string","not":{"enum":["a"]}}},"required":["kind"]}],"$defs":{"ARoot":{"type":"object","properties":{"kind":{"const":"a"}},"required":["kind"]}}}
    ),
  )
}

///|
test "strings that are all dates and times, dates or UUIDs get their types" {
  let samples = [
    (
      #|{"at": "2024-05-01T12:30:00Z", "on": "2024-05-01", "id": "123e4567-e89b-12d3-a456-426614174000",
      #| "mixed": "2024-05-01", "late": null, "times": ["2024-05-01t12:30:00.5+05:30"],
      #| "byId": {"1": "00000000-0000-0000-0000-000000000000"}, "either": "2024-05-01", "name": "x"}
    ),
    (
      #|{"at": "2024-02-29T23:59:60-05:00", "on": "2000-02-29", "id": "123E4567-E89B-12D3-A456-426614174000",
      #| "mixed": "2024-05-01T12:30:00Z", "late": "2024-05-01", "times": [], "byId": {}, "either": 7,
      #| "name": "2024-05-01x"}
    ),
  ]
  let generated = generate_root(samples)
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Root {
      #|  at : DateTime
      #|  on : Date
      #|  id : Uuid
      #|  mixed : String
      #|  /// `None` when the value is null.
      #|  late : Date?
      #|  times : Array[DateTime]
      #|  /// JSON key "byId".
      #|  by_id : Map[String, Uuid]
      #|  either : Either
      #|  name : String
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) enum Either {
      #|  Number(Int32)
      #|  String(Date)
      #|}
      #|
      #|
    ),
  )
  inspect(
    format_types(generated.code),
    content=(
      #|pub struct DateTime {
      #|pub struct Date {
      #|pub struct Uuid {
    ),
  )
  // A date that no month has is no date.
  let plain = generate_root(["{\"on\": \"2023-02-29\"}"])
  inspect(
    structs(plain.code),
    content=(
      #|pub(all) struct Root {
      #|  on : String
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|
    ),
  )
  inspect(format_types(plain.code), content="")
  // Without formats, every string is a String.
  let without = generate_root(samples, formats=false)
  inspect(format_types(without.code), content="")
  assert_true(!without.code.contains("is_date_time"))
}

///|
test "the types of the formats give way to roots, and structs to them" {
  let samples = [
    @json2mbt.Sample::new(
      "s", "{\"at\": \"2024-05-01T12:30:00Z\", \"date\": {\"on\": \"2024-05-01\"}}",
    ),
  ]
  let generated = @json2mbt.generate([{ name: "DateTime", samples, }])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct DateTime {
      #|  at : DateTime2
      #|  date : DateTimeDate
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) struct DateTimeDate {
      #|  on : Date
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|
    ),
  )
  inspect(
    format_types(generated.code),
    content=(
      #|pub struct DateTime2 {
      #|pub struct Date {
    ),
  )
  assert_true(
    generated.code.contains(
      "pub fn DateTime2::parse(text : String) -> DateTime2? {",
    ),
  )
  assert_true(
    generated.code.contains(
      "pub impl @json.FromJson for DateTime with fn from_json",
    ),
  )
}

///|
test "the schema of a string in a format has the format and a pattern" {
  let generated = generate_root(["{\"on\": \"2024-05-01\"}"])
  inspect(
    @json.parse(generated.schemas["Root"]).stringify(),
    content=(
      #|{"$schema":"https://json-schema.org/draft/2020-12/schema","title":"Root","type":"object","properties":{"on":{"type":"string","format":"date","pattern":"^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$"}},"required":["on"]}
    ),
  )
}

///|
/// Generates `Root` from the samples, widening the schema `saved`.
fn widen_root(
  texts : Array[String],
  saved : String,
  unknown_keys~ : @json2mbt.UnknownKeys = Keep,
  tags~ : Array[String] = [],
) -> @json2mbt.Generated raise @json2mbt.GenerateError {
  let samples = texts.mapi((i, text) => @json2mbt.Sample::new("new\{i}", text))
  @json2mbt.generate(
    [{ name: "Root", samples, }],
    unknown_keys~,
    tags~,
    widen=Map([("Root", { label: "root.schema.json", text: saved, })]),
  )
}

///|
test "widening: a schema and new samples give types that fit both" {
  let earlier = generate_root([
    (
      #|{"id": 1, "name": "a", "tags": ["x"], "at": "2024-05-01T12:30:00Z",
      #| "plan": {"name": "pro"}, "seen": null, "list": [], "v": true}
    ),
  ])
  let widened = widen_root(
    [
      (
        #|{"id": 3000000000, "tags": [], "at": "yesterday", "plan": null,
        #| "seen": "2024-05-01", "list": [1], "v": "x", "score": 1.5}
      ),
    ],
    earlier.schemas["Root"],
  )
  inspect(
    structs(widened.code),
    content=(
      #|pub(all) struct Root {
      #|  id : Int64
      #|  /// `None` when the key is missing.
      #|  name : String?
      #|  tags : Array[String]
      #|  at : String
      #|  /// `None` when the value is null.
      #|  plan : Plan?
      #|  /// `None` when the value is null.
      #|  seen : Date?
      #|  list : Array[Int32]
      #|  v : V
      #|  /// `None` when the key is missing.
      #|  score : Double?
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) struct Plan {
      #|  name : String
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) enum V {
      #|  Bool(Bool)
      #|  String(String)
      #|}
      #|
      #|
    ),
  )
  // Only the new sample is in the test file.
  inspect(widened.tests.contains("Root: new0"), content="true")
  inspect(widened.tests.contains("Root: s0"), content="false")
}

///|
test "widening: a schema alone gives its code and schema again" {
  let samples = [
    (
      #|{"events": [{"type": "push", "size": 1, "at": "2024-05-01"},
      #|            {"type": "watch", "by": {"id": 9007199254740993}}],
      #| "rates": {"1": 1.5, "2": null}, "empty": {}, "none": [], "only": null,
      #| "huge": 123456789012345678901234567890, "fine": 0.1000000000000000000001,
      #| "mixed": [1, "a", [true], {"k": 1}], "u": "123e4567-e89b-12d3-a456-426614174000",
      #| "names": {"usd": "dollar"}}
    ),
    (
      #|{"events": [], "rates": {}, "empty": {}, "none": [], "only": null,
      #| "huge": 1, "fine": 2, "mixed": [2.5], "u": "123e4567-e89b-12d3-a456-426614174000",
      #| "names": {"eur": "euro"}, "late": 1}
    ),
  ]
  for unknown_keys in [@json2mbt.UnknownKeys::Keep, Reject] {
    let samples = samples.mapi((i, text) => @json2mbt.Sample::new("s\{i}", text))
    let first = @json2mbt.generate(
      [{ name: "Root", samples, }],
      unknown_keys~,
      maps=["/names"],
      tags=["/events/*/type"],
    )
    let again = @json2mbt.generate(
      [{ name: "Root", samples: [], }],
      unknown_keys~,
      widen=Map([
        ("Root", { label: "root.schema.json", text: first.schemas["Root"], }),
      ]),
    )
    assert_true(again.code == first.code)
    assert_true(again.schemas["Root"] == first.schemas["Root"])
  }
}

///|
test "widening: a map of the schema that new samples make Json" {
  let earlier = generate_root(["{\"m\": {\"1\": 2}}"])
  let widened = widen_root(
    ["{\"m\": 123456789012345678901234567890}"],
    earlier.schemas["Root"],
  )
  inspect(
    structs(widened.code),
    content=(
      #|pub(all) struct Root {
      #|  m : M
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) enum M {
      #|  /// Json: an integer in the samples is beyond Int64.
      #|  Number(Json)
      #|  Object(Map[String, Int32])
      #|}
      #|
      #|
    ),
  )
}

///|
test "widening: integers of Int64 and new fractions are Json" {
  let earlier = generate_root(["{\"n\": 3000000000}"])
  let widened = widen_root(["{\"n\": 1.5}"], earlier.schemas["Root"])
  inspect(
    widened.warnings.map(w => w.to_string()).join("\n"),
    content=(
      #|warning[inexact-number] at /n: the numbers here have fractions, and the integers of Int64 that root.schema.json has here may be beyond what a Double holds; typed as Json, which keeps every digit
    ),
  )
}

///|
/// The errors of widening the schema `saved` with a sample.
fn widen_error(
  saved : String,
  unknown_keys~ : @json2mbt.UnknownKeys = Keep,
  tags~ : Array[String] = [],
) -> String {
  try {
    let _ = widen_root(["{\"a\": 1}"], saved, unknown_keys~, tags~)
    "written"
  } catch {
    GenerateError(diagnostics) => diagnostics.map(d => d.to_string()).join("\n")
  }
}

///|
test "widening: what json2mbt cannot read in a schema" {
  let dialect = "\"$schema\": \"https://json-schema.org/draft/2020-12/schema\""
  inspect(
    widen_error("{\n  \"type\": \"object\",\n}"),
    content=(
      #|error[invalid-json] root.schema.json:3:1: invalid character '}'
    ),
  )
  inspect(
    widen_error("{\"type\": \"object\"}"),
    content=(
      #|error[invalid-schema] root.schema.json: this is not a JSON Schema that json2mbt wrote: it has no "$schema": "https://json-schema.org/draft/2020-12/schema"
      #|  hint: give a file that json2mbt wrote with --schema
    ),
  )
  inspect(
    widen_error(
      "{\{dialect}, \"type\": \"object\", \"properties\": {\"a\": {\"type\": \"date\"}}}",
    ),
    content=(
      #|error[invalid-schema] root.schema.json at /properties/a: json2mbt does not write the type "date"
      #|  hint: give a file that json2mbt wrote with --schema, unchanged
    ),
  )
  inspect(
    widen_error(
      "{\{dialect}, \"type\": \"object\", \"properties\": {\"a\": {\"$ref\": \"#/$defs/A\"}}, \"$defs\": {\"A\": {\"type\": \"object\", \"properties\": {\"b\": {\"$ref\": \"#/$defs/A\"}}}}}",
    ),
    content=(
      #|error[invalid-schema] root.schema.json at /$defs/A/properties/b: the definition "A" refers to itself, which json2mbt does not write
      #|  hint: give a file that json2mbt wrote with --schema, unchanged
    ),
  )
  let rejecting = generate_root(["{\"a\": 1}"], unknown_keys=Reject).schemas["Root"]
  inspect(
    widen_error(rejecting),
    content=(
      #|error[invalid-schema] root.schema.json at the root: the objects here rejected unknown keys when the schema was written
      #|  hint: give --reject-unknown-keys again
    ),
  )
  let tagged = generate_root(["{\"a\": 1, \"t\": \"x\"}"], tags=["/t"]).schemas["Root"]
  inspect(
    widen_error(tagged, tags=["/a"]),
    content=(
      #|error[invalid-schema] root.schema.json at the root: the objects here were told apart by "t" when the schema was written, not by "a"
      #|  hint: give the key that tells them apart as then
    ),
  )
  let unknown = try {
    let _ = @json2mbt.generate(
      [{ name: "Root", samples: [@json2mbt.Sample::new("s", "1")], }],
      widen=Map([("Other", { label: "other.schema.json", text: "{}", })]),
    )
    "written"
  } catch {
    GenerateError(diagnostics) => diagnostics.map(d => d.to_string()).join("\n")
  }
  inspect(
    unknown,
    content=(
      #|error[invalid-schema] other.schema.json: the schema is given to widen "Other", but no root has that name
    ),
  )
  // A broken sample and a broken schema are reported at once.
  let both = try {
    let _ = widen_root(["[1, 2"], "{\"type\": \"object\"}")
    "written"
  } catch {
    GenerateError(diagnostics) => diagnostics.map(d => d.to_string()).join("\n")
  }
  inspect(
    both,
    content=(
      #|error[invalid-schema] root.schema.json: this is not a JSON Schema that json2mbt wrote: it has no "$schema": "https://json-schema.org/draft/2020-12/schema"
      #|  hint: give a file that json2mbt wrote with --schema
      #|error[invalid-json] new0: unexpected end of file
    ),
  )
}

///|
test "JSON Lines: every line that is not blank is a sample" {
  // A byte order mark, CRLF line ends and blank lines are all skipped.
  let text = "\u{FEFF}{\"n\": 1}\r\n\r\n \t\n{\"n\": 2.5, \"s\": \"x\"}\n"
  let generated = @json2mbt.generate([
    {
      name: "Event",
      samples: [@json2mbt.Sample::new("events.jsonl", text, json_lines=true)],
    },
  ])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Event {
      #|  n : Double
      #|  /// `None` when the key is missing.
      #|  s : String?
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|
    ),
  )
  let tests = generated.tests
    .split("\n")
    .filter(line => line.has_prefix("test "))
    .map(line => line.to_owned())
    .collect()
  inspect(
    tests.join("\n"),
    content=(
      #|test "Event: events.jsonl:1" {
      #|test "Event: events.jsonl:4" {
    ),
  )
}

///|
test "JSON Lines: errors are at the line and column of the file" {
  let errors = (text : String, json_lines : Bool) => {
    let sample = @json2mbt.Sample::new("e.jsonl", text, json_lines~)
    try @json2mbt.generate([{ name: "Event", samples: [sample], }]) catch {
      GenerateError(found) => found.map(d => d.to_string()).join("\n")
    } noraise {
      _ => "no error"
    }
  }
  inspect(
    errors(
      "{\"a\": 1}\n{\"a\":\r\n[1, 2] x\n{\"a\": 1, \"a\": 2}\n" +
      "[".repeat(130) +
      "]".repeat(130),
      true,
    ),
    content=(
      #|error[invalid-json] e.jsonl:2:6: unexpected end of the line
      #|  hint: in JSON Lines, every value is on a line of its own
      #|error[invalid-json] e.jsonl:3:8: invalid character 'x'
      #|error[duplicate-key] e.jsonl:4:10: the key "a" appears twice in one object
      #|  hint: keep one of them; readers of JSON disagree on which one counts, and a struct has room for one
      #|error[too-deep] e.jsonl:5: arrays and objects are nested more than 128 levels deep
    ),
  )
  // A file of one value read as JSON Lines: a line is not a value.
  let pretty = "[\n" + "  {\"a\": \"é\"},\n".repeat(30) + "  1\n]\n"
  let found = errors(pretty, true)
    .split("\n")
    .map(line => line.to_owned())
    .collect()
  inspect(
    [found[0], found[1], found[2], found.length().to_string()].join("\n") +
    "\n" +
    found[found.length() - 2] +
    "\n" +
    found[found.length() - 1],
    content=(
      #|error[invalid-json] e.jsonl:1:2: unexpected end of the line
      #|  hint: in JSON Lines, every value is on a line of its own
      #|error[invalid-json] e.jsonl:2:13: invalid character ','
      #|23
      #|error[invalid-json] e.jsonl: more lines are not JSON; only the first 20 are shown
      #|  hint: JSON Lines has a whole JSON value on each line; a file of one value is read without --lines
    ),
  )
  inspect(
    errors("\n \r\n", true),
    content=(
      #|error[no-samples] e.jsonl: there is no JSON value in it
      #|  hint: JSON Lines has a JSON value on each line
    ),
  )
  // Values on lines of a sample that is not read as JSON Lines.
  inspect(
    errors("{\"a\": 1}\n{\"a\": 2}\n", false),
    content=(
      #|error[invalid-json] e.jsonl:2:1: invalid character '{'
      #|  hint: it has a JSON value on each line, which is JSON Lines; read it as such, with --lines or as a file named *.jsonl
    ),
  )
  inspect(
    type_name_for_items(["github-events", "log", "people", "data"]),
    content="GithubEvent LogItem Person DataItem",
  )
}

///|
fn type_name_for_items(texts : Array[String]) -> String {
  texts.map(text => @json2mbt.type_name_for(text, item=true)).join(" ")
}

///|
test "objects told apart by a key become an enum with a struct each" {
  let events =
    #|{"events": [
    #|  {"type": "push", "id": 1, "commits": [{"sha": "a1"}]},
    #|  {"type": "watch", "id": 2, "action": "started"},
    #|  {"type": "push", "id": 3, "commits": [], "forced": true}
    #|]}
  let generated = generate_root([events], tags=["/events/*/type"])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Root {
      #|  events : Array[Event]
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) enum Event {
      #|  /// "type" is "push".
      #|  Push(PushEvent)
      #|  /// "type" is "watch".
      #|  Watch(WatchEvent)
      #|  /// Any other string at "type": the object as it is.
      #|  Other(Json)
      #|}
      #|
      #|pub(all) struct PushEvent {
      #|  id : Int32
      #|  commits : Array[Commit]
      #|  /// `None` when the key is missing.
      #|  forced : Bool?
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) struct Commit {
      #|  sha : String
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) struct WatchEvent {
      #|  id : Int32
      #|  action : String
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|
    ),
  )
  // The enum reads the string, and the struct checks it again and writes it.
  let code = generated.code
  let start = code.find("pub impl @json.FromJson for Event ").unwrap()
  let end = code.find("\n///|\npub impl @json.ToJson for PushEvent").unwrap()
  inspect(
    code.unsafe_substring(start~, end~),
    content=(
      #|pub impl @json.FromJson for Event with fn from_json(json, path) {
      #|  match tag_of("type")(json, path) {
      #|    "push" => Push(read_value()(json, path))
      #|    "watch" => Watch(read_value()(json, path))
      #|    _ => Other(json)
      #|  }
      #|}
      #|
      #|///|
      #|pub impl @json.ToJson for Event with fn to_json(self) {
      #|  match self {
      #|    Push(value) => write_value()(value)
      #|    Watch(value) => write_value()(value)
      #|    Other(value) => value
      #|  }
      #|}
      #|
      #|///|
      #|/// Found at /events/*, where "type" is "push".
      #|#derive(Eq, Debug)
      #|pub(all) struct PushEvent {
      #|  id : Int32
      #|  commits : Array[Commit]
      #|  /// `None` when the key is missing.
      #|  forced : Bool?
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|///|
      #|pub impl @json.FromJson for PushEvent with fn from_json(json, path) {
      #|  let fields = ObjectReader::new(json, path)
      #|  fields.required("type", read_tag("push"))
      #|  {
      #|    id: fields.required("id", read_int32()),
      #|    commits: fields.required("commits", read_array(read_value())),
      #|    forced: fields.optional("forced", read_bool()),
      #|    extra: fields.rest(),
      #|  }
      #|}
      #|
    ),
  )
  // With unknown keys rejected, so are unknown strings.
  let strict = generate_root(
    [events],
    tags=["/events/*/type"],
    unknown_keys=Reject,
  )
  assert_true(
    strict.code.contains(
      "    _ => raise path.error(\"unknown value of \\\"type\\\"\")\n",
    ),
  )
  assert_false(strict.code.contains("Other"))
}

///|
test "variants are named after their strings, and roots can be told apart" {
  let generated = generate_root(
    [
      "{\"kind\": \"push\", \"a\": 1}", "{\"kind\": \"Push\", \"b\": 1}", "{\"kind\": \"Some\"}",
      "{\"kind\": \"other\"}", "{\"kind\": \"\"}",
    ],
    tags=["/kind"],
  )
  let variants = generated.code
    .split("\n")
    .filter(line => {
      line.has_prefix("  ") && line.has_suffix(")") && !line.contains(":")
    })
    .take(6)
    .map(line => line.to_owned())
    .collect()
  inspect(
    variants.join("\n"),
    content=(
      #|  Push(PushRoot)
      #|  Push2(Push2Root)
      #|  Some2(Some2Root)
      #|  Other2(Other2Root)
      #|  Object(ObjectRoot)
      #|  Other(Json)
    ),
  )
  // The structs of the variants are at one place, which is warned about once.
  let nulls = generate_root(
    ["{\"k\": \"a\", \"n\": null}", "{\"k\": \"b\", \"n\": null}"],
    tags=["/k"],
  )
  inspect(
    nulls.warnings.map(d => d.to_string()).join("\n"),
    content=(
      #|warning[only-null] at /n: every value here is null, so its type is unknown; typed as Json
      #|  hint: add a sample where it has a value
    ),
  )
  // A place with objects and other values is an enum by kind whose Object
  // variant is told apart by the key.
  let mixed = generate_root(["{\"v\": {\"t\": \"a\"}}", "{\"v\": \"s\"}"], tags=[
    "/v/t",
  ])
  assert_true(mixed.code.contains("  Object(VObject)\n"))
  assert_true(mixed.code.contains("pub(all) enum VObject {\n"))
}

///|
test "places given to tell objects apart are checked" {
  let errors = (texts : Array[String], tags : Array[String]) => {
    try generate_root(texts, tags~) catch {
      GenerateError(found) => found.map(d => d.to_string()).join("\n")
    } noraise {
      _ => "no error"
    }
  }
  inspect(
    errors(["{\"e\": [{\"type\": \"a\"}, {\"id\": 1}]}"], ["/e/*/type"]),
    content=(
      #|error[invalid-tag] s0 at /e/1: the objects here are told apart by "type", but this one has no string there
      #|  hint: give a place where every object has a string at the key
    ),
  )
  inspect(
    errors(["{\"e\": 1}"], ["type", "/e/type", "/x/a", "/x/b"]),
    content=(
      #|error[invalid-tag]: "type" is not a JSON Pointer to a key
      #|  hint: give the key as a JSON Pointer from the root, with * for any array index or key of a map, such as /events/*/type
      #|error[invalid-tag]: two keys are given to tell apart the objects at /x
      #|  hint: give one key for each place
    ),
  )
  inspect(
    errors(["{\"e\": 1}"], ["/e/type", "/a~1b/c~0d"]),
    content=(
      #|error[invalid-tag]: "/e/type" is given to tell objects apart, but no object of the samples is at that place
      #|  hint: give the key as a JSON Pointer from the root, with * for any array index or key of a map, such as /events/*/type
      #|error[invalid-tag]: "/a~1b/c~0d" is given to tell objects apart, but no object of the samples is at that place
      #|  hint: give the key as a JSON Pointer from the root, with * for any array index or key of a map, such as /events/*/type
    ),
  )
  // Objects told apart as the values of a map are not supported yet.
  inspect(
    errors(["{\"m\": {\"1\": {\"t\": \"a\"}}}"], ["/m/*/t"]),
    content=(
      #|error[invalid-tag] at /m/*: the objects here are told apart by a key in some places and not in others, which json2mbt cannot type
      #|  hint: a place told apart with --tag cannot be the values of a map yet
    ),
  )
}

///|
test "enums of the same variants are one enum, and a root can be one" {
  let generated = @json2mbt.generate([
    {
      name: "Pair",
      samples: [
        @json2mbt.Sample::new("a", "{\"a\": 1, \"b\": \"x\"}"),
        @json2mbt.Sample::new("b", "{\"a\": \"y\", \"b\": 2}"),
      ],
    },
    {
      name: "Scalar",
      samples: [
        @json2mbt.Sample::new("c", "1"),
        @json2mbt.Sample::new("d", "\"x\""),
      ],
    },
    {
      name: "Maybe",
      samples: [
        @json2mbt.Sample::new("e", "1"),
        @json2mbt.Sample::new("f", "null"),
        @json2mbt.Sample::new("g", "[2]"),
      ],
    },
  ])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Pair {
      #|  a : A
      #|  b : A
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) enum Scalar {
      #|  Number(Int32)
      #|  String(String)
      #|}
      #|
      #|pub(all) struct Maybe(MaybeValue?)
      #|
      #|pub(all) enum A {
      #|  Number(Int32)
      #|  String(String)
      #|}
      #|
      #|pub(all) enum MaybeValue {
      #|  Number(Int32)
      #|  Array(Array[Int32])
      #|}
      #|
      #|
    ),
  )
}

///|
test "arrays" {
  let generated = generate_root([
    (
      #|{"matrix": [[1, 2], [3]], "maybe": [1, null], "people": [{"name": "a"}]}
    ),
  ])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Root {
      #|  matrix : Array[Array[Int32]]
      #|  maybe : Array[Int32?]
      #|  people : Array[Person]
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) struct Person {
      #|  name : String
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|
    ),
  )
}

///|
test "a root that is not an object becomes a tuple struct" {
  let generated = @json2mbt.generate([
    {
      name: "Issues",
      samples: [
        @json2mbt.Sample::new("a", "[{\"id\": 1}, {\"id\": 2, \"x\": true}]"),
      ],
    },
    { name: "Count", samples: [@json2mbt.Sample::new("b", "42")], },
  ])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Issues(Array[Issue])
      #|
      #|pub(all) struct Count(Int32)
      #|
      #|pub(all) struct Issue {
      #|  id : Int32
      #|  /// `None` when the key is missing.
      #|  x : Bool?
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|
    ),
  )
}

///|
test "objects of the same shape share a struct" {
  let generated = generate_root([
    (
      #|{"author": {"login": "a", "id": 1}, "reviewers": [{"id": 2, "login": "b"}], "bot": {"login": "c"}}
    ),
  ])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Root {
      #|  author : Author
      #|  reviewers : Array[Author]
      #|  bot : Bot
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) struct Author {
      #|  login : String
      #|  id : Int32
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|pub(all) struct Bot {
      #|  login : String
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra : Map[String, Json]
      #|}
      #|
      #|
    ),
  )
}

///|
test "keys that are not MoonBit names" {
  let generated = generate_root([
    (
      #|{"type": 1, "404": 2, "htmlURL": 3, "foo_bar": 4, "fooBar": 5, "extra": 6, "名前": 7, "": 8, "a\"b\\c\n": 9, "self": 10}
    ),
  ])
  inspect(
    structs(generated.code),
    content=(
      #|pub(all) struct Root {
      #|  /// JSON key "type".
      #|  type_ : Int32
      #|  /// JSON key "404".
      #|  _404 : Int32
      #|  /// JSON key "htmlURL".
      #|  html_url : Int32
      #|  foo_bar : Int32
      #|  /// JSON key "fooBar".
      #|  foo_bar_2 : Int32
      #|  extra : Int32
      #|  /// JSON key "名前".
      #|  field : Int32
      #|  /// JSON key "".
      #|  field_2 : Int32
      #|  /// JSON key "a\"b\\c\n".
      #|  a_b_c : Int32
      #|  self : Int32
      #|  /// Keys that no sample had, with their values. A key that is also a
      #|  /// field above is left out when encoding.
      #|  extra_2 : Map[String, Json]
      #|}
      #|
      #|
    ),
  )
  // The keys themselves are written exactly.
  assert_true(
    generated.code.contains(
      (
        #|fields.required("a\"b\\c\n", read_int32())
      ),
    ),
  )
  assert_true(
    generated.code.contains("fields.required(\"名前\", read_int32())"),
  )
}

///|
test "struct names that are taken get the name of their parent" {
  let generated = generate_root([
    (
      #|{"owner": {"id": 1}, "repo": {"owner": {"login": "x"}}, "string": {"a": 1}, "root": {"b": 2}}
    ),
  ])
  inspect(
    structs(generated.code)
    .split("\n")
    .filter(line => line.has_prefix("pub(all)"))
    .map(line => line.to_owned())
    .collect()
    .join("\n"),
    content=(
      #|pub(all) struct Root {
      #|pub(all) struct Owner {
      #|pub(all) struct Repo {
      #|pub(all) struct RepoOwner {
      #|pub(all) struct RootString {
      #|pub(all) struct RootRoot {
    ),
  )
}

///|
test "rejecting unknown keys" {
  let generated = generate_root(["{\"a\": 1}"], unknown_keys=Reject)
  assert_false(generated.code.contains("extra"))
  assert_true(generated.code.contains("  fields.end()\n"))
  assert_true(generated.code.contains("fn ObjectReader::end"))
  assert_false(generated.code.contains("fn ObjectReader::rest"))
}

///|
test "only the helpers in use are written" {
  let code = generate_root(["{\"a\": \"x\"}"]).code
  assert_true(code.contains("fn read_string()"))
  assert_false(code.contains("fn read_int32()"))
  assert_false(code.contains("fn ObjectReader::optional"))
  assert_false(code.contains("fn read_array"))
  assert_false(code.contains("fn parse_int64_literal"))
}

///|
test "output does not depend on anything but the input" {
  let texts = [
    (
      #|{"b": [1, 2.5], "a": {"x": null, "y": [true]}, "c": "z"}
    ),
    "{\"a\": {\"x\": 1, \"y\": []}, \"c\": \"w\", \"d\": 9223372036854775807}",
  ]
  let first = generate_root(texts)
  let second = generate_root(texts)
  assert_eq(first.code, second.code)
  assert_eq(first.tests, second.tests)
}

///|
test "broken samples are rejected, every one of them" {
  inspect(
    errors_of([
      (
        #|{"id": 1,
        #|  "id": 2}
      ),
      "[1, 2,]",
      "{\"a\": tru}",
      "",
      "{\"a\": 1} x",
    ]),
    content=(
      #|error[duplicate-key] s0:2:3: the key "id" appears twice in one object
      #|  hint: keep one of them; readers of JSON disagree on which one counts, and a struct has room for one
      #|error[invalid-json] s1:1:7: invalid character ']'
      #|error[invalid-json] s2:1:10: invalid character '}'
      #|error[invalid-json] s3: unexpected end of file
      #|error[invalid-json] s4:1:10: invalid character 'x'
    ),
  )
}

///|
test "nesting depth" {
  let deep = (depth : Int32) => "[".repeat(depth) + "]".repeat(depth)
  inspect(errors_of([deep(128)]), content="no error")
  inspect(errors_of(["{\"a\": " + deep(127) + "}"]), content="no error")
  inspect(
    errors_of([deep(129), deep(100000)]),
    content=(
      #|error[too-deep] s0: arrays and objects are nested more than 128 levels deep
      #|error[too-deep] s1: arrays and objects are nested more than 128 levels deep
    ),
  )
}

///|
test "a byte order mark is not part of the value" {
  let generated = generate_root(["\u{FEFF}{\"a\": 1}"])
  assert_true(structs(generated.code).contains("a : Int32"))
}

///|
test "root names" {
  let errors = (names : Array[String]) => {
    let roots = names.map(name => @json2mbt.Root::{
      name,
      samples: [@json2mbt.Sample::new("x", "1")],
    })
    try @json2mbt.generate(roots) catch {
      GenerateError(found) => found.map(d => d.to_string()).join("\n")
    } noraise {
      _ => "no error"
    }
  }
  inspect(errors(["Issue", "Issue_2", "A1"]), content="no error")
  inspect(
    errors(["issue", "String", "A-B", "Issue", "Issue"]),
    content=(
      #|error[invalid-name]: "issue" cannot name a struct
      #|  hint: use an uppercase ASCII letter, then ASCII letters, digits or underscores, and not the name of a builtin type such as String or Json
      #|error[invalid-name]: "String" cannot name a struct
      #|  hint: use an uppercase ASCII letter, then ASCII letters, digits or underscores, and not the name of a builtin type such as String or Json
      #|error[invalid-name]: "A-B" cannot name a struct
      #|  hint: use an uppercase ASCII letter, then ASCII letters, digits or underscores, and not the name of a builtin type such as String or Json
      #|error[invalid-name]: two roots are named "Issue"
      #|  hint: give every root a name of its own
    ),
  )
  inspect(
    try @json2mbt.generate([]) catch {
      GenerateError(found) => found.map(d => d.to_string()).join("\n")
    } noraise {
      _ => "no error"
    },
    content=(
      #|error[no-samples]: there is nothing to generate
      #|  hint: give at least one sample
    ),
  )
  inspect(@json2mbt.type_name_for("github-issue.v2"), content="GithubIssueV2")
}

///|
test "the test file holds every sample" {
  let generated = generate_root(["{\"a\": 1.50}", "{\"a\": 2}"])
  inspect(
    generated.tests.split("\n///|\n/// Decodes").next().unwrap(),
    content=(
      #|// Code generated by json2mbt. DO NOT EDIT.
      #|// Every sample goes through the generated code and must come back unchanged.
      #|
      #|///|
      #|test "Root: s0" {
      #|  let text =
      #|    #|{
      #|    #|  "a": 1.50
      #|    #|}
      #|  let _ : Root = round_trip(text)
      #|}
      #|
      #|///|
      #|test "Root: s1" {
      #|  let text =
      #|    #|{
      #|    #|  "a": 2
      #|    #|}
      #|  let _ : Root = round_trip(text)
      #|}
      #|
    ),
  )
}

///|
test "a long sample is split into constants of the test file" {
  // 10,003 lines once indented: moonc stops at about 16,380 lines in one
  // definition, so the test file holds the sample in two parts.
  let numbers = Array::makei(10001, i => i.to_string())
  let tests = generate_root(["[" + numbers.join(", ") + "]"]).tests
  assert_true(
    tests.contains("let sample_1_part_1 : String =\n  #|[\n  #|  0,\n"),
  )
  assert_true(tests.contains("let sample_1_part_2 : String =\n  #|  9999,\n"))
  assert_false(tests.contains("sample_1_part_3"))
  inspect(
    tests.split("///|\ntest ").collect()[1],
    content=(
      #|"Root: s0" {
      #|  let text = StringBuilder()
      #|  text.write_string(sample_1_part_1)
      #|  text.write_char('\n')
      #|  text.write_string(sample_1_part_2)
      #|  let _ : Root = round_trip(text.to_string())
      #|}
      #|
      #|///|
      #|/// Decodes the JSON text as a `T`, encodes it again, and fails unless the
      #|/// result is the same JSON value.
      #|fn[T : @json.FromJson + @json.ToJson] round_trip(text : String) -> T raise {
      #|  let before = @json.parse(text, preserve_number_repr=true)
      #|  let value : T = @json.from_json(before)
      #|  let after = @json.ToJson::to_json(value)
      #|  if difference(before, after, "") is Some(pointer) {
      #|    fail("the value at \"\{pointer}\" changed: \{after.stringify()}")
      #|  }
      #|  value
      #|}
      #|
      #|///|
      #|/// The first place where `after` differs from `before`: numbers are compared
      #|/// by their exact decimal value, objects without regard to key order.
      #|fn difference(before : Json, after : Json, pointer : String) -> String? {
      #|  match (before, after) {
      #|    (Null, Null) | (True, True) | (False, False) => None
      #|    (Number(_), Number(_)) =>
      #|      if exact_decimal(before.stringify()) == exact_decimal(after.stringify()) {
      #|        None
      #|      } else {
      #|        Some(pointer)
      #|      }
      #|    (String(a), String(b)) => if a == b { None } else { Some(pointer) }
      #|    (Array(a), Array(b)) => {
      #|      if a.length() != b.length() {
      #|        return Some(pointer)
      #|      }
      #|      for i, item in a {
      #|        if difference(item, b[i], "\{pointer}/\{i}") is Some(found) {
      #|          return Some(found)
      #|        }
      #|      }
      #|      None
      #|    }
      #|    (Object(a), Object(b)) => {
      #|      if a.length() != b.length() {
      #|        return Some(pointer)
      #|      }
      #|      for key, value in a {
      #|        guard b.get(key) is Some(other) else { return Some(pointer) }
      #|        let token = key
      #|          .replace_all(old="~", new="~0")
      #|          .replace_all(old="/", new="~1")
      #|        if difference(value, other, "\{pointer}/\{token}") is Some(found) {
      #|          return Some(found)
      #|        }
      #|      }
      #|      None
      #|    }
      #|    _ => Some(pointer)
      #|  }
      #|}
      #|
      #|///|
      #|/// A JSON number as its sign, its digits without leading or trailing zeros,
      #|/// and the power of ten they are multiplied by.
      #|fn exact_decimal(text : String) -> (Bool, String, Int64) {
      #|  let digits = []
      #|  let mut scale = 0L
      #|  let mut in_fraction = false
      #|  let mut in_exponent = false
      #|  let mut exponent = 0L
      #|  let mut exponent_sign = 1L
      #|  for c in text {
      #|    if in_exponent {
      #|      match c {
      #|        '-' => exponent_sign = -1L
      #|        '+' => ()
      #|        _ =>
      #|          if exponent < 1000000000000000L {
      #|            exponent = exponent * 10L + (c.to_int() - '0'.to_int()).to_int64()
      #|          }
      #|      }
      #|    } else {
      #|      match c {
      #|        '-' => ()
      #|        '.' => in_fraction = true
      #|        'e' | 'E' => in_exponent = true
      #|        _ => {
      #|          digits.push(c)
      #|          if in_fraction {
      #|            scale = scale - 1L
      #|          }
      #|        }
      #|      }
      #|    }
      #|  }
      #|  let mut first = 0
      #|  while first < digits.length() && digits[first] == '0' {
      #|    first = first + 1
      #|  }
      #|  let mut last = digits.length()
      #|  while last > first && digits[last - 1] == '0' {
      #|    last = last - 1
      #|    scale = scale + 1L
      #|  }
      #|  if first == last {
      #|    return (false, "0", 0L)
      #|  }
      #|  (
      #|    text.has_prefix("-"),
      #|    String::from_array(digits[first:last]),
      #|    scale + exponent_sign * exponent,
      #|  )
      #|}
      #|
    ),
  )
}

///|
test "a definition too long for moonc is refused" {
  let keys = Array::makei(16001, i => "\"k\{i}\": \{i}")
  inspect(
    errors_of(["{" + keys.join(", ") + "}"]),
    content=(
      #|error[too-large]: a definition of the generated code would take 16008 lines, more than the 16000 that moonc is known to accept: pub(all) struct Root {
      #|  hint: objects with this many distinct keys are not supported yet
    ),
  )
}
