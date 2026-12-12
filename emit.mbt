// Writes the generated MoonBit code: one struct per record and one enum per
// union and tagged union, with their FromJson and ToJson implementations, one
// tuple struct per root that is none of them, and the private helpers that the
// implementations use.

///|
/// Which helpers the generated code calls, so that only those are written:
/// an unused private function is a warning in MoonBit.
priv struct Uses {
  names : Set[String]
}

///|
fn Uses::use_(self : Uses, name : String) -> Unit {
  self.names.insert(name)
}

///|
fn Uses::has(self : Uses, name : String) -> Bool {
  self.names.contains(name)
}

///|
/// The MoonBit type of a field or a root.
fn type_doc(inference : Inference, ty : Ty) -> Doc {
  match ty {
    Bool => Text("Bool")
    Int32 => Text("Int32")
    Int64 => Text("Int64")
    Double => Text("Double")
    String => Text("String")
    Formatted(format) => Text(inference.format_names[format.index()])
    Json(_) => Text("Json")
    Record(index) => Text(inference.records[index].name)
    Union(index) => Text(inference.unions[index].name)
    Tagged(index) => Text(inference.tagged[index].name)
    Array(item) => Group("Array[", [type_doc(inference, item)], "]")
    MapOf(value) =>
      Group("Map[", [Text("String"), type_doc(inference, value)], "]")
    Nullable(inner) => optional_doc(type_doc(inference, inner))
  }
}

///|
/// `T?` for the type `T`.
fn optional_doc(doc : Doc) -> Doc {
  match doc {
    Text(text) => Text(text + "?")
    Group(open, items, close) => Group(open, items, close + "?")
    Header(open, items, close, ignored) =>
      Header(open, items, close + "?", ignored)
    // No type is a call.
    Call(_) => Text(doc.flat() + "?")
  }
}

///|
/// An expression of type `(Json, @json.DecodeContext) -> T raise ...` that
/// decodes a value of the type.
fn reader_doc(ty : Ty, uses : Uses) -> Doc {
  let leaf = (name : String) => {
    uses.use_(name)
    Text("\{name}()")
  }
  match ty {
    Bool => leaf("read_bool")
    Int32 => leaf("read_int32")
    Int64 => {
      uses.use_("parse_int64_literal")
      leaf("read_int64")
    }
    Double => leaf("read_double")
    String => leaf("read_string")
    Json(_) => leaf("read_json")
    Formatted(_) | Record(_) | Union(_) | Tagged(_) => leaf("read_value")
    Array(item) => {
      uses.use_("read_array")
      Group("read_array(", [reader_doc(item, uses)], ")")
    }
    MapOf(value) => {
      uses.use_("read_map")
      Group("read_map(", [reader_doc(value, uses)], ")")
    }
    Nullable(inner) => {
      uses.use_("read_nullable")
      Group("read_nullable(", [reader_doc(inner, uses)], ")")
    }
  }
}

///|
/// An expression of type `(T) -> Json` that encodes a value of the type.
fn writer_doc(ty : Ty, uses : Uses) -> Doc {
  let leaf = (name : String) => {
    uses.use_(name)
    Text("\{name}()")
  }
  match ty {
    Bool => leaf("write_bool")
    Int32 => leaf("write_int32")
    Int64 => leaf("write_int64")
    Double => leaf("write_double")
    String => leaf("write_string")
    Json(_) => leaf("write_json")
    Formatted(_) | Record(_) | Union(_) | Tagged(_) => leaf("write_value")
    Array(item) => {
      uses.use_("write_array")
      Group("write_array(", [writer_doc(item, uses)], ")")
    }
    MapOf(value) => {
      uses.use_("write_map")
      Group("write_map(", [writer_doc(value, uses)], ")")
    }
    Nullable(inner) => {
      uses.use_("write_nullable")
      Group("write_nullable(", [writer_doc(inner, uses)], ")")
    }
  }
}

///|
fn impl_header(trait_ : String, name : String, params : Array[String]) -> Doc {
  let call = if trait_ == "FromJson" { "from_json" } else { "to_json" }
  Header(
    "pub impl @json.\{trait_} for \{name} with fn \{call}(",
    params.map(param => Text(param)),
    ") {",
    2,
  )
}

