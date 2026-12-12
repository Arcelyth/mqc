///|
/// Export a MQC circuit as OpenQASM 2.0 program.
pub fn[Q : @circuit.Qid] serialize(
  circuit : @circuit.Circuit[Q],
) -> String raise ExportError {
  // Rejecting a global phase that OpenQASM 2 would omit.
  guard circuit.global_phase().constant_value() == Some(0.0) else {
    raise UnsupportedCircuit(
      message="OpenQASM 2 cannot preserve a nonzero global phase",
    )
  }

  guard circuit.parameters().is_empty() else {
    raise UnsupportedCircuit(
      message="cannot export a circuit with unbound parameters",
    )
  }
  let qubits = circuit.qids()
  for i, q in qubits {
    guard q.dim() == 2U else {
      raise UnsupportedCircuit(
        message="OpenQASM 2 requires dimension 2 at quantum wire \{i}",
      )
    }
  }

  let used = Map([])
  let registers = []
  fn add_register(keyword : String, name : String, width : Int32) -> String {
    let name = export_name(name, "reg_", candidate => used.contains(candidate))
    used[name] = ()
    registers.push("\{keyword} \{name}[\{width}];")
    name
  }
  let qlabels = Map([])
  let clabels = Map([])
  let cregs = Map([])
  // A register measurement must cover every bit in declaration order.
  let register_names = Map([])
  for (name, bits) in circuit.qregs().iter() {
    label_bits(
      qlabels,
      bits,
      add_register("qreg", name, bits.length()),
      register_names,
    )
  }
  for (name, bits) in circuit.cregs().iter() {
    let label = add_register("creg", name, bits.length())
    cregs[(name, bits)] = label
    label_bits(clabels, bits, label, register_names)
  }
  label_loose(qubits, qlabels, register_names, n => {
    add_register("qreg", "qregless", n)
  })
  label_loose(circuit.clbits(), clabels, register_names, n => {
    add_register("creg", "cregless", n)
  })

  let definitions : GateDecls = {
    reserved: used,
    entries: Map([]),
    needs_qelib: false,
  }
  let instructions = []
  for index, instruction in circuit.instructions() {
    let line = instruction_line(
      instruction, qlabels, clabels, cregs, register_names, index, definitions,
    )
    if line is Some(text) {
      instructions.push(text)
    }
  }
  let header = ["OPENQASM 2.0;"]
  // An empty circuit still needs a statement after the version header.
  if definitions.needs_qelib ||
    (registers.is_empty() && instructions.is_empty()) {
    for (name, _) in qelib1 {
      if used.contains(name) || definitions.entries.contains(name) {
        raise UnsupportedCircuit(
          message="'\{name}' conflicts with a gate declared by qelib1.inc",
        )
      }
    }
    header.push("include \"qelib1.inc\";")
  }
  header
  .iter()
  .concat(definitions.lines())
  .concat(registers.iter())
  .concat(instructions.iter())
  .join("\n")
}

///|
fn[I : Eq + Hash] label_bits(
  labels : Map[I, String],
  bits : ReadOnlyArray[I],
  name : String,
  register_names : Map[ArrayView[String], String],
) -> Unit {
  let indexed = ReadOnlyArray::makei(bits.length(), i => bit_key(name, i))
  for i, bit in bits {
    labels[bit] = indexed[i]
  }
  register_names[indexed[:]] = name
}

///|
fn[I : Eq + Hash] label_loose(
  bits : Array[I],
  labels : Map[I, String],
  register_names : Map[ArrayView[String], String],
  add_register : (Int32) -> String,
) -> Unit {
  let loose = ReadOnlyArray::from_iter(
    bits.iter().filter(bit => !labels.contains(bit)),
  )
  if !loose.is_empty() {
    label_bits(labels, loose, add_register(loose.length()), register_names)
  }
}

///|
fn export_name(
  raw : String,
  prefix : String,
  taken : (String) -> Bool,
) -> String {
  let escaped = String::from_iter(
    raw.iter().map(c => if is_word_char(c) { c } else { '_' }),
  )
  let valid = try Lexer::new(escaped).next().kind == Identifier catch {
    _ => false
  }
  let base = if valid { escaped } else { prefix + escaped }
  if !taken(base) {
    return base
  }
  for i = 0; ; i = i + 1 {
    let name = "\{base}\{i}"
    if !taken(name) {
      break name
    }
  }
}

