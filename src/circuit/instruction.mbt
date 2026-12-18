///|
/// A circuit instruction pairs an operation with its ordered operands.
/// Quantum operands are logical wires or circuit-local wire indices.
struct Instruction[Q] {
  operation : Operation[Q]
  qubits : ReadOnlyArray[Q]
  clbits : ReadOnlyArray[ClbitId]
}

///|
/// Bind a quantum operation to its operands. Circuit block methods bind
/// control flow and register all of the wires used by its body.
pub fn[Q : Qid] Instruction::new(
  operation : Operation[Q],
  qubits : Array[Q],
  clbits~ : Array[ClbitId] = [],
) -> Instruction[Q] raise CircuitError {
  let shape = match operation {
    Barrier => {
      guard !qubits.is_empty() && clbits.is_empty() else {
        raise InvalidState("barrier needs quantum operands")
      }
      None
    }
    Delay(duration) => {
      guard !qubits.is_empty() && clbits.is_empty() else {
        raise InvalidState("delay needs quantum operands only")
      }
      duration.validate()
      None
    }
    Gate(gate) => Some(gate.shape())
    Opaque(_, _) => {
      guard !qubits.is_empty() && clbits.is_empty() else {
        raise InvalidGate("an opaque gate needs quantum operands only")
      }
      None
    }
    Channel(channel) => Some(channel.shape())
    Measure(measurement) => Some(measurement.shape)
    GlobalPhase(_) => Some(try! @maths.Shape::new([]))
    ControlFlow(Break | Continue) => {
      guard qubits.is_empty() && clbits.is_empty() else {
        raise InvalidState("loop jumps have no operands")
      }
      None
    }
    ControlFlow(_) =>
      raise InvalidState("add control flow with a circuit block method")
  }
  if shape is Some(s) && s.length() != qubits.length() {
    raise TargetCount(s.length(), qubits.length())
  }
  let seen = Map([])
  for i, q in qubits {
    if seen.contains(q) {
      raise DuplicateQid(i)
    }
    seen[q] = ()
    let dimension = q.dim()
    if shape is Some(s) && dimension != s[i] {
      raise DimensionMismatch(i, s[i], dimension)
    }
    if dimension < 2U {
      raise InvalidDimension(dimension)
    }
  }
  {
    operation,
    qubits: ReadOnlyArray::from_array(qubits[:]),
    clbits: ReadOnlyArray::from_array(clbits[:]),
  }
}

///|
pub fn[Q] Instruction::operation(self : Instruction[Q]) -> Operation[Q] {
  self.operation
}

///|
pub fn[Q] Instruction::qubits(self : Instruction[Q]) -> ReadOnlyArray[Q] {
  self.qubits
}

///|
pub fn[Q] Instruction::clbits(self : Instruction[Q]) -> ReadOnlyArray[ClbitId] {
  self.clbits
}

///|
/// Return a copy of the quantum operands in operation order.
pub fn[Q] Instruction::targets(self : Instruction[Q]) -> Array[Q] {
  self.qubits[:].to_owned()
}

///|
/// Return the gate of a direct unitary instruction, including a bound phase.
pub fn[Q] Instruction::gate(self : Instruction[Q]) -> @gate.Gate? {
  self.operation.gate()
}

///|
/// Expand a standard gate by one level on its original targets.
/// Identity returns an empty sequence. Terminal gates (RX, RY, RZ, U, CX)
/// and instructions without a rule return None.
pub fn[Q] Instruction::decompose(
  self : Instruction[Q],
) -> Array[Instruction[Q]]? raise CircuitError {
  guard self.operation is Gate(Standard(gate)) else { return None }
  guard self.clbits.is_empty() else {
    raise InvalidGate("cannot decompose a gate with classical operands")
  }
  decompose_standard(gate, self.qubits)
}

///|
/// A replacement sequence must share one guard evaluation, even when
/// an identity leaves the branch empty.
fn[Q] Instruction::decompose_guarded(
  self : Instruction[Q],
  reps : Int32,
) -> Instruction[Q] raise CircuitError {
  let mut operation = self.operation
  let guards = []
  while operation is ControlFlow(Guarded(condition, child)) {
    guards.push(condition)
    operation = child
  }
  let inner = { ..self, operation, }
  guard inner.decompose() is Some(steps) else { return self }
  let on_true = if reps == 1 { steps } else { decompose_body(steps, reps - 1) }
  let condition : &Condition = if guards is [single] {
    single
  } else {
    ChainedCondition(guards)
  }
  let branch = IfElse::{
    condition,
    on_true,
    on_false: [],
    names: inner.parameters(),
    width: 0,
  }
  { ..self, operation: ControlFlow(IfElse(branch)), }
}

///|
/// Execute this instruction only when the condition holds. Chained guards
/// evaluate in the order they were attached.
pub fn[Q] Instruction::when(
  self : Instruction[Q],
  condition : &Condition,
) -> Instruction[Q] raise CircuitError {
  match self.operation {
    Measure(_) =>
      raise InvalidCondition("measurements must execute on every shot")
    ControlFlow(
      Break
      | Continue
      | IfElse(_)
      | Switch(_)
      | ForLoop(_)
      | WhileLoop(_)
      | Box(_),
    ) =>
      raise InvalidCondition(
        "use a conditional branch around a control-flow block",
      )
    _ => { ..self, operation: ControlFlow(Guarded(condition, self.operation)), }
  }
}

