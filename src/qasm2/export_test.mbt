///|
test "serialize round-trips a Bell circuit with idle wires" {
  let source =
    #|OPENQASM 2.0;
    #|include "qelib1.inc";
    #|qreg idle[1];
    #|qreg bell[2];
    #|creg unused[1];
    #|creg result[2];
    #|h bell[0];
    #|CX bell[0],bell[1];
    #|rz(-1.0e-30) bell[1];
    #|measure bell[0] -> result[1];
    #|measure bell[1] -> result[0];
    #|reset bell[0];
  let original = @qasm2.loads(source)
  let restored = @qasm2.loads(@qasm2.serialize(original))
  assert_eq(restored.qids(), original.qids())
  assert_eq(restored.clbits(), original.clbits())

  let before = original.instructions().collect()
  let after = restored.instructions().collect()
  assert_eq(after.length(), before.length())
  for index, instruction in after {
    assert_eq(instruction.operation().name(), before[index].operation().name())
    assert_eq(instruction.targets(), before[index].targets())
    assert_eq(instruction.clbits(), before[index].clbits())
  }
  guard after[2].gate() is Some(Standard(RZ(angle))) else {
    fail("expected an RZ gate")
  }
  assert_eq(angle.to_angle(), -1.0e-30)
}

///|
fn round_trip(source : String) -> @circuit.Circuit[@circuit.Qubit] raise {
  @qasm2.loads(@qasm2.serialize(@qasm2.loads(source)))
}

///|
test "conditional X expands while measurement checks its destination once" {
  let source =
    #|OPENQASM 2.0;
    #|include "qelib1.inc";
    #|qreg q[2];
    #|creg flag[2];
    #|creg out[2];
    #|if (flag == 1) x q;
    #|if (flag == 0) x q;
    #|if (flag == 0) measure q -> out;
    #|if (flag == 0) measure q -> flag;
    #|if (flag == 0) measure q -> flag;
  let original = @qasm2.loads(source)
  let exported = @qasm2.serialize(original)
  let expected =
    #|if (flag == 0) x q[0];
    #|if (flag == 0) x q[1];
    #|if (flag == 0) measure q[0] -> out[0];
    #|if (flag == 0) measure q[1] -> out[1];
    #|if (flag == 0) measure q -> flag;
    #|if (flag == 0) measure q -> flag;
  assert_true(exported.has_suffix(expected))
  for circuit in [original, @qasm2.loads(exported)] {
    let result = @simulator.StateVectorSimulator::new().run(circuit)
    assert_eq(result.records_for("flag[0]"), [[[1]]])
    assert_eq(result.records_for("flag[1]"), [[[1]]])
  }
}

///|
test "conditional measurements must cover both registers in order" {
  let header = "OPENQASM 2.0; qreg q[3]; creg c[3];"
  let sample = @qasm2.loads(header + "if (c == 0) measure q -> c;")
  guard sample.instructions().next().unwrap().operation()
    is ControlFlow(IfElse(branch)) else {
    fail("expected a measurement branch")
  }
  let first = "measure q[0] -> c[0]; measure q[1] -> c[1];"
  for
    tail in [
      "", "measure q[2] -> c[0];", "measure q[0] -> c[2];", "reset q[2];",
    ] {
    let circuit = @qasm2.loads(header)
    let body = @qasm2.loads(header + first + tail)
    circuit.if_else(branch.condition(), body, @circuit.Circuit::new([]))
    let result = Ok(@qasm2.serialize(circuit)) catch { e => Err(e) }
    assert_true(result is Err(@qasm2.UnsupportedInstruction(index=0, ..)))
  }
}

///|
test "separate measurements recheck the condition and keep library names" {
  let source =
    #|OPENQASM 2.0;
    #|qreg x[2];
    #|creg h[2];
    #|U(pi,0,pi) x[0];
    #|CX x[0],x[1];
    #|if (h == 0) measure x[0] -> h[0];
    #|if (h == 0) measure x[1] -> h[1];
  let restored = round_trip(source)
  assert_eq(restored.qregs().iter().next().unwrap().0, "x")
  let result = @simulator.StateVectorSimulator::new().run(restored)
  assert_eq(result.records_for("h[0]"), [[[1]]])
  assert_eq(result.records_for("h[1]"), [[]])
}

