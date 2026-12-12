// The private helpers of generated code, as `moon fmt` lays them out. The
// generated code depends on nothing but `moonbitlang/core/json`.

///|
let helpers : Array[(String, String)] = [
  (
    "ObjectReader",
    (
      #|///|
      #|/// The keys of an object that are left to decode.
      #|priv struct ObjectReader {
      #|  remaining : Map[String, Json]
      #|  path : @json.DecodeContext
      #|}
      #|
      #|///|
      #|fn ObjectReader::new(
      #|  json : Json,
      #|  path : @json.DecodeContext,
      #|) -> ObjectReader raise @json.JsonDecodeError {
      #|  guard json is Object(object) else { raise path.error("expected an object") }
      #|  { remaining: object.copy(), path, }
      #|}
      #|
    ),
  ),
  (
    "ObjectReader::required",
    (
      #|///|
      #|fn[T] ObjectReader::required(
      #|  self : ObjectReader,
      #|  key : String,
      #|  read : (Json, @json.DecodeContext) -> T raise @json.JsonDecodeError,
      #|) -> T raise @json.JsonDecodeError {
      #|  guard self.remaining.get(key) is Some(value) else {
      #|    raise self.path.error("missing key \"\{key}\"")
      #|  }
      #|  self.remaining.remove(key)
      #|  read(value, self.path.add_key(key))
      #|}
      #|
    ),
  ),
  (
    "ObjectReader::optional",
    (
      #|///|
      #|fn[T] ObjectReader::optional(
      #|  self : ObjectReader,
      #|  key : String,
      #|  read : (Json, @json.DecodeContext) -> T raise @json.JsonDecodeError,
      #|) -> T? raise @json.JsonDecodeError {
      #|  guard self.remaining.get(key) is Some(value) else { return None }
      #|  self.remaining.remove(key)
      #|  Some(read(value, self.path.add_key(key)))
      #|}
      #|
    ),
  ),
  (
    "ObjectReader::rest",
    (
      #|///|
      #|fn ObjectReader::rest(self : ObjectReader) -> Map[String, Json] {
      #|  self.remaining
      #|}
      #|
    ),
  ),
  (
    "ObjectReader::end",
    (
      #|///|
      #|fn ObjectReader::end(self : ObjectReader) -> Unit raise @json.JsonDecodeError {
      #|  for key, _ in self.remaining {
      #|    raise self.path.add_key(key).error("unexpected key")
      #|  }
      #|}
      #|
    ),
  ),
  (
    "ObjectWriter",
    (
      #|///|
      #|/// An object being encoded, with its keys in the order they are set.
      #|priv struct ObjectWriter {
      #|  object : Map[String, Json]
      #|}
      #|
      #|///|
      #|fn ObjectWriter::new() -> ObjectWriter {
      #|  { object: Map([]), }
      #|}
      #|
      #|///|
      #|fn ObjectWriter::to_json(self : ObjectWriter) -> Json {
      #|  Json::object(self.object)
      #|}
      #|
    ),
  ),
  (
    "ObjectWriter::required",
    (
      #|///|
      #|fn[T] ObjectWriter::required(
      #|  self : ObjectWriter,
      #|  key : String,
      #|  value : T,
      #|  write : (T) -> Json,
      #|) -> Unit {
      #|  self.object[key] = write(value)
      #|}
      #|
    ),
  ),
  (
    "ObjectWriter::optional",
    (
      #|///|
      #|fn[T] ObjectWriter::optional(
      #|  self : ObjectWriter,
      #|  key : String,
      #|  value : T?,
      #|  write : (T) -> Json,
      #|) -> Unit {
      #|  if value is Some(value) {
      #|    self.object[key] = write(value)
      #|  }
      #|}
      #|
    ),
  ),
  (
    "ObjectWriter::rest",
    (
      #|///|
      #|fn ObjectWriter::rest(self : ObjectWriter, extra : Map[String, Json]) -> Unit {
      #|  for key, value in extra {
      #|    if !self.object.contains(key) {
      #|      self.object[key] = value
      #|    }
      #|  }
      #|}
      #|
    ),
  ),
  (
    "read_bool",
    (
      #|///|
      #|fn read_bool() -> (Json, @json.DecodeContext) -> Bool raise @json.JsonDecodeError {
      #|  (json, path) => {
      #|    match json {
      #|      True => true
      #|      False => false
      #|      _ => raise path.error("expected a boolean")
      #|    }
      #|  }
      #|}
      #|
    ),
  ),
  (
    "read_int32",
    (
      #|///|
      #|fn read_int32() -> (Json, @json.DecodeContext) -> Int32 raise @json.JsonDecodeError {
      #|  (json, path) => {
      #|    guard json is Number(n, ..) &&
      #|      n == n.floor() &&
      #|      n >= -2147483648.0 &&
      #|      n <= 2147483647.0 else {
      #|      raise path.error("expected an integer in the range of Int32")
      #|    }
      #|    n.to_int()
      #|  }
      #|}
      #|
    ),
  ),
  (
    "read_int64",
    (
      #|///|
      #|fn read_int64() -> (Json, @json.DecodeContext) -> Int64 raise @json.JsonDecodeError {
      #|  (json, path) => {
      #|    guard json is Number(n, repr~) else {
      #|      raise path.error("expected an integer")
      #|    }
      #|    match repr {
      #|      // The parser keeps the text of integers from 2^53 on.
      #|      Some(text) if !text.contains_any(chars=".eE") =>
      #|        parse_int64_literal(text, path)
      #|      _ =>
      #|        if n == n.floor() && n.abs() < 9007199254740992.0 {
      #|          n.to_int64()
      #|        } else {
      #|          raise path.error("expected an integer that Int64 holds exactly")
      #|        }
      #|    }
      #|  }
      #|}
      #|
    ),
  ),
  (
    "parse_int64_literal",
    (
      #|///|
      #|/// Reads an integer literal digit by digit: a Double cannot hold every Int64.
      #|fn parse_int64_literal(
      #|  text : String,
      #|  path : @json.DecodeContext,
      #|) -> Int64 raise @json.JsonDecodeError {
      #|  let min = -9223372036854775807L - 1L
      #|  // Sums negative digits, as -2^63 has no positive counterpart.
      #|  let mut value = 0L
      #|  for c in text {
      #|    if c == '-' {
      #|      continue
      #|    }
      #|    let digit = (c.to_int() - '0'.to_int()).to_int64()
      #|    if value < (min + digit) / 10L {
      #|      raise path.error("expected an integer in the range of Int64")
      #|    }
      #|    value = value * 10L - digit
      #|  }
      #|  if text.has_prefix("-") {
      #|    value
      #|  } else if value == min {
      #|    raise path.error("expected an integer in the range of Int64")
      #|  } else {
      #|    -value
      #|  }
      #|}
      #|
    ),
  ),
  (
    "read_double",
    (
      #|///|
      #|fn read_double() -> (Json, @json.DecodeContext) -> Double raise @json.JsonDecodeError {
      #|  (json, path) => {
      #|    guard json is Number(n, ..) && n.is_finite() else {
      #|      raise path.error("expected a number")
      #|    }
      #|    n
      #|  }
      #|}
      #|
    ),
  ),
  (
    "read_string",
    (
      #|///|
      #|fn read_string() -> (Json, @json.DecodeContext) -> String raise @json.JsonDecodeError {
      #|  (json, path) => {
      #|    guard json is String(s) else { raise path.error("expected a string") }
      #|    s
      #|  }
      #|}
      #|
    ),
  ),
  (
    "read_json",
    (
      #|///|
      #|fn read_json() -> (Json, @json.DecodeContext) -> Json raise @json.JsonDecodeError {
      #|  (json, _) => json
      #|}
      #|
    ),
  ),
  (
    "read_value",
    (
      #|///|
      #|fn[T : @json.FromJson] read_value() -> (Json, @json.DecodeContext) -> T raise @json.JsonDecodeError {
      #|  (json, path) => @json.FromJson::from_json(json, path)
      #|}
      #|
    ),
  ),
  (
    "read_array",
    (
      #|///|
      #|fn[T] read_array(
      #|  read : (Json, @json.DecodeContext) -> T raise @json.JsonDecodeError,
      #|) -> (Json, @json.DecodeContext) -> Array[T] raise @json.JsonDecodeError {
      #|  (json, path) => {
      #|    guard json is Array(items) else { raise path.error("expected an array") }
      #|    let result = []
      #|    for i, item in items {
      #|      result.push(read(item, path.add_index(i)))
      #|    }
      #|    result
      #|  }
      #|}
      #|
    ),
  ),
  (
    "read_nullable",
    (
      #|///|
      #|fn[T] read_nullable(
      #|  read : (Json, @json.DecodeContext) -> T raise @json.JsonDecodeError,
      #|) -> (Json, @json.DecodeContext) -> T? raise @json.JsonDecodeError {
      #|  (json, path) => if json is Null { None } else { Some(read(json, path)) }
      #|}
      #|
    ),
  ),
  (
    "read_map",
    (
      #|///|
      #|fn[T] read_map(
      #|  read : (Json, @json.DecodeContext) -> T raise @json.JsonDecodeError,
      #|) -> (Json, @json.DecodeContext) -> Map[String, T] raise @json.JsonDecodeError {
      #|  (json, path) => {
      #|    guard json is Object(object) else { raise path.error("expected an object") }
      #|    let result = Map([])
      #|    for key, value in object {
      #|      result[key] = read(value, path.add_key(key))
      #|    }
      #|    result
      #|  }
      #|}
      #|
    ),
  ),
  (
    "tag_of",
    (
      #|///|
      #|/// The string at the key that tells the variants of an enum apart.
      #|fn tag_of(
      #|  key : String,
      #|) -> (Json, @json.DecodeContext) -> String raise @json.JsonDecodeError {
      #|  (json, path) => {
      #|    guard json is Object(object) && object.get(key) is Some(String(tag)) else {
      #|      raise path.error("expected an object with a string \"\{key}\"")
      #|    }
      #|    tag
      #|  }
      #|}
      #|
    ),
  ),
  (
    "read_tag",
    (
      #|///|
      #|/// Checks the string at the key that tells the variants of an enum apart.
      #|fn read_tag(
      #|  tag : String,
      #|) -> (Json, @json.DecodeContext) -> Unit raise @json.JsonDecodeError {
      #|  (json, path) => {
      #|    guard json is String(s) && s == tag else {
      #|      raise path.error("expected \"\{tag}\"")
      #|    }
      #|  }
      #|}
      #|
    ),
  ),
  (
    "write_bool",
    (
      #|///|
      #|fn write_bool() -> (Bool) -> Json {
      #|  value => Json::boolean(value)
      #|}
      #|
    ),
  ),
  (
    "write_int32",
    (
      #|///|
      #|fn write_int32() -> (Int32) -> Json {
      #|  value => Json::number(value.to_double())
      #|}
      #|
    ),
  ),
  (
    "write_int64",
    (
      #|///|
      #|/// Writes the digits along with the Double, so that none is rounded.
      #|fn write_int64() -> (Int64) -> Json {
      #|  value => Json::number(value.to_double(), repr=value.to_string())
      #|}
      #|
    ),
  ),
  (
    "write_double",
    (
      #|///|
      #|fn write_double() -> (Double) -> Json {
      #|  value => Json::number(value)
      #|}
      #|
    ),
  ),
  (
    "write_string",
    (
      #|///|
      #|fn write_string() -> (String) -> Json {
      #|  value => Json::string(value)
      #|}
      #|
    ),
  ),
  (
    "write_json",
    (
      #|///|
      #|fn write_json() -> (Json) -> Json {
      #|  value => value
      #|}
      #|
    ),
  ),
  (
    "write_value",
    (
      #|///|
      #|fn[T : @json.ToJson] write_value() -> (T) -> Json {
      #|  value => @json.ToJson::to_json(value)
      #|}
      #|
    ),
  ),
  (
    "write_array",
    (
      #|///|
      #|fn[T] write_array(write : (T) -> Json) -> (Array[T]) -> Json {
      #|  values => Json::array(values.map(write))
      #|}
      #|
    ),
  ),
  (
    "write_nullable",
    (
      #|///|
      #|fn[T] write_nullable(write : (T) -> Json) -> (T?) -> Json {
      #|  value => {
      #|    match value {
      #|      None => Json::null()
      #|      Some(value) => write(value)
      #|    }
      #|  }
      #|}
      #|
    ),
  ),
  (
    "write_map",
    (
      #|///|
      #|/// Writes the keys in the order of the map: the order they were read in.
      #|fn[T] write_map(write : (T) -> Json) -> (Map[String, T]) -> Json {
      #|  values => {
      #|    let object = Map([])
      #|    for key, value in values {
      #|      object[key] = write(value)
      #|    }
      #|    Json::object(object)
      #|  }
      #|}
      #|
    ),
  ),
  (
    "is_ascii_digit",
    (
      #|///|
      #|fn is_ascii_digit(c : UInt16) -> Bool {
      #|  c >= '0' && c <= '9'
      #|}
      #|
    ),
  ),
  (
    "ascii_number",
    (
      #|///|
      #|/// The number that `count` ASCII digits of the text from `start` write, or
      #|/// -1 if they are not all digits.
      #|fn ascii_number(text : String, start : Int32, count : Int32) -> Int32 {
      #|  if start < 0 || start + count > text.length() {
      #|    return -1
      #|  }
      #|  let mut value = 0
      #|  for i = start; i < start + count; i = i + 1 {
      #|    guard is_ascii_digit(text[i]) else { return -1 }
      #|    value = value * 10 + (text[i] - '0').to_int()
      #|  }
      #|  value
      #|}
      #|
    ),
  ),
  (
    "is_date_at",
    (
      #|///|
      #|/// Whether `YYYY-MM-DD` is at `start`, with a day that the month has.
      #|fn is_date_at(text : String, start : Int32) -> Bool {
      #|  let year = ascii_number(text, start, 4)
      #|  let month = ascii_number(text, start + 5, 2)
      #|  let day = ascii_number(text, start + 8, 2)
      #|  text.length() >= start + 10 &&
      #|  year >= 0 &&
      #|  text[start + 4] == '-' &&
      #|  month >= 1 &&
      #|  month <= 12 &&
      #|  text[start + 7] == '-' &&
      #|  day >= 1 &&
      #|  day <= days_in_month(year, month)
      #|}
      #|
    ),
  ),
  (
    "days_in_month",
    (
      #|///|
      #|fn days_in_month(year : Int32, month : Int32) -> Int32 {
      #|  match month {
      #|    2 =>
      #|      if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) {
      #|        29
      #|      } else {
      #|        28
      #|      }
      #|    4 | 6 | 9 | 11 => 30
      #|    _ => 31
      #|  }
      #|}
      #|
    ),
  ),
  (
    "is_date_time",
    (
      #|///|
      #|/// Whether the text is `YYYY-MM-DDTHH:MM:SS`, then a fraction of the second
      #|/// if any, then `Z` or an offset such as `+05:30`.
      #|fn is_date_time(text : String) -> Bool {
      #|  let length = text.length()
      #|  guard length >= 20 &&
      #|    is_date_at(text, 0) &&
      #|    (text[10] == 'T' || text[10] == 't') &&
      #|    ascii_number(text, 11, 2) is (0..<=23) &&
      #|    text[13] == ':' &&
      #|    ascii_number(text, 14, 2) is (0..<=59) &&
      #|    text[16] == ':' &&
      #|    ascii_number(text, 17, 2) is (0..<=60) else {
      #|    return false
      #|  }
      #|  let mut i = 19
      #|  if text[i] == '.' {
      #|    i = i + 1
      #|    guard i < length && is_ascii_digit(text[i]) else { return false }
      #|    while i < length && is_ascii_digit(text[i]) {
      #|      i = i + 1
      #|    }
      #|  }
      #|  if i == length - 1 {
      #|    text[i] == 'Z' || text[i] == 'z'
      #|  } else {
      #|    i == length - 6 &&
      #|    (text[i] == '+' || text[i] == '-') &&
      #|    ascii_number(text, i + 1, 2) is (0..<=23) &&
      #|    text[i + 3] == ':' &&
      #|    ascii_number(text, i + 4, 2) is (0..<=59)
      #|  }
      #|}
      #|
    ),
  ),
  (
    "days_from_civil",
    (
      #|///|
      #|/// Days from 1970-01-01 to the date, by the algorithm `days_from_civil` of
      #|/// Howard Hinnant's "chrono-Compatible Low-Level Date Algorithms".
      #|fn days_from_civil(year : Int32, month : Int32, day : Int32) -> Int64 {
      #|  let y = if month <= 2 { year - 1 } else { year }
      #|  let era = (if y >= 0 { y } else { y - 399 }) / 400
      #|  let year_of_era = y - era * 400
      #|  let shifted_month = if month > 2 { month - 3 } else { month + 9 }
      #|  let day_of_year = (153 * shifted_month + 2) / 5 + day - 1
      #|  let leap_days = year_of_era / 4 - year_of_era / 100
      #|  let day_of_era = year_of_era * 365 + leap_days + day_of_year
      #|  era.to_int64() * 146097L + day_of_era.to_int64() - 719468L
      #|}
      #|
    ),
  ),
  (
    "is_uuid",
    (
      #|///|
      #|/// Whether the text is 32 hexadecimal digits in groups of 8, 4, 4, 4 and 12
      #|/// joined by `-`.
      #|fn is_uuid(text : String) -> Bool {
      #|  guard text.length() == 36 else { return false }
      #|  for i = 0; i < 36; i = i + 1 {
      #|    let c = text[i]
      #|    let ok = if i == 8 || i == 13 || i == 18 || i == 23 {
      #|      c == '-'
      #|    } else {
      #|      is_ascii_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
      #|    }
      #|    guard ok else { return false }
      #|  }
      #|  true
      #|}
      #|
    ),
  ),
]
