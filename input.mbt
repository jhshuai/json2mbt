///|
/// A text to learn from, usually a file. `label` names it in diagnostics,
/// usually by its file name. The text is one JSON value, or with `json_lines`
/// a JSON value on each line that is not blank, as in JSON Lines: each value
/// is then a sample of its own, labelled with its line, such as
/// `events.jsonl:3`.
#derive(Eq, Debug)
pub(all) struct Sample {
  label : String
  text : String
  json_lines : Bool
}

///|
/// A sample of one JSON value, or with `json_lines` of JSON Lines.
pub fn Sample::new(
  label : String,
  text : String,
  json_lines~ : Bool = false,
) -> Sample {
  { label, text, json_lines, }
}

///|
/// A type to generate, and the samples of it.
#derive(Eq, Debug)
pub(all) struct Root {
  /// The name of the type, such as `Issue`: an uppercase ASCII letter, then
  /// ASCII letters and digits.
  name : String
  samples : Array[Sample]
}

///|
/// What the generated decoders do with a key that no sample had.
#derive(Eq, Debug)
pub(all) enum UnknownKeys {
  /// Keep it, with its value, in the field `extra` of the struct, and write
  /// it back when encoding.
  Keep
  /// Fail to decode the object.
  Reject
}

///|
/// Which integer type a number that only ever was an integer gets.
#derive(Eq, Debug)
pub(all) enum Integers {
  /// `Int32` while every sample fits in it, else `Int64`.
  Smallest
  /// Always `Int64`, for identifiers and counters that only happen to be small
  /// in the samples.
  AlwaysInt64
}

///|
/// Deepest nesting of arrays and objects that a sample may have. The parser
/// of `moonbitlang/core` takes any depth, but inference and the generated
/// decoders recurse once per level.
let max_depth : Int32 = 128

///|
/// How deeply arrays and objects nest in `json`, counted without recursion;
/// a scalar has depth 0.
fn nesting_depth(json : Json) -> Int32 {
  let stack = [(json, 0)]
  let mut deepest = 0
  while stack.pop() is Some((value, depth)) {
    match value {
      Array(items) => {
        deepest = deepest.max(depth + 1)
        for item in items {
          stack.push((item, depth + 1))
        }
      }
      Object(object) => {
        deepest = deepest.max(depth + 1)
        for _, item in object {
          stack.push((item, depth + 1))
        }
      }
      _ => ()
    }
  }
  deepest
}

///|
/// The JSON values of a sample, each with the label that names it, such as
/// `events.jsonl:3` for a value of JSON Lines. What cannot be parsed goes to
/// `errors`.
fn parse_sample(
  sample : Sample,
  errors : Array[Diagnostic],
) -> Array[(String, Json)] {
  // A byte order mark is not part of JSON, but editors on Windows write one.
  let text = if sample.text.has_prefix("\u{FEFF}") {
    sample.text.unsafe_substring(start=1, end=sample.text.length())
  } else {
    sample.text
  }
  if !sample.json_lines {
    match parse_value(text, sample.label, sample.label, 1) {
      Ok(json) => return [(sample.label, json)]
      Err(found) => {
        errors.push(
          if found.code == "invalid-json" && looks_like_json_lines(text) {
            {
              ..found,
              hint: "it has a JSON value on each line, which is JSON Lines; read it as such, with --lines or as a file named *.jsonl",
            }
          } else {
            found
          },
        )
        return []
      }
    }
  }
  let values = []
  let before = errors.length()
  let mut number = 0
  for line in text.split("\n") {
    number = number + 1
    if line.trim(chars=" \t\r") == "" {
      continue
    }
    if errors.length() - before == max_line_errors {
      errors.push(
        error_at(
          "invalid-json",
          "more lines are not JSON; only the first \{max_line_errors} are shown",
          hint="JSON Lines has a whole JSON value on each line; a file of one value is read without --lines",
          sample=sample.label,
        ),
      )
      return values
    }
    let label = "\{sample.label}:\{number}"
    match parse_value(line.to_owned(), sample.label, label, number) {
      Ok(json) => values.push((label, json))
      // The parser does not say where its text ended too early: at the end
      // of the line.
      Err({ code: "invalid-json", line: 0, .. } as found) =>
        errors.push({
          ..found,
          line: number,
          // Columns count UTF-16 code units, as those of the parser do.
          column: line.trim_end(chars="\r").length() + 1,
          message: if found.message == "unexpected end of file" {
            "unexpected end of the line"
          } else {
            found.message
          },
          hint: "in JSON Lines, every value is on a line of its own",
        })
      Err(found) => errors.push(found)
    }
  }
  if values.length() == 0 && errors.length() == before {
    errors.push(
      error_at(
        "no-samples",
        "there is no JSON value in it",
        hint="JSON Lines has a JSON value on each line",
        sample=sample.label,
      ),
    )
  }
  values
}

