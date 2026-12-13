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
  let circuit = @qasm3.loads(source)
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
  let branch = @qasm3.loads("bit flag; qubit q; if (flag) reset q;")
  let unsupported = Ok(@qasm3.serialize(branch)) catch { e => Err(e) }
  assert_true(unsupported is Err(@qasm3.UnsupportedInstruction(index=0, ..)))
}
