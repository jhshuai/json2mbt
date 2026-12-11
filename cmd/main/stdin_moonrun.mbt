// Standard input on the wasm and wasm-gc backends, which run in moonrun:
// its host function `read_bytes_from_stdin` gives all of standard input as
// a byte array of the host, read here byte by byte with the functions that
// moonbitlang/x/fs uses for the contents of files. Both are marked unstable
// in moonrun, whose version CI pins with the toolchain. moonrun stops the
// program when standard input cannot be read.

///|
#external
priv type HostBytes

///|
#external
priv type HostBytesReader

///|
fn read_bytes_from_stdin() -> HostBytes = "__moonbit_io_unstable" "read_bytes_from_stdin"

///|
fn begin_read_byte_array(bytes : HostBytes) -> HostBytesReader = "__moonbit_fs_unstable" "begin_read_byte_array"

///|
fn byte_array_read_byte(reader : HostBytesReader) -> Int32 = "__moonbit_fs_unstable" "byte_array_read_byte"

///|
fn finish_read_byte_array(reader : HostBytesReader) -> Unit = "__moonbit_fs_unstable" "finish_read_byte_array"

///|
/// All of standard input.
fn read_stdin() -> Result[Bytes, String] {
  let reader = begin_read_byte_array(read_bytes_from_stdin())
  let bytes : Array[Byte] = []
  while byte_array_read_byte(reader) is byte && byte >= 0 {
    bytes.push(byte.to_byte())
  }
  finish_read_byte_array(reader)
  Ok(Bytes::from_array(bytes))
}