///|
/// The most lines of one sample of JSON Lines reported as not JSON. More are
/// likely a file that is not JSON Lines at all.
let max_line_errors : Int32 = 20

///|
/// Parses a JSON value strictly: a key twice in one object is an error, and
/// every number keeps its source text so that nothing is rounded. Errors of
/// the parser are about `file`, whose line `first_line` is the first line of
/// `text`; others are about the value, `label`.
fn parse_value(
  text : String,
  file : String,
  label : String,
  first_line : Int32,
) -> Result[Json, Diagnostic] {
  try
    @json.parse(text, reject_duplicate_keys=true, preserve_number_repr=true)
  catch {
    error => Err(parse_diagnostic(file, error.to_string(), first_line~))
  } noraise {
    json =>
      if nesting_depth(json) > max_depth {
        Err(
          error_at(
            "too-deep",
            "arrays and objects are nested more than \{max_depth} levels deep",
            sample=label,
          ),
        )
      } else {
        Ok(json)
      }
  }
}

///|
/// Whether a text that is not one JSON value has one on each line that is not
/// blank, and more than one.
fn looks_like_json_lines(text : String) -> Bool {
  let mut values = 0
  for line in text.split("\n") {
    if line.trim(chars=" \t\r") == "" {
      continue
    }
    let parsed = try @json.parse(line.to_owned()) catch {
      _ => false
    } noraise {
      _ => true
    }
    guard parsed else { return false }
    values = values + 1
  }
  values > 1
}

///|
/// Turns a message of the JSON parser of `moonbitlang/core`, such as
/// `Invalid character 'x' at line 3, column 4`, into a diagnostic. Its columns
/// count from 0, those of diagnostics from 1. The parser does not tell more
/// than its message: the type of its errors is becoming abstract.
fn parse_diagnostic(
  label : String,
  message : String,
  first_line~ : Int32 = 1,
) -> Diagnostic {
  let (text, line, column) = match message.find(" at line ") {
    Some(at) => {
      let place = message.unsafe_substring(start=at + 9, end=message.length())
      let numbers = place.split(", column ").collect()
      if numbers.length() == 2 {
        (
          message.unsafe_substring(start=0, end=at),
          decimal_or_zero(numbers[0].to_owned()) + first_line - 1,
          decimal_or_zero(numbers[1].to_owned()) + 1,
        )
      } else {
        (message, 0, 0)
      }
    }
    None => (message, 0, 0)
  }
  if text.has_prefix("Duplicate key ") {
    let key = text.unsafe_substring(start=14, end=text.length())
    error_at(
      "duplicate-key",
      "the key \{key} appears twice in one object",
      hint="keep one of them; readers of JSON disagree on which one counts, and a struct has room for one",
      sample=label,
      line~,
      column~,
    )
  } else {
    let lowered = if text.length() > 0 {
      text.unsafe_substring(start=0, end=1).to_lower() +
      text.unsafe_substring(start=1, end=text.length())
    } else {
      "not JSON"
    }
    error_at("invalid-json", lowered, sample=label, line~, column~)
  }
}

///|
/// The value of a string of at most 9 decimal digits; 0 for anything else.
fn decimal_or_zero(text : String) -> Int32 {
  if text.length() == 0 || text.length() > 9 {
    return 0
  }
  let mut value = 0
  for c in text {
    if c < '0' || c > '9' {
      return 0
    }
    value = value * 10 + (c.to_int() - '0'.to_int())
  }
  value
}

///|
/// A string as a JSON string literal, to show it unambiguously. U+2028 and
/// U+2029 are escaped too: JSON allows them in a string, but they end a line
/// of MoonBit source, and the literal goes into comments.
fn quote(text : String) -> String {
  Json::string(text)
  .stringify()
  .replace_all(old="\u{2028}", new="\\u2028")
  .replace_all(old="\u{2029}", new="\\u2029")
}

///|
/// `text` with the characters that would end a line of MoonBit source, or that
/// a terminal would act on, written as `\u{...}`. For JSON Pointers, which
/// hold keys as they are, in comments and messages.
fn printable(text : String) -> String {
  let out = StringBuilder()
  for c in text {
    let code = c.to_int()
    if code < 0x20 || code == 0x7f || code == 0x2028 || code == 0x2029 {
      out.write_string("\\u{\{code.to_string(radix=16)}}")
    } else {
      out.write_char(c)
    }
  }
  out.to_string()
}
