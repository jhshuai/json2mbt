// Names for structs and fields. JSON keys can be anything; MoonBit names
// cannot. Every key keeps its exact text in the generated code, so a name only
// has to be valid, distinct and readable.

///|
/// Words that cannot name a field: the keywords listed in the MoonBit
/// documentation, and every word that moonc 1.0.0-rc2 rejects or warns about
/// as the name of a field (found by compiling a struct with each of about 280
/// keywords of other languages as a field name). `enumview` crashes it.
let reserved_words : Set[String] = Set([
  "_", "abstract", "alias", "and", "anyframe", "anytype", "as", "asm", "assert",
  "async", "atomic", "await", "break", "catch", "comptime", "const", "constructor",
  "continue", "declare", "defer", "derive", "do", "dyn", "else", "enum", "enumview",
  "errdefer", "export", "extenum", "extern", "false", "final", "finally", "fn", "for",
  "guard", "if", "impl", "import", "in", "include", "inherit", "is", "lazy", "let",
  "letrec", "lexmatch", "lexscan", "local", "loop", "macro", "match", "method", "module",
  "move", "mut", "namespace", "nobreak", "nocancel", "noraise", "orelse", "override",
  "package", "priv", "proof_assert", "proof_let", "protected", "pub", "raise", "readonly",
  "recur", "ref", "resume", "return", "sealed", "Self", "static", "struct", "suberror",
  "super", "test", "threadlocal", "throw", "trait", "true", "try", "type", "typeof",
  "unsafe", "use", "using", "var", "virtual", "void", "volatile", "where", "while",
  "with", "yield",
])

///|
/// Names a struct cannot take: the types and traits every MoonBit package
/// sees, and the helpers of the generated code.
let reserved_type_names : Set[String] = Set([
  "Add", "ArgsLoc", "Array", "ArrayView", "AsyncBytesLexbuf", "AsyncLexbuf", "BenchError",
  "BigInt", "BitAnd", "BitOr", "BitXOr", "Bool", "Buffer", "Byte", "Bytes", "BytesLexbuf",
  "BytesRegex", "BytesScannable", "BytesScanner", "BytesView", "Char", "Compare",
  "Debug", "Default", "Div", "Double", "Eq", "Error", "Failure", "FixedArray", "Float",
  "FromJson", "FuncRef", "Hash", "Hasher", "InspectError", "Int", "Int8", "Int16",
  "Int32", "Int64", "Iter", "Iter2", "Iterator", "Json", "Lazy", "Lexbuf", "Logger",
  "Map", "Mod", "Mul", "MutArrayView", "Neg", "ObjectReader", "ObjectWriter", "Option",
  "ReadOnlyArray", "Ref", "Regex", "Repr", "Result", "Scannable", "Self", "Set",
  "Shl", "Show", "Shr", "SnapshotError", "SourceLoc", "String", "StringBuilder",
  "StringScanner", "StringView", "Sub", "ToJson", "ToStringView", "UInt", "UInt8",
  "UInt16", "UInt32", "UInt64", "UninitializedArray", "Unit", "V128",
])

///|
/// Splits a key into words: at every character that is not an ASCII letter or
/// digit, and where a lowercase letter or digit meets an uppercase one, as in
/// `htmlURL` or `XMLHttpRequest`.
fn words(text : String) -> Array[String] {
  let result = []
  let word = StringBuilder()
  let chars = text.to_array()
  for i, c in chars {
    if !is_ascii_alphanumeric(c) {
      flush_word(word, result)
      continue
    }
    if i > 0 && is_ascii_upper(c) {
      let previous = chars[i - 1]
      let next_lower = i + 1 < chars.length() && is_ascii_lower(chars[i + 1])
      if is_ascii_lower(previous) ||
        is_digit_char(previous) ||
        (is_ascii_upper(previous) && next_lower) {
        flush_word(word, result)
      }
    }
    word.write_char(c)
  }
  flush_word(word, result)
  result
}

///|
fn flush_word(word : StringBuilder, result : Array[String]) -> Unit {
  let text = word.to_string()
  if text != "" {
    result.push(text)
  }
  word.reset()
}

///|
fn is_ascii_upper(c : Char) -> Bool {
  c >= 'A' && c <= 'Z'
}

///|
fn is_ascii_lower(c : Char) -> Bool {
  c >= 'a' && c <= 'z'
}

