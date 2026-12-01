///|
/// Write a circuit using the OpenQASM 2.0 built-ins and original `qelib1.inc`.
pub fn[Q : @circuit.Qid] serialize(
  circuit : @circuit.Circuit[Q],
) -> String raise SerializeError {
  guard circuit.global_phase().constant_value() == Some(0.0) else {
    raise UnsupportedCircuit(
      message="OpenQASM 2 cannot preserve a nonzero or symbolic global phase",
    )
  }
  let qubits = circuit.qids()
  let clbits = circuit.clbits()
  for index, wire in qubits {
    guard wire.dim() == 2U else {
      raise UnsupportedCircuit(
        message="OpenQASM 2 requires dimension 2 at quantum wire \{index}",
      )
    }
  }

  let output = StringBuilder()
  output.write_string("OPENQASM 2.0;\ninclude \"qelib1.inc\";\n")
  if !qubits.is_empty() {
    output.write_string("qreg q[\{qubits.length()}];\n")
  }
  if !clbits.is_empty() {
    output.write_string("creg c[\{clbits.length()}];\n")
  }
  let mut index = 0
  for instruction in circuit.instructions() {
    write_instruction(output, circuit, instruction, index)
    index += 1
  }
  output.to_string()
}

///|
fn[Q : @circuit.Qid] write_instruction(
  output : StringBuilder,
  circuit : @circuit.Circuit[Q],
  instruction : @circuit.Instruction[Q],
  index : Int32,
) -> Unit raise SerializeError {
  let qubits = instruction.qubits()
  let clbits = instruction.clbits()
  let operation = instruction.operation()
  if operation is Measure(_) {
    guard clbits.length() == qubits.length() else {
      raise UnsupportedInstruction(
        index~,
        message="measurement needs one explicit classical destination per measured qubit",
      )
    }
    for offset, qubit in qubits {
      let source = circuit.index_of(qubit).unwrap()
      let target = circuit.clbit_index(clbits[offset]).unwrap()
      output.write_string("measure q[\{source}] -> c[\{target}];\n")
    }
    return
  }

  guard clbits.is_empty() else {
    raise UnsupportedInstruction(
      index~,
      message="only measurements can have classical operands",
    )
  }
  match operation {
    Gate(Standard(gate)) => write_gate(output, gate, index)
    Channel(channel) if is_reset(channel) => output.write_string("reset")
    _ =>
      raise UnsupportedInstruction(
        index~,
        message="cannot serialize '\{operation.name()}' as OpenQASM 2",
      )
  }
  for offset, qubit in qubits {
    let wire = circuit.index_of(qubit).unwrap()
    if offset == 0 {
      output.write_char(' ')
    } else {
      output.write_string(", ")
    }
    output.write_string("q[\{wire}]")
  }
  output.write_string(";\n")
}

///|
fn is_reset(channel : @qinfo.Channel) -> Bool {
  guard channel.size() == 2 else { return false }
  let operators = channel.kraus_operators()
  for expected in reset_channel.kraus_operators() {
    guard operators.next() is Some(actual) && actual.equal(expected) else {
      return false
    }
  }
  operators.next() is None
}

///|
fn write_gate(
  output : StringBuilder,
  gate : @gate.StandardGate,
  index : Int32,
) -> Unit raise SerializeError {
  let (name, angles) = match gate {
    I | X | Y | Z | H | S | Sdg | T | Tdg | CH | CX | CY | CZ | CCX =>
      (gate.name(), [])
    RX(theta) | RY(theta) | RZ(theta) => {
      let value = theta.to_angle() catch {
        @gate.GateError::InvalidAngle(message)
        | @gate.GateError::InvalidGate(message) =>
          raise UnsupportedInstruction(index~, message~)
      }
      (gate.name(), [value])
    }
    CRZ(theta) => (gate.name(), [theta])
    Phase(theta) => ("u1", [theta])
    CPhase(theta) => ("cu1", [theta])
    U(theta, phi, lambda) => ("U", [theta, phi, lambda])
    CU(theta, phi, lambda, gamma) if gamma == 0.0 =>
      ("cu3", [theta, phi, lambda])
    _ =>
      raise UnsupportedInstruction(
        index~,
        message="cannot serialize gate '\{gate.name()}' as OpenQASM 2",
      )
  }
  output.write_string(name)
  if !angles.is_empty() {
    output.write_char('(')
    for offset, angle in angles {
      guard angle.is_finite() else {
        raise UnsupportedInstruction(
          index~,
          message="gate angle must be finite",
        )
      }
      if offset > 0 {
        output.write_string(", ")
      }
      output.write_string(angle_literal(angle))
    }
    output.write_char(')')
  }
}

///|
fn angle_literal(angle : Double) -> String {
  let literal = angle.to_string()
  // OpenQASM requires a decimal point before an exponent.
  if literal.exact_view().split_once("e") is Some((base, exponent)) &&
    !base.contains_char('.') {
    "\{base}.0e\{exponent}"
  } else {
    literal
  }
}
