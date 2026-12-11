// The json2mbt command: reads JSON samples and prints MoonBit types for them.

///|
let usage : String =
  #|Usage: json2mbt [OPTIONS] [--name NAME] SAMPLE... [--name NAME SAMPLE...]...
  #|
  #|Infers MoonBit types from JSON samples and prints them with FromJson and
  #|ToJson implementations. Nothing is written unless every sample decodes with
  #|the types and encodes back to the same JSON value.
  #|
  #|  SAMPLE                 a file with one JSON value, in UTF-8
  #|  --name NAME            the name of the type of the samples after it; by
  #|                         default it comes from the first file name, so
  #|                         issue.json gives Issue
  #|  -o, --output FILE      write the code to FILE instead of printing it
  #|  --test FILE            also write a white-box test, to name *_wbtest.mbt,
  #|                         that runs every sample through the code and
  #|                         checks that it comes back unchanged
  #|  --reject-unknown-keys  make the decoders fail on a key that no sample
  #|                         had, instead of keeping it in a field `extra`
  #|  --int64                use Int64 for every integer, not only for those
  #|                         beyond Int32
  #|  --map POINTER          type the objects at POINTER as Map[String, T], for
  #|                         objects whose keys are data such as names of
  #|                         currencies; POINTER is a JSON Pointer with * for
  #|                         any array index or key of a map, such as
  #|                         /items/*/scores. Objects whose keys all start with
  #|                         a digit are maps anyway. May be given more than once
  #|  --tag POINTER          tell the objects at the place of POINTER apart by
  #|                         the string at the key it ends with, such as
  #|                         /events/*/type: they become an enum with a struct
  #|                         for each string seen. May be given more than once
  #|  --help                 print this help
  #|
  #|Put the code and the test in a package of their own: they define private
  #|helpers. Warnings and errors go to standard error.
  #|
  #|Exit status: 0 if code was written, 1 if the samples were rejected, 2 if the
  #|arguments of json2mbt itself are wrong.

///|
/// What a run does: what to print where, which files to write, and the exit
/// status.
priv struct Outcome {
  stdout : String
  stderr : String
  files : Array[(String, String)]
  status : Int32
}

///|
fn usage_error(message : String) -> Outcome {
  { stdout: "", stderr: "error: \{message}\n\n\{usage}", files: [], status: 2, }
}

///|
/// The name of a file without its directories and its extension.
fn file_stem(path : String) -> String {
  let mut start = 0
  for i, c in path.to_array() {
    if c == '/' || c == '\\' {
      start = i + 1
    }
  }
  let name = path.unsafe_substring(start~, end=path.length())
  match name.rev_find(".") {
    Some(dot) if dot > 0 => name.unsafe_substring(start=0, end=dot)
    _ => name
  }
}

///|
priv struct Group {
  name : String?
  paths : Array[String]
}

