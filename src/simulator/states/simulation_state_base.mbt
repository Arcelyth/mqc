///|
/// Common data for backends that need randomness and measurement records.
struct SimulationStateBase {
  history : MeasurementHistory
  rng : @splitmix.RandomState
}

///|
pub fn SimulationStateBase::new(seed? : UInt64) -> SimulationStateBase {
  {
    rng: @splitmix.RandomState(
      seed=seed.unwrap_or_else(fn() { @random.Rand().uint64() }),
    ),
    history: MeasurementHistory::new(),
  }
}

///|
/// Copy the records and RNG position into independent storage.
pub fn SimulationStateBase::copy(
  self : SimulationStateBase,
) -> SimulationStateBase {
  { rng: self.rng.copy(), history: self.history.copy(), }
}

///|
/// Draw a uniform value in [0, 1).
pub fn SimulationStateBase::draw(self : SimulationStateBase) -> Double {
  self.rng.next_double()
}

///|
/// Append measured digits in target order.
pub fn SimulationStateBase::record(
  self : SimulationStateBase,
  digits : ArrayView[Int32],
  key? : String,
) -> Unit {
  self.history.append(digits, key?)
}

///|
/// Resolve chained guards in the order they were added. A missing key is an
/// error even when another guard would skip the operation.
fn SimulationStateBase::resolve(
  self : SimulationStateBase,
  operation : @circuit.Operation[Int32],
) -> @circuit.Operation[Int32]? raise @circuit.CircuitError {
  if operation is (Barrier | Delay(_)) {
    return None
  }
  guard operation is ControlFlow(Guarded(condition, child)) else {
    return Some(operation)
  }
  let inner = self.resolve(child)
  if condition.evaluate(self.history) {
    inner
  } else {
    None
  }
}

///|
/// Return an independent Array3 with axes (shot, occurrence, measured digit).
/// A single execution has shape (1, 1, digit count), including (1, 1, 0).
pub fn SimulationStateBase::records(
  self : SimulationStateBase,
) -> @maths.Array3[Int32] {
  self.history.to_array3()
}

///|
pub impl @circuit.MeasurementRecord for SimulationStateBase with fn latest(
  self,
  key,
) {
  @circuit.MeasurementRecord::latest(self.history, key)
}

///|
pub extend SimulationStateBase with @circuit.MeasurementRecord::{latest}

///|
/// A branch passes a jump up to the nearest loop. Pad the skipped part of
/// this body so that the next iteration starts in its own record columns.
fn SimulationStateBase::run_body(
  self : SimulationStateBase,
  body : Iter[@circuit.Instruction[Int32]],
  apply : (@circuit.Instruction[Int32]) -> Unit raise,
) -> @circuit.ControlFlow[Int32]? raise {
  for child in body {
    let jump = match child.operation() {
      ControlFlow(Break) => Some(@circuit.ControlFlow::Break)
      ControlFlow(Continue) => Some(@circuit.ControlFlow::Continue)
      ControlFlow(Box(block)) => self.run_body(block.body(), apply)
      ControlFlow(IfElse(branch)) =>
        self.run_branch(
          branch.select(self.history),
          child.record_width(),
          apply,
        )
      ControlFlow(Switch(block)) =>
        self.run_branch(block.select(self.history), child.record_width(), apply)
      _ => {
        apply(child)
        None
      }
    }
    if jump is Some(_) {
      for skipped in body {
        self.history.pad(self.history.digits.length(), skipped.record_width())
      }
      return jump
    }
  }
  None
}

///|
/// Reserve the full branch width even when a jump ends the selected body early.
fn SimulationStateBase::run_branch(
  self : SimulationStateBase,
  body : Iter[@circuit.Instruction[Int32]],
  width : Int32,
  apply : (@circuit.Instruction[Int32]) -> Unit raise,
) -> @circuit.ControlFlow[Int32]? raise {
  let start = self.history.digits.length()
  let jump = self.run_body(body, apply)
  self.history.pad(start, width)
  jump
}

///|
fn SimulationStateBase::dispatch(
  self : SimulationStateBase,
  instruction : @circuit.Instruction[Int32],
  apply : (@circuit.Instruction[Int32]) -> Unit raise,
) -> @circuit.Operation[Int32]? raise {
  let start = self.history.digits.length()
  match instruction.operation() {
    ControlFlow(Box(block)) =>
      if self.run_body(block.body(), apply) is Some(_) {
        raise StateError::InvalidState("loop jump outside a loop")
      }
    ControlFlow(ForLoop(block)) =>
      for i in 0..<block.count() {
        if self.run_body(block.iteration(i), apply) is Some(Break) {
          break
        }
      }
    ControlFlow(WhileLoop(block)) => {
      let mut iterations = 0
      while block.condition().evaluate(self.history) {
        if iterations == block.max_iterations() {
          raise StateError::IterationLimit(iterations)
        }
        iterations += 1
        if self.run_body(block.body(), apply) is Some(Break) {
          break
        }
      }
    }
    ControlFlow(Switch(block)) =>
      if self.run_body(block.select(self.history), apply) is Some(_) {
        raise StateError::InvalidState("loop jump outside a loop")
      }
    ControlFlow(IfElse(branch)) =>
      if self.run_body(branch.select(self.history), apply) is Some(_) {
        raise StateError::InvalidState("loop jump outside a loop")
      }
    ControlFlow(Break | Continue) =>
      raise StateError::InvalidState("loop jump outside a loop")
    operation => return self.resolve(operation)
  }
  self.history.pad(start, instruction.record_width())
  None
}
