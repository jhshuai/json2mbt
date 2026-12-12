// Strings in a format that a type of the generated code checks and takes
// apart: dates and times as RFC 3339 writes them, and UUIDs. A place where
// every string of the samples is in one format gets the type of the format.
// The type keeps the text, so that it is encoded unchanged.

///|
#derive(Eq)
priv enum StringFormat {
  DateTimeFormat
  DateFormat
  UuidFormat
}

///|
let string_formats : Array[StringFormat] = [
  DateTimeFormat,
  DateFormat,
  UuidFormat,
]

///|
fn StringFormat::index(self : StringFormat) -> Int32 {
  match self {
    DateTimeFormat => 0
    DateFormat => 1
    UuidFormat => 2
  }
}

///|
/// The name of its type in the generated code, unless a root has it.
fn StringFormat::type_name(self : StringFormat) -> String {
  match self {
    DateTimeFormat => "DateTime"
    DateFormat => "Date"
    UuidFormat => "Uuid"
  }
}

///|
/// Its name in JSON Schema.
fn StringFormat::schema_name(self : StringFormat) -> String {
  match self {
    DateTimeFormat => "date-time"
    DateFormat => "date"
    UuidFormat => "uuid"
  }
}

///|
/// A regular expression of JSON Schema for its strings. It does not know how
/// many days each month has.
fn StringFormat::pattern(self : StringFormat) -> String {
  let date = "[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])"
  let hour = "([01][0-9]|2[0-3])"
  match self {
    DateTimeFormat =>
      "^\{date}[Tt]\{hour}:[0-5][0-9]:([0-5][0-9]|60)(\\.[0-9]+)?([Zz]|[+-]\{hour}:[0-5][0-9])$"
    DateFormat => "^\{date}$"
    UuidFormat =>
      "^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"
  }
}

///|
/// What the decoder of its type says of a value that is not in the format.
fn StringFormat::expected(self : StringFormat) -> String {
  match self {
    DateTimeFormat => "expected a date and time, such as 2024-05-01T12:30:00Z"
    DateFormat => "expected a date, such as 2024-05-01"
    UuidFormat =>
      "expected a UUID, such as 123e4567-e89b-12d3-a456-426614174000"
  }
}

///|
/// The format of the text, if it has one. The checks are those of the
/// generated code, in `helpers.mbt`.
fn format_of(text : String) -> StringFormat? {
  if is_date_time(text) {
    Some(DateTimeFormat)
  } else if text.length() == 10 && is_date_at(text, 0) {
    Some(DateFormat)
  } else if is_uuid(text) {
    Some(UuidFormat)
  } else {
    None
  }
}

///|
/// The helpers that the type of the format calls.
fn StringFormat::helpers(self : StringFormat) -> Array[String] {
  match self {
    DateTimeFormat =>
      [
        "is_ascii_digit", "ascii_number", "is_date_at", "days_in_month", "is_date_time",
        "days_from_civil",
      ]
    DateFormat =>
      [
        "is_ascii_digit", "ascii_number", "is_date_at", "days_in_month", "days_from_civil",
      ]
    UuidFormat => ["is_ascii_digit", "is_uuid"]
  }
}

///|
/// The type of the format in the generated code, named `name`.
fn StringFormat::code(self : StringFormat, name : String) -> String {
  let code = match self {
    DateTimeFormat => date_time_code
    DateFormat => date_code
    UuidFormat => uuid_code
  }
  rename_type(code, self.type_name(), name)
}

///|
/// The code with every identifier `from` changed to `to`.
fn rename_type(code : String, from : String, to : String) -> String {
  if from == to {
    return code
  }
  let out = StringBuilder()
  let length = from.length()
  let mut start = 0
  let mut i = 0
  while i + length <= code.length() {
    if code.unsafe_substring(start=i, end=i + length) == from &&
      (i == 0 || !is_identifier_unit(code[i - 1])) &&
      (i + length == code.length() || !is_identifier_unit(code[i + length])) {
      out.write_string(code.unsafe_substring(start~, end=i))
      out.write_string(to)
      i = i + length
      start = i
    } else {
      i = i + 1
    }
  }
  out.write_string(code.unsafe_substring(start~, end=code.length()))
  out.to_string()
}

///|
fn is_identifier_unit(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_'
}

