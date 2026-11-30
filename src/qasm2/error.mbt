///|
#derive(Debug)
pub(all) suberror Qasm2Error {
  Lex(message~ : String, line~ : Int32, column~ : Int32)
  Parse(message~ : String, line~ : Int32, column~ : Int32)
}

///|
#derive(Debug)
pub(all) suberror SerializeError {
  UnsupportedCircuit(message~ : String)
  UnsupportedInstruction(index~ : Int32, message~ : String)
}
