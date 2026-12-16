///|
/// Execute unitary kernels. Terminal measurements leave the returned state unchanged.
/// The first wire is the most significant basis digit.
pub fn[Q : @circuit.Qid] evolve(
  circuit : @circuit.Circuit[Q],
) -> StateVector raise StateError {
  let instructions = circuit.indexed_instructions()
  evolve_indexed(circuit.dim(), instructions[:])
}

///|
pub fn evolve_indexed(
  dimensions : Array[UInt32],
  instructions : ArrayView[@circuit.Instruction[Int32]],
) -> StateVector raise StateError {
  // This path skips measurements and never draws random values.
  let state = StateVectorState::new(dimensions, seed=0UL)
  let mut measuring = false
  for
    instruction in @circuit.expand_counted_loops(
      instructions.iter(),
      expand_boxes=true,
    ) {
    let operation = instruction.operation()
    if operation is (Barrier | Delay(_)) {
      continue
    }
    if operation is ControlFlow(_) {
      raise InvalidCondition("evolve cannot evaluate measurement conditions")
    }
    check_instruction(instruction)
    if operation is Measure(_) {
      measuring = true
    } else {
      if measuring {
        raise InvalidState("evolve requires terminal measurements")
      }
      execute_gate(
        state.vector,
        state.strides,
        operation,
        instruction.targets(),
      )
    }
  }
  state.validate()
  state.vector
}

///|
/// Check the instruction and target shape before applying a gate.
fn execute_gate(
  state : StateVector,
  strides : Array[Int32],
  operation : @circuit.Operation[Int32],
  targets : Array[Int32],
) -> Unit raise StateError {
  let kernel = checked_unitary_kernel(operation, targets, state.shape)
  @kernel.apply_local(state.re, state.im, state.shape, strides, kernel, targets)
}

///|
fn checked_unitary_kernel(
  operation : @circuit.Operation[Int32],
  targets : Array[Int32],
  shape : @maths.Shape,
) -> @kernel.Kernel raise StateError {
  if operation is Opaque(name, _) {
    raise InvalidGate("opaque gate '\{name}' has no implementation")
  }
  guard operation.gate() is Some(gate) else {
    raise InvalidGate("unsupported operation: " + operation.name())
  }

  check_target_shape(gate.shape(), targets, shape)
  @kernel.Kernel::from_gate(gate) catch {
    @gate.GateError::InvalidGate(message)
    | @gate.GateError::InvalidAngle(message) => raise InvalidGate(message)
  }
}

///|
/// Match each target wire to its dimension in the local gate or channel.
fn check_target_shape(
  target_shape : @maths.Shape,
  targets : Array[Int32],
  shape : @maths.Shape,
) -> Unit raise StateError {
  if target_shape.length() != targets.length() {
    raise TargetCount(target_shape.length(), targets.length())
  }

  for i, target in targets {
    if target < 0 || target >= shape.length() {
      raise InvalidBasis(target)
    }
    if target_shape[i] != shape[target] {
      raise DimensionMismatch(i, target_shape[i], shape[target])
    }
  }
}

///|
fn validate_norm(state : StateVector) -> Unit raise StateError {
  let norm = state.norm_squared()
  if norm.is_nan() || norm.is_inf() || (norm - 1.0).abs() > 1.0e-6 {
    raise InvalidState("kernel output must have unit norm")
  }
}
