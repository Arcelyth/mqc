///|
/// Write a circuit as OpenQASM 3.0.
/// Unsupported operations and conflicting declarations raise an export error.
pub fn[Q : @circuit.Qid] serialize(
  circuit : @circuit.Circuit[Q],
) -> String raise ExportError {
  guard circuit.parameters().is_empty() &&
    circuit.global_phase().constant_value() is Some(phase) &&
    phase.is_finite() else {
    raise UnsupportedCircuit(
      message="expected bound parameters and a finite global phase",
    )
  }
  let qubits = circuit.qids()
  guard qubits.iter().all(q => q.dim() == 2U) else {
    raise UnsupportedCircuit(
      message="OpenQASM 3 requires two-dimensional qubits",
    )
  }

  let lines = ["OPENQASM 3.0;"]
  let names = Map::from_iter(
    @builder.builtin_gates.iter().map(entry => (entry.0, ())),
  )
  if circuit
    .instructions()
    .any(i => i.gate() is Some(Standard(g)) && !(g is U(_, _, _))) {
    lines.push("include \"stdgates.inc\";")
    for (name, _) in @builder.standard_gates {
      names[name] = ()
    }
  }
  let quantum = circuit.qregs().iter().map(entry => entry.0)
  let classical = circuit.cregs().iter().map(entry => entry.0)
  for name in quantum.concat(classical) {
    reserve_name(name, names)
  }
  let qlabels = declare_wires(
    "qubit",
    "q",
    qubits,
    circuit.qregs(),
    names,
    lines,
  )
  let clabels = declare_wires(
    "bit",
    "c",
    circuit.clbits(),
    circuit.cregs(),
    names,
    lines,
  )
  for index, instruction in circuit.instructions() {
    let wires = instruction.qubits().map(q => qlabels[q])
    let bits = instruction.clbits().map(c => clabels[c])
    write_instruction(instruction.operation(), wires, bits, index, lines)
  }
  if phase != 0 {
    lines.push("gphase(" + angle_literal(phase) + ");")
  }
  lines.join("\n")
}

///|
fn reserve_name(
  name : String,
  names : Map[String, Unit],
) -> Unit raise ExportError {
  guard !name.is_empty() &&
    name_len(name[:]) == name.length() &&
    keyword(name[:], false) == Identifier &&
    @builder.math_constant(name[:]) is None else {
    raise UnsupportedCircuit(message="invalid OpenQASM 3 identifier '\{name}'")
  }
  guard !names.contains(name) else {
    raise UnsupportedCircuit(message="'\{name}' is already declared")
  }
  names[name] = ()
}

///|
fn[I : Eq + Hash] declare_wires(
  kind : String,
  base : String,
  wires : Array[I],
  registers : @circuit.RegisterData[I],
  names : Map[String, Unit],
  lines : Array[String],
) -> Map[I, String] raise ExportError {
  let labels = Map([])
  let declarations = Map([])
  for (name, bits) in registers.iter() {
    guard !bits.is_empty() else {
      raise UnsupportedCircuit(message="empty register '\{name}'")
    }
    declarations[bits[0]] = "\{kind}[\{bits.length()}] \{name};"
    for i, bit in bits {
      guard !labels.contains(bit) else {
        raise UnsupportedCircuit(
          message="overlapping wires in register '\{name}'",
        )
      }
      labels[bit] = "\{name}[\{i}]"
    }
  }
  let mut suffix = 0
  for wire in wires {
    if declarations.get(wire) is Some(line) {
      lines.push(line)
    } else if !labels.contains(wire) {
      while names.contains("\{base}\{suffix}") {
        suffix += 1
      }
      let name = "\{base}\{suffix}"
      suffix += 1
      labels[wire] = name
      lines.push("\{kind} \{name};")
    }
  }
  labels
}

///|
fn[Q] write_instruction(
  op : @circuit.Operation[Q],
  wires : ReadOnlyArray[String],
  bits : ReadOnlyArray[String],
  index : Int32,
  lines : Array[String],
) -> Unit raise ExportError {
  if op is Measure(_) {
    guard bits.is_empty() || bits.length() == wires.length() else {
      raise UnsupportedInstruction(
        index~,
        message="measurement widths must match",
      )
    }
    for i, wire in wires {
      let target = if bits.is_empty() { "" } else { bits[i] + " = " }
      lines.push(target + "measure " + wire + ";")
    }
    return
  }
  guard bits.is_empty() else {
    raise UnsupportedInstruction(
      index~,
      message="unexpected classical operands",
    )
  }
  let call = match op {
    Barrier => "barrier"
    Channel(channel) if is_reset(channel) => "reset"
    Gate(Standard(gate)) => gate_call(gate, index)
    _ =>
      raise UnsupportedInstruction(
        index~,
        message="cannot export '\{op.name()}'",
      )
  }
  lines.push(call + " " + wires.iter().join(", ") + ";")
  // OpenQASM U carries an extra phase of half its first angle.
  if op is Gate(Standard(U(theta, _, _))) && theta != 0 {
    lines.push("gphase(" + angle_literal(-theta / 2) + ");")
  }
}

///|
fn is_reset(channel : @qinfo.Channel) -> Bool {
  guard channel.size() == 2 else { return false }
  let actual = channel.kraus_operators()
  for expected in @builder.reset_qubit.kraus_operators() {
    guard actual.next() is Some(matrix) && matrix.equal(expected) else {
      return false
    }
  }
  actual.next() is None
}

///|
fn gate_call(
  gate : @gate.StandardGate,
  index : Int32,
) -> String raise ExportError {
  let angles = match gate {
    I
    | X
    | Y
    | Z
    | H
    | S
    | Sdg
    | T
    | Tdg
    | SX
    | CX
    | CY
    | CZ
    | CH
    | Swap
    | CCX
    | CSwap => return gate.name()
    Phase(t) | CPhase(t) | CRX(t) | CRY(t) | CRZ(t) => [t]
    RX(t) | RY(t) | RZ(t) => {
      let angle = t.to_angle() catch {
        InvalidAngle(message) | InvalidGate(message) =>
          raise UnsupportedInstruction(index~, message~)
      }
      [angle]
    }
    U(t, p, l) => [t, p, l]
    CU(t, p, l, g) => [t, p, l, g]
    _ =>
      raise UnsupportedInstruction(
        index~,
        message="unsupported gate '\{gate.name()}'",
      )
  }
  guard angles.iter().all(t => t.is_finite()) else {
    raise UnsupportedInstruction(index~, message="gate angles must be finite")
  }
  let name = if gate is U(_, _, _) { "U" } else { gate.name() }
  name + "(" + angles.iter().map(angle_literal).join(", ") + ")"
}

///|
fn angle_literal(value : Double) -> String {
  let text = value.to_string()
  if text.contains_char('.') ||
    text.contains_char('e') ||
    text.contains_char('E') {
    text
  } else {
    text + ".0"
  }
}