///|
fn is_digit_char(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_ascii_alphanumeric(c : Char) -> Bool {
  is_ascii_upper(c) || is_ascii_lower(c) || is_digit_char(c)
}

///|
/// A field name for a key, before it is made distinct from the other fields:
/// `htmlUrl` becomes `html_url`, `type` becomes `type_`, `404` becomes `_404`,
/// and a key without ASCII letters or digits becomes `field`.
fn field_name(key : String) -> String {
  let parts = words(key).map(word => word.to_lower())
  if parts.length() == 0 {
    return "field"
  }
  let name = parts.join("_")
  if is_digit_char(name.get_char(0).unwrap()) {
    "_" + name
  } else if reserved_words.contains(name) {
    name + "_"
  } else {
    name
  }
}

///|
/// A type name for a key or a name: `pull_request` becomes `PullRequest`. A
/// name that would start with a digit gets a `T` in front; one without ASCII
/// letters or digits becomes `Object`.
fn type_name(seed : String) -> String {
  let parts = words(seed)
  if parts.length() == 0 {
    return "Object"
  }
  let name = StringBuilder()
  for part in parts {
    let lower = part.to_lower()
    name.write_string(lower.unsafe_substring(start=0, end=1).to_upper())
    name.write_string(lower.unsafe_substring(start=1, end=lower.length()))
  }
  let result = name.to_string()
  if is_digit_char(result.get_char(0).unwrap()) {
    "T" + result
  } else {
    result
  }
}

///|
/// The seed of the name of the items of an array named by `seed`: its last
/// word in the singular, or `Item` added when the singular is not known.
fn item_seed(seed : String) -> String {
  let parts = words(seed)
  if parts.length() == 0 {
    return "item"
  }
  let last = parts[parts.length() - 1]
  let singular = singular_of(last)
  if singular == last {
    parts.push("item")
  } else {
    parts[parts.length() - 1] = singular
  }
  parts.join("_")
}

///|
/// Plurals that the rules of `singular_of` get wrong.
let irregular_plurals : Map[String, String] = {
  "aliases": "alias",
  "buses": "bus",
  "caches": "cache",
  "children": "child",
  "indices": "index",
  "matrices": "matrix",
  "men": "man",
  "people": "person",
  "statuses": "status",
  "vertices": "vertex",
  "women": "woman",
}

///|
/// The singular of an English plural, by a few safe rules; a word the rules
/// do not cover is returned as it is.
fn singular_of(word : String) -> String {
  let lower = word.to_lower()
  if irregular_plurals.get(lower) is Some(singular) {
    // Keep the case of the first letter.
    return if is_ascii_upper(word.get_char(0).unwrap()) {
      singular.unsafe_substring(start=0, end=1).to_upper() +
      singular.unsafe_substring(start=1, end=singular.length())
    } else {
      singular
    }
  }
  let n = word.length()
  let cut = (k : Int32) => word.unsafe_substring(start=0, end=n - k)
  if n > 3 && lower.has_suffix("ies") {
    cut(3) +
    (if is_ascii_upper(word.get_char(n - 1).unwrap()) { "Y" } else { "y" })
  } else if n > 4 &&
    (
      lower.has_suffix("sses") ||
      lower.has_suffix("shes") ||
      lower.has_suffix("ches") ||
      lower.has_suffix("xes") ||
      lower.has_suffix("zzes")
    ) {
    cut(2)
  } else if n > 1 &&
    lower.has_suffix("s") &&
    !lower.has_suffix("ss") &&
    !lower.has_suffix("us") &&
    !lower.has_suffix("is") {
    cut(1)
  } else {
    word
  }
}

///|
/// Whether a name given for a root can name a struct.
fn valid_root_name(name : String) -> Bool {
  match name.get_char(0) {
    Some(first) if is_ascii_upper(first) =>
      name.iter().all(c => is_ascii_alphanumeric(c) || c == '_') &&
      !reserved_type_names.contains(name)
    _ => false
  }
}

///|
/// Gives every record and union a name, walking the types from the roots in
/// the order of their fields, so that a type takes its name from the first
/// place it is found.
fn Inference::name_records(
  self : Inference,
  roots : Array[(String, Ty)],
) -> Unit {
  let taken : Set[String] = Set::from_iter(reserved_type_names.iter())
  // The names of the roots come first: they were asked for.
  for root in roots {
    taken.insert(root.0)
  }
  // Then the types of the formats, which keep their names unless a root has
  // one: a struct found at a key such as `date` is named after its parent.
  for format in string_formats {
    if self.format_names[format.index()] != "" {
      let name = distinct_type_name(format.type_name(), "", taken)
      taken.insert(name)
      self.format_names[format.index()] = name
    }
  }
  for root in roots {
    let (name, ty) = root
    match ty {
      Record(index) => self.name_record(index, name, taken)
      Union(index) => self.name_union(index, name, name, taken)
      Tagged(index) => self.name_tagged(index, name, taken)
      // The root is a tuple struct around this type. Items of an array and
      // values of a map are named after the root; anything else gets `Value`
      // after its name.
      Array(_) | MapOf(_) => self.name_ty(ty, name, name, taken)
      _ => self.name_ty(ty, name + "Value", name, taken)
    }
  }
}

///|
fn Inference::name_record(
  self : Inference,
  index : Int32,
  name : String,
  taken : Set[String],
) -> Unit {
  self.records[index].name = name
  self.named.push(Record(index))
  self.name_fields(index, taken)
}

///|
/// Names a union and the types in its variants: the items of its arrays and
/// the values of its maps as those of any array or map at the place, and its
/// struct or tagged enum after the place with `Object` added, as the union
/// has the name of the place.
fn Inference::name_union(
  self : Inference,
  index : Int32,
  name : String,
  seed : String,
  taken : Set[String],
) -> Unit {
  self.unions[index].name = name
  self.named.push(Union(index))
  for variant in self.unions[index].variants {
    let variant_seed = if variant.ty is (Record(_) | Tagged(_)) {
      seed + "_object"
    } else {
      seed
    }
    self.name_ty(variant.ty, variant_seed, name, taken)
  }
}

///|
fn Inference::name_ty(
  self : Inference,
  ty : Ty,
  seed : String,
  parent : String,
  taken : Set[String],
) -> Unit {
  match ty {
    // Items of arrays and values of maps are named after the singular.
    Array(item) | MapOf(item) =>
      self.name_ty(item, item_seed(seed), parent, taken)
    Nullable(inner) => self.name_ty(inner, seed, parent, taken)
    Record(index) =>
      if self.records[index].name == "" {
        let name = distinct_type_name(type_name(seed), parent, taken)
        taken.insert(name)
        self.name_record(index, name, taken)
      }
    Union(index) =>
      if self.unions[index].name == "" {
        let name = distinct_type_name(type_name(seed), parent, taken)
        taken.insert(name)
        self.name_union(index, name, seed, taken)
      }
    Tagged(index) =>
      if self.tagged[index].name == "" {
        let name = distinct_type_name(type_name(seed), parent, taken)
        taken.insert(name)
        self.name_tagged(index, name, taken)
      }
    Bool | Int32 | Int64 | Double | String | Formatted(_) | Json(_) => ()
  }
}

///|
/// Names that a variant of a tagged enum cannot take: they would hide the
/// constructors of `Option`, `Result` and `Json` in the package, or `Other`.
let reserved_constructors : Array[String] = [
  "None", "Some", "Ok", "Err", "Null", "True", "False", "Other",
]

///|
/// Names a tagged enum, its variants after their strings, and the struct of
/// each variant after the variant and the last word of the enum: `push` in
/// `Event` gives the variant `Push` and the struct `PushEvent`, and so does
/// `PushEvent` in `GithubEvent`.
fn Inference::name_tagged(
  self : Inference,
  index : Int32,
  name : String,
  taken : Set[String],
) -> Unit {
  let tagged = self.tagged[index]
  tagged.name = name
  self.named.push(Tagged(index))
  let used : Set[String] = Set::from_iter(reserved_constructors.iter())
  for variant in tagged.variants {
    let variant_name = distinct_type_name(type_name(variant.value), "", used)
    used.insert(variant_name)
    variant.name = variant_name
  }
  let last_word = type_name(words(name).last().unwrap_or(name))
  for variant in tagged.variants {
    if self.records[variant.record].name == "" {
      let seed = if variant.name.has_suffix(last_word) {
        variant.name
      } else {
        variant.name + last_word
      }
      let struct_name = distinct_type_name(seed, name, taken)
      taken.insert(struct_name)
      self.name_record(variant.record, struct_name, taken)
    }
  }
}

///|
fn Inference::name_fields(
  self : Inference,
  index : Int32,
  taken : Set[String],
) -> Unit {
  let record = self.records[index]
  let used : Set[String] = Set([])
  for field in record.fields {
    field.name = distinct_field_name(field_name(field.key), used)
    used.insert(field.name)
  }
  record.extra_name = distinct_field_name("extra", used)
  for field in record.fields {
    self.name_ty(field.ty, field.key, record.name, taken)
  }
}

///|
/// `candidate` if it is free; else the name of the parent in front of it;
/// else either with the first free number after it.
fn distinct_type_name(
  candidate : String,
  parent : String,
  taken : Set[String],
) -> String {
  if !taken.contains(candidate) {
    return candidate
  }
  let longer = parent + candidate
  if !taken.contains(longer) {
    return longer
  }
  for n = 2; ; n = n + 1 {
    let numbered = "\{longer}\{n}"
    if !taken.contains(numbered) {
      return numbered
    }
  }
}

///|
fn distinct_field_name(candidate : String, used : Set[String]) -> String {
  if !used.contains(candidate) {
    return candidate
  }
  for n = 2; ; n = n + 1 {
    let numbered = "\{candidate}_\{n}"
    if !used.contains(numbered) {
      return numbered
    }
  }
}

///|
/// A struct name for a file name or any other text, as the command line tool
/// names a root after its first sample: `github-issue` becomes `GithubIssue`.
/// With `item`, it names one item of what the text names, as for a file of
/// JSON Lines: `github-events` becomes `GithubEvent`. The result may still be
/// the name of a builtin type, which `generate` rejects.
pub fn type_name_for(text : String, item~ : Bool = false) -> String {
  type_name(if item { item_seed(text) } else { text })
}
