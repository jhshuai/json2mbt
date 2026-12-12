// Before any code is written, every sample goes through a model of the
// generated code: decoded with the inferred types, encoded again, and compared
// with what it was. The model follows the helpers in `helpers.mbt` step by
// step; the round-trip tests that json2mbt writes check the real code the
// same way.

///|
priv suberror Mismatch {
  Mismatch(Path, String)
}

///|
/// Decodes `json` as the generated code decodes a value of type `ty`, and
/// encodes the result again.
fn Inference::round_trip(
  self : Inference,
  ty : Ty,
  json : Json,
  path : Path,
  unknown_keys : UnknownKeys,
) -> Json raise Mismatch {
  match ty {
    Bool =>
      match json {
        True | False => json
        _ => raise Mismatch(path, "expected a boolean")
      }
    Int32 =>
      match json {
        Number(n, ..) if n == n.floor() &&
          n >= -2147483648.0 &&
          n <= 2147483647.0 => Json::number(n.to_int().to_double())
        _ => raise Mismatch(path, "expected an integer in the range of Int32")
      }
    Int64 => {
      guard json is Number(n, repr~) else {
        raise Mismatch(path, "expected an integer")
      }
      let value = match repr {
        Some(text) if is_integer_literal(text) => {
          guard literal_fits(text, int64_max_digits) else {
            raise Mismatch(path, "expected an integer in the range of Int64")
          }
          int64_of_literal(text)
        }
        _ =>
          if n == n.floor() && n.abs() < 9007199254740992.0 {
            n.to_int64()
          } else {
            raise Mismatch(path, "expected an integer that Int64 holds exactly")
          }
      }
      Json::number(value.to_double(), repr=value.to_string())
    }
    Double =>
      match json {
        Number(n, ..) if n.is_finite() => Json::number(n)
        _ => raise Mismatch(path, "expected a number")
      }
    String =>
      match json {
        String(_) => json
        _ => raise Mismatch(path, "expected a string")
      }
    Formatted(format) =>
      match json {
        String(text) if format_of(text) == Some(format) => json
        _ => raise Mismatch(path, format.expected())
      }
    Json(_) => json
    Array(item) => {
      guard json is Array(items) else {
        raise Mismatch(path, "expected an array")
      }
      let result = []
      for i, value in items {
        result.push(self.round_trip(item, value, Index(path, i), unknown_keys))
      }
      Json::array(result)
    }
    Nullable(inner) =>
      if json is Null {
        json
      } else {
        self.round_trip(inner, json, path, unknown_keys)
      }
    MapOf(value_ty) => {
      guard json is Object(object) else {
        raise Mismatch(path, "expected an object")
      }
      let result : Map[String, Json] = Map([])
      for key, value in object {
        result[key] = self.round_trip(
          value_ty,
          value,
          Key(path, key),
          unknown_keys,
        )
      }
      Json::object(result)
    }
    Tagged(index) => {
      let tagged = self.tagged[index]
      guard json is Object(object) &&
        object.get(tagged.key) is Some(String(value)) else {
        raise Mismatch(
          path,
          "expected an object with a string \{quote(tagged.key)}",
        )
      }
      for variant in tagged.variants {
        if variant.value == value {
          return self.round_trip(
            Record(variant.record),
            json,
            path,
            unknown_keys,
          )
        }
      }
      if tagged.other {
        json
      } else {
        raise Mismatch(
          Key(path, tagged.key),
          "unknown value of \{quote(tagged.key)}",
        )
      }
    }
    Union(index) => {
      let variants = self.unions[index].variants
      let kind = kind_of(json)
      for variant in variants {
        if kind == Some(variant.kind) {
          return self.round_trip(variant.ty, json, path, unknown_keys)
        }
      }
      let expected = join_words(
        variants.map(variant => variant.kind.described()),
        "or",
      )
      raise Mismatch(path, "expected \{expected}")
    }
    Record(index) => {
      guard json is Object(object) else {
        raise Mismatch(path, "expected an object")
      }
      let remaining = object.copy()
      let result : Map[String, Json] = Map([])
      if self.records[index].tag is Some((key, value)) {
        guard remaining.get(key) is Some(String(found)) && found == value else {
          raise Mismatch(Key(path, key), "expected \{quote(value)}")
        }
        remaining.remove(key)
        result[key] = Json::string(value)
      }
      for field in self.records[index].fields {
        match remaining.get(field.key) {
          Some(value) => {
            remaining.remove(field.key)
            result[field.key] = self.round_trip(
              field.ty,
              value,
              Key(path, field.key),
              unknown_keys,
            )
          }
          None =>
            if !field.optional {
              raise Mismatch(path, "missing key \{quote(field.key)}")
            }
        }
      }
      for key, value in remaining {
        match unknown_keys {
          Keep => if !result.contains(key) { result[key] = value }
          Reject => raise Mismatch(Key(path, key), "unexpected key")
        }
      }
      Json::object(result)
    }
  }
}

///|
/// The value of an integer literal that `literal_fits` in Int64.
fn int64_of_literal(text : String) -> Int64 {
  let mut value = 0L
  for c in text {
    if c != '-' {
      value = value * 10L - (c.to_int() - '0'.to_int()).to_int64()
    }
  }
  if text.has_prefix("-") {
    value
  } else {
    -value
  }
}

///|
/// The first place where `after` differs from `before`, comparing numbers by
/// their exact decimal value and objects without regard to key order; `None`
/// when they are the same.
fn difference(before : Json, after : Json, path : Path) -> Path? {
  match (before, after) {
    (Null, Null) | (True, True) | (False, False) => None
    (Number(a, repr=a_repr), Number(b, repr=b_repr)) =>
      if canonical_decimal(number_text(a, a_repr)) ==
        canonical_decimal(number_text(b, b_repr)) {
        None
      } else {
        Some(path)
      }
    (String(a), String(b)) => if a == b { None } else { Some(path) }
    (Array(a), Array(b)) => {
      if a.length() != b.length() {
        return Some(path)
      }
      for i, item in a {
        if difference(item, b[i], Index(path, i)) is Some(found) {
          return Some(found)
        }
      }
      None
    }
    (Object(a), Object(b)) => {
      for key, value in a {
        match b.get(key) {
          Some(other) =>
            if difference(value, other, Key(path, key)) is Some(found) {
              return Some(found)
            }
          None => return Some(Key(path, key))
        }
      }
      for key, _ in b {
        if !a.contains(key) {
          return Some(Key(path, key))
        }
      }
      None
    }
    _ => Some(path)
  }
}

///|
/// Checks that the sample `json`, labelled `label`, comes back unchanged
/// through the type `ty`.
fn Inference::verify(
  self : Inference,
  ty : Ty,
  json : Json,
  label : String,
  unknown_keys : UnknownKeys,
) -> Diagnostic? {
  let hint = "this is a bug in json2mbt; please report it with the sample"
  let back = self.round_trip(ty, json, Top, unknown_keys) catch {
    Mismatch(path, message) =>
      return Some(
        error_at(
          "round-trip",
          "the generated code would not decode this value: \{message}",
          hint~,
          sample=label,
          pointer=path.pointer(),
        ),
      )
  }
  match difference(json, back, Top) {
    Some(path) =>
      Some(
        error_at(
          "round-trip",
          "the generated code would not give this value back unchanged",
          hint~,
          sample=label,
          pointer=path.pointer(),
        ),
      )
    None => None
  }
}
