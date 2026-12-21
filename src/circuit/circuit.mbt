///|
/// A quantum circuit and its ordered instruction sequence.
struct Circuit[Q] {
  mut qregs : RegisterData[Q]
  mut cregs : RegisterData[ClbitId]
  /// Logical wire identifiers in basis order.
  mut qubits : Registry[Q]
  mut physical : PhysicalQubits[Q]
  /// Classical identifiers in registration order.
  mut clbits : Registry[Clbit]
  /// Instruction sequence in execution order.
  ops : Array[Instruction[Q]]
  /// Symbols used by instructions and the global phase.
  mut param : @parameter.ParameterTable
  mut global_phase : ParamExpr
}

///|
/// Create an empty circuit over an ordered list of distinct logical IDs.
pub fn[Q : Qid] Circuit::new(
  qids : Array[Q],
  clbits~ : Array[Clbit] = [],
  qregs~ : RegisterData[Q] = RegisterData::new(),
  cregs~ : RegisterData[ClbitId] = RegisterData::new(),
) -> Circuit[Q] raise CircuitError {
  let qubits = Registry::new(qids)
  let classical = Registry::new(clbits)
  qubits.check_registers(qregs)
  classical.check_registers(cregs)
  {
    qregs,
    cregs,
    qubits,
    physical: PhysicalQubits::empty(),
    clbits: classical,
    ops: [],
    param: @parameter.ParameterTable::empty(),
    global_phase: ParamExpr::constant(0.0),
  }
}

///|
/// Build a circuit from instructions in execution order.
pub fn[Q : Qid] Circuit::from_op(
  instructions : Array[Instruction[Q]],
) -> Circuit[Q] raise CircuitError {
  let circuit = Circuit::new([])
  circuit.extend_ops(instructions)
  circuit
}

///|
pub fn[Q] Circuit::copy(self : Circuit[Q]) -> Circuit[Q] {
  { ..self, ops: self.ops.copy(), }
}

///|
/// Append an instruction.
pub fn[Q : Qid] Circuit::append(
  self : Circuit[Q],
  instruction : Instruction[Q],
) -> Unit raise CircuitError {
  self.extend_ops([instruction])
}

///|
/// Append instructions in the supplied order.
pub fn[Q : Qid] Circuit::extend_ops(
  self : Circuit[Q],
  instructions : Array[Instruction[Q]],
) -> Unit raise CircuitError {
  let qubits = self.qubits.with_targets(
    instructions.iter().map(instruction => instruction.qubits[:]),
  )
  let mut param = self.param
  let offset = self.ops.length()
  for position, instruction in instructions {
    param = param.track(instruction.parameter_symbols(), offset + position) catch {
      error => raise CircuitError::Parameter(error)
    }
  }
  self.qubits = qubits
  self.param = param
  self.clbits = self.clbits.with_ids(
    instructions.iter().flat_map(i => i.clbits.iter()),
  )
  for instruction in instructions {
    self.ops.push(instruction)
  }
}

///|
pub fn[Q] Circuit::qids(self : Circuit[Q]) -> Array[Q] {
  self.qubits.items.copy()
}

///|
/// Return the physical address assigned to this wire, if any.
pub fn[Q : Qid] Circuit::physical_qubit(
  self : Circuit[Q],
  qubit : Q,
) -> UInt32? {
  self.physical.addresses.get(qubit)
}

///|
/// Assign a hardware address to an existing qubit.
pub fn[Q : Qid] Circuit::set_physical_qubit(
  self : Circuit[Q],
  qubit : Q,
  address : UInt32,
) -> Unit raise CircuitError {
  guard self.qubits.get(qubit) is Some(i) else {
    raise InvalidState("unknown qubit")
  }
  guard self.qubits.dim_at(i) == 2U && qubit.dim() == 2U else {
    raise InvalidState("physical qubits must have dimension two")
  }
  self.physical = self.physical.assign(qubit, address)
}

///|
pub fn[Q] Circuit::clbits(self : Circuit[Q]) -> Array[Clbit] {
  self.clbits.items.copy()
}

///|
/// Quantum registers in declaration order, including idle registers.
pub fn[Q] Circuit::qregs(self : Circuit[Q]) -> RegisterData[Q] {
  self.qregs
}

///|
/// Classical registers in declaration order, including idle registers.
pub fn[Q] Circuit::cregs(self : Circuit[Q]) -> RegisterData[ClbitId] {
  self.cregs
}

