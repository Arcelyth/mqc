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
  for instruction in @circuit.expand_counted_loops(instructions.iter()) {
    let operation = instruction.operation()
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
  let gate = checked_unitary(operation, targets, state.shape)
  apply_local(state.re, state.im, state.shape, strides, gate.kernel(), targets)
}

///|
fn checked_unitary(
  operation : @circuit.Operation[Int32],
  targets : Array[Int32],
  shape : @maths.Shape,
) -> &@gate.Gate raise StateError {
  guard operation.gate() is Some(gate) else {
    raise InvalidGate("unsupported operation: " + operation.name())
  }

  check_target_shape(gate.shape(), targets, shape)
  gate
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

///|
/// Map local basis indices to offsets in the full state.
fn local_offsets(
  shape : @maths.Shape,
  strides : Array[Int32],
  targets : Array[Int32],
  local_size : Int32,
) -> Array[Int32] {
  Array::makei(local_size, fn(index) {
    let mut digit_index = index
    let mut offset = 0
    for i = targets.length() - 1; i >= 0; i = i - 1 {
      let wire = targets[i]
      let radix = shape[wire].reinterpret_as_int()
      offset += digit_index % radix * strides[wire]
      digit_index /= radix
    }
    offset
  })
}

///|
/// A local block starts where all target digits are zero.
fn is_local_base(
  base : Int32,
  shape : @maths.Shape,
  strides : Array[Int32],
  targets : Array[Int32],
) -> Bool {
  for wire in targets {
    if base / strides[wire] % shape[wire].reinterpret_as_int() != 0 {
      return false
    }
  }
  true
}

///|
fn apply_local(
  re : Array[Double],
  im : Array[Double],
  shape : @maths.Shape,
  strides : Array[Int32],
  kernel : &@circuit.LinearKernel,
  targets : Array[Int32],
  conjugate~ : Bool = false,
) -> Unit {
  let local_size = kernel.size()
  let offsets = local_offsets(shape, strides, targets, local_size)
  let input_re = Array::make(local_size, 0.0)
  let input_im = Array::make(local_size, 0.0)
  let output_re = Array::make(local_size, 0.0)
  let output_im = Array::make(local_size, 0.0)
  for base in 0..<re.length() {
    if !is_local_base(base, shape, strides, targets) {
      continue
    }
    for j in 0..<local_size {
      input_re[j] = re[base + offsets[j]]
      input_im[j] = if conjugate {
        -im[base + offsets[j]]
      } else {
        im[base + offsets[j]]
      }
    }
    kernel.apply({
      input_re: input_re[:],
      input_im: input_im[:],
      output_re: output_re.mut_view(),
      output_im: output_im.mut_view(),
    })
    for j in 0..<local_size {
      re[base + offsets[j]] = output_re[j]
      im[base + offsets[j]] = if conjugate {
        -output_im[j]
      } else {
        output_im[j]
      }
    }
  }
}
