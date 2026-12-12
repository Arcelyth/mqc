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
test "a register-wide conditional X round-trips as separately guarded gates" {
  let declarations =
    #|OPENQASM 2.0;
    #|include "qelib1.inc";
    #|qreg control[1];
    #|qreg q[2];
    #|creg flag[1];
    #|creg out[2];
  let program =
    #|measure control[0] -> flag[0];
    #|if (flag == 1) x q;
    #|measure q -> out;
  let indexed =
    #|if (flag == 1) x q[0];
    #|if (flag == 1) x q[1];
  for flag in [0, 1] {
    let prepare = if flag == 1 { "x control[0];" } else { "" }
    let circuit = @qasm2.loads(declarations + prepare + program)
    let exported = @qasm2.serialize(circuit)
    let guards = exported
      .split("\n")
      .filter(s => s.has_prefix("if "))
      .join("\n")
    assert_eq(guards, indexed)
    for version in [circuit, @qasm2.loads(exported)] {
      let result = @simulator.StateVectorSimulator::new(seed=7UL).run(version)
      assert_eq(result.records_for("out[0]"), [[[flag]]])
      assert_eq(result.records_for("out[1]"), [[[flag]]])
    }
  }
}

///|
test "a register measurement only splits when its condition stays unchanged" {
  let declarations =
    #|OPENQASM 2.0;
    #|include "qelib1.inc";
    #|qreg q[2];
    #|creg flag[2];
    #|creg out[2];
    #|x q;
  let independent = @qasm2.loads(
    declarations + "if (flag == 0) measure q -> out;",
  )
  let indexed =
    #|if (flag == 0) measure q[0] -> out[0];
    #|if (flag == 0) measure q[1] -> out[1];
  assert_true(@qasm2.serialize(independent).has_suffix(indexed))
  for value in [0, 1] {
    let statement = "if (flag == \{value}) measure q -> flag;"
    let feedback = @qasm2.loads(declarations + statement)
    let exported = @qasm2.serialize(feedback)
    assert_eq(
      exported.split("\n").filter(s => s.has_prefix("if ")).join("\n"),
      statement,
    )
    for version in [feedback, @qasm2.loads(exported)] {
      let result = @simulator.StateVectorSimulator::new(seed=7UL).run(version)
      let expected = if value == 0 { [[[1]]] } else { [[]] }
      assert_eq(result.records_for("flag[0]"), expected)
      assert_eq(result.records_for("flag[1]"), expected)
    }
  }
  let separate =
    #|if (flag == 0) measure q[0] -> flag[0];
    #|if (flag == 0) measure q[1] -> flag[1];
  let exported = @qasm2.serialize(@qasm2.loads(declarations + separate))
  assert_true(exported.has_suffix(separate))
  let result = @simulator.StateVectorSimulator::new(seed=7UL).run(
    @qasm2.loads(exported),
  )
  assert_eq(result.records_for("flag[0]"), [[[1]]])
  assert_eq(result.records_for("flag[1]"), [[]])
}

///|
test "conditional measurement requires complete registers in matching order" {
  let header =
    #|OPENQASM 2.0;
    #|qreg q[3];
    #|creg flag[3];
  let sample = @qasm2.loads(header + "if (flag == 0) measure q -> flag;")
  guard sample.instructions().next() is Some(i) &&
    i.operation() is ControlFlow(IfElse(branch)) else {
    fail("expected a conditional measurement")
  }
  for
    body in [
      "measure q[0] -> flag[0]; measure q[1] -> flag[1];", "measure q[1] -> flag[0]; measure q[0] -> flag[1]; measure q[2] -> flag[2];",
      "measure q[0] -> flag[0]; measure q[1] -> flag[0]; measure q[2] -> flag[2];",
      "measure q[0] -> flag[0]; reset q[1];",
    ] {
    let circuit = @qasm2.loads(header)
    circuit.if_else(
      branch.condition(),
      @qasm2.loads(header + body),
      @circuit.Circuit::new([]),
    )
    let result = Ok(@qasm2.serialize(circuit)) catch { e => Err(e) }
    assert_true(result is Err(@qasm2.UnsupportedInstruction(..)))
  }
}

///|
test "conditional custom gate keeps its barrier, wire order, and one condition" {
  let declarations =
    #|OPENQASM 2.0;
    #|include "qelib1.inc";
    #|qreg q[3];
    #|creg flag[1];
    #|creg out[3];
    #|gate fence a,b { barrier b,a; }
    #|gate pair a,b { x a; fence a,b; CX a,b; }
  for flag in [0, 1] {
    let source = declarations +
      "if (flag == \{flag}) pair q[2],q[0]; measure q -> out;"
    let original = @qasm2.loads(source)
    let exported = @qasm2.serialize(original)
    assert_eq(
      exported.split("\n").filter(line => line.has_prefix("if ")).count(),
      1,
    )
    let restored = @qasm2.loads(exported)
    for circuit in [original, restored] {
      guard circuit.instructions().next() is Some(i) &&
        i.operation() is ControlFlow(IfElse(branch)) else {
        fail("expected one conditional gate call")
      }
      let body = branch.on_true().collect()
      assert_eq(body.map(i => i.operation().name()), ["x", "barrier", "cx"])
      assert_eq(body[1].targets().map(q => q.id()), [0U, 2U])
      let result = @simulator.StateVectorSimulator::new().run(circuit)
      let expected = 1 - flag
      assert_eq(result.records_for("out[0]"), [[[expected]]])
      assert_eq(result.records_for("out[1]"), [[[0]]])
      assert_eq(result.records_for("out[2]"), [[[expected]]])
    }
  }
}