///|
/// Register a new classical bit at the end of the classical registry.
pub fn[Q] Circuit::add_clbit(
  self : Circuit[Q],
  bit : Clbit,
) -> Unit raise CircuitError {
  self.clbits = self.clbits.add(bit)
}

///|
/// Look up a classical bit's index in the classical registry.
pub fn[Q] Circuit::clbit_index(self : Circuit[Q], bit : Clbit) -> Int32? {
  self.clbits.get(bit)
}

///|
/// Return wire dimensions in basis order.
pub fn[Q : Qid] Circuit::dim(self : Circuit[Q]) -> Array[UInt32] {
  self.qubits.dims()
}

///|
/// Iterate over top-level quantum operations. Use instructions() to visit
/// control flow as well.
pub fn[Q] Circuit::operations(self : Circuit[Q]) -> Iter[Instruction[Q]] {
  self
  .instructions()
  .filter(instruction => {
    match instruction.operation {
      ControlFlow(
        Break
        | Continue
        | IfElse(_)
        | Switch(_)
        | ForLoop(_)
        | WhileLoop(_)
        | Box(_),
      ) => false
      _ => true
    }
  })
}

///|
/// Iterate over the full sequence.
pub fn[Q] Circuit::instructions(self : Circuit[Q]) -> Iter[Instruction[Q]] {
  let ops = self.ops
  Int32::until(0, ops.length()).map(index => ops[index])
}

///|
/// Count top-level instructions.
pub fn[Q] Circuit::length(self : Circuit[Q]) -> Int32 {
  self.ops.length()
}

///|
/// Find a logical ID's position. Return `None` if absent.
pub fn[Q : Qid] Circuit::index_of(self : Circuit[Q], qid : Q) -> Int32? {
  self.qubits.get(qid)
}

///|
/// Snapshot instructions with quantum operands resolved to wire positions.
/// A nonzero or symbolic global phase precedes the circuit's instructions.
pub fn[Q : Qid] Circuit::indexed_instructions(
  self : Circuit[Q],
) -> Array[Instruction[Int32]] {
  let qubits = self.qubits
  self
  .execution_instructions()
  .map(instruction => instruction.map_wires(q => qubits.index(q)))
  .collect()
}

///|
fn[Q : Qid] Circuit::include_registers(
  self : Circuit[Q],
  other : Circuit[Q],
) -> Unit {
  self.qregs = self.qregs.merge(other.qregs)
  self.cregs = self.cregs.merge(other.cregs)
}

///|
/// Expand standard gates by one level per repetition.
pub fn[Q] Circuit::decompose(
  self : Circuit[Q],
  reps~ : Int32 = 1,
) -> Circuit[Q] raise CircuitError {
  guard reps >= 0 else { raise InvalidState("reps must be nonnegative") }
  if reps == 0 {
    return self.copy()
  }
  let ops = decompose_body(self.ops, reps)
  // The wires and phase stay fixed, but parameter positions can move.
  if self.parameters().is_empty() {
    return { ..self, ops, }
  }
  let param = try {
    let mut table = @parameter.ParameterTable::empty().track_phase(
      self.global_phase.parameters(),
    )
    for i, op in ops {
      table = table.track(op.parameter_symbols(), i)
    }
    table
  } catch {
    error => raise CircuitError::Parameter(error)
  }
  { ..self, ops, param, }
}

///|
/// Return a new circuit executing self followed by other.
/// Append new quantum and classical wires in order. Add the global phases.
pub fn[Q : Qid] Circuit::concat(
  self : Circuit[Q],
  other : Circuit[Q],
) -> Circuit[Q] raise CircuitError {
  let qubits = self.qubits.merge(other.qubits)
  let (param, global_phase) = try {
    let param = self.param.concat(other.param, self.length())
    let phase = if self.global_phase.constant_value() == Some(0.0) {
      other.global_phase
    } else if other.global_phase.constant_value() == Some(0.0) {
      self.global_phase
    } else {
      (self.global_phase + other.global_phase).assign(Map([]))
    }
    (param, phase)
  } catch {
    error => raise CircuitError::Parameter(error)
  }
  {
    qubits,
    physical: self.physical.merge(other.physical),
    clbits: self.clbits.union(other.clbits),
    qregs: self.qregs.merge(other.qregs),
    cregs: self.cregs.merge(other.cregs),
    ops: self.ops + other.ops,
    param,
    global_phase,
  }
}

