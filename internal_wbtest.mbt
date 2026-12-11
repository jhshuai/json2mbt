///|
test "exact decimals" {
  let same = (a : String, b : String) => {
    canonical_decimal(a) == canonical_decimal(b)
  }
  assert_true(same("1", "1.0"))
  assert_true(same("1", "1e0"))
  assert_true(same("100", "1e2"))
  assert_true(same("100", "1.00E+2"))
  assert_true(same("0.001", "1e-3"))
  assert_true(same("-0", "0"))
  assert_true(same("-0.0e5", "0"))
  assert_true(same("1.5e+300", "15e299"))
  assert_false(same("1", "-1"))
  assert_false(same("0.1", "0.10000000000000000001"))
  assert_false(same("9007199254740993", "9007199254740992"))
  inspect(canonical_decimal("-12.3400e2"), content="-1234e0")
  inspect(canonical_decimal("0.000"), content="0")
  inspect(
    canonical_decimal("1e999999999999999999999"),
    content=(
      #|1e9999999999999999
    ),
  )
  // Text that is not a number never equals a number.
  inspect(canonical_decimal("\"Infinity\""), content="?\"Infinity\"")
  inspect(canonical_decimal("1e"), content="?1e")
}

///|
test "integer literals and their ranges" {
  assert_true(literal_fits("2147483647", int32_max_digits))
  assert_true(literal_fits("-2147483648", int32_max_digits))
  assert_false(literal_fits("2147483648", int32_max_digits))
  assert_false(literal_fits("-2147483649", int32_max_digits))
  assert_true(literal_fits("-9223372036854775808", int64_max_digits))
  assert_false(literal_fits("9223372036854775808", int64_max_digits))
  assert_false(literal_fits("10000000000000000000", int64_max_digits))
  inspect(increment_digits("199"), content="200")
  inspect(increment_digits("99"), content="100")
  inspect(
    int64_of_literal("-9223372036854775808"),
    content="-9223372036854775808",
  )
  inspect(
    int64_of_literal("9223372036854775807"),
    content="9223372036854775807",
  )
  inspect(int64_of_literal("-0"), content="0")
  assert_true(beyond_double_integers("9007199254740992"))
  assert_false(beyond_double_integers("9007199254740991"))
  assert_false(beyond_double_integers("-9007199254740991"))
}

///|
test "field names" {
  inspect(field_name("htmlUrl"), content="html_url")
  inspect(field_name("HTMLParser"), content="html_parser")
  inspect(field_name("XMLHttpRequest"), content="xml_http_request")
  inspect(field_name("v2Beta"), content="v2_beta")
  inspect(field_name("created-at"), content="created_at")
  inspect(field_name("@type"), content="type_")
  inspect(field_name("match"), content="match_")
  inspect(field_name("Self"), content="self")
  inspect(field_name("2fa"), content="_2fa")
  inspect(field_name("__"), content="field")
  inspect(field_name("Ünïcode"), content="n_code")
}

///|
test "type names" {
  inspect(type_name("pull_request"), content="PullRequest")
  inspect(type_name("HTMLParser"), content="HtmlParser")
  inspect(type_name("2fa"), content="T2fa")
  inspect(type_name("名前"), content="Object")
  inspect(item_seed("labels"), content="label")
  inspect(item_seed("pull_requests"), content="pull_request")
  inspect(item_seed("categories"), content="category")
  inspect(item_seed("branches"), content="branch")
  inspect(item_seed("addresses"), content="address")
  inspect(item_seed("people"), content="person")
  inspect(item_seed("statuses"), content="status")
  inspect(item_seed("Issues"), content="Issue")
  inspect(item_seed("data"), content="data_item")
  inspect(item_seed("status"), content="status_item")
  inspect(item_seed("analysis"), content="analysis_item")
  inspect(valid_root_name("Issue"), content="true")
  inspect(valid_root_name("Json"), content="false")
  inspect(valid_root_name("issue"), content="false")
}

