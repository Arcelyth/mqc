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
