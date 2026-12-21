///|
using @circuit {
  type Circuit,
  type CircuitError,
  type Instruction,
  type GlobalPhase,
  type ParamExpr,
  trait Qid,
}

///|
/// Transform gates into the given gate set.
///
/// Support string, standard gates, or gate as basis gate. 
/// Symbolic rotations require a basis that can express their angles.
/// Raise InvalidGate if a gate outside the basis has no supported transformation.
pub fn[Q : Qid] transform_basis(
  circuit : Circuit[Q],
  basis : BasisGateSet,
) -> Circuit[Q] raise CircuitError {
  let qubits = circuit.qids()
  let result = Circuit::new(
    qubits,
    clbits=circuit.clbits(),
    qregs=circuit.qregs(),
    cregs=circuit.cregs(),
  )
  for q in qubits {
    if circuit.physical_qubit(q) is Some(address) {
      result.set_physical_qubit(q, address)
    }
  }
  result.set_global_phase(circuit.global_phase()) catch {
    e => raise CircuitError::Parameter(e)
  }
  transform_body(result, circuit.instructions(), basis)
  result
}

///|
fn[Q : Qid] transform_body(
  out : Circuit[Q],
  body : Iter[Instruction[Q]],
  basis : BasisGateSet,
) -> Unit raise CircuitError {
  for op in body {
    match op.operation() {
      ControlFlow(flow) => transform_block(out, op, flow, basis)
      Gate(_) | Opaque(_, _) =>
        if transform_gate(op, basis) is Some(steps) {
          transform_body(out, steps.iter(), basis)
        } else {
          out.append(op)
        }
      _ => out.append(op)
    }
  }
}

///|
/// Keep the block's operands in order even if transformation removes an identity
/// or changes which wire a gate touches first.
fn[Q : Qid] transform_block(
  out : Circuit[Q],
  op : Instruction[Q],
  flow : @circuit.ControlFlow[Q],
  basis : BasisGateSet,
) -> Unit raise CircuitError {
  fn block(ops : Iter[Instruction[Q]]) -> Circuit[Q] raise CircuitError {
    let result = Circuit::new(op.targets(), clbits=op.clbits()[:].to_owned())
    transform_body(result, ops, basis)
    result
  }
  match flow {
    IfElse(branch) =>
      out.if_else(
        branch.condition(),
        block(branch.on_true()),
        block(branch.on_false()),
      )
    Box(box) => out.box(block(box.body()), duration?=box.duration())
    WhileLoop(loop_) =>
      out.while_loop(
        loop_.condition(),
        block(loop_.body()),
        max_iterations=loop_.max_iterations(),
      )
    ForLoop(loop_) if loop_.is_uniform() =>
      out.for_loop(loop_.count(), block(loop_.body()))
    ForLoop(loop_) =>
      out.for_each(Array::makei(loop_.count(), i => block(loop_.iteration(i))))
    Switch(choice) => {
      let cases = []
      for (labels, ops) in choice.cases() {
        cases.push((labels[:].to_owned(), block(ops)))
      }
      out.switch(choice.target(), cases, default?=choice.default().map(block))
    }
    Break | Continue => out.append(op)
    Guarded(_, _) => transform_guarded(out, op, basis)
  }
}

///|
/// Keep all replacement gates under a single evaluation of the original guards.
fn[Q : Qid] transform_guarded(
  out : Circuit[Q],
  op : Instruction[Q],
  basis : BasisGateSet,
) -> Unit raise CircuitError {
  let guards = []
  let mut inner = op.operation()
  while inner is ControlFlow(Guarded(condition, child)) {
    guards.push(condition)
    inner = child
  }
  guard inner is (Gate(_) | Opaque(_, _)) && !basis.contains(inner.name()) else {
    return out.append(op)
  }
  let targets = op.targets()
  let gate = Instruction::new(inner, targets, clbits=op.clbits()[:].to_owned())
  let body = Circuit::new(targets)
  transform_body(body, Iter::singleton(gate), basis)
  let condition : &@circuit.Condition = if guards is [single] {
    single
  } else {
    @circuit.ChainedCondition(guards)
  }
  out.if_else(condition, body, Circuit::new([]))
}

///|
fn[Q : Qid] standard_instruction(
  gate : @gate.StandardGate,
  wires : Array[Q],
) -> Instruction[Q] raise CircuitError {
  Instruction::new(Gate(@gate.Gate::standard(gate)), wires)
}

