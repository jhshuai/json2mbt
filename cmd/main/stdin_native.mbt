// Standard input on the native backend, read by stdin_native.c.

///|
extern "C" fn read_stdin_ffi() -> Bytes = "json2mbt_read_stdin"

///|
extern "C" fn stdin_failed() -> Bool = "json2mbt_stdin_failed_flag"

///|
/// All of standard input, or why it cannot be read.
fn read_stdin() -> Result[Bytes, String] {
  let bytes = read_stdin_ffi()
  if stdin_failed() {
    Err("standard input cannot be read, or is longer than 1 GiB")
  } else {
    Ok(bytes)
  }
}
