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
