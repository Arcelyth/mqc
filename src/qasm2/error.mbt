///|
#derive(Debug)
pub(all) suberror Qasm2Error {
  Lex(message~ : String, line~ : Int32, column~ : Int32)
  Parse(message~ : String, line~ : Int32, column~ : Int32)
}

///|
fn Span::error(self : Span, message : String) -> Qasm2Error {
  Parse(message~, line=self.line, column=self.column)
}
