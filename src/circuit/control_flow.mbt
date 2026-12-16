///|
pub(all) enum ControlFlow[Q] {
  Break
  Continue
  Guarded(&Condition, Operation[Q])
  IfElse(IfElse[Q])
  ForLoop(ForLoop[Q])
  WhileLoop(WhileLoop[Q])
  Box(Box[Q])
}

///|
/// A group of instructions that executes once within a timing boundary.
struct Box[Q] {
  duration : Duration?
  body : Array[Instruction[Q]]
  names : Array[String]
  width : Int32
}

///|
/// The requested duration, if one was specified.
pub fn[Q] Box::duration(self : Box[Q]) -> Duration? {
  self.duration
}

///|
/// Iterate over the captured instructions in execution order.
pub fn[Q] Box::body(self : Box[Q]) -> Iter[Instruction[Q]] {
  self.body.iter()
}

///|
/// A classical condition and the two instruction sequences it selects between.
/// The branch bodies capture the circuits as they were when if_else was called.
struct IfElse[Q] {
  condition : &Condition
  on_true : Array[Instruction[Q]]
  on_false : Array[Instruction[Q]]
  names : Array[String]
  width : Int32
}

///|
/// Evaluate the condition once and iterate the selected arm in circuit order.
pub fn[Q] IfElse::select(
  self : IfElse[Q],
  record : &MeasurementRecord,
) -> Iter[Instruction[Q]] raise CircuitError {
  if self.condition.evaluate(record) {
    self.on_true.iter()
  } else {
    self.on_false.iter()
  }
}

///|
pub fn[Q] IfElse::condition(self : IfElse[Q]) -> &Condition {
  self.condition
}

///|
pub fn[Q] IfElse::on_true(self : IfElse[Q]) -> Iter[Instruction[Q]] {
  self.on_true.iter()
}

///|
pub fn[Q] IfElse::on_false(self : IfElse[Q]) -> Iter[Instruction[Q]] {
  self.on_false.iter()
}

///|
/// A counted loop stores one shared body or one body for each index.
struct ForLoop[Q] {
  count : Int32
  bodies : Array[Array[Instruction[Q]]]
  names : Array[String]
  width : Int32
}

///|
pub fn[Q] ForLoop::count(self : ForLoop[Q]) -> Int32 {
  self.count
}

///|
/// Visit each stored body once. A repeated body is stored only once.
pub fn[Q] ForLoop::body(self : ForLoop[Q]) -> Iter[Instruction[Q]] {
  self.bodies.iter().flat_map(body => body.iter())
}

///|
/// A uniform loop uses the same instructions for every iteration.
pub fn[Q] ForLoop::is_uniform(self : ForLoop[Q]) -> Bool {
  self.bodies.length() == 1
}

///|
/// Return the instructions for a zero-based iteration.
pub fn[Q] ForLoop::iteration(
  self : ForLoop[Q],
  i : Int32,
) -> Iter[Instruction[Q]] {
  guard i >= 0 && i < self.count else { return Iter::empty() }
  self.bodies[if self.is_uniform() { 0 } else { i }].iter()
}

///|
/// A measurement-controlled loop captures its body once. The iteration bound
/// determines how many measurement columns the loop reserves in each shot.
struct WhileLoop[Q] {
  condition : &Condition
  max_iterations : Int32
  body : Array[Instruction[Q]]
  names : Array[String]
  width : Int32
}

///|
pub fn[Q] WhileLoop::condition(self : WhileLoop[Q]) -> &Condition {
  self.condition
}

///|
pub fn[Q] WhileLoop::max_iterations(self : WhileLoop[Q]) -> Int32 {
  self.max_iterations
}

///|
/// Iterate over one copy of the body in execution order.
pub fn[Q] WhileLoop::body(self : WhileLoop[Q]) -> Iter[Instruction[Q]] {
  self.body.iter()
}

///|
pub fn[Q] ControlFlow::name(self : ControlFlow[Q]) -> String {
  match self {
    Break => "break"
    Continue => "continue"
    Guarded(condition, inner) => inner.name() + " when " + condition.name()
    IfElse(_) => "if_else"
    ForLoop(_) => "for_loop"
    WhileLoop(_) => "while_loop"
    Box(_) => "box"
  }
}

///|
fn[Q, R] ControlFlow::map_wires(
  self : ControlFlow[Q],
  map : (Q) -> R,
) -> ControlFlow[R] {
  match self {
    Break => Break
    Continue => Continue
    Guarded(condition, inner) => Guarded(condition, inner.map_wires(map))
    IfElse(branch) =>
      IfElse({
        condition: branch.condition,
        on_true: map_instructions(branch.on_true, map),
        on_false: map_instructions(branch.on_false, map),
        names: branch.names,
        width: branch.width,
      })
    ForLoop(block) =>
      ForLoop({
        count: block.count,
        bodies: block.bodies.map(body => map_instructions(body, map)),
        names: block.names,
        width: block.width,
      })
    Box(block) =>
      Box({
        duration: block.duration,
        body: map_instructions(block.body, map),
        names: block.names,
        width: block.width,
      })
    WhileLoop(block) =>
      WhileLoop({
        condition: block.condition,
        max_iterations: block.max_iterations,
        body: map_instructions(block.body, map),
        names: block.names,
        width: block.width,
      })
  }
}

///|
fn[Q] ControlFlow::assign_parameters(
  self : ControlFlow[Q],
  bindings : Map[Parameter, ParamExpr],
) -> ControlFlow[Q] raise {
  match self {
    Break | Continue => self
    Guarded(condition, inner) =>
      Guarded(condition, inner.assign_parameters(bindings))
    IfElse(branch) => {
      let on_true = assign_instructions(branch.on_true, bindings)
      let on_false = assign_instructions(branch.on_false, bindings)
      let names = instruction_parameter_names(
        on_true.iter().concat(on_false.iter()),
      )
      IfElse({ ..branch, on_true, on_false, names, })
    }
    ForLoop(block) => {
      let bodies = block.bodies.map(body => assign_instructions(body, bindings))
      let names = if block.count > 0 {
        instruction_parameter_names(bodies.iter().flat_map(body => body.iter()))
      } else {
        []
      }
      ForLoop({ ..block, bodies, names, })
    }
    Box(block) => {
      let body = assign_instructions(block.body, bindings)
      Box({ ..block, body, names: instruction_parameter_names(body.iter()), })
    }
    WhileLoop(block) => {
      let body = assign_instructions(block.body, bindings)
      let names = if block.max_iterations > 0 {
        instruction_parameter_names(body.iter())
      } else {
        []
      }
      WhileLoop({ ..block, body, names, })
    }
  }
}
