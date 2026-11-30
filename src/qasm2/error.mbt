///|
#derive(Debug)
pub(all) suberror Qasm2Error {
  Lex(message~ : String, line~ : Int32, column~ : Int32)
  Parse(message~ : String, line~ : Int32, column~ : Int32)
}
