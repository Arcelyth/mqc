///|
/// Build a circuit that estimates how much `unitary` shifts the phase of
/// an eigenstate.
///
/// Before running the circuit, prepare that eigenstate on `targets` and
/// set all `estimation` qubits to zero. The circuit lists the estimation
/// qubits first, followed by the targets.
///
/// To read the estimate, measure the estimation qubits in the order you
/// supplied them. The first bit represents half a turn, the second a
/// quarter turn, and so on. The circuit leaves measurement to you.
pub fn[Q : Qid] qpe(
  unitary : @gate.Gate,
  targets : ArrayView[Q],
  estimation : ArrayView[Q],
) -> Circuit[Q] raise {
  guard !estimation.is_empty() else {
    raise CircuitError::InvalidGate(
      "phase estimation needs an estimation qubit",
    )
  }
  let wires = estimation.to_owned()
  wires.append(targets)
  let circuit = Circuit::new(wires)
  let controlled = unitary.controlled()
  for q in estimation {
    circuit.append(standard_instruction(H, [q]))
  }
  for i, q in estimation {
    let operands = [q]
    operands.append(targets)
    let op = Instruction::new(Gate(controlled), operands)
    append_power_of_two(circuit, op, estimation.length() - i - 1)
  }
  circuit.concat(qft(estimation).adjoint())
}

///|
/// Each step up in bit significance doubles the number of repetitions.
/// Use nested loops when the count is too large for a single 32-bit loop.
fn[Q : Qid] append_power_of_two(
  circuit : Circuit[Q],
  op : Instruction[Q],
  exponent : Int32,
) -> Unit raise CircuitError {
  if exponent == 0 {
    return circuit.append(op)
  }
  let mut body = Circuit::from_op([op])
  let mut remaining = exponent
  while remaining > 30 {
    let outer = Circuit::new([])
    outer.for_loop(1 << 30, body)
    body = outer
    remaining -= 30
  }
  circuit.for_loop(1 << remaining, body)
}
