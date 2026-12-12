// Widening. The JSON Schema that json2mbt writes for a root says which values
// its types take. Read back, it is folded into the node of the root as the
// samples it was made from would have been, before the new samples, so that
// the types fit the earlier samples and the new ones without the earlier
// samples at hand.

///|
/// A JSON Schema that json2mbt wrote for a root, with `--schema` or
/// `Generated::schemas`, to widen its types with new samples.
pub(all) struct SavedSchema {
  /// The name of its file, for diagnostics.
  label : String
  text : String
}

///|
/// The `"title"` of the schema, which json2mbt gives the name of the type, if
/// the text is JSON and has one.
pub fn SavedSchema::title(self : SavedSchema) -> String? {
  let text = if self.text.has_prefix("\u{FEFF}") {
    self.text.unsafe_substring(start=1, end=self.text.length())
  } else {
    self.text
  }
  match parse_value(text, self.label, self.label, 1) {
    Ok(Object(schema)) =>
      match schema.get("title") {
        Some(String(title)) => Some(title)
        _ => None
      }
    _ => None
  }
}

///|
priv struct SchemaReader {
  inference : Inference
  label : String
  defs : Map[String, Json]
  /// The definitions being read, to stop at one that refers to itself.
  reading : Array[String]
  errors : Array[Diagnostic]
  /// Whether an error about unknown keys was reported, which is once.
  mut told_unknown_keys : Bool
}

///|
/// Folds the values that the saved schema describes into `node`, the node of
/// its root, and reports what json2mbt cannot read in it to `errors`.
fn Inference::add_schema(
  self : Inference,
  node : Node,
  saved : SavedSchema,
  errors : Array[Diagnostic],
) -> Unit {
  let text = if saved.text.has_prefix("\u{FEFF}") {
    saved.text.unsafe_substring(start=1, end=saved.text.length())
  } else {
    saved.text
  }
  let json = match parse_value(text, saved.label, saved.label, 1) {
    Ok(json) => json
    Err(diagnostic) => {
      errors.push(diagnostic)
      return
    }
  }
  guard json is Object(top) &&
    top.get("$schema") is Some(String(dialect)) &&
    dialect == schema_dialect else {
    errors.push(
      error_at(
        "invalid-schema",
        "this is not a JSON Schema that json2mbt wrote: it has no \"$schema\": \"\{schema_dialect}\"",
        hint="give a file that json2mbt wrote with --schema",
        sample=saved.label,
      ),
    )
    return
  }
  let defs = match top.get("$defs") {
    Some(Object(defs)) => defs
    _ => Map([])
  }
  let reader = {
    inference: self,
    label: saved.label,
    defs,
    reading: [],
    errors,
    told_unknown_keys: false,
  }
  reader.read(node, json, "")
}

///|
fn SchemaReader::fail(
  self : SchemaReader,
  at : String,
  message : String,
  hint~ : String = "give a file that json2mbt wrote with --schema, unchanged",
) -> Unit {
  self.errors.push(
    error_at(
      "invalid-schema",
      message,
      hint~,
      sample=self.label,
      pointer=if at == "" { "the root" } else { printable(at) },
    ),
  )
}

///|
/// The schema at `at` with its reference followed, and where it is.
fn SchemaReader::resolve(
  self : SchemaReader,
  schema : Json,
  at : String,
) -> (Map[String, Json], String)? {
  guard schema is Object(object) else {
    self.fail(at, "a schema here is not an object")
    return None
  }
  guard object.get("$ref") is Some(reference) else { return Some((object, at)) }
  let name = match reference {
    String(text) if text.has_prefix("#/$defs/") =>
      text.unsafe_substring(start=8, end=text.length())
    _ => {
      self.fail(at, "a reference here is not to a definition of \"$defs\"")
      return None
    }
  }
  guard self.defs.get(name) is Some(definition) else {
    self.fail(at, "there is no definition \{quote(name)} in \"$defs\"")
    return None
  }
  if self.reading.contains(name) {
    self.fail(
      at,
      "the definition \{quote(name)} refers to itself, which json2mbt does not write",
    )
    return None
  }
  let place = "/$defs/" + pointer_token(name)
  guard definition is Object(object) && !object.contains("$ref") else {
    self.fail(place, "a definition here is not a schema of its own")
    return None
  }
  Some((object, place))
}

///|
/// The schema with its reference followed, if it is an object, and nothing
/// reported.
fn SchemaReader::lookup(
  self : SchemaReader,
  schema : Json,
) -> Map[String, Json]? {
  guard schema is Object(object) else { return None }
  match object.get("$ref") {
    None => Some(object)
    Some(String(reference)) if reference.has_prefix("#/$defs/") =>
      match
        self.defs.get(
          reference.unsafe_substring(start=8, end=reference.length()),
        ) {
        Some(Object(definition)) => Some(definition)
        _ => None
      }
    Some(_) => None
  }
}

