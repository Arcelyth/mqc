///|
test "serialize preserves scalar and array declarations, barriers, reset and idle wires" {
  let source =
    #|OPENQASM 3.0;
    #|include "stdgates.inc";
    #|qubit idle;
    #|qubit[2] q;
    #|bit flag;
    #|bit[1] out;
    #|gate pair a,b { x a; barrier b,a; cx a,b; }
    #|pair q[0],q[1];
    #|flag = measure q[0];
    #|reset q[1];
    #|barrier;
    #|out[0] = measure q[1];
    #|measure idle;
  let original = @qasm3.loads(source)
  let exported = @qasm3.serialize(original)
  let restored = @qasm3.loads(exported)
  assert_true(exported.contains("qubit q0;"))
  assert_true(exported.contains("bit c0;"))
  assert_true(original.qregs() == restored.qregs())
  assert_true(original.cregs() == restored.cregs())
  assert_eq(@qasm3.serialize(restored), exported)
  let ops = restored.instructions().collect()
  assert_true(ops[1].operation() is Barrier)
  assert_eq(ops[1].targets().map(q => q.id()), [2U, 1U])
  assert_eq(ops[5].targets().map(q => q.id()), [0U, 1U, 2U])
  let result = @simulator.StateVectorSimulator::new().run(restored)
  assert_eq(result.records_for("c0"), [[[1]]])
  assert_eq(result.records_for("out[0]"), [[[0]]])
  assert_eq(result.records_for("$measure[0]"), [[[0]]])
}

///|
test "standard gates preserve amplitudes including U and global phase" {
  let source =
    #|OPENQASM 3.0;
    #|include "stdgates.inc";
    #|qubit[3] q;
    #|h q;
    #|U(0.7,0.2,-0.4) q[0];
    #|cu(1.2,0.1,0.3,-0.7) q[2],q[0];
    #|rx(1.0e-30) q[2];
    #|rz(4294967296.0) q[1];
    #|cp(-0.2) q[0],q[1];
    #|cswap q[0],q[1],q[2];
    #|gphase(0.25);
  check_amplitudes(@qasm3.loads(source))
}

///|
fn check_amplitudes(circuit : @circuit.Circuit[@circuit.Qubit]) -> Unit raise {
  let restored = @qasm3.loads(@qasm3.serialize(circuit))
  let simulator = @simulator.StateVectorSimulator::new()
  let before = simulator.simulate(circuit).state.statevector().amplitudes()
  let after = simulator.simulate(restored).state.statevector().amplitudes()
  for i, amplitude in before {
    assert_true((amplitude - after[i]).abs() < 1.0e-12)
  }
}

///|
test "unregistered wires avoid declared names and preserve measurement destinations" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let c = @circuit.ClbitId(0U)
  let qregs = @circuit.RegisterData::new().add("q0", [b])
  let circuit = @circuit.Circuit::new([a, b], clbits=[c], qregs~)
  let measure = @circuit.measure([b])
  circuit.append(
    @circuit.Instruction::new(measure.operation(), [b], clbits=[c]),
  )
  let restored = @qasm3.loads(@qasm3.serialize(circuit))
  let op = restored.instructions().next().unwrap()
  assert_eq(op.targets(), [b])
  assert_eq(op.clbits()[:].to_owned(), [c])
}

///|
test "export preserves names or reports conflicts and unsupported operations" {
  let circuit = @qasm3.loads("qubit[1] x; U(0,0,0) x[0];")
  let exported = @qasm3.serialize(circuit)
  assert_true(exported.contains("qubit[1] x;"))
  assert_false(exported.contains("stdgates.inc"))
  circuit.append(
    @circuit.Instruction::new(Gate(@gate.Gate::standard(H)), circuit.qids()),
  )
  let conflict = Ok(@qasm3.serialize(circuit)) catch { e => Err(e) }
  assert_true(conflict is Err(@qasm3.UnsupportedCircuit(..)))
  let branch = @qasm3.loads("qubit q;")
  let flip = @circuit.Instruction::new(
    Gate(@gate.Gate::standard(X)),
    branch.qids(),
  )
  branch.append(flip.when(@circuit.MeasurementCondition::Nonzero("missing")))
  let unsupported = Ok(@qasm3.serialize(branch)) catch { e => Err(e) }
  assert_true(unsupported is Err(@qasm3.UnsupportedInstruction(index=0, ..)))
}

