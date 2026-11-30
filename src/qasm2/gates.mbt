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

///|
fn fixed_gate(gate : @gate.StandardGate) -> GateDefinition {
  {
    num_params: 0,
    num_qubits: gate.shape().length(),
    body: Standard(_ => gate),
  }
}

///|
let u_gate : GateDefinition = {
  num_params: 3,
  num_qubits: 1,
  body: Standard(args => @gate.StandardGate::U(args[0], args[1], args[2])),
}

///|
/// The standard header for QASM2, mapped to MQC's native gates.
let qelib1 : Array[(String, GateDefinition)] = [
  ("u3", u_gate),
  (
    "u2",
    {
      num_params: 2,
      num_qubits: 1,
      body: Standard(a => @gate.StandardGate::U(@math.PI / 2.0, a[0], a[1])),
    },
  ),
  (
    "u1",
    {
      num_params: 1,
      num_qubits: 1,
      body: Standard(a => @gate.StandardGate::Phase(a[0])),
    },
  ),
  ("cx", fixed_gate(@gate.StandardGate::CX)),
  ("id", fixed_gate(@gate.StandardGate::I)),
  ("x", fixed_gate(@gate.StandardGate::X)),
  ("y", fixed_gate(@gate.StandardGate::Y)),
  ("z", fixed_gate(@gate.StandardGate::Z)),
  ("h", fixed_gate(@gate.StandardGate::H)),
  ("s", fixed_gate(@gate.StandardGate::S)),
  ("sdg", fixed_gate(@gate.StandardGate::Sdg)),
  ("t", fixed_gate(@gate.StandardGate::T)),
  ("tdg", fixed_gate(@gate.StandardGate::Tdg)),
  (
    "rx",
    {
      num_params: 1,
      num_qubits: 1,
      body: Standard(a => @gate.StandardGate::RX(a[0])),
    },
  ),
  (
    "ry",
    {
      num_params: 1,
      num_qubits: 1,
      body: Standard(a => @gate.StandardGate::RY(a[0])),
    },
  ),
  (
    "rz",
    {
      num_params: 1,
      num_qubits: 1,
      body: Standard(a => @gate.StandardGate::RZ(a[0])),
    },
  ),
  ("cz", fixed_gate(@gate.StandardGate::CZ)),
  ("cy", fixed_gate(@gate.StandardGate::CY)),
  ("ch", fixed_gate(@gate.StandardGate::CH)),
  ("ccx", fixed_gate(@gate.StandardGate::CCX)),
  (
    "crz",
    {
      num_params: 1,
      num_qubits: 2,
      body: Standard(a => @gate.StandardGate::CRZ(a[0])),
    },
  ),
  (
    "cu1",
    {
      num_params: 1,
      num_qubits: 2,
      body: Standard(a => @gate.StandardGate::CPhase(a[0])),
    },
  ),
  (
    "cu3",
    {
      num_params: 3,
      num_qubits: 2,
      body: Standard(a => @gate.StandardGate::CU(a[0], a[1], a[2], 0.0)),
    },
  ),
]