///|
test "generated gates preserve barriers and yield to opaque names" {
  let source =
    #|OPENQASM 2.0;
    #|opaque mqc_gate(t) a;
    #|opaque mqc_gate0 a;
    #|gate pair a,b { U(pi,0,pi) a; barrier b,a; CX a,b; }
    #|gate pulse a { mqc_gate(2) a; barrier a; }
    #|qreg q[2];
    #|creg c[1];
    #|if (c == 0) pair q[1],q[0];
    #|if (c == 1) pulse q[0];
    #|if (c == 1) mqc_gate0 q[1];
    #|measure q[0] -> c[0];
  let restored = round_trip(source)
  let ops = restored.instructions().collect()
  guard ops[0].operation() is ControlFlow(IfElse(pair)) &&
    ops[1].operation() is ControlFlow(IfElse(pulse)) else {
    fail("expected two conditional gates")
  }
  let body = pair.on_true().collect()
  assert_true(body[1].operation() is Barrier)
  assert_eq(body[1].targets().map(q => q.id()), [0U, 1U])
  assert_true(
    pulse.on_true().next().unwrap().operation() is Opaque("mqc_gate", [2.0]),
  )
  let exported = @qasm2.serialize(restored)
  assert_true(exported.contains("if (c == 1) mqc_gate0 q[1];"))
  let result = @simulator.DensityMatrixSimulator::new().run(restored)
  assert_eq(result.records_for("c[0]"), [[[1]]])
}

///|
fn assert_unsupported_circuit(
  circuit : @circuit.Circuit[@circuit.Qubit],
  expected : String,
) -> Unit raise {
  ignore(@qasm2.serialize(circuit)) catch {
    @qasm2.UnsupportedCircuit(message~) => return assert_eq(message, expected)
    e => raise e
  }
  fail("expected export to fail with '\{expected}'")
}

///|
test "invalid and conflicting names fail instead of being rewritten" {
  let q = @circuit.QubitId(0U)
  let pulse = @circuit.Instruction::new(Opaque("pulse", []), [q])
  let qregs = @circuit.RegisterData::new().add("pulse", [q])
  let circuit = @circuit.Circuit::new([q], qregs~)
  circuit.append(pulse)
  assert_unsupported_circuit(
    circuit, "'pulse' names both a register and a gate",
  )
  let duplicate = @circuit.Circuit::new([q], qregs=qregs.add("pulse", [q]))
  assert_unsupported_circuit(duplicate, "duplicate register name 'pulse'")
  for name in ["a-b", "gate", "a "] {
    let invalid = @circuit.RegisterData::new().add(name, [q])
    assert_unsupported_circuit(
      @circuit.Circuit::new([q], qregs=invalid),
      "invalid OpenQASM 2 identifier '\{name}'",
    )
    let call = @circuit.Instruction::new(Opaque(name, []), [q])
    assert_unsupported_circuit(
      @circuit.Circuit::from_op([call]),
      "invalid OpenQASM 2 identifier '\{name}'",
    )
  }
  let other = @circuit.Instruction::new(Opaque("pulse", [1.0]), [q])
  assert_unsupported_circuit(
    @circuit.Circuit::from_op([pulse, other]),
    "conflicting gate declarations for 'pulse'",
  )
}

///|
test "opaque x keeps its name unless a required header conflicts" {
  let source = "OPENQASM 2.0; opaque x(t) a,b; qreg q[2]; x(2) q[1],q[0]; x(3) q[0],q[1];"
  let circuit = round_trip(source)
  let ops = circuit.instructions().collect()
  assert_true(ops[0].operation() is Opaque("x", [2.0]))
  assert_true(ops[1].operation() is Opaque("x", [3.0]))
  assert_eq(ops[0].targets().map(q => q.id()), [1U, 0U])
  for input in [circuit, @qasm2.loads("OPENQASM 2.0; qreg x[1];")] {
    input.append(
      @circuit.Instruction::new(Gate(@gate.Gate::standard(H)), [input.qids()[0]]),
    )
    assert_unsupported_circuit(
      input, "'x' conflicts with a gate declared by qelib1.inc",
    )
  }
}