///|
test "mixed controls preserve relative phases and inverse powers" {
  let source =
    #|OPENQASM 3.0;
    #|include "stdgates.inc";
    #|qubit[3] q;
    #|h q;
    #|negctrl @ ctrl @ inv @ sx q[2], q[0], q[1];
    #|ctrl @ pow(-2) @ U(0.7,0.1,-0.3) q[0],q[1];
    #|negctrl @ U(0,0.4,0.5) q[2],q[0];
    #|ctrl @ negctrl @ gphase(0.4) q[1],q[2];
  let circuit = @qasm3.loads(source)
  let text = @qasm3.serialize(circuit)
  assert_true(text.contains("negctrl @ ctrl @ inv @ sx q[2], q[0], q[1];"))
  check_amplitudes(circuit)
  let controlled = @qasm3.loads(
    "include \"stdgates.inc\"; qubit[2] q; ctrl @ x q[0],q[1];",
  )
  check_amplitudes(controlled)
}

///|
test "standard gate decompositions preserve amplitudes under nested controls" {
  let gates : Array[@gate.StandardGate] = [
    SXdg,
    R(0.8, -0.5),
    U(0.63, 0.2, -0.8),
    CS,
    CSdg,
    CSX,
    CSXdg,
    CCZ,
    ISwap,
    ISwapDg,
    DCX,
    DCXdg,
    ECR,
    RXX(0.4),
    RYY(-0.7),
    RZZ(0.9),
    RZX(0.3),
  ]
  let source =
    #|include "stdgates.inc";
    #|qubit[5] q;
    #|h q;
    #|ry(0.7) q[2];
    #|rz(-0.3) q[3];
  for gate in gates {
    let circuit = @qasm3.loads(source)
    let op = @gate.Gate::standard(gate)
      .controlled()
      .controlled(control_values=[0U])
    circuit.append(
      @circuit.Instruction::new(
        Gate(op),
        circuit.qids()[:op.arity()].to_owned(),
      ),
    )
    check_amplitudes(circuit)
  }
}

///|
test "nested branches select once and use the exported bit names" {
  let source =
    #|include "stdgates.inc";
    #|qubit[2] q;
    #|bit flag;
    #|bit[2] c;
    #|if (!flag && (c == 0 || c[1])) {
    #|  x q;
    #|  flag = measure q[0];
    #|  if (flag != 0) { barrier q; c = measure q; }
    #|  reset q[0];
    #|} else { x q[0]; }
    #|if (c[0] == 0) { reset q; } else { gphase(0.2); x q[0]; }
    #|c = measure q;
  let original = @qasm3.loads(source)
  let text = @qasm3.serialize(original)
  let restored = @qasm3.loads(text)
  let sim = @simulator.StateVectorSimulator::new()
  assert_eq(
    sim.run(restored).records.to_array(),
    sim.run(original).records.to_array(),
  )
  assert_eq(sim.run(restored).records_for("c[0]"), [[[1], [1]]])
  check_amplitudes(original)
}

///|
test "guarded gates read the latest value of a named measurement" {
  let q = @circuit.QubitId(0U)
  let flip = @circuit.Instruction::new(Gate(@gate.Gate::standard(X)), [q])
  let m = @circuit.measure([q], key="flag")
  let guarded = flip.when(@circuit.MeasurementCondition::Nonzero("flag"))
  let circuit = @circuit.Circuit::from_op([m, guarded, flip, m, guarded, m])
  let restored = @qasm3.loads(@qasm3.serialize(circuit))
  let sim = @simulator.StateVectorSimulator::new()
  assert_eq(sim.run(restored).records.to_array(), [0, 1, 0])
}

