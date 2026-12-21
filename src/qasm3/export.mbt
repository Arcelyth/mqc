///|
/// Write OpenQASM 3.0, or 3.1 for switch or mixed physical and virtual qubits.
/// Unsupported operations and conflicting declarations raise an export error.
pub fn[Q : @circuit.Qid] serialize(
  circuit : @circuit.Circuit[Q],
) -> String raise ExportError {
  let qubits = circuit.qids()
  guard qubits.iter().all(q => q.dim() == 2U) else {
    raise UnsupportedCircuit(
      message="OpenQASM 3 requires two-dimensional qubits",
    )
  }

  let names = Map::from_iter(
    @builder.builtin_gates.iter().map(entry => (entry.0, ())),
  )
  let params = circuit.parameters()
  for param in params {
    reserve_name(param.name(), names)
  }
  let physical = Map([])
  for q in qubits {
    if circuit.physical_qubit(q) is Some(address) {
      physical[q] = "$\{address}"
    }
  }
  let mixed = !physical.is_empty() && physical.length() < qubits.length()
  let qregs = virtual_registers(circuit.qregs(), physical)
  let quantum = qregs.iter().map(entry => entry.0)
  let classical = circuit.cregs().iter().map(entry => entry.0)
  for name in quantum.concat(classical) {
    reserve_name(name, names)
  }
  let keys = Map([])
  let conflict = @builder.standard_gates
    .iter()
    .any(entry => names.contains(entry.0))
  let (stdgates, has_switch) = scan_instructions(
    circuit.instructions(),
    keys,
    conflict,
  )
  let lines = [
    if has_switch || mixed {
      "OPENQASM 3.1;"
    } else {
      "OPENQASM 3.0;"
    },
  ]
  if stdgates {
    lines.push("include \"stdgates.inc\";")
    for (name, _) in @builder.standard_gates {
      if names.contains(name) {
        raise UnsupportedCircuit(message="'\{name}' is already declared")
      }
      names[name] = ()
    }
  }
  for param in params {
    lines.push("input float[64] \{param.name()};")
  }
  // A generated scalar must not take the name of a measurement key.
  let reserved = if keys.is_empty() { names } else { names.copy() }
  for key in keys.keys() {
    reserved[key] = ()
  }
  let qlabels = declare_wires(
    "qubit",
    "q",
    qubits,
    qregs,
    reserved,
    lines,
    labels=physical.copy(),
  )
  let clabels = declare_wires(
    "bit",
    "c",
    circuit.clbits(),
    circuit.cregs(),
    reserved,
    lines,
  )
  write_body(
    circuit,
    qlabels,
    clabels,
    keys,
    names,
    lines,
    stdgates,
    unused=physical,
  )
  let phase = circuit.global_phase()
  if phase.constant_value() != Some(0.0) {
    lines.push("gphase(" + angle_text(phase) + ");")
  }
  lines.join("\n")
}

