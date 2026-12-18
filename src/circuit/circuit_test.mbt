///|
test "circuit discovers wires and compiles targets in operation order" {
  let a = @circuit.QuditId::new(0U, 2U)
  let b = @circuit.QuditId::new(1U, 3U)
  let c = @circuit.QuditId::new(2U, 2U)
  let circuit = @circuit.Circuit::from_op([
    @circuit.measure([b, a], key="first"),
  ])
  let copy = circuit.copy()
  circuit.append(@circuit.measure([c, b], key="second"))
  circuit.extend_ops([@circuit.measure([a], key="third")])
  let qids = circuit.qids()
  qids[0] = c
  assert_eq(circuit.qids(), [b, a, c])
  assert_eq(circuit.dim(), [3U, 2U, 2U])
  assert_eq(circuit.index_of(a), Some(1))
  assert_eq(circuit.index_of(c), Some(2))
  assert_eq(copy.qids(), [b, a])
  assert_eq(copy.index_of(c), None)
  assert_eq(copy.length(), 1)

  let keys = []
  for operation in circuit.operations() {
    guard operation.operation() is Measure(measurement) else {
      fail("expected a measurement")
    }
    keys.push(measurement.key())
  }
  assert_eq(keys, ["first", "second", "third"])
  let targets = []
  for instruction in circuit.indexed_instructions() {
    targets.push(instruction.targets())
  }
  assert_eq(targets, [[0, 1], [2, 0], [1]])
}

///|
test "circuit rejects duplicate wire IDs" {
  let q = @circuit.QubitId(0U)
  let result = Ok(@circuit.Circuit::new([q, q])) catch { error => Err(error) }
  assert_true(result is Err(@circuit.CircuitError::DuplicateQid(1)))
}

///|
test "appending preserves captured loop bodies and existing iterators" {
  let q = @circuit.QubitId(0U)
  let measurement = @circuit.measure([q])
  let body = @circuit.Circuit::from_op([measurement])
  let instructions = body.instructions()
  let circuit = @circuit.Circuit::new([])
  circuit.for_loop(2, body)
  body.append(measurement)
  assert_eq(instructions.collect().length(), 1)
  assert_eq(
    @circuit.expand_counted_loops(circuit.indexed_instructions().iter())
    .collect()
    .length(),
    2,
  )
}

///|
test "concatenation retains idle wires and remapping preserves local target positions" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let c = @circuit.QubitId(2U)
  let left = @circuit.Circuit::new([b, a])
  left.append(@circuit.measure([a], key="left"))
  let right = @circuit.Circuit::new([c, b])
  right.append(@circuit.measure([b], key="right"))
  let joined = left.concat(right)
  assert_eq(joined.qids(), [b, a, c])
  assert_eq(left.length(), 1)
  assert_eq(right.length(), 1)

  let mut calls = 0
  let mapped = joined.remap(fn(q) {
    calls += 1
    @circuit.QubitId(q.0 + 10U)
  })
  assert_eq(calls, 3)
  assert_eq(mapped.dim(), [2U, 2U, 2U])
  let targets = []
  for instruction in mapped.indexed_instructions() {
    targets.push(instruction.targets())
  }
  assert_eq(targets, [[1], [0]])
  let duplicate = Ok(joined.remap(fn(_) { a })) catch { error => Err(error) }
  assert_true(duplicate is Err(@circuit.CircuitError::DuplicateQid(_)))

  let measured_adjoint = Ok(joined.adjoint()) catch { error => Err(error) }
  assert_true(measured_adjoint is Err(@circuit.CircuitError::InvalidGate(_)))
  joined.append(@circuit.measure([c], key="later"))
  assert_eq(mapped.length(), 2)
}

///|
test "circuit tracks global phase and captured instructions across concat and binding" {
  let q = @circuit.QubitId(0U)
  let a = @circuit.Clbit(0U)
  let b = @circuit.Clbit(1U)
  let theta = @circuit.Parameter::new("theta")
  let first = @circuit.Circuit::new([q], clbits=[a])
  first.set_global_phase(theta.expr())
  first.for_loop(0, @circuit.Circuit::new([]))
  let body = @circuit.Circuit::new([q], clbits=[b])
  body.set_global_phase(theta.expr() + @circuit.ParamExpr::constant(0.25))
  let second = @circuit.Circuit::new([q], clbits=[a])
  second.for_loop(2, body)
  let circuit = first.concat(second)
  let original = circuit.copy()
  assert_eq(circuit.clbits(), [a, b])
  assert_eq(circuit.clbit_index(b), Some(1))
  assert_eq(circuit.get_parameter("theta"), Some(theta))

  let same_name = @circuit.Parameter::new("theta")
  let result = Ok(circuit.set_global_phase(same_name.expr())) catch {
    error => Err(error)
  }
  assert_true(result is Err(@circuit.ParameterError::NameConflict("theta")))
  assert_eq(circuit.parameters(), [theta])

  circuit.bind(Map([(theta, 0.5)]))
  assert_eq(circuit.global_phase().value(), 0.5)
  assert_eq(circuit.parameters(), [])
  assert_eq(original.parameters(), [theta])
  let instructions = @circuit.expand_counted_loops(
    circuit.indexed_instructions().iter(),
  ).collect()
  assert_eq(instructions.length(), 3)
  let angles = [0.5, 0.75, 0.75]
  for i, instruction in instructions {
    guard instruction.gate() is Some(gate) else {
      fail("expected a bound phase operation")
    }
    assert_eq(instruction.targets(), [])
    guard gate is Monomial(phases~, ..) else { fail("expected a scalar phase") }
    assert_true((phases[0] - @maths.Complex::exp_i(angles[i])).abs() < 1.0e-12)
  }
}

