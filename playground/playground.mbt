// The part of the playground that runs in MoonBit: a request from the page, as
// JSON text, goes through `@json2mbt.generate`, and the answer goes back as
// JSON text. Exported to JavaScript as `generate`.

///|
/// What the page asks for.
priv struct Request {
  name : String
  samples : String
  lines : Bool
  unknown_keys : @json2mbt.UnknownKeys
  integers : @json2mbt.Integers
  formats : Bool
  maps : Array[String]
  tags : Array[String]
  widen : String
}

///|
/// Runs json2mbt on a request of the page, a JSON object with
///
/// - `name`: the name of the type, `Root` when blank;
/// - `samples`: a JSON value, or with `lines`, a JSON value on each line;
/// - `lines`, `rejectUnknownKeys`, `int64`: as `--lines`,
///   `--reject-unknown-keys` and `--int64`, by default false;
/// - `formats`: false as `--no-formats`, by default true;
/// - `maps`, `tags`: the JSON Pointers of `--map` and `--tag`;
/// - `widen`: a JSON Schema that json2mbt wrote, to widen as `--widen`.
///
/// The answer is a JSON object with `code`, `tests`, `schema` and
/// `warnings`, or with `errors`, each diagnostic as text.
#export_name("generate")
pub fn generate(request : String) -> String {
  let answer = answer(read_request(request)) catch {
    BadRequest::BadRequest(message) =>
      Map([("errors", Json::array([Json::string(message)]))])
    @json2mbt.GenerateError::GenerateError(errors) =>
      Map([("errors", texts(errors))])
    error => Map([("errors", Json::array([Json::string(error.to_string())]))])
  }
  Json::object(answer).stringify()
}

///|
fn answer(request : Request) -> Map[String, Json] raise @json2mbt.GenerateError {
  let samples = if request.samples.trim().is_empty() {
    []
  } else if request.lines {
    [@json2mbt.Sample::new("samples.jsonl", request.samples, json_lines=true)]
  } else {
    [@json2mbt.Sample::new("sample.json", request.samples)]
  }
  let widen = if request.widen.trim().is_empty() {
    Map([])
  } else {
    Map([
      (
        request.name,
        @json2mbt.SavedSchema::{
          label: "saved.schema.json",
          text: request.widen,
        },
      ),
    ])
  }
  let generated = @json2mbt.generate(
    [{ name: request.name, samples, }],
    unknown_keys=request.unknown_keys,
    integers=request.integers,
    maps=request.maps,
    tags=request.tags,
    formats=request.formats,
    widen~,
  )
  Map([
    ("code", Json::string(generated.code)),
    ("tests", Json::string(generated.tests)),
    ("schema", Json::string(generated.schemas.get(request.name).unwrap_or(""))),
    ("warnings", texts(generated.warnings)),
  ])
}

///|
fn texts(diagnostics : Array[@json2mbt.Diagnostic]) -> Json {
  Json::array(
    diagnostics.map(diagnostic => Json::string(diagnostic.to_string())),
  )
}

///|
/// What is wrong with a request.
priv suberror BadRequest {
  BadRequest(String)
}

///|
/// The request in `text`.
fn read_request(text : String) -> Request raise BadRequest {
  let fields = match (Some(@json.parse(text)) catch { _ => None }) {
    Some(Object(fields)) => fields
    Some(_) => raise BadRequest("the request is not a JSON object")
    None => raise BadRequest("the request is not JSON")
  }
  fn string(key : String, default : String) -> String raise BadRequest {
    match fields.get(key) {
      None => default
      Some(String(value)) => value
      Some(_) => raise BadRequest("\"\{key}\" of the request is not a string")
    }
  }
  fn bool(key : String, default : Bool) -> Bool raise BadRequest {
    match fields.get(key) {
      None => default
      Some(True) => true
      Some(False) => false
      Some(_) =>
        raise BadRequest("\"\{key}\" of the request is not true or false")
    }
  }
  fn strings(key : String) -> Array[String] raise BadRequest {
    let wrong = BadRequest(
      "\"\{key}\" of the request is not an array of strings",
    )
    match fields.get(key) {
      None => []
      Some(Array(values)) =>
        values.map(value => {
          guard value is String(value) else { raise wrong }
          value
        })
      Some(_) => raise wrong
    }
  }
  let name = string("name", "").trim().to_owned()
  {
    name: if name.is_empty() {
      "Root"
    } else {
      name
    },
    samples: string("samples", ""),
    lines: bool("lines", false),
    unknown_keys: if bool("rejectUnknownKeys", false) {
      Reject
    } else {
      Keep
    },
    integers: if bool("int64", false) {
      AlwaysInt64
    } else {
      Smallest
    },
    formats: bool("formats", true),
    maps: strings("maps"),
    tags: strings("tags"),
    widen: string("widen", ""),
  }
}