///|
let date_time_code : String =
  #|///|
  #|/// A date and a time of day with its offset from UTC, as RFC 3339 writes it,
  #|/// such as `2024-05-01T12:30:00Z`. It keeps the text, which is encoded as it
  #|/// was.
  #|#derive(Eq, Debug)
  #|pub struct DateTime {
  #|  text : String
  #|}
  #|
  #|///|
  #|/// The text as a date and time, if RFC 3339 allows it.
  #|pub fn DateTime::parse(text : String) -> DateTime? {
  #|  if is_date_time(text) {
  #|    Some({ text, })
  #|  } else {
  #|    None
  #|  }
  #|}
  #|
  #|///|
  #|pub fn DateTime::year(self : DateTime) -> Int32 {
  #|  ascii_number(self.text, 0, 4)
  #|}
  #|
  #|///|
  #|/// From 1 to 12.
  #|pub fn DateTime::month(self : DateTime) -> Int32 {
  #|  ascii_number(self.text, 5, 2)
  #|}
  #|
  #|///|
  #|pub fn DateTime::day(self : DateTime) -> Int32 {
  #|  ascii_number(self.text, 8, 2)
  #|}
  #|
  #|///|
  #|pub fn DateTime::hour(self : DateTime) -> Int32 {
  #|  ascii_number(self.text, 11, 2)
  #|}
  #|
  #|///|
  #|pub fn DateTime::minute(self : DateTime) -> Int32 {
  #|  ascii_number(self.text, 14, 2)
  #|}
  #|
  #|///|
  #|/// From 0 to 60, which is a leap second.
  #|pub fn DateTime::second(self : DateTime) -> Int32 {
  #|  ascii_number(self.text, 17, 2)
  #|}
  #|
  #|///|
  #|/// The fraction of the second in nanoseconds; digits after the ninth are
  #|/// dropped.
  #|pub fn DateTime::nanosecond(self : DateTime) -> Int32 {
  #|  let text = self.text
  #|  let mut nanos = 0
  #|  if text[19] == '.' {
  #|    let mut scale = 100000000
  #|    let mut i = 20
  #|    while scale > 0 && i < text.length() && is_ascii_digit(text[i]) {
  #|      nanos = nanos + ascii_number(text, i, 1) * scale
  #|      scale = scale / 10
  #|      i = i + 1
  #|    }
  #|  }
  #|  nanos
  #|}
  #|
  #|///|
  #|/// The offset from UTC in minutes: 0 for `Z`, 330 for `+05:30`.
  #|pub fn DateTime::offset_minutes(self : DateTime) -> Int32 {
  #|  let text = self.text
  #|  let sign = text.length() - 6
  #|  if sign < 19 || !(text[sign] == '+' || text[sign] == '-') {
  #|    return 0
  #|  }
  #|  let minutes = ascii_number(text, sign + 1, 2) * 60 +
  #|    ascii_number(text, sign + 4, 2)
  #|  if text[sign] == '-' {
  #|    -minutes
  #|  } else {
  #|    minutes
  #|  }
  #|}
  #|
  #|///|
  #|/// Seconds since 1970-01-01T00:00:00Z, without leap seconds: a second of 60
  #|/// counts as the first of the next minute.
  #|pub fn DateTime::unix_seconds(self : DateTime) -> Int64 {
  #|  let days = days_from_civil(self.year(), self.month(), self.day())
  #|  let seconds = self.hour() * 3600 + self.minute() * 60 + self.second()
  #|  days * 86400L + (seconds - self.offset_minutes() * 60).to_int64()
  #|}
  #|
  #|///|
  #|pub impl Show for DateTime with fn output(self, logger) {
  #|  logger.write_string(self.text)
  #|}
  #|
  #|///|
  #|pub impl @json.FromJson for DateTime with fn from_json(json, path) {
  #|  guard json is String(text) && is_date_time(text) else {
  #|    raise path.error("expected a date and time, such as 2024-05-01T12:30:00Z")
  #|  }
  #|  { text, }
  #|}
  #|
  #|///|
  #|pub impl @json.ToJson for DateTime with fn to_json(self) {
  #|  Json::string(self.text)
  #|}
  #|

///|
let date_code : String =
  #|///|
  #|/// A date, as RFC 3339 writes it, such as `2024-05-01`. It keeps the text,
  #|/// which is encoded as it was.
  #|#derive(Eq, Debug)
  #|pub struct Date {
  #|  text : String
  #|}
  #|
  #|///|
  #|/// The text as a date, if RFC 3339 allows it.
  #|pub fn Date::parse(text : String) -> Date? {
  #|  if text.length() == 10 && is_date_at(text, 0) {
  #|    Some({ text, })
  #|  } else {
  #|    None
  #|  }
  #|}
  #|
  #|///|
  #|pub fn Date::year(self : Date) -> Int32 {
  #|  ascii_number(self.text, 0, 4)
  #|}
  #|
  #|///|
  #|/// From 1 to 12.
  #|pub fn Date::month(self : Date) -> Int32 {
  #|  ascii_number(self.text, 5, 2)
  #|}
  #|
  #|///|
  #|pub fn Date::day(self : Date) -> Int32 {
  #|  ascii_number(self.text, 8, 2)
  #|}
  #|
  #|///|
  #|/// Days since 1970-01-01.
  #|pub fn Date::unix_days(self : Date) -> Int64 {
  #|  days_from_civil(self.year(), self.month(), self.day())
  #|}
  #|
  #|///|
  #|pub impl Show for Date with fn output(self, logger) {
  #|  logger.write_string(self.text)
  #|}
  #|
  #|///|
  #|pub impl @json.FromJson for Date with fn from_json(json, path) {
  #|  guard json is String(text) && text.length() == 10 && is_date_at(text, 0) else {
  #|    raise path.error("expected a date, such as 2024-05-01")
  #|  }
  #|  { text, }
  #|}
  #|
  #|///|
  #|pub impl @json.ToJson for Date with fn to_json(self) {
  #|  Json::string(self.text)
  #|}
  #|

