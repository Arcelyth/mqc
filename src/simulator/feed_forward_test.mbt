///|
test "when skips or applies a gate using the latest measurement" {
  let control = @circuit.QubitId(0U)
  let target = @circuit.QubitId(1U)
  let flip = @circuit.Instruction::new(Gate(@gate.StandardGate::X), [target]).when(
    @circuit.MeasurementCondition::Nonzero("control"),
  )
  let program = @circuit.Circuit::from_op([
    @circuit.measure([control], key="control"),
    flip,
    @circuit.measure([target], key="before"),
    @circuit.Instruction::new(Gate(@gate.StandardGate::X), [control]),
    @circuit.measure([control], key="control"),
    flip,
    @circuit.measure([target], key="after"),
  ]).compile()
  let samplers : Array[&@simulator.Sampler] = [
    @simulator.StateVectorSimulator::new(),
    @simulator.DensityMatrixSimulator::new(),
  ]
  for sampler in samplers {
    assert_eq(sampler.run(program).records.to_array(), [0, 0, 1, 1])
  }
}

///|
test "a later guard still reads its key after an earlier guard is false" {
  let q = @circuit.QubitId(0U)
  let flip = @circuit.Instruction::new(Gate(@gate.StandardGate::X), [q])
    .when(@circuit.MeasurementCondition::Nonzero("zero"))
    .when(@circuit.MeasurementCondition::Nonzero("missing"))
  let program = @circuit.Circuit::from_op([
    @circuit.measure([q], key="zero"),
    flip,
  ]).compile()
  let samplers : Array[&@simulator.Sampler] = [
    @simulator.StateVectorSimulator::new(),
    @simulator.DensityMatrixSimulator::new(),
  ]
  for sampler in samplers {
    let result = Ok(sampler.run(program)) catch { error => Err(error) }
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