///|
/// Where a record was found, for its doc comment.
fn found_at(patterns : Array[String]) -> String {
  let shown = patterns[:patterns.length().min(3)].map(pattern => {
    display_pattern(pattern)
  })
  let more = patterns.length() - shown.length()
  if more > 0 {
    shown.push(if more == 1 { "1 more place" } else { "\{more} more places" })
  }
  join_words(shown, "and")
}

///|
fn Inference::write_record(
  self : Inference,
  out : StringBuilder,
  index : Int32,
  unknown_keys : UnknownKeys,
  uses : Uses,
) -> Unit {
  let record = self.records[index]
  let name = record.name
  // The struct.
  out.write_string("///|\n")
  match (record.root, record.tag) {
    (Some(_), _) => ()
    (None, None) =>
      out.write_string("/// Found at \{found_at(record.patterns)}.\n")
    (None, Some((key, value))) =>
      out.write_string(
        "/// Found at \{found_at(record.patterns)}, where \{quote(key)} is \{quote(value)}.\n",
      )
  }
  out.write_string("#derive(Eq, Debug)\n")
  out.write_string("pub(all) struct \{name} {\n")
  for field in record.fields {
    if field.name != field.key {
      out.write_string("  /// JSON key \{quote(field.key)}.\n")
    }
    match (field.optional, field.ty) {
      (true, Nullable(_)) =>
        out.write_string(
          "  /// `None` when the key is missing, `Some(None)` when it is null.\n",
        )
      (true, _) => out.write_string("  /// `None` when the key is missing.\n")
      (false, Nullable(_)) =>
        out.write_string("  /// `None` when the value is null.\n")
      (false, _) => ()
    }
    if field.ty is Json(reason) {
      out.write_string("  /// Json: \{reason}.\n")
    }
    let ty = type_doc(self, field.ty)
    write_line(
      out,
      2,
      "\{field.name} : ",
      if field.optional {
        optional_doc(ty)
      } else {
        ty
      },
    )
  }
  if unknown_keys == Keep {
    out.write_string(
      "  /// Keys that no sample had, with their values. A key that is also a\n",
    )
    out.write_string("  /// field above is left out when encoding.\n")
    out.write_string("  \{record.extra_name} : Map[String, Json]\n")
  }
  out.write_string("}\n\n")
  // Decoding.
  uses.use_("ObjectReader")
  out.write_string("///|\n")
  write_line(out, 0, "", impl_header("FromJson", name, ["json", "path"]))
  out.write_string("  let fields = ObjectReader::new(json, path)\n")
  if record.tag is Some((key, value)) {
    // The key that tells the variants apart is not a field.
    uses.use_("ObjectReader::required")
    uses.use_("read_tag")
    write_line(
      out,
      2,
      "",
      Group(
        "fields.required(",
        [
          Text(string_literal(key)),
          Group("read_tag(", [Text(string_literal(value))], ")"),
        ],
        ")",
      ),
    )
  }
  let inits = record.fields.map(field => {
    let call = if field.optional { "optional" } else { "required" }
    uses.use_("ObjectReader::\{call}")
    (
      field.name,
      Group(
        "fields.\{call}(",
        [Text(string_literal(field.key)), reader_doc(field.ty, uses)],
        ")",
      ),
    )
  })
  match unknown_keys {
    Keep => {
      uses.use_("ObjectReader::rest")
      inits.push((record.extra_name, Text("fields.rest()")))
      write_struct_literal(out, 2, "", inits)
    }
    Reject => {
      uses.use_("ObjectReader::end")
      write_struct_literal(out, 2, "let value = \{name}::", inits)
      out.write_string("  fields.end()\n")
      out.write_string("  value\n")
    }
  }
  out.write_string("}\n\n")
  // Encoding.
  uses.use_("ObjectWriter")
  out.write_string("///|\n")
  write_line(out, 0, "", impl_header("ToJson", name, ["self"]))
  out.write_string("  let object = ObjectWriter::new()\n")
  if record.tag is Some((key, value)) {
    uses.use_("ObjectWriter::required")
    uses.use_("write_string")
    write_line(
      out,
      2,
      "",
      Group(
        "object.required(",
        [
          Text(string_literal(key)),
          Text(string_literal(value)),
          Text("write_string()"),
        ],
        ")",
      ),
    )
  }
  for field in record.fields {
    let call = if field.optional { "optional" } else { "required" }
    uses.use_("ObjectWriter::\{call}")
    write_line(
      out,
      2,
      "",
      Group(
        "object.\{call}(",
        [
          Text(string_literal(field.key)),
          Text("self.\{field.name}"),
          writer_doc(field.ty, uses),
        ],
        ")",
      ),
    )
  }
  if unknown_keys == Keep {
    uses.use_("ObjectWriter::rest")
    out.write_string("  object.rest(self.\{record.extra_name})\n")
  }
  out.write_string("  object.to_json()\n")
  out.write_string("}\n")
}

