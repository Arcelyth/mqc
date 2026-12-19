///|
test "one Grover operator amplifies the marked state and preserves the oracle phase" {
  let a = @circuit.QubitId(5U)
  let b = @circuit.QubitId(1U)
  let oracle = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Gate(@gate.Gate::standard(CZ)), [a, b]),
  ])
  oracle.set_global_phase(@circuit.ParamExpr::constant(@math.PI / 2))
  let operator = @circuit.grover_operator(oracle, [a, b])
  let h = @gate.Gate::standard(H)
  let input = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Gate(h), [a]),
    @circuit.Instruction::new(Gate(h), [b]),
  ])
  let output = @states.evolve(input.concat(operator))
  assert_true(
    (output.amplitudes()[3] - @maths.Complex::new(0, 1)).abs() < 1.0e-12,
  )
}

///|
test "diffusion on one search qubit leaves the other wire untouched" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let input = @circuit.Circuit::new([a, b])
  let output = @states.evolve(input.concat(@circuit.grover_diffusion([b])))
  assert_true((output.amplitudes()[1] - @maths.Complex::one()).abs() < 1.0e-12)
}