///|
/// Map each logical wire once, preserving wire and target order.
pub fn[Q : Qid, R : Qid] Circuit::remap(
  self : Circuit[Q],
  map : (Q) -> R,
) -> Circuit[R] raise CircuitError {
  let registry = self.qubits
  let ops = self.instructions()
  let wires = registry.items.map(map)
  for i, qid in wires {
    let dim = qid.dim()
    let expected = registry.dim_at(i)
    if dim != expected {
      raise DimensionMismatch(i, expected, dim)
    }
  }
  {
    qubits: Registry::new(wires),
    physical: {
      addresses: @hashmap.HashMap::from_iter(
        self.physical.addresses
        .iter()
        .map(pair => (wires[registry.index(pair.0)], pair.1)),
      ),
      used: self.physical.used,
    },
    qregs: self.qregs.map_wires(q => wires[registry.index(q)]),
    cregs: self.cregs,
    clbits: self.clbits,
    ops: ops
    .map(instruction => instruction.map_wires(q => wires[registry.index(q)]))
    .collect(),
    param: self.param,
    global_phase: self.global_phase,
  }
}

///|
/// Reverse the instruction order and apply each supported adjoint.
pub fn[Q : Qid] Circuit::adjoint(
  self : Circuit[Q],
) -> Circuit[Q] raise CircuitError {
  let result = adjoint_body(self.qubits.items, self.ops)
  result.qregs = self.qregs
  result.cregs = self.cregs
  result.clbits = self.clbits
  result.physical = self.physical
  result.set_global_phase(-self.global_phase) catch {
    error => raise CircuitError::Parameter(error)
  }
  result
}

///|
/// Count the measurement columns reserved by a loop.
fn[Q] Circuit::loop_width(
  self : Circuit[Q],
  count : Int32,
) -> Int32 raise CircuitError {
  guard count > 0 else { return 0 }
  let width = self.record_width()
  if width > 2147483647 / count {
    raise SizeLimit(2147483647)
  }
  width * count
}

///|
/// Return a circuit with the model's noise inserted after each unitary gate.
/// The model visits each original gate once, including gates inside branches
/// and loop bodies. A guarded gate and its noise share one branch decision.
pub fn[Q : Qid] Circuit::with_noise(
  self : Circuit[Q],
  model : &NoiseModel,
) -> Circuit[Q] raise CircuitError {
  let result = self.noisy_body(self.instructions(), self.qubits.items, model)
  result.qregs = self.qregs
  result.cregs = self.cregs
  result.clbits = self.clbits
  result.physical = self.physical
  result.set_global_phase(self.global_phase) catch {
    error => raise CircuitError::Parameter(error)
  }
  result
}

///|
fn[Q : Qid] Circuit::noisy_body(
  self : Circuit[Q],
  body : Iter[Instruction[Q]],
  wires : Array[Q],
  model : &NoiseModel,
) -> Circuit[Q] raise CircuitError {
  let result = Circuit::new(wires)
  for instruction in body {
    match instruction.operation {
      ControlFlow(Box(block)) =>
        result.box(
          self.noisy_body(block.body(), instruction.targets(), model),
          duration?=block.duration,
        )
      ControlFlow(Switch(block)) => {
        let cases = block.cases.map(pair => {
          (pair.0[:].to_owned(), self.noisy_body(pair.1.iter(), [], model))
        })
        let default = block
          .default()
          .map(body => self.noisy_body(body, [], model))
        result.switch(block.target, cases, default?)
      }
      ControlFlow(IfElse(branch)) =>
        result.if_else(
          branch.condition,
          self.noisy_body(branch.on_true.iter(), [], model),
          self.noisy_body(branch.on_false.iter(), [], model),
        )
      ControlFlow(ForLoop(block)) =>
        if block.is_uniform() {
          result.for_loop(block.count, self.noisy_body(block.body(), [], model))
        } else {
          result.for_each(
            block.bodies.map(body => self.noisy_body(body.iter(), [], model)),
          )
        }
      ControlFlow(WhileLoop(block)) =>
        result.while_loop(
          block.condition,
          self.noisy_body(block.body.iter(), [], model),
          max_iterations=block.max_iterations,
        )
      _ => self.append_noisy_gate(result, instruction, model)
    }
  }
  result
}