///|
/// Folds the values that the schema at `at` describes into the node.
fn SchemaReader::read(
  self : SchemaReader,
  node : Node,
  schema : Json,
  at : String,
) -> Unit {
  guard schema is Object(object) else {
    self.fail(at, "a schema here is not an object")
    return
  }
  if object.get("$ref") is Some(String(reference)) &&
    reference.has_prefix("#/$defs/") {
    let name = reference.unsafe_substring(start=8, end=reference.length())
    guard self.resolve(schema, at) is Some((definition, place)) else { return }
    self.reading.push(name)
    self.read(node, Json::object(definition), place)
    let _ = self.reading.pop()
    return
  }
  if object.contains("$ref") {
    let _ = self.resolve(schema, at)
    return
  }
  if object.get("anyOf") is Some(any_of) {
    guard any_of is Array(choices) && choices.length() > 0 else {
      self.fail(at, "\"anyOf\" is not an array of schemas")
      return
    }
    if self.tag_key(choices) is Some(key) {
      self.read_tagged(node, choices, key, at)
    } else {
      for i, choice in choices {
        self.read(node, choice, "\{at}/anyOf/\{i}")
      }
    }
    return
  }
  if object.get("const") is Some(String(value)) {
    // The key that tells the objects of a tagged enum apart.
    node.values = node.values + 1
    node.add_string(value)
    return
  }
  match object.get("type") {
    Some(String(name)) => self.read_type(node, object, name, at)
    Some(Array(names)) =>
      for name in names {
        guard name is String(name) else {
          self.fail(at, "\"type\" is not a name or an array of names")
          return
        }
        self.read_type(node, object, name, at)
      }
    Some(_) => self.fail(at, "\"type\" is not a name or an array of names")
    None =>
      match object.get("description") {
        Some(String(description)) => self.read_json(node, description, at)
        _ => self.fail(at, "a schema here has no \"type\"")
      }
  }
}

///|
/// Folds in the values of one JSON type: the schema `object` with `"type"`
/// `name`, or with `name` in its `"type"`.
fn SchemaReader::read_type(
  self : SchemaReader,
  node : Node,
  object : Map[String, Json],
  name : String,
  at : String,
) -> Unit {
  match name {
    "null" => {
      node.values = node.values + 1
      node.nulls = node.nulls + 1
    }
    "boolean" => {
      node.values = node.values + 1
      node.bools = node.bools + 1
    }
    "integer" => {
      node.values = node.values + 1
      node.numbers = node.numbers + 1
      match object.get("maximum") {
        Some(Number(maximum, ..)) if maximum == 2147483647.0 => ()
        Some(Number(maximum, ..)) if maximum > 2147483647.0 => {
          node.int64s = node.int64s + 1
          // The integers may have been beyond 2^53: with fractions, they
          // are typed `Json`, as when the samples are at hand.
          if node.beyond_double is None {
            node.beyond_double = Some({
              sample: self.label,
              pointer: node.pattern,
              text: "",
            })
          }
        }
        _ =>
          self.fail(
            at, "an integer here has a \"maximum\" other than that of Int32 or Int64",
          )
      }
    }
    "number" => {
      node.values = node.values + 1
      node.numbers = node.numbers + 1
      node.fractions = node.fractions + 1
    }
    "string" => {
      node.values = node.values + 1
      node.strings = node.strings + 1
      match object.get("format") {
        None => ()
        Some(String(format_name)) =>
          match
            string_formats.search_by(format => {
              format.schema_name() == format_name
            }) {
            Some(i) => node.formatted[string_formats[i].index()] += 1
            None =>
              self.fail(
                at,
                "json2mbt does not write the format \{quote(format_name)}",
              )
          }
        Some(_) => self.fail(at, "\"format\" is not a string")
      }
    }
    "array" => {
      node.values = node.values + 1
      node.arrays = node.arrays + 1
      match object.get("items") {
        // Every array was empty.
        Some(Object(items)) if items.get("description") is Some(String(text)) &&
          text == json_description("every array in the samples was empty") => ()
        Some(items) => self.read(node.items_node(), items, at + "/items")
        None => self.fail(at, "an array here has no \"items\"")
      }
    }
    "object" => self.read_object(node, object, at)
    _ => self.fail(at, "json2mbt does not write the type \{quote(name)}")
  }
}

