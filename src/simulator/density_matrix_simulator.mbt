///|
struct DensityMatrixSimulator {
  random : @random.Rand
  engine : Simulator[DensityMatrixState]
}

///|
pub fn DensityMatrixSimulator::new(seed? : UInt64) -> DensityMatrixSimulator {
  let random = simulator_random(seed)
  {
    random,
    engine: Simulator::new("densitymatrix", dimensions => {
      DensityMatrixState::new(dimensions, seed=random.uint64())
    }),
  }
}

///|
pub fn DensityMatrixSimulator::simulator(
  self : DensityMatrixSimulator,
) -> Simulator[DensityMatrixState] {
  self.engine
}

///|
pub fn DensityMatrixSimulator::name(self : DensityMatrixSimulator) -> String {
  self.engine.name()
}

///|
/// Execute one trial, optionally starting from a copy of a supplied mixed state.
pub fn[Q : @circuit.Qid] DensityMatrixSimulator::simulate(
  self : DensityMatrixSimulator,
  circuit : @circuit.Circuit[Q],
  initial_state? : DensityMatrixState,
) -> TrialResult[DensityMatrixState] raise {
  self.engine.simulate(circuit, initial_state?)
}

///|
pub fn[Q : @circuit.Qid] DensityMatrixSimulator::simulate_steps(
  self : DensityMatrixSimulator,
  circuit : @circuit.Circuit[Q],
  visit : (StepResult[DensityMatrixState]) -> Unit raise,
  initial_state? : DensityMatrixState,
) -> TrialResult[DensityMatrixState] raise {
  self.engine.simulate_steps(circuit, visit, initial_state?)
}

///|
pub fn[Q : @circuit.Qid] DensityMatrixSimulator::simulate_batch(
  self : DensityMatrixSimulator,
  circuits : Array[@circuit.Circuit[Q]],
) -> Array[Result[TrialResult[DensityMatrixState], Error]] {
  self.engine.simulate_batch(circuits)
}

///|
pub fn[Q : @circuit.Qid] DensityMatrixSimulator::simulate_sweep(
  self : DensityMatrixSimulator,
  circuit : @circuit.Circuit[Q],
  sweep : &@circuit.Sweepable,
  initial_state? : DensityMatrixState,
) -> Array[Result[TrialResult[DensityMatrixState], Error]] {
  self.engine.simulate_sweep(circuit, sweep, initial_state?)
}

///|
/// Terminal measurements reuse one final distribution. Other circuits run once per shot.
pub impl Sampler for DensityMatrixSimulator with fn run(
  self,
  circuit,
  repetitions?,
) -> SamplerResult raise {
  let repetitions = repetitions.unwrap_or(1)
  let (shape, instructions) = simulation_input(circuit)
  match sampling_plan(instructions[:], repetitions) {
    Terminal(targets, layout) =>
      sample_terminal(
        density_terminal_probabilities(shape.to_array(), instructions[:]),
        shape,
        targets,
        layout,
        repetitions,
        self.random,
      )
    Shots(width) =>
      sample_shots(
        self.engine,
        shape.to_array(),
        instructions[:],
        repetitions,
        width,
        DensityMatrixState::measurement_layout,
      )
  }
}

///|
/// Evolve the density matrix without collapsing terminal measurements or drawing randomness.
fn density_terminal_probabilities(
  dimensions : Array[UInt32],
  instructions : ArrayView[@circuit.Instruction[Int32]],
) -> Array[Double] raise {
  let state = DensityMatrixState::new(dimensions, seed=0UL)
  for
    instruction in @circuit.expand_counted_loops(
      instructions.iter(),
      expand_boxes=true,
    ) {
    if !(instruction.operation() is Measure(_)) {
      state.apply(instruction)
    }
  }
  state.validate()
  state.probabilities()
}

///|
pub extend DensityMatrixSimulator with Sampler::{run, run_sweep}
