///|
test "loads preserves declared wire order and measurement destinations" {
  let source =
    #|OPENQASM 3.1;
    #|include "stdgates.inc";
    #|qubit spare;
    #|qubit[2] q;
    #|bit unused;
    #|h q[0];
    #|cx q[0], q[1];
    #|barrier q;
    #|bit[2] c = measure q;
  let circuit = @qasm3.loads(source)
  let instructions = circuit.instructions().collect()
  assert_eq(circuit.qids().map(q => q.id()), [0U, 1U, 2U])
  assert_eq(circuit.clbits().map(c => c.id()), [0U, 1U, 2U])
  assert_eq(instructions.map(op => op.operation().name()), [
    "h", "cx", "barrier", "Measure", "Measure",
  ])
  assert_eq(instructions.map(op => op.targets().map(q => q.id())), [
    [1U],
    [1U, 2U],
    [1U, 2U],
    [1U],
    [2U],
  ])
  assert_eq(
    instructions.map(op => op.clbits().iter().map(c => c.id()).collect()),
    [[], [], [], [1U], [2U]],
  )
}

///|
test "loads broadcasts a negatively controlled inverse of a custom gate" {
  let source =
    #|OPENQASM 3.0;
    #|include "stdgates.inc";
    #|const int n = 5 / 2;
    #|qubit control;
    #|qubit[n] q;
    #|gate pair(theta) target { rx(theta) target; h target; }
    #|h q;
    #|negctrl @ inv @ pair(pi) control, q;
    #|bit[n] out = measure q;
  let program = @qasm3.parse(source)
  let circuit = program.to_circuit()
  let result = @simulator.StateVectorSimulator::new(seed=3UL).run(
    circuit,
    repetitions=8,
  )
  assert_eq(result.records.to_array(), Array::make(16, 1))
}

///|
test "loads branches on measurements and records the result of reset" {
  let source =
    #|include "stdgates.inc";
    #|qreg q[2];
    #|creg c[2];
    #|if (!c[1]) x q[1];
    #|measure q -> c;
    #|if (c == 1) x q[1]; else { x q[0]; reset q[1]; }
    #|bit flag = measure q[0];
    #|c[1] = measure q[1];
  let circuit = @qasm3.loads(source)
  let result = @simulator.StateVectorSimulator::new(seed=3UL).run(circuit)
  assert_eq(result.records_for("flag"), [[[1]]])
  assert_eq(result.records_for("c[1]"), [[[1], [0]]])
}

///|
fn load_error(
  source : String,
  max_wires~ : Int32 = 100_000,
  max_instructions~ : Int32 = 100_000,
) -> @qasm3.Diagnostic raise {
  try {
    ignore(@qasm3.loads(source, max_wires~, max_instructions~))
    fail("expected QASM3 import to fail")
  } catch {
    @qasm3.CircuitImportError::InvalidProgram(diagnostic) => diagnostic
    error => raise error
  }
}

///|
test "loads reports source locations for invalid gate names and arguments" {
  let gate = load_error("qubit q;\nx q;")
  assert_eq((gate.line, gate.column), (2, 1))
  assert_eq(gate.message, "unknown gate 'x'")
  let angle = load_error("qubit q;\nU(pi/0,0,0) q;")
  assert_eq((angle.line, angle.column), (2, 5))
  assert_eq(angle.message, "numeric expression must be finite")
}

///|
test "loads counts broadcast gates in both branches against the same limit" {
  let source =
    #|include "stdgates.inc";
    #|bit flag;
    #|qubit[2] q;
    #|if (flag) { pow(2) @ x q; } else { reset q; }
  ignore(@qasm3.loads(source, max_wires=3, max_instructions=7))
  let wires = load_error(source, max_wires=2)
  assert_true(wires.message.contains("wire limit"))
  let instructions = load_error(source, max_instructions=6)
  assert_eq(instructions.message, "circuit expansion limit exceeded")
}
