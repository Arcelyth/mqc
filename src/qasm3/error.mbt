///|
pub(all) suberror LexError {
  /// A zero-based UTF-16 source offset and a diagnostic message.
  Invalid(Int32, String)
}

///|
pub(all) suberror ParseError {
  Syntax(Diagnostic)
}

///|
pub(all) suberror CircuitImportError {
  InvalidProgram(Diagnostic)
}

///|
#derive(@debug.Debug)
pub(all) suberror ExportError {
  UnsupportedCircuit(message~ : String)
  UnsupportedInstruction(index~ : Int32, message~ : String)
}
