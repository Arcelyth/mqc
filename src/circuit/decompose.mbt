///|
fn[Q] standard_instruction(
  gate : @gate.StandardGate,
  qubits : ReadOnlyArray[Q],
) -> Instruction[Q] {
  { operation: Gate(@gate.Gate::standard(gate)), qubits, clbits: [], }
}

///|
/// Expand a standard gate by one level using the supplied operand labels.
/// Identity gives an empty sequence. Gates without a rule return None.
/// Raises TargetCount if the number of labels does not match the gate.
pub fn[Q] decompose_standard(
  gate : @gate.StandardGate,
  wires : ReadOnlyArray[Q],
) -> Array[Instruction[Q]]? raise CircuitError {
  let count = gate.shape().length()
  guard wires.length() == count else {
    raise TargetCount(count, wires.length())
  }
  let pi = @math.PI
  let a = wires[0]
  let steps = match gate {
    RX(_) | RY(_) | RZ(_) | U(_, _, _) | CX => return None
    I => []
    X => [standard_instruction(U(pi, 0, pi), wires)]
    Y => [standard_instruction(U(pi, pi / 2, pi / 2), wires)]
    Z => [standard_instruction(Phase(pi), wires)]
    H => [standard_instruction(U(pi / 2, 0, pi), wires)]
    S => [standard_instruction(Phase(pi / 2), wires)]
    Sdg => [standard_instruction(Phase(-pi / 2), wires)]
    T => [standard_instruction(Phase(pi / 4), wires)]
    Tdg => [standard_instruction(Phase(-pi / 4), wires)]
    SX => conjugate_target(H, S, wires)
    SXdg => conjugate_target(H, Sdg, wires)
    Phase(t) => [standard_instruction(U(0, 0, t), wires)]
    R(t, p) => [standard_instruction(U(t, p - pi / 2, pi / 2 - p), wires)]
    CH => conjugate_target(RY(pi / 4), CX, wires)
    CY => conjugate_target(Sdg, CX, wires)
    CZ => conjugate_target(H, CX, wires)
    CS => [standard_instruction(CPhase(pi / 2), wires)]
    CSdg => [standard_instruction(CPhase(-pi / 2), wires)]
    CSX => conjugate_target(H, CS, wires)
    CSXdg => conjugate_target(H, CSdg, wires)
    CPhase(t) =>
      [
        standard_instruction(Phase(t / 2), [a]),
        standard_instruction(CRZ(t), wires),
      ]
    CRX(t) => conjugate_target(H, CRZ(t), wires)
    CRY(t) => controlled_rotation(RY(t / 2), wires)
    CRZ(t) => controlled_rotation(RZ(t / 2), wires)
    CU(t, p, l, g) => decompose_cu(wires, t, p, l, g)
    Swap =>
      [
        standard_instruction(CX, wires),
        standard_instruction(CX, [wires[1], a]),
        standard_instruction(CX, wires),
      ]
    ISwap | ISwapDg => {
      let phase : @gate.StandardGate = if gate is ISwap { S } else { Sdg }
      [
        standard_instruction(phase, [a]),
        standard_instruction(phase, [wires[1]]),
        standard_instruction(CZ, wires),
        standard_instruction(Swap, wires),
      ]
    }
    DCX =>
      [standard_instruction(CX, wires), standard_instruction(CX, [wires[1], a])]
    DCXdg =>
      [standard_instruction(CX, [wires[1], a]), standard_instruction(CX, wires)]
    ECR =>
      [standard_instruction(RZX(pi / 2), wires), standard_instruction(X, [a])]
    RXX(t) => change_basis(H, t, wires)
    RYY(t) => change_basis(SX, t, wires)
    RZZ(t) =>
      [
        standard_instruction(CX, wires),
        standard_instruction(RZ(t), [wires[1]]),
        standard_instruction(CX, wires),
      ]
    RZX(t) => conjugate_target(H, RZZ(t), wires)
    CCX => decompose_ccx(a, wires[1], wires[2])
    CCZ => conjugate_target(H, CCX, wires)
    CSwap => {
      let swap = standard_instruction(CX, [wires[2], wires[1]])
      [swap, standard_instruction(CCX, wires), swap]
    }
  }
  Some(steps)
}