///|
fn[Q : Qid] Circuit::append_noisy_gate(
  self : Circuit[Q],
  result : Circuit[Q],
  op : Instruction[Q],
  model : &NoiseModel,
) -> Unit raise CircuitError {
  let mut inner = op.operation
  let guards = []
  while inner is ControlFlow(Guarded(condition, body)) {
    guards.push(condition)
    inner = body
  }
  if !inner.parameters().is_empty() {
    raise InvalidState("resolve gate parameters before applying a noise model")
  }
  guard inner.gate() is Some(gate) else { return result.append(op) }
  let registry = self.qubits
  let positions = op.qubits.map(q => registry.index(q))
  let noise = model.after_gate(gate, positions[:])
  if noise.is_empty() {
    return result.append(op)
  }
  let ops = [{ ..op, operation: inner, }]
  for (channel, targets) in noise {
    let wires = []
    for target in targets {
      guard registry.at(target) is Some(q) else { raise InvalidBasis(target) }
      wires.push(q)
    }
    ops.push(Instruction::new(Channel(channel), wires))
  }
  match guards {
    [] => result.extend_ops(ops)
    [condition] =>
      result.if_else(condition, Circuit::from_op(ops), Circuit::new([]))
    _ =>
      result.if_else(
        ChainedCondition(guards),
        Circuit::from_op(ops),
        Circuit::new([]),
      )
  }
}

///|
fn[Q : Qid] adjoint_body(
  wires : Array[Q],
  body : Array[Instruction[Q]],
) -> Circuit[Q] raise CircuitError {
  let result = Circuit::new(wires)
  for i = body.length() - 1; i >= 0; i = i - 1 {
    let instruction = body[i]
    match instruction.operation {
      ControlFlow(WhileLoop(_)) =>
        raise InvalidGate("while_loop has no circuit adjoint")
      ControlFlow(Switch(_)) =>
        raise InvalidGate("switch has no circuit adjoint")
      ControlFlow(IfElse(_)) =>
        raise InvalidGate("if_else has no circuit adjoint")
      ControlFlow(ForLoop(block)) =>
        if block.count > 0 {
          if block.is_uniform() {
            result.for_loop(block.count, adjoint_body([], block.bodies[0]))
          } else {
            result.for_each(
              block.bodies.rev().map(body => adjoint_body([], body)),
            )
          }
        } else {
          result.ops.push(instruction)
        }
      ControlFlow(Box(block)) =>
        result.box(
          adjoint_body(instruction.targets(), block.body),
          duration?=block.duration,
        )
      Barrier | Delay(_) => result.append(instruction)
      Gate(gate) =>
        result.append({ ..instruction, operation: Gate(gate.inverse()), })
      GlobalPhase(phase) => {
        let angle = (-phase.angle).assign(Map([])) catch {
          error => raise CircuitError::Parameter(error)
        }
        result.append({
          ..instruction,
          operation: GlobalPhase(GlobalPhase::new(angle)),
        })
      }
      _ =>
        raise InvalidGate(
          "operation has no adjoint: " + instruction.operation.name(),
        )
    }
  }
  result
}

///|
/// Draw one row per wire. Numbered markers show the remaining targets of a gate.
/// Inspired by Cirq.
///
/// For the Bell circuit, `println(circuit)` prints this diagram.
///
/// ```text
/// 0: ───h───cx───M("bell")───
/// 1: ───────#2─────M───────────
/// ```
pub impl[Q : Qid + Show] Show for Circuit[Q] with fn output(self, logger) {
  let wires = self.qubits
  let ops = self.instructions()
  let labels = wires.items.map(wire => Show::to_string(wire))
  let label_width = labels.fold(init=0, (width, label) => {
    width.max(label.length())
  })
  let rows = labels.map(label => {
    let row = StringBuilder()
    row.write_string(label.pad_start(label_width, ' '))
    row.write_string(": ───")
    row
  })
  for instruction in ops {
    match instruction.operation {
      ControlFlow(Box(block)) => {
        let label = match block.duration {
          Some(d) => "box[\{d}]"
          None => "box"
        }
        for row in rows {
          row.write_string(label + "───")
        }
      }
      ControlFlow(WhileLoop(block)) => {
        let label = "while " + block.condition.name()
        for row in rows {
          row.write_string(label + "───")
        }
      }
      ControlFlow(ForLoop(block)) =>
        for row in rows {
          row.write_string("repeat \{block.count}───")
        }
      ControlFlow(Switch(block)) => {
        let label = "switch " + block.target.name()
        for row in rows {
          row.write_string(label + "───")
        }
      }
      ControlFlow(IfElse(branch)) => {
        let label = "if " + branch.condition.name()
        for row in rows {
          row.write_string(label + "───")
        }
      }
      _ => instruction.draw_column(rows, wires)
    }
  }
  for wire, row in rows {
    if wire > 0 {
      logger.write_char('\n')
    }
    logger.write_string(row.to_string())
  }
}

