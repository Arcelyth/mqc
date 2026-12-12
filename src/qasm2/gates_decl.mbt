///|
/// Track the declarations and standard header needed by the exported program.
priv struct GateDecls {
  reserved : Map[String, Unit]
  entries : Map[String, GateDecl]
  mut needs_qelib : Bool
}

///|
priv struct GateDecl {
  keyword : String
  base : String
  tail : String
  native : @gate.Gate?
}

///|
fn GateDecls::lines(self : GateDecls) -> Iter[String] {
  self.entries
  .iter()
  .map(pair => {
    let (name, entry) = pair
    entry.keyword + " " + name + entry.tail
  })
}

///|
fn GateDecls::add(
  self : GateDecls,
  keyword : String,
  base : String,
  tail : String,
  native? : @gate.Gate,
) -> String {
  let name = export_name(base, "gate_", candidate => {
    guard self.entries.get(candidate) is Some(entry) else {
      return self.reserved.contains(candidate)
    }
    if entry.base != base || entry.keyword != keyword || entry.tail != tail {
      return true
    }
    match (entry.native, native) {
      (None, None) => false
      (Some(a), Some(b)) => !physical_equal(a, b)
      _ => true
    }
  })
  if !self.entries.contains(name) {
    self.entries[name] = { keyword, base, tail, native, }
  }
  name
}

///|
fn formal_names(prefix : String, count : Int32) -> String {
  Int32::until(0, count).map(i => prefix + i.to_string()).join(",")
}

///|
fn GateDecls::opaque_gate(
  self : GateDecls,
  name : String,
  parameters : Int32,
  wires : Int32,
  native? : @gate.Gate,
) -> String {
  let params = if parameters == 0 {
    ""
  } else {
    "(" + formal_names("p", parameters) + ")"
  }
  self.add(
    "opaque",
    name,
    params + " " + formal_names("q", wires) + ";",
    native?,
  )
}

///|
fn GateDecls::gate_body(
  self : GateDecls,
  formals : String,
  body : String,
) -> String {
  self.add("gate", "mqc_gate", " " + formals + " { " + body + " }")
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
    return self.opaque_gate(gate.name(), 0, gate.arity(), native=gate)
  }
  let (base, angles, definition) = standard_spelling(g, index)
  // These spellings use only OpenQASM's built-in U and CX operations.
  if !(g is (U(_, _, _) | R(_, _) | CX | Swap | DCX | DCXdg)) {
    self.needs_qelib = true
  }
  let name = match definition {
    Some(tail) => self.add("gate", base, tail)
    None => base
  }
  parameterized_call(name, angles[:], index)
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
