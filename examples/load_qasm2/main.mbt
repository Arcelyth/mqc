///|
fn main {
  try! run_qasm()
}

///|
fn run_qasm() -> Unit raise {
  let source =
    #|OPENQASM 2.0;
    #|include "qelib1.inc";
    #|qreg q[2];
    #|creg c[2];
    #|h q[0];
    #|cx q[0],q[1];
    #|measure q -> c;
  let circuit = @qasm2.loads(source)
  let simulator = @mqc.StateVectorSimulator::new()
  let result = simulator.run(circuit, repetitions=10)
  println(circuit)
  println(result.records)
}
