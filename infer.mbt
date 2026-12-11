// Inference runs in two steps. `Node::add` folds every value found at one
// place of the samples into a `Node`: how often each kind of value occurred,
// and for objects and arrays, the nodes of their contents. `Inference::resolve`
// then turns the nodes into types, and says with a warning wherever it falls
// back to `Json`.

///|
/// A place in one sample, turned into a JSON Pointer only when a diagnostic
/// needs it.
priv enum Path {
  Top
  Key(Path, String)
  Index(Path, Int32)
}

///|
fn Path::pointer(self : Path) -> String {
  let tokens = []
  for path = self {
    match path {
      Top => break
      Key(parent, key) => {
        tokens.push(pointer_token(key))
        continue parent
      }
      Index(parent, index) => {
        tokens.push(index.to_string())
        continue parent
      }
    }
  }
  let pointer = StringBuilder()
  for i = tokens.length() - 1; i >= 0; i = i - 1 {
    pointer.write_char('/')
    pointer.write_string(tokens[i])
  }
  pointer.to_string()
}

///|
/// A key as a token of a JSON Pointer (RFC 6901): `~` becomes `~0` and `/`
/// becomes `~1`.
fn pointer_token(key : String) -> String {
  if !key.contains("~") && !key.contains("/") {
    return key
  }
  let token = StringBuilder()
  for c in key {
    match c {
      '~' => token.write_string("~0")
      '/' => token.write_string("~1")
      _ => token.write_char(c)
    }
  }
  token.to_string()
}

///|
/// One value from the samples, to show in a diagnostic.
priv struct Example {
  sample : String
  pointer : String
  text : String
}

///|
/// Everything seen at one place of the samples. `pattern` is the place as a
/// JSON Pointer where `*` stands for any array index.
priv struct Node {
  pattern : String
  mut values : Int32
  mut nulls : Int32
  mut bools : Int32
  mut numbers : Int32
  mut int64s : Int32
  mut fractions : Int32
  mut beyond_double : Example?
  mut huge : Example?
  mut inexact : Example?
  mut strings : Int32
  mut arrays : Int32
  mut items : Node?
  mut objects : Int32
  fields : Array[FieldNode]
  field_index : Map[String, Int32]
}

///|
priv struct FieldNode {
  key : String
  node : Node
  mut present : Int32
}

///|
fn Node::new(pattern : String) -> Node {
  {
    pattern,
    values: 0,
    nulls: 0,
    bools: 0,
    numbers: 0,
    int64s: 0,
    fractions: 0,
    beyond_double: None,
    huge: None,
    inexact: None,
    strings: 0,
    arrays: 0,
    items: None,
    objects: 0,
    fields: [],
    field_index: Map([]),
  }
}

///|
/// Folds `json`, found at `path` in the sample labelled `label`, into the
/// node.
fn Node::add(self : Node, json : Json, path : Path, label : String) -> Unit {
  self.values = self.values + 1
  match json {
    Null => self.nulls = self.nulls + 1
    True | False => self.bools = self.bools + 1
    Number(value, repr~) => {
      self.numbers = self.numbers + 1
      let text = number_text(value, repr)
      let example = () => { sample: label, pointer: path.pointer(), text, }
      match classify_number(value, repr) {
        Int32Literal => ()
        Int64Literal => {
          self.int64s = self.int64s + 1
          if self.beyond_double is None && beyond_double_integers(text) {
            self.beyond_double = Some(example())
          }
        }
        HugeLiteral => if self.huge is None { self.huge = Some(example()) }
        ExactFraction => self.fractions = self.fractions + 1
        InexactFraction => {
          self.fractions = self.fractions + 1
          if self.inexact is None {
            self.inexact = Some(example())
          }
        }
      }
    }
    String(_) => self.strings = self.strings + 1
    Array(items) => {
      self.arrays = self.arrays + 1
      if items.length() > 0 {
        let node = match self.items {
          Some(node) => node
          None => {
            let node = Node::new(self.pattern + "/*")
            self.items = Some(node)
            node
          }
        }
        for i, item in items {
          node.add(item, Index(path, i), label)
        }
      }
    }
    Object(object) => {
      self.objects = self.objects + 1
      for key, value in object {
        let field = match self.field_index.get(key) {
          Some(i) => self.fields[i]
          None => {
            let field = {
              key,
              node: Node::new(self.pattern + "/" + pointer_token(key)),
              present: 0,
            }
            self.field_index[key] = self.fields.length()
            self.fields.push(field)
            field
          }
        }
        field.present = field.present + 1
        field.node.add(value, Key(path, key), label)
      }
    }
  }
}

