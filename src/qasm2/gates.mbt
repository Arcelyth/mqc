///|
priv struct GateDefinition {
  num_params : Int32
  num_qubits : Int32
  body : GateBody
}

///|
priv enum GateBody {
  Standard((Array[Double]) -> @gate.StandardGate)
  Defined(Array[GateCall])
  Undefined(String)
}

///|
/// A call in a declared gate body. The operands are local to that declaration.
priv struct GateCall {
  gate : GateDefinition
  arguments : Array[Expr]
  operands : Array[Int32]
}

///|
let qelib1 : Array[(String, GateDefinition)] = []