///|
/// Folds in objects: the fields of a struct, or the values of a map.
fn SchemaReader::read_object(
  self : SchemaReader,
  node : Node,
  object : Map[String, Json],
  at : String,
) -> Unit {
  node.values = node.values + 1
  match object.get("additionalProperties") {
    Some(Object(values)) => {
      // A map: the place stays one whatever its keys. Its objects are found,
      // even if new samples make the place `Json`.
      node.objects = node.objects + 1
      self.inference.maps[node.pattern] = true
      if values.get("description") is Some(String(text)) &&
        text == json_description("every object in the samples was empty") {
        return
      }
      let field = node.field("*")
      field.present = field.present + 1
      self.read(field.node, Json::object(values), at + "/additionalProperties")
    }
    Some(False) | None => {
      let rejects = object.contains("additionalProperties")
      if rejects != (self.inference.unknown_keys == Reject) &&
        !self.told_unknown_keys {
        self.told_unknown_keys = true
        if rejects {
          self.fail(
            at,
            "the objects here rejected unknown keys when the schema was written",
            hint="give --reject-unknown-keys again",
          )
        } else {
          self.fail(
            at,
            "the objects here kept unknown keys when the schema was written",
            hint="leave out --reject-unknown-keys, as then",
          )
        }
      }
      let required : Set[String] = Set([])
      match object.get("required") {
        Some(Array(keys)) =>
          for key in keys {
            if key is String(key) {
              required.insert(key)
            }
          }
        None => ()
        Some(_) => self.fail(at, "\"required\" is not an array of keys")
      }
      // Two objects: one with every key, one with only the required keys,
      // so that a key that is not required stays optional.
      node.objects = node.objects + 2
      match object.get("properties") {
        Some(Object(properties)) =>
          for key, property in properties {
            let field = node.field(key)
            field.present = field.present +
              (if required.contains(key) { 2 } else { 1 })
            self.read(
              field.node,
              property,
              at + "/properties/" + pointer_token(key),
            )
          }
        None => ()
        Some(_) => self.fail(at, "\"properties\" is not an object")
      }
    }
    Some(_) =>
      self.fail(at, "\"additionalProperties\" is neither false nor a schema")
  }
}

///|
/// Folds in what the reason of a `Json` says the samples had.
fn SchemaReader::read_json(
  self : SchemaReader,
  node : Node,
  description : String,
  at : String,
) -> Unit {
  let example = (text : String) => {
    Some({ sample: self.label, pointer: node.pattern, text, })
  }
  node.values = node.values + 1
  if description == json_description("every value in the samples was null") {
    node.nulls = node.nulls + 1
  } else if description ==
    json_description("an integer in the samples is beyond Int64") {
    node.numbers = node.numbers + 1
    node.huge = example("an integer")
  } else if description ==
    json_description("a Double cannot hold a number in the samples exactly") {
    node.numbers = node.numbers + 1
    node.fractions = node.fractions + 1
    node.inexact = example("a number")
  } else if description ==
    json_description(
      "a Double cannot hold an integer in the samples exactly, and other numbers have fractions",
    ) {
    node.numbers = node.numbers + 1
    node.int64s = node.int64s + 1
    node.fractions = node.fractions + 1
    node.beyond_double = example("")
  } else {
    node.values = node.values - 1
    self.fail(at, "json2mbt does not write a schema with only this description")
  }
}

///|
/// The key that tells apart the objects of `choices`, if they are the
/// structs of a tagged enum: each with a `"const"` at the key, and, where
/// unknown keys were kept, an object with any other string there.
fn SchemaReader::tag_key(self : SchemaReader, choices : Array[Json]) -> String? {
  let mut key = None
  for choice in choices {
    guard self.lookup(choice) is Some(object) else { return None }
    let found = match object.get("properties") {
      Some(Object(properties)) =>
        properties
        .iter()
        .find_first(property => {
          property.1 is Object(schema) &&
          (schema.contains("const") || schema.contains("not"))
        })
        .map(property => property.0)
      _ => None
    }
    guard found is Some(name) else { return None }
    match key {
      None => key = Some(name)
      Some(other) => if other != name { return None }
    }
  }
  key
}

///|
/// Folds in the objects of a tagged enum: each struct as the objects with its
/// string at the key.
fn SchemaReader::read_tagged(
  self : SchemaReader,
  node : Node,
  choices : Array[Json],
  key : String,
  at : String,
) -> Unit {
  match node.tag {
    None => {
      node.tag = Some(key)
      node.tags[node.pattern] = key
    }
    Some(given) if given == key => ()
    Some(given) => {
      self.fail(
        at,
        "the objects here were told apart by \{quote(key)} when the schema was written, not by \{quote(given)}",
        hint="give the key that tells them apart as then",
      )
      return
    }
  }
  let mut other = false
  for i, choice in choices {
    let place = "\{at}/anyOf/\{i}"
    guard self.resolve(choice, place) is Some((object, _)) else { return }
    guard object.get("properties") is Some(Object(properties)) &&
      properties.get(key) is Some(Object(tag)) else {
      return
    }
    match tag.get("const") {
      Some(String(value)) => {
        node.values = node.values + 1
        node.objects = node.objects + 1
        self.read(node.variant(value), choice, place)
      }
      _ => other = true
    }
  }
  if other != (self.inference.unknown_keys == Keep) && !self.told_unknown_keys {
    self.told_unknown_keys = true
    self.fail(
      at,
      if other {
        "the objects here kept unknown values of \{quote(key)} when the schema was written"
      } else {
        "the objects here rejected unknown values of \{quote(key)} when the schema was written"
      },
      hint=if other {
        "leave out --reject-unknown-keys, as then"
      } else {
        "give --reject-unknown-keys again"
      },
    )
  }
}

///|
/// The `"description"` of `Json` with the reason.
fn json_description(reason : String) -> String {
  "Any JSON value: \{reason}."
}