///|
fn[Q : Eq + Hash] instruction_line(
  instruction : @circuit.Instruction[Q],
  qlabels : Map[Q, String],
  clabels : Map[@circuit.ClbitId, String],
  cregs : Map[(String, ReadOnlyArray[@circuit.ClbitId]), String],
  register_names : Map[ArrayView[String], String],
  index : Int32,
  definitions : GateDecls,
) -> String? raise ExportError {
  let (prefix, inner, op) = match instruction.operation() {
    ControlFlow(IfElse(branch)) => {
      guard branch.on_false().next() is None else {
        raise UnsupportedInstruction(
          index~,
          message="OpenQASM 2 has no else branch",
        )
      }
      let prefix = condition_prefix(branch.condition(), cregs, index)
      let body = branch.on_true()
      guard body.next() is Some(inner) else {
        raise UnsupportedInstruction(
          index~,
          message="OpenQASM 2 requires a single instruction in a conditional",
        )
      }
      if body.next() is Some(_) ||
        (inner.operation() is Measure(_) && inner.qubits().length() > 1) {
        let statement = if inner.operation() is Measure(_) {
          register_measurement(
            branch.on_true(),
            qlabels,
            clabels,
            register_names,
            index,
          )
        } else {
          conditional_gate(branch.on_true(), qlabels, definitions, index)
        }
        return Some(prefix + statement)
      }
      (prefix, inner, inner.operation())
    }
    ControlFlow(Guarded(condition, op)) =>
      (condition_prefix(condition, cregs, index), instruction, op)
    ControlFlow(_) =>
      raise UnsupportedInstruction(
        index~,
        message="OpenQASM 2 cannot represent loops",
      )
    op => ("", instruction, op)
  }
  let conditional = !prefix.is_empty()
  let line = qasm_line(
    op,
    inner.qubits().map(q => qlabels[q]),
    inner.clbits().map(c => clabels[c]),
    index,
    conditional~,
    definitions,
  )
  line.map(text => prefix + text)
}

///|
/// Write a gate body using local qubit names, then call it on the circuit wires.
fn[Q : Eq + Hash] conditional_gate(
  body : Iter[@circuit.Instruction[Q]],
  qlabels : Map[Q, String],
  definitions : GateDecls,
  index : Int32,
) -> String raise ExportError {
  let formals : Map[Q, String] = Map([])
  let lines = []
  for instruction in body {
    let op = instruction.operation()
    guard op is (Gate(_) | Opaque(_, _) | Barrier) &&
      instruction.clbits().is_empty() else {
      raise UnsupportedInstruction(
        index~,
        message="only gates and barriers can appear in a gate body",
      )
    }
    let wires = instruction
      .qubits()
      .map(q => formals.get_or_init(q, () => "q\{formals.length()}"))
    if qasm_line(op, wires, [], index, conditional=false, definitions)
      is Some(line) {
      lines.push(line)
    }
  }
  let name = definitions.gate_body(formals.values().join(","), lines.join(" "))
  name + " " + formals.keys().map(q => qlabels[q]).join(",") + ";"
}

///|
fn condition_prefix(
  condition : &@circuit.Condition,
  cregs : Map[(String, ReadOnlyArray[@circuit.ClbitId]), String],
  index : Int32,
) -> String raise ExportError {
  guard condition.register_equality() is Some(eq) &&
    eq.value >= 0N &&
    cregs.get((eq.name, eq.bits)) is Some(name) else {
    raise UnsupportedInstruction(
      index~,
      message="condition must compare a declared classical register with a nonnegative integer",
    )
  }
  "if (" + name + " == " + eq.value.to_string() + ") "
}

///|
fn[Q : Eq + Hash] register_measurement(
  body : Iter[@circuit.Instruction[Q]],
  qlabels : Map[Q, String],
  clabels : Map[@circuit.ClbitId, String],
  register_names : Map[ArrayView[String], String],
  index : Int32,
) -> String raise ExportError {
  let wires = []
  let bits = []
  for inner in body {
    guard inner.operation() is Measure(_) &&
      inner.qubits().length() == inner.clbits().length() else {
      raise UnsupportedInstruction(
        index~,
        message="conditional body must fit in one OpenQASM 2 statement",
      )
    }
    for i, wire in inner.qubits() {
      wires.push(qlabels[wire])
      bits.push(clabels[inner.clbits()[i]])
    }
  }
  guard register_names.get(wires[:]) is Some(source) &&
    register_names.get(bits[:]) is Some(target) else {
    raise UnsupportedInstruction(
      index~,
      message="conditional measurement must cover both registers in order",
    )
  }
  "measure " + source + " -> " + target + ";"
}

