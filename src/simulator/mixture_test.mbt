///|
test "a fixed I/X mixture evolves populations and samples one gate per shot" {
  let q = @circuit.QubitId(0U)
  let channel = @qinfo.Channel::mixture([
    (0.75, @gate.StandardGate::I.matrix()),
    (0.25, @gate.StandardGate::X.matrix()),
  ])
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Channel(channel), [q]),
  ])
  let density = @simulator.DensityMatrixSimulator::new().simulate(
    circuit.compile(),
  )
  let matrix = density.state.density_matrix()
  assert_true((matrix.entry(0, 0).re - 0.75).abs() < 1.0e-12)
  assert_true((matrix.entry(1, 1).re - 0.25).abs() < 1.0e-12)
  assert_eq(matrix.entry(0, 1), @maths.Complex::from_real(0.0))
  circuit.append(@circuit.measure([q]))
  let records = @simulator.StateVectorSimulator::new(seed=53UL).run(
      circuit.compile(),
      repetitions=1024,
    ).records
  assert_eq(records.shape(), (1024, 1, 1))
  let mut flips = 0
  for bit in records.to_array() {
    flips += bit
  }
  assert_true((flips - 256).abs() < 64)
}

///|
test "channel matrices address the first target as the least significant bit" {
  let low = @circuit.QubitId(0U)
  let high = @circuit.QubitId(1U)
  let idle = @circuit.QubitId(2U)
  let flip_low = @maths.Matrix::generate(4, 4, (row, col) => {
    if row == (col ^ 1) {
      @maths.Complex::one()
    } else {
      @maths.Complex::zero()
    }
  })
  let samplers : Array[&@simulator.Sampler] = [
    @simulator.StateVectorSimulator::new(),
    @simulator.DensityMatrixSimulator::new(),
  ]
  for
    channel in [
      @qinfo.Channel::kraus([flip_low]),
      @qinfo.Channel::mixture([(1.0, flip_low)]),
    ] {
    let circuit = @circuit.Circuit::new([high, idle, low])
    circuit.append(@circuit.Instruction::new(Channel(channel), [low, high]))
    circuit.append(@circuit.measure([low, high, idle]))
    let program = circuit.compile()
    for sampler in samplers {
      assert_eq(sampler.run(program).records.to_array(), [1, 0, 0])
    }
  }
}