///|
test "a named measurement must be available on both paths" {
  let q = @circuit.QubitId(0U)
  let circuit = @circuit.Circuit::from_op([@circuit.measure([q], key="first")])
  let body = @circuit.Circuit::from_op([@circuit.measure([q], key="second")])
  let first = @circuit.MeasurementCondition::Nonzero("first")
  let second = @circuit.MeasurementCondition::Nonzero("second")
  let guarded = @circuit.Instruction::new(Gate(@gate.Gate::standard(X)), [q]).when(
    second,
  )
  circuit.if_else(first, body, @circuit.Circuit::new([]))
  let missing = circuit.copy()
  missing.append(guarded)
  let result = Ok(@qasm3.serialize(missing)) catch { e => Err(e) }
  assert_true(result is Err(@qasm3.UnsupportedInstruction(index=2, ..)))
  circuit.if_else(first, body, body)
  circuit.append(guarded)
  check_amplitudes(circuit)
}

///|
test "counted loops preserve nested bodies and avoid declared names" {
  let source =
    #|include "stdgates.inc";
    #|qubit[1] i0;
    #|qubit[1] q;
    #|bit[1] c;
    #|for int i in [1:2:5] {
    #|  for int j in [0:1] x q;
    #|  if (!c[0]) { x q; }
    #|  c = measure q;
    #|}
  let circuit = @qasm3.loads(source)
  let text = @qasm3.serialize(circuit)
  assert_true(text.contains("for int i1 in [0:2]"))
  let restored = @qasm3.loads(text)
  guard restored.instructions().next() is Some(inst) &&
    inst.operation() is ControlFlow(ForLoop(block)) else {
    fail("expected a counted loop")
  }
  assert_eq(block.count(), 3)
  let sim = @simulator.StateVectorSimulator::new()
  assert_eq(sim.run(restored).records.to_array(), [1, 1, 1])
}

///|
test "while loops use standard syntax and local simulation limits" {
  let q = @circuit.QubitId(0U)
  let flip = @circuit.Instruction::new(Gate(@gate.Gate::standard(X)), [q])
  let measure = @circuit.measure([q], key="flag")
  let body = @circuit.Circuit::from_op([flip, measure])
  let circuit = body.copy()
  circuit.while_loop(
    @circuit.MeasurementCondition::Nonzero("flag"),
    body,
    max_iterations=3,
  )
  let text = @qasm3.serialize(circuit)
  assert_true(text.contains("while (flag) {"))
  assert_false(text.contains("@"))
  let restored = @qasm3.loads(text)
  let sim = @simulator.StateVectorSimulator::new()
  assert_eq(sim.run(restored).records_for("flag"), [[[1], [0]]])
}

///|
test "indexed loop jumps skip measurements and preserve the next iteration" {
  let source =
    #|include "stdgates.inc";
    #|qubit[3] q;
    #|bit[3] c;
    #|for int i in [0:2] {
    #|  x q[i];
    #|  if (i == 0) continue;
    #|  c[i] = measure q[i];
    #|  if (c[i]) { if (c[1]) break; }
    #|}
    #|c = measure q;
  let circuit = @qasm3.loads(source)
  let text = @qasm3.serialize(circuit)
  assert_true(text.contains("break;") && text.contains("continue;"))
  for c in [circuit, @qasm3.loads(text)] {
    let expected = [-1, 1, -1, 1, 1, 0]
    assert_eq(
      @simulator.StateVectorSimulator::new().run(c).records.to_array(),
      expected,
    )
    assert_eq(
      @simulator.DensityMatrixSimulator::new().run(c).records.to_array(),
      expected,
    )
  }
}

