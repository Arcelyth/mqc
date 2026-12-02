///|
/// Execute circuits using a backend state implementation.
struct Simulator[S] {
  label : String
  initialize : (Array[UInt32]) -> S raise
}

///|
pub fn[S] Simulator::new(
  name : String,
  initialize : (Array[UInt32]) -> S raise,
) -> Simulator[S] {
  { label: name, initialize, }
}

///|
pub fn[S] Simulator::name(self : Simulator[S]) -> String {
  self.label
}

///|
pub fn[S : SimulationState, Q : @circuit.Qid] Simulator::simulate(
  self : Simulator[S],
  circuit : @circuit.Circuit[Q],
  initial_state? : S,
) -> TrialResult[S] raise {
  self.execute(circuit, initial_state?)
}

///|
/// Deliver a state snapshot after each instruction without retaining all steps.
pub fn[S : SimulationState, Q : @circuit.Qid] Simulator::simulate_steps(
  self : Simulator[S],
  circuit : @circuit.Circuit[Q],
  visit : (StepResult[S]) -> Unit raise,
  initial_state? : S,
) -> TrialResult[S] raise {
  self.execute(circuit, visit~, initial_state?)
}

///|
fn[S : SimulationState, Q : @circuit.Qid] Simulator::execute(
  self : Simulator[S],
  circuit : @circuit.Circuit[Q],
  visit? : (StepResult[S]) -> Unit raise,
  initial_state? : S,
) -> TrialResult[S] raise {
  let (shape, instructions) = simulation_input(circuit)
  self.execute_indexed(
    shape.to_array(),
    instructions[:],
    visit?,
    initial_state?,
  )
}

///|
fn[Q : @circuit.Qid] simulation_input(
  circuit : @circuit.Circuit[Q],
) -> (@maths.Shape, Array[@circuit.Instruction[Int32]]) raise @maths.ShapeError {
  let shape = @maths.Shape::new(circuit.dim())
  (shape, circuit.indexed_instructions())
}

///|
fn[S : SimulationState] Simulator::execute_indexed(
  self : Simulator[S],
  dim : Array[UInt32],
  instructions : ArrayView[@circuit.Instruction[Int32]],
  visit? : (StepResult[S]) -> Unit raise,
  initial_state? : S,
) -> TrialResult[S] raise {
  let state = match initial_state {
    Some(state) => state.copy()
    None => (self.initialize)(dim)
  }
  if state.dim() != dim {
    raise SimulatorError::RegisterMismatch
  }
  state.validate()

  let mut index = 0
  for instruction in instructions {
    state.apply(instruction)
    if visit is Some(callback) {
      state.validate()
      callback({ instruction_index: index, state: state.copy(), })
    }
    index += 1
  }
  state.validate()
  { state, records: state.records(), }
}

///|
/// Keep typed trials and errors in input order, continuing after failures.
pub fn[S : SimulationState, Q : @circuit.Qid] Simulator::simulate_batch(
  self : Simulator[S],
  circuits : Array[@circuit.Circuit[Q]],
) -> Array[Result[TrialResult[S], Error]] {
  circuits.map(fn(circuit) {
    Ok(self.simulate(circuit)) catch {
      error => Err(error)
    }
  })
}

///|
/// Simulate once per binding, returning trials and errors in sweep order.
pub fn[S : SimulationState, Q : @circuit.Qid] Simulator::simulate_sweep(
  self : Simulator[S],
  circuit : @circuit.Circuit[Q],
  sweep : &@circuit.Sweepable,
  initial_state? : S,
) -> Array[Result[TrialResult[S], Error]] {
  execute_sweep(circuit, sweep, bound => self.simulate(bound, initial_state?))
}

///|
fn[Q, R] execute_sweep(
  circuit : @circuit.Circuit[Q],
  sweep : &@circuit.Sweepable,
  execute : (@circuit.Circuit[Q]) -> R raise,
) -> Array[Result[R, Error]] {
  sweep
  .bindings()
  .map(bindings => {
    let bound = circuit.copy()
    try {
      bound.bind(bindings)
      Ok(execute(bound))
    } catch {
      error => Err(error)
    }
  })
  .collect()
}
