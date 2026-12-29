///|
pub(all) struct Diagnostic {
  start : Int32
  end : Int32
  line : Int32
  column : Int32
  message : String
}

///|
fn diagnostic(s : String, a : Int32, b : Int32, message : String) -> ParseError {
  Syntax(Diagnostic::from_source(s, a, b, message))
}

///|
fn Diagnostic::from_source(
  s : String,
  a : Int32,
  b : Int32,
  message : String,
) -> Diagnostic {
  let mut line = 1
  let mut col = 1
  for i = 0; i < a; i = i + 1 {
    if s[i] == 13 || s[i] == 10 {
      if s[i] != 10 || i == 0 || s[i - 1] != 13 {
        line += 1
      }
      col = 1
    } else {
      col += 1
    }
  }
  { start: a, end: b, line, column: col, message, }
}

///|
/// Gate bodies can fail after their file has been processed.
/// Find the file that owns the error and report the position within it.
fn Diagnostic::from_sources(
  // (offset, filename, source)
  sources : Array[(Int32, String, String)],
  range : @builder.SourceRange,
  message : String,
) -> Diagnostic {
  for (offset, name, source) in sources {
    if range.start >= offset && range.start <= offset + source.length() {
      let message = if offset == 0 {
        message
      } else {
        "in '\{name}': \{message}"
      }
      return Diagnostic::from_source(
        source,
        range.start - offset,
        range.end - offset,
        message,
      )
    }
  }
  Diagnostic::from_source(sources[0].2, 0, 0, message)
}
