///|
test "density evolution matches complex pure-state evolution on nonadjacent reversed targets" {
  let a = @circuit.QuditId::new(0U, 2U)
  let spectator = @circuit.QuditId::new(1U, 3U)
  let b = @circuit.QuditId::new(2U, 2U)
  let circuit = @circuit.Circuit::new([a, spectator, b])
  circuit.extend_ops([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::H)),
      [b],
    ),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::CX)),
      [b, a],
    ),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::S)),
      [a],
    ),
  ])
  let simulator = @simulator.DensityMatrixSimulator::new(seed=7UL)
  let trial = simulator.simulate(circuit)
  let matrix = trial.state.density_matrix()
  let pure = @simulator.StateVectorSimulator::new(seed=7UL).simulate(circuit).state.statevector()
  let expected = @simulator.DensityMatrix::from_state(pure)
  for row in 0..<matrix.size() {
    for column in 0..<matrix.size() {
      let error = matrix.entry(row, column) - expected.entry(row, column)
      assert_true(error.abs_squared() < 1.0e-24)
    }
  }
  assert_true((matrix.entry(0, 7).im + 0.5).abs() < 1.0e-12)
  assert_true((matrix.purity() - 1.0).abs() < 1.0e-12)
  assert_eq(trial.records.shape(), (1, 1, 0))
  // An earlier snapshot must not change when the simulator executes later gates.
  let snapshots : Array[@simulator.DensityMatrix] = []
  ignore(
    simulator.simulate_steps(circuit, step => {
      snapshots.push(step.state.density_matrix())
    }),
  )
  assert_eq(snapshots.length(), 3)
  assert_true((snapshots[0].entry(0, 1).re - 0.5).abs() < 1.0e-12)
  assert_eq(snapshots[0].entry(0, 7), @maths.Complex::from_real(0.0))
}

///|
test "density partial measurement preserves unmeasured coherence and supports later gates" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::H)),
      [a],
    ),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::H)),
      [b],
    ),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::S)),
      [b],
    ),
    @circuit.measure([a]),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::X)),
      [a],
    ),
    @circuit.measure([a]),
  ])
  let simulator = @simulator.DensityMatrixSimulator::new(seed=19UL)
  let same_seed = @simulator.DensityMatrixSimulator::new(seed=19UL)
  let samples = simulator.run(circuit, repetitions=64)
  assert_eq(samples.records.shape(), (64, 1, 2))
  assert_eq(
    samples.records.to_array(),
    same_seed.run(circuit, repetitions=64).records.to_array(),
  )
  let mut zeros = 0
  for shot in 0..<64 {
    let first = samples.records.get(shot, 0, 0).unwrap()
    assert_true(first == 0 || first == 1)
    assert_eq(samples.records.get(shot, 0, 1), Some(1 - first))
    if first == 0 {
      zeros += 1
    }
  }
  assert_true(zeros > 0 && zeros < 64)

  let trial = simulator.simulate(circuit)
  let outcome = trial.records.get(0, 0, 1).unwrap()
  let matrix = trial.state.density_matrix()
  for row in 0..<4 {
    for column in 0..<4 {
      let expected = if row / 2 == outcome && column / 2 == outcome {
        if row == column {
          @maths.Complex::from_real(0.5)
        } else if row < column {
          @maths.Complex::new(0.0, -0.5)
        } else {
          @maths.Complex::new(0.0, 0.5)
        }
      } else {
        @maths.Complex::from_real(0.0)
      }
      assert_true(
        (matrix.entry(row, column) - expected).abs_squared() < 1.0e-24,
      )
    }
  }
  assert_eq(simulator.run(circuit, repetitions=0).records.shape(), (0, 1, 2))
}

///|
test "density simulator evolves mixtures without mutating the initial state" {
  let q = @circuit.QubitId(0U)
  let mixed = @simulator.DensityMatrix::from_mixture(
    [
      @simulator.StateVector::basis([2U], 0),
      @simulator.StateVector::basis([2U], 1),
    ],
    [0.25, 0.75],
  )
  let initial = @simulator.DensityMatrixState::from_density(mixed, seed=5UL)
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::H)),
      [q],
    ),
  ])
  let simulator = @simulator.DensityMatrixSimulator::new(seed=7UL)
  let result = simulator.simulate(circuit, initial_state=initial).state.density_matrix()
  assert_true((result.entry(0, 1).re + 0.25).abs() < 1.0e-12)
  assert_true((result.purity() - 0.625).abs() < 1.0e-12)
  assert_eq(initial.density_matrix().probabilities(), [0.25, 0.75])
  let wrong = @simulator.DensityMatrixState::new([3U])
  let mismatch = Ok(simulator.simulate(circuit, initial_state=wrong)) catch {
    error => Err(error)
  }
  assert_true(mismatch is Err(@simulator.SimulatorError::RegisterMismatch))
}