///|
/// A generated type.
#derive(Eq)
priv enum Ty {
  Bool
  Int32
  Int64
  Double
  String
  /// Any JSON value, kept as it is; the reason is shown in a comment.
  Json(String)
  Array(Ty)
  /// `null` or a value of the type.
  Nullable(Ty)
  /// A struct, by its index in `Inference::records`.
  Record(Int32)
}

///|
/// A struct to generate.
priv struct Record {
  /// Where in the samples its objects were found.
  patterns : Array[String]
  fields : Array[Field]
  /// Whether this is the type of a root; such a struct is never merged with
  /// another, so that it keeps the name it was given.
  root : String?
  mut name : String
  mut extra_name : String
  /// When it was named, to write the structs in that order.
  mut order : Int32
}

///|
priv struct Field {
  key : String
  ty : Ty
  /// Whether some objects lack the key.
  optional : Bool
  mut name : String
}

///|
priv struct Inference {
  integers : Integers
  records : Array[Record]
  /// Records by the text of their fields, to give one struct to objects of the
  /// same shape.
  by_signature : Map[String, Int32]
  warnings : Array[Diagnostic]
  mut named : Int32
}

///|
fn Inference::new(integers : Integers) -> Inference {
  { integers, records: [], by_signature: Map([]), warnings: [], named: 0, }
}

///|
fn Inference::warn(
  self : Inference,
  code : String,
  pattern : String,
  message : String,
  hint~ : String = "",
) -> Unit {
  self.warnings.push(
    warning_at(code, message, hint~, pointer=display_pattern(pattern)),
  )
}

///|
/// The root of a sample is the empty JSON Pointer; say so in words.
fn display_pattern(pattern : String) -> String {
  if pattern == "" {
    "the root"
  } else {
    printable(pattern)
  }
}

///|
/// The type of the values seen at `node`. `root` names the type when the node
/// is the root of the samples of a type.
fn Inference::resolve(self : Inference, node : Node, root? : String) -> Ty {
  let kinds = []
  if node.bools > 0 {
    kinds.push(("a boolean", node.bools))
  }
  if node.numbers > 0 {
    kinds.push(("a number", node.numbers))
  }
  if node.strings > 0 {
    kinds.push(("a string", node.strings))
  }
  if node.arrays > 0 {
    kinds.push(("an array", node.arrays))
  }
  if node.objects > 0 {
    kinds.push(("an object", node.objects))
  }
  if kinds.length() == 0 {
    // Only `null`; the items of arrays that were always empty never get here,
    // as `resolve_items` handles them.
    self.warn(
      "only-null",
      node.pattern,
      "every value here is null, so its type is unknown; typed as Json",
      hint="add a sample where it has a value",
    )
    return Json("every value in the samples was null")
  }
  if kinds.length() > 1 {
    let seen = kinds.map(kind => "\{kind.0} (\{times(kind.1)})")
    self.warn(
      "mixed-kinds",
      node.pattern,
      "the value here is " +
      join_words(seen, "or") +
      "; typed as Json until json2mbt supports unions",
    )
    return Json("the samples have more than one kind of value here")
  }
  let base = if node.bools > 0 {
    Bool
  } else if node.numbers > 0 {
    self.resolve_number(node)
  } else if node.strings > 0 {
    String
  } else if node.arrays > 0 {
    Array(self.resolve_items(node))
  } else {
    Record(self.resolve_record(node, root))
  }
  if node.nulls > 0 && !(base is Json(_)) {
    Nullable(base)
  } else {
    base
  }
}

