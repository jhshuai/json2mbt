// Standard input on the js backend, read with Node's fs module, as
// moonbitlang/x/fs reads files.

///|
#external
priv type StdinResult

///|
extern "js" fn read_stdin_js() -> StdinResult =
  #|() => {
  #|  try {
  #|    const fs = process.getBuiltinModule("fs");
  #|    return {bytes: new Uint8Array(fs.readFileSync(0))};
  #|  } catch (error) {
  #|    return {error: String(error.message)};
  #|  }
  #|}

///|
extern "js" fn StdinResult::is_ok(self : StdinResult) -> Bool =
  #|(result) => result.bytes !== undefined

///|
extern "js" fn StdinResult::bytes(self : StdinResult) -> Bytes =
  #|(result) => result.bytes

///|
extern "js" fn StdinResult::error(self : StdinResult) -> String =
  #|(result) => result.error

///|
/// All of standard input, or why it cannot be read.
fn read_stdin() -> Result[Bytes, String] {
  let result = read_stdin_js()
  if result.is_ok() {
    Ok(result.bytes())
  } else {
    Err(result.error())
  }
}
