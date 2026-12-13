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
  if circuit.instructions().any(i => i.gate() is Some(g) && needs_stdgates(g)) {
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
    Gate(gate) => return write_gate(gate, wires, index, lines)
    _ =>
      raise UnsupportedInstruction(
        index~,
        message="cannot export '\{op.name()}'",
      )
  }
  lines.push(call + " " + wires.iter().join(", ") + ";")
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
fn needs_stdgates(gate : @gate.Gate) -> Bool {
  match gate {
    Controlled(target~, ..) => needs_stdgates(target)
    Standard(g) => !(g is (U(_, _, _) | R(_, _)))
    _ => false
  }
}

///|
fn write_gate(
  gate : @gate.Gate,
  wires : ReadOnlyArray[String],
  index : Int32,
  lines : Array[String],
) -> Unit raise ExportError {
  let mut target = gate
  let mut modifiers = ""
  // The first control is the most significant bit of the active block.
  while target is Controlled(target=inner, offset~, ..) {
    let block = offset / inner.size()
    let count = target.arity() - inner.arity()
    for i in 0..<count {
      modifiers += if (block & (1 << (count - i - 1))) == 0 {
        "negctrl @ "
      } else {
        "ctrl @ "
      }
    }
    target = inner
  }
  let n = wires.length() - target.arity()
  let controls = wires[:n].iter().join(", ")
  fn emit(call : String, args : String) -> Unit {
    let operands = if n == 0 {
      args
    } else if args.is_empty() {
      controls
    } else {
      controls + ", " + args
    }
    let suffix = if operands.is_empty() { ";" } else { " " + operands + ";" }
    lines.push(modifiers + call + suffix)
  }
  let args = wires[n:]
  match target {
    Standard(g) => write_standard(g, args, index, emit)
    Monomial(phases~, ..) if target.arity() == 0 =>
      emit("gphase(" + angle_literal(argument(phases[0])) + ")", "")
    Dense(matrix~, ..) if target.arity() == 1 => {
      // Controlled U is stored as a matrix including its relative phase.
      let a = matrix.at(0, 0)
      let phase = argument(a)
      let theta = 2.0 * @math.atan2(matrix.at(1, 0).abs(), a.abs())
      let phi = argument(matrix.at(1, 0)) - phase
      let lambda = argument(-matrix.at(0, 1)) - phase
      write_u(theta, phi, lambda, phase, args[0], index, emit)
    }
    Monomial(columns~, phases~, ..) if target.arity() == 1 => {
      let phase = argument(phases[0])
      let diff = argument(phases[1]) - phase
      let t = if columns[0] == 0 { 0.0 } else { @math.PI }
      write_u(t, diff, t, phase, args[0], index, emit)
    }
    _ =>
      raise UnsupportedInstruction(
        index~,
        message="cannot export '\{target.name()}'",
      )
  }
}

///|
fn argument(z : @maths.Complex) -> Double {
  @math.atan2(z.im, z.re)
}

///|
fn write_u(
  t : Double,
  p : Double,
  l : Double,
  phase : Double,
  wire : String,
  index : Int32,
  emit : (String, String) -> Unit,
) -> Unit raise ExportError {
  emit(rotation_call("U", [t, p, l], index), wire)
  // Apply the OpenQASM U phase correction under the same controls.
  if phase != t / 2 {
    emit(rotation_call("gphase", [phase - t / 2], index), "")
  }
}

///|
fn write_standard(
  gate : @gate.StandardGate,
  wires : ArrayView[String],
  index : Int32,
  emit : (String, String) -> Unit,
) -> Unit raise ExportError {
  let args = wires.iter().join(", ")
  match gate {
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
    | CSwap => emit(gate.name(), args)
    SXdg => emit("inv @ sx", args)
    CS => emit("ctrl @ s", args)
    CSdg => emit("ctrl @ sdg", args)
    CSX => emit("ctrl @ sx", args)
    CSXdg => emit("ctrl @ inv @ sx", args)
    CCZ => emit("ctrl @ cz", args)
    Phase(t) | CPhase(t) | CRX(t) | CRY(t) | CRZ(t) =>
      emit(rotation_call(gate.name(), [t], index), args)
    RX(t) | RY(t) | RZ(t) => {
      let angle = t.to_angle() catch {
        InvalidAngle(message) | InvalidGate(message) =>
          raise UnsupportedInstruction(index~, message~)
      }
      emit(rotation_call(gate.name(), [angle], index), args)
    }
    U(t, p, l) => write_u(t, p, l, 0, args, index, emit)
    R(t, p) =>
      write_u(t, p - @math.PI / 2, @math.PI / 2 - p, 0, args, index, emit)
    CU(t, p, l, g) => emit(rotation_call("cu", [t, p, l, g], index), args)
    ISwap | ISwapDg => {
      let s = if gate is ISwap { "s" } else { "sdg" }
      emit(s, wires[0])
      emit(s, wires[1])
      emit("cz", args)
      emit("swap", args)
    }
    DCX | DCXdg => {
      let reversed = wires[1] + ", " + wires[0]
      emit("cx", if gate is DCX { args } else { reversed })
      emit("cx", if gate is DCX { reversed } else { args })
    }
    RXX(t) | RYY(t) | RZZ(t) | RZX(t) =>
      write_pauli_rotation(gate, rotation_call("rz", [t], index), wires, emit)
    ECR => {
      write_standard(RZX(@math.PI / 2), wires, index, emit)
      emit("x", wires[0])
    }
  }
}

///|
fn write_pauli_rotation(
  gate : @gate.StandardGate,
  rz : String,
  wires : ArrayView[String],
  emit : (String, String) -> Unit,
) -> Unit {
  let a = wires[0]
  let b = wires[1]
  // Change each Pauli axis to Z, rotate the parity, then undo the basis change.
  let basis = if gate is RYY(_) { "sx" } else { "h" }
  let undo = if gate is RYY(_) { "inv @ sx" } else { "h" }
  let both = gate is (RXX(_) | RYY(_))
  if both {
    emit(basis, a)
  }
  if !(gate is RZZ(_)) {
    emit(basis, b)
  }
  emit("cx", a + ", " + b)
  emit(rz, b)
  emit("cx", a + ", " + b)
  if !(gate is RZZ(_)) {
    emit(undo, b)
  }
  if both {
    emit(undo, a)
  }
}

///|
fn rotation_call(
  name : String,
  angles : Array[Double],
  index : Int32,
) -> String raise ExportError {
  guard angles.iter().all(t => t.is_finite()) else {
    raise UnsupportedInstruction(index~, message="gate angles must be finite")
  }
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