///|
fn[Q : Qid] conjugate_target(
  basis : @gate.StandardGate,
  gate : @gate.StandardGate,
  wires : Array[Q],
) -> Array[Instruction[Q]] raise CircuitError {
  let target : Array[Q] = [wires[wires.length() - 1]]
  [
    standard_instruction(basis, target),
    standard_instruction(gate, wires),
    standard_instruction(basis.inverse(), target),
  ]
}

///|
/// Only expand a gate outside the basis. A custom or opaque gate must
/// be named explicitly because it has no standard decomposition.
fn[Q : Qid] transform_gate(
  op : Instruction[Q],
  basis : BasisGateSet,
) -> Array[Instruction[Q]]? raise CircuitError {
  let name = op.operation().name()
  if basis.contains(name) {
    return None
  }
  if op.decompose() is Some(steps) {
    return Some(steps)
  }
  let wires = op.targets()
  match op.operation() {
    Gate(Standard(CX)) if basis.contains("cz") =>
      Some(conjugate_target(H, CZ, wires))
    Gate(Standard(U(t, p, l))) => Some(transform_u(t, p, l, wires))
    Gate(Standard(RX(angle) | RY(angle) | RZ(angle) as gate)) =>
      Some(transform_rotation(gate, angle, wires, basis))
    _ =>
      raise CircuitError::InvalidGate(
        "cannot transform '\{name}' to the requested basis",
      )
  }
}

///|
/// U uses Z-Y-Z rotations with an extra phase. Keep the phase in the
/// same block so a skipped conditional does not apply it.
fn[Q : Qid] transform_u(
  theta : Double,
  phi : Double,
  lambda : Double,
  wires : Array[Q],
) -> Array[Instruction[Q]] raise CircuitError {
  let steps = []
  if lambda != 0 {
    steps.push(standard_instruction(RZ(lambda), wires))
  }
  if theta != 0 {
    steps.push(standard_instruction(RY(theta), wires))
  }
  if phi != 0 {
    steps.push(standard_instruction(RZ(phi), wires))
  }
  with_phase(steps, phi / 2 + lambda / 2)
}

///|
fn[Q] with_phase(
  steps : Array[Instruction[Q]],
  angle : Double,
) -> Array[Instruction[Q]] raise CircuitError {
  if angle != 0 {
    let phase = GlobalPhase::instruction(ParamExpr::constant(angle)) catch {
      e => raise CircuitError::Parameter(e)
    }
    if phase is Some(op) {
      steps.push(op)
    }
  }
  steps
}

///|
/// U takes numeric angles. For symbolic rotations, change the rotation
/// axis using only gates that lead to an axis in the requested basis.
fn[Q : Qid] transform_rotation(
  gate : @gate.StandardGate,
  angle : &@gate.RotationAngle,
  wires : Array[Q],
  basis : BasisGateSet,
) -> Array[Instruction[Q]] raise CircuitError {
  let half_pi = @math.PI / 2
  let expr = angle.expression().assign(Map([])) catch {
      e => raise CircuitError::Parameter(e)
    }
  if expr.constant_value() is Some(t) {
    if gate is RZ(_) && basis.contains("p") {
      return with_phase([standard_instruction(Phase(t), wires)], -t / 2)
    }
    if basis.contains("u") {
      let u : @gate.StandardGate = match gate {
        RX(_) => U(t, -half_pi, half_pi)
        RY(_) => U(t, 0, 0)
        _ => U(0, 0, t)
      }
      let steps = [standard_instruction(u, wires)]
      return if gate is RZ(_) { with_phase(steps, -t / 2) } else { steps }
    }
  }
  match gate {
    RZ(_) if basis.contains("rx") && basis.contains("ry") =>
      conjugate_target(RX(-half_pi), RY(angle), wires)
    RX(_) if basis.contains("ry") || basis.contains("sx") =>
      conjugate_target(RZ(half_pi), RY(angle), wires)
    RY(_) if basis.contains("rx") =>
      conjugate_target(RZ(-half_pi), RX(angle), wires)
    RY(_) if basis.contains("sx") => {
      // The two SX gates leave a phase of -pi/2 relative to RY.
      let sx = standard_instruction(SX, wires)
      with_phase(
        [
          sx,
          standard_instruction(RZ(expr + ParamExpr::constant(@math.PI)), wires),
          sx,
          standard_instruction(RZ(@math.PI), wires),
        ],
        half_pi,
      )
    }
    _ =>
      raise CircuitError::InvalidGate(
        "cannot transform '\{gate.name()}' to the requested basis",
      )
  }
}
