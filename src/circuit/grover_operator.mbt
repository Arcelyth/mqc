///|
/// Build the diffusion step of Grover's search.
pub fn[Q : Qid] grover_diffusion(qubits : ArrayView[Q]) -> Circuit[Q] raise {
  guard !qubits.is_empty() else {
    raise CircuitError::InvalidGate("Grover diffusion needs a search qubit")
  }
  let wires = qubits.to_owned()
  let circuit = Circuit::new(wires)
  let z = @gate.Gate::standard(Z)
  let controls = wires.length() - 1
  let reflection = z.controlled(
    control_dimensions=Array::make(controls, 2U),
    control_values=Array::make(controls, 0U),
  )
  let flip = Instruction::new(Gate(reflection), wires)
  let h = wires.map(q => standard_instruction(H, [q]))
  // The controls check for zero, but Z changes the sign on one.
  // Flip the last qubit before and after Z to check for zero there too.
  let x = standard_instruction(X, [wires[controls]])
  circuit.extend_ops(h)
  circuit.extend_ops([x, flip, x])
  circuit.extend_ops(h)
  // The gates above give the opposite sign for every amplitude.
  // Correct the sign so diffusion preserves the uniform superposition.
  circuit.set_global_phase(ParamExpr::constant(@math.PI))
  circuit
}

///|
pub fn[Q : Qid] grover_operator(
  oracle : Circuit[Q],
  qubits : ArrayView[Q],
) -> Circuit[Q] raise {
  oracle.concat(grover_diffusion(qubits))
}
