///|
pub(all) enum ControlFlow[Q] {
  Guarded(&Condition, Operation[Q])
  IfElse(IfElse[Q])
  ForLoop(ForLoop[Q])
  WhileLoop(WhileLoop[Q])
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
/// A counted loop captures its body at construction. 
struct ForLoop[Q] {
  count : Int32
  body : Array[Instruction[Q]]
  names : Array[String]
  width : Int32
}

///|
pub fn[Q] ForLoop::count(self : ForLoop[Q]) -> Int32 {
  self.count
}

///|
/// Iterate over the instructions of one iteration.
pub fn[Q] ForLoop::body(self : ForLoop[Q]) -> Iter[Instruction[Q]] {
  self.body.iter()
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
    Guarded(condition, inner) => inner.name() + " when " + condition.name()
    IfElse(_) => "if_else"
    ForLoop(_) => "for_loop"
    WhileLoop(_) => "while_loop"
  }
}

///|
fn[Q, R] ControlFlow::map_wires(
  self : ControlFlow[Q],
  map : (Q) -> R,
) -> ControlFlow[R] {
  match self {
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
      let body = assign_instructions(block.body, bindings)
      let names = if block.count > 0 {
        instruction_parameter_names(body.iter())
      } else {
        []
      }
      ForLoop({ ..block, body, names, })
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