///|
test "layout breaks a group that does not fit, one item per line" {
  let doc = Group(
    "fields.required(",
    [Text("\"key\""), Group("read_array(", [Text("read_value()")], ")")],
    ")",
  )
  let write = (column : Int32) => {
    let out = StringBuilder()
    write_spaces(out, column)
    doc.write(out, column, column)
    out.to_string()
  }
  // 48 columns of text: it fits up to column 32.
  assert_eq(columns(doc.flat()), 48)
  assert_eq(write(32), " ".repeat(32) + doc.flat())
  inspect(
    write(33),
    content=(
      #|                                 fields.required(
      #|                                   "key",
      #|                                   read_array(read_value()),
      #|                                 )
    ),
  )
  inspect(
    string_literal("a\"b\\c\n\u{1}\u{7f}é"),
    content="\"a\\\"b\\\\c\\n\\u{1}\\u{7f}é\"",
  )
}

///|
test "layout of a call: the arguments break first, then the function" {
  // `read_array(read_array(read_value()))(json, path)`: 36 columns for the
  // function, 48 in all.
  let call = Call(
    Group(
      "read_array(",
      [Group("read_array(", [Text("read_value()")], ")")],
      ")",
    ),
    "json, path",
  )
  let write = (column : Int32) => {
    let out = StringBuilder()
    write_spaces(out, column)
    call.write(out, column, column)
    out.to_string()
  }
  assert_eq(write(32), " ".repeat(32) + call.flat())
  inspect(
    write(33),
    content=(
      #|                                 read_array(read_array(read_value()))(
      #|                                   json, path,
      #|                                 )
    ),
  )
  inspect(
    write(45),
    content=(
      #|                                             read_array(
      #|                                               read_array(read_value()),
      #|                                             )(json, path)
    ),
  )
  // A match arm moves its body to the next line before breaking it.
  let out = StringBuilder()
  write_arm(out, 30, Text("Array(_)"), Group("Array(", [call], ")"))
  inspect(
    out.to_string(),
    content=(
      #|                              Array(_) =>
      #|                                Array(
      #|                                  read_array(read_array(read_value()))(
      #|                                    json, path,
      #|                                  ),
      #|                                )
      #|
    ),
  )
}