///|
let uuid_code : String =
  #|///|
  #|/// A UUID, such as `123e4567-e89b-12d3-a456-426614174000`, in either case.
  #|/// It keeps the text, which is encoded as it was.
  #|#derive(Eq, Debug)
  #|pub struct Uuid {
  #|  text : String
  #|}
  #|
  #|///|
  #|/// The text as a UUID, if it is one.
  #|pub fn Uuid::parse(text : String) -> Uuid? {
  #|  if is_uuid(text) {
  #|    Some({ text, })
  #|  } else {
  #|    None
  #|  }
  #|}
  #|
  #|///|
  #|pub impl Show for Uuid with fn output(self, logger) {
  #|  logger.write_string(self.text)
  #|}
  #|
  #|///|
  #|pub impl @json.FromJson for Uuid with fn from_json(json, path) {
  #|  guard json is String(text) && is_uuid(text) else {
  #|    raise path.error(
  #|      "expected a UUID, such as 123e4567-e89b-12d3-a456-426614174000",
  #|    )
  #|  }
  #|  { text, }
  #|}
  #|
  #|///|
  #|pub impl @json.ToJson for Uuid with fn to_json(self) {
  #|  Json::string(self.text)
  #|}
  #|

// The library checks strings with the same functions that the generated code
// calls, copies of those in `helpers.mbt`.

///|
/// Whether `YYYY-MM-DD` is at `start`, with a day that the month has.
fn is_date_at(text : String, start : Int32) -> Bool {
  let year = ascii_number(text, start, 4)
  let month = ascii_number(text, start + 5, 2)
  let day = ascii_number(text, start + 8, 2)
  text.length() >= start + 10 &&
  year >= 0 &&
  text[start + 4] == '-' &&
  month >= 1 &&
  month <= 12 &&
  text[start + 7] == '-' &&
  day >= 1 &&
  day <= days_in_month(year, month)
}

///|
fn days_in_month(year : Int32, month : Int32) -> Int32 {
  match month {
    2 =>
      if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) {
        29
      } else {
        28
      }
    4 | 6 | 9 | 11 => 30
    _ => 31
  }
}

///|
/// Whether the text is `YYYY-MM-DDTHH:MM:SS`, then a fraction of the second
/// if any, then `Z` or an offset such as `+05:30`.
fn is_date_time(text : String) -> Bool {
  let length = text.length()
  guard length >= 20 &&
    is_date_at(text, 0) &&
    (text[10] == 'T' || text[10] == 't') &&
    ascii_number(text, 11, 2) is (0..<=23) &&
    text[13] == ':' &&
    ascii_number(text, 14, 2) is (0..<=59) &&
    text[16] == ':' &&
    ascii_number(text, 17, 2) is (0..<=60) else {
    return false
  }
  let mut i = 19
  if text[i] == '.' {
    i = i + 1
    guard i < length && is_ascii_digit(text[i]) else { return false }
    while i < length && is_ascii_digit(text[i]) {
      i = i + 1
    }
  }
  if i == length - 1 {
    text[i] == 'Z' || text[i] == 'z'
  } else {
    i == length - 6 &&
    (text[i] == '+' || text[i] == '-') &&
    ascii_number(text, i + 1, 2) is (0..<=23) &&
    text[i + 3] == ':' &&
    ascii_number(text, i + 4, 2) is (0..<=59)
  }
}

///|
/// Whether the text is 32 hexadecimal digits in groups of 8, 4, 4, 4 and 12
/// joined by `-`.
fn is_uuid(text : String) -> Bool {
  guard text.length() == 36 else { return false }
  for i = 0; i < 36; i = i + 1 {
    let c = text[i]
    let ok = if i == 8 || i == 13 || i == 18 || i == 23 {
      c == '-'
    } else {
      is_ascii_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
    }
    guard ok else { return false }
  }
  true
}

///|
fn is_ascii_digit(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
/// The number that `count` ASCII digits of the text from `start` write, or
/// -1 if they are not all digits.
fn ascii_number(text : String, start : Int32, count : Int32) -> Int32 {
  if start < 0 || start + count > text.length() {
    return -1
  }
  let mut value = 0
  for i = start; i < start + count; i = i + 1 {
    guard is_ascii_digit(text[i]) else { return -1 }
    value = value * 10 + (text[i] - '0').to_int()
  }
  value
}
