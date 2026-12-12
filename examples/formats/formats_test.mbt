// Tests of the types that json2mbt writes for strings in a format, as they
// are in delivery.mbt; the generated round-trip tests are in
// delivery_wbtest.mbt.

///|
fn decode(text : String) -> Result[@formats.Delivery, String] {
  Ok(@json.from_json(@json.parse(text))) catch {
    error => Err(error.to_string())
  }
}

///|
test "a delivery: the parts of its dates and times" {
  let delivery = decode(
    (
      #|{"id": "9f1c2d3e-4b5a-4c6d-8e7f-0a1b2c3d4e5f", "event": "push",
      #| "delivered_at": "2024-05-01T12:30:00.250Z", "due": "2024-05-03",
      #| "attempts": [{"at": "2024-05-01T14:29:58+02:00", "status": 500},
      #|              {"at": "2024-05-01T12:30:00.25Z", "status": 200}]}
    ),
  ).unwrap()
  let first = delivery.attempts[0].at
  let last = delivery.attempts[1].at
  inspect(first, content="2024-05-01T14:29:58+02:00")
  inspect(first.offset_minutes(), content="120")
  // Two seconds and a quarter apart, in different offsets.
  inspect(last.unix_seconds() - first.unix_seconds(), content="2")
  inspect(last.nanosecond(), content="250000000")
  inspect(delivery.due.unix_days() - 1714566600L / 86400L, content="2")
  inspect(delivery.id, content="9f1c2d3e-4b5a-4c6d-8e7f-0a1b2c3d4e5f")
}

///|
test "decoding rejects text that is not in the format" {
  let delivery =
    #|{"id": "9f1c2d3e-4b5a-4c6d-8e7f-0a1b2c3d4e5f", "event": "push",
    #| "delivered_at": null, "due": "2024-05-03", "attempts": []}
  let error_of = (old : String, new : String) => {
    match decode(delivery.replace(old~, new~)) {
      Ok(_) => "decoded"
      Err(error) => error
    }
  }
  inspect(
    error_of("2024-05-03", "2024-02-30"),
    content=(
      #|JsonDecodeError((/due, expected a date, such as 2024-05-01))
    ),
  )
  inspect(
    error_of("null", "\"2024-05-01\""),
    content=(
      #|JsonDecodeError((/delivered_at, expected a date and time, such as 2024-05-01T12:30:00Z))
    ),
  )
  inspect(
    error_of("-4b5a", ""),
    content=(
      #|JsonDecodeError((/id, expected a UUID, such as 123e4567-e89b-12d3-a456-426614174000))
    ),
  )
}

///|
test "date-times that RFC 3339 allows, and others" {
  let valid = [
    "2024-05-01T12:30:00Z", "2024-05-01t12:30:00z", "2024-02-29T23:59:60+14:00",
    "0000-01-01T00:00:00.000000001-23:59", "9999-12-31T23:59:59.123456789123Z", "2000-02-29T00:00:00+05:30",
  ]
  for text in valid {
    assert_true(@formats.DateTime::parse(text) is Some(_), msg=text)
  }
  let invalid = [
    "", "2024", "2024-05-01", "2024-05-01T12:30:00", "2024-05-01 12:30:00Z", "2024-13-01T12:30:00Z",
    "2023-02-29T12:30:00Z", "1900-02-29T00:00:00Z", "2024-04-31T00:00:00Z", "2024-05-01T24:00:00Z",
    "2024-05-01T12:60:00Z", "2024-05-01T12:30:61Z", "2024-05-01T12:30:00.Z", "2024-05-01T12:30:00+0530",
    "2024-05-01T12:30:00+24:00", "2024-05-01T12:30:00+05:60", "2024-05-01T12:30:00ZZ",
    "2024-05-01T12:30:00+05:30Z", "+2024-05-01T12:30:00Z", "2024-5-01T12:30:00Z",
    "２０２４-05-01T12:30:00Z", "2024-05-01T12:30:00z ", "2024-00-10T00:00:00Z",
    "2024-01-00T00:00:00Z",
  ]
  for text in invalid {
    assert_true(@formats.DateTime::parse(text) is None, msg=text)
  }
}

///|
test "the parts of a date-time" {
  let time = @formats.DateTime::parse("2024-02-29T23:59:60.5-05:30").unwrap()
  inspect(
    "\{time.year()} \{time.month()} \{time.day()} \{time.hour()} \{time.minute()} \{time.second()}",
    content="2024 2 29 23 59 60",
  )
  inspect(time.nanosecond(), content="500000000")
  inspect(time.offset_minutes(), content="-330")
  let seconds = (text : String) => {
    @formats.DateTime::parse(text).unwrap().unix_seconds()
  }
  inspect(seconds("1970-01-01T00:00:00Z"), content="0")
  inspect(seconds("1970-01-01T05:30:00+05:30"), content="0")
  inspect(seconds("2024-05-01T12:30:00Z"), content="1714566600")
  inspect(seconds("1969-12-31T23:59:59Z"), content="-1")
  inspect(seconds("0000-03-01T00:00:00Z"), content="-62162035200")
  inspect(seconds("9999-12-31T23:59:59Z"), content="253402300799")
  let nanos = (text : String) => {
    @formats.DateTime::parse(text).unwrap().nanosecond()
  }
  inspect(nanos("2024-05-01T12:30:00.123456789999Z"), content="123456789")
  inspect(nanos("2024-05-01T12:30:00Z"), content="0")
  inspect(nanos("2024-05-01T12:30:00.000001Z"), content="1000")
}

///|
test "dates and UUIDs" {
  for text in ["2024-05-01", "2000-02-29", "0000-01-01", "9999-12-31"] {
    assert_true(@formats.Date::parse(text) is Some(_), msg=text)
  }
  let invalid = [
    "", "2024-05-1", "2024-05-01T", "2100-02-29", "2024-06-31", "2024/05/01", "20240501",
  ]
  for text in invalid {
    assert_true(@formats.Date::parse(text) is None, msg=text)
  }
  let days = (text : String) => @formats.Date::parse(text).unwrap().unix_days()
  inspect(days("1970-01-01"), content="0")
  inspect(days("2000-03-01"), content="11017")
  inspect(days("1600-02-29"), content="-135081")
  let uuids = [
    "123e4567-e89b-12d3-a456-426614174000", "123E4567-E89B-12D3-A456-426614174000",
    "00000000-0000-0000-0000-000000000000",
  ]
  for text in uuids {
    assert_true(@formats.Uuid::parse(text) is Some(_), msg=text)
  }
  let not_uuids = [
    "", "123e4567e89b12d3a456426614174000", "123e4567-e89b-12d3-a456-42661417400g",
    "{123e4567-e89b-12d3-a456-426614174000}", "123e4567-e89b-12d3-a456_426614174000",
  ]
  for text in not_uuids {
    assert_true(@formats.Uuid::parse(text) is None, msg=text)
  }
}
