///|
test "loads parses a Bell circuit with register measurement" {
  let source =
    #|OPENQASM 2.0;
    #|include "qelib1.inc";
    #|qreg q[2];
    #|creg c[2];
    #|h q[0];
    #|CX q[0],q[1];
    #|measure q -> c;
  let circuit = @qasm2.loads(source)
  let instructions = circuit.instructions().collect()
  assert_eq(instructions.map(op => op.operation().name()), [
    "h", "cx", "Measure", "Measure",
  ])
  assert_eq(instructions.map(op => op.targets().map(q => q.id())), [
    [0U],
    [0U, 1U],
    [0U],
    [1U],
  ])
  assert_eq(
    instructions.map(op => op.clbits().iter().map(bit => bit.id()).collect()),
    [[], [], [0U], [1U]],
  )
}
