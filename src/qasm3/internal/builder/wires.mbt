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
pub(all) enum Selection {
  // q
  Whole(Register)
  // q[2]
  Single(Register, Int32)
  // q[{2,0}]
  View(ReadOnlyArray[(Register, Int32)])
}

///|
pub fn Selection::kind(self : Selection) -> WireKind {
  let (r, _) = self.at(0)
  r.kind
}

///|
pub fn Selection::width(self : Selection) -> Int32 {
  match self {
    Whole(r) => r.size
    Single(_, _) => 1
    View(items) => items.length()
  }
}

///|
pub fn Selection::at(self : Selection, lane : Int32) -> (Register, Int32) {
  match self {
    Whole(r) => (r, lane)
    Single(r, i) => (r, i)
    View(items) => items[lane]
  }
}

///|
pub fn Selection::wire(self : Selection, lane : Int32) -> Int32 {
  let (r, i) = self.at(lane)
  r.base + i
}

///|
pub fn Selection::key(self : Selection, lane : Int32) -> String {
  let (r, i) = self.at(lane)
  if r.scalar {
    r.name
  } else {
    "\{r.name}[\{i}]"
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
    if !(operand is Single(_, _)) {
      let n = operand.width()
      guard width.unwrap_or(n) == n else {
        raise Invalid(span, "register operands must have equal widths")
      }
      width = Some(n)
    }
  }
  width.unwrap_or(1)
}