///|
fn[Q] qasm_line(
  op : @circuit.Operation[Q],
  wires : ReadOnlyArray[String],
  bits : ReadOnlyArray[String],
  index : Int32,
  conditional~ : Bool,
  definitions : GateDecls,
) -> String? raise ExportError {
  if op is Measure(_) {
    guard bits.length() == wires.length() else {
      raise UnsupportedInstruction(
        index~,
        message="measurement needs one classical destination per qubit",
      )
    }
    guard !conditional || wires.length() == 1 else {
      raise UnsupportedInstruction(
        index~,
        message="conditional measurement must write one bit",
      )
    }
    return Some(
      wires
      .iter()
      .mapi((i, wire) => "measure " + wire + " -> " + bits[i] + ";")
      .join("\n"),
    )
  }
  guard bits.is_empty() else {
    raise UnsupportedInstruction(
      index~,
      message="only measurements can have classical operands",
    )
  }
  let name = match op {
    Barrier => {
      if wires.is_empty() {
        return None
      }
      if conditional {
        let args = formal_names("q", wires.length())
        definitions.gate_body(args, "barrier " + args + ";")
      } else {
        "barrier"
      }
    }
    Channel(channel) if is_reset(channel) => "reset"
    Gate(gate) => definitions.gate_call(gate, index)
    Opaque(name, arguments) => {
      let declared = definitions.opaque_gate(
        name,
        arguments.length(),
        wires.length(),
      )
      parameterized_call(declared, arguments[:], index)
    }
    _ =>
      raise UnsupportedInstruction(
        index~,
        message="cannot export '\{op.name()}' in OpenQASM 2",
      )
  }
  Some(name + " " + wires.iter().join(",") + ";")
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
// Definitions use only U, CX and gates in the original qelib1.inc.
// Prefix extensions so they also work with headers that already define them.
fn standard_spelling(
  gate : @gate.StandardGate,
  index : Int32,
) -> (String, Array[Double], String?) raise ExportError {
  match gate {
    CX => ("CX", [], None)
    I | X | Y | Z | H | S | Sdg | T | Tdg | CH | CY | CZ | CCX =>
      (gate.name(), [], None)
    RX(theta) | RY(theta) | RZ(theta) => {
      let angle = theta.to_angle() catch {
        @gate.GateError::InvalidAngle(message)
        | @gate.GateError::InvalidGate(message) =>
          raise UnsupportedInstruction(index~, message~)
      }
      (gate.name(), [angle], None)
    }
    CRZ(t) => ("crz", [t], None)
    Phase(t) => ("u1", [t], None)
    CPhase(t) => ("cu1", [t], None)
    U(t, p, l) => ("U", [t, p, l], None)
    R(t, p) => ("U", [t, p - @math.PI / 2.0, @math.PI / 2.0 - p], None)
    CU(t, p, l, g) =>
      (
        "mqc_cu",
        [t, p, l, g],
        Some(
          "(t,p,l,g) a,b { u1(g+(l+p)/2) a; u1((l-p)/2) b; CX a,b; U(-t/2,0,-(p+l)/2) b; CX a,b; U(t/2,p,0) b; }",
        ),
      )
    SX => ("mqc_sx", [], Some(" a { h a; s a; h a; }"))
    SXdg => ("mqc_sxdg", [], Some(" a { h a; sdg a; h a; }"))
    CS => ("mqc_cs", [], Some(" a,b { cu1(pi/2) a,b; }"))
    CSdg => ("mqc_csdg", [], Some(" a,b { cu1(-pi/2) a,b; }"))
    CSX => ("mqc_csx", [], Some(" a,b { h b; cu1(pi/2) a,b; h b; }"))
    CSXdg => ("mqc_csxdg", [], Some(" a,b { h b; cu1(-pi/2) a,b; h b; }"))
    CRX(t) => ("mqc_crx", [t], Some("(t) a,b { h b; crz(t) a,b; h b; }"))
    CRY(t) =>
      (
        "mqc_cry",
        [t],
        Some("(t) a,b { ry(t/2) b; CX a,b; ry(-t/2) b; CX a,b; }"),
      )
    Swap => ("mqc_swap", [], Some(" a,b { CX a,b; CX b,a; CX a,b; }"))
    ISwap =>
      (
        "mqc_iswap",
        [],
        Some(" a,b { s a; s b; cz a,b; CX a,b; CX b,a; CX a,b; }"),
      )
    ISwapDg =>
      (
        "mqc_iswapdg",
        [],
        Some(" a,b { sdg a; sdg b; cz a,b; CX a,b; CX b,a; CX a,b; }"),
      )
    DCX => ("mqc_dcx", [], Some(" a,b { CX a,b; CX b,a; }"))
    DCXdg => ("mqc_dcxdg", [], Some(" a,b { CX b,a; CX a,b; }"))
    RZZ(t) => ("mqc_rzz", [t], Some("(t) a,b { CX a,b; rz(t) b; CX a,b; }"))
    RZX(t) =>
      ("mqc_rzx", [t], Some("(t) a,b { h b; CX a,b; rz(t) b; CX a,b; h b; }"))
    RXX(t) =>
      (
        "mqc_rxx",
        [t],
        Some("(t) a,b { h a; h b; CX a,b; rz(t) b; CX a,b; h a; h b; }"),
      )
    RYY(t) =>
      (
        "mqc_ryy",
        [t],
        Some(
          "(t) a,b { sdg a; sdg b; h a; h b; CX a,b; rz(t) b; CX a,b; h a; h b; s a; s b; }",
        ),
      )
    ECR =>
      (
        "mqc_ecr",
        [],
        Some(" a,b { h b; CX a,b; rz(pi/2) b; CX a,b; h b; x a; }"),
      )
    CCZ => ("mqc_ccz", [], Some(" a,b,c { h c; ccx a,b,c; h c; }"))
    CSwap => ("mqc_cswap", [], Some(" a,b,c { CX c,b; ccx a,b,c; CX c,b; }"))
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
