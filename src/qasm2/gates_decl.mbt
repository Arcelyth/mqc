///|
/// Track the declarations and standard header needed by the exported program.
priv struct GateDecls {
  registers : Map[String, Unit]
  entries : Map[String, GateDecl]
  mut needs_qelib : Bool
}

///|
priv enum GateDecl {
  Generated(String)
  Opaque(Int32, Int32, @gate.Gate?)
}

///|
/// Reserve every user declaration before generating any names.
fn[Q] GateDecls::new(
  circuit : @circuit.Circuit[Q],
) -> GateDecls raise ExportError {
  let decls : GateDecls = {
    registers: Map([]),
    entries: Map([]),
    needs_qelib: false,
  }
  let quantum = circuit.qregs().iter().map(entry => entry.0)
  let classical = circuit.cregs().iter().map(entry => entry.0)
  for name in quantum.concat(classical) {
    validate_identifier(name)
    guard !decls.registers.contains(name) else {
      raise UnsupportedCircuit(message="duplicate register name '\{name}'")
    }
    decls.registers[name] = ()
  }
  for instruction in circuit.instructions() {
    decls.collect(instruction.operation(), instruction.qubits().length())
  }
  decls
}

///|
fn validate_identifier(name : String) -> Unit raise ExportError {
  let valid = try {
    let token = Lexer::new(name).next()
    token.kind == Identifier &&
    token.span.start == 0 &&
    token.span.end == name.length()
  } catch {
    _ => false
  }
  guard valid else {
    raise UnsupportedCircuit(message="invalid OpenQASM 2 identifier '\{name}'")
  }
}

///|
fn[Q] GateDecls::collect(
  self : GateDecls,
  op : @circuit.Operation[Q],
  width : Int32,
) -> Unit raise ExportError {
  match op {
    Opaque(name, args) => self.opaque_gate(name, args.length(), width)
    Gate(gate) if !(gate is Standard(_)) =>
      self.opaque_gate(gate.name(), 0, width, native=gate)
    ControlFlow(Guarded(_, inner)) => self.collect(inner, width)
    ControlFlow(IfElse(branch)) =>
      for inner in branch.on_true() {
        self.collect(inner.operation(), inner.qubits().length())
      }
    _ => ()
  }
}

///|
fn GateDecls::lines(self : GateDecls) -> Iter[String] {
  self.entries
  .iter()
  .map(pair => {
    let (name, entry) = pair
    match entry {
      Generated(body) => "gate " + name + body
      Opaque(parameters, wires, _) => {
        let params = formal_parameters(parameters)
        "opaque " + name + params + " " + formal_names("q", wires) + ";"
      }
    }
  })
}

///|
fn GateDecls::generated_name(
  self : GateDecls,
  base : String,
  body? : String,
) -> String {
  for i = 0; ; i = i + 1 {
    let name = if i == 0 { base } else { base + (i - 1).to_string() }
    if self.registers.contains(name) {
      continue
    }
    if self.entries.get(name) is Some(entry) {
      if entry is Generated(tail) && body == Some(tail) {
        return name
      }
      continue
    }
    match body {
      Some(tail) => self.entries[name] = Generated(tail)
      None => self.registers[name] = ()
    }
    return name
  }
}

///|
fn formal_names(prefix : String, count : Int32, start~ : Int32 = 0) -> String {
  Int32::until(start, start + count).map(i => prefix + i.to_string()).join(",")
}

///|
fn formal_parameters(count : Int32, start~ : Int32 = 0) -> String {
  guard count > 0 else { return "" }
  "(" + formal_names("p", count, start~) + ")"
}

///|
fn GateDecls::opaque_gate(
  self : GateDecls,
  name : String,
  parameters : Int32,
  wires : Int32,
  native? : @gate.Gate,
) -> Unit raise ExportError {
  guard !self.registers.contains(name) else {
    raise UnsupportedCircuit(
      message="'\{name}' names both a register and a gate",
    )
  }
  if self.entries.get(name) is Some(entry) {
    let same_gate = match (entry, native) {
      (Opaque(p, w, None), None) => p == parameters && w == wires
      (Opaque(_, _, Some(a)), Some(b)) => physical_equal(a, b)
      _ => false
    }
    guard same_gate else {
      raise UnsupportedCircuit(
        message="conflicting gate declarations for '\{name}'",
      )
    }
    return
  }
  validate_identifier(name)
  self.entries[name] = Opaque(parameters, wires, native)
}

///|
fn GateDecls::gate_body(
  self : GateDecls,
  formals : String,
  body : String,
) -> String {
  self.generated_name("mqc_gate", body=" " + formals + " { " + body + " }")
}

///|
fn GateDecls::gate_call(
  self : GateDecls,
  gate : @gate.Gate,
  index : Int32,
) -> String raise ExportError {
  guard gate is Standard(g) else {
    guard gate.arity() > 0 else {
      raise UnsupportedInstruction(
        index~,
        message="OpenQASM 2 gates need at least one qubit",
      )
    }
    return gate.name()
  }
  let (name, angles) = self.standard_call(g, index)
  parameterized_call(name, angles[:], index)
}

///|
/// Keep a multi-step replacement in one gate call under an if statement.
/// Pass angles as arguments so calls with different values share a declaration.
fn GateDecls::standard_call(
  self : GateDecls,
  gate : @gate.StandardGate,
  index : Int32,
) -> (String, Array[Double]) raise ExportError {
  if standard_spelling(gate, index) is Some(call) {
    if !(gate is (U(_, _, _) | CX)) {
      self.needs_qelib = true
    }
    return call
  }
  let wires = ReadOnlyArray::makei(gate.shape().length(), i => "q\{i}")
  let steps = @circuit.decompose_standard(gate, wires) catch { _ => None }
  guard steps is Some(body) else {
    raise UnsupportedInstruction(
      index~,
      message="cannot export '\{gate.name()}'",
    )
  }
  let angles = []
  let lines = []
  for step in body {
    guard step.operation() is Gate(Standard(child)) else {
      raise UnsupportedInstruction(index~, message="expected a standard gate")
    }
    let targets = step.qubits()
    if body.length() == 1 && targets == wires {
      return self.standard_call(child, index)
    }
    let (name, values) = self.standard_call(child, index)
    let params = formal_parameters(values.length(), start=angles.length())
    angles.append(values)
    lines.push(name + params + " " + targets.iter().join(",") + ";")
  }
  let params = formal_parameters(angles.length())
  let tail = params +
    " " +
    wires.iter().join(",") +
    " { " +
    lines.join(" ") +
    " }"
  (self.generated_name("mqc_" + gate.name(), body=tail), angles)
}

///|
fn parameterized_call(
  name : String,
  angles : ArrayView[Double],
  index : Int32,
) -> String raise ExportError {
  if angles.is_empty() {
    return name
  }
  let values = angles.map(angle => {
    guard angle.is_finite() else {
      raise UnsupportedInstruction(index~, message="gate angle must be finite")
    }
    angle_literal(angle)
  })
  name + "(" + values.join(",") + ")"
}
