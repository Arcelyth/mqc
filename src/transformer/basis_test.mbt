///|
test "basis transformation preserves phases and operand order" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let circuit = @circuit.Circuit::new([a, b])
  let gates : Array[@gate.StandardGate] = [
    RX(0.31),
    RY(-0.42),
    RZ(0.77),
    U(0.8, -0.6, 0.2),
    CU(0.7, 0.3, -0.2, 0.1),
    Swap,
  ]
  for gate in gates {
    let wires = if gate.shape().length() == 1 { [a] } else { [b, a] }
    circuit.append(
      @circuit.Instruction::new(Gate(@gate.Gate::standard(gate)), wires),
    )
  }
  for
    basis in [
      ["u", "cx"],
      ["rz", "sx", "cx"],
      ["rz", "rx", "cz"],
      ["rx", "ry", "cx"],
      ["p", "ry", "cx"],
    ] {
    let gates = basis.fold(init=@transformer.BasisGateSet::new(), (set, name) => {
      set.add(name)
    })
    let transformed = @transformer.transform_basis(circuit, gates)
    for op in transformed.instructions() {
      assert_true(
        op.operation() is GlobalPhase(_) ||
        basis.contains(op.operation().name()),
      )
    }
    for col in 0..<4 {
      let before = @states.StateVectorState::from_state(
        @states.StateVector::basis([2U, 2U], col),
      )
      let after = @states.StateVectorState::from_state(
        @states.StateVector::basis([2U, 2U], col),
      )
      for op in circuit.indexed_instructions() {
        before.apply(op)
      }
      for op in transformed.indexed_instructions() {
        after.apply(op)
      }
      let actual = after.statevector().amplitudes()
      for i, value in before.statevector().amplitudes() {
        guard (value - actual[i]).abs() < 1.0e-12 else {
          fail("basis \{basis.join(",")} changed column \{col} at row \{i}")
        }
      }
    }
  }
}

///|
test "symbolic rotation keeps its phase inside the guard and binds after transformation" {
  let q = @circuit.QubitId(0U)
  let theta = @circuit.Parameter::new("theta")
  let op = @circuit.Instruction::new(
    Gate(@gate.Gate::standard(RY(theta.expr()))),
    [q],
  )
  let circuit = @circuit.Circuit::from_op([
    op.when(@circuit.MeasurementCondition::Nonzero("m")),
  ])
  let basis = @transformer.BasisGateSet::new().add("rz").add("sx")
  let transformed = @transformer.transform_basis(circuit, basis)
  transformed.bind(Map([(theta, 0.4)]))
  guard transformed.instructions().collect() is [single] &&
    single.operation() is ControlFlow(IfElse(branch)) else {
    fail("expected one conditional")
  }
  let body = branch.on_true().collect()
  assert_true(body.last().unwrap().operation() is GlobalPhase(_))
  guard body[1].operation() is Gate(Standard(RZ(angle))) else {
    fail("expected RZ")
  }
  assert_eq(angle.to_angle(), 0.4 + @math.PI)
}

///|
test "basis transformation rejects an unavailable entangling gate" {
  let wires = [@circuit.QubitId(0U), @circuit.QubitId(1U)]
  let op = @circuit.Instruction::new(Gate(@gate.Gate::standard(CX)), wires)
  let circuit = @circuit.Circuit::from_op([op])
  let basis = @transformer.BasisGateSet::new().add("u")
  let result = Ok(@transformer.transform_basis(circuit, basis)) catch {
    e => Err(e)
  }
  assert_true(result is Err(@circuit.InvalidGate(_)))
}

///|
test "transformation keeps loop operands when identity gates disappear" {
  let a = @circuit.QubitId(5U)
  let b = @circuit.QubitId(2U)
  let body = @circuit.Circuit::new([a, b])
  body.set_physical_qubit(a, 12U)
  body.append(@circuit.Instruction::new(Gate(@gate.Gate::standard(I)), [a]))
  body.append(@circuit.Instruction::new(Gate(@gate.Gate::standard(H)), [b]))
  let circuit = @circuit.Circuit::new([])
  circuit.for_loop(3, body)
  let basis = @transformer.BasisGateSet::new().add("u")
  let transformed = @transformer.transform_basis(circuit, basis)
  guard transformed.instructions().collect() is [op] &&
    op.operation() is ControlFlow(ForLoop(loop_)) else {
    fail("expected one loop")
  }
  assert_eq(transformed.physical_qubit(a), Some(12U))
  assert_eq(op.targets(), [a, b])
  assert_eq(loop_.count(), 3)
  assert_eq(loop_.body().map(i => i.operation().name()).collect(), ["u"])
}

///|
test "mixed basis elements match gates by name regardless of angle" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let circuit = @circuit.Circuit::new([a, b])
  circuit.append(
    @circuit.Instruction::new(Gate(@gate.Gate::standard(RZ(0.7))), [a]),
  )
  circuit.append(
    @circuit.Instruction::new(Gate(@gate.Gate::standard(CZ)), [a, b]),
  )
  let basis = @transformer.BasisGateSet::new()
    .add(@gate.StandardGate::RZ(0.0))
    .add("h")
    .add(@gate.Gate::standard(CX))
  let result = @transformer.transform_basis(circuit, basis)
  let ops = result.instructions()
  guard ops.next() is Some(rotation) &&
    rotation.operation() is Gate(Standard(RZ(angle))) else {
    fail("expected RZ")
  }
  assert_eq(angle.to_angle(), 0.7)
  assert_eq(ops.map(op => op.operation().name()).collect(), ["h", "cx", "h"])
}