///|
fn[Q : @circuit.Qid] virtual_registers(
  registers : @circuit.RegisterData[Q],
  physical : Map[Q, String],
) -> @circuit.RegisterData[Q] {
  if physical.is_empty() {
    return registers
  }
  let mut result = @circuit.RegisterData::new()
  for (name, wires) in registers.iter() {
    if !wires.iter().any(q => physical.contains(q)) {
      result = result.add(name, wires)
    }
  }
  result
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
  labels~ : Map[I, String] = {},
) -> Map[I, String] raise ExportError {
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
/// Check nested blocks before choosing the include and declaring measurement keys.
fn[Q] scan_instructions(
  instructions : Iter[@circuit.Instruction[Q]],
  keys : Map[String, ReadOnlyArray[String]],
  conflict : Bool,
) -> (Bool, Bool) {
  let mut has_switch = false
  let mut standard = false
  fn scan(op : @circuit.Operation[Q]) -> Unit {
    match op {
      ControlFlow(Switch(block)) => {
        has_switch = true
        if block.target() is Measurement(key) {
          keys[key] = []
        }
        for (_, body) in block.cases() {
          for child in body {
            scan(child.operation())
          }
        }
        if block.default() is Some(body) {
          for child in body {
            scan(child.operation())
          }
        }
      }
      ControlFlow(IfElse(branch)) => {
        collect_keys(branch.condition(), keys)
        for child in branch.on_true().concat(branch.on_false()) {
          scan(child.operation())
        }
      }
      ControlFlow(Box(block)) =>
        for child in block.body() {
          scan(child.operation())
        }
      ControlFlow(ForLoop(block)) if block.count() > 0 =>
        for child in block.body() {
          scan(child.operation())
        }
      ControlFlow(WhileLoop(block)) => {
        collect_keys(block.condition(), keys)
        for child in block.body() {
          scan(child.operation())
        }
      }
      ControlFlow(Guarded(condition, inner)) => {
        collect_keys(condition, keys)
        scan(inner)
      }
      Gate(g) => standard = standard || needs_stdgates(g, conflict)
      _ => ()
    }
  }
  for inst in instructions {
    scan(inst.operation())
  }
  (standard, has_switch)
}

///|
/// Find measurements that need classical storage for a later key predicate.
fn collect_keys(
  condition : &@circuit.Condition,
  keys : Map[String, ReadOnlyArray[String]],
) -> Unit {
  guard condition.expression() is Some(Measurement(predicate)) else { return }
  match predicate {
    Nonzero(key) => keys[key] = []
    And(l, r) | Or(l, r) => {
      collect_keys(l, keys)
      collect_keys(r, keys)
    }
    Not(inner) => collect_keys(inner, keys)
  }
}

///|
fn measured_bits(
  key : String,
  keys : Map[String, ReadOnlyArray[String]],
  measured : @hashmap.HashMap[String, String],
  index : Int32,
) -> ReadOnlyArray[String] raise ExportError {
  guard keys.get(key) is Some(bits) &&
    !bits.is_empty() &&
    bits.iter().all(bit => measured.get(bit) == Some(key)) else {
    raise UnsupportedInstruction(index~, message="missing measurement '\{key}'")
  }
  bits
}

///|
fn condition_text(
  condition : &@circuit.Condition,
  labels : Map[@circuit.ClbitId, String],
  registers : Map[String, ReadOnlyArray[@circuit.ClbitId]],
  keys : Map[String, ReadOnlyArray[String]],
  measured : @hashmap.HashMap[String, String],
  index : Int32,
) -> String raise ExportError {
  fn render(c : &@circuit.Condition) -> String raise ExportError {
    match c.expression() {
      Some(Bit(id, expected)) => {
        guard labels.get(id) is Some(name) else {
          raise UnsupportedInstruction(index~, message="unknown classical bit")
        }
        if expected is Some(value) {
          guard value >= 0 else {
            raise UnsupportedInstruction(
              index~,
              message="negative comparison value",
            )
          }
          "\{name} == \{value}"
        } else {
          name
        }
      }
      Some(Register(name, bits, expected)) => {
        guard registers.get(name) == Some(bits) else {
          raise UnsupportedInstruction(
            index~,
            message="unknown classical register '\{name}'",
          )
        }
        if expected is Some(value) {
          guard value >= 0N else {
            raise UnsupportedInstruction(
              index~,
              message="negative comparison value",
            )
          }
          "\{name} == \{value}"
        } else {
          name
        }
      }
      Some(Measurement(predicate)) =>
        match predicate {
          Nonzero(key) => {
            let bits = measured_bits(key, keys, measured, index)
            if bits.length() == 1 {
              bits[0]
            } else {
              "(" + bits.iter().join(" || ") + ")"
            }
          }
          Not(inner) => "!(" + render(inner) + ")"
          And(l, r) => "(" + render(l) + " && " + render(r) + ")"
          Or(l, r) => "(" + render(l) + " || " + render(r) + ")"
        }
      None =>
        raise UnsupportedInstruction(index~, message="unsupported condition")
    }
  }
  render(condition)
}

///|
/// Give a named measurement a destination only when a condition reads it.
fn measurement_targets(
  key : String,
  width : Int32,
  bits : ReadOnlyArray[String],
  previous : ReadOnlyArray[String],
  names : Map[String, Unit],
  declarations : Array[String],
  index : Int32,
) -> ReadOnlyArray[String] raise ExportError {
  if !previous.is_empty() {
    let first = if width == 1 { key } else { "\{key}[0]" }
    guard previous.length() == width &&
      (previous == bits || (bits.is_empty() && previous[0] == first)) else {
      raise UnsupportedInstruction(
        index~,
        message="inconsistent destinations for '\{key}'",
      )
    }
    return previous
  }
  if !bits.is_empty() {
    return bits
  }
  reserve_name(key, names)
  if width == 1 {
    declarations.push("bit \{key};")
    return [key]
  }
  declarations.push("bit[\{width}] \{key};")
  ReadOnlyArray::makei(width, i => "\{key}[\{i}]")
}

///|
fn[Q : @circuit.Qid] write_body(
  circuit : @circuit.Circuit[Q],
  qlabels : Map[Q, String],
  clabels : Map[@circuit.ClbitId, String],
  keys : Map[String, ReadOnlyArray[String]],
  names : Map[String, Unit],
  declarations : Array[String],
  stdgates : Bool,
  unused~ : Map[Q, String],
) -> Unit raise ExportError {
  let registers = Map::from_iter(circuit.cregs().iter())
  let lines = if keys.is_empty() { declarations } else { [] }
  // A key is available after a branch only if both paths have written it.
  let mut measured = @hashmap.empty()
  let mut counter = 0
  let mut loop_depth = 0
  fn fresh_name(prefix : String) -> String {
    while names.contains("\{prefix}\{counter}") ||
          keys.contains("\{prefix}\{counter}") {
      counter += 1
    }
    let name = "\{prefix}\{counter}"
    counter += 1
    name
  }
  fn switch_text(
    target : @circuit.IntExpr,
    index : Int32,
    indent : String,
  ) -> String raise ExportError {
    fn cast(
      width : Int32,
      signed : Bool,
      name : String,
    ) -> String raise ExportError {
      guard width > 0 && width <= (if signed { 32 } else { 31 }) else {
        raise UnsupportedInstruction(
          index~,
          message="invalid switch target width",
        )
      }
      let ty = if signed { "int" } else { "uint" }
      "\{ty}[\{width}](\{name})"
    }
    let (bits, signed) = match target {
      Constant(n) => return n.to_string()
      Measurement(key) => {
        let labels = measured_bits(key, keys, measured, index)
        // MQC records the most significant target first.
        (labels[:].to_owned().rev(), false)
      }
      Bits(inputs, signed~) => {
        let ids = inputs.map(bit => bit.0)
        for reg, register in registers {
          if register == ids {
            return cast(ids.length(), signed, reg)
          }
        }
        let labels = Array::makei(ids.length(), i => {
          guard clabels.get(ids[i]) is Some(label) else {
            raise UnsupportedInstruction(index~, message="unknown switch bit")
          }
          label
        })
        (labels, signed)
      }
    }
    if bits is [bit] {
      return cast(1, signed, bit)
    }
    let alias_name = fresh_name("bits")
    let text = cast(bits.length(), signed, alias_name)
    lines.push(indent + "let \{alias_name} = " + bits.join(" ++ ") + ";")
    text
  }
  fn start_condition(
    keyword : String,
    condition : &@circuit.Condition,
    index : Int32,
    indent : String,
  ) -> Unit raise ExportError {
    let predicate = condition_text(
      condition, clabels, registers, keys, measured, index,
    )
    lines.push(indent + keyword + " (" + predicate + ") {")
  }
  fn write(
    inst : @circuit.Instruction[Q],
    op : @circuit.Operation[Q],
    index : Int32,
    indent : String,
  ) -> Unit raise ExportError {
    match op {
      ControlFlow(Switch(block)) => {
        let target = switch_text(block.target(), index, indent)
        lines.push(indent + "switch (\{target}) {")
        let before = measured
        // A missing default leaves a path that makes no writes.
        let mut common = if block.default() is None {
          Some(before)
        } else {
          None
        }
        fn arm(
          label : String,
          body : Iter[@circuit.Instruction[Q]],
        ) -> Unit raise ExportError {
          measured = before
          lines.push(indent + "  " + label + " {")
          for child in body {
            write(child, child.operation(), index, indent + "    ")
          }
          lines.push(indent + "  }")
          common = Some(
            match common {
              None => measured
              Some(previous) =>
                previous.filter((bit, key) => measured.get(bit) == Some(key))
            },
          )
        }
        for (values, body) in block.cases() {
          arm("case " + values.iter().map(n => n.to_string()).join(", "), body)
        }
        if block.default() is Some(body) {
          arm("default", body)
        }
        measured = common.unwrap()
        lines.push(indent + "}")
      }
      ControlFlow(IfElse(branch)) => {
        start_condition("if", branch.condition(), index, indent)
        let before = measured
        for child in branch.on_true() {
          write(child, child.operation(), index, indent + "  ")
        }
        let after_true = measured
        measured = before
        if branch.on_false().next() is Some(_) {
          lines.push(indent + "} else {")
          for child in branch.on_false() {
            write(child, child.operation(), index, indent + "  ")
          }
        }
        measured = after_true.filter((bit, key) => {
          measured.get(bit) == Some(key)
        })
        lines.push(indent + "}")
      }
      ControlFlow(Box(block)) => {
        let label = match block.duration() {
          Some(d) => "box[\{d}]"
          None => "box"
        }
        lines.push(indent + label + " {")
        for child in block.body() {
          write(child, child.operation(), index, indent + "  ")
        }
        lines.push(indent + "}")
      }
      ControlFlow(Break | Continue) => {
        guard loop_depth > 0 else {
          raise UnsupportedInstruction(
            index~,
            message="loop jump outside a loop",
          )
        }
        lines.push(indent + op.name() + ";")
      }
      ControlFlow(ForLoop(block)) => {
        if block.count() == 0 {
          return
        }
        let name = fresh_name("i")
        lines.push(indent + "for int \{name} in [0:\{block.count() - 1}] {")
        loop_depth += 1
        // Select one expanded body in logarithmic time without moving
        // break or continue outside the loop they target.
        fn write_range(
          lo : Int32,
          hi : Int32,
          pad : String,
        ) -> Unit raise ExportError {
          if hi - lo == 1 {
            for child in block.iteration(lo) {
              write(child, child.operation(), index, pad)
            }
            return
          }
          let mid = lo + (hi - lo) / 2
          lines.push(pad + "if (\{name} < \{mid}) {")
          write_range(lo, mid, pad + "  ")
          lines.push(pad + "} else {")
          write_range(mid, hi, pad + "  ")
          lines.push(pad + "}")
        }
        write_range(
          0,
          if block.is_uniform() {
            1
          } else {
            block.count()
          },
          indent + "  ",
        )
        loop_depth -= 1
        lines.push(indent + "}")
      }
      ControlFlow(WhileLoop(block)) => {
        start_condition("while", block.condition(), index, indent)
        loop_depth += 1
        let before = measured
        for child in block.body() {
          write(child, child.operation(), index, indent + "  ")
        }
        loop_depth -= 1
        // The condition is read again after the body, which may replace a key.
        ignore(
          condition_text(
            block.condition(),
            clabels,
            registers,
            keys,
            measured,
            index,
          ),
        )
        measured = before.filter((bit, key) => measured.get(bit) == Some(key))
        lines.push(indent + "}")
      }
      ControlFlow(Guarded(condition, inner)) => {
        start_condition("if", condition, index, indent)
        write(inst, inner, index, indent + "  ")
        lines.push(indent + "}")
      }
      _ => {
        let wires = inst
          .qubits()
          .map(q => {
            if !unused.is_empty() {
              unused.remove(q)
            }
            qlabels[q]
          })
        let mut bits = inst.clbits().map(c => clabels[c])
        if op is Measure(m) && keys.get(m.key()) is Some(previous) {
          bits = measurement_targets(
            m.key(),
            wires.length(),
            bits,
            previous,
            names,
            declarations,
            index,
          )
          keys[m.key()] = bits
        }
        if !keys.is_empty() && op is Measure(m) {
          for bit in bits {
            measured = measured.insert(bit, m.key())
          }
        }
        let start = lines.length()
        write_instruction(op, wires, bits, index, lines, stdgates)
        if !indent.is_empty() {
          for i in start..<lines.length() {
            lines[i] = indent + lines[i]
          }
        }
      }
    }
  }
  for index, inst in circuit.instructions() {
    write(inst, inst.operation(), index, "")
  }
  // Rejects a physical qubit is assigned but never used by an instruction.
  if unused.values().next() is Some(label) {
    raise UnsupportedCircuit(
      message="physical qubit \{label} has no instruction",
    )
  }
  if !keys.is_empty() {
    declarations.push_iter(lines.iter())
  }
}

///|
fn[Q] write_instruction(
  op : @circuit.Operation[Q],
  wires : ReadOnlyArray[String],
  bits : ReadOnlyArray[String],
  index : Int32,
  lines : Array[String],
  stdgates : Bool,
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
    Delay(duration) => "delay[\{duration}]"
    Channel(channel) if is_reset(channel) => "reset"
    Gate(gate) => return write_gate(gate, wires, index, lines, stdgates)
    GlobalPhase(phase) =>
      return lines.push("gphase(" + angle_text(phase.angle()) + ");")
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
fn needs_stdgates(gate : @gate.Gate, conflict : Bool) -> Bool {
  match gate {
    Controlled(target~, ..) => needs_stdgates(target, conflict)
    Standard(RX(_) | RY(_) | RZ(_)) => !conflict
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
  stdgates : Bool,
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
    Standard(g) => {
      let targets = if n == 0 { wires } else { ReadOnlyArray::from_array(args) }
      write_standard(g, targets, index, emit, stdgates)
    }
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
  wires : ReadOnlyArray[String],
  index : Int32,
  emit : (String, String) -> Unit,
  stdgates : Bool,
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
      let angle = t.expression().assign(Map([])) catch {
          InvalidParameter(message) | NameConflict(message) =>
            raise UnsupportedInstruction(index~, message~)
        }
      let text = angle_text(angle)
      if stdgates {
        emit(gate.name() + "(" + text + ")", args)
      } else {
        // Use the built-in U and apply its phase correction under the same controls.
        let call = match gate {
          RX(_) => "U(" + text + ", -pi/2, pi/2)"
          RY(_) => "U(" + text + ", 0, 0)"
          _ => "U(0, 0, " + text + ")"
        }
        emit(call, args)
        emit("gphase(-(" + text + ") / 2.0)", "")
      }
    }
    U(t, p, l) => write_u(t, p, l, 0, args, index, emit)
    CU(t, p, l, g) => emit(rotation_call("cu", [t, p, l, g], index), args)
    _ => {
      let steps = @circuit.decompose_standard(gate, wires) catch { _ => None }
      guard steps is Some(body) else {
        raise UnsupportedInstruction(
          index~,
          message="cannot export '\{gate.name()}'",
        )
      }
      for step in body {
        guard step.operation() is Gate(Standard(child)) else {
          raise UnsupportedInstruction(
            index~,
            message="expected a standard gate",
          )
        }
        write_standard(child, step.qubits(), index, emit, stdgates)
      }
    }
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
fn angle_text(expr : @circuit.ParamExpr) -> String raise ExportError {
  let out = StringBuilder()
  fn write(e : @circuit.ParamExpr) -> Unit raise ExportError {
    match e {
      Constant(value) => out.write_string(angle_literal(value))
      Symbol(parameter) => out.write_string(parameter.name())
      Binary(op, left, right) => {
        out.write_char('(')
        write(left)
        out.write_string(
          match op {
            Plus => " + "
            Minus => " - "
            Times => " * "
            Divide => {
              if right is Constant(0.0) {
                raise UnsupportedCircuit(message="division by zero")
              }
              " / "
            }
          },
        )
        write(right)
        out.write_char(')')
      }
    }
  }
  write(expr)
  out.to_string()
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