///|
test "generated registers and swap definitions respect user names" {
  let wires = [@circuit.QubitId(0U), @circuit.QubitId(1U)]
  let circuit = @circuit.Circuit::new(wires, clbits=[@circuit.ClbitId(0U)])
  circuit.append(
    @circuit.Instruction::new(Gate(@gate.Gate::standard(Swap)), wires),
  )
  let names = ["qregless", "cregless", "mqc_swap", "mqc_swap0"]
  for name in names {
    circuit.append(@circuit.Instruction::new(Opaque(name, []), wires))
  }
  let restored = @qasm2.loads(@qasm2.serialize(circuit))
  let calls = restored.instructions().filter(i => i.operation() is Opaque(_, _))
  assert_eq(calls.map(i => i.operation().name()).collect(), names)
}

///|
test "repeated native gate calls share a declaration but different gates cannot" {
  fn phase(sign : Double) -> @circuit.Instruction[@circuit.Qubit] raise {
    let gate = @gate.Gate::diagonal("phase", [2U], [
      { re: 1.0, im: 0.0, },
      { re: sign, im: 0.0, },
    ])
    @circuit.Instruction::new(Gate(gate), [@circuit.QubitId(0U)])
  }
  let op = phase(-1.0)
  let circuit = @circuit.Circuit::from_op([op, op])
  assert_eq(@qasm2.loads(@qasm2.serialize(circuit)).length(), 2)
  circuit.append(phase(1.0))
  assert_unsupported_circuit(
    circuit, "conflicting gate declarations for 'phase'",
  )
}

///|
test "generated gate declarations preserve operand order and per-call angles" {
  let source =
    #|OPENQASM 2.0;
    #|include "qelib1.inc";
    #|qreg q[3];
    #|ry(0.7) q[0];
    #|ry(0.4) q[1];
    #|rz(-0.3) q[1];
    #|rx(0.6) q[2];
  let initial = @qasm2.loads(source)
  let wires = initial.qids().rev()
  let gates : Array[@gate.StandardGate] = [
    SX,
    SXdg,
    R(0.1, -0.3),
    CS,
    CSdg,
    CSX,
    CSXdg,
    CRX(0.5),
    CRY(-0.8),
    CU(0.7, -0.2, 0.4, 0.1),
    Swap,
    ISwap,
    ISwapDg,
    DCX,
    DCXdg,
    ECR,
    RXX(0.3),
    RYY(-0.7),
    RZZ(0.5),
    RZX(-0.2),
    CCZ,
    CSwap,
  ]
  let simulator = @simulator.StateVectorSimulator::new()
  for gate in gates {
    let circuit = initial.copy()
    let targets = wires[:gate.shape().length()].to_owned()
    circuit.append(
      @circuit.Instruction::new(Gate(@gate.Gate::standard(gate)), targets),
    )
    if gate is CU(_, _, _, _) {
      let other = @gate.Gate::standard(CU(-0.2, 0.5, 0.6, -0.8))
      circuit.append(@circuit.Instruction::new(Gate(other), targets))
    }
    let text = @qasm2.serialize(circuit)
    if gate is CU(_, _, _, _) {
      assert_eq(text.split("gate mqc_cu(").count(), 2)
    }
    let restored = @qasm2.loads(text)
    let before = simulator.simulate(circuit).state.statevector().amplitudes()
    let after = simulator.simulate(restored).state.statevector().amplitudes()
    for i, value in before {
      guard (value - after[i]).abs() < 1.0e-12 else {
        fail("\{gate.name()} changed amplitude \{i}")
      }
    }
  }
}
