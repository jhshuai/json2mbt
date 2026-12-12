///|
/// What `generate` produced.
pub struct Generated {
  /// The MoonBit code: the types, their FromJson and ToJson implementations,
  /// and private helpers. It needs `moonbitlang/core/json` and nothing else,
  /// and belongs in a package of its own.
  code : String
  /// A white-box test file (`*_wbtest.mbt`) for the same package that runs
  /// every sample through the code and checks that it comes back unchanged.
  tests : String
  /// A JSON Schema (draft 2020-12) of each root, by its name: the JSON
  /// values its decoder accepts, as far as JSON Schema can say it, to check
  /// JSON with other tools.
  schemas : Map[String, String]
  /// Where the types are less precise than they could be, such as a field
  /// typed as `Json` because it was only ever null.
  warnings : Array[Diagnostic]
}

///|
/// Infers MoonBit types from the samples of each root and writes them with
/// FromJson and ToJson implementations.
///
/// Nothing is written unless every sample decodes with the types and encodes
/// back to the same JSON value, numbers compared by their exact decimal value.
/// Samples that are not strict JSON, such as an object with a key twice, are
/// rejected, and so are root names that cannot name a struct. Every error is
/// reported, not only the first one.
///
/// `maps` are places whose objects are maps, `Map[String, T]`, rather than
/// structs, given as JSON Pointers from the root of every root type, with
/// `*` for any array index or key of a map, such as `/items/*/scores`. Objects
/// whose keys all start with a digit are maps without being given.
///
/// `tags` are keys whose strings tell objects apart, given as JSON Pointers
/// to the key, such as `/events/*/type`: the objects at `/events/*` become an
/// enum with a variant and a struct for each string seen at `type`, and,
/// unless unknown keys are rejected, a variant `Other(Json)` for the rest.
///
/// With `formats`, a place whose strings are all dates and times as RFC 3339
/// writes them, such as `2024-05-01T12:30:00Z`, all dates, such as
/// `2024-05-01`, or all UUIDs gets the type `DateTime`, `Date` or `Uuid`,
/// which the generated code defines: it checks the text when decoding, keeps
/// it for encoding, and gives its parts. Without, they are `String`.
///
/// `widen` gives roots, by name, a JSON Schema that json2mbt wrote for them
/// before. Its values are taken as those of samples, so that the types fit
/// the samples it was made from as well as the new ones, which need not be
/// at hand. A root with a schema may have no samples. Only the new samples
/// are checked and go into the test file.
pub fn generate(
  roots : Array[Root],
  unknown_keys~ : UnknownKeys = Keep,
  integers~ : Integers = Smallest,
  maps~ : Array[String] = [],
  tags~ : Array[String] = [],
  formats~ : Bool = true,
  widen~ : Map[String, SavedSchema] = Map([]),
) -> Generated raise GenerateError {
  let errors = []
  let names : Set[String] = Set([])
  if roots.length() == 0 {
    errors.push(
      error_at(
        "no-samples",
        "there is nothing to generate",
        hint="give at least one sample",
      ),
    )
  }
  for root in roots {
    if !valid_root_name(root.name) {
      errors.push(
        error_at(
          "invalid-name",
          "\{quote(root.name)} cannot name a struct",
          hint="use an uppercase ASCII letter, then ASCII letters, digits or underscores, and not the name of a builtin type such as String or Json",
        ),
      )
    } else if names.contains(root.name) {
      errors.push(
        error_at(
          "invalid-name",
          "two roots are named \{quote(root.name)}",
          hint="give every root a name of its own",
        ),
      )
    }
    names.insert(root.name)
    if root.samples.length() == 0 && !widen.contains(root.name) {
      errors.push(
        error_at(
          "no-samples",
          "\{root.name} has no samples",
          hint="give at least one sample of it",
        ),
      )
    }
  }
  let tag_keys : Map[String, String] = Map([])
  for pointer in tags {
    match split_pointer(pointer) {
      Some((place, key)) if !tag_keys.contains(place) => tag_keys[place] = key
      Some((place, _)) =>
        errors.push(
          error_at(
            "invalid-tag",
            "two keys are given to tell apart the objects at \{display_pattern(place)}",
            hint="give one key for each place",
          ),
        )
      None =>
        errors.push(
          error_at(
            "invalid-tag",
            "\{quote(pointer)} is not a JSON Pointer to a key",
            hint="give the key as a JSON Pointer from the root, with * for any array index or key of a map, such as /events/*/type",
          ),
        )
    }
  }
  for name, saved in widen {
    if !names.contains(name) {
      errors.push(
        error_at(
          "invalid-schema",
          "the schema is given to widen \{quote(name)}, but no root has that name",
          sample=saved.label,
        ),
      )
    }
  }
  let inference = Inference::new(integers, unknown_keys~, maps~, formats~)
  // The saved schemas first, as the earlier samples would have been.
  let nodes = roots.map(root => {
    let node = Node::new("", tag_keys)
    if widen.get(root.name) is Some(saved) {
      inference.add_schema(node, saved, errors)
    }
    node
  })
  // Parse everything first, so that every broken sample and schema is
  // reported at once.
  let parsed = roots.map(root => {
    let samples = []
    for sample in root.samples {
      samples.append(parse_sample(sample, errors))
    }
    (root.name, samples)
  })
  if errors.length() > 0 {
    raise GenerateError(errors)
  }
  let types = parsed.mapi((i, root) => {
    let (name, samples) = root
    let node = nodes[i]
    for sample in samples {
      node.add(sample.1, Top, sample.0)
    }
    (name, inference.resolve(node, root=name))
  })
  errors.append(inference.errors)
  for place, key in tag_keys {
    if !inference.tags_found.contains(place) {
      errors.push(
        error_at(
          "invalid-tag",
          "\{quote(place + "/" + pointer_token(key))} is given to tell objects apart, but no object of the samples is at that place",
          hint="give the key as a JSON Pointer from the root, with * for any array index or key of a map, such as /events/*/type",
        ),
      )
    }
  }
  for pattern, found in inference.maps {
    if !found {
      errors.push(
        error_at(
          "invalid-map",
          "\{quote(pattern)} is given as a map, but no object of the samples is at that place",
          hint="give the place as a JSON Pointer from the root, with * for any array index or key of a map, such as /items/*/scores",
        ),
      )
    }
  }
  inference.name_records(types)
  for i, root in parsed {
    for sample in root.1 {
      if inference.verify(types[i].1, sample.1, sample.0, unknown_keys)
        is Some(found) {
        errors.push(found)
      }
    }
  }
  if errors.length() > 0 {
    raise GenerateError(inference.warnings + errors)
  }
  let code = inference.write_code(types, unknown_keys)
  let (first, length) = longest_definition(code)
  if length > max_definition_lines {
    raise GenerateError(
      inference.warnings +
      [
        error_at(
          "too-large",
          "a definition of the generated code would take \{length} lines, more than the \{max_definition_lines} that moonc is known to accept: \{first}",
          hint="objects with this many distinct keys are not supported yet",
        ),
      ],
    )
  }
  let schemas = Map::from_iter(
    types
    .iter()
    .map(root => (root.0, inference.schema(root.0, root.1, unknown_keys))),
  )
  { code, tests: write_tests(parsed), schemas, warnings: inference.warnings, }
}

///|
/// A JSON Pointer to a key, such as `/events/*/type`, as the place of the
/// object, `/events/*`, and the key, `type`.
fn split_pointer(pointer : String) -> (String, String)? {
  guard pointer.has_prefix("/") && pointer.rev_find("/") is Some(slash) else {
    return None
  }
  let token = pointer.unsafe_substring(start=slash + 1, end=pointer.length())
  let key = token.replace_all(old="~1", new="/").replace_all(old="~0", new="~")
  Some((pointer.unsafe_substring(start=0, end=slash), key))
}

///|
/// moonc stops at about 16,380 lines in one top-level definition.
let max_definition_lines : Int32 = 16000

///|
/// The longest top-level definition of `code`: its first line that is not a
/// comment or an attribute, and its length in lines.
fn longest_definition(code : String) -> (String, Int32) {
  let mut longest = ("", 0)
  let mut first = ""
  let mut count = 0
  for line in code.split("\n") {
    if line == "///|" {
      first = ""
      count = 0
      continue
    }
    count = count + 1
    if first == "" && !line.has_prefix("//") && !line.has_prefix("#") {
      first = line.to_owned()
    }
    if count > longest.1 {
      longest = (first, count)
    }
  }
  longest
}
