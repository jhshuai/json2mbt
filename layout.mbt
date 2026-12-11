// A small layout engine that breaks lines the way `moon fmt` does for the
// shapes json2mbt writes, so that generated files pass `moon fmt --check`:
// a group goes on one line when it fits in 80 columns, else each of its items
// goes on a line of its own, indented two more columns and followed by a
// comma. A comma that ends a line does not count towards the 80 columns.
//
// `moon fmt` lays out a broken list of plain names and literals differently,
// so every group json2mbt writes has an item that is a call or a field access,
// except for the arguments of a `Call`, which are short.

///|
let line_width : Int32 = 80

///|
priv enum Doc {
  Text(String)
  /// `open`, the items separated by `, `, then `close`.
  Group(String, Array[Doc], String)
  /// A group whose last columns, such as the ` {` after the parameters of a
  /// function, do not count when deciding whether it fits.
  Header(String, Array[Doc], String, Int32)
  /// A call of the function that a document gives, with arguments that are
  /// plain names: `read_array(read_int32())(json, path)`. When it does not
  /// fit, the arguments go on a line of their own if the function fits on
  /// the line, else the function is broken and the arguments follow it.
  Call(Doc, String)
}

///|
fn Doc::flat(self : Doc) -> String {
  match self {
    Text(text) => text
    Group(open, items, close) | Header(open, items, close, _) =>
      open + items.map(item => item.flat()).join(", ") + close
    Call(function, arguments) => function.flat() + "(" + arguments + ")"
  }
}

///|
/// The columns `text` takes as `moon fmt` counts them: one per byte of UTF-8,
/// so `é` takes two.
fn columns(text : String) -> Int32 {
  let mut count = 0
  for c in text {
    let code = c.to_int()
    count = count +
      (if code < 0x80 {
        1
      } else if code < 0x800 {
        2
      } else if code < 0x10000 {
        3
      } else {
        4
      })
  }
  count
}

///|
/// Writes the document, which starts at `column` on a line indented by
/// `indent`.
fn Doc::write(
  self : Doc,
  out : StringBuilder,
  column : Int32,
  indent : Int32,
) -> Unit {
  let flat = self.flat()
  let (open, items, close, ignored) = match self {
    Text(_) | Call(_) => ("", [], "", 0)
    Group(open, items, close) => (open, items, close, 0)
    Header(open, items, close, ignored) => (open, items, close, ignored)
  }
  match self {
    Call(function, arguments) if column + columns(flat) > line_width => {
      let name = function.flat()
      if column + columns(name) <= line_width {
        out.write_string(name)
        out.write_string("(\n")
        write_spaces(out, indent + 2)
        out.write_string(arguments)
        out.write_string(",\n")
        write_spaces(out, indent)
        out.write_char(')')
      } else {
        function.write(out, column, indent)
        out.write_string("(\{arguments})")
      }
    }
    Group(_) | Header(_) if column + columns(flat) - ignored > line_width &&
      items.length() > 0 => {
      out.write_string(open)
      out.write_char('\n')
      for item in items {
        write_spaces(out, indent + 2)
        item.write(out, indent + 2, indent + 2)
        out.write_string(",\n")
      }
      write_spaces(out, indent)
      out.write_string(close)
    }
    _ => out.write_string(flat)
  }
}

///|
fn write_spaces(out : StringBuilder, count : Int32) -> Unit {
  for _ in 0..<count {
    out.write_char(' ')
  }
}

///|
/// Writes `prefix` and then the document, as one line or more, at `indent`.
fn write_line(
  out : StringBuilder,
  indent : Int32,
  prefix : String,
  doc : Doc,
) -> Unit {
  write_spaces(out, indent)
  out.write_string(prefix)
  doc.write(out, indent + columns(prefix), indent)
  out.write_char('\n')
}

///|
/// Writes an arm of a `match`, `pattern => body`, at `indent`: on one line
/// when it fits, else with the body on the next line, indented two more
/// columns, and broken there if it still does not fit. The ` =>` does not
/// count; a pattern such as `Name(value)` that does not fit even so is broken
/// like a group, and the body follows its `) =>`.
fn write_arm(
  out : StringBuilder,
  indent : Int32,
  pattern : Doc,
  body : Doc,
) -> Unit {
  let head = pattern.flat()
  if indent + columns(head) + columns(" => ") + columns(body.flat()) <=
    line_width {
    write_line(out, indent, "\{head} => ", body)
  } else if indent + columns(head) <= line_width || !(pattern is Group(_)) {
    write_spaces(out, indent)
    out.write_string("\{head} =>\n")
    write_line(out, indent + 2, "", body)
  } else {
    write_spaces(out, indent)
    pattern.write(out, indent, indent)
    out.write_string(" => ")
    body.write(out, indent + columns(") => "), indent)
    out.write_char('\n')
  }
}

///|
/// Writes `match scrutinee {` at `indent`. When it does not fit, `match` is
/// alone on its line and the scrutinee on the next, indented two more
/// columns, where the ` {` after it does not count.
fn write_match(out : StringBuilder, indent : Int32, scrutinee : Doc) -> Unit {
  let flat = scrutinee.flat()
  write_spaces(out, indent)
  if indent + columns("match ") + columns(flat) + columns(" {") <= line_width {
    out.write_string("match \{flat} {\n")
  } else {
    out.write_string("match\n")
    write_spaces(out, indent + 2)
    scrutinee.write(out, indent + 2, indent + 2)
    out.write_string(" {\n")
  }
}

///|
/// Writes the fields of a struct literal, `name: value`, after `prefix` at
/// `indent`: on one line as `prefix{ a: x, b: y, }` when that fits, else one
/// field per line.
fn write_struct_literal(
  out : StringBuilder,
  indent : Int32,
  prefix : String,
  fields : Array[(String, Doc)],
) -> Unit {
  let flat = fields.map(field => "\{field.0}: \{field.1.flat()}")
  let one_line = if flat.length() == 0 {
    "\{prefix}{}"
  } else {
    "\{prefix}{ \{flat.join(", ")}, }"
  }
  if indent + columns(one_line) <= line_width || fields.length() == 0 {
    write_spaces(out, indent)
    out.write_string(one_line)
    out.write_char('\n')
    return
  }
  write_spaces(out, indent)
  out.write_string(prefix)
  out.write_string("{\n")
  for field in fields {
    write_spaces(out, indent + 2)
    out.write_string(field.0)
    out.write_string(": ")
    field.1.write(out, indent + 2 + columns(field.0) + 2, indent + 2)
    out.write_string(",\n")
  }
  write_spaces(out, indent)
  out.write_string("}\n")
}

///|
/// A string as a MoonBit string literal.
fn string_literal(text : String) -> String {
  let out = StringBuilder()
  out.write_char('"')
  for c in text {
    match c {
      '"' => out.write_string("\\\"")
      '\\' => out.write_string("\\\\")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      _ => {
        let code = c.to_int()
        if code < 0x20 ||
          (code >= 0x7f && code < 0xa0) ||
          code == 0x2028 ||
          code == 0x2029 ||
          code == 0xfeff {
          out.write_string("\\u{")
          out.write_string(code.to_string(radix=16))
          out.write_char('}')
        } else {
          out.write_char(c)
        }
      }
    }
  }
  out.write_char('"')
  out.to_string()
}
