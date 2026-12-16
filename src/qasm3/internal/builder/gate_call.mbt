///|
pub(all) struct Modifiers {
  inverse : Bool
  controls : Array[UInt32]
  repetitions : Int32
}

///|
pub(all) struct ResolvedCall {
  name : String
  gate : CircuitGate
  arguments : Array[NumericExpr]
  modifiers : Modifiers
  span : SourceRange
}

///|
pub(all) enum BodyCall {
  Apply(ResolvedCall, Array[Int32])
  Directive(Primitive, Array[Int32], SourceRange)
}

///|
pub(all) struct GateStep {
  op : Primitive
  operands : Array[Int32]
}

///|
pub(all) enum GateFormal {
  Qubit(Selection)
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
  params : Array[@circuit.ParamExpr],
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
      let values = []
      for arg in args {
        guard arg is Constant(x) else {
          for _ in 0..<mods.repetitions {
            plan.symbolic(call, args, targets)
          }
          return
        }
        values.push(x)
      }
      plan.reserve(mods.repetitions, call.span)
      let op = make(values).modified(targets.controls, targets.inverse) catch {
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
  args : Array[@circuit.ParamExpr],
  targets : GateTargets,
  depth : Int32,
) -> Unit raise BuildError {
  for i in 0..<body.length() {
    let child = body[if targets.inverse { body.length() - i - 1 } else { i }]
    match child {
      Apply(call, operands) =>
        plan.expand(call, args, targets.child(operands), depth)
      Directive(op, operands, span) => {
        plan.reserve(1, span)
        let offset = targets.controls.length()
        plan.steps.push({
          op,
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
    Barrier | Delay(_) => return self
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
      let angle = if inverse { -theta.value() } else { theta.value() }
      if controls.is_empty() {
        return Phase(@circuit.ParamExpr::constant(angle))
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

///|
/// Stores symbolic angles on axis rotations. Keep relative phases
/// when a gate is controlled, including controls added by a modifier.
fn GateExpansion::symbolic(
  plan : GateExpansion,
  call : ResolvedCall,
  args : Array[@circuit.ParamExpr],
  targets : GateTargets,
) -> Unit raise BuildError {
  let controls = if call.gate.qubits == 2 {
    targets.controls + [1U]
  } else {
    targets.controls
  }
  let rotations : Array[@gate.StandardGate] = []
  let two = @circuit.ParamExpr::constant(2)
  let phase = match call.name {
    "rx" | "crx" => {
      rotations.push(RX(args[0]))
      None
    }
    "ry" | "cry" => {
      rotations.push(RY(args[0]))
      None
    }
    "rz" | "crz" => {
      rotations.push(RZ(args[0]))
      None
    }
    "gphase" => Some(args[0])
    "p" | "phase" | "u1" | "cp" | "cphase" => {
      rotations.push(RZ(args[0]))
      Some(args[0] / two)
    }
    "U" | "cu" | "u2" | "u3" => {
      let (t, p, l) = if call.name == "u2" {
        (@circuit.ParamExpr::constant(@math.PI / 2), args[0], args[1])
      } else {
        (args[0], args[1], args[2])
      }
      rotations.push(RZ(l))
      rotations.push(RY(t))
      rotations.push(RZ(p))
      match call.name {
        "U" => Some((t + p + l) / two)
        "cu" => Some(args[3] + (p + l) / two)
        _ => None
      }
    }
    _ => raise Invalid(call.span, "unsupported symbolic gate")
  }
  let order = if targets.inverse { rotations.rev() } else { rotations }
  for gate in order {
    plan.rotation(gate, targets, controls, call.span)
  }
  if phase is Some(angle) {
    plan.relative_phase(angle, targets, controls, call.span)
  }
}

///|
fn GateExpansion::rotation(
  plan : GateExpansion,
  gate : @gate.StandardGate,
  targets : GateTargets,
  controls : Array[UInt32],
  span : SourceRange,
) -> Unit raise BuildError {
  plan.reserve(1, span)
  let op = Primitive::Unitary(@gate.Gate::standard(gate)).modified(
    controls,
    targets.inverse,
  ) catch {
    e => raise Invalid(span, @debug.to_string(e))
  }
  plan.steps.push({
    op,
    operands: targets.wires[:controls.length() + 1].to_owned(),
  })
}

///|
/// A phase on the active control state is an RZ on the last control
/// and half the phase on the remaining controls.
fn GateExpansion::relative_phase(
  plan : GateExpansion,
  angle : @circuit.ParamExpr,
  targets : GateTargets,
  controls : Array[UInt32],
  span : SourceRange,
) -> Unit raise BuildError {
  let mut phase = angle
  for i = controls.length() - 1; i >= 0; i = i - 1 {
    let rotation = if controls[i] == 1U { phase } else { -phase }
    plan.rotation(RZ(rotation), targets, controls[:i].to_owned(), span)
    phase = phase / @circuit.ParamExpr::constant(2)
  }
  plan.reserve(1, span)
  plan.steps.push({
    op: Phase(if targets.inverse { -phase } else { phase }),
    operands: [],
  })
}