///|
test "density measurement preserves Bell correlations and requested qudit digit order" {
  let a = @circuit.QuditId::new(0U, 2U)
  let spectator = @circuit.QuditId::new(1U, 3U)
  let b = @circuit.QuditId::new(2U, 2U)
  let circuit = @circuit.Circuit::new([a, spectator, b])
  let shift = @gate.UnitaryGate::monomial("shift", [3U], [2, 0, 1], [
    @maths.Complex::from_real(1.0),
    @maths.Complex::from_real(1.0),
    @maths.Complex::from_real(1.0),
  ])
  circuit.extend_ops([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::H)),
      [b],
    ),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::CX)),
      [b, a],
    ),
    @circuit.Instruction::new(Gate(shift), [spectator]),
    @circuit.measure([spectator, b]),
    @circuit.measure([a, spectator, b]),
  ])
  let simulator = @simulator.DensityMatrixSimulator::new(seed=11UL)
  let samples = simulator.run(circuit, repetitions=32)
  assert_eq(samples.records.shape(), (32, 1, 5))

  let mut zeros = 0
  for shot in 0..<32 {
    let bit = samples.records.get(shot, 0, 1).unwrap()
    assert_true(bit == 0 || bit == 1)
    assert_eq(samples.records.get(shot, 0, 0), Some(1))
    assert_eq(samples.records.get(shot, 0, 2), Some(bit))
    assert_eq(samples.records.get(shot, 0, 3), Some(1))
    assert_eq(samples.records.get(shot, 0, 4), Some(bit))
    if bit == 0 {
      zeros += 1
    }
  }
  assert_true(zeros > 0 && zeros < 32)
}

///|
test "amplitude damping transfers one quarter of the excited population to ground" {
  let q = @circuit.QubitId(0U)
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::X)),
      [q],
    ),
    @circuit.Instruction::new(Channel(@qinfo.Channel::amplitude_damp(0.25)), [q]),
  ])
  let trial = @simulator.DensityMatrixSimulator::new().simulate(circuit)
  assert_eq(trial.records.shape(), (1, 1, 0))
  let matrix = trial.state.density_matrix()
  for row in 0..<2 {
    for col in 0..<2 {
      let expected = if row != col {
        0.0
      } else if row == 0 {
        0.25
      } else {
        0.75
      }
      assert_true(
        (matrix.entry(row, col) - @maths.Complex::from_real(expected)).abs_squared() <
        1.0e-24,
      )
    }
  }
}

///|
test "a local complex channel preserves the spectator and transforms Bell coherence" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let zero = @maths.Complex::from_real(0.0)
  let phase = @maths.Complex::new(0.0, 0.75.sqrt())
  let channel = @qinfo.Channel::kraus(
    [
      @maths.Matrix::from_array(2, 2, [@maths.Complex::one(), zero, zero, phase]),
      @maths.Matrix::from_array(2, 2, [
        zero,
        @maths.Complex::from_real(0.5),
        zero,
        zero,
      ]),
    ],
    name="damp and phase",
  )
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::H)),
      [a],
    ),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::CX)),
      [a, b],
    ),
    @circuit.Instruction::new(Channel(channel), [b]),
  ])
  let matrix = @simulator.DensityMatrixSimulator::new().simulate(circuit).state.density_matrix()
  for row in 0..<4 {
    for col in 0..<4 {
      let expected = match (row, col) {
        (0, 0) => @maths.Complex::from_real(0.5)
        (2, 2) => @maths.Complex::from_real(0.125)
        (3, 3) => @maths.Complex::from_real(0.375)
        (0, 3) => phase.conj().scale(0.5)
        (3, 0) => phase.scale(0.5)
        _ => zero
      }
      assert_true((matrix.entry(row, col) - expected).abs_squared() < 1.0e-24)
    }
  }
}

///|
test "density matrix simulate_sweep accepts binding iterators and a single tuple" {
  let q = @circuit.QubitId(0U)
  let theta = @circuit.Parameter::new("theta")
  let gate = @gate.Gate::standard(@gate.StandardGate::RY(theta.expr()))
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Gate(gate), [q]),
  ])
  let pi = 3.141592653589793
  let sweep = [0.0, pi / 2.0, pi].iter().map(angle => (theta, angle))
  let simulator = @simulator.DensityMatrixSimulator::new()
  let results = simulator.simulate_sweep(circuit, sweep)
  assert_eq(results.length(), 3)
  for index, result in results {
    guard result is Ok(trial) else { fail("expected a bound trial") }
    let probability = trial.state.probabilities()[1]
    assert_true((probability - [0.0, 0.5, 1.0][index]).abs() < 1.0e-12)
  }
  let single = simulator.simulate_sweep(circuit, (theta, pi))
  guard single is [Ok(trial)] else { fail("expected one bound trial") }
  assert_true((trial.state.probabilities()[1] - 1.0).abs() < 1.0e-12)
}

///|
test "density matrix run_sweep samples each parameter binding" {
  let q = @circuit.QubitId(0U)
  let theta = @circuit.Parameter::new("theta")
  let pi = 3.141592653589793
  let gate = @gate.Gate::standard(@gate.StandardGate::RY(theta.expr()))
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Gate(gate), [q]),
    @circuit.measure([q]),
  ])
  let simulator = @simulator.DensityMatrixSimulator::new(seed=0UL)
  let results = simulator.run_sweep(
    circuit,
    [Map([(theta, 0.0)]), Map([(theta, pi)])],
    repetitions=2,
  )
  guard results is [Ok(ground), Ok(excited)] else {
    fail("expected two successful trials")
  }
  assert_eq(ground.records.to_array(), [0, 0])
  assert_eq(excited.records.to_array(), [1, 1])
}
