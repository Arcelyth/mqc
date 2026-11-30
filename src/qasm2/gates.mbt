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

///|
fn validate_gate_arity(
  gate : GateDefinition,
  size : Int32,
  span : Span,
) -> Unit raise Qasm2Error {
  guard size == gate.num_qubits else {
    raise span.error("expected \{gate.num_qubits} gate operands, found \{size}")
  }
}

///|
fn validate_distinct(
  operands : Array[Int32],
  span : Span,
) -> Unit raise Qasm2Error {
  let seen = Map([])
  for index in operands {
    guard !seen.contains(index) else {
      raise span.error("gate operands must refer to distinct qubits")
    }
    seen[index] = ()
  }
}
