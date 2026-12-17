///|
/// The operation stored in an instruction. The instruction carries its operands.
pub(all) enum Operation[Q] {
  /// Preserve the order of operations on the listed wires across this point.
  Barrier
  /// All targets wait together for the same duration.
  Delay(Duration)
  Gate(@gate.Gate)
  /// A named gate call whose implementation is supplied outside the circuit.
  Opaque(String, ReadOnlyArray[Double])
  Channel(@qinfo.Channel)
  Measure(Measurement)
  ControlFlow(ControlFlow[Q])
  GlobalPhase(GlobalPhase)
}

///|
pub fn[Q] Operation::name(self : Operation[Q]) -> String {
  match self {
    Barrier => "barrier"
    Delay(_) => "delay"
    Gate(gate) => gate.name()
    Opaque(name, _) => name
    Channel(channel) => channel.name()
    Measure(_) => "Measure"
    ControlFlow(flow) => flow.name()
    GlobalPhase(_) => "global phase"
  }
}

///|
/// Return the gate of a direct unitary operation, including a bound phase.
pub fn[Q] Operation::gate(self : Operation[Q]) -> @gate.Gate? {
  match self {
    Gate(gate) => Some(gate)
    GlobalPhase(phase) => phase.gate()
    _ => None
  }
}

///|
fn[Q, R] Operation::map_wires(
  self : Operation[Q],
  map : (Q) -> R,
) -> Operation[R] {
  match self {
    Barrier => Barrier
    Delay(duration) => Delay(duration)
    Gate(gate) => Gate(gate)
    Opaque(name, arguments) => Opaque(name, arguments)
    Channel(channel) => Channel(channel)
    Measure(measurement) => Measure(measurement)
    GlobalPhase(phase) => GlobalPhase(phase)
    ControlFlow(flow) => ControlFlow(flow.map_wires(map))
  }
}

///|
fn[Q] Operation::assign_parameters(
  self : Operation[Q],
  bindings : Map[Parameter, ParamExpr],
) -> Operation[Q] raise {
  match self {
    Gate(gate) => Gate(gate.assign_parameters(bindings))
    GlobalPhase(phase) =>
      GlobalPhase(GlobalPhase::new(phase.angle.assign(bindings)))
    ControlFlow(flow) => ControlFlow(flow.assign_parameters(bindings))
    Barrier | Delay(_) | Opaque(_, _) | Channel(_) | Measure(_) => self
  }
}

///|
fn[Q] Operation::parameters(self : Operation[Q]) -> Array[String] {
  match self {
    ControlFlow(Box(block)) => block.names.copy()
    ControlFlow(IfElse(branch)) => branch.names.copy()
    ControlFlow(Switch(block)) => block.names.copy()
    ControlFlow(ForLoop(block)) => block.names.copy()
    ControlFlow(WhileLoop(block)) => block.names.copy()
    ControlFlow(Guarded(_, inner)) => inner.parameters()
    Gate(_) | GlobalPhase(_) => {
      let names = self.parameter_symbols().map(param => param.name())
      names.sort_by(String::lexical_compare)
      names
    }
    Barrier
    | Delay(_)
    | Opaque(_, _)
    | Channel(_)
    | Measure(_)
    | ControlFlow(Break | Continue) => []
  }
}

///|
fn[Q] Operation::collect_symbols(
  self : Operation[Q],
  symbols : Map[Parameter, Unit],
) -> Unit {
  match self {
    Gate(_) | GlobalPhase(_) =>
      for param in self.parameter_symbols() {
        symbols[param] = ()
      }
    ControlFlow(Guarded(_, inner)) => inner.collect_symbols(symbols)
    ControlFlow(Switch(block)) =>
      for instruction in block.instructions() {
        instruction.operation.collect_symbols(symbols)
      }
    ControlFlow(IfElse(branch)) => {
      for instruction in branch.on_true {
        instruction.operation.collect_symbols(symbols)
      }
      for instruction in branch.on_false {
        instruction.operation.collect_symbols(symbols)
      }
    }
    ControlFlow(ForLoop(block)) if block.count > 0 =>
      for instruction in block.body() {
        instruction.operation.collect_symbols(symbols)
      }
    ControlFlow(Box(block)) =>
      for instruction in block.body {
        instruction.operation.collect_symbols(symbols)
      }
    ControlFlow(WhileLoop(block)) if block.max_iterations > 0 =>
      for instruction in block.body {
        instruction.operation.collect_symbols(symbols)
      }
    _ => ()
  }
}

///|
fn[Q] Operation::parameter_symbols(self : Operation[Q]) -> Array[Parameter] {
  match self {
    Gate(gate) => gate.parameters()
    Barrier | Delay(_) | Opaque(_, _) | Channel(_) | Measure(_) => []
    GlobalPhase(phase) => phase.angle.parameters()
    ControlFlow(Guarded(_, inner)) => inner.parameter_symbols()
    ControlFlow(_) => {
      let symbols = Map([])
      self.collect_symbols(symbols)
      symbols.keys().collect()
    }
  }
}