///|
/// Runs json2mbt on the arguments, reading files with `read_file`, which gives
/// the bytes of a file or why it cannot be read.
fn run(
  arguments : ArrayView[String],
  read_file : (String) -> Result[Bytes, String],
) -> Outcome {
  let groups : Array[Group] = []
  let mut output = None
  let mut test_output = None
  let mut unknown_keys = @json2mbt.UnknownKeys::Keep
  let mut integers = @json2mbt.Integers::Smallest
  let maps = []
  let tags = []
  let mut i = 0
  let value_of = (option : String) => {
    if i + 1 >= arguments.length() {
      return Err(usage_error("\{option} needs a value"))
    }
    i = i + 1
    Ok(arguments[i])
  }
  while i < arguments.length() {
    let argument = arguments[i]
    match argument {
      "--help" | "-h" =>
        return { stdout: usage, stderr: "", files: [], status: 0, }
      "--name" =>
        match value_of(argument) {
          Ok(name) => groups.push({ name: Some(name), paths: [], })
          Err(outcome) => return outcome
        }
      "-o" | "--output" =>
        match value_of(argument) {
          Ok(path) => output = Some(path)
          Err(outcome) => return outcome
        }
      "--test" =>
        match value_of(argument) {
          Ok(path) => test_output = Some(path)
          Err(outcome) => return outcome
        }
      "--map" =>
        match value_of(argument) {
          Ok(pointer) => maps.push(pointer)
          Err(outcome) => return outcome
        }
      "--tag" =>
        match value_of(argument) {
          Ok(pointer) => tags.push(pointer)
          Err(outcome) => return outcome
        }
      "--reject-unknown-keys" => unknown_keys = Reject
      "--int64" => integers = AlwaysInt64
      _ =>
        if argument.has_prefix("-") && argument != "-" {
          return usage_error("unknown option \{argument}")
        } else {
          if groups.length() == 0 {
            groups.push({ name: None, paths: [], })
          }
          groups[groups.length() - 1].paths.push(argument)
        }
    }
    i = i + 1
  }
  if groups.length() == 0 {
    return usage_error("no samples")
  }
  for group in groups {
    if group.paths.length() == 0 {
      let name = group.name.unwrap_or("")
      return usage_error("--name \{name} has no samples after it")
    }
  }
  if output is Some(path) && test_output == Some(path) {
    return usage_error("the code and the test cannot go to the same file")
  }
  // Read every file, and report every one that cannot be read.
  let problems = StringBuilder()
  let roots = []
  for group in groups {
    let samples = []
    for path in group.paths {
      let bytes = match read_file(path) {
        Ok(bytes) => bytes
        Err(reason) => {
          problems.write_string("error[cannot-read] \{path}: \{reason}\n")
          continue
        }
      }
      let text = @utf8.decode(bytes) catch {
        _ => {
          problems.write_string(
            "error[invalid-utf8] \{path}: the file is not UTF-8\n  hint: JSON exchanged between systems must be UTF-8 (RFC 8259); convert it first\n",
          )
          continue
        }
      }
      samples.push(@json2mbt.Sample::{ label: path, text, })
    }
    let name = match group.name {
      Some(name) => name
      None => @json2mbt.type_name_for(file_stem(group.paths[0]))
    }
    roots.push(@json2mbt.Root::{ name, samples, })
  }
  if problems.to_string() != "" {
    return { stdout: "", stderr: problems.to_string(), files: [], status: 1, }
  }
  let generated = @json2mbt.generate(
    roots,
    unknown_keys~,
    integers~,
    maps~,
    tags~,
  ) catch {
    GenerateError(diagnostics) =>
      return { stdout: "", stderr: render(diagnostics), files: [], status: 1, }
  }
  let files = []
  let stdout = match output {
    Some(path) => {
      files.push((path, generated.code))
      ""
    }
    None => generated.code
  }
  if test_output is Some(path) {
    files.push((path, generated.tests))
  }
  { stdout, stderr: render(generated.warnings), files, status: 0, }
}

///|
fn render(diagnostics : Array[@json2mbt.Diagnostic]) -> String {
  let out = StringBuilder()
  for found in diagnostics {
    out.write_string(found.to_string())
    out.write_char('\n')
  }
  out.to_string()
}

///|
/// How many of the first arguments are the program: Node counts itself too.
#cfg(target="js")
let program_arguments : Int32 = 2

///|
#cfg(not(target="js"))
let program_arguments : Int32 = 1

///|
fn main {
  let arguments = @env.args()
  let skipped = arguments.length().min(program_arguments)
  let outcome = run(arguments[skipped:], path => {
    try @fs.read_file_to_bytes(path) catch {
      IOError(reason) => Err(reason)
    } noraise {
      bytes => Ok(bytes)
    }
  })
  let mut status = outcome.status
  for file in outcome.files {
    @fs.write_string_to_file(file.0, file.1) catch {
      IOError(reason) => {
        eprintln("error[cannot-write] \{file.0}: \{reason}")
        status = 1
      }
    }
  }
  if outcome.stderr != "" {
    eprintln(outcome.stderr.trim_end(chars="\n"))
  }
  if outcome.stdout != "" {
    println(outcome.stdout.trim_end(chars="\n"))
  }
  if status != 0 {
    @env.exit(status)
  }
}