///|
pub extend Circuit with Show::{output, to_string}

///|
fn[Q] Circuit::execution_instructions(
  self : Circuit[Q],
) -> Iter[Instruction[Q]] {
  let ops = self.instructions()
  match GlobalPhase::from_validated_angle(self.global_phase) {
    Some(phase) => Iter::singleton(phase).concat(ops)
    None => ops
  }
}

///|
/// Capture a block that executes once. Its optional duration constrains
/// scheduling. Ideal simulation executes the body without advancing a clock.
pub fn[Q : Qid] Circuit::box(
  self : Circuit[Q],
  body : Circuit[Q],
  duration? : Duration,
) -> Unit raise CircuitError {
  if duration is Some(d) {
    d.validate()
  }
  let ops = body.execution_instructions().collect()
  let block = Box::{
    duration,
    body: ops,
    names: instruction_parameter_names(ops.iter()),
    width: body.record_width(),
  }
  self.append_block([body], Box(block))
}

///|
/// Append a branch. Evaluate the condition once and execute the selected body.
pub fn[Q : Qid] Circuit::if_else(
  self : Circuit[Q],
  condition : &Condition,
  on_true : Circuit[Q],
  on_false : Circuit[Q],
) -> Unit raise CircuitError {
  let true_ops = on_true.execution_instructions().collect()
  let false_ops = on_false.execution_instructions().collect()
  let branch = IfElse::{
    condition,
    on_true: true_ops,
    on_false: false_ops,
    names: instruction_parameter_names(true_ops.iter().concat(false_ops.iter())),
    width: on_true.record_width().max(on_false.record_width()),
  }
  self.append_block([on_true, on_false], IfElse(branch))
}

///|
/// Append a switch that executes at most one body. Each label must be unique.
/// If no label matches, execute the optional default body.
pub fn[Q : Qid] Circuit::switch(
  self : Circuit[Q],
  target : IntExpr,
  cases : Array[(Array[Int32], Circuit[Q])],
  default? : Circuit[Q],
) -> Unit raise CircuitError {
  let block = Switch::new(target, cases, default)
  let branches = cases.map(pair => pair.1)
  if default is Some(body) {
    branches.push(body)
  }
  self.append_block(branches, Switch(block))
}

///|
fn[Q] Circuit::record_width(self : Circuit[Q]) -> Int32 raise CircuitError {
  let mut width = 0
  for instruction in self.instructions() {
    let count = instruction.record_width()
    if count > 2147483647 - width {
      raise SizeLimit(2147483647)
    }
    width += count
  }
  width
}

///|
/// Append a loop that executes the body exactly count times on the same state.
/// Each measurement appends its digits in iteration order. A count of zero
/// skips the body. A negative count raises InvalidState.
pub fn[Q : Qid] Circuit::for_loop(
  self : Circuit[Q],
  count : Int32,
  body : Circuit[Q],
) -> Unit raise CircuitError {
  if count < 0 {
    raise InvalidState("loop count must be nonnegative")
  }
  let ops = body.execution_instructions().collect()
  let names = if count > 0 {
    instruction_parameter_names(ops.iter())
  } else {
    []
  }
  let width = body.loop_width(count)
  self.append_block([body], ForLoop({ count, bodies: [ops], names, width, }))
}

///|
/// Execute one body per iteration. Break and continue target the whole loop.
pub fn[Q : Qid] Circuit::for_each(
  self : Circuit[Q],
  iterations : Array[Circuit[Q]],
) -> Unit raise CircuitError {
  if iterations.is_empty() {
    return
  }
  let bodies = iterations.map(body => body.execution_instructions().collect())
  let names = instruction_parameter_names(
    bodies.iter().flat_map(body => body.iter()),
  )
  let mut width = 0
  for body in iterations {
    let n = body.record_width()
    guard n <= 2147483647 - width else { raise SizeLimit(2147483647) }
    width += n
  }
  self.append_block(
    iterations,
    ForLoop({ count: bodies.length(), bodies, names, width, }),
  )
}

