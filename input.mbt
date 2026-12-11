///|
/// One JSON document to learn from. `label` names it in diagnostics, usually
/// its file name.
#derive(Eq, Debug)
pub(all) struct Sample {
  label : String
  text : String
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
/// Parses the text of a sample strictly: a key twice in one object is an
/// error, and every number keeps its source text so that nothing is rounded.
fn parse_sample(sample : Sample) -> Result[Json, Diagnostic] {
  // A byte order mark is not part of JSON, but editors on Windows write one.
  let text = if sample.text.has_prefix("\u{FEFF}") {
    sample.text.unsafe_substring(start=1, end=sample.text.length())
  } else {
    sample.text
  }
  try
    @json.parse(text, reject_duplicate_keys=true, preserve_number_repr=true)
  catch {
    error => Err(parse_diagnostic(sample.label, error.to_string()))
  } noraise {
    json =>
      if nesting_depth(json) > max_depth {
        Err(
          error_at(
            "too-deep",
            "arrays and objects are nested more than \{max_depth} levels deep",
            sample=sample.label,
          ),
        )
      } else {
        Ok(json)
      }
  }
}

///|
/// Turns a message of the JSON parser of `moonbitlang/core`, such as
/// `Invalid character 'x' at line 3, column 4`, into a diagnostic. Its columns
/// count from 0, those of diagnostics from 1. The parser does not tell more
/// than its message: the type of its errors is becoming abstract.
fn parse_diagnostic(label : String, message : String) -> Diagnostic {
  let (text, line, column) = match message.find(" at line ") {
    Some(at) => {
      let place = message.unsafe_substring(start=at + 9, end=message.length())
      let numbers = place.split(", column ").collect()
      if numbers.length() == 2 {
        (
          message.unsafe_substring(start=0, end=at),
          decimal_or_zero(numbers[0].to_owned()),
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
