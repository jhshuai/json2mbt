// Inference runs in two steps. `Node::add` folds every value found at one
// place of the samples into a `Node`: how often each kind of value occurred,
// and for objects and arrays, the nodes of their contents. `Inference::resolve`
// then turns the nodes into types: a struct, a map where the keys of objects
// are data rather than names, an enum where there is more than one kind of
// value or where a key tells objects apart, and `Json` with a warning where
// no type fits.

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
/// JSON Pointer where `*` stands for any array index or key of a map.
priv struct Node {
  pattern : String
  /// The places whose objects are told apart by the string at a key, with
  /// the key. Every node shares it, and looks up its own place when made.
  tags : Map[String, String]
  /// The key that tells the objects here apart, if this is such a place.
  mut tag : String?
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
  /// How many of the strings are in each format, by `StringFormat::index`.
  formatted : FixedArray[Int32]
  mut arrays : Int32
  mut items : Node?
  mut objects : Int32
  fields : Array[FieldNode]
  field_index : Map[String, Int32]
  /// Where `tag` is set: the objects by the string at the key, in the order
  /// the strings were first seen. Their fields are not in `fields`.
  variants : Array[(String, Node)]
  variant_index : Map[String, Int32]
  /// Where `tag` is set: an object without a string at the key.
  mut untagged : Example?
  /// Whether objects folded in by `absorb` were told apart differently from
  /// the objects here, which json2mbt cannot type.
  mut mixed_tags : Bool
}

///|
priv struct FieldNode {
  key : String
  node : Node
  mut present : Int32
}

///|
fn Node::new(pattern : String, tags : Map[String, String]) -> Node {
  {
    pattern,
    tags,
    tag: tags.get(pattern),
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
    formatted: FixedArray::make(string_formats.length(), 0),
    arrays: 0,
    items: None,
    objects: 0,
    fields: [],
    field_index: Map([]),
    variants: [],
    variant_index: Map([]),
    untagged: None,
    mixed_tags: false,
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
    String(text) => self.add_string(text)
    Array(items) => {
      self.arrays = self.arrays + 1
      if items.length() > 0 {
        let node = self.items_node()
        for i, item in items {
          node.add(item, Index(path, i), label)
        }
      }
    }
    Object(object) => {
      self.objects = self.objects + 1
      if self.tag is Some(key) {
        match object.get(key) {
          Some(String(value)) => self.variant(value).add(json, path, label)
          _ =>
            if self.untagged is None {
              self.untagged = Some({
                sample: label,
                pointer: path.pointer(),
                text: "",
              })
            }
        }
        return
      }
      for key, value in object {
        let field = self.field(key)
        field.present = field.present + 1
        field.node.add(value, Key(path, key), label)
      }
    }
  }
}

///|
/// Folds a string into the node, which has counted it as a value.
fn Node::add_string(self : Node, text : String) -> Unit {
  self.strings = self.strings + 1
  if format_of(text) is Some(format) {
    self.formatted[format.index()] += 1
  }
}

///|
/// The node of the items of the arrays seen here.
fn Node::items_node(self : Node) -> Node {
  match self.items {
    Some(node) => node
    None => {
      let node = Node::new(self.pattern + "/*", self.tags)
      self.items = Some(node)
      node
    }
  }
}

///|
/// The field of the objects seen here with the key.
fn Node::field(self : Node, key : String) -> FieldNode {
  match self.field_index.get(key) {
    Some(i) => self.fields[i]
    None => {
      let field = {
        key,
        node: Node::new(self.pattern + "/" + pointer_token(key), self.tags),
        present: 0,
      }
      self.field_index[key] = self.fields.length()
      self.fields.push(field)
      field
    }
  }
}

///|
/// The node of the objects here whose tag is `value`. It is at the same place
/// but is not told apart again.
fn Node::variant(self : Node, value : String) -> Node {
  match self.variant_index.get(value) {
    Some(i) => self.variants[i].1
    None => {
      let node = { ..Node::new(self.pattern, self.tags), tag: None, }
      self.variant_index[value] = self.variants.length()
      self.variants.push((value, node))
      node
    }
  }
}

