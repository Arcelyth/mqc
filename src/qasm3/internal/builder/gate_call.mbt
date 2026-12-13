///|
pub(all) struct Modifiers {
  inverse : Bool
  controls : Array[UInt32]
  repetitions : Int32
}

///|
pub(all) struct ResolvedCall {
  gate : CircuitGate
  arguments : Array[NumericExpr]
  modifiers : Modifiers
  span : SourceRange
}

///|
pub(all) enum BodyCall {
  Apply(ResolvedCall, Array[Int32])
  Barrier(Array[Int32], SourceRange)
}

///|
pub(all) struct GateStep {
  op : Primitive
  operands : Array[Int32]
}

///|
pub(all) enum GateFormal {
  Qubit(Int32)
  Angle(Int32)
}

///|
priv struct GateTargets {
  wires : Array[Int32]
  controls : Array[UInt32]
  inverse : Bool
}

///|
fn GateTargets::child(
  self : GateTargets,
  indices : Array[Int32],
) -> GateTargets {
  let n = self.controls.length()
  let wires = self.wires[:n].to_owned()
  for i in indices {
    wires.push(self.wires[n + i])
  }
  { ..self, wires, }
}

///|
priv struct GateExpansion {
  budget : Budget
  steps : Array[GateStep]
  lanes : Int32
}

///|
fn GateExpansion::expand(
  plan : GateExpansion,
  call : ResolvedCall,
  params : Array[Double],
  parent : GateTargets,
  depth : Int32,
) -> Unit raise BuildError {
  guard depth < 128 else {
    raise Invalid(call.span, "gate expansion is too deeply nested")
  }
  let args = call.arguments.map(e => e.eval(params).value)
  let mods = call.modifiers
  let targets = {
    ..parent,
    controls: parent.controls + mods.controls,
    inverse: parent.inverse != mods.inverse,
  }
  if mods.repetitions == 0 {
    plan.budget.reserve(plan.lanes, call.span)
    return
  }
  match call.gate.body {
    Native(make) => {
      plan.reserve(mods.repetitions, call.span)
      let op = make(args).modified(targets.controls, targets.inverse) catch {
        e => raise Invalid(call.span, @debug.to_string(e))
      }
      for _ in 0..<mods.repetitions {
        plan.steps.push({ op, operands: targets.wires, })
      }
    }
    Defined([]) => plan.reserve(mods.repetitions, call.span)
    Defined(body) =>
      for _ in 0..<mods.repetitions {
        plan.expand_body(body, args, targets, depth + 1)
      }
  }
}

///|
fn GateExpansion::reserve(
  plan : GateExpansion,
  repetitions : Int32,
  span : SourceRange,
) -> Unit raise BuildError {
  guard repetitions <= plan.budget.remaining / plan.lanes else {
    raise Invalid(span, "circuit expansion limit exceeded")
  }
  plan.budget.reserve(plan.lanes * repetitions, span)
}

///|
fn GateExpansion::expand_body(
  plan : GateExpansion,
  body : Array[BodyCall],
  args : Array[Double],
  targets : GateTargets,
  depth : Int32,
) -> Unit raise BuildError {
  for i in 0..<body.length() {
    let child = body[if targets.inverse { body.length() - i - 1 } else { i }]
    match child {
      Apply(call, operands) =>
        plan.expand(call, args, targets.child(operands), depth)
      Barrier(operands, span) => {
        plan.reserve(1, span)
        let offset = targets.controls.length()
        plan.steps.push({
          op: Barrier,
          operands: operands.map(i => targets.wires[offset + i]),
        })
      }
    }
  }
}

///|
fn Primitive::modified(
  self : Primitive,
  controls : Array[UInt32],
  inverse : Bool,
) -> Primitive raise {
  let gate = match self {
    Barrier => return Barrier
    PhasedU(g, phase) => {
      let gate = if inverse { g.inverse() } else { g }
      let angle = if inverse { -phase } else { phase }
      if controls.is_empty() {
        return PhasedU(gate, angle)
      }
      let factor = @maths.Complex::exp_i(angle)
      let data = gate.matrix().to_array().map(z => factor * z)
      @gate.Gate::unitary("U", [2U], data)
    }
    Phase(theta) => {
      let angle = if inverse { -theta } else { theta }
      if controls.is_empty() {
        return Phase(angle)
      }
      @gate.Gate::diagonal("gphase", [], [@maths.Complex::exp_i(angle)])
    }
    Unitary(g) => if inverse { g.adjoint() } else { g }
  }
  if controls.is_empty() {
    return Unitary(gate)
  }
  Unitary(
    gate.controlled(
      control_dimensions=Array::make(controls.length(), 2U),
      control_values=controls,
    ),
  )
}

///|
pub fn ResolvedCall::expand(
  call : ResolvedCall,
  lanes : Int32,
  budget : Budget,
) -> Array[GateStep] raise BuildError {
  let plan : GateExpansion = { budget, steps: [], lanes, }
  let wires = Array::makei(
    call.gate.qubits + call.modifiers.controls.length(),
    i => i,
  )
  plan.expand(call, [], { wires, controls: [], inverse: false, }, 0)
  plan.steps
}

///|
pub fn distinct(
  ids : Array[Int32],
  span : SourceRange,
) -> Unit raise BuildError {
  let seen = Map([])
  for id in ids {
    guard !seen.contains(id) else {
      raise Invalid(span, "gate operands must refer to distinct qubits")
    }
    seen[id] = ()
  }
}