///|
fn Inference::resolve_number(self : Inference, node : Node) -> Ty {
  if node.huge is Some(example) {
    self.warn(
      "integer-out-of-range",
      node.pattern,
      "\{example.text} in \{example.sample} at \{display_pattern(example.pointer)} is beyond Int64; typed as Json, which keeps every digit",
    )
    return Json("an integer in the samples is beyond Int64")
  }
  if node.inexact is Some(example) {
    self.warn(
      "inexact-number",
      node.pattern,
      "a Double cannot hold \{example.text} in \{example.sample} at \{display_pattern(example.pointer)} exactly; typed as Json, which keeps every digit",
    )
    return Json("a Double cannot hold a number in the samples exactly")
  }
  if node.fractions > 0 {
    if node.beyond_double is Some(example) {
      self.warn(
        "inexact-number",
        node.pattern,
        "the numbers here have fractions, and a Double cannot hold the integer \{example.text} in \{example.sample} at \{display_pattern(example.pointer)} exactly; typed as Json, which keeps every digit",
      )
      return Json(
        "a Double cannot hold an integer in the samples exactly, and other numbers have fractions",
      )
    }
    return Double
  }
  if node.int64s > 0 || self.integers == AlwaysInt64 {
    Int64
  } else {
    Int32
  }
}

///|
/// The type of the items of the arrays seen at `node`.
fn Inference::resolve_items(self : Inference, node : Node) -> Ty {
  match node.items {
    Some(items) => self.resolve(items)
    None => {
      self.warn(
        "only-empty-arrays",
        node.pattern,
        "every array here is empty, so the type of its items is unknown; typed as Array[Json]",
        hint="add a sample where it has items",
      )
      Json("every array in the samples was empty")
    }
  }
}

///|
fn Inference::resolve_record(
  self : Inference,
  node : Node,
  root : String?,
) -> Int32 {
  let fields = node.fields.map(field => {
    key: field.key,
    ty: self.resolve(field.node),
    optional: field.present < node.objects,
    name: "",
  })
  let signature = match root {
    // A root never merges with anything else.
    Some(name) => "root \{name}"
    None => record_signature(fields)
  }
  match self.by_signature.get(signature) {
    Some(index) => {
      self.records[index].patterns.push(node.pattern)
      index
    }
    None => {
      let index = self.records.length()
      self.records.push({
        patterns: [node.pattern],
        fields,
        root,
        name: "",
        extra_name: "",
        order: 0,
      })
      self.by_signature[signature] = index
      index
    }
  }
}

///|
/// The fields of a record as text, in key order: two records with the same
/// text have the same fields of the same types.
fn record_signature(fields : Array[Field]) -> String {
  let parts = fields.map(field => {
    let optional = if field.optional { "?" } else { "" }
    "\{quote(field.key)}\{optional}:\{ty_signature(field.ty)}"
  })
  parts.sort()
  "{" + parts.join(",") + "}"
}

///|
fn ty_signature(ty : Ty) -> String {
  match ty {
    Bool => "Bool"
    Int32 => "Int32"
    Int64 => "Int64"
    Double => "Double"
    String => "String"
    Json(reason) => "Json(\{quote(reason)})"
    Array(item) => "Array[\{ty_signature(item)}]"
    Nullable(inner) => "Nullable[\{ty_signature(inner)}]"
    Record(index) => "Record[\{index}]"
  }
}

///|
fn times(count : Int32) -> String {
  if count == 1 {
    "once"
  } else {
    "\{count} times"
  }
}

///|
/// `a`, `a or b`, `a, b or c`.
fn join_words(words : Array[String], last : String) -> String {
  match words.length() {
    0 => ""
    1 => words[0]
    n => words[:n - 1].join(", ") + " \{last} " + words[n - 1]
  }
}
