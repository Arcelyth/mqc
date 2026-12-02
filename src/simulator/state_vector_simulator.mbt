///|
struct StateVectorSimulator {
  random : @random.Rand
  engine : Simulator[StateVectorState]
}

///|
pub fn StateVectorSimulator::new(seed? : UInt64) -> StateVectorSimulator {
  let random = simulator_random(seed)
  {
    random,
    engine: Simulator::new("statevector", shape => {
      @states.StateVectorState::new(shape, seed=random.uint64())
    }),
  }
}

///|
pub fn StateVectorSimulator::simulator(
  self : StateVectorSimulator,
) -> Simulator[StateVectorState] {
  self.engine
}

///|
pub fn StateVectorSimulator::name(self : StateVectorSimulator) -> String {
  self.engine.name()
}

///|
pub fn[Q : @circuit.Qid] StateVectorSimulator::simulate(
  self : StateVectorSimulator,
  circuit : @circuit.Circuit[Q],
  initial_state? : StateVectorState,
) -> TrialResult[StateVectorState] raise {
  self.engine.simulate(circuit, initial_state?)
}

///|
pub fn[Q : @circuit.Qid] StateVectorSimulator::simulate_steps(
  self : StateVectorSimulator,
  circuit : @circuit.Circuit[Q],
  visit : (StepResult[StateVectorState]) -> Unit raise,
  initial_state? : StateVectorState,
) -> TrialResult[StateVectorState] raise {
  self.engine.simulate_steps(circuit, visit, initial_state?)
}

///|
pub fn[Q : @circuit.Qid] StateVectorSimulator::simulate_batch(
  self : StateVectorSimulator,
  circuits : Array[@circuit.Circuit[Q]],
) -> Array[Result[TrialResult[StateVectorState], Error]] {
  self.engine.simulate_batch(circuits)
}

///|
pub fn[Q : @circuit.Qid] StateVectorSimulator::simulate_sweep(
  self : StateVectorSimulator,
  circuit : @circuit.Circuit[Q],
  sweep : &@circuit.Sweepable,
  initial_state? : StateVectorState,
) -> Array[Result[TrialResult[StateVectorState], Error]] {
  self.engine.simulate_sweep(circuit, sweep, initial_state?)
}

///|
pub impl Sampler for StateVectorSimulator with fn run(
  self,
  circuit,
  repetitions?,
) -> SamplerResult raise {
  let repetitions = repetitions.unwrap_or(1)
  let (shape, instructions) = simulation_input(circuit)
  match sampling_plan(instructions[:], repetitions, sample_channels=true) {
    Terminal(targets, layout) =>
      sample_terminal(
        @states.evolve_indexed(shape.to_array(), instructions[:]).probabilities(),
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
        StateVectorState::measurement_layout,
      )
  }
}

///|
pub extend StateVectorSimulator with Sampler::{run, run_sweep}
