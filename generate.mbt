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
pub fn generate(
  roots : Array[Root],
  unknown_keys~ : UnknownKeys = Keep,
  integers~ : Integers = Smallest,
  maps~ : Array[String] = [],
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
    if root.samples.length() == 0 {
      errors.push(
        error_at(
          "no-samples",
          "\{root.name} has no samples",
          hint="give at least one sample of it",
        ),
      )
    }
  }
  // Parse everything first, so that every broken sample is reported at once.
  let parsed = roots.map(root => {
    let samples = []
    for sample in root.samples {
      match parse_sample(sample) {
        Ok(json) => samples.push((sample.label, json))
        Err(found) => errors.push(found)
      }
    }
    (root.name, samples)
  })
  if errors.length() > 0 {
    raise GenerateError(errors)
  }
  let inference = Inference::new(integers, maps~)
  let types = parsed.map(root => {
    let (name, samples) = root
    let node = Node::new("")
    for sample in samples {
      node.add(sample.1, Top, sample.0)
    }
    (name, inference.resolve(node, root=name))
  })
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
  { code, tests: write_tests(parsed), warnings: inference.warnings, }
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
