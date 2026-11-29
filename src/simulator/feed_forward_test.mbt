///|
test "when skips or applies a gate using the latest measurement" {
  let control = @circuit.QubitId(0U)
  let target = @circuit.QubitId(1U)
  let flip = @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::X)),
    [target],
  ).when(@circuit.MeasurementCondition::Nonzero("control"))
  let circuit = @circuit.Circuit::from_op([
    @circuit.measure([control], key="control"),
    flip,
    @circuit.measure([target], key="before"),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::X)),
      [control],
    ),
    @circuit.measure([control], key="control"),
    flip,
    @circuit.measure([target], key="after"),
  ])
  let statevector = @simulator.StateVectorSimulator::new()
  let density_matrix = @simulator.DensityMatrixSimulator::new()
  let samplers = [c => statevector.run(c), c => density_matrix.run(c)]
  for sampler in samplers {
    assert_eq(sampler(circuit).records.to_array(), [0, 0, 1, 1])
  }
}

///|
test "a later guard still reads its key after an earlier guard is false" {
  let q = @circuit.QubitId(0U)
  let flip = @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::X)),
      [q],
    )
    .when(@circuit.MeasurementCondition::Nonzero("zero"))
    .when(@circuit.MeasurementCondition::Nonzero("missing"))
  let circuit = @circuit.Circuit::from_op([
    @circuit.measure([q], key="zero"),
    flip,
  ])
  let statevector = @simulator.StateVectorSimulator::new()
  let density_matrix = @simulator.DensityMatrixSimulator::new()
  let samplers = [c => statevector.run(c), c => density_matrix.run(c)]
  for sampler in samplers {
    let result = Ok(sampler(circuit)) catch { error => Err(error) }
    assert_true(
      result
      is Err(
        @circuit.CircuitError::InvalidCondition(
          "no measurement recorded for missing",
        ),
      ),
    )
  }
}