///|
/// Test the condition before each iteration. Body measurements are available
/// to the next test. If the condition still holds after max_iterations,
/// execution raises IterationLimit. Unused record columns contain -1.
pub fn[Q : Qid] Circuit::while_loop(
  self : Circuit[Q],
  condition : &Condition,
  body : Circuit[Q],
  max_iterations~ : Int32,
) -> Unit raise CircuitError {
  if max_iterations < 0 {
    raise InvalidState("max_iterations must be nonnegative")
  }
  let ops = body.execution_instructions().collect()
  let names = if max_iterations > 0 {
    instruction_parameter_names(ops.iter())
  } else {
    []
  }
  let width = body.loop_width(max_iterations)
  self.append_block(
    [body],
    WhileLoop({ condition, max_iterations, body: ops, names, width, }),
  )
}

///|
fn[Q : Qid] Circuit::append_block(
  self : Circuit[Q],
  bodies : Array[Circuit[Q]],
  flow : ControlFlow[Q],
) -> Unit raise CircuitError {
  let (body_qubits, body_clbits) = match bodies {
    [body] => (body.qubits, body.clbits)
    _ =>
      (
        Registry::new([]).with_targets(
          bodies.iter().map(c => c.qubits.items[:]),
        ),
        Registry::new([]).with_ids(
          bodies.iter().flat_map(c => c.clbits.items.iter()),
        ),
      )
  }
  let mut physical = self.physical
  for body in bodies {
    physical = physical.merge(body.physical)
  }
  let qubits = self.qubits.merge(body_qubits)
  let instruction = {
    operation: ControlFlow(flow),
    qubits: ReadOnlyArray::from_array(body_qubits.items[:]),
    clbits: ReadOnlyArray::from_array(body_clbits.items[:]),
  }
  let param = self.param.track(instruction.parameter_symbols(), self.length()) catch {
    error => raise CircuitError::Parameter(error)
  }
  self.qubits = qubits
  self.clbits = self.clbits.union(body_clbits)
  self.physical = physical
  for body in bodies {
    self.include_registers(body)
  }
  self.param = param
  self.ops.push(instruction)
}

///|
pub fn[Q] Circuit::parameters(self : Circuit[Q]) -> Array[Parameter] {
  self.param.parameters()
}

///|
/// Find a free parameter by name.
pub fn[Q] Circuit::get_parameter(
  self : Circuit[Q],
  name : String,
) -> Parameter? {
  self.param.get_by_name(name)
}

///|
pub fn[Q] Circuit::global_phase(self : Circuit[Q]) -> ParamExpr {
  self.global_phase
}

///|
pub fn[Q] Circuit::set_global_phase(
  self : Circuit[Q],
  phase : ParamExpr,
) -> Unit raise ParameterError {
  let phase = phase.assign(Map([]))
  let param = self.param.untrack_phase(self.global_phase.parameters())
  self.param = param.track_phase(phase.parameters())
  self.global_phase = phase
}

///|
/// Assign real values to a subset of the circuit's free parameters.
pub fn[Q] Circuit::bind(
  self : Circuit[Q],
  values : &ParameterBindings,
  strict~ : Bool = true,
) -> Unit raise {
  let bindings = Map::from_iter(
    values.pairs().map(pair => (pair.0, ParamExpr::constant(pair.1))),
  )
  self.assign_parameters(bindings, strict~)
}

///|
/// Substitute the supplied expressions simultaneously in the indexed uses.
/// In `strict` mode, each supplied parameter must occur in the circuit.
pub fn[Q] Circuit::assign_parameters(
  self : Circuit[Q],
  bindings : Map[Parameter, ParamExpr],
  strict~ : Bool = true,
) -> Unit raise {
  let positions = self.param.positions(bindings.keys(), strict)
  let phase_params = self.global_phase.parameters()
  let change_phase = phase_params.iter().any(p => bindings.contains(p))
  let mut param = self.param
  let phase = if change_phase {
    param = param.untrack_phase(phase_params)
    self.global_phase.assign(bindings)
  } else {
    self.global_phase
  }
  let replacements = positions.map(position => {
    let old = self.ops[position]
    let updated = old.assign_parameters(bindings)
    param = param.untrack(old.parameter_symbols(), position)
    updated
  })
  for i, position in positions {
    param = param.track(replacements[i].parameter_symbols(), position)
  }
  if change_phase {
    param = param.track_phase(phase.parameters())
  }
  for i, position in positions {
    self.ops[position] = replacements[i]
  }
  self.global_phase = phase
  self.param = param
}