///|
test "while jumps target the nearest loop and retest its condition" {
  let source =
    #|include "stdgates.inc";
    #|qubit q;
    #|bit flag;
    #|for int i in [0:1] {
    #|  reset q;
    #|  flag = measure q;
    #|  while (!flag) {
    #|    x q;
    #|    flag = measure q;
    #|    if (flag) continue;
    #|    x q;
    #|  }
    #|  while (flag) { if (flag) break; reset q; }
    #|  flag = measure q;
    #|}
  let text = @qasm3.serialize(@qasm3.loads(source))
  let circuit = @qasm3.loads(text)
  let expected = [[[0], [1], [1], [0], [1], [1]]]
  assert_eq(
    @simulator.StateVectorSimulator::new().run(circuit).records_for("c0"),
    expected,
  )
  assert_eq(
    @simulator.DensityMatrixSimulator::new().run(circuit).records_for("c0"),
    expected,
  )
}

///|
test "symbolic inputs preserve grouping, shared parameters and nested phases" {
  let source =
    #|OPENQASM 3.0;
    #|include "stdgates.inc";
    #|input angle theta;
    #|input float[64] phi;
    #|qubit[2] q;
    #|bit flag;
    #|gate turn(t) a { rx(t) a; ry(-t / 2) a; }
    #|turn((theta - phi) * (theta + 0.5)) q[0];
    #|ctrl @ rz(theta / (phi + 2)) q[0], q[1];
    #|if (!flag) { gphase(phi); inv @ ry(theta) q[1]; }
    #|gphase(theta / 4);
  let original = @qasm3.loads(source)
  let text = @qasm3.serialize(original)
  assert_true(text.contains("input float[64] theta;"))
  let restored = @qasm3.loads(text)
  assert_eq(restored.parameters().map(p => p.name()), ["phi", "theta"])
  let sim = @simulator.StateVectorSimulator::new()
  for c in [original, restored] {
    c.bind((c.get_parameter("theta").unwrap(), 0.75))
    assert_eq(c.parameters().length(), 1)
    c.bind((c.get_parameter("phi").unwrap(), -0.25))
  }
  assert_eq(
    sim.simulate(original).state.statevector().amplitudes(),
    sim.simulate(restored).state.statevector().amplitudes(),
  )
  check_amplitudes(restored)
}

///|
test "binding symbolic gates matches numeric gates including relative phase" {
  let source =
    #|include "stdgates.inc";
    #|qubit[3] q;
    #|h q;
    #|inv @ U(theta,0.1,0.2) q[0];
    #|p(theta) q[1];
    #|cp(theta) q[0],q[1];
    #|crx(theta) q[1],q[2];
    #|negctrl @ cu(0.6,theta,0.9,theta) q[1],q[2],q[0];
    #|ctrl @ negctrl @ gphase(theta) q[0],q[1];
    #|u2(0.4,theta) q[2];
    #|u3(theta,0.4,0.9) q[1];
  let symbolic = @qasm3.loads("input float theta;\n" + source)
  let restored = @qasm3.loads(@qasm3.serialize(symbolic))
  restored.bind((restored.get_parameter("theta").unwrap(), -0.57))
  let numeric = @qasm3.loads("const float theta = -0.57;\n" + source)
  let sim = @simulator.StateVectorSimulator::new()
  let a = sim.simulate(numeric).state.statevector().amplitudes()
  let b = sim.simulate(restored).state.statevector().amplitudes()
  for i, amplitude in a {
    assert_true((amplitude - b[i]).abs() < 1.0e-12)
  }
}

///|
test "delay round trip preserves duration units and synchronized targets" {
  let durations : Array[@circuit.Duration] = [
    Dt(18446744073709551615UL),
    Ns(0.0),
    Us(0.125),
    Ms(4.0),
    S(1.0e-10),
  ]
  let wires = [@circuit.QubitId(0U), @circuit.QubitId(1U)]
  let circuit = @circuit.Circuit::new(wires)
  for duration in durations {
    circuit.append(@circuit.Instruction::new(Delay(duration), wires.rev()))
  }
  let text = @qasm3.serialize(circuit)
  assert_true(text.contains("delay[18446744073709551615dt] q1, q0;"))
  let ops = @qasm3.loads(text).instructions().collect()
  assert_eq(ops.length(), durations.length())
  for i, op in ops {
    guard op.operation() is Delay(duration) else { fail("expected a delay") }
    assert_eq(duration, durations[i])
    assert_eq(op.targets(), wires.rev())
  }
}