///|
test "a captured instruction carries its block operands into another circuit" {
  let idle = @circuit.QubitId(9U)
  let q = @circuit.QubitId(3U)
  let bit = @circuit.ClbitId(8U)
  let body = @circuit.Circuit::new([idle, q], clbits=[bit])
  body.append(
    @circuit.Instruction::new(@circuit.measure([q]).operation(), [q], clbits=[
      bit,
    ]),
  )
  let circuit = @circuit.Circuit::new([])
  circuit.for_loop(2, body)
  let copy = @circuit.Circuit::from_op(circuit.instructions().collect())
  assert_eq(copy.qids(), [idle, q])
  assert_eq(copy.clbits(), [bit])
  for
    instruction in @circuit.expand_counted_loops(
      copy.indexed_instructions().iter(),
    ) {
    assert_eq(instruction.targets(), [1])
    assert_eq(instruction.clbits(), [bit])
  }
}

///|
test "RX, RY, and RZ binding parameters" {
  let q = @circuit.QubitId(0U)
  let theta = @circuit.Parameter::new("theta")
  let offset = @circuit.Parameter::new("offset")
  let rotations : Array[@gate.StandardGate] = [
    RX(offset.expr()),
    RY(theta.expr() + offset.expr()),
    RZ(theta.expr()),
    RX(0),
  ]
  let circuit = @circuit.Circuit::from_op(
    rotations.map(gate => {
      @circuit.Instruction::new(Gate(@gate.Gate::standard(gate)), [q])
    }),
  )

  circuit.bind((offset, 0.25))
  assert_eq(circuit.parameters(), [theta])
  circuit.bind(Map([(theta, 0.5)]))
  assert_eq(circuit.parameters(), [])

  let expected : Array[@gate.StandardGate] = [
    RX(0.25),
    RY(0.75),
    RZ(0.5),
    RX(0),
  ]
  for (instruction, gate) in circuit.instructions().zip(expected.iter()) {
    guard instruction.gate() is Some(Standard(actual)) else {
      fail("expected a standard gate")
    }
    assert_eq(actual, gate)
    assert_eq(instruction.targets(), [q])
  }
}

///|
test "box captures the body and preserves its duration through binding and remapping" {
  let q = @circuit.QubitId(2U)
  let theta = @circuit.Parameter::new("theta")
  let gate = @gate.Gate::standard(RX(theta.expr()))
  let body = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Gate(gate), [q]),
  ])
  let circuit = @circuit.Circuit::new([])
  circuit.box(body, duration=Ns(10.0))
  body.append(@circuit.measure([q]))
  assert_eq(circuit.parameters(), [theta])
  circuit.bind((theta, 0.25))
  let mapped = circuit.remap(_ => @circuit.QubitId(7U)).adjoint()
  guard mapped.instructions().next().unwrap().operation()
    is ControlFlow(Box(block)) else {
    fail("expected box")
  }
  assert_eq(block.duration(), Some(Ns(10.0)))
  guard block.body().collect() is [inst] &&
    inst.gate() is Some(Standard(RX(angle))) else {
    fail("expected one bound rotation")
  }
  assert_eq(angle.to_angle(), -0.25)
  assert_eq(inst.targets(), [@circuit.QubitId(7U)])
}

///|
test "switch rejects empty cases and repeated labels before modifying the circuit" {
  let circuit = @circuit.Circuit::new([@circuit.QubitId(0U)])
  let body = @circuit.Circuit::new([@circuit.QubitId(1U)])
  for groups in [[], [[]], [[2, 2]], [[0, 1], [1]]] {
    let cases = groups.map(labels => (labels, body))
    let result = Ok(circuit.switch(@circuit.IntExpr::Measurement("m"), cases)) catch {
      e => Err(e)
    }
    assert_true(result is Err(@circuit.CircuitError::InvalidCondition(_)))
  }
  assert_eq(circuit.length(), 0)
  assert_eq(circuit.qids(), [@circuit.QubitId(0U)])
}

