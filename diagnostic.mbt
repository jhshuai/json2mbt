///|
/// How serious a diagnostic is. An error stops generation; a warning says
/// where the generated types are less precise than they could be.
#derive(Eq, Debug)
pub(all) enum Severity {
  Error
  Warning
}

///|
/// Something json2mbt has to tell about the samples. `code` is a stable,
/// kebab-case name to match on; `message` and `hint` are for people.
#derive(Eq, Debug)
pub(all) struct Diagnostic {
  severity : Severity
  code : String
  /// The label of the sample it is about; empty when it is about every sample
  /// at a place, such as `/labels/*/id`.
  sample : String
  /// Line and column in the sample text, both counted from 1; 0 when not
  /// known.
  line : Int32
  column : Int32
  /// A JSON Pointer to the value; empty for the whole sample or when not
  /// known. Where it is about every sample, `*` stands for any array index.
  pointer : String
  message : String
  /// What to do about it; empty when there is nothing to do.
  hint : String
}

///|
/// The diagnostics that stopped generation: every error found, and the
/// warnings found before them.
pub(all) suberror GenerateError {
  GenerateError(Array[Diagnostic])
}

///|
pub impl Show for GenerateError with fn output(self, logger) {
  let GenerateError(diagnostics) = self
  for i, found in diagnostics {
    if i > 0 {
      logger.write_char('\n')
    }
    logger.write_string(found.to_string())
  }
}

///|
/// Renders a diagnostic the way the command line tool prints it, for example
///
/// ```text
/// error[duplicate-key] issue.json:3:5: the key "id" appears twice in one object
///   hint: keep one of them; json2mbt cannot tell which one a reader uses
/// ```
pub fn Diagnostic::to_string(self : Diagnostic) -> String {
  let severity = match self.severity {
    Error => "error"
    Warning => "warning"
  }
  let place = StringBuilder()
  if self.sample != "" {
    place.write_string(self.sample)
    if self.line > 0 {
      place.write_string(":\{self.line}:\{self.column}")
    }
  }
  if self.pointer != "" {
    if self.sample != "" {
      place.write_char(' ')
    }
    place.write_string("at ")
    place.write_string(printable(self.pointer))
  }
  let where_ = place.to_string()
  let head = if where_ == "" {
    "\{severity}[\{self.code}]: \{self.message}"
  } else {
    "\{severity}[\{self.code}] \{where_}: \{self.message}"
  }
  if self.hint == "" {
    head
  } else {
    "\{head}\n  hint: \{self.hint}"
  }
}

///|
fn error_at(
  code : String,
  message : String,
  hint~ : String = "",
  sample~ : String = "",
  line~ : Int32 = 0,
  column~ : Int32 = 0,
  pointer~ : String = "",
) -> Diagnostic {
  { severity: Error, code, sample, line, column, pointer, message, hint, }
}

///|
fn warning_at(
  code : String,
  message : String,
  hint~ : String = "",
  sample~ : String = "",
  pointer~ : String = "",
) -> Diagnostic {
  {
    severity: Warning,
    code,
    sample,
    line: 0,
    column: 0,
    pointer,
    message,
    hint,
  }
}