///|
test "nested boxes preserve their boundaries, timing and local phase" {
  let source =
    #|include "stdgates.inc";
    #|qubit[1] q;
    #|box[20dt] {
    #|  box {
    #|    gphase(0.5);
    #|    h q[0];
    #|  }
    #|  delay[5dt] q[0];
    #|}
  let text = @qasm3.serialize(@qasm3.loads(source))
  assert_true(text.has_suffix(source))
  assert_eq(@qasm3.serialize(@qasm3.loads(text)), text)
}

///|
test "switch preserves nested cases, register order and default through export" {
  let source =
    #|include "stdgates.inc";
    #|qubit[2] q;
    #|bit[2] c;
    #|switch (uint[2](c)) {
    #|  case 0, 2 {
    #|    x q[0];
    #|    c = measure q;
    #|    switch (uint[2](c[{1,0}])) {
    #|      case 1 { reset q; }
    #|      default { x q[1]; }
    #|    }
    #|  }
    #|}
    #|measure q;
  let circuit = @qasm3.loads(source)
  let text = @qasm3.serialize(circuit)
  assert_true(text.has_prefix("OPENQASM 3.1;"))
  assert_true(text.contains("switch (uint[2](c))"))
  assert_true(text.contains("case 0, 2 {"))
  let result = @simulator.StateVectorSimulator::new().run(@qasm3.loads(text))
  assert_eq(result.records.to_array(), [1, 0, 1, 1])
}

///|
test "switch exports named measurements with the first target most significant" {
  let q = @circuit.QubitId(0U)
  let r = @circuit.QubitId(1U)
  let flip = @circuit.Instruction::new(Gate(@gate.Gate::standard(X)), [q])
  let circuit = @circuit.Circuit::from_op([
    flip,
    @circuit.measure([q, r], key="m"),
  ])
  let body = @circuit.Circuit::from_op([flip])
  circuit.switch(@circuit.IntExpr::Measurement("m"), [([2], body)])
  circuit.append(@circuit.measure([q], key="out"))
  let text = @qasm3.serialize(circuit)
  let result = @simulator.StateVectorSimulator::new().run(@qasm3.loads(text))
  assert_eq(result.records.to_array(), [1, 0, 0])
}

///|
test "switch does not expose a measurement key missing on the unmatched path" {
  let q = @circuit.QubitId(0U)
  let circuit = @circuit.Circuit::from_op([@circuit.measure([q], key="first")])
  let body = @circuit.Circuit::from_op([@circuit.measure([q], key="second")])
  circuit.switch(@circuit.IntExpr::Measurement("first"), [([0], body)])
  circuit.switch(@circuit.IntExpr::Measurement("second"), [([1], body)])
  let result = Ok(@qasm3.serialize(circuit)) catch { e => Err(e) }
  assert_true(result is Err(@qasm3.UnsupportedInstruction(index=2, ..)))
}

///|
test "mixed addressing keeps physical zero distinct from virtual wire zero" {
  let source =
    #|OPENQASM 3.1;
    #|include "stdgates.inc";
    #|qubit[2] q;
    #|bit[2] out;
    #|x q[0];
    #|cx q[0], $0;
    #|cx $0, $100;
    #|out[0] = measure $100;
    #|out[1] = measure q[1];
  let exported = @qasm3.serialize(@qasm3.loads(source))
  assert_eq(exported, source)
  let restored = @qasm3.loads(exported)
  let result = @simulator.StateVectorSimulator::new().run(restored)
  assert_eq(result.records_for("out[0]"), [[[1]]])
  assert_eq(result.records_for("out[1]"), [[[0]]])
}