///|
test "opaque calls preserve arguments, operands, and declaration identity" {
  let source =
    #|OPENQASM 2.0;
    #|opaque pulse(theta,phi) a,b;
    #|opaque idle a;
    #|gate pair(t) a,b { pulse(t,2*t) b,a; }
    #|qreg q[2];
    #|creg c[1];
    #|pair(1.25) q[0],q[1];
    #|pulse(3,4) q[0],q[1];
    #|if (c == 1) idle q[0];
  let original = @qasm2.loads(source)
  let exported = @qasm2.serialize(original)
  assert_eq(
    exported.split("\n").filter(line => line.has_prefix("opaque ")).count(),
    2,
  )
  for circuit in [original, @qasm2.loads(exported)] {
    let ops = circuit.instructions().collect()
    guard ops[0].operation() is Opaque("pulse", a) &&
      ops[1].operation() is Opaque("pulse", b) else {
      fail("expected both opaque calls")
    }
    assert_eq(a[:].to_owned(), [1.25, 2.5])
    assert_eq(b[:].to_owned(), [3.0, 4.0])
    assert_eq(ops[0].targets().map(q => q.id()), [1U, 0U])
    assert_eq(ops[1].targets().map(q => q.id()), [0U, 1U])
    let result = Ok(@simulator.StateVectorSimulator::new().simulate(circuit)) catch {
      e => Err(e)
    }
    assert_true(
      result
      is Err(
        @simulator.StateError::InvalidGate(
          "opaque gate 'pulse' has no implementation",
        ),
      ),
    )
  }
}

///|
test "a barrier-only gate and skipped opaque call round-trip with name collisions" {
  let source =
    #|OPENQASM 2.0;
    #|opaque mqc_gate a;
    #|gate fence a { barrier a; }
    #|gate pulse a { mqc_gate a; fence a; }
    #|qreg q[1];
    #|creg c[1];
    #|if (c == 1) pulse q[0];
    #|if (c == 0) fence q[0];
    #|if (c == 1) fence q[0];
    #|measure q -> c;
  let exported = @qasm2.serialize(@qasm2.loads(source))
  assert_eq(
    exported.split("\n").filter(line => line.has_prefix("gate ")).count(),
    2,
  )
  let restored = @qasm2.loads(exported)
  assert_eq(@qasm2.serialize(restored), exported)
  let result = @simulator.DensityMatrixSimulator::new().run(restored)
  assert_eq(result.records_for("c[0]"), [[[0]]])
}

///|
test "registers named after library gates keep their names and measurement keys" {
  let source =
    #|OPENQASM 2.0;
    #|qreg x[2];
    #|creg h[2];
    #|U(pi,0,pi) x[0];
    #|CX x[0],x[1];
    #|if (h == 0) measure x -> h;
  let original = @qasm2.loads(source)
  let exported = @qasm2.serialize(original)
  let restored = @qasm2.loads(exported)
  assert_true(original.qregs() == restored.qregs())
  assert_true(original.cregs() == restored.cregs())
  let result = @simulator.StateVectorSimulator::new().run(restored)
  assert_eq(result.records_for("h[0]"), [[[1]]])
  assert_eq(result.records_for("h[1]"), [[[1]]])
}

///|
test "opaque x stays opaque and keeps its name" {
  let source = "OPENQASM 2.0; opaque x a; qreg q[1]; x q[0];"
  let restored = @qasm2.loads(@qasm2.serialize(@qasm2.loads(source)))
  assert_true(
    restored.instructions().next().unwrap().operation() is Opaque("x", _),
  )
}

///|
test "required library conflicts raise an export error" {
  let library_source =
    #|OPENQASM 2.0;
    #|include "qelib1.inc";
    #|qreg q[1];
    #|h q[0];
  let gates = @qasm2.loads(library_source)
  for source in ["qreg q[1]; creg x[1];", "opaque x a; qreg q[1]; x q;"] {
    let circuit = @qasm2.loads("OPENQASM 2.0; " + source)
    let restored = @qasm2.loads(@qasm2.serialize(circuit))
    assert_true(restored.cregs() == circuit.cregs())
    circuit.append(gates.instructions().next().unwrap())
    let result = Ok(@qasm2.serialize(circuit)) catch { e => Err(e) }
    assert_true(
      result
      is Err(
        @qasm2.UnsupportedCircuit(
          message="'x' conflicts with a gate declared by qelib1.inc",
        ),
      ),
    )
  }
}