///|
/// Folds everything seen at `other` into the node, as if its values had been
/// found here. The values of a map, found under many keys, become one node
/// this way.
fn Node::absorb(self : Node, other : Node) -> Unit {
  self.values = self.values + other.values
  self.nulls = self.nulls + other.nulls
  self.bools = self.bools + other.bools
  self.numbers = self.numbers + other.numbers
  self.int64s = self.int64s + other.int64s
  self.fractions = self.fractions + other.fractions
  if self.beyond_double is None {
    self.beyond_double = other.beyond_double
  }
  if self.huge is None {
    self.huge = other.huge
  }
  if self.inexact is None {
    self.inexact = other.inexact
  }
  self.strings = self.strings + other.strings
  for i, count in other.formatted {
    self.formatted[i] += count
  }
  self.arrays = self.arrays + other.arrays
  if other.items is Some(items) {
    self.items_node().absorb(items)
  }
  self.objects = self.objects + other.objects
  for field in other.fields {
    let mine = self.field(field.key)
    mine.present = mine.present + field.present
    mine.node.absorb(field.node)
  }
  for variant in other.variants {
    self.variant(variant.0).absorb(variant.1)
  }
  if self.untagged is None {
    self.untagged = other.untagged
  }
  if (other.objects > 0 && self.tag != other.tag) || other.mixed_tags {
    self.mixed_tags = true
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
  /// Strings in a format, with a type of their own in the generated code.
  Formatted(StringFormat)
  /// Any JSON value, kept as it is; the reason is shown in a comment.
  Json(String)
  Array(Ty)
  /// `null` or a value of the type.
  Nullable(Ty)
  /// A struct, by its index in `Inference::records`.
  Record(Int32)
  /// `Map[String, T]`, for objects whose keys are data, such as ids.
  MapOf(Ty)
  /// An enum with a variant for each kind of value, by its index in
  /// `Inference::unions`.
  Union(Int32)
  /// An enum with a variant for each string at the key that tells objects
  /// apart, by its index in `Inference::tagged`.
  Tagged(Int32)
}

///|
/// The kinds of JSON values other than null, in the order json2mbt lists them.
#derive(Eq)
priv enum Kind {
  BoolKind
  NumberKind
  StringKind
  ArrayKind
  ObjectKind
}

///|
/// The name of the variant of an enum that holds values of the kind.
fn Kind::variant(self : Kind) -> String {
  match self {
    BoolKind => "Bool"
    NumberKind => "Number"
    StringKind => "String"
    ArrayKind => "Array"
    ObjectKind => "Object"
  }
}

///|
fn Kind::described(self : Kind) -> String {
  match self {
    BoolKind => "a boolean"
    NumberKind => "a number"
    StringKind => "a string"
    ArrayKind => "an array"
    ObjectKind => "an object"
  }
}

///|
/// A pattern of MoonBit that matches the JSON values of the kind.
fn Kind::pattern(self : Kind) -> String {
  match self {
    BoolKind => "True | False"
    NumberKind => "Number(_, ..)"
    StringKind => "String(_)"
    ArrayKind => "Array(_)"
    ObjectKind => "Object(_)"
  }
}

///|
fn kind_of(json : Json) -> Kind? {
  match json {
    Null => None
    True | False => Some(BoolKind)
    Number(_, ..) => Some(NumberKind)
    String(_) => Some(StringKind)
    Array(_) => Some(ArrayKind)
    Object(_) => Some(ObjectKind)
  }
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
  /// For the objects of a variant of a tagged enum: the key that tells them
  /// apart, which is not a field, and its string.
  tag : (String, String)?
  mut name : String
  mut extra_name : String
}

///|
/// An enum to generate, for a place where the samples have more than one kind
/// of value. Its variants hold one kind each, so the generated decoder picks
/// the variant by the kind of the JSON value and never has to guess.
priv struct Union {
  patterns : Array[String]
  variants : Array[Variant]
  /// Whether this is the type of a root, which is never merged with another.
  root : String?
  mut name : String
}

///|
priv struct Variant {
  kind : Kind
  ty : Ty
}

///|
/// An enum to generate for objects told apart by the string at a key, such
/// as `"type"`: a variant with a struct for each string seen, and `Other` for
/// the rest unless unknown keys are rejected.
priv struct TaggedUnion {
  patterns : Array[String]
  key : String
  variants : Array[TagVariant]
  other : Bool
  root : String?
  mut name : String
}

///|
priv struct TagVariant {
  value : String
  /// The struct, by its index in `Inference::records`.
  record : Int32
  mut name : String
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
  unknown_keys : UnknownKeys
  /// Whether strings that are all in a format get the type of the format.
  formats : Bool
  /// The names of the types of the formats, by `StringFormat::index`: empty
  /// until a place is found to be in the format, then the name it is given.
  format_names : FixedArray[String]
  /// The places given as maps, and whether objects were found there.
  maps : Map[String, Bool]
  /// The places told apart by a key where objects were found.
  tags_found : Set[String]
  records : Array[Record]
  /// Records by the text of their fields, to give one struct to objects of the
  /// same shape.
  by_signature : Map[String, Int32]
  unions : Array[Union]
  /// Unions by the text of their variants, likewise.
  union_by_signature : Map[String, Int32]
  tagged : Array[TaggedUnion]
  tagged_by_signature : Map[String, Int32]
  /// The records and unions in the order they were named, which is the order
  /// they are written in.
  named : Array[Ty]
  warnings : Array[Diagnostic]
  /// Samples that cannot be typed as they were asked to be.
  errors : Array[Diagnostic]
}

///|
fn Inference::new(
  integers : Integers,
  unknown_keys~ : UnknownKeys = Keep,
  maps~ : Array[String] = [],
  formats~ : Bool = true,
) -> Inference {
  {
    integers,
    unknown_keys,
    formats,
    format_names: FixedArray::make(string_formats.length(), ""),
    maps: Map::from_iter(maps.iter().map(pattern => (pattern, false))),
    tags_found: Set([]),
    records: [],
    by_signature: Map([]),
    unions: [],
    union_by_signature: Map([]),
    tagged: [],
    tagged_by_signature: Map([]),
    named: [],
    warnings: [],
    errors: [],
  }
}

///|
fn Inference::warn(
  self : Inference,
  code : String,
  pattern : String,
  message : String,
  hint~ : String = "",
) -> Unit {
  let warning = warning_at(
    code,
    message,
    hint~,
    pointer=display_pattern(pattern),
  )
  // The structs of a tagged enum are at one place, and may say the same.
  if !self.warnings.contains(warning) {
    self.warnings.push(warning)
  }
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
    kinds.push(BoolKind)
  }
  if node.numbers > 0 {
    kinds.push(NumberKind)
  }
  if node.strings > 0 {
    kinds.push(StringKind)
  }
  if node.arrays > 0 {
    kinds.push(ArrayKind)
  }
  if node.objects > 0 {
    kinds.push(ObjectKind)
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
  let base = if kinds.length() > 1 {
    Union(self.resolve_union(node, kinds, root))
  } else {
    self.resolve_kind(node, kinds[0], root)
  }
  if node.nulls > 0 && !(base is Json(_)) {
    Nullable(base)
  } else {
    base
  }
}

///|
/// The type of the values of one kind seen at `node`.
fn Inference::resolve_kind(
  self : Inference,
  node : Node,
  kind : Kind,
  root : String?,
) -> Ty {
  match kind {
    BoolKind => Bool
    NumberKind => self.resolve_number(node)
    StringKind => self.resolve_string(node)
    ArrayKind => Array(self.resolve_items(node))
    ObjectKind =>
      if node.mixed_tags {
        self.tags_found.insert(node.pattern)
        self.errors.push(
          error_at(
            "invalid-tag",
            "the objects here are told apart by a key in some places and not in others, which json2mbt cannot type",
            hint="a place told apart with --tag cannot be the values of a map yet",
            pointer=display_pattern(node.pattern),
          ),
        )
        Json("the objects here cannot be typed")
      } else if node.tag is Some(key) {
        self.resolve_tagged(node, key, root)
      } else if self.is_map(node) {
        MapOf(self.resolve_values(node))
      } else {
        Record(self.resolve_record(node, root))
      }
  }
}

///|
/// An enum for the objects at `node`, told apart by the string at `key`.
fn Inference::resolve_tagged(
  self : Inference,
  node : Node,
  key : String,
  root : String?,
) -> Ty {
  self.tags_found.insert(node.pattern)
  if node.untagged is Some(example) {
    self.errors.push(
      error_at(
        "invalid-tag",
        "the objects here are told apart by \{quote(key)}, but this one has no string there",
        hint="give a place where every object has a string at the key",
        sample=example.sample,
        pointer=example.pointer,
      ),
    )
    return Json("the objects here cannot be typed")
  }
  let variants = node.variants.map(variant => {
    value: variant.0,
    record: self.resolve_record(variant.1, None, tag=(key, variant.0)),
    name: "",
  })
  let other = self.unknown_keys == Keep
  let signature = match root {
    Some(name) => "root \{name}"
    None => {
      let parts = variants.map(variant => {
        "\{quote(variant.value)}:\{variant.record}"
      })
      "\{quote(key)}{\{parts.join(",")}}\{other}"
    }
  }
  match self.tagged_by_signature.get(signature) {
    Some(index) => {
      self.tagged[index].patterns.push(node.pattern)
      Tagged(index)
    }
    None => {
      let index = self.tagged.length()
      self.tagged.push({
        patterns: [node.pattern],
        key,
        variants,
        other,
        root,
        name: "",
      })
      self.tagged_by_signature[signature] = index
      Tagged(index)
    }
  }
}

///|
/// Whether the objects seen at `node` are maps rather than structs: the place
/// was given as a map, or every key seen there starts with a digit, as ids,
/// dates, versions and HTTP status codes do, and names of fields do not.
fn Inference::is_map(self : Inference, node : Node) -> Bool {
  if self.maps.contains(node.pattern) {
    self.maps[node.pattern] = true
    return true
  }
  node.fields.length() > 0 &&
  node.fields
  .iter()
  .all(field => field.key.get_char(0) is Some(c) && is_digit_char(c))
}

///|
/// The type of the values of the maps seen at `node`: the values under every
/// key, folded into one node.
fn Inference::resolve_values(self : Inference, node : Node) -> Ty {
  let values = Node::new(node.pattern + "/*", node.tags)
  for field in node.fields {
    values.absorb(field.node)
  }
  if values.values == 0 {
    self.warn(
      "only-empty-objects",
      node.pattern,
      "every object here is empty, so the type of its values is unknown; typed as Map[String, Json]",
      hint="add a sample where it has keys",
    )
    return Json("every object in the samples was empty")
  }
  self.resolve(values)
}

///|
/// An enum with a variant for each of the kinds of values seen at `node`.
fn Inference::resolve_union(
  self : Inference,
  node : Node,
  kinds : Array[Kind],
  root : String?,
) -> Int32 {
  let variants = kinds.map(kind => {
    kind,
    ty: self.resolve_kind(node, kind, None),
  })
  let signature = match root {
    Some(name) => "root \{name}"
    None =>
      variants
      .map(variant => "\{variant.kind.variant()}(\{ty_signature(variant.ty)})")
      .join("|")
  }
  match self.union_by_signature.get(signature) {
    Some(index) => {
      self.unions[index].patterns.push(node.pattern)
      index
    }
    None => {
      let index = self.unions.length()
      self.unions.push({ patterns: [node.pattern], variants, root, name: "", })
      self.union_by_signature[signature] = index
      index
    }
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
      // An example without text is the Int64 of a saved schema.
      let integer = if example.text == "" {
        "the integers of Int64 that \{example.sample} has here may be beyond what a Double holds"
      } else {
        "a Double cannot hold the integer \{example.text} in \{example.sample} at \{display_pattern(example.pointer)} exactly"
      }
      self.warn(
        "inexact-number",
        node.pattern,
        "the numbers here have fractions, and \{integer}; typed as Json, which keeps every digit",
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
/// The type of the strings seen at `node`: the type of their format if they
/// are all in one.
fn Inference::resolve_string(self : Inference, node : Node) -> Ty {
  if self.formats {
    for format in string_formats {
      if node.formatted[format.index()] == node.strings {
        // Taken; `name_records` gives it its name.
        self.format_names[format.index()] = format.type_name()
        return Formatted(format)
      }
    }
  }
  String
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
  tag? : (String, String),
) -> Int32 {
  let fields = []
  for field in node.fields {
    if tag is Some((key, _)) && field.key == key {
      continue
    }
    fields.push({
      key: field.key,
      ty: self.resolve(field.node),
      optional: field.present < node.objects,
      name: "",
    })
  }
  let signature = match (root, tag) {
    // A root never merges with anything else.
    (Some(name), _) => "root \{name}"
    (None, None) => record_signature(fields)
    (None, Some((key, value))) =>
      "tag \{quote(key)}=\{quote(value)} " + record_signature(fields)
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
        tag,
        name: "",
        extra_name: "",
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
    Formatted(format) => format.type_name()
    Json(reason) => "Json(\{quote(reason)})"
    Array(item) => "Array[\{ty_signature(item)}]"
    Nullable(inner) => "Nullable[\{ty_signature(inner)}]"
    MapOf(value) => "Map[\{ty_signature(value)}]"
    Record(index) => "Record[\{index}]"
    Union(index) => "Union[\{index}]"
    Tagged(index) => "Tagged[\{index}]"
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
