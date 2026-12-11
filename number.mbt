// Numbers are compared by their exact decimal value, never through a Double:
// two JSON numbers are the same when they denote the same rational number, so
// `1.0`, `1` and `1e0` are equal, and so are `-0` and `0`.

///|
/// What a number written in a sample can be stored in without changing it.
priv enum NumberClass {
  /// An integer literal in the range of Int32.
  Int32Literal
  /// An integer literal beyond Int32 but within Int64.
  Int64Literal
  /// An integer literal beyond Int64.
  HugeLiteral
  /// A number written with a fraction or an exponent that a Double holds
  /// exactly.
  ExactFraction
  /// A number written with a fraction or an exponent that a Double cannot
  /// hold: too many digits, or out of range.
  InexactFraction
}

///|
/// The source text of a number. `parse_sample` keeps the text of every
/// number; a value built some other way is printed as a Double would be.
fn number_text(value : Double, repr : String?) -> String {
  match repr {
    Some(text) => text
    None => Json::number(value).stringify()
  }
}

///|
/// Whether `text` is a JSON integer literal: no fraction and no exponent.
fn is_integer_literal(text : String) -> Bool {
  for c in text {
    if c == '.' || c == 'e' || c == 'E' {
      return false
    }
  }
  text.length() > 0
}

///|
/// Whether the integer literal `text` lies within `[-(max+1), max]`, where
/// `max` is written in decimal digits without sign.
fn literal_fits(text : String, max : String) -> Bool {
  let negative = text.has_prefix("-")
  let digits = if negative {
    text.unsafe_substring(start=1, end=text.length())
  } else {
    text
  }
  if digits.length() != max.length() {
    return digits.length() < max.length()
  }
  // Same length: compare digit by digit. The negative bound is one larger.
  let limit = if negative { increment_digits(max) } else { max }
  if limit.length() != digits.length() {
    return true
  }
  digits <= limit
}

///|
/// Adds one to a string of decimal digits.
fn increment_digits(digits : String) -> String {
  let chars = digits.to_array()
  let mut i = chars.length() - 1
  while i >= 0 {
    if chars[i] == '9' {
      chars[i] = '0'
      i = i - 1
    } else {
      chars[i] = (chars[i].to_int() + 1).unsafe_to_char()
      return String::from_array(chars)
    }
  }
  "1" + String::from_array(chars)
}

///|
let int32_max_digits : String = "2147483647"

///|
let int64_max_digits : String = "9223372036854775807"

///|
/// Sorts a number from a sample into the narrowest place that keeps it.
fn classify_number(value : Double, repr : String?) -> NumberClass {
  let text = number_text(value, repr)
  if is_integer_literal(text) {
    if literal_fits(text, int32_max_digits) {
      Int32Literal
    } else if literal_fits(text, int64_max_digits) {
      Int64Literal
    } else {
      HugeLiteral
    }
  } else if value.is_finite() &&
    canonical_decimal(text) == canonical_decimal(number_text(value, None)) {
    ExactFraction
  } else {
    InexactFraction
  }
}

///|
/// Whether the integer literal `text` is beyond 2^53, where a Double can no
/// longer hold every integer.
fn beyond_double_integers(text : String) -> Bool {
  !literal_fits(text, "9007199254740991")
}

///|
/// The exact decimal value of a JSON number as `digits` `e` `exponent`, with
/// no leading or trailing zeros in the digits, and a `-` only for values below
/// zero. Text that is not a JSON number maps to a string that no number maps
/// to.
fn canonical_decimal(text : String) -> String {
  let chars = text.to_array()
  let n = chars.length()
  let mut i = 0
  let negative = i < n && chars[i] == '-'
  if negative {
    i = i + 1
  }
  let digits = StringBuilder()
  let mut fraction_digits = 0
  let mut seen_digit = false
  while i < n && chars[i] >= '0' && chars[i] <= '9' {
    digits.write_char(chars[i])
    seen_digit = true
    i = i + 1
  }
  if i < n && chars[i] == '.' {
    i = i + 1
    while i < n && chars[i] >= '0' && chars[i] <= '9' {
      digits.write_char(chars[i])
      fraction_digits = fraction_digits + 1
      seen_digit = true
      i = i + 1
    }
  }
  let mut exponent = 0L
  if i < n && (chars[i] == 'e' || chars[i] == 'E') {
    i = i + 1
    let mut exponent_negative = false
    if i < n && (chars[i] == '+' || chars[i] == '-') {
      exponent_negative = chars[i] == '-'
      i = i + 1
    }
    let start = i
    while i < n && chars[i] >= '0' && chars[i] <= '9' {
      // Saturate: no Double comes near 10^(10^15), and the text stays unequal
      // to any other because its digits are kept below.
      if exponent < 1000000000000000L {
        exponent = exponent * 10L +
          (chars[i].to_int() - '0'.to_int()).to_int64()
      }
      i = i + 1
    }
    if i == start {
      return "?" + text
    }
    if exponent_negative {
      exponent = -exponent
    }
  }
  if !seen_digit || i != n {
    return "?" + text
  }
  let all = digits.to_string().to_array()
  let mut first = 0
  while first < all.length() && all[first] == '0' {
    first = first + 1
  }
  let mut last = all.length()
  while last > first && all[last - 1] == '0' {
    last = last - 1
  }
  if first == last {
    return "0"
  }
  let trailing_zeros = all.length() - last
  let scale = exponent - fraction_digits.to_int64() + trailing_zeros.to_int64()
  let significant = String::from_array(all[first:last])
  let sign = if negative { "-" } else { "" }
  "\{sign}\{significant}e\{scale}"
}
