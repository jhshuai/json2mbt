// Reads all of standard input for the native backend, in binary mode on
// Windows so that line endings and a Ctrl-Z byte stay as they are.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "moonbit.h"
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

static int json2mbt_stdin_failed = 0;

// All of standard input, or empty bytes when it cannot be read or is longer
// than 1 GiB; json2mbt_stdin_failed tells which.
MOONBIT_FFI_EXPORT moonbit_bytes_t json2mbt_read_stdin(void) {
  size_t length = 0, capacity = 65536;
  char *buffer = malloc(capacity);
  json2mbt_stdin_failed = buffer == NULL;
#ifdef _WIN32
  _setmode(_fileno(stdin), _O_BINARY);
#endif
  while (buffer != NULL) {
    if (length == capacity) {
      char *larger = capacity > 0x3fffffff ? NULL : realloc(buffer, capacity * 2);
      if (larger == NULL) {
        json2mbt_stdin_failed = 1;
        break;
      }
      buffer = larger;
      capacity *= 2;
    }
    size_t count = fread(buffer + length, 1, capacity - length, stdin);
    length += count;
    if (count == 0) {
      json2mbt_stdin_failed = ferror(stdin) != 0;
      break;
    }
  }
  moonbit_bytes_t bytes =
      moonbit_make_bytes(json2mbt_stdin_failed ? 0 : (int32_t)length, 0);
  if (!json2mbt_stdin_failed && length > 0) {
    memcpy(bytes, buffer, length);
  }
  free(buffer);
  return bytes;
}

MOONBIT_FFI_EXPORT int json2mbt_stdin_failed_flag(void) {
  return json2mbt_stdin_failed;
}