///|
/// An enum with a variant for each kind of value. Decoding picks the variant
/// by the kind of the JSON value, and each variant encodes its value as the
/// type in it does.
fn Inference::write_union(
  self : Inference,
  out : StringBuilder,
  index : Int32,
  uses : Uses,
) -> Unit {
  let union = self.unions[index]
  let name = union.name
  out.write_string("///|\n")
  if union.root is None {
    out.write_string("/// Found at \{found_at(union.patterns)}.\n")
  }
  out.write_string("#derive(Eq, Debug)\n")
  out.write_string("pub(all) enum \{name} {\n")
  for variant in union.variants {
    if variant.ty is Json(reason) {
      out.write_string("  /// Json: \{reason}.\n")
    }
    write_line(
      out,
      2,
      "",
      Group("\{variant.kind.variant()}(", [type_doc(self, variant.ty)], ")"),
    )
  }
  out.write_string("}\n\n")
  // Decoding.
  out.write_string("///|\n")
  write_line(out, 0, "", impl_header("FromJson", name, ["json", "path"]))
  out.write_string("  match json {\n")
  for variant in union.variants {
    let read = Call(reader_doc(variant.ty, uses), "json, path")
    write_arm(
      out,
      4,
      Text(variant.kind.pattern()),
      Group("\{variant.kind.variant()}(", [read], ")"),
    )
  }
  let expected = join_words(
    union.variants.map(variant => variant.kind.described()),
    "or",
  )
  write_arm(
    out,
    4,
    Text("_"),
    Group(
      "raise path.error(",
      [Text(string_literal("expected \{expected}"))],
      ")",
    ),
  )
  out.write_string("  }\n")
  out.write_string("}\n\n")
  // Encoding.
  out.write_string("///|\n")
  write_line(out, 0, "", impl_header("ToJson", name, ["self"]))
  out.write_string("  match self {\n")
  for variant in union.variants {
    write_arm(
      out,
      4,
      Text("\{variant.kind.variant()}(value)"),
      Call(writer_doc(variant.ty, uses), "value"),
    )
  }
  out.write_string("  }\n")
  out.write_string("}\n")
}

///|
/// An enum for objects told apart by the string at a key. Decoding reads the
/// string and decodes the struct of its variant, which checks the string
/// again; encoding writes the struct, which writes the string.
fn Inference::write_tagged(
  self : Inference,
  out : StringBuilder,
  index : Int32,
  uses : Uses,
) -> Unit {
  let tagged = self.tagged[index]
  let name = tagged.name
  let key = quote(tagged.key)
  out.write_string("///|\n")
  if tagged.root is None {
    out.write_string(
      "/// Found at \{found_at(tagged.patterns)}, told apart by \{key}.\n",
    )
  } else {
    out.write_string("/// Told apart by \{key}.\n")
  }
  out.write_string("#derive(Eq, Debug)\n")
  out.write_string("pub(all) enum \{name} {\n")
  for variant in tagged.variants {
    out.write_string("  /// \{key} is \{quote(variant.value)}.\n")
    write_line(
      out,
      2,
      "",
      Group("\{variant.name}(", [Text(self.records[variant.record].name)], ")"),
    )
  }
  if tagged.other {
    out.write_string("  /// Any other string at \{key}: the object as it is.\n")
    out.write_string("  Other(Json)\n")
  }
  out.write_string("}\n\n")
  // Decoding.
  uses.use_("tag_of")
  out.write_string("///|\n")
  write_line(out, 0, "", impl_header("FromJson", name, ["json", "path"]))
  write_match(
    out,
    2,
    Call(
      Group("tag_of(", [Text(string_literal(tagged.key))], ")"),
      "json, path",
    ),
  )
  for variant in tagged.variants {
    let read = Call(reader_doc(Record(variant.record), uses), "json, path")
    write_arm(
      out,
      4,
      Text(string_literal(variant.value)),
      Group("\{variant.name}(", [read], ")"),
    )
  }
  if tagged.other {
    write_arm(out, 4, Text("_"), Text("Other(json)"))
  } else {
    let message = string_literal("unknown value of \{key}")
    write_arm(
      out,
      4,
      Text("_"),
      Group("raise path.error(", [Text(message)], ")"),
    )
  }
  out.write_string("  }\n")
  out.write_string("}\n\n")
  // Encoding.
  out.write_string("///|\n")
  write_line(out, 0, "", impl_header("ToJson", name, ["self"]))
  out.write_string("  match self {\n")
  for variant in tagged.variants {
    write_arm(
      out,
      4,
      Group("\{variant.name}(", [Text("value")], ")"),
      Call(writer_doc(Record(variant.record), uses), "value"),
    )
  }
  if tagged.other {
    write_arm(out, 4, Text("Other(value)"), Text("value"))
  }
  out.write_string("  }\n")
  out.write_string("}\n")
}