///|
test "switch captures labels and binds parameters across cases and default" {
  let q = @circuit.QubitId(0U)
  let other = @circuit.QubitId(1U)
  let theta = @circuit.Parameter::new("theta")
  let rotation = @gate.Gate::standard(RX(theta.expr()))
  let body = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Gate(rotation), [q]),
  ])
  let phi = @circuit.Parameter::new("phi")
  let fallback = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Gate(@gate.Gate::standard(RY(phi.expr()))), [
      other,
    ]),
  ])
  let labels = [-1, 2]
  let circuit = @circuit.Circuit::new([])
  circuit.switch(
    @circuit.IntExpr::Measurement("m"),
    [(labels, body)],
    default=fallback,
  )
  labels[0] = 3
  body.append(@circuit.measure([other]))
  assert_eq(circuit.qids(), [q, other])
  assert_eq(circuit.parameters(), [phi, theta])
  circuit.bind(Map([(theta, 0.5), (phi, 0.25)]))
  let mapped = circuit.remap(wire => if wire == q { other } else { q })
  guard mapped.instructions().next().unwrap().operation()
    is ControlFlow(Switch(block)) else {
    fail("expected switch")
  }
  let (values, ops) = block.cases().next().unwrap()
  assert_eq(values[:].to_owned(), [-1, 2])
  guard ops.collect() is [inst] && inst.gate() is Some(Standard(RX(angle))) else {
    fail("expected one rotation")
  }
  assert_eq(angle.to_angle(), 0.5)
  assert_eq(inst.targets(), [other])
  let default = block.default().unwrap().next().unwrap()
  guard default.gate() is Some(Standard(RY(bound))) else {
    fail("expected default rotation")
  }
  assert_eq(bound.to_angle(), 0.25)
  assert_eq(default.targets(), [q])
}

///|
test "decompose respects the requested depth and leaves the source unchanged" {
  let a = @circuit.QubitId(7U)
  let b = @circuit.QubitId(2U)
  let cz = @circuit.Instruction::new(Gate(@gate.Gate::standard(CZ)), [a, b])
  let circuit = @circuit.Circuit::from_op([cz])
  let zero = circuit.decompose(reps=0)
  zero.append(cz)
  assert_eq(circuit.length(), 1)
  let first = circuit.decompose()
  assert_eq(first.instructions().map(i => i.operation().name()).collect(), [
    "h", "cx", "h",
  ])
  let second = circuit.decompose(reps=2)
  assert_eq(second.instructions().map(i => i.operation().name()).collect(), [
    "u", "cx", "u",
  ])
  assert_eq(second.instructions().map(i => i.targets()).collect(), [
    [b],
    [a, b],
    [b],
  ])
  let invalid = Ok(circuit.decompose(reps=-1)) catch { e => Err(e) }
  assert_true(invalid is Err(@circuit.CircuitError::InvalidState(_)))
}

///|
test "decompose preserves registers, idle wires and parameter positions" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let idle = @circuit.QubitId(2U)
  let bit = @circuit.ClbitId(4U)
  let circuit = @circuit.Circuit::new(
    [a, b, idle],
    clbits=[bit],
    qregs=@circuit.RegisterData::new().add("q", [a, b, idle]),
    cregs=@circuit.RegisterData::new().add("flag", [bit]),
  )
  let theta = @circuit.Parameter::new("theta")
  circuit.set_global_phase(theta.expr())
  circuit.extend_ops([
    @circuit.Instruction::new(Gate(@gate.Gate::standard(I)), [idle]),
    @circuit.Instruction::new(Gate(@gate.Gate::standard(Swap)), [b, a]),
    @circuit.Instruction::new(Gate(@gate.Gate::standard(RX(theta.expr()))), [b]),
  ])
  let expanded = circuit.decompose()
  assert_eq(expanded.qids(), circuit.qids())
  assert_eq(expanded.clbits(), circuit.clbits())
  assert_true(expanded.qregs() == circuit.qregs())
  assert_true(expanded.cregs() == circuit.cregs())
  expanded.bind(Map([(theta, 0.7)]))
  assert_eq(expanded.global_phase().constant_value(), Some(0.7))
  let ops = expanded.instructions().collect()
  guard ops[3].gate() is Some(Standard(RX(angle))) else { fail("expected RX") }
  assert_eq(angle.to_angle(), 0.7)
  assert_eq(circuit.parameters(), [theta])
}

///|
/// Records each condition evaluation by appending an integer to an array and always returns true.
priv struct LoggedCondition(Array[Int32], Int32)

///|
impl @circuit.Condition for LoggedCondition with fn evaluate(self, _) {
  self.0.push(self.1)
  true
}

///|
test "decompose evaluates chained guards once in order for the entire replacement" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let calls = []
  let swap = @circuit.Instruction::new(Gate(@gate.Gate::standard(Swap)), [a, b])
    .when(LoggedCondition(calls, 1))
    .when(LoggedCondition(calls, 2))
  let circuit = @circuit.Circuit::from_op([swap])
  let expanded = circuit.decompose()
  let state = @states.StateVectorState::from_state(
    @states.StateVector::basis([2U, 2U], 2),
  )
  for op in expanded.indexed_instructions() {
    state.apply(op)
  }
  assert_eq(calls, [1, 2])
  assert_eq(state.statevector().probabilities(), [0.0, 1.0, 0.0, 0.0])
}
