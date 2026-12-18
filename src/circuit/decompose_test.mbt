///|
test "standard decompositions preserve every matrix column including phase" {
  let gates : Array[@gate.StandardGate] = [
    I,
    X,
    Y,
    Z,
    H,
    S,
    Sdg,
    T,
    Tdg,
    SX,
    SXdg,
    Phase(-0.7),
    R(1.2, -0.3),
    CH,
    CY,
    CZ,
    CS,
    CSdg,
    CSX,
    CSXdg,
    CPhase(0.9),
    CRX(-0.6),
    CRY(0.8),
    CRZ(1.3),
    CU(0.9, -0.4, 0.7, 0.3),
    Swap,
    ISwap,
    ISwapDg,
    DCX,
    DCXdg,
    ECR,
    RXX(0.6),
    RYY(-0.7),
    RZZ(0.8),
    RZX(-0.9),
    CCX,
    CCZ,
    CSwap,
  ]
  for gate in gates {
    let matrix = gate.matrix()
    let dims = gate.shape().to_array()
    let wires = Array::makei(dims.length(), i => {
      @circuit.QubitId((2 * i + 1).reinterpret_as_uint())
    })
    // Standard matrices use the first operand as the least significant bit.
    let circuit = @circuit.Circuit::new(wires.rev())
    let op = @circuit.Instruction::new(Gate(@gate.Gate::standard(gate)), wires)
    guard op.decompose() is Some(steps) else { fail(gate.name()) }
    circuit.extend_ops(steps)
    let ops = circuit.indexed_instructions()
    for col in 0..<matrix.cols() {
      let state = @states.StateVectorState::from_state(
        @states.StateVector::basis(dims, col),
      )
      for child in ops {
        state.apply(child)
      }
      for row, value in state.statevector().amplitudes() {
        guard (value - matrix.at(row, col)).abs() <= 1.0e-12 else {
          fail("\{gate.name()} differs at row \{row}, column \{col}")
        }
      }
    }
  }
}