///|
/// A root whose samples are not objects becomes a tuple struct around the
/// type of its samples.
fn Inference::write_wrapper(
  self : Inference,
  out : StringBuilder,
  name : String,
  ty : Ty,
  uses : Uses,
) -> Unit {
  out.write_string("///|\n")
  out.write_string("#derive(Eq, Debug)\n")
  write_line(
    out,
    0,
    "",
    Group("pub(all) struct \{name}(", [type_doc(self, ty)], ")"),
  )
  out.write_string("\n///|\n")
  write_line(out, 0, "", impl_header("FromJson", name, ["json", "path"]))
  let read = reader_doc(ty, uses).flat()
  write_line(out, 2, "", Group("\{name}(", [Text("\{read}(json, path)")], ")"))
  out.write_string("}\n\n///|\n")
  write_line(out, 0, "", impl_header("ToJson", name, ["self"]))
  let write = writer_doc(ty, uses).flat()
  out.write_string("  \{write}(self.0)\n")
  out.write_string("}\n")
}

///|
/// The whole generated file.
fn Inference::write_code(
  self : Inference,
  roots : Array[(String, Ty)],
  unknown_keys : UnknownKeys,
) -> String {
  let out = StringBuilder()
  out.write_string("// Code generated by json2mbt. DO NOT EDIT.\n")
  out.write_string(
    "// Run json2mbt again on the samples instead of changing this file.\n",
  )
  let uses = { names: Set([]), }
  // Roots first, then every struct and enum in the order it was named.
  let written : Set[String] = Set([])
  let write = (ty : Ty) => {
    match ty {
      Record(index) => {
        self.write_record(out, index, unknown_keys, uses)
        written.insert(self.records[index].name)
      }
      Union(index) => {
        self.write_union(out, index, uses)
        written.insert(self.unions[index].name)
      }
      Tagged(index) => {
        self.write_tagged(out, index, uses)
        written.insert(self.tagged[index].name)
      }
      _ => ()
    }
  }
  for root in roots {
    out.write_char('\n')
    match root.1 {
      Record(_) | Union(_) | Tagged(_) => write(root.1)
      ty => self.write_wrapper(out, root.0, ty, uses)
    }
  }
  for ty in self.named {
    let name = match ty {
      Record(index) => self.records[index].name
      Union(index) => self.unions[index].name
      Tagged(index) => self.tagged[index].name
      _ => continue
    }
    if !written.contains(name) {
      out.write_char('\n')
      write(ty)
    }
  }
  // The types of the formats, which no other type depends on.
  for format in string_formats {
    let name = self.format_names[format.index()]
    if name != "" {
      out.write_char('\n')
      out.write_string(format.code(name))
      for helper in format.helpers() {
        uses.use_(helper)
      }
    }
  }
  for helper in helpers {
    if uses.has(helper.0) {
      out.write_char('\n')
      out.write_string(helper.1)
    }
  }
  out.to_string()
}