///|
test "the model of the generated code catches a type that does not fit" {
  let inference = Inference::new(Smallest)
  let json = @json.parse("{\"a\": [1, 2.5]}", preserve_number_repr=true)
  let record = inference.records.length()
  inference.records.push({
    patterns: [""],
    fields: [{ key: "a", ty: Array(Int32), optional: false, name: "a", }],
    root: Some("Root"),
    tag: None,
    name: "Root",
    extra_name: "extra",
  })
  debug_inspect(
    inference.verify(Record(record), json, "s", Keep).map(d => d.to_string()),
    content=(
      #|Some("error[round-trip] s at /a/1: the generated code would not decode this value: expected an integer in the range of Int32\n  hint: this is a bug in json2mbt; please report it with the sample")
    ),
  )
  // A missing required key, and an unknown key when they are rejected.
  debug_inspect(
    inference
    .verify(Record(record), @json.parse("{\"b\": 1}"), "s", Keep)
    .map(d => d.message),
    content=(
      #|Some("the generated code would not decode this value: missing key \"a\"")
    ),
  )
  debug_inspect(
    inference
    .verify(Record(record), @json.parse("{\"a\": [], \"b\": 1}"), "s", Reject)
    .map(d => d.pointer),
    content=(
      #|Some("/b")
    ),
  )
  // An enum takes the kinds of values it has variants for, and no other.
  let union = inference.unions.length()
  inference.unions.push({
    patterns: [""],
    variants: [
      { kind: NumberKind, ty: Int32, },
      { kind: StringKind, ty: String, },
    ],
    root: Some("Root"),
    name: "Root",
  })
  assert_true(
    inference.verify(Union(union), @json.parse("\"x\""), "s", Keep) is None,
  )
  debug_inspect(
    [@json.parse("null"), @json.parse("true"), @json.parse("1.5")].map(json => {
      inference.verify(Union(union), json, "s", Keep).map(d => d.message)
    }),
    content=(
      #|[
      #|  Some("the generated code would not decode this value: expected a number or a string"),
      #|  Some("the generated code would not decode this value: expected a number or a string"),
      #|  Some("the generated code would not decode this value: expected an integer in the range of Int32"),
      #|]
    ),
  )
  // A tagged enum reads the string at its key; an unknown string is kept
  // only when there is a variant `Other`.
  let variant = inference.records.length()
  inference.records.push({
    patterns: [""],
    fields: [{ key: "x", ty: Int32, optional: false, name: "x", }],
    root: None,
    tag: Some(("type", "a")),
    name: "A",
    extra_name: "extra",
  })
  let tagged = inference.tagged.length()
  inference.tagged.push({
    patterns: [""],
    key: "type",
    variants: [{ value: "a", record: variant, name: "A", }],
    other: false,
    root: Some("Root"),
    name: "Root",
  })
  let check = (text : String) => {
    inference
    .verify(Tagged(tagged), @json.parse(text), "s", Keep)
    .map(d => d.pointer + ": " + d.message)
  }
  assert_true(check("{\"type\": \"a\", \"x\": 1}") is None)
  debug_inspect(
    [
      check("{\"type\": \"b\"}"),
      check("{\"x\": 1}"),
      check("{\"type\": \"a\"}"),
    ],
    content=(
      #|[
      #|  Some("/type: the generated code would not decode this value: unknown value of \"type\""),
      #|  Some(": the generated code would not decode this value: expected an object with a string \"type\""),
      #|  Some(": the generated code would not decode this value: missing key \"x\""),
      #|]
    ),
  )
  inference.tagged[tagged] = { ..inference.tagged[tagged], other: true, }
  assert_true(check("{\"type\": \"b\", \"y\": [1]}") is None)
  // Any key goes into a map, also when unknown keys are rejected.
  assert_true(
    inference.verify(
      MapOf(Int32),
      @json.parse("{\"x\": 1, \"y\": 2}"),
      "s",
      Reject,
    )
    is None,
  )
  debug_inspect(
    inference
    .verify(MapOf(Int32), @json.parse("{\"x\": 1, \"y\": \"z\"}"), "s", Keep)
    .map(d => d.pointer),
    content=(
      #|Some("/y")
    ),
  )
  // Int64 keeps every digit; Double rounds, which `difference` sees.
  let big = @json.parse("9007199254740993", preserve_number_repr=true)
  assert_true(inference.verify(Int64, big, "s", Keep) is None)
  debug_inspect(
    inference.verify(Double, big, "s", Keep).map(d => d.message),
    content=(
      #|Some("the generated code would not give this value back unchanged")
    ),
  )
}

///|
test "JSON Pointers escape ~ and /" {
  let path = Index(Key(Key(Top, "a/b"), "c~d"), 3)
  inspect(path.pointer(), content="/a~1b/c~0d/3")
  inspect(Top.pointer(), content="")
}

///|
test "the Int64 decoder takes integers without their text only below 2^53" {
  let inference = Inference::new(Smallest)
  // The parser keeps the text of integers from 2^53 on, where a Double no
  // longer holds every integer.
  let parsed = ["9007199254740991", "9007199254740992", "9007199254740993"].map(text => {
      @json.parse(text) is Number(_, repr=Some(_))
    },
  )
  assert_eq(parsed, [false, true, true])
  assert_true(
    inference.verify(Int64, @json.parse("9007199254740993"), "s", Keep) is None,
  )
  // A number without its text, as from Json::number, may have been rounded to
  // 2^53.
  let rounded = Json::number(9007199254740993.0)
  assert_true(inference.verify(Int64, rounded, "s", Keep) is Some(_))
  let below = Json::number(9007199254740991.0)
  assert_true(inference.verify(Int64, below, "s", Keep) is None)
}