///|
/// Change the basis of the last operand around a gate.
fn[Q] conjugate_target(
  basis : @gate.StandardGate,
  gate : @gate.StandardGate,
  wires : ReadOnlyArray[Q],
) -> Array[Instruction[Q]] {
  let target : ReadOnlyArray[Q] = [wires[wires.length() - 1]]
  [
    standard_instruction(basis, target),
    standard_instruction(gate, wires),
    standard_instruction(basis.inverse(), target),
  ]
}

///|
fn[Q] controlled_rotation(
  half : @gate.StandardGate,
  wires : ReadOnlyArray[Q],
) -> Array[Instruction[Q]] {
  let target : ReadOnlyArray[Q] = [wires[1]]
  let cx = standard_instruction(CX, wires)
  [
    standard_instruction(half, target),
    cx,
    standard_instruction(half.inverse(), target),
    cx,
  ]
}

///|
/// The phase of U becomes a relative phase on the control.
fn[Q] decompose_cu(
  wires : ReadOnlyArray[Q],
  theta : Double,
  phi : Double,
  lambda : Double,
  gamma : Double,
) -> Array[Instruction[Q]] {
  let sum = phi / 2 + lambda / 2
  let target : ReadOnlyArray[Q] = [wires[1]]
  let cx = standard_instruction(CX, wires)
  [
    standard_instruction(Phase(gamma + sum), [wires[0]]),
    standard_instruction(Phase(lambda / 2 - phi / 2), target),
    cx,
    standard_instruction(U(-theta / 2, 0, -sum), target),
    cx,
    standard_instruction(U(theta / 2, phi, 0), target),
  ]
}

///|
/// Rotate both Pauli axes to Z, then undo the basis change.
fn[Q] change_basis(
  basis : @gate.StandardGate,
  angle : Double,
  wires : ReadOnlyArray[Q],
) -> Array[Instruction[Q]] {
  let undo = basis.inverse()
  [
    standard_instruction(basis, [wires[0]]),
    standard_instruction(basis, [wires[1]]),
    standard_instruction(RZZ(angle), wires),
    standard_instruction(undo, [wires[1]]),
    standard_instruction(undo, [wires[0]]),
  ]
}

///|
fn[Q] decompose_ccx(a : Q, b : Q, c : Q) -> Array[Instruction[Q]] {
  let ac = standard_instruction(CX, [a, c])
  let bc = standard_instruction(CX, [b, c])
  let ab = standard_instruction(CX, [a, b])
  [
    standard_instruction(H, [c]),
    bc,
    standard_instruction(Tdg, [c]),
    ac,
    standard_instruction(T, [c]),
    bc,
    standard_instruction(Tdg, [c]),
    ac,
    standard_instruction(T, [b]),
    standard_instruction(T, [c]),
    standard_instruction(H, [c]),
    ab,
    standard_instruction(T, [a]),
    standard_instruction(Tdg, [b]),
    ab,
  ]
}

///|
/// Spend one level only when a gate expands. This avoids copying whole
/// circuits between passes and stops as soon as a gate has no rule.
fn[Q] decompose_body(
  body : Array[Instruction[Q]],
  reps : Int32,
) -> Array[Instruction[Q]] raise CircuitError {
  let result = []
  fn expand(op : Instruction[Q], depth : Int32) -> Unit raise CircuitError {
    if depth > 0 && op.decompose() is Some(steps) {
      for step in steps {
        expand(step, depth - 1)
      }
    } else {
      result.push(op)
    }
  }
  for op in body {
    match op.operation {
      ControlFlow(Guarded(_, _)) => result.push(op.decompose_guarded(reps))
      ControlFlow(flow) =>
        result.push({ ..op, operation: ControlFlow(flow.decompose(reps)), })
      _ => expand(op, reps)
    }
  }
  result
}
