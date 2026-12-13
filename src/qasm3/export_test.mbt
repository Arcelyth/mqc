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
  let branch = @qasm3.loads("bit flag; qubit q; if (flag) reset q;")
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
