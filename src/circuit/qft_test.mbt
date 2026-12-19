///|
test "QFT matches the Fourier matrix in the supplied wire order" {
  let wires = [@circuit.QubitId(5U), @circuit.QubitId(0U), @circuit.QubitId(2U)]
  let circuit = @circuit.qft(wires[:])
  assert_eq(circuit.qids(), wires)
  let ops = circuit.indexed_instructions()
  let inverse = circuit.adjoint().indexed_instructions()
  for x in 0..<8 {
    let state = @states.StateVectorState::from_state(
      @states.StateVector::basis([2U, 2U, 2U], x),
    )
    for op in ops {
      state.apply(op)
    }
    for y, value in state.statevector().amplitudes() {
      let angle = 2.0 * @math.PI * (x * y).to_double() / 8.0
      let expected = @maths.Complex::exp_i(angle).scale(1.0 / 8.0.sqrt())
      assert_true((value - expected).abs() < 1.0e-12)
    }
    for op in inverse {
      state.apply(op)
    }
    assert_true(
      (state.statevector().amplitudes()[x] - @maths.Complex::one()).abs() <
      1.0e-12,
    )
  }
}

///|
test "QFT without final swaps leaves the output bits reversed" {
  let wires = [@circuit.QubitId(0U), @circuit.QubitId(1U)]
  let circuit = @circuit.qft(wires[:], swaps=false)
  let state = @states.StateVectorState::from_state(
    @states.StateVector::basis([2U, 2U], 1),
  )
  for op in circuit.indexed_instructions() {
    state.apply(op)
  }
  let values = state.statevector().amplitudes()
  assert_true((values[1] - @maths.Complex::new(-0.5, 0)).abs() < 1.0e-12)
  assert_true((values[2] - @maths.Complex::new(0, 0.5)).abs() < 1.0e-12)
}
