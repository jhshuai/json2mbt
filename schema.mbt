// Writes a JSON Schema (draft 2020-12) for each root type: the JSON values
// that the decoders of the generated code accept, as far as JSON Schema can
// say it. Every struct and enum the root uses is in `$defs` under its MoonBit
// name; the root itself is at the top.

///|
let schema_dialect = "https://json-schema.org/draft/2020-12/schema"

///|
/// The JSON Schema of the root `name`, whose type is `ty`, as JSON text.
fn Inference::schema(
  self : Inference,
  name : String,
  ty : Ty,
  unknown_keys : UnknownKeys,
) -> String {
  let defs : Map[String, Json] = Map([])
  let top : Map[String, Json] = Map([
    ("$schema", Json::string(schema_dialect)),
    ("title", Json::string(name)),
  ])
  let root = match ty {
    // A root struct or enum is the schema itself rather than a definition.
    Record(index) if self.records[index].root is Some(_) =>
      self.record_schema(index, unknown_keys, defs)
    Union(index) if self.unions[index].root is Some(_) =>
      self.union_schema(index, unknown_keys, defs)
    Tagged(index) if self.tagged[index].root is Some(_) =>
      self.tagged_schema(index, unknown_keys, defs)
    _ => self.ty_schema(ty, unknown_keys, defs)
  }
  for key, value in root {
    top[key] = value
  }
  if defs.length() > 0 {
    top["$defs"] = Json::object(defs)
  }
  Json::object(top).stringify(indent=2) + "\n"
}

///|
/// The schema of the values of a type. Structs and enums are references to
/// their definitions, which are added to `defs` the first time.
fn Inference::ty_schema(
  self : Inference,
  ty : Ty,
  unknown_keys : UnknownKeys,
  defs : Map[String, Json],
) -> Map[String, Json] {
  match ty {
    Bool => Map([("type", Json::string("boolean"))])
    // An integer is any number without a fraction, so `1.0` is one, in JSON
    // Schema as in the decoders.
    Int32 =>
      Map([
        ("type", Json::string("integer")),
        ("minimum", Json::number(-2147483648.0)),
        ("maximum", Json::number(2147483647.0)),
      ])
    Int64 =>
      Map([
        ("type", Json::string("integer")),
        (
          "minimum",
          Json::number(-9223372036854775808.0, repr="-9223372036854775808"),
        ),
        (
          "maximum",
          Json::number(9223372036854775807.0, repr="9223372036854775807"),
        ),
      ])
    Double => Map([("type", Json::string("number"))])
    String => Map([("type", Json::string("string"))])
    // `format` alone is a note that validators need not check, so the
    // pattern says it too, as far as a regular expression can.
    Formatted(format) =>
      Map([
        ("type", Json::string("string")),
        ("format", Json::string(format.schema_name())),
        ("pattern", Json::string(format.pattern())),
      ])
    Json(reason) =>
      Map([("description", Json::string("Any JSON value: \{reason}."))])
    Array(item) =>
      Map([
        ("type", Json::string("array")),
        ("items", Json::object(self.ty_schema(item, unknown_keys, defs))),
      ])
    Nullable(inner) => {
      let schema = self.ty_schema(inner, unknown_keys, defs)
      match schema.get("type") {
        // A type and keywords that only constrain values of that type.
        Some(String(name)) => {
          schema["type"] = Json::array([
            Json::string(name),
            Json::string("null"),
          ])
          schema
        }
        _ =>
          Map([
            (
              "anyOf",
              Json::array([
                Json::object(schema),
                Json::object(Map([("type", Json::string("null"))])),
              ]),
            ),
          ])
      }
    }
    MapOf(value) =>
      Map([
        ("type", Json::string("object")),
        (
          "additionalProperties",
          Json::object(self.ty_schema(value, unknown_keys, defs)),
        ),
      ])
    Record(index) =>
      reference(self.records[index].name, defs, () => {
        self.record_schema(index, unknown_keys, defs)
      })
    Union(index) =>
      reference(self.unions[index].name, defs, () => {
        self.union_schema(index, unknown_keys, defs)
      })
    Tagged(index) =>
      reference(self.tagged[index].name, defs, () => {
        self.tagged_schema(index, unknown_keys, defs)
      })
  }
}

///|
/// A reference to the definition `name`, made with `schema` unless it is
/// there. Its place is taken before it is made, so that a definition comes
/// before those it uses.
fn reference(
  name : String,
  defs : Map[String, Json],
  schema : () -> Map[String, Json],
) -> Map[String, Json] {
  if !defs.contains(name) {
    defs[name] = Json::null()
    defs[name] = Json::object(schema())
  }
  Map([("$ref", Json::string("#/$defs/\{name}"))])
}

///|
/// An object with a property for each field, required unless optional. The
/// key that tells the variants of a tagged enum apart must be its string.
/// Other keys are allowed unless unknown keys are rejected.
fn Inference::record_schema(
  self : Inference,
  index : Int32,
  unknown_keys : UnknownKeys,
  defs : Map[String, Json],
) -> Map[String, Json] {
  let record = self.records[index]
  let properties : Map[String, Json] = Map([])
  let required = []
  if record.tag is Some((key, value)) {
    properties[key] = Json::object(Map([("const", Json::string(value))]))
    required.push(Json::string(key))
  }
  for field in record.fields {
    properties[field.key] = Json::object(
      self.ty_schema(field.ty, unknown_keys, defs),
    )
    if !field.optional {
      required.push(Json::string(field.key))
    }
  }
  let schema : Map[String, Json] = Map([("type", Json::string("object"))])
  if properties.length() > 0 {
    schema["properties"] = Json::object(properties)
  }
  if required.length() > 0 {
    schema["required"] = Json::array(required)
  }
  if unknown_keys == Reject {
    schema["additionalProperties"] = Json::boolean(false)
  }
  schema
}

///|
/// Any of the variants, each of a kind of value of its own.
fn Inference::union_schema(
  self : Inference,
  index : Int32,
  unknown_keys : UnknownKeys,
  defs : Map[String, Json],
) -> Map[String, Json] {
  let variants = self.unions[index].variants.map(variant => {
    Json::object(self.ty_schema(variant.ty, unknown_keys, defs))
  })
  Map([("anyOf", Json::array(variants))])
}

///|
/// Any of the structs of the variants, each with its string at the key, and
/// unless unknown keys are rejected, an object with any other string there.
fn Inference::tagged_schema(
  self : Inference,
  index : Int32,
  unknown_keys : UnknownKeys,
  defs : Map[String, Json],
) -> Map[String, Json] {
  let tagged = self.tagged[index]
  let variants = tagged.variants.map(variant => {
    Json::object(self.ty_schema(Record(variant.record), unknown_keys, defs))
  })
  if tagged.other {
    let known = tagged.variants.map(variant => Json::string(variant.value))
    let other_string = Map([
      ("type", Json::string("string")),
      ("not", Json::object(Map([("enum", Json::array(known))]))),
    ])
    variants.push(
      Json::object(
        Map([
          ("type", Json::string("object")),
          (
            "properties",
            Json::object(Map([(tagged.key, Json::object(other_string))])),
          ),
          ("required", Json::array([Json::string(tagged.key)])),
        ]),
      ),
    )
  }
  Map([("anyOf", Json::array(variants))])
}