///|
pub impl[Q : Debug] Debug for Instruction[Q] with fn to_repr(self) {
  Debug::to_repr((self.operation.name(), self.qubits))
}

///|
fn[Q, R] Instruction::map_wires(
  self : Instruction[Q],
  map : (Q) -> R,
) -> Instruction[R] {
  {
    operation: self.operation.map_wires(map),
    qubits: self.qubits.map(map),
    clbits: self.clbits,
  }
}

///|
fn[Q, R] map_instructions(
  body : Array[Instruction[Q]],
  map : (Q) -> R,
) -> Array[Instruction[R]] {
  body.map(instruction => instruction.map_wires(map))
}

///|
pub fn[Q] Instruction::parameters(self : Instruction[Q]) -> Array[String] {
  self.operation.parameters()
}

///|
fn[Q] Instruction::parameter_symbols(self : Instruction[Q]) -> Array[Parameter] {
  self.operation.parameter_symbols()
}

///|
fn[Q] Instruction::assign_parameters(
  self : Instruction[Q],
  bindings : Map[Parameter, ParamExpr],
) -> Instruction[Q] raise {
  { ..self, operation: self.operation.assign_parameters(bindings), }
}

///|
fn[Q] assign_instructions(
  body : Array[Instruction[Q]],
  bindings : Map[Parameter, ParamExpr],
) -> Array[Instruction[Q]] raise {
  body.map(instruction => {
    if instruction
      .parameter_symbols()
      .iter()
      .any(param => bindings.contains(param)) {
      instruction.assign_parameters(bindings)
    } else {
      instruction
    }
  })
}

///|
fn[Q] instruction_parameter_names(
  instructions : Iter[Instruction[Q]],
) -> Array[String] {
  let mut names = @hashset.empty()
  for instruction in instructions {
    for name in instruction.parameters() {
      names = names.insert(name)
    }
  }
  let ordered = names.iter().collect()
  ordered.sort_by(String::lexical_compare)
  ordered
}

///|
/// Number of columns this instruction occupies in a shot.
/// A branch reserves space for the wider arm.
pub fn[Q] Instruction::record_width(self : Instruction[Q]) -> Int32 {
  match self.operation {
    ControlFlow(Box(block)) => block.width
    ControlFlow(WhileLoop(block)) => block.width
    ControlFlow(ForLoop(block)) => block.width
    ControlFlow(IfElse(branch)) => branch.width
    ControlFlow(Switch(block)) => block.width
    Measure(_) => self.qubits.length()
    Barrier
    | Delay(_)
    | Opaque(_, _)
    | Gate(_)
    | Channel(_)
    | GlobalPhase(_)
    | ControlFlow(Break | Continue | Guarded(_, _)) => 0
  }
}

///|
fn[Q : Qid] Instruction::draw_column(
  self : Instruction[Q],
  rows : Array[StringBuilder],
  wires : Registry[Q],
) -> Unit {
  let (label, measurement) = match self.operation {
    Measure(measurement) => ("M(\{measurement.key.escape()})", true)
    Delay(duration) => ("delay[\{duration}]", false)
    _ => (self.operation.name(), false)
  }
  let symbols : Map[Int32, String] = Map([])
  let mut width = label.length()
  for index, wire in self.qubits {
    let symbol = if index == 0 {
      label
    } else if measurement {
      "M"
    } else {
      "#\{index + 1}"
    }
    symbols[wires.index(wire)] = symbol
    width = width.max(symbol.length())
  }
  for wire, row in rows {
    row.write_string(symbols.get_or_default(wire, "").pad_end(width + 3, '─'))
  }
}

///|
/// Return whether the instruction can break or continue its enclosing loop.
/// A jump inside another loop belongs to that inner loop.
pub fn[Q] Instruction::jumps(self : Instruction[Q]) -> Bool {
  match self.operation {
    ControlFlow(Break | Continue) => true
    ControlFlow(Box(block)) => block.body().any(i => i.jumps())
    ControlFlow(Switch(block)) => block.instructions().any(i => i.jumps())
    ControlFlow(IfElse(branch)) =>
      branch.on_true().concat(branch.on_false()).any(i => i.jumps())
    _ => false
  }
}

///|
/// Expand counted loops unless a jump needs the enclosing loop.
/// Ideal simulation can also visit the contents of timing boxes directly.
pub fn expand_counted_loops(
  body : Iter[Instruction[Int32]],
  expand_boxes~ : Bool = false,
) -> Iter[Instruction[Int32]] {
  body.flat_map(instruction => {
    match instruction.operation {
      ControlFlow(Box(block)) if expand_boxes =>
        expand_counted_loops(block.body(), expand_boxes~)
      ControlFlow(ForLoop(block)) if !block.body().any(i => i.jumps()) =>
        Int32::until(0, block.count).flat_map(i => {
          expand_counted_loops(block.iteration(i), expand_boxes~)
        })
      _ => Iter::singleton(instruction)
    }
  })
}

///|
pub extend Instruction with Debug::{to_repr}
