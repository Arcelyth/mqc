///|
/// Build a quantum Fourier transform circuit. The first qubit represents
/// the most significant bit.
///
/// Set `swaps=false` to omit these gates. The output bits will then
/// appear in reverse order.
pub fn[Q : Qid] qft(
  qubits : ArrayView[Q],
  swaps~ : Bool = true,
) -> Circuit[Q] raise CircuitError {
  let circuit = Circuit::new(qubits.to_owned())
  let n = qubits.length()
  for i, target in qubits {
    guard target.dim() == 2U else {
      raise DimensionMismatch(i, 2U, target.dim())
    }
    circuit.append(standard_instruction(H, [target]))
    let mut angle = @math.PI / 2
    for j in (i + 1)..<n {
      circuit.append(standard_instruction(CPhase(angle), [qubits[j], target]))
      angle *= 0.5
    }
  }
  if swaps {
    for i in 0..<(n / 2) {
      circuit.append(standard_instruction(Swap, [qubits[i], qubits[n - 1 - i]]))
    }
  }
  circuit
}
