///|
#derive(Eq)
pub(all) enum WireKind {
  Quantum
  Classical
}

///|
pub(all) struct Register {
  kind : WireKind
  name : String
  base : Int32
  size : Int32
  scalar : Bool
}

///|
/// A register operand is either the entire register or one selected wire.
pub(all) struct Selection {
  register : Register
  /// A scalar or indexed operand has a fixed index across broadcast lanes.
  index : Int32?
}

///|
pub fn Selection::width(self : Selection) -> Int32 {
  if self.index is Some(_) {
    1
  } else {
    self.register.size
  }
}

///|
/// Resolves a broadcast lane to a wire ID.
pub fn Selection::wire(self : Selection, lane : Int32) -> Int32 {
  self.register.base + self.index.unwrap_or(lane)
}

///|
/// Builds a measurement key such as `flag` or `c[0]`.
pub fn Selection::key(self : Selection, lane : Int32) -> String {
  let name = self.register.name
  if self.register.scalar {
    name
  } else {
    "\{name}[\{self.index.unwrap_or(lane)}]"
  }
}

///|
pub fn qubit_id(index : Int32) -> @circuit.Qubit {
  @circuit.QubitId(index.reinterpret_as_uint())
}

///|
pub fn clbit_id(index : Int32) -> @circuit.Clbit {
  @circuit.ClbitId(index.reinterpret_as_uint())
}

///|
pub let reset_qubit : @qinfo.Channel = try! @qinfo.Channel::reset(2U)

///|
pub fn broadcast_width(
  operands : Array[Selection],
  span : SourceRange,
) -> Int32 raise BuildError {
  let mut width = None
  for operand in operands {
    if operand.index is None {
      let n = operand.width()
      guard width.unwrap_or(n) == n else {
        raise Invalid(span, "register operands must have equal widths")
      }
      width = Some(n)
    }
  }
  width.unwrap_or(1)
}
